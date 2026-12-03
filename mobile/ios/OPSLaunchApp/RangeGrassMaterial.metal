// SPDX-License-Identifier: AGPL-3.0-or-later
#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
#include "RangeGrassMaterialShared.h"
#include "RangeSourceImageGradeShared.h"
#include "RangeSourceNormalMapShared.h"
#include "RangeSourceFourImageShared.h"

using namespace metal;

// Metal's portable sampler filters are nearest and linear. The field atlas
// itself is sampled by explicit trilinear interpolation below, so authored
// 2-D material maps use the documented linear filter as well.
constexpr sampler rangeGrassColorSampler(address::clamp_to_edge, filter::linear);
// Floor color/AO/roughness/height maps are authored tiled images.  Their
// repeat sampler must select the generated mip chain at minification; using
// only mip0 produces grazing shimmer even though the staged textures carry
// mips. The legacy macro/compatibility field is RGBA32Float, while the
// receiver overlay is an explicit one-mip RGBA16Float payload. Apple6 and
// several later families do not guarantee hardware filtering for those raw
// numerical formats, so macro/field samples use explicit texel reads below.
// This also keeps the compatibility trailer outside every footprint.
constexpr sampler rangeFloorMicroSampler(address::repeat, filter::linear,
                                         mip_filter::linear, max_anisotropy(4));

template <typename Element>
static float4 rangeFloorManualBilinear(texture2d<Element> texture, float2 uv)
{
    uint width = texture.get_width();
    uint height = texture.get_height();
    if (width == 0u || height == 0u) { return float4(0.0f); }
    uint2 last = uint2(width - 1u, height - 1u);
    float2 p = clamp(uv, float2(0.0f), float2(1.0f)) * float2(last);
    uint2 p0 = uint2(floor(p));
    uint2 p1 = min(p0 + uint2(1u), last);
    float2 t = p - float2(p0);
    float4 x0 = mix(float4(texture.read(p0)), float4(texture.read(uint2(p1.x, p0.y))), t.x);
    float4 x1 = mix(float4(texture.read(uint2(p0.x, p1.y))), float4(texture.read(p1)), t.x);
    return mix(x0, x1, t.y);
}

// Packed forest receiver texture: RGB is the scene-linear ratio and A is the
// validity weight. Invalid texels carry neutral RGB (1), but their alpha must
// not dilute a filtered boundary. Accumulate RGB*A*bilinearWeight and divide
// by the summed valid weights so the packed path cannot create dark seams.
template <typename Element>
static float4 rangeFloorPackedForestManualBilinear(texture2d<Element> texture, float2 uv)
{
    uint width = texture.get_width();
    uint height = texture.get_height();
    if (width == 0u || height == 0u) { return float4(1.0f, 1.0f, 1.0f, 0.0f); }
    uint2 last = uint2(width - 1u, height - 1u);
    float2 p = clamp(uv, float2(0.0f), float2(1.0f)) * float2(last);
    uint2 p0 = uint2(floor(p));
    uint2 p1 = min(p0 + uint2(1u), last);
    float2 t = p - float2(p0);
    float w00 = (1.0f - t.x) * (1.0f - t.y);
    float w10 = t.x * (1.0f - t.y);
    float w01 = (1.0f - t.x) * t.y;
    float w11 = t.x * t.y;
    float4 s00 = float4(texture.read(p0));
    float4 s10 = float4(texture.read(uint2(p1.x, p0.y)));
    float4 s01 = float4(texture.read(uint2(p0.x, p1.y)));
    float4 s11 = float4(texture.read(p1));
    float valid = max(s00.a, 0.0f) * w00 + max(s10.a, 0.0f) * w10 +
                  max(s01.a, 0.0f) * w01 + max(s11.a, 0.0f) * w11;
    float3 weighted = s00.rgb * max(s00.a, 0.0f) * w00 +
                      s10.rgb * max(s10.a, 0.0f) * w10 +
                      s01.rgb * max(s01.a, 0.0f) * w01 +
                      s11.rgb * max(s11.a, 0.0f) * w11;
    return float4(valid > 1.0e-6f ? weighted / valid : float3(1.0f), valid);
}

// RealityKit custom() is texture2d<half> on the portable CustomMaterial ABI.
// Keep the accumulation in float, but make the half transport explicit; this
// avoids relying on a texture2d<half> -> texture2d<float> object conversion.
static float4 rangeFloorFieldManualBilinear(texture2d<half> texture, float2 uv, uint fieldHeight)
{
    uint width = texture.get_width();
    uint height = min(texture.get_height(), fieldHeight);
    if (width == 0u || height == 0u) { return float4(0.0f); }
    uint2 last = uint2(width - 1u, height - 1u);
    float2 p = clamp(uv, float2(0.0f), float2(1.0f)) * float2(last);
    uint2 p0 = uint2(floor(p));
    uint2 p1 = min(p0 + uint2(1u), last);
    float2 t = p - float2(p0);
    float4 x0 = mix(float4(texture.read(p0)), float4(texture.read(uint2(p1.x, p0.y))), t.x);
    float4 x1 = mix(float4(texture.read(uint2(p0.x, p1.y))), float4(texture.read(p1)), t.x);
    return mix(x0, x1, t.y);
}

// Do not normalize imported frames until they have passed finite and
// non-degenerate checks. A missing UV0/tangent stream is an admission failure
// recorded by the Mac harness; the shader leaves RealityKit's imported normal
// untouched instead of producing NaNs or inventing a frame.
static bool rangeGrassFinite(float3 value)
{
    return all(value == value) && all(abs(value) < float3(1.0e10f));
}

static bool rangeGrassDirection(float3 value, thread float3 &unit)
{
    if (!rangeGrassFinite(value)) { return false; }
    float lengthSquared = dot(value, value);
    if (!isfinite(lengthSquared) || lengthSquared <= 1.0e-10f) { return false; }
    unit = value * rsqrt(lengthSquared);
    return rangeGrassFinite(unit);
}

static bool rangeGrassFrame(float3 tangent, float3 bitangent, float3 normal)
{
    if (!rangeGrassFinite(tangent) || !rangeGrassFinite(bitangent) || !rangeGrassFinite(normal)) {
        return false;
    }
    float determinant = dot(cross(tangent, bitangent), normal);
    return isfinite(determinant) && abs(determinant) > 1.0e-4f;
}

// Retained row-normal cofactor operation, now used only to validate the model
// transform's finite, scale-relative conditioning without a general inverse()
// builtin.  For an affine matrix M, a row normal uses M^-T.  The columns of
// the upper-left 3x3 are therefore sufficient: the signed cofactors produce
// the rows of M^-T, and retaining the signed determinant preserves mirrored
// instances.  Translation and the bottom row are intentionally ignored.
// Singular/non-finite transforms are rejected so an invalid imported frame
// leaves RealityKit's original normal untouched at the call site.
static bool rangeGrassNormalTransform(float3 value,
                                      float4x4 modelToWorld,
                                      thread float3 &unitNormal)
{
    float3 column0 = float3(modelToWorld[0].x, modelToWorld[0].y, modelToWorld[0].z);
    float3 column1 = float3(modelToWorld[1].x, modelToWorld[1].y, modelToWorld[1].z);
    float3 column2 = float3(modelToWorld[2].x, modelToWorld[2].y, modelToWorld[2].z);
    if (!rangeGrassFinite(value) || !rangeGrassFinite(column0) ||
        !rangeGrassFinite(column1) || !rangeGrassFinite(column2)) {
        return false;
    }
    float length0 = sqrt(dot(column0, column0));
    float length1 = sqrt(dot(column1, column1));
    float length2 = sqrt(dot(column2, column2));
    if (!isfinite(length0) || !isfinite(length1) || !isfinite(length2) ||
        length0 <= 0.0f || length1 <= 0.0f || length2 <= 0.0f) {
        return false;
    }
    // Normalize the matrix columns before evaluating the conditioning test.
    // This makes the singularity threshold scale-relative: a valid model
    // authored in millimetres is not rejected merely because its determinant
    // is numerically smaller than one metre cubed. The per-axis lengths are
    // retained in the inverse-normal cofactors below.
    float3 axis0 = column0 / length0;
    float3 axis1 = column1 / length1;
    float3 axis2 = column2 / length2;
    float3 cofactor0 = cross(axis1, axis2);
    float3 cofactor1 = cross(axis2, axis0);
    float3 cofactor2 = cross(axis0, axis1);
    float normalizedDeterminant = dot(axis0, cofactor0);
    if (!rangeGrassFinite(axis0) || !rangeGrassFinite(axis1) ||
        !rangeGrassFinite(axis2) || !rangeGrassFinite(cofactor0) ||
        !rangeGrassFinite(cofactor1) || !rangeGrassFinite(cofactor2) ||
        !isfinite(normalizedDeterminant) || abs(normalizedDeterminant) <= 1.0e-6f) {
        return false;
    }
    float3 transformed = float3(dot(value, cofactor0) / length0,
                                dot(value, cofactor1) / length1,
                                dot(value, cofactor2) / length2) / normalizedDeterminant;
    if (!all(transformed == transformed)) { return false; }
    float transformedLengthSquared = dot(transformed, transformed);
    if (!isfinite(transformedLengthSquared) || transformedLengthSquared <= 1.0e-20f) {
        return false;
    }
    unitNormal = transformed * rsqrt(transformedLengthSquared);
    return rangeGrassFinite(unitNormal);
}

// RealityKit supplies surface geometry T/B/N in world space. Validate them
// directly, retaining the previous finite, scale-relative model transform gate.
// The transformed dummy normal is only a conditioning check, never a frame.
static bool rangeGrassWorldFrame(realitykit::surface_parameters params,
                                  thread float3 &tangentWorld,
                                  thread float3 &bitangentWorld,
                                  thread float3 &normalWorld)
{
    float3 modelCondition;
    return rangeGrassNormalTransform(float3(0.0f, 0.0f, 1.0f),
                                      params.uniforms().model_to_world(), modelCondition) &&
           rangeGrassDirection(float3(params.geometry().tangent()), tangentWorld) &&
           rangeGrassDirection(float3(params.geometry().bitangent()), bitangentWorld) &&
           rangeGrassDirection(float3(params.geometry().normal()), normalWorld) &&
           rangeGrassFrame(tangentWorld, bitangentWorld, normalWorld);
}

// Solve world = tangent * x + bitangent * y + normal * z without assuming
// that an imported/non-uniformly transformed frame is orthogonal. The signed
// determinant is retained, so mirrored UV frames keep their handedness.
// RealityKit's surface normal setter expects these coefficients in tangent
// space; dot(world, frame) is only correct for an orthonormal frame.
static bool rangeGrassWorldToTangent(float3 world,
                                     float3 tangent,
                                     float3 bitangent,
                                     float3 normal,
                                     thread float3 &tangentSpace)
{
    float3 cofactor0 = cross(bitangent, normal);
    float3 cofactor1 = cross(normal, tangent);
    float3 cofactor2 = cross(tangent, bitangent);
    float determinant = dot(tangent, cofactor0);
    if (!rangeGrassFinite(world) || !rangeGrassFrame(tangent, bitangent, normal) ||
        !isfinite(determinant) || abs(determinant) <= 1.0e-4f) {
        return false;
    }
    float3 coefficients = float3(dot(world, cofactor0),
                                 dot(world, cofactor1),
                                 dot(world, cofactor2)) / determinant;
    return rangeGrassDirection(coefficients, tangentSpace);
}

// Authored-default use_object_space=false Bump uses world dP, N and Distance.
// Image/Generated coordinates remain the caller's scalar height domain.
// Using cross(worldDX + N*dHdx*distance, worldDY + N*dHdy*distance)
// would collapse to the geometric face normal whenever height is constant and
// would therefore discard RealityKit's interpolated shading normal.  The
// determinant form preserves that normal and remains valid for a sloped,
// non-orthonormal imported tangent frame.
static bool rangeGrassBumpToTangent(float3 worldPosition,
                                    float dHeightDx,
                                    float dHeightDy,
                                    float bumpDistance,
                                    float bumpStrength,
                                    float3 inputNormalWorld,
                                    float3 tangentWorld,
                                    float3 bitangentWorld,
                                    float3 frameNormalWorld,
                                    thread float3 &tangentNormal,
                                    thread float3 &mixedWorld)
{
    if (!rangeGrassFinite(inputNormalWorld) ||
        !rangeGrassFrame(tangentWorld, bitangentWorld, frameNormalWorld)) {
        return false;
    }
    float3 worldDX = dfdx(worldPosition);
    float3 worldDY = dfdy(worldPosition);
    if (!rangeGrassFinite(worldDX) || !rangeGrassFinite(worldDY)) { return false; }
    float3 rx = cross(worldDY, inputNormalWorld);
    float3 ry = cross(inputNormalWorld, worldDX);
    float determinant = dot(worldDX, rx);
    if (!rangeGrassFinite(rx) || !rangeGrassFinite(ry) ||
        !isfinite(determinant)) {
        return false;
    }
    // dfdx/dfdy are screen derivatives. Their absolute pixel area changes
    // with resolution, so conditioning must be relative to the two tangent
    // footprints rather than an absolute world-metre threshold. Dividing the
    // determinant form by det below also removes that harmless scale before
    // the direction test.
    float footprintArea = length(worldDX) * length(worldDY);
    float relativeDeterminant = abs(determinant) / max(footprintArea, 1.0e-20f);
    if (!isfinite(footprintArea) || !isfinite(relativeDeterminant) ||
        relativeDeterminant <= 1.0e-4f) {
        return false;
    }
    float3 surfaceGradient = dHeightDx * rx + dHeightDy * ry;
    // The determinant equation is homogeneous in the screen footprint. After
    // division by det, a resolution-scaled dP and dH produce the same source
    // normal and a constant height preserves the imported interpolated N.
    float3 fullWorld = inputNormalWorld - bumpDistance * surfaceGradient / determinant;
    float3 fullWorldUnit;
    if (!rangeGrassDirection(fullWorld, fullWorldUnit)) { return false; }
    float strength = clamp(bumpStrength, 0.0f, 1.0f);
    if (!rangeGrassDirection(mix(inputNormalWorld, fullWorldUnit, strength), mixedWorld)) {
        return false;
    }
    return rangeGrassWorldToTangent(mixedWorld, tangentWorld, bitangentWorld,
                                    frameNormalWorld, tangentNormal);
}

// Compact source-derived 3-D closure used by the non-Tee floor families.
// This is intentionally evaluated from continuous Native XYZ rather than a
// flat z=0 macro plane.  It reuses the accepted uint-gradient Perlin/FBM
// kernel and keeps the installed RealityKit/Metal comparison as a Mac check.
static uint rangeLiveRotl(uint value, uint shift)
{
    return (value << shift) | (value >> (32u - shift));
}

static uint rangeLiveHash3(int3 coordinate)
{
    uint a = 0xDEADBEEFu + 25u;
    uint b = a;
    uint c = a;
    c += uint(coordinate.z); b += uint(coordinate.y); a += uint(coordinate.x);
    c ^= b; c -= rangeLiveRotl(b, 14u);
    a ^= c; a -= rangeLiveRotl(c, 11u);
    b ^= a; b -= rangeLiveRotl(a, 25u);
    c ^= b; c -= rangeLiveRotl(b, 16u);
    a ^= c; a -= rangeLiveRotl(c, 4u);
    b ^= a; b -= rangeLiveRotl(a, 14u);
    c ^= b; c -= rangeLiveRotl(b, 24u);
    return c;
}

static float rangeLiveFade(float x)
{
    return x * x * x * (x * (x * 6.0f - 15.0f) + 10.0f);
}

static float rangeLiveGrad(uint hashValue, float3 d)
{
    uint h = hashValue & 15u;
    float u = h < 8u ? d.x : d.y;
    float v = h < 4u ? d.y : ((h == 12u || h == 14u) ? d.x : d.z);
    return ((h & 1u) != 0u ? -u : u) + ((h & 2u) != 0u ? -v : v);
}

static float rangeLivePerlin(float3 point)
{
    int3 base = int3(floor(point));
    float3 f = point - float3(base);
    float3 fade = float3(rangeLiveFade(f.x), rangeLiveFade(f.y), rangeLiveFade(f.z));
    float v000 = rangeLiveGrad(rangeLiveHash3(base + int3(0,0,0)), f - float3(0,0,0));
    float v100 = rangeLiveGrad(rangeLiveHash3(base + int3(1,0,0)), f - float3(1,0,0));
    float v010 = rangeLiveGrad(rangeLiveHash3(base + int3(0,1,0)), f - float3(0,1,0));
    float v110 = rangeLiveGrad(rangeLiveHash3(base + int3(1,1,0)), f - float3(1,1,0));
    float v001 = rangeLiveGrad(rangeLiveHash3(base + int3(0,0,1)), f - float3(0,0,1));
    float v101 = rangeLiveGrad(rangeLiveHash3(base + int3(1,0,1)), f - float3(1,0,1));
    float v011 = rangeLiveGrad(rangeLiveHash3(base + int3(0,1,1)), f - float3(0,1,1));
    float v111 = rangeLiveGrad(rangeLiveHash3(base + int3(1,1,1)), f - float3(1,1,1));
    float x0 = mix(v000, v100, fade.x);
    float x1 = mix(v010, v110, fade.x);
    float x2 = mix(v001, v101, fade.x);
    float x3 = mix(v011, v111, fade.x);
    return mix(mix(x0, x1, fade.y), mix(x2, x3, fade.y), fade.z);
}

static float rangeLiveSNoise(float3 point)
{
    float3 corrected = select(float3(0.0f), float3(0.5f), abs(point) >= float3(1000000.0f));
    return 0.982f * rangeLivePerlin(fmod(point, float3(100000.0f)) + corrected);
}

static float rangeLiveFBMScaled(float3 scaledPoint, float4 settings)
{
    float total = 0.0f;
    float amplitude = 1.0f;
    float frequency = 1.0f;
    float maximum = 0.0f;
    int detail = int(clamp(settings.y, 0.0f, 8.0f));
    for (int i = 0; i <= detail; ++i) {
        total += rangeLiveSNoise(scaledPoint * frequency) * amplitude;
        maximum += amplitude;
        amplitude *= settings.z;
        frequency *= settings.w;
    }
    return clamp(0.5f * total / max(maximum, 1.0e-8f) + 0.5f, 0.0f, 1.0f);
}

static float rangeLiveFBM(float3 point, float4 settings)
{
    return rangeLiveFBMScaled(point * max(settings.x, 1.0e-6f), settings);
}

// Blender's normalized FBM accepts fractional Detail. The captured Surf
// graph uses 2.6, so retain the partial next octave rather than truncating to
// two octaves and silently changing the lace threshold field.
static float rangeLiveFBMFractional(float3 scaledPoint, float4 settings)
{
    float total = 0.0f;
    float amplitude = 1.0f;
    float frequency = 1.0f;
    float maximum = 0.0f;
    float detail = clamp(settings.y, 0.0f, 8.0f);
    int whole = int(floor(detail));
    for (int i = 0; i <= whole; ++i) {
        total += rangeLiveSNoise(scaledPoint * frequency) * amplitude;
        maximum += amplitude;
        amplitude *= settings.z;
        frequency *= settings.w;
    }
    float fraction = detail - float(whole);
    if (fraction != 0.0f) {
        float nextTotal = total + rangeLiveSNoise(scaledPoint * frequency) * amplitude;
        float currentNormalized = 0.5f * total / max(maximum, 1.0e-8f) + 0.5f;
        float extendedNormalized = 0.5f * nextTotal / max(maximum + amplitude, 1.0e-8f) + 0.5f;
        return clamp(currentNormalized + fraction * (extendedNormalized - currentNormalized), 0.0f, 1.0f);
    }
    return clamp(0.5f * total / max(maximum, 1.0e-8f) + 0.5f, 0.0f, 1.0f);
}

// Blender's Cycles Noise Texture Color output does not use three arbitrary
// coordinate offsets.  For 3-D FBM it emits Fac, then re-evaluates the same
// normalized noise at p + random_float3_offset(3) and p +
// random_float3_offset(4).  These are the installed 5.2 noisetex.h offsets;
// preserve the bit-cast float hashing here so the world-coordinate rock warp
// follows the captured source Noise Color channels.
static uint rangeLiveHashUInt2(uint x, uint y)
{
    uint a = 0xDEADBEEFu + 21u;
    uint b = a;
    uint c = a;
    a += x;
    b += y;
    c ^= b; c -= rangeLiveRotl(b, 14u);
    a ^= c; a -= rangeLiveRotl(c, 11u);
    b ^= a; b -= rangeLiveRotl(a, 25u);
    c ^= b; c -= rangeLiveRotl(b, 16u);
    a ^= c; a -= rangeLiveRotl(c, 4u);
    b ^= a; b -= rangeLiveRotl(a, 14u);
    c ^= b; c -= rangeLiveRotl(b, 24u);
    return c;
}

// Fixed-fan fragment ownership uses the documented screen pixel coordinate,
// rather than the camera-ray quantization used by the CPU pair-ranking helper.
// Keep this integer hash byte-for-byte in sync with
// RangeFixedFanSelector.screenPixelHash and artifacts/fixed_fan_contract_v1.js.
static uint rangeFixedFanPixelHash(uint x, uint y)
{
    uint h = (x * 73856093u) ^ (y * 19349663u) ^ 0x9e3779b9u;
    return (h ^ (h >> 16)) * 2246822519u;
}

static float rangeLiveHashFloat2(float2 value)
{
    uint x = as_type<uint>(value.x);
    uint y = as_type<uint>(value.y);
    return float(rangeLiveHashUInt2(x, y)) / 4294967295.0f;
}

static float3 rangeLiveNoiseOffset3(float seed)
{
    return 100.0f + 100.0f * float3(
        rangeLiveHashFloat2(float2(seed, 0.0f)),
        rangeLiveHashFloat2(float2(seed, 1.0f)),
        rangeLiveHashFloat2(float2(seed, 2.0f)));
}

static float3 rangeLiveNoiseColor3D(float3 point, float4 settings)
{
    float3 scaledPoint = point * max(settings.x, 1.0e-6f);
    float value = rangeLiveFBMScaled(scaledPoint, settings);
    float3 redGreenBlue = float3(
        value,
        rangeLiveFBMScaled(scaledPoint + rangeLiveNoiseOffset3(3.0f), settings),
        rangeLiveFBMScaled(scaledPoint + rangeLiveNoiseOffset3(4.0f), settings));
    return clamp(redGreenBlue, 0.0f, 1.0f);
}

static float3 rangeLiveRamp(float value, float4 first, float4 last)
{
    float t = clamp((value - first.x) / max(last.x - first.x, 1.0e-6f), 0.0f, 1.0f);
    return mix(first.yzw, last.yzw, t);
}

static float rangeLiveMapRange(float value, float4 range, bool clampInput)
{
    float t = (value - range.x) / max(range.y - range.x, 1.0e-6f);
    if (clampInput) { t = clamp(t, 0.0f, 1.0f); }
    return mix(range.z, range.w, t);
}

// Native29 Grass_Tee's WorldXYZ.X MapRange drives the factor of the authored
// MIX palette. The interpolation/clamp lanes are source-authenticated by the
// Swift authority; an unsupported code returns the neutral endpoint instead
// of silently selecting a Blender default.
static float rangeGrassTeeJoin(float worldX, float4 range, float4 semantics)
{
    float span = range.y - range.x;
    if (!isfinite(worldX) || !isfinite(span) || abs(span) <= 1.0e-8f) { return 0.0f; }
    float t = (worldX - range.x) / span;
    if (semantics.y > 0.5f) { t = clamp(t, 0.0f, 1.0f); }
    int interpolation = int(round(semantics.x));
    if (interpolation == 0) {
        return t;
    }
    if (interpolation == 1) {
        float steps = semantics.z;
        return steps > 0.0f ? floor(t * steps) / steps : 0.0f;
    }
    if (interpolation == 2) {
        return t * t * (3.0f - 2.0f * t);
    }
    if (interpolation == 3) {
        return t * t * t * (t * (t * 6.0f - 15.0f) + 10.0f);
    }
    return 0.0f;
}

// Blender MixRGB MULTIPLY preserves the first input and blends toward the
// product by Fac.  It is distinct from a plain lerp to Color2 (which would
// discard the authored image/previous closure at Fac=1).
static float3 rangeLiveMultiplyMix(float3 first, float3 second, float factor)
{
    return mix(first, first * second, clamp(factor, 0.0f, 1.0f));
}

static float rangeLiveMultiplyMixScalar(float first, float second, float factor)
{
    return mix(first, first * second, clamp(factor, 0.0f, 1.0f));
}

static RangeLiveFloorNumericUniforms rangeLiveNumericUniforms(
    constant RangeLiveFloorSurfaceUniforms &u)
{
    RangeLiveFloorNumericUniforms numeric;
    numeric.sourceBounds = u.sourceBounds;
    numeric.sourceZAndKind = u.sourceZAndKind;
    numeric.mapping = u.mapping;
    numeric.worldMapping = u.worldMapping;
    numeric.worldPalette = u.worldPalette;
    numeric.noise = u.noise;
    numeric.wave = u.wave;
    numeric.scanRange = u.scanRange;
    numeric.roughnessRange = u.roughnessRange;
    numeric.heightRange = u.heightRange;
    numeric.bump = u.bump;
    numeric.weights = u.weights;
    numeric.flags = u.flags;
    numeric.broad0 = u.broad0;
    numeric.broad1 = u.broad1;
    numeric.mowing0 = u.mowing0;
    numeric.mowing1 = u.mowing1;
    numeric.bunkerColor0 = u.bunkerColor0;
    numeric.bunkerColor1 = u.bunkerColor1;
    numeric.bunkerGrain0 = u.bunkerGrain0;
    numeric.bunkerGrain1 = u.bunkerGrain1;
    numeric.bunkerMix = u.bunkerMix;
    numeric.forestShadowBounds = u.forestShadowBounds;
    numeric.forestShadowInfo = u.forestShadowInfo;
    numeric.teeJoinRange = u.teeJoinRange;
    numeric.teeJoinSemantics = u.teeJoinSemantics;
    numeric.teeColor0 = u.teeColor0;
    numeric.teeColor1 = u.teeColor1;
    return numeric;
}

static float rangeLiveSourceWave(float3 worldNative,
                                 thread const RangeLiveFloorNumericUniforms &u)
{
    float2 scaled = worldNative.xy * u.worldMapping.xy;
    float2 mapped = float2(
        u.worldMapping.z * scaled.x - u.worldMapping.w * scaled.y,
        u.worldMapping.w * scaled.x + u.worldMapping.z * scaled.y);
    float3 p = (float3(mapped.x, mapped.y, worldNative.z) * u.wave.x + 1.0e-6f) * 0.999999f;
    // The captured turf nodes use SIN BANDS/X. The exact Blender source
    // convention is n=p.x*20, followed by phase and optional FBM distortion.
    float n = p.x * 20.0f;
    if (abs(u.wave.y) > 0.0f) {
        n += u.wave.y * (rangeLiveFBM(p * max(u.wave.w, 1.0e-6f), u.noise) * 2.0f - 1.0f);
    }
    return 0.5f * (1.0f - cos(n));
}

// Bunker_Sand's captured Wave node is also BANDS/X, but its Vector input is
// the source object's Generated coordinate and its distortion/detail settings
// differ from the turf Wave. Keep that coordinate frame explicit instead of
// silently reusing the world-mapping helper.
static float rangeLiveBunkerWave(float3 generated,
                                 float4 wave,
                                 float4 grainNoise)
{
    float3 p = (generated * max(wave.x, 1.0e-6f) + 1.0e-6f) * 0.999999f;
    float n = p.x * 20.0f;
    if (abs(wave.y) > 0.0f) {
        float4 waveNoise = float4(1.0f, wave.z, 0.5f, 2.0f);
        n += wave.y * (rangeLiveFBM(p * max(wave.w, 1.0e-6f), waveNoise) * 2.0f - 1.0f);
    }
    return 0.5f * (1.0f - cos(n));
}

// The active Bunker HeightMix is a MULTIPLY MixRGB: C1 is the sampled
// Displacement image and C2 is the scalar RakeMix closure.  Keep this helper
// in source order so the derivative path sees the same continuous value as
// the color closure; the source GrainMix is not on the terminal color path.
static float rangeLiveBunkerHeight(float3 generated,
                                   float displacement,
                                   thread const RangeLiveFloorNumericUniforms &u)
{
    float grainNoise = rangeLiveFBM(generated, u.noise);
    float rake = rangeLiveBunkerWave(generated, u.wave, u.noise);
    float rakeColor = rangeLiveMultiplyMixScalar(grainNoise, rake, u.bunkerMix.y);
    return rangeLiveMultiplyMixScalar(displacement, rakeColor, u.bunkerMix.w);
}

static float rangeGrassRamp(float value, uint count,
                            float4 s0, float4 s1, float4 s2, float4 s3,
                            float4 s4, float4 s5, float4 s6, float4 s7,
                            thread float3 &color)
{
    float4 stops[8] = {s0, s1, s2, s3, s4, s5, s6, s7};
    count = min(count, 8u);
    if (count == 0u) { color = float3(1.0); return 1.0; }
    if (value <= stops[0].x) { color = stops[0].yzw; return 1.0; }
    for (uint i = 1u; i < count; ++i) {
        if (value <= stops[i].x) {
            float span = max(stops[i].x - stops[i - 1u].x, 1e-12f);
            float t = clamp((value - stops[i - 1u].x) / span, 0.0f, 1.0f);
            color = mix(stops[i - 1u].yzw, stops[i].yzw, t);
            return 1.0;
        }
    }
    color = stops[count - 1u].yzw;
    return 1.0;
}

static float rangeGrassFieldValue(constant RangeGrassSurfaceUniforms &u,
                                  uint x, uint y, uint z)
{
    uint nx = uint(u.dimensions.x);
    uint ny = uint(u.dimensions.y);
    uint layout = uint(u.appearance.y + 0.5f);
    uint atlasX = layout == 0u ? z * nx + x : x;
    uint atlasY = layout == 0u ? y : z * ny + y;
    return u.fieldTexture.read(uint2(atlasX, atlasY)).r;
}

static float rangeGrassSample(constant RangeGrassSurfaceUniforms &u, float3 point)
{
    float3 extent = max(u.domainMaximum.xyz - u.domainMinimum.xyz, float3(1e-12f));
    float3 q = (point - u.domainMinimum.xyz) / extent;
    float3 scaled = q * max(u.dimensions.xyz - 1.0f, float3(1.0f));
    uint3 lower = uint3(floor(scaled));
    uint3 upper = min(lower + uint3(1u), uint3(u.dimensions.xyz - 1.0f));
    float3 f = scaled - float3(lower);

    float c000 = rangeGrassFieldValue(u, lower.x, lower.y, lower.z);
    float c100 = rangeGrassFieldValue(u, upper.x, lower.y, lower.z);
    float c010 = rangeGrassFieldValue(u, lower.x, upper.y, lower.z);
    float c110 = rangeGrassFieldValue(u, upper.x, upper.y, lower.z);
    float c001 = rangeGrassFieldValue(u, lower.x, lower.y, upper.z);
    float c101 = rangeGrassFieldValue(u, upper.x, lower.y, upper.z);
    float c011 = rangeGrassFieldValue(u, lower.x, upper.y, upper.z);
    float c111 = rangeGrassFieldValue(u, upper.x, upper.y, upper.z);
    float x00 = mix(c000, c100, f.x);
    float x10 = mix(c010, c110, f.x);
    float x01 = mix(c001, c101, f.x);
    float x11 = mix(c011, c111, f.x);
    return mix(mix(x00, x10, f.y), mix(x01, x11, f.y), f.z);
}

// RealityKit's documented CustomMaterial surface setters expose the final
// PBR attributes but not the authored Principled subsurface lobe. Preserve the
// source translucentMix as a bounded, source-normal-derived thin-leaf term.
// This is an explicit calibration candidate, not an opacity substitute: it
// adds only emissive transmission energy and leaves alpha/depth untouched.
static float3 rangeGrassTranslucentRim(float3 materialColor,
                                       float3 sourceRootNormalWorld,
                                       float3 surfaceNormalWorld,
                                       float translucentMix)
{
    float alignment = abs(dot(normalize(sourceRootNormalWorld), normalize(surfaceNormalWorld)));
    float edge = clamp(1.0f - alignment, 0.0f, 1.0f);
    return materialColor * clamp(translucentMix, 0.0f, 1.0f) * edge * edge;
}

[[stitchable]]
void opsLaunchRangeGrassSurface(realitykit::surface_parameters params,
                                constant RangeGrassSurfaceUniforms &u)
{
    float3 worldPosition = params.geometry().world_position();
    float3 minimum = u.domainMinimum.xyz;
    float3 maximum = u.domainMaximum.xyz;
    bool inside = all(worldPosition >= minimum) && all(worldPosition <= maximum);
    if (!inside) {
        // The field contract forbids clamping outside its padded domain. A
        // stale/misregistered field therefore disappears rather than falling
        // through to a constant grass color. TranslucentMix is preserved in
        // appearance.x and contributes through the explicit rim approximation.
        discard_fragment();
        return;
    }

    float noise = rangeGrassSample(u, worldPosition);
    // The source graph's Height/Tone are per-prototype attributes. The
    // producer contract transports them as UV1.x/UV1.y; world-Y and a
    // neutral tone are deliberately forbidden substitutes.
    if (u.appearance.z < 0.5f) {
        discard_fragment();
        return;
    }
    float2 heightTone = params.geometry().uv1();
    float height = clamp(heightTone.x, 0.0f, 1.0f);
    float tone = heightTone.y;
    float3 broad;
    float3 root;
    rangeGrassRamp(noise, uint(u.rampCounts.x), u.broad0, u.broad1, u.broad2, u.broad3,
                   u.broad4, u.broad5, u.broad6, u.broad7, broad);
    rangeGrassRamp(height, uint(u.rampCounts.y), u.root0, u.root1, u.root2, u.root3,
                   u.root4, u.root5, u.root6, u.root7, root);

    // The producer's linear RGB values are consumed as linear shader values.
    // The inherited base map/tint is multiplied only after RealityKit's
    // texture decode, preserving authored map semantics.
    float3 fieldColor = u.baseDaylight.rgb * broad * root * tone;
    // Auxiliary UV0 is a generated tangent-frame chart.  It is valid for
    // geometry().tangent()/bitangent(), but never for authored image lookup.
    bool textureLookupAllowed = u.appearance.w > 0.5f;
    float2 uv = textureLookupAllowed ? params.geometry().uv0() : float2(0.0f);
    uv.y = 1.0f - uv.y; // USDZ/RealityKit imported UV convention.
    auto textures = params.textures();
    float3 baseTexture = textureLookupAllowed ? float3(textures.base_color().sample(rangeGrassColorSampler, uv).rgb) : float3(1.0f);
    float3 baseTint = float3(params.material_constants().base_color_tint().rgb);
    params.surface().set_base_color(half3(fieldColor * baseTexture * baseTint));

    float roughness = clamp(u.weights.z, 0.0f, 1.0f);
    if (textureLookupAllowed && u.mapFlags.z > 0.5f) {
        roughness *= float(textures.roughness().sample(rangeGrassColorSampler, uv).r);
        roughness *= params.material_constants().roughness_scale();
    }
    float metallic = clamp(params.material_constants().metallic_scale(), 0.0f, 1.0f);
    if (textureLookupAllowed && u.mapFlags.y > 0.5f) {
        metallic *= float(textures.metallic().sample(rangeGrassColorSampler, uv).r);
    }
    // Auxiliary UV0 is a generated tangent-frame channel and must never be
    // used for authored image lookup. Keep this gate adjacent to every image
    // sample: the full path has the same policy as the compatibility path.
    float specularTexture = textureLookupAllowed
        ? float(textures.specular().sample(rangeGrassColorSampler, uv).r)
        : 1.0f;
    float specular = max(u.weights.w * params.material_constants().specular_scale(), 0.0f) * specularTexture;
    params.surface().set_roughness(half(roughness));
    params.surface().set_metallic(half(metallic));
    params.surface().set_specular(half(specular));

    // Preserve imported opacity and mask semantics. Custom surface shaders
    // must explicitly write opacity; RealityKit otherwise draws them opaque.
    float opacity = textureLookupAllowed ? float(textures.opacity().sample(rangeGrassColorSampler, uv).r) : 1.0f;
    float opacityThreshold = params.material_constants().opacity_threshold();
    if (opacityThreshold > 0.0f) {
        opacity = opacity <= opacityThreshold ? 0.0f : 1.0f;
    } else {
        opacity *= params.material_constants().opacity_scale();
    }
    params.surface().set_opacity(half(opacity));

    // Surface setters consume tangent-space coefficients; geometry getters
    // already provide the world frame used for the source-world root blend.
    float3 leaf = float3(0.0f, 0.0f, 1.0f);
    bool leafValid = true;
    if (textureLookupAllowed && u.mapFlags.x > 0.5f) {
        float3 sampledLeaf = float3(realitykit::unpack_normal(
            half3(textures.normal().sample(rangeGrassColorSampler, uv).rgb)));
        leafValid = rangeGrassDirection(sampledLeaf, leaf);
    }
    float3 rootNormal;
    float3 tangentWorld;
    float3 bitangentWorld;
    float3 frameNormalWorld = float3(0.0f);
    bool validFrame = leafValid && rangeGrassDirection(u.sourceRootNormal.xyz, rootNormal) &&
                      rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
    if (validFrame) {
        // The sampled leaf is tangent-space; the authored root is world-space.
        // Blend in world space, then solve the original signed getter frame.
        float3 leafWorld;
        float3 mixedWorld;
        float3 blended;
        validFrame = rangeGrassDirection(tangentWorld * leaf.x + bitangentWorld * leaf.y +
                                         frameNormalWorld * leaf.z, leafWorld) &&
                     rangeGrassDirection(leafWorld * max(u.weights.x, 0.0f) +
                                         rootNormal * max(u.weights.y, 0.0f), mixedWorld) &&
                     rangeGrassWorldToTangent(mixedWorld, tangentWorld,
                                              bitangentWorld, frameNormalWorld, blended);
        if (validFrame) { params.surface().set_normal(float3(blended)); }
    }

    float3 emissive = float3(0.0f);
    if (textureLookupAllowed && u.mapFlags.w > 0.5f) {
        emissive = float3(textures.emissive_color().sample(rangeGrassColorSampler, uv).rgb);
        emissive *= float3(params.material_constants().emissive_color().rgb);
    }
    if (validFrame) {
        emissive += rangeGrassTranslucentRim(fieldColor * baseTexture * baseTint,
                                             rootNormal, frameNormalWorld, u.appearance.x);
    }
    if ((textureLookupAllowed && u.mapFlags.w > 0.5f) || u.appearance.x > 0.0f) {
        params.surface().set_emissive_color(half3(emissive));
    }
}

// Compatibility path for devices where the iOS 26 mutable uniform-resource
// table is unavailable. Every field/ramp/material value is still source data
// in the custom RGBA32F atlas; this is not a flat-color fallback. The trailer
// has fixed rows so the shader can recover metadata without a custom buffer.
static float4 rangeGrassCompatRead(texture2d<half> atlas, uint x, uint y)
{
    return float4(atlas.read(uint2(x, y)));
}

static float3 rangeGrassCompatRamp(texture2d<half> atlas, float value, uint count,
                                   uint firstRow, thread float3 &color)
{
    count = min(count, 8u);
    if (count == 0u) { color = float3(1.0f); return color; }
    float4 first = rangeGrassCompatRead(atlas, 0u, firstRow);
    if (value <= first.x) { color = first.yzw; return color; }
    for (uint i = 1u; i < count; ++i) {
        float4 right = rangeGrassCompatRead(atlas, 0u, firstRow + i);
        float4 left = rangeGrassCompatRead(atlas, 0u, firstRow + i - 1u);
        if (value <= right.x) {
            float t = clamp((value - left.x) / max(right.x - left.x, 1e-12f), 0.0f, 1.0f);
            color = mix(left.yzw, right.yzw, t);
            return color;
        }
    }
    color = rangeGrassCompatRead(atlas, 0u, firstRow + count - 1u).yzw;
    return color;
}

static float rangeGrassCompatFieldValue(texture2d<half> atlas, uint nx, uint ny,
                                         uint layout, uint x, uint y, uint z)
{
    uint atlasX = layout == 0u ? z * nx + x : x;
    uint atlasY = layout == 0u ? y : z * ny + y;
    return rangeGrassCompatRead(atlas, atlasX, atlasY).r;
}

static float rangeGrassCompatSample(texture2d<half> atlas, float3 point,
                                    float3 minimum, float3 maximum, uint3 dimensions,
                                    uint layout)
{
    float3 extent = max(maximum - minimum, float3(1e-12f));
    float3 scaled = ((point - minimum) / extent) * max(float3(dimensions) - 1.0f, float3(1.0f));
    uint3 lower = uint3(floor(scaled));
    uint3 upper = min(lower + uint3(1u), dimensions - uint3(1u));
    float3 f = scaled - float3(lower);
    float c000 = rangeGrassCompatFieldValue(atlas, dimensions.x, dimensions.y, layout, lower.x, lower.y, lower.z);
    float c100 = rangeGrassCompatFieldValue(atlas, dimensions.x, dimensions.y, layout, upper.x, lower.y, lower.z);
    float c010 = rangeGrassCompatFieldValue(atlas, dimensions.x, dimensions.y, layout, lower.x, upper.y, lower.z);
    float c110 = rangeGrassCompatFieldValue(atlas, dimensions.x, dimensions.y, layout, upper.x, upper.y, lower.z);
    float c001 = rangeGrassCompatFieldValue(atlas, dimensions.x, dimensions.y, layout, lower.x, lower.y, upper.z);
    float c101 = rangeGrassCompatFieldValue(atlas, dimensions.x, dimensions.y, layout, upper.x, lower.y, upper.z);
    float c011 = rangeGrassCompatFieldValue(atlas, dimensions.x, dimensions.y, layout, lower.x, upper.y, upper.z);
    float c111 = rangeGrassCompatFieldValue(atlas, dimensions.x, dimensions.y, layout, upper.x, upper.y, upper.z);
    float x00 = mix(c000, c100, f.x), x10 = mix(c010, c110, f.x);
    float x01 = mix(c001, c101, f.x), x11 = mix(c011, c111, f.x);
    return mix(mix(x00, x10, f.y), mix(x01, x11, f.y), f.z);
}

[[visible]]
void opsLaunchRangeGrassSurfaceCompat(realitykit::surface_parameters params)
{
    auto atlas = params.textures().custom();
    uint metadataRow = uint(atlas.get_height()) - 24u;
    float3 minimum = rangeGrassCompatRead(atlas, 0u, metadataRow + 0u).xyz;
    float3 maximum = rangeGrassCompatRead(atlas, 0u, metadataRow + 1u).xyz;
    uint3 dimensions = uint3(rangeGrassCompatRead(atlas, 0u, metadataRow + 2u).xyz);
    bool inside = all(params.geometry().world_position() >= minimum) && all(params.geometry().world_position() <= maximum);
    if (!inside || any(dimensions < uint3(2u))) { discard_fragment(); return; }
    float4 appearance = rangeGrassCompatRead(atlas, 0u, metadataRow + 5u);
    float flags = appearance.w;
    uint layout = uint(appearance.y + 0.5f);
    float noise = rangeGrassCompatSample(atlas, params.geometry().world_position(), minimum, maximum, dimensions, layout);
    float2 heightTone = params.geometry().uv1();
    float3 broad, root;
    float4 counts = rangeGrassCompatRead(atlas, 0u, metadataRow + 7u);
    rangeGrassCompatRamp(atlas, noise, uint(counts.x), metadataRow + 8u, broad);
    rangeGrassCompatRamp(atlas, clamp(heightTone.x, 0.0f, 1.0f), uint(counts.y), metadataRow + 16u, root);
    float3 baseDaylight = rangeGrassCompatRead(atlas, 0u, metadataRow + 3u).xyz;
    float4 weights = rangeGrassCompatRead(atlas, 0u, metadataRow + 4u);
    float3 fieldColor = baseDaylight * broad * root * heightTone.y;
    bool textureLookupAllowed = fmod(floor(flags / 16.0f), 2.0f) <= 0.5f;
    float2 uv = textureLookupAllowed ? params.geometry().uv0() : float2(0.0f);
    uv.y = 1.0f - uv.y;
    auto textures = params.textures();
    float3 baseTexture = textureLookupAllowed ? float3(textures.base_color().sample(rangeGrassColorSampler, uv).rgb) : float3(1.0f);
    params.surface().set_base_color(half3(fieldColor * baseTexture * float3(params.material_constants().base_color_tint())));
    float roughness = clamp(weights.z, 0.0f, 1.0f);
    if (textureLookupAllowed && fmod(floor(flags / 4.0f), 2.0f) > 0.5f) roughness *= float(textures.roughness().sample(rangeGrassColorSampler, uv).r);
    roughness *= params.material_constants().roughness_scale();
    float metallic = clamp(params.material_constants().metallic_scale(), 0.0f, 1.0f);
    if (textureLookupAllowed && fmod(floor(flags / 2.0f), 2.0f) > 0.5f) metallic *= float(textures.metallic().sample(rangeGrassColorSampler, uv).r);
    float specularTexture = textureLookupAllowed ? float(textures.specular().sample(rangeGrassColorSampler, uv).r) : 1.0f;
    float specular = max(weights.w * params.material_constants().specular_scale(), 0.0f) * specularTexture;
    params.surface().set_roughness(half(roughness)); params.surface().set_metallic(half(metallic)); params.surface().set_specular(half(specular));
    float opacity = textureLookupAllowed ? float(textures.opacity().sample(rangeGrassColorSampler, uv).r) : 1.0f;
    float opacityThreshold = params.material_constants().opacity_threshold();
    opacity = opacityThreshold > 0.0f ? (opacity <= opacityThreshold ? 0.0f : 1.0f) : opacity * params.material_constants().opacity_scale();
    params.surface().set_opacity(half(opacity));
    float3 leaf = float3(0.0f, 0.0f, 1.0f);
    bool leafValid = true;
    if (textureLookupAllowed && fmod(floor(flags), 2.0f) > 0.5f) {
        leafValid = rangeGrassDirection(float3(realitykit::unpack_normal(
            half3(textures.normal().sample(rangeGrassColorSampler, uv).rgb))), leaf);
    }
    float3 rootNormal;
    float3 tangentWorld;
    float3 bitangentWorld;
    float3 frameNormalWorld = float3(0.0f);
    bool validFrame = leafValid && rangeGrassDirection(rangeGrassCompatRead(atlas, 0u, metadataRow + 6u).xyz, rootNormal) &&
                      rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
    if (validFrame) {
        // The sampled leaf is tangent-space; the authored root is world-space.
        // Blend in world space, then solve the original signed getter frame.
        float3 leafWorld;
        float3 mixedWorld;
        float3 blended;
        validFrame = rangeGrassDirection(tangentWorld * leaf.x + bitangentWorld * leaf.y +
                                         frameNormalWorld * leaf.z, leafWorld) &&
                     rangeGrassDirection(leafWorld * max(weights.x, 0.0f) +
                                         rootNormal * max(weights.y, 0.0f), mixedWorld) &&
                     rangeGrassWorldToTangent(mixedWorld, tangentWorld,
                                              bitangentWorld, frameNormalWorld, blended);
        if (validFrame) { params.surface().set_normal(float3(blended)); }
    }

    float3 emissive = float3(0.0f);
    if (textureLookupAllowed && fmod(floor(flags / 8.0f), 2.0f) > 0.5f) {
        emissive = float3(textures.emissive_color().sample(rangeGrassColorSampler, uv).rgb) * float3(params.material_constants().emissive_color());
    }
    if (validFrame) {
        emissive += rangeGrassTranslucentRim(fieldColor * baseTexture * float3(params.material_constants().base_color_tint()),
                                             rootNormal, frameNormalWorld, appearance.x);
    }
    if ((textureLookupAllowed && fmod(floor(flags / 8.0f), 2.0f) > 0.5f) || appearance.x > 0.0f) {
        params.surface().set_emissive_color(half3(emissive));
    }
}

// Continuous floor consumer. Native29 source coordinates are preserved in
// original Blender-native object XY. floor_export reflects native Y into OPS,
// then the existing OPS->RealityKit adapter maps (+Y,+Z,-X), so runtime model
// position recovers nativeXY=(-model.z,-model.x). This path never touches
// blade UV1 Height/Tone.
[[stitchable]]
void opsLaunchRangeFloorSurface(realitykit::surface_parameters params,
                                constant RangeFloorSurfaceUniforms &u)
{
    float3 modelPosition = params.geometry().model_position();
    float2 sourceXY = float2(-modelPosition.z, -modelPosition.x);
    float2 minimum = u.sourceBounds.xy;
    float2 maximum = u.sourceBounds.zw;
    // Bounds describe the authored field domain and drive normalized lookup;
    // they are not a fragment clip mask. Keep filtered edge geometry and
    // clamp the field lookup instead of creating a seam or hole.
    float2 extent = max(maximum - minimum, float2(1.0e-6f));
    float2 macroUV = clamp((sourceXY - minimum) / extent, 0.0f, 1.0f);

    float2 scaled = sourceXY * u.microMapping.xy;
    float2 rotated = float2(
        u.microMapping.z * scaled.x - u.microMapping.w * scaled.y,
        u.microMapping.w * scaled.x + u.microMapping.z * scaled.y);
    // The sampler owns repeat addressing. Keep the continuous coordinate so
    // derivatives remain valid at tile boundaries and mip selection does not
    // see an artificial seam from fract().
    float2 microUV = rotated * u.blendWeights.z;
    float3 microColor = float3(u.microColorTexture.sample(rangeFloorMicroSampler, microUV).rgb);
    float microAO = float(u.microAOTexture.sample(rangeFloorMicroSampler, microUV).r);
    float luminance = dot(microColor, float3(0.2126f, 0.7152f, 0.0722f));
    float scanT = (luminance - u.scanRange.x) / max(u.scanRange.y - u.scanRange.x, 1.0e-8f);
    if (fmod(u.materialValues.w, 2.0f) > 0.5f) scanT = clamp(scanT, 0.0f, 1.0f);
    float scanRange = mix(u.scanRange.z, u.scanRange.w, scanT);
    float aoFactor = (1.0f - u.blendWeights.y) + u.blendWeights.y * microAO;
    float3 micro = scanRange * aoFactor;
    float3 worldPalette = float3(rangeFloorManualBilinear(u.worldPaletteTexture, macroUV).rgb);
    float3 mowingTone = float3(rangeFloorManualBilinear(u.mowingToneTexture, macroUV).rgb);
    float3 macro = worldPalette * ((1.0f - u.blendWeights.x) + u.blendWeights.x * mowingTone);
    // The forest receiver field is an optional source-derived ratio overlay.
    // Packed RGBA16Float uses top-down rows and alpha validity; legacy paired
    // resources retain their historical direct sampling contract.
    if (u.forestShadowInfo.x > 0.5f) {
        float2 fieldExtent = max(u.forestShadowBounds.zw - u.forestShadowBounds.xy,
                                 float2(1.0e-6f));
        float2 fieldUV = (sourceXY - u.forestShadowBounds.xy) / fieldExtent;
        bool fieldInside = all(fieldUV >= float2(0.0f)) && all(fieldUV <= float2(1.0f));
        if (fieldInside) {
            if (u.forestShadowInfo.y > 0.5f) {
                float4 packed = rangeFloorPackedForestManualBilinear(
                    u.forestShadowFieldTexture, float2(fieldUV.x, 1.0f - fieldUV.y));
                // The packed helper returns validity-weighted alpha. Any
                // nonzero valid contribution is admitted; a 0.5 threshold
                // creates a false half-texel dark seam at filtered borders.
                if (packed.a > 1.0e-6f) { macro *= packed.rgb; }
            } else {
                float validity = rangeFloorManualBilinear(u.forestShadowMaskTexture, fieldUV).r;
                if (validity > 0.5f) {
                    float3 ratio = rangeFloorManualBilinear(u.forestShadowFieldTexture, fieldUV).rgb;
                    macro *= ratio;
                }
            }
        }
    }
    params.surface().set_base_color(half3(micro * macro));

    // A CustomMaterial surface owns every output. Preserve the imported PBR
    // attributes explicitly instead of relying on PhysicallyBasedMaterial's
    // pre-shader values to survive the surface replacement.
    auto textures = params.textures();
    // RangeLandform has no authored UV0.  Every floor image is sampled in the
    // same continuous source-derived ObjectXY coordinate used by color/AO and
    // height; UV1 remains reserved for blade Height/Tone on vegetation.
    float2 uv = microUV;
    if (u.materialFlags.z > 0.5f) {
        float roughnessInput = float(textures.roughness().sample(rangeFloorMicroSampler, uv).r);
        if (u.materialValues.w > 1.5f) roughnessInput = clamp(roughnessInput, 0.0f, 1.0f);
        float roughnessT = (roughnessInput - u.roughnessRange.x) / max(u.roughnessRange.y - u.roughnessRange.x, 1.0e-8f);
        if (u.materialValues.w > 1.5f) roughnessT = clamp(roughnessT, 0.0f, 1.0f);
        float roughness = mix(u.roughnessRange.z, u.roughnessRange.w, roughnessT);
        roughness *= params.material_constants().roughness_scale();
        params.surface().set_roughness(half(clamp(roughness, 0.0f, 1.0f)));
    } else {
        params.surface().set_roughness(half(clamp(params.material_constants().roughness_scale(), 0.0f, 1.0f)));
    }
    float metallic = params.material_constants().metallic_scale();
    if (u.materialFlags.y > 0.5f) {
        metallic *= float(textures.metallic().sample(rangeFloorMicroSampler, uv).r);
    }
    params.surface().set_metallic(half(clamp(metallic, 0.0f, 1.0f)));
    float specular = max(params.material_constants().specular_scale(), 0.0f);
    specular *= float(textures.specular().sample(rangeFloorMicroSampler, uv).r);
    params.surface().set_specular(half(specular));
    if (u.materialFlags.x > 0.5f) {
        // Grass_Tee's active normal is FineRelief Bump driven by the
        // displacement/height map. Match Blender's screen-derivative
        // Filter Width contract with three height reads: center, one
        // dFdx-sized offset, and one dFdy-sized offset. The inactive NormalGL
        // image is never consumed as a tangent normal.
        float filterWidth = clamp(u.blendWeights.w, 1.0e-4f, 1.0f);
        float h0 = float(u.heightTexture.sample(rangeFloorMicroSampler, microUV).r);
        float hx = float(u.heightTexture.sample(rangeFloorMicroSampler, microUV + dfdx(microUV) * filterWidth).r);
        float hy = float(u.heightTexture.sample(rangeFloorMicroSampler, microUV + dfdy(microUV) * filterWidth).r);
        float heightFrom = u.heightParameters.x;
        float heightSpan = max(u.heightParameters.y - heightFrom, 1.0e-8f);
        bool clampHeight = fmod(floor(u.materialValues.w / 4.0f), 2.0f) > 0.5f;
        float center = (h0 - heightFrom) / heightSpan;
        float xSample = (hx - heightFrom) / heightSpan;
        float ySample = (hy - heightFrom) / heightSpan;
        if (clampHeight) {
            center = clamp(center, 0.0f, 1.0f);
            xSample = clamp(xSample, 0.0f, 1.0f);
            ySample = clamp(ySample, 0.0f, 1.0f);
        }
        // These are screen derivatives of normalized height. Convert the
        // sampled UV derivative back into source metres before transporting
        // it through the actual floor frame.
        float dHeightDx = (xSample - center) / filterWidth;
        float dHeightDy = (ySample - center) / filterWidth;
        float3 tangentWorld;
        float3 bitangentWorld;
        float3 frameNormalWorld;
        float3 tangentNormal;
        float3 bumpedWorld;
        bool validFrame = true &&
                          rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
        if (validFrame) {
            validFrame = rangeGrassBumpToTangent(
                params.geometry().world_position(), dHeightDx, dHeightDy, max(u.heightTextureInfo.z, 1.0e-6f), u.materialValues.x,
                frameNormalWorld, tangentWorld, bitangentWorld, frameNormalWorld,
                tangentNormal, bumpedWorld);
        }
        if (validFrame) { params.surface().set_normal(float3(tangentNormal)); }
    }
    // Native Grass_Tee consumes its AO map in Base Color. Keep independent
    // surface AO neutral so the factor is not applied twice.
    params.surface().set_ambient_occlusion(half(1.0f));
    float opacity = 1.0f;
    if (u.materialFlags.w > 0.5f) {
        opacity = float(textures.opacity().sample(rangeFloorMicroSampler, uv).r);
    }
    float opacityThreshold = params.material_constants().opacity_threshold();
    opacity = opacityThreshold > 0.0f
        ? (opacity <= opacityThreshold ? 0.0f : 1.0f)
        : opacity * params.material_constants().opacity_scale();
    params.surface().set_opacity(half(opacity));
    if (u.materialValues.y > 0.5f) {
        float3 emission = float3(textures.emissive_color().sample(rangeFloorMicroSampler, uv).rgb);
        emission *= float3(params.material_constants().emissive_color().rgb);
        params.surface().set_emissive_color(half3(emission));
    }
}

// Compatibility floor consumer. The custom texture contains only the broad
// source-derived macro field; standard material slots retain tiled scan color,
// AO, roughness and the displacement height transport. Ten metadata rows
// carry native bounds,
// mapping, MapRange and blend parameters without mutable resource handles.
[[visible]]
void opsLaunchRangeFloorSurfaceCompat(realitykit::surface_parameters params)
{
    auto metadataTexture = params.textures().custom();
    constexpr uint metadataRows = 10u;
    uint metadataRow = uint(metadataTexture.get_height()) - metadataRows;
    float4 minimumRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 0u)));
    float4 maximumRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 1u)));
    float2 minimum = minimumRecord.xy;
    float2 maximum = maximumRecord.xy;
    float3 modelPosition = params.geometry().model_position();
    float2 sourceXY = float2(-modelPosition.z, -modelPosition.x);
    // The descriptor bounds are a field lookup domain, not a fragment clip
    // mask. Keep edge geometry and clamp the macro lookup to avoid seams.
    float2 uv = clamp((sourceXY - minimum) / max(maximum - minimum, float2(1.0e-6f)), 0.0f, 1.0f);
    float4 blendRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 3u)));
    float4 scanRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 4u)));
    float4 mappingRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 5u)));
    float4 flagsRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 9u)));
    // Encoding ID 1 is the only compatibility geometry contract currently
    // staged. Fail closed if a producer emits a different model-space basis;
    // silently sampling a mismatched field would place the floor incorrectly.
    if (abs(flagsRecord.x - 1.0f) > 0.5f) { discard_fragment(); return; }
    float2 scaled = sourceXY * mappingRecord.xy;
    float2 rotated = float2(mappingRecord.z * scaled.x - mappingRecord.w * scaled.y,
                             mappingRecord.w * scaled.x + mappingRecord.z * scaled.y);
    float2 microUV = rotated * blendRecord.z;
    auto textures = params.textures();
    float3 microColor = float3(textures.base_color().sample(rangeFloorMicroSampler, microUV).rgb);
    float microAO = float(textures.ambient_occlusion().sample(rangeFloorMicroSampler, microUV).r);
    float luminance = dot(microColor, float3(0.2126f, 0.7152f, 0.0722f));
    float scanT = (luminance - scanRecord.x) / max(scanRecord.y - scanRecord.x, 1.0e-8f);
    if (flagsRecord.y > 0.5f) scanT = clamp(scanT, 0.0f, 1.0f);
    float scanValue = mix(scanRecord.z, scanRecord.w, scanT);
    float aoFactor = (1.0f - blendRecord.y) + blendRecord.y * microAO;
    // The trailer is outside the macro field. The field-specific read maps
    // normalized coordinates directly to the last field texel, so no linear
    // footprint can read the metadata rows and no RGBA32Float hardware
    // filtering capability is required.
    uint fieldHeight = metadataTexture.get_height() > metadataRows ? metadataTexture.get_height() - metadataRows : 0u;
    float3 macro = float3(rangeFloorFieldManualBilinear(metadataTexture, uv, fieldHeight).rgb);
    float3 baseColor = (scanValue * aoFactor) * macro;
    params.surface().set_base_color(half3(baseColor));

    // Keep the imported PBR attributes explicit on the compatibility path as
    // well; CustomMaterial surface shaders own every output.
    // Grass_Tee's roughness image shares the same authored ObjectXY mapping
    // as color/AO/height. Keep one continuous repeat coordinate and one image
    // origin convention for every live micro map.
    float2 imageUV = microUV;
    float roughnessInput = float(textures.roughness().sample(rangeFloorMicroSampler, imageUV).r);
    float4 roughnessRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 6u)));
    float roughnessT = (roughnessInput - roughnessRecord.x) / max(roughnessRecord.y - roughnessRecord.x, 1.0e-8f);
    if (flagsRecord.z > 0.5f) roughnessT = clamp(roughnessT, 0.0f, 1.0f);
    float roughness = mix(roughnessRecord.z, roughnessRecord.w, roughnessT);
    roughness *= params.material_constants().roughness_scale();
    params.surface().set_roughness(half(roughness));
    float metallic = clamp(params.material_constants().metallic_scale(), 0.0f, 1.0f);
    metallic *= float(textures.metallic().sample(rangeFloorMicroSampler, imageUV).r);
    params.surface().set_metallic(half(metallic));
    float specular = max(params.material_constants().specular_scale(), 0.0f);
    specular *= float(textures.specular().sample(rangeFloorMicroSampler, imageUV).r);
    params.surface().set_specular(half(specular));
    // The standard normal slot carries the serialized displacement map on
    // compatibility devices. Reconstruct the active source Bump in the
    // model-space micro coordinate; this does not reinterpret inactive
    // NormalGL as a tangent normal.
    float4 dimensionsRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 2u)));
    float4 heightRangeRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 7u)));
    float4 heightInfoRecord = float4(metadataTexture.read(uint2(0u, metadataRow + 8u)));
    float filterWidth = clamp(dimensionsRecord.z, 1.0e-4f, 1.0f);
    float h0 = float(textures.normal().sample(rangeFloorMicroSampler, microUV).r);
    float hx = float(textures.normal().sample(rangeFloorMicroSampler, microUV + dfdx(microUV) * filterWidth).r);
    float hy = float(textures.normal().sample(rangeFloorMicroSampler, microUV + dfdy(microUV) * filterWidth).r);
    float heightSpan = max(heightRangeRecord.y - heightRangeRecord.x, 1.0e-8f);
    float center = (h0 - heightRangeRecord.x) / heightSpan;
    float xSample = (hx - heightRangeRecord.x) / heightSpan;
    float ySample = (hy - heightRangeRecord.x) / heightSpan;
    if (flagsRecord.w > 0.5f) {
        center = clamp(center, 0.0f, 1.0f);
        xSample = clamp(xSample, 0.0f, 1.0f);
        ySample = clamp(ySample, 0.0f, 1.0f);
    }
    float dHeightDx = (xSample - center) / filterWidth;
    float dHeightDy = (ySample - center) / filterWidth;
    float3 tangentWorld;
    float3 bitangentWorld;
    float3 frameNormalWorld;
    float3 tangentNormal;
    float3 bumpedWorld;
    bool validFrame = true &&
                      rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
    if (validFrame) {
        validFrame = rangeGrassBumpToTangent(
            params.geometry().world_position(), dHeightDx, dHeightDy, max(heightInfoRecord.z, 1.0e-6f), heightInfoRecord.w,
            frameNormalWorld, tangentWorld, bitangentWorld, frameNormalWorld,
            tangentNormal, bumpedWorld);
    }
    if (validFrame) { params.surface().set_normal(float3(tangentNormal)); }
    // The source AO map is already consumed above in Base Color.
    params.surface().set_ambient_occlusion(half(1.0f));
    float opacity = float(textures.opacity().sample(rangeFloorMicroSampler, imageUV).r);
    float opacityThreshold = params.material_constants().opacity_threshold();
    opacity = opacityThreshold > 0.0f
        ? (opacity <= opacityThreshold ? 0.0f : 1.0f)
        : opacity * params.material_constants().opacity_scale();
    params.surface().set_opacity(half(opacity));
    float3 emission = float3(textures.emissive_color().sample(rangeFloorMicroSampler, imageUV).rgb);
    emission *= float3(params.material_constants().emissive_color().rgb);
    params.surface().set_emissive_color(half3(emission));
}


// Shared live consumer for Fairway/Rough/Green/Fringe/Bunker.  The map roles
// are explicit: baseColor, roughness, ambientOcclusion and the active height
// image are sampled at one continuous source-derived point coordinate.  The
// source NormalGL image is intentionally not substituted for the active
// FineRelief turf closure.  Bunker uses its owner-local Generated frame and
// the active NormalGL image in the standard normal slot; the authored height
// mix remains an explicit calibration residual rather than being silently
// substituted into that slot.
template <typename ForestElement>
static void opsLaunchRangeFloorLive3DBody(
    realitykit::surface_parameters params,
    thread const RangeLiveFloorNumericUniforms &u,
    bool prelightWitness,
    bool neutralNormal,
    texture2d<ForestElement> forestShadowFieldTexture,
    texture2d<ForestElement> forestShadowMaskTexture)
{
    float3 modelPosition = params.geometry().model_position();
    float3 worldPosition = params.geometry().world_position();
    // Native29 Q inverse: Native XYZ = (-RK.z, -RK.x, RK.y).  This explicit
    // world-position route remains valid when a floor mesh is instanced under
    // a non-identity root; no independently normalized AABB is used.
    float3 sourceXYZ = float3(-worldPosition.z, -worldPosition.x, worldPosition.y);
    float2 sourceXY = sourceXYZ.xy;
    // sourceBoundsNative is a provenance/coverage diagnostic, not a shader
    // clip volume.  Owners can share this material while their evaluated
    // world bounds extend beyond the descriptor union; clipping here would
    // create edge holes.  Producer frustum/cell admission owns visibility.

    // Broad/mowing operators consume world-space Native XYZ, while the
    // source image Mapping node consumes the owner's local POINT coordinate.
    // Recover that local Native frame from the imported Q-encoded model
    // position so translated/non-uniform owners (notably Rough) do not shift
    // their tiled image lookup with the world origin.
    float3 objectNative = float3(-modelPosition.z, -modelPosition.x, modelPosition.y);
    bool isTee = u.sourceZAndKind.z > 2.5f && u.sourceZAndKind.z < 3.5f;
    bool isBunker = u.sourceZAndKind.z > 0.5f && !isTee;
    bool isPocketBeach = u.sourceZAndKind.z > 1.5f;
    // Blender Generated is object-local normalized XYZ.  The runtime carries
    // the measured Native object bounds in sourceBounds/sourceZAndKind for
    // Bunker resources; turf keeps its authored local POINT coordinates.
    float3 generated = float3(
        clamp((objectNative.x - u.sourceBounds.x) / max(u.sourceBounds.z - u.sourceBounds.x, 1.0e-6f), 0.0f, 1.0f),
        clamp((objectNative.y - u.sourceBounds.y) / max(u.sourceBounds.w - u.sourceBounds.y, 1.0e-6f), 0.0f, 1.0f),
        clamp((objectNative.z - u.sourceZAndKind.x) / max(u.sourceZAndKind.y - u.sourceZAndKind.x, 1.0e-6f), 0.0f, 1.0f));
    // Bunker has two distinct source coordinate contracts: Grain/Rake use
    // Generated, while every PBR image socket uses TexCoord.Object through
    // the .82 POINT mapping.  Sampling all roles from normalized Generated
    // makes distant owners phase-shift and cannot reproduce the source map.
    float2 imageScaled = objectNative.xy * u.mapping.xy;
    float2 imageMapped = float2(
        u.mapping.z * imageScaled.x - u.mapping.w * imageScaled.y,
        u.mapping.w * imageScaled.x + u.mapping.z * imageScaled.y);
    float2 imageUV = isBunker ? imageMapped : imageMapped * max(u.weights.z, 1.0f);
    float2 microUV = imageUV;
    auto textures = params.textures();
    float3 imageColor = float3(textures.base_color().sample(rangeFloorMicroSampler, microUV).rgb);
    float imageAO = float(textures.ambient_occlusion().sample(rangeFloorMicroSampler, microUV).r);
    float imageRoughness = float(textures.roughness().sample(rangeFloorMicroSampler, microUV).r);
    float3 surfaceColor = imageColor;
    float roughness = imageRoughness;

    if (!isBunker) {
        float scan = rangeLiveMapRange(
            dot(imageColor, float3(0.2126f, 0.7152f, 0.0722f)), u.scanRange, u.flags.x > 0.5f);
        float ao = mix(1.0f, imageAO, clamp(u.weights.y, 0.0f, 1.0f));
        float broadNoise = rangeLiveFBM(sourceXYZ, u.noise);
        float3 broadTone = rangeLiveRamp(broadNoise, u.broad0, u.broad1);
        float mowingNoise = rangeLiveSourceWave(sourceXYZ, u);
        float3 mowingTone = rangeLiveRamp(mowingNoise, u.mowing0, u.mowing1);
        float teeJoin = rangeGrassTeeJoin(sourceXYZ.x, u.teeJoinRange, u.teeJoinSemantics);
        float3 teePalette = mix(u.teeColor0.rgb, u.teeColor1.rgb, teeJoin);
        float3 worldPalette = isTee ? teePalette : u.worldPalette.rgb;
        float3 macro = worldPalette * broadTone *
            mix(float3(1.0f), mowingTone, clamp(u.weights.x, 0.0f, 1.0f));
        // The source closure uses the tiled image only through its
        // ScanLuminance/MapRange scalar.  Reintroducing imageColor here
        // would multiply the full fine RGB branch a second time and erase the
        // accepted macro+live-fine equation.
        surfaceColor = scan * ao * macro;
        roughness = rangeLiveMapRange(imageRoughness, u.roughnessRange, u.flags.y > 0.5f);
    } else {
        float grainNoise = rangeLiveFBM(generated, u.noise);
        float3 grainTone = rangeLiveRamp(grainNoise, u.bunkerGrain0, u.bunkerGrain1);
        // Ordered source closure: every captured Bunker MixRGB in the active
        // terminal is MULTIPLY.  RakeMix is Fac=.1, PBR tint is Fac=.42,
        // SurfaceMix is Fac=.28, and Slope/Depth are Fac=1.  A plain lerp
        // would incorrectly discard the first image/closure input.
        float3 tinted = rangeLiveMultiplyMix(imageColor, float3(1.0f, 0.88f, 0.68f), 0.42f);
        float3 surfaceMixed = rangeLiveMultiplyMix(tinted, grainTone, u.bunkerMix.z);
        float3 sourceNormalNative = normalize(float3(-params.geometry().normal().z,
                                                      -params.geometry().normal().x,
                                                       params.geometry().normal().y));
        float slopeShade = rangeLiveMapRange(sourceNormalNative.z, u.roughnessRange, true);
        float depthShade = rangeLiveMapRange(sourceXYZ.z, u.heightRange, true);
        // GrainMix is retained for the HeightMix provenance but is not on the
        // active Base Color path. SlopeMix and DepthMix multiply the previous
        // color by their scalar shades at Fac=1.
        surfaceColor = surfaceMixed * slopeShade * depthShade;
        roughness = clamp(imageRoughness, 0.0f, 1.0f);
        if (isPocketBeach) {
            // PocketBeach appends the captured Native-Z DampSand MULTIPLY
            // after the shared Bunker terminal.  Apply it before the complete
            // surface is committed; the old post-return block was unreachable
            // and referenced a nonexistent `graded` value.
            float pocketWet = clamp((sourceXYZ.z + 15.2f) / 2.5f, 0.0f, 1.0f);
            surfaceColor *= mix(0.5f, 1.0f, pocketWet);
        }
    }
    // Source turf is a field-ground receiver when its typed binding carries
    // the forest overlay. Apply the same unclipped ratio/mask contract as the
    // Grass_Tee consumer; bunker and pocket-beach records leave this disabled.
    if (u.forestShadowInfo.x > 0.5f) {
        float2 fieldExtent = max(u.forestShadowBounds.zw - u.forestShadowBounds.xy,
                                 float2(1.0e-6f));
        float2 fieldUV = (sourceXY - u.forestShadowBounds.xy) / fieldExtent;
        bool fieldInside = all(fieldUV >= float2(0.0f)) && all(fieldUV <= float2(1.0f));
        if (fieldInside) {
            if (u.forestShadowInfo.y > 0.5f) {
                float4 packed = rangeFloorPackedForestManualBilinear(
                    forestShadowFieldTexture, float2(fieldUV.x, 1.0f - fieldUV.y));
                if (packed.a > 1.0e-6f) { surfaceColor *= packed.rgb; }
            } else {
                float validity = rangeFloorManualBilinear(forestShadowMaskTexture, fieldUV).r;
                if (validity > 0.5f) {
                    surfaceColor *= rangeFloorManualBilinear(forestShadowFieldTexture, fieldUV).rgb;
                }
            }
        }
    }
    if (prelightWitness) {
        // Diagnostic-only output: preserve the exact source color equation
        // through forest multiplication, then isolate that emission from
        // RealityKit lighting/normal response. The caller gates this shader
        // to the authenticated landform slots in DEBUG Simulator builds.
        params.surface().set_base_color(half3(float3(0.0f)));
        params.surface().set_emissive_color(half3(surfaceColor));
        params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
        params.surface().set_roughness(half(1.0f));
        params.surface().set_metallic(half(0.0f));
        params.surface().set_specular(half(0.0f));
        params.surface().set_clearcoat(half(0.0f));
        params.surface().set_ambient_occlusion(half(1.0f));
        params.surface().set_opacity(half(1.0f));
        return;
    }
    params.surface().set_base_color(half3(surfaceColor));
    params.surface().set_roughness(half(clamp(roughness * params.material_constants().roughness_scale(), 0.0f, 1.0f)));
    params.surface().set_metallic(half(clamp(params.material_constants().metallic_scale(), 0.0f, 1.0f)));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));
    // Source AO is already multiplied into turf Base Color. Keep the surface
    // AO neutral to avoid applying that authored factor a second time.
    params.surface().set_ambient_occlusion(half(1.0f));

    if (neutralNormal) {
        // The neutral-normal diagnostic preserves every evaluated source
        // value above, but deliberately bypasses both imported TBN and the
        // height/Bump derivative solve. It is selected only by the private
        // authenticated constant-transport witness.
        params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
        if (isBunker) {
            params.surface().set_opacity(half(params.material_constants().opacity_scale()));
        } else {
            float opacity = u.flags.w > 0.5f ? float(textures.opacity().sample(rangeFloorMicroSampler, microUV).r) : 1.0f;
            float threshold = params.material_constants().opacity_threshold();
            opacity = threshold > 0.0f ? (opacity <= threshold ? 0.0f : 1.0f) :
                opacity * params.material_constants().opacity_scale();
            params.surface().set_opacity(half(opacity));
        }
        params.surface().set_emissive_color(half3(float3(0.0f)));
        return;
    }

    // Height is transported through the standard normal slot. Use the actual
    // imported TBN and determinant-preserving source Bump helper, including
    // screen-derivative filter width and authored strength/distance.
    float filterWidth = clamp(u.bump.z, 1.0e-4f, 1.0f);
    if (isBunker) {
        // The standard normal slot carries the active NormalGL image.  The
        // otherwise-unused emissive texture slot carries the authored
        // Displacement scalar, allowing the source HeightMix/Bump closure to
        // remain executable without an arbitrary primvar or a second custom
        // texture table.  The shader writes emissive zero below, so this is a
        // transport slot only.
        float3 encoded = float3(textures.normal().sample(rangeFloorMicroSampler, microUV).rgb);
        // NormalMap strength is applied to the filtered raw three-channel
        // decode before normalization. Its source spherical tangent frame
        // remains a separate qualification; this preserves the native input.
        float normalStrength = clamp(u.bump.x, 0.0f, 1.0f);
        float3 decodedNormal = float3(realitykit::unpack_normal(half3(encoded)));
        decodedNormal.xy *= normalStrength;
        decodedNormal.z = mix(1.0f, decodedNormal.z, normalStrength);
        float3 sourceTangentNormal;
        if (!rangeGrassDirection(decodedNormal, sourceTangentNormal)) {
            sourceTangentNormal = float3(0.0f, 0.0f, 1.0f);
        }
        float displacement0 = float(textures.emissive_color().sample(rangeFloorMicroSampler, microUV).r);
        float displacementX = float(textures.emissive_color().sample(
            rangeFloorMicroSampler, microUV + dfdx(microUV) * filterWidth).r);
        float displacementY = float(textures.emissive_color().sample(
            rangeFloorMicroSampler, microUV + dfdy(microUV) * filterWidth).r);
        float3 generatedX = generated + dfdx(generated) * filterWidth;
        float3 generatedY = generated + dfdy(generated) * filterWidth;
        float height0 = rangeLiveBunkerHeight(generated, displacement0, u);
        float heightX = rangeLiveBunkerHeight(generatedX, displacementX, u);
        float heightY = rangeLiveBunkerHeight(generatedY, displacementY, u);
        float dHeightDx = (heightX - height0) / filterWidth;
        float dHeightDy = (heightY - height0) / filterWidth;

        // Keep the bumped input separate from the original setter basis.
        // Projecting through the perturbed input itself erases a NormalMap
        // whenever the height derivative is zero.
        float3 tangentWorld;
        float3 bitangentWorld;
        float3 frameNormalWorld;
        float3 sourceNormalWorld;
        bool validFrame = rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
        float3 bunkerNormal = sourceTangentNormal;
        if (validFrame) {
            validFrame = rangeGrassDirection(
                tangentWorld * sourceTangentNormal.x + bitangentWorld * sourceTangentNormal.y +
                frameNormalWorld * sourceTangentNormal.z, sourceNormalWorld);
            float3 mixedWorld;
            float3 bumpedTangent;
            validFrame = validFrame && rangeGrassBumpToTangent(
                params.geometry().world_position(), dHeightDx, dHeightDy,
                max(u.bump.y, 1.0e-6f), u.bump.w, sourceNormalWorld,
                tangentWorld, bitangentWorld, frameNormalWorld, bumpedTangent, mixedWorld);
            if (validFrame) { bunkerNormal = bumpedTangent; }
        }
        float3 bunkerNormalUnit;
        if (!rangeGrassDirection(bunkerNormal, bunkerNormalUnit)) {
            bunkerNormalUnit = sourceTangentNormal;
        }
        params.surface().set_normal(float3(bunkerNormalUnit));
        float opacity = params.material_constants().opacity_scale();
        params.surface().set_opacity(half(opacity));
        params.surface().set_emissive_color(half3(float3(0.0f)));
        return;
    }
    float h0 = float(textures.normal().sample(rangeFloorMicroSampler, microUV).r);
    float hx = float(textures.normal().sample(rangeFloorMicroSampler, microUV + dfdx(microUV) * filterWidth).r);
    float hy = float(textures.normal().sample(rangeFloorMicroSampler, microUV + dfdy(microUV) * filterWidth).r);
    float center = rangeLiveMapRange(h0, u.heightRange, u.flags.z > 0.5f);
    float xSample = rangeLiveMapRange(hx, u.heightRange, u.flags.z > 0.5f);
    float ySample = rangeLiveMapRange(hy, u.heightRange, u.flags.z > 0.5f);
    float dHeightDx = (xSample - center) / filterWidth;
    float dHeightDy = (ySample - center) / filterWidth;
    // CustomMaterial owns the complete surface output.  Start from the
    // neutral tangent normal so a missing/degenerate imported TBN or an
    // ill-conditioned Bump solve cannot leave the height transport slot
    // interpreted as an unset normal.
    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    float3 tangentWorld;
    float3 bitangentWorld;
    float3 frameNormalWorld;
    float3 tangentNormal;
    float3 bumpedWorld;
    bool validFrame = true &&
                      rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
    if (validFrame) {
        validFrame = rangeGrassBumpToTangent(
            params.geometry().world_position(), dHeightDx, dHeightDy, max(u.bump.y, 1.0e-6f), u.bump.x,
            frameNormalWorld, tangentWorld, bitangentWorld, frameNormalWorld,
            tangentNormal, bumpedWorld);
    }
    if (validFrame) { params.surface().set_normal(float3(tangentNormal)); }
    float opacity = u.flags.w > 0.5f ? float(textures.opacity().sample(rangeFloorMicroSampler, microUV).r) : 1.0f;
    float threshold = params.material_constants().opacity_threshold();
    opacity = threshold > 0.0f ? (opacity <= threshold ? 0.0f : 1.0f) :
        opacity * params.material_constants().opacity_scale();
    params.surface().set_opacity(half(opacity));
    params.surface().set_emissive_color(half3(float3(0.0f)));
}

[[stitchable]]
void opsLaunchRangeFloorLive3D(realitykit::surface_parameters params,
                               constant RangeLiveFloorSurfaceUniforms &u)
{
    const RangeLiveFloorNumericUniforms numeric = rangeLiveNumericUniforms(u);
    opsLaunchRangeFloorLive3DBody(
        params, numeric, false, false, u.forestShadowFieldTexture, u.forestShadowMaskTexture);
}

[[stitchable]]
void opsLaunchRangeFloorPrelightColorWitness(realitykit::surface_parameters params,
                                             constant RangeLiveFloorSurfaceUniforms &u)
{
    const RangeLiveFloorNumericUniforms numeric = rangeLiveNumericUniforms(u);
    opsLaunchRangeFloorLive3DBody(
        params, numeric, true, false, u.forestShadowFieldTexture, u.forestShadowMaskTexture);
}

constant float4 rangeFloorPrelightConstants0 [[function_constant(0)]];
constant float4 rangeFloorPrelightConstants1 [[function_constant(1)]];
constant float4 rangeFloorPrelightConstants2 [[function_constant(2)]];
constant float4 rangeFloorPrelightConstants3 [[function_constant(3)]];
constant float4 rangeFloorPrelightConstants4 [[function_constant(4)]];
constant float4 rangeFloorPrelightConstants5 [[function_constant(5)]];
constant float4 rangeFloorPrelightConstants6 [[function_constant(6)]];
constant float4 rangeFloorPrelightConstants7 [[function_constant(7)]];
constant float4 rangeFloorPrelightConstants8 [[function_constant(8)]];
constant float4 rangeFloorPrelightConstants9 [[function_constant(9)]];
constant float4 rangeFloorPrelightConstants10 [[function_constant(10)]];
constant float4 rangeFloorPrelightConstants11 [[function_constant(11)]];
constant float4 rangeFloorPrelightConstants12 [[function_constant(12)]];
constant float4 rangeFloorPrelightConstants13 [[function_constant(13)]];
constant float4 rangeFloorPrelightConstants14 [[function_constant(14)]];
constant float4 rangeFloorPrelightConstants15 [[function_constant(15)]];
constant float4 rangeFloorPrelightConstants16 [[function_constant(16)]];
constant float4 rangeFloorPrelightConstants17 [[function_constant(17)]];
constant float4 rangeFloorPrelightConstants18 [[function_constant(18)]];
constant float4 rangeFloorPrelightConstants19 [[function_constant(19)]];
constant float4 rangeFloorPrelightConstants20 [[function_constant(20)]];
constant float4 rangeFloorPrelightConstants21 [[function_constant(21)]];
constant float4 rangeFloorPrelightConstants22 [[function_constant(22)]];
constant float4 rangeFloorPrelightConstants23 [[function_constant(23)]];
constant float4 rangeFloorPrelightConstants24 [[function_constant(24)]];
constant float4 rangeFloorPrelightConstants25 [[function_constant(25)]];
constant float4 rangeFloorPrelightConstants26 [[function_constant(26)]];
constant float4 rangeFloorPrelightConstants27 [[function_constant(27)]];

static RangeLiveFloorNumericUniforms rangeFloorPrelightConstantsUniforms()
{
    RangeLiveFloorNumericUniforms u;
    u.sourceBounds = rangeFloorPrelightConstants0;
    u.sourceZAndKind = rangeFloorPrelightConstants1;
    u.mapping = rangeFloorPrelightConstants2;
    u.worldMapping = rangeFloorPrelightConstants3;
    u.worldPalette = rangeFloorPrelightConstants4;
    u.noise = rangeFloorPrelightConstants5;
    u.wave = rangeFloorPrelightConstants6;
    u.scanRange = rangeFloorPrelightConstants7;
    u.roughnessRange = rangeFloorPrelightConstants8;
    u.heightRange = rangeFloorPrelightConstants9;
    u.bump = rangeFloorPrelightConstants10;
    u.weights = rangeFloorPrelightConstants11;
    u.flags = rangeFloorPrelightConstants12;
    u.broad0 = rangeFloorPrelightConstants13;
    u.broad1 = rangeFloorPrelightConstants14;
    u.mowing0 = rangeFloorPrelightConstants15;
    u.mowing1 = rangeFloorPrelightConstants16;
    u.bunkerColor0 = rangeFloorPrelightConstants17;
    u.bunkerColor1 = rangeFloorPrelightConstants18;
    u.bunkerGrain0 = rangeFloorPrelightConstants19;
    u.bunkerGrain1 = rangeFloorPrelightConstants20;
    u.bunkerMix = rangeFloorPrelightConstants21;
    u.forestShadowBounds = rangeFloorPrelightConstants22;
    u.forestShadowInfo = rangeFloorPrelightConstants23;
    u.teeJoinRange = rangeFloorPrelightConstants24;
    u.teeJoinSemantics = rangeFloorPrelightConstants25;
    u.teeColor0 = rangeFloorPrelightConstants26;
    u.teeColor1 = rangeFloorPrelightConstants27;
    return u;
}

static bool rangeFloorPrelightConstantsFinite(float4 value)
{
    const uint4 bits = as_type<uint4>(value);
    const uint exponentMask = 0x7f800000u;
    return all((bits & exponentMask) != uint4(exponentMask));
}

static void rangeFloorPrelightChecksumAdd(thread uint &first,
                                          thread uint &second,
                                          float4 value)
{
    const uint4 bits = as_type<uint4>(value);
    const uint prime = 16777619u;
    first = (first ^ bits.x) * prime;
    second = (second ^ bits.x) * prime;
    first = (first ^ bits.y) * prime;
    second = (second ^ bits.y) * prime;
    first = (first ^ bits.z) * prime;
    second = (second ^ bits.z) * prime;
    first = (first ^ bits.w) * prime;
    second = (second ^ bits.w) * prime;
}

static bool rangeFloorPrelightTokenLane(float value, thread uint &lane)
{
    const uint bits = as_type<uint>(value);
    const uint exponentMask = 0x7f800000u;
    if ((bits & exponentMask) == exponentMask || value < 0.0f || value > 65535.0f) {
        return false;
    }
    const uint integer = uint(value);
    if (float(integer) != value) { return false; }
    lane = integer;
    return true;
}

static bool rangeFloorPrelightConstantsTokenMatches(
    realitykit::surface_parameters params)
{
    const float4 expected = params.uniforms().custom_parameter();
    uint lane0, lane1, lane2, lane3;
    if (!rangeFloorPrelightTokenLane(expected.x, lane0) ||
        !rangeFloorPrelightTokenLane(expected.y, lane1) ||
        !rangeFloorPrelightTokenLane(expected.z, lane2) ||
        !rangeFloorPrelightTokenLane(expected.w, lane3)) {
        return false;
    }
    uint first = 2166136261u;
    uint second = 0x9e3779b9u;
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants0);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants1);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants2);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants3);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants4);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants5);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants6);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants7);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants8);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants9);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants10);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants11);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants12);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants13);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants14);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants15);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants16);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants17);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants18);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants19);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants20);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants21);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants22);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants23);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants24);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants25);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants26);
    rangeFloorPrelightChecksumAdd(first, second, rangeFloorPrelightConstants27);
    return first == (lane0 | (lane1 << 16)) &&
           second == (lane2 | (lane3 << 16));
}

static void rangeFloorPrelightDiagnosticOutput(realitykit::surface_parameters params,
                                               float3 color)
{
    params.surface().set_base_color(half3(float3(0.0f)));
    params.surface().set_emissive_color(half3(color));
    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    params.surface().set_roughness(half(1.0f));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_specular(half(0.0f));
    params.surface().set_clearcoat(half(0.0f));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(1.0f));
}

static void rangeFloorConstantsWitness(realitykit::surface_parameters params,
                                       bool prelightWitness,
                                       bool neutralNormal)
{
    if (!rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants0) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants1) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants2) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants3) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants4) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants5) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants6) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants7) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants8) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants9) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants10) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants11) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants12) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants13) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants14) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants15) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants16) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants17) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants18) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants19) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants20) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants21) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants22) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants23) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants24) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants25) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants26) ||
        !rangeFloorPrelightConstantsFinite(rangeFloorPrelightConstants27)) {
        rangeFloorPrelightDiagnosticOutput(params, float3(1.0f, 0.0f, 0.0f));
        return;
    }
    if (!rangeFloorPrelightConstantsTokenMatches(params)) {
        rangeFloorPrelightDiagnosticOutput(params, float3(1.0f, 0.0f, 1.0f));
        return;
    }
    const RangeLiveFloorNumericUniforms numeric = rangeFloorPrelightConstantsUniforms();
    const auto residentAO = params.textures().ambient_occlusion();
    opsLaunchRangeFloorLive3DBody(
        params, numeric, prelightWitness, neutralNormal, residentAO, residentAO);
}

// Production NORMAL transport for unshadowed live floor families and the
// authenticated Grass_Tee constructor. This entry intentionally shares the
// exact numeric reconstruction and complete Source body with the diagnostic
// constants witnesses, but has no token check or diagnostic output. The host
// binds zero forest lanes for this variant; AO is a harmless texture argument
// because the shared body only reads forest textures when those lanes are set.
[[stitchable]]
void opsLaunchRangeFloorLive3DConstants(realitykit::surface_parameters params)
{
    const RangeLiveFloorNumericUniforms numeric = rangeFloorPrelightConstantsUniforms();
    const auto residentAO = params.textures().ambient_occlusion();
    opsLaunchRangeFloorLive3DBody(
        params, numeric, false, false, residentAO, residentAO);
}

[[stitchable]]
void opsLaunchRangeFloorPrelightConstantsWitness(realitykit::surface_parameters params)
{
    rangeFloorConstantsWitness(params, true, false);
}

[[stitchable]]
void opsLaunchRangeFloorLitConstantsWitness(realitykit::surface_parameters params)
{
    rangeFloorConstantsWitness(params, false, false);
}

[[stitchable]]
void opsLaunchRangeFloorLitNeutralNormalConstantsWitness(realitykit::surface_parameters params)
{
    rangeFloorConstantsWitness(params, false, true);
}

[[stitchable]]
void opsLaunchRangeFloorCoverageWitness(realitykit::surface_parameters params,
                                        constant RangeLiveFloorSurfaceUniforms &u)
{
    // Coverage-only diagnostic: this deliberately does not read the source
    // field, surface color, UVs, forest overlay, or lighting inputs. The
    // authenticated Scene/loader policy gates this shader to the intended
    // native floor parts in DEBUG Simulator builds.
    params.surface().set_base_color(half3(float3(0.0f)));
    params.surface().set_emissive_color(half3(float3(1.0f, 0.0f, 1.0f)));
    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    params.surface().set_roughness(half(1.0f));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_specular(half(0.0f));
    params.surface().set_clearcoat(half(0.0f));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(1.0f));
}

[[stitchable]]
void opsLaunchRangeFloorWorldPaletteWitness(realitykit::surface_parameters params,
                                            constant RangeLiveFloorSurfaceUniforms &u)
{
    // Palette-only diagnostic: read only the already-bound CPU worldPalette
    // lane. The authenticated Scene/loader policy gates this shader to the
    // intended native floor parts in DEBUG Simulator builds.
    params.surface().set_base_color(half3(float3(0.0f)));
    params.surface().set_emissive_color(half3(u.worldPalette.rgb));
    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    params.surface().set_roughness(half(1.0f));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_specular(half(0.0f));
    params.surface().set_clearcoat(half(0.0f));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(1.0f));
}

static float3 rangeFloorWorldPaletteClassification(float3 palette)
{
    const float3 rough = float3(0.057f, 0.128f, 0.030f);
    const float3 fairway = float3(0.075f, 0.171f, 0.039f);
    const uint3 paletteBits = as_type<uint3>(palette);
    const uint exponentMask = 0x7f800000u;
    if ((paletteBits.x & exponentMask) == exponentMask ||
        (paletteBits.y & exponentMask) == exponentMask ||
        (paletteBits.z & exponentMask) == exponentMask) {
        return float3(1.0f, 0.0f, 0.0f); // nonfinite
    } else if (fabs(palette.x) <= 1.0e-8f &&
               fabs(palette.y) <= 1.0e-8f &&
               fabs(palette.z) <= 1.0e-8f) {
        return float3(0.0f, 0.0f, 1.0f); // near-zero
    } else if (all(fabs(palette - rough) <= float3(1.0e-5f)) ||
               all(fabs(palette - fairway) <= float3(1.0e-5f))) {
        return float3(0.0f, 1.0f, 0.0f); // expected Rough/Fairway
    }
    return float3(1.0f, 1.0f, 0.0f); // other finite
}

[[stitchable]]
void opsLaunchRangeFloorWorldPaletteClassificationWitness(
    realitykit::surface_parameters params,
    constant RangeLiveFloorSurfaceUniforms &u)
{
    // Palette classification diagnostic: the only payload read is the
    // already-bound worldPalette RGB lane. The bright category colors are
    // diagnostic labels, never a Source color or production palette gain.
    const float3 categoryColor = rangeFloorWorldPaletteClassification(u.worldPalette.rgb);
    params.surface().set_base_color(half3(float3(0.0f)));
    params.surface().set_emissive_color(half3(categoryColor));
    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    params.surface().set_roughness(half(1.0f));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_specular(half(0.0f));
    params.surface().set_clearcoat(half(0.0f));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(1.0f));
}

[[visible]]
void opsLaunchRangeFloorWorldPaletteLegacyWitness(realitykit::surface_parameters params)
{
    // Documented CustomMaterial.custom.value transport diagnostic. The
    // private Swift branch writes only the prepared worldPalette float4 into
    // this generic lane; no typed RangeLiveFloorSurfaceUniforms are bound.
    const float3 categoryColor =
        rangeFloorWorldPaletteClassification(params.uniforms().custom_parameter().rgb);
    params.surface().set_base_color(half3(float3(0.0f)));
    params.surface().set_emissive_color(half3(categoryColor));
    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    params.surface().set_roughness(half(1.0f));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_specular(half(0.0f));
    params.surface().set_clearcoat(half(0.0f));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(1.0f));
}

// Source-qualified leaf color closure. This stays separate from the floor field
// ABI and is only constructed by Swift when an explicit sourceRandom scalar is
// present in the manifest. It is a diagnostic-capable path; absent identity
// data fails closed in RangeTreeLeafMaterialRuntime.
struct RangeTreeLeafSurfaceUniforms {
    float4 hsv;            // hue offset, saturation, value, explicit sourceRandom
    float4 noise;          // scale, detail, roughness, lacunarity
    float4 darken;         // amount, variation, darken ramp position 0, 1
    float4 colorRamp;      // camera ramp position 0, position 1, output 0, output 1
    float4 multiplyColor;  // source Mix MULTIPLY B
    float4 blendColor;     // source Mix COLOR B
    float4 uvTransform;    // uv index, scaleX, scaleY, reserved
    float4 uvTransform2;   // offsetX, offsetY, cos(rotation), sin(rotation)
    float4 mapFlags;       // normal, roughness, metallic, opacity
    float4 emissionFlags;  // x = authored emission map present, w = typed leaf marker
};

static uint rangeLeafRotl(uint value, uint shift)
{
    return (value << shift) | (value >> (32u - shift));
}

static uint rangeLeafHash3(int3 coordinate)
{
    uint a = 0xDEADBEEFu + 25u;
    uint b = a;
    uint c = a;
    c += uint(coordinate.z); b += uint(coordinate.y); a += uint(coordinate.x);
    c ^= b; c -= rangeLeafRotl(b, 14u);
    a ^= c; a -= rangeLeafRotl(c, 11u);
    b ^= a; b -= rangeLeafRotl(a, 25u);
    c ^= b; c -= rangeLeafRotl(b, 16u);
    a ^= c; a -= rangeLeafRotl(c, 4u);
    b ^= a; b -= rangeLeafRotl(a, 14u);
    c ^= b; c -= rangeLeafRotl(b, 24u);
    return c;
}

static float rangeLeafFade(float x)
{
    return x * x * x * (x * (x * 6.0f - 15.0f) + 10.0f);
}

static float rangeLeafGrad(uint hashValue, float3 d)
{
    uint h = hashValue & 15u;
    float u = h < 8u ? d.x : d.y;
    float v = h < 4u ? d.y : ((h == 12u || h == 14u) ? d.x : d.z);
    return ((h & 1u) != 0u ? -u : u) + ((h & 2u) != 0u ? -v : v);
}

static float rangeLeafPerlin(float3 point)
{
    int3 base = int3(floor(point));
    float3 f = point - float3(base);
    float3 fade = float3(rangeLeafFade(f.x), rangeLeafFade(f.y), rangeLeafFade(f.z));
    float v000 = rangeLeafGrad(rangeLeafHash3(base + int3(0,0,0)), f - float3(0,0,0));
    float v100 = rangeLeafGrad(rangeLeafHash3(base + int3(1,0,0)), f - float3(1,0,0));
    float v010 = rangeLeafGrad(rangeLeafHash3(base + int3(0,1,0)), f - float3(0,1,0));
    float v110 = rangeLeafGrad(rangeLeafHash3(base + int3(1,1,0)), f - float3(1,1,0));
    float v001 = rangeLeafGrad(rangeLeafHash3(base + int3(0,0,1)), f - float3(0,0,1));
    float v101 = rangeLeafGrad(rangeLeafHash3(base + int3(1,0,1)), f - float3(1,0,1));
    float v011 = rangeLeafGrad(rangeLeafHash3(base + int3(0,1,1)), f - float3(0,1,1));
    float v111 = rangeLeafGrad(rangeLeafHash3(base + int3(1,1,1)), f - float3(1,1,1));
    float x0 = mix(v000, v100, fade.x);
    float x1 = mix(v010, v110, fade.x);
    float x2 = mix(v001, v101, fade.x);
    float x3 = mix(v011, v111, fade.x);
    return mix(mix(x0, x1, fade.y), mix(x2, x3, fade.y), fade.z);
}

static float rangeLeafSNoise(float3 point)
{
    // Metal select(a,b,mask) chooses b when mask is true.  Blender's
    // fmod correction adds 0.5 only for very large coordinates; keep the
    // ordinary path at zero so the CPU/Cycles oracle and shader agree.
    float3 corrected = select(float3(0.0f), float3(0.5f), abs(point) >= float3(1000000.0f));
    return 0.982f * rangeLeafPerlin(fmod(point, float3(100000.0f)) + corrected);
}

static float rangeLeafFBM(float3 point, constant RangeTreeLeafSurfaceUniforms &u)
{
    float total = 0.0f;
    float amplitude = 1.0f;
    float frequency = 1.0f;
    float maximum = 0.0f;
    int detail = int(clamp(u.noise.y, 0.0f, 8.0f));
    for (int i = 0; i <= detail; ++i) {
        total += rangeLeafSNoise(point * frequency) * amplitude;
        maximum += amplitude;
        amplitude *= u.noise.z;
        frequency *= u.noise.w;
    }
    return clamp(0.5f * total / max(maximum, 1.0e-8f) + 0.5f, 0.0f, 1.0f);
}

static float3 rangeLeafRGBToHSV(float3 color)
{
    float maximum = max(color.x, max(color.y, color.z));
    float minimum = min(color.x, min(color.y, color.z));
    float delta = maximum - minimum;
    float hue = 0.0f;
    if (delta > 1.0e-8f) {
        if (maximum == color.x) hue = fmod((color.y - color.z) / delta, 6.0f);
        else if (maximum == color.y) hue = (color.z - color.x) / delta + 2.0f;
        else hue = (color.x - color.y) / delta + 4.0f;
        hue = hue / 6.0f;
        if (hue < 0.0f) hue += 1.0f;
    }
    return float3(hue, delta / max(maximum, 1.0e-8f), maximum);
}

static float3 rangeLeafHSVToRGB(float3 hsv)
{
    float h = fract(hsv.x) * 6.0f;
    float3 k = fmod(float3(h, h + 4.0f, h + 2.0f), 6.0f);
    float3 rgb = clamp(abs(k - 3.0f) - 1.0f, 0.0f, 1.0f);
    return hsv.z * mix(float3(1.0f), rgb, hsv.y);
}

static float3 rangeLeafHSVAdjust(float3 color, float3 adjustment)
{
    float3 hsv = rangeLeafRGBToHSV(color);
    hsv.x = fract(hsv.x + adjustment.x - 0.5f);
    hsv.y *= adjustment.y;
    hsv.z *= adjustment.z;
    return rangeLeafHSVToRGB(hsv);
}

static float3 rangeLeafColorBlend(float3 a, float3 b, float factor)
{
    float3 ah = rangeLeafRGBToHSV(a);
    float3 bh = rangeLeafRGBToHSV(b);
    if (bh.y <= 1.0e-8f) return a;
    float3 target = rangeLeafHSVToRGB(float3(bh.x, bh.y, ah.z));
    return mix(a, target, clamp(factor, 0.0f, 1.0f));
}

static float rangeLeafRamp(float value, float firstPosition, float secondPosition,
                           float firstValue, float secondValue)
{
    if (value <= firstPosition) return firstValue;
    if (value >= secondPosition) return secondValue;
    float t = (value - firstPosition) / max(secondPosition - firstPosition, 1.0e-8f);
    return mix(firstValue, secondValue, t);
}

static float3 rangeLeafLiveColor(float3 baseColor, float3 cameraPoint,
                                 constant RangeTreeLeafSurfaceUniforms &u)
{
    float3 adjusted = rangeLeafHSVAdjust(baseColor, u.hsv.xyz);
    float darken = rangeLeafRamp(u.darken.x + u.hsv.w * u.darken.y,
                                 u.darken.z, u.darken.w, 0.0f, 1.0f);
    float3 multiplied = mix(adjusted, adjusted * u.multiplyColor.rgb, darken);
    float cameraFactor = rangeLeafRamp(rangeLeafFBM(cameraPoint * u.noise.x, u),
                                      u.colorRamp.x, u.colorRamp.y,
                                      u.colorRamp.z, u.colorRamp.w);
    return rangeLeafColorBlend(multiplied, u.blendColor.rgb, cameraFactor);
}

[[stitchable]]
void opsLaunchRangeTreeLeafSurface(realitykit::surface_parameters params,
                                   constant RangeTreeLeafSurfaceUniforms &u)
{
    auto textures = params.textures();
    float2 uv = u.uvTransform.x > 0.5f ? params.geometry().uv1() : params.geometry().uv0();
    // POINT mapping applies scale, then rotation, then offset. Keeping the
    // translation outside the linear transform is required for any future
    // non-identity recipe; tree_small_02's production recipe validates that
    // all maps are UV0 identity while this arithmetic remains source-correct.
    float2 scaledUV = uv * u.uvTransform.yz;
    float2 mappedUV = float2(u.uvTransform2.z * scaledUV.x - u.uvTransform2.w * scaledUV.y,
                             u.uvTransform2.w * scaledUV.x + u.uvTransform2.z * scaledUV.y) + u.uvTransform2.xy;
    float3 baseColor = float3(textures.base_color().sample(rangeGrassColorSampler, mappedUV).rgb);
    float4 cameraPoint = params.uniforms().world_to_view() * float4(params.geometry().world_position(), 1.0f);
    // The native Blender Camera vector uses positive depth for points in
    // front of its -Z camera. RealityKit's view matrix reports conventional
    // negative camera Z, while X/Y agree in the signed probe; flip only Z.
    float3 sourceCameraPoint = float3(cameraPoint.x, cameraPoint.y, -cameraPoint.z);
    float3 liveColor = rangeLeafLiveColor(baseColor, sourceCameraPoint, u);
    params.surface().set_base_color(half3(liveColor * float3(params.material_constants().base_color_tint().rgb)));

    if (u.mapFlags.y > 0.5f) {
        float roughness = float(textures.roughness().sample(rangeGrassColorSampler, mappedUV).r);
        roughness *= params.material_constants().roughness_scale();
        params.surface().set_roughness(half(clamp(roughness, 0.0f, 1.0f)));
    } else {
        params.surface().set_roughness(half(clamp(params.material_constants().roughness_scale(), 0.0f, 1.0f)));
    }
    float metallic = params.material_constants().metallic_scale();
    if (u.mapFlags.z > 0.5f) {
        metallic *= float(textures.metallic().sample(rangeGrassColorSampler, mappedUV).r);
    }
    params.surface().set_metallic(half(clamp(metallic, 0.0f, 1.0f)));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));
    if (u.mapFlags.x > 0.5f) {
        float3 normal = float3(realitykit::unpack_normal(half3(textures.normal().sample(rangeGrassColorSampler, mappedUV).rgb)));
        params.surface().set_normal(float3(normal));
    } else {
        // CustomMaterial surface shaders own the complete output. A missing
        // normal map must explicitly retain the neutral tangent normal.
        params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    }
    float opacity = params.material_constants().opacity_scale();
    if (u.mapFlags.w > 0.5f) {
        opacity = float(textures.opacity().sample(rangeGrassColorSampler, mappedUV).r);
    }
    float threshold = params.material_constants().opacity_threshold();
    params.surface().set_opacity(half(threshold > 0.0f ? (opacity > threshold ? 1.0f : 0.0f) : opacity));
    float3 emission = float3(params.material_constants().emissive_color().rgb);
    if (u.emissionFlags.x > 0.5f) {
        emission *= float3(textures.emissive_color().sample(rangeGrassColorSampler, mappedUV).rgb);
    }
    params.surface().set_emissive_color(half3(emission));
}

// Source-qualified Generated-space wood closure.  The imported mesh retains
// Native29's Q-encoded model coordinates; converting model_position() back to
// Native before Generated normalization keeps the shared wood maps in the
// source object's frame.  This is intentionally separate from the leaf and
// floor ABIs so a missing recipe cannot silently become a generic PBR tint.
struct RangeWoodSurfaceUniforms {
    float4 mapping;             // scaleX, scaleY, AO factor, reserved
    float4 warm;                // factor, RGB
    float4 hsv;                 // hue, saturation, value, reserved
    float4 grade;               // factor, RGB
    float4 generatedMinimum;    // Native object min XYZ
    float4 generatedMaximum;    // Native object max XYZ
    float4 flags;               // reserved, reserved, reserved, typed marker
};

static float3 rangeWoodRGBToHSV(float3 color)
{
    float maximum = max(color.x, max(color.y, color.z));
    float minimum = min(color.x, min(color.y, color.z));
    float delta = maximum - minimum;
    float hue = 0.0f;
    if (delta > 1.0e-8f) {
        if (maximum == color.x) hue = fmod((color.y - color.z) / delta, 6.0f);
        else if (maximum == color.y) hue = (color.z - color.x) / delta + 2.0f;
        else hue = (color.x - color.y) / delta + 4.0f;
        hue /= 6.0f;
        if (hue < 0.0f) hue += 1.0f;
    }
    return float3(hue, delta / max(maximum, 1.0e-8f), maximum);
}

static float3 rangeWoodHSVToRGB(float3 hsv)
{
    float h = fract(hsv.x) * 6.0f;
    float3 k = fmod(float3(h, h + 4.0f, h + 2.0f), 6.0f);
    float3 rgb = clamp(abs(k - 3.0f) - 1.0f, 0.0f, 1.0f);
    return hsv.z * mix(float3(1.0f), rgb, hsv.y);
}

static float3 rangeWoodHSVAdjust(float3 color, float3 adjustment)
{
    float3 hsv = rangeWoodRGBToHSV(color);
    hsv.x = fract(hsv.x + adjustment.x - 0.5f);
    hsv.y *= adjustment.y;
    hsv.z *= adjustment.z;
    return rangeWoodHSVToRGB(hsv);
}

[[stitchable]]
void opsLaunchRangeWoodSurface(realitykit::surface_parameters params,
                               constant RangeWoodSurfaceUniforms &u)
{
    float3 modelPosition = params.geometry().model_position();
    float3 objectNative = float3(-modelPosition.z, -modelPosition.x, modelPosition.y);
    float3 span = max(u.generatedMaximum.xyz - u.generatedMinimum.xyz, float3(1.0e-6f));
    float3 generated = clamp((objectNative - u.generatedMinimum.xyz) / span,
                             float3(0.0f), float3(1.0f));
    float2 woodUV = fract(generated.xy * u.mapping.xy);
    auto textures = params.textures();
    float3 base = float3(textures.base_color().sample(rangeFloorMicroSampler, woodUV).rgb);
    float3 warmed = rangeLiveMultiplyMix(base, u.warm.yzw, u.warm.x);
    float3 graded = rangeWoodHSVAdjust(warmed, u.hsv.xyz);
    float ambientOcclusion = float(textures.ambient_occlusion().sample(rangeFloorMicroSampler, woodUV).r);
    // Captured Wood MixRGB is plain MIX for the final grade.  AO is the
    // preceding MULTIPLY operation, so preserve that source order instead of
    // applying AO after the final color blend.
    float3 aoAdjusted = graded * mix(1.0f, ambientOcclusion, clamp(u.mapping.z, 0.0f, 1.0f));
    float3 finalColor = mix(aoAdjusted, u.grade.yzw, clamp(u.grade.x, 0.0f, 1.0f));
    params.surface().set_base_color(half3(finalColor));

    float roughness = float(textures.roughness().sample(rangeFloorMicroSampler, woodUV).r);
    params.surface().set_roughness(half(clamp(roughness * params.material_constants().roughness_scale(), 0.0f, 1.0f)));
    float metallic = params.material_constants().metallic_scale();
    params.surface().set_metallic(half(clamp(metallic, 0.0f, 1.0f)));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));
    float3 normal = float3(realitykit::unpack_normal(half3(textures.normal().sample(rangeFloorMicroSampler, woodUV).rgb)));
    // The Wood binder bounds this scalar to 0...1 (the captured source is
    // 0.28). Keep its existing raw-decode blend and normalization order.
    normal = normalize(mix(float3(0.0f, 0.0f, 1.0f), normal, max(u.flags.x, 0.0f)));
    params.surface().set_normal(float3(normal));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(params.material_constants().opacity_scale()));
    params.surface().set_emissive_color(half3(float3(0.0f)));
}

// Source image consumer for an unconnected Blender Image Texture Vector.
// The Source graph therefore samples object-local Generated coordinates. The
// imported model keeps the canonical RK chart; convert its position back to
// Native29 before normalizing against the authenticated per-resource bounds.
struct RangeSourceGeneratedPBRUniforms {
    float4 generatedMinimum;
    float4 generatedMaximum;
    float4 flags; // metallic, roughness, reserved, typed marker
};

[[stitchable]]
void opsLaunchRangeSourceGeneratedPBRSurface(realitykit::surface_parameters params,
                                             constant RangeSourceGeneratedPBRUniforms &u)
{
    float3 modelPosition = params.geometry().model_position();
    float3 objectNative = float3(-modelPosition.z, -modelPosition.x, modelPosition.y);
    float3 span = max(u.generatedMaximum.xyz - u.generatedMinimum.xyz, float3(1.0e-6f));
    float3 generated = clamp((objectNative - u.generatedMinimum.xyz) / span,
                             float3(0.0f), float3(1.0f));
    float2 sourceUV = generated.xy;
    auto textures = params.textures();
    float3 base = float3(textures.base_color().sample(rangeFloorMicroSampler, sourceUV).rgb);
    params.surface().set_base_color(half3(base));
    params.surface().set_roughness(half(clamp(u.flags.y, 0.0f, 1.0f)));
    params.surface().set_metallic(half(clamp(u.flags.x, 0.0f, 1.0f)));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));
    params.surface().set_opacity(half(params.material_constants().opacity_scale()));
}

// Shared source-image rock closure. The source materials use ordinary UV
// image roles followed by a captured HSV grade. PaleGranite and Weathered
// use the ordered pale-neutral MIX and Native-Z wet-toe range; contact/noise
// branches remain explicitly pending in the manifest.
static float3 rangeRockHSVAdjust(float3 color, float3 adjustment)
{
    float3 hsv = rangeWoodRGBToHSV(color);
    hsv.x = fract(hsv.x + adjustment.x);
    hsv.y *= adjustment.y;
    hsv.z *= adjustment.z;
    return rangeWoodHSVToRGB(hsv);
}

// Coast_ConnectedRock_PBR feeds Geometry.Position through the captured
// 3-D FBM/vector chain before every image lookup. Keep that phase live in
// native world metres so the same material works for every owner/prototype;
// a per-owner tangent-normal alias would freeze this coordinate dependency.
static float2 rangeConnectedRockSourceUV(float3 nativeWorld)
{
    float3 noiseColor = rangeLiveNoiseColor3D(nativeWorld, float4(0.11f, 3.0f, 0.5f, 2.0f));
    float3 sourcePoint = (nativeWorld + (noiseColor - 0.5f) * 3.5f) * 0.22f;
    return sourcePoint.xy;
}

[[stitchable]]
void opsLaunchRangeRockSurface(realitykit::surface_parameters params,
                               constant RangeRockSurfaceUniforms &u)
{
    auto textures = params.textures();
    bool sourcePositionClosure = abs(u.flags.w - 2914.0f) < 0.5f;
    bool sourceContactClosure = abs(u.flags.w - 2915.0f) < 0.5f;
    float2 uv = params.geometry().uv0();
    float2 sourceUV = uv;
    float3 nativeWorld = float3(-params.geometry().world_position().z,
                                -params.geometry().world_position().x,
                                 params.geometry().world_position().y);
    if (sourcePositionClosure) {
        sourceUV = rangeConnectedRockSourceUV(nativeWorld);
    }
    float3 base = float3(textures.base_color().sample(rangeFloorMicroSampler, sourcePositionClosure ? sourceUV : uv).rgb);
    float3 graded;
    if (sourcePositionClosure) {
        float sourceNoise = rangeLiveNoiseColor3D(nativeWorld, float4(0.11f, 3.0f, 0.5f, 2.0f)).x;
        float3 rampColor = mix(float3(0.62f, 0.60f, 0.56f), float3(0.96f, 0.94f, 0.89f), clamp(sourceNoise, 0.0f, 1.0f));
        graded = rangeLiveMultiplyMix(rangeRockHSVAdjust(base, u.hsv.xyz), rampColor, 0.32f);
        graded = mix(graded, float3(0.30f, 0.285f, 0.26f), 0.12f);
    } else {
        graded = rangeRockHSVAdjust(base, u.hsv.xyz);
    }
    // Source Coast_PaleNeutral is a MIX with the authored neutral color at
    // Fac .12 (PaleGranite) or .08 (WeatheredPaleRock).  The following
    // localized wet toe is the captured Native-Z MAP_RANGE multiplied into
    // that result. Disabled rows use minZ > maxZ and retain the image grade.
    float neutralMix = clamp(u.flags.y, 0.0f, 1.0f);
    // ConnectedRock already owns its source Mix .12 toward (.30,.285,.26)
    // above. Applying the generic Pale/Weathered neutral lane a second time
    // would silently change the captured graph; that lane is only for the
    // ordinary rock recipe.
    if (!sourcePositionClosure) {
        graded = mix(graded, float3(0.26f, 0.255f, 0.24f), neutralMix);
    }
    if (u.wet.x < u.wet.y) {
        float sourceNativeZ = sourcePositionClosure ? nativeWorld.z : params.geometry().world_position().y;
        float wetT = clamp((sourceNativeZ - u.wet.x) / max(u.wet.y - u.wet.x, 1.0e-6f), 0.0f, 1.0f);
        float wetGrade = mix(u.wet.z, u.wet.w, wetT);
        graded *= wetGrade;
    }
    if (sourceContactClosure) {
        // Ordered source branch: LocalizedWetToe -> Gamma(1.08) ->
        // MULTIPLY(GeometricCreviceContact remapped .72..1). Blender's AO
        // node has no portable image payload; use the screen-space normal
        // variation as a bounded geometry-contact proxy and keep its source
        // distance/map-range parameters explicit in the typed contract.
        graded = pow(max(graded, float3(0.0f)), float3(max(u.contact.y, 1.0e-4f)));
        float3 surfaceNormal = normalize(float3(params.geometry().normal()));
        float normalVariation = length(dfdx(surfaceNormal)) + length(dfdy(surfaceNormal));
        float contactAO = clamp(1.0f - normalVariation * max(u.contact.x, 1.0e-4f), 0.0f, 1.0f);
        float contactGrade = mix(u.contact.z, u.contact.w, contactAO);
        graded *= contactGrade;
    }
    params.surface().set_base_color(half3(graded));

    float roughness = float(textures.roughness().sample(rangeFloorMicroSampler, sourcePositionClosure ? sourceUV : uv).r);
    params.surface().set_roughness(half(clamp(roughness * params.material_constants().roughness_scale(), 0.0f, 1.0f)));
    params.surface().set_metallic(half(clamp(params.material_constants().metallic_scale(), 0.0f, 1.0f)));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));

    if (sourcePositionClosure) {
        // The connected-rock normal slot is a typed scalar displacement
        // transport. Evaluate the source image at the live mapped point and
        // perturb the imported frame with the shared relative-conditioned
        // Bump helper; no arbitrary baked tangent chart is required.
        float bumpDistance = max(u.bump.x, 1.0e-6f);
        // Blender's Bump node Filter Width (.1) is independent of its
        // Distance (.22).  Keep the derivative sampling footprint separate
        // from the final height displacement distance.
        float filterWidth = clamp(u.bump.y, 1.0e-4f, 1.0f);
        float h0 = float(textures.normal().sample(rangeFloorMicroSampler, sourceUV).r);
        float hX = float(textures.normal().sample(rangeFloorMicroSampler, sourceUV + dfdx(sourceUV) * filterWidth).r);
        float hY = float(textures.normal().sample(rangeFloorMicroSampler, sourceUV + dfdy(sourceUV) * filterWidth).r);
        float dHeightDx = (hX - h0) / filterWidth;
        float dHeightDy = (hY - h0) / filterWidth;
        float3 tangentWorld;
        float3 bitangentWorld;
        float3 frameNormalWorld;
        float3 tangentNormal;
        float3 bumpedWorld;
        bool validFrame = true &&
                          rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
        if (validFrame) {
            validFrame = rangeGrassBumpToTangent(
                params.geometry().world_position(), dHeightDx, dHeightDy, bumpDistance, max(u.bump.z, 0.0f),
                frameNormalWorld, tangentWorld, bitangentWorld, frameNormalWorld,
                tangentNormal, bumpedWorld);
        }
        params.surface().set_normal(float3(validFrame ? tangentNormal : float3(0.0f, 0.0f, 1.0f)));
    } else {
        float3 normal = float3(realitykit::unpack_normal(half3(textures.normal().sample(rangeFloorMicroSampler, uv).rgb)));
        // Source NormalMap scales decoded XY, but saturates only the Z
        // blend factor. WeatheredPaleRock's 1.05 must not extrapolate Z.
        float strength = max(u.flags.x, 0.0f);
        normal.xy *= strength;
        normal.z = mix(1.0f, normal.z, saturate(strength));
        float3 normalUnit;
        if (!rangeGrassDirection(normal, normalUnit)) { normalUnit = float3(0.0f, 0.0f, 1.0f); }
        params.surface().set_normal(normalUnit);
    }
    // Coast_ConnectedRock_PBR has no authored AO image role in its signed
    // source closure. Its source-position path owns base/roughness/height;
    // preserve neutral AO rather than accidentally reintroducing a UV0 image
    // lookup. Ordinary and weathered rock retain their imported UV0 AO path.
    if (sourcePositionClosure) {
        params.surface().set_ambient_occlusion(half(1.0f));
    } else {
        float ambientOcclusion = float(textures.ambient_occlusion().sample(rangeFloorMicroSampler, uv).r);
        params.surface().set_ambient_occlusion(half(clamp(ambientOcclusion, 0.0f, 1.0f)));
    }
    params.surface().set_opacity(half(params.material_constants().opacity_scale()));
    params.surface().set_emissive_color(half3(float3(0.0f)));
}

static float rangeLiveWaterNoise(float3 point,
                                 constant RangeWaterSurfaceUniforms &u)
{
    // Blender 5.2's 3-D Noise Texture applies Scale exactly once, then its
    // Distortion lane samples signed Perlin noise at the three installed
    // random_float3_offset(0/1/2) positions before the normalized FBM.  The
    // previous route applied Scale twice and used one scalar warp, which
    // erased the source ripple frequency at the approved water cameras.
    float3 p = point * max(u.noise.x, 1.0e-6f);
    if (abs(u.bump.w) > 0.0f) {
        float3 warp = float3(
            rangeLiveSNoise(p + rangeLiveNoiseOffset3(0.0f)),
            rangeLiveSNoise(p + rangeLiveNoiseOffset3(1.0f)),
            rangeLiveSNoise(p + rangeLiveNoiseOffset3(2.0f)));
        p += u.bump.w * warp;
    }
    return rangeLiveFBMScaled(p, u.noise);
}

[[stitchable]]
void opsLaunchRangeSeabedSurface(realitykit::surface_parameters params,
                                 constant RangeSeabedSurfaceUniforms &u)
{
    float3 modelPosition = params.geometry().model_position();
    // The producer stores the mesh in the imported Q frame while the source
    // Generated coordinate is evaluated in Native object space.  Normalize
    // the inverse-Q position against the measured source bounds; using the
    // raw RK axes here rotates/clamps the seabed noise and its bump phase.
    float3 objectNative = float3(-modelPosition.z, -modelPosition.x, modelPosition.y);
    float3 span = max(u.generatedMaximum.xyz - u.generatedMinimum.xyz, float3(1.0e-6f));
    float3 generated = clamp((objectNative - u.generatedMinimum.xyz) / span,
                             float3(0.0f), float3(1.0f));
    float filterWidth = max(u.bump.y, 1.0e-4f);
    float h0 = rangeLiveFBM(generated, u.noise);
    float hX = rangeLiveFBM(generated + dfdx(generated) * filterWidth, u.noise);
    float hY = rangeLiveFBM(generated + dfdy(generated) * filterWidth, u.noise);
    float dHeightDx = (hX - h0) / filterWidth;
    float dHeightDy = (hY - h0) / filterWidth;
    float3 color = u.baseColor.xyz;
    params.surface().set_base_color(half3(color));
    params.surface().set_roughness(half(clamp(u.flags.x, 0.0f, 1.0f)));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));
    float3 tangentWorld;
    float3 bitangentWorld;
    float3 frameNormalWorld;
    float3 tangentNormal;
    float3 bumpedWorld;
    bool validFrame = true &&
                      rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
    if (validFrame) {
        validFrame = rangeGrassBumpToTangent(
            params.geometry().world_position(), dHeightDx, dHeightDy, max(u.bump.x, 0.0f), max(u.bump.z, 0.0f),
            frameNormalWorld, tangentWorld, bitangentWorld, frameNormalWorld,
            tangentNormal, bumpedWorld);
    }
    params.surface().set_normal(float3(validFrame ? tangentNormal : float3(0.0f, 0.0f, 1.0f)));

    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(params.material_constants().opacity_scale()));
    params.surface().set_emissive_color(half3(float3(0.0f)));
}

[[stitchable]]
void opsLaunchRangeSurfSurface(realitykit::surface_parameters params,
                               constant RangeSurfSurfaceUniforms &u)
{
    // The captured source graph links Texture Coordinate.Object to the
    // Noise Vector.  Imported mesh positions are Q-encoded RealityKit local
    // coordinates, so recover the Native object frame before applying the
    // source scale.  Generated bounds would normalize away the authored
    // object phase and produce a different lace pattern for every prototype.
    float3 modelPosition = params.geometry().model_position();
    float3 objectNative = float3(-modelPosition.z, -modelPosition.x, modelPosition.y);
    float3 p = objectNative * max(u.noise.x, 1.0e-6f);
    float3 warp = float3(
        rangeLiveSNoise(p + rangeLiveNoiseOffset3(0.0f)),
        rangeLiveSNoise(p + rangeLiveNoiseOffset3(1.0f)),
        rangeLiveSNoise(p + rangeLiveNoiseOffset3(2.0f)));
    p += u.flags.x * warp;
    float noise = rangeLiveFBMFractional(p, float4(1.0f, u.noise.y, u.noise.z, u.noise.w));
    float lace = clamp((noise - u.ramp.x) / max(u.ramp.y - u.ramp.x, 1.0e-6f), 0.0f, 1.0f);
    // `surf_mask` is transported in UV1.y by the producer contract. Mix
    // Shader's Transparent->Principled order makes this a continuous opacity
    // field; no invented hard threshold is introduced here.
    float sourceMask = clamp(float(params.geometry().uv1().y), 0.0f, 1.0f);
    float opacity = lace * sourceMask;
    // RealityKit's lit opacity can retain specular/reflection at zero alpha.
    // The source Transparent-first mix contributes no color or depth there,
    // so discard the genuinely empty fragment while retaining the continuous
    // fractional mask for all nonzero coverage.
    if (sourceMask <= 0.0f || opacity <= 0.0f) {
        discard_fragment();
        return;
    }
    params.surface().set_base_color(half3(u.baseColor.xyz));
    params.surface().set_roughness(half(clamp(u.ramp.w, 0.0f, 1.0f)));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));
    params.surface().set_normal(float3(float3(0.0f, 0.0f, 1.0f)));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(opacity * params.material_constants().opacity_scale()));
    params.surface().set_emissive_color(half3(float3(0.0f)));
}

[[stitchable]]
void opsLaunchRangeWaterSurface(realitykit::surface_parameters params,
                                constant RangeWaterSurfaceUniforms &u)
{
    float depth = clamp(float(params.geometry().uv1().x), 0.0f, 1.0f);
    float3 depthColor = depth <= u.depth1.w
        ? mix(u.depth0.xyz, u.depth1.xyz, depth / max(u.depth1.w, 1.0e-6f))
        : mix(u.depth1.xyz, u.depth2.xyz, (depth - u.depth1.w) / max(u.depth2.w - u.depth1.w, 1.0e-6f));

    float3 modelPosition = params.geometry().model_position();
    float3 objectNative = float3(-modelPosition.z, -modelPosition.x, modelPosition.y);
    float filterWidth = max(u.bump.y, 1.0e-4f);
    float height0 = rangeLiveWaterNoise(objectNative, u);
    float3 dx = dfdx(objectNative) * filterWidth;
    float3 dy = dfdy(objectNative) * filterWidth;
    float heightX = rangeLiveWaterNoise(objectNative + dx, u);
    float heightY = rangeLiveWaterNoise(objectNative + dy, u);
    float dHeightDx = (heightX - height0) / filterWidth;
    float dHeightDy = (heightY - height0) / filterWidth;

    // Start from the imported geometric normal. Only replace it when the
    // actual imported frame is valid; degenerate UV charts retain a neutral
    // source normal rather than interpreting the height signal as a tangent
    // vector. UV0 is exported as a nondegenerate source Object XY chart.
    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    float3 tangentWorld;
    float3 bitangentWorld;
    float3 frameNormalWorld;
    float3 tangentNormal;
    float3 bumpedWorld;
    bool validFrame = true &&
                      rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
    if (validFrame) {
        validFrame = rangeGrassBumpToTangent(
            params.geometry().world_position(), dHeightDx, dHeightDy, u.bump.x, u.bump.z,
            frameNormalWorld, tangentWorld, bitangentWorld, frameNormalWorld,
            tangentNormal, bumpedWorld);
    }
    if (validFrame) { params.surface().set_normal(float3(tangentNormal)); }

    params.surface().set_base_color(half3(depthColor));
    params.surface().set_roughness(half(clamp(u.surface.x, 0.0f, 1.0f)));
    params.surface().set_metallic(half(0.0f));
    // The CustomMaterial surface ABI has no documented transmission/IOR
    // setter. Keep alpha opaque and retain the authored IOR only for the
    // existing Schlick-to-additional-specular approximation. The authored
    // IOR/transmission mapping remains unqualified and transmission is not
    // emulated through emission.
    float3 normalWorld = float3(0.0f, 0.0f, 1.0f);
    bool viewNormalValid = rangeGrassDirection(float3(params.geometry().normal()), normalWorld);
    float4 cameraPoint = params.uniforms().world_to_view() * float4(params.geometry().world_position(), 1.0f);
    float3 normalView = normalize((params.uniforms().world_to_view() * float4(normalWorld, 0.0f)).xyz);
    float3 viewDirection = normalize(-cameraPoint.xyz);
    float cosTheta = viewNormalValid ? clamp(abs(dot(normalView, viewDirection)), 0.0f, 1.0f) : 1.0f;
    float ior = max(u.surface.y, 1.0001f);
    float f0 = pow((ior - 1.0f) / (ior + 1.0f), 2.0f);
    float fresnel = f0 + (1.0f - f0) * pow(1.0f - cosTheta, 5.0f);
    params.surface().set_specular(half(fresnel));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(1.0f));
    params.surface().set_emissive_color(half3(0.0f));
}

// DEBUG-only Water2 attribute association witness.  This shader intentionally
// has no lighting, image, exposure, or colour-management path: it displays a
// fixed categorical level from the imported UV channel so a contemporaneous
// reference patch can be compared in the same CustomMaterial route.
struct RangeWaterUVProbeUniforms {
    float4 control; // x: mode (0=UV1.x, 1=normalised UV0.x); y: reference flag; z/w: ref or UV0 min/inverse range
};

static float rangeWaterUVProbeCategory(float value)
{
    if (!isfinite(value) || value < 0.0f || value > 1.0f) { return -1.0f; }
    if (value < 0.25f) { return 0.125f; }
    if (value < 0.5f) { return 0.375f; }
    if (value < 0.75f) { return 0.625f; }
    return 0.875f;
}

[[stitchable]]
void opsLaunchRangeWaterUVProbeSurface(realitykit::surface_parameters params,
                                       constant RangeWaterUVProbeUniforms &u)
{
    float value;
    if (u.control.y > 0.5f) {
        value = u.control.z;
    } else if (u.control.x < 0.5f) {
        value = float(params.geometry().uv1().x);
    } else {
        value = (float(params.geometry().uv0().x) - u.control.z) * u.control.w;
    }
    float4 output = float4(1.0f, 0.0f, 1.0f, 1.0f); // fixed invalid sentinel
    float category = rangeWaterUVProbeCategory(value);
    if (category >= 0.0f) {
        output = float4(category, category, category, 1.0f);
    }
    params.surface().set_base_color(half3(output.xyz));
    params.surface().set_roughness(half(1.0f));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_specular(half(0.0f));
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(1.0f));
    params.surface().set_emissive_color(half3(output.xyz));
    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
}

// Source nested foliage closure.  The manifest's role repair records the
// ordered Image Texture Color endpoints, including the scalar group Alpha
// input.  This shader therefore reads the ordinary texture slots directly;
// it does not promote a reachable roughness/normal image to Base Color.
static float3 rangeFoliageHSVAdjust(float3 color, float3 grade)
{
    float3 hsv = rangeWoodRGBToHSV(color);
    hsv.x = fract(hsv.x + grade.x);
    hsv.y = max(hsv.y * grade.y, 0.0f);
    hsv.z = max(hsv.z * grade.z, 0.0f);
    return rangeWoodHSVToRGB(hsv);
}

[[stitchable]]
void opsLaunchRangeFoliageSurface(realitykit::surface_parameters params,
                                  constant RangeFoliageSurfaceUniforms &u)
{
    auto textures = params.textures();
    float2 uv = params.geometry().uv0();
    float3 baseColor = float3(textures.base_color().sample(rangeGrassColorSampler, uv).rgb);
    float3 graded = rangeFoliageHSVAdjust(baseColor, u.grade.xyz);

    // The nested leaf groups for Island/Jacaranda use ObjectInfo.Random and a
    // camera-coordinate Noise/Ramp branch.  RealityKit does not expose that
    // source ObjectInfo field to this surface ABI, so retain the same bounded
    // camera-facing variation with a stable world-position seed.  RealityKit
    // does not expose Blender's ObjectInfo.Random, so the random grade uses
    // world space (and therefore remains fixed while Follow moves); only the
    // separately captured camera-coordinate ramp is view-dependent.
    if (u.variant.x > 0.5f && u.variant.x < 1.5f) {
        float3 worldSeed = params.geometry().world_position() * float3(0.071f, 0.113f, 0.097f);
        float randomGrade = clamp(rangeLeafSNoise(worldSeed) * u.variant.y + u.variant.z, 0.0f, 1.0f);
        float4 viewPoint = params.uniforms().world_to_view() * float4(params.geometry().world_position(), 1.0f);
        float3 cameraSeed = viewPoint.xyz * float3(0.071f, 0.113f, 0.097f);
        float cameraRamp = clamp(0.5f + 0.5f * rangeLeafSNoise(cameraSeed + float3(1.37f, -0.61f, 0.83f)), 0.0f, 1.0f);
        float3 sourceTint = mix(float3(0.88f, 0.93f, 0.84f), float3(1.08f, 1.02f, 0.90f), randomGrade * cameraRamp);
        graded *= sourceTint;
    } else if (u.variant.x > 1.5f) {
        // Periwinkle's active group multiplies the backface/color-attribute
        // factor by .75 toward (.15,.15,.15).  Vertex color is not guaranteed
        // by the portable mesh ABI, so use the measured view-facing factor as
        // a conservative equivalent and preserve the separate translucency
        // grade below.
        float3 worldNormalForGrade = float3(0.0f, 0.0f, 1.0f);
        bool gradeNormalValid = rangeGrassDirection(float3(params.geometry().normal()), worldNormalForGrade);
        float4 viewPointForGrade = params.uniforms().world_to_view() * float4(params.geometry().world_position(), 1.0f);
        float3 viewNormalForGrade = normalize((params.uniforms().world_to_view() * float4(worldNormalForGrade, 0.0f)).xyz);
        float3 viewDirectionForGrade = normalize(-viewPointForGrade.xyz);
        float backface = gradeNormalValid ? clamp(1.0f - abs(dot(viewNormalForGrade, viewDirectionForGrade)), 0.0f, 1.0f) : 0.0f;
        float gradeFactor = clamp(backface * u.variant.y, 0.0f, 1.0f);
        graded = mix(graded, float3(u.variant.z), gradeFactor);
    }
    params.surface().set_base_color(half3(graded * float3(params.material_constants().base_color_tint().rgb)));

    float roughness = params.material_constants().roughness_scale();
    if (u.flags.y > 0.5f) {
        roughness *= float(textures.roughness().sample(rangeGrassColorSampler, uv).r);
    }
    params.surface().set_roughness(half(clamp(roughness, 0.0f, 1.0f)));
    params.surface().set_metallic(half(clamp(params.material_constants().metallic_scale(), 0.0f, 1.0f)));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));

    float3 normal = float3(0.0f, 0.0f, 1.0f);
    if (u.flags.x > 0.5f) {
        normal = float3(realitykit::unpack_normal(half3(textures.normal().sample(rangeGrassColorSampler, uv).rgb)));
    }
    params.surface().set_normal(float3(normalize(normal)));

    float4 opacitySample = float4(textures.opacity().sample(rangeGrassColorSampler, uv));
    float opacity = u.opacity.x > 0.5f ? opacitySample.a : opacitySample.r;
    // The loader's typed TextureResource semantic performs the source Color
    // sRGB transfer exactly once.  Non-Color masks are loaded as scalar/raw;
    // opacity.w remains an ABI provenance bit and is deliberately not used
    // for a second shader-side gamma conversion.
    opacity *= u.opacity.y;
    float threshold = u.opacity.z;
    if (threshold > 0.0f && opacity <= threshold) {
        // The source group uses the image Color endpoint for Alpha. Zero
        // coverage must remove depth/specular contribution; fractional
        // coverage remains continuous for the explicitly blended families.
        discard_fragment();
        return;
    }
    if (opacity <= 0.0f) {
        discard_fragment();
        return;
    }
    params.surface().set_opacity(half(opacity * params.material_constants().opacity_scale()));

    float3 transmission = float3(0.0f);
    if (u.grade.w > 0.0f) {
        float3 worldNormal = float3(0.0f, 0.0f, 1.0f);
        bool transmissionNormalValid = rangeGrassDirection(float3(params.geometry().normal()), worldNormal);
        float4 cameraPoint = params.uniforms().world_to_view() * float4(params.geometry().world_position(), 1.0f);
        float3 normalView = normalize((params.uniforms().world_to_view() * float4(worldNormal, 0.0f)).xyz);
        float3 view = normalize(-cameraPoint.xyz);
        float edge = transmissionNormalValid ? clamp(1.0f - abs(dot(normalView, view)), 0.0f, 1.0f) : 0.0f;
        float mask = u.flags.z > 0.5f ? float(textures.emissive_color().sample(rangeGrassColorSampler, uv).r) : 1.0f;
        float3 lobeColor = graded;
        // Periwinkle has a distinct translucent HSV branch (.48, 1.5). Apply
        // that source grade to the bounded rim rather than reusing its leaf
        // base grade; other families retain their captured base grade.
        if (u.variant.x > 1.5f) {
            // Blender Hue=.48 is an offset of -.02 from the neutral .5
            // position; rangeFoliageHSVAdjust consumes a signed hue shift.
            lobeColor = rangeFoliageHSVAdjust(lobeColor, float3(-0.02f, max(u.variant.w, 0.0f), 1.0f));
        }
        transmission = lobeColor * u.grade.w * edge * edge * mask;
    }
    params.surface().set_emissive_color(half3(transmission));
}

// Fixed-fan source-derived radiance card. The custom texture is an associated
// scene-linear RGBA payload, so RGB is divided by alpha exactly once before
// emission. This keeps transparent edges from becoming dark when a PNG atlas
// is filtered, while exact-zero fragments are removed before depth/specular
// contribution. A complementary screen-pixel selector chooses between adjacent
// card variants; this shader never crossfades their alpha.
inline float rangeFixedFanGridElevation(constant RangeFixedFanSurfaceUniforms &u, uint row)
{
    if (row < 4u) { return u.gridElevations[row]; }
    return u.gridElevationsHi[row - 4u];
}

inline uint rangeFixedFanGridRowOffset(constant RangeFixedFanSurfaceUniforms &u, uint row)
{
    float value;
    if (row < 4u) { value = u.gridRowOffsets[row]; }
    else { value = u.gridRowOffsetsHi[row - 4u]; }
    return uint(max(value, 0.0f) + 0.5f);
}

inline uint rangeFixedFanGridRowCount(constant RangeFixedFanSurfaceUniforms &u, uint row)
{
    float value;
    if (row < 4u) { value = u.gridRowCounts[row]; }
    else { value = u.gridRowCountsHi[row - 4u]; }
    return uint(max(value, 1.0f) + 0.5f);
}

inline float rangeFixedFanGridRowAzimuth(constant RangeFixedFanSurfaceUniforms &u, uint row)
{
    if (row < 4u) { return u.gridRowAzimuths[row]; }
    return u.gridRowAzimuthsHi[row - 4u];
}

// Decode only the atlas rectangle for a light bucket/card pair. Geometry
// metadata is shared across lighting buckets, so adjacent-light interpolation
// can reuse the bucket-zero frame while reading two independent radiance
// rectangles. Invalid data returns a negative rectangle and is rejected by
// the caller before sampling.
inline float4 rangeFixedFanDecodeBucketRect(texture2d<half> metadataTexture,
                                            constant RangeFixedFanSurfaceUniforms &u,
                                            uint row,
                                            uint texelsPerCard,
                                            uint bucket,
                                            uint cardID)
{
    uint width = metadataTexture.get_width();
    uint height = metadataTexture.get_height();
    uint viewCount = uint(max(u.grid.w, 1.0f) + 0.5f);
    uint base = (bucket * viewCount + cardID) * texelsPerCard;
    uint last = texelsPerCard >= 8u ? 7u : 5u;
    if (width == 0u || height == 0u || row >= height || base > width ||
        base + last >= width) {
        return float4(-1.0f);
    }
    if (texelsPerCard >= 8u) {
        float4 edge0 = float4(metadataTexture.read(uint2(base + 5u, row)));
        float4 edge1 = float4(metadataTexture.read(uint2(base + 6u, row)));
        float4 edge2 = float4(metadataTexture.read(uint2(base + 7u, row)));
        uint b0 = uint(clamp(round(edge0.x * 255.0f), 0.0f, 255.0f));
        uint b1 = uint(clamp(round(edge0.y * 255.0f), 0.0f, 255.0f));
        uint b2 = uint(clamp(round(edge0.z * 255.0f), 0.0f, 255.0f));
        uint b3 = uint(clamp(round(edge1.x * 255.0f), 0.0f, 255.0f));
        uint b4 = uint(clamp(round(edge1.y * 255.0f), 0.0f, 255.0f));
        uint b5 = uint(clamp(round(edge1.z * 255.0f), 0.0f, 255.0f));
        uint b6 = uint(clamp(round(edge2.x * 255.0f), 0.0f, 255.0f));
        uint b7 = uint(clamp(round(edge2.y * 255.0f), 0.0f, 255.0f));
        uint x0 = (b0 << 8u) | b1;
        uint y0 = (b2 << 8u) | b3;
        uint x1 = (b4 << 8u) | b5;
        uint y1 = (b6 << 8u) | b7;
        if (!(u.atlasDimensions.x > 0.0f) || !(u.atlasDimensions.y > 0.0f) ||
            x1 <= x0 || y1 <= y0 ||
            x1 > uint(u.atlasDimensions.x + 0.5f) ||
            y1 > uint(u.atlasDimensions.y + 0.5f)) {
            return float4(-1.0f);
        }
        return float4(float(x0) / u.atlasDimensions.x,
                      float(y0) / u.atlasDimensions.y,
                      float(x1) / u.atlasDimensions.x,
                      float(y1) / u.atlasDimensions.y);
    }
    float4 rectRecord = float4(metadataTexture.read(uint2(base + 4u, row)));
    float4 rectTail = float4(metadataTexture.read(uint2(base + 5u, row)));
    return float4(rectRecord.z, rectTail.x, rectTail.y, rectTail.z);
}

[[stitchable]]
void opsLaunchRangeFixedFanSurface(realitykit::surface_parameters params,
                                   constant RangeFixedFanSurfaceUniforms &u)
{
    auto metadataTexture = params.textures().custom();
    // RealityKit's USDZ/Reality import exposes TexCoord2f with the PDF's
    // vertically flipped image convention. Normalize that import boundary
    // before derivatives/frame recovery; atlas sampling applies its own
    // top-down rectangle conversion later and must not flip twice.
    float2 importedUV = float2(params.geometry().uv0());
    float2 rawUV = float2(importedUV.x, 1.0f - importedUV.y);
    float2 uv = clamp(rawUV, float2(0.0f), float2(1.0f));
    // Evaluate derivatives for the whole primitive before any metadata or
    // card-selection branch can discard a fragment. Divergent control flow
    // before dfdx/dfdy would make the recovered fan frame undefined.
    float3 worldPosition = params.geometry().world_position();
    float3 dPdx = dfdx(worldPosition);
    float3 dPdy = dfdy(worldPosition);
    float2 dUVdx = dfdx(rawUV);
    float2 dUVdy = dfdy(rawUV);
    float determinant = dUVdx.x * dUVdy.y - dUVdy.x * dUVdx.y;
    bool frameValid = abs(determinant) > 1.0e-8f;
    float3 du = (dPdx * dUVdy.y - dPdy * dUVdx.y) / max(abs(determinant), 1.0e-8f);
    float3 dv = (dPdy * dUVdx.x - dPdx * dUVdy.x) / max(abs(determinant), 1.0e-8f);
    if (determinant < 0.0f) { du = -du; dv = -dv; }
    float duLength = length(du), dvLength = length(dv);
    frameValid = frameValid && duLength > 1.0e-8f && dvLength > 1.0e-8f;
    float4 cardAtlasRect = u.atlasRect;
    // The low rectangle remains the authoritative geometry/card frame. The
    // optional high rectangle is radiance-only and is blended after the
    // independent source-Random endpoint shelf has been resolved.
    float4 cardAtlasRectHigh = cardAtlasRect;
    float lightInterpolationWeight = 0.0f;
    bool lightInterpolationEnabled = false;
    float3 cardCanonicalRight = u.canonicalRight.xyz;
    float3 cardCanonicalUp = u.canonicalUp.xyz;
    float3 cardCanonicalNormal = u.canonicalNormal.xyz;
    float4 cardPhysicalSize = u.physicalSize;
    float3 cardPivotCenter = u.pivotCenter.xyz;
    float cardID = floor(float(params.geometry().uv1().x) + 0.5f);
    // The initial metadata read is always bucket zero. It carries the shared
    // geometry frame; the owner yaw/light bucket is recovered below from the
    // entry derivatives before any selected bucket rectangle is read. This
    // avoids relying on RealityKit's undocumented per-instance model matrix.
    uint lightBucket = uint(max(u.gridSelection.x, 0.0f) + 0.5f);
    uint lightBucketUpper = lightBucket;
    bool lightBucketValid = true;
    // A single shared fan mesh/material can carry every card.  UV1.x is the
    // exact integer card ID and the separate custom texture is a level-0
    // nearest-read table;
    // decode it before the derivative frame so each plane has its own basis,
    // physical dimensions, pivot, and atlas rect without per-view draws.
    if (u.metadata.w > 0.5f) {
        uint metadataWidth = metadataTexture.get_width();
        uint metadataHeight = metadataTexture.get_height();
        uint row = uint(max(u.metadata.x, 0.0f) + 0.5f);
        uint texelsPerCard = uint(max(u.metadata.y, 1.0f) + 0.5f);
        uint cardIndex = uint(max(cardID, 0.0f));
        // Read bucket zero first. Geometry must be identical across lighting
        // buckets; only the selected bucket's atlas rectangle is reread after
        // the recovered owner yaw below.
        uint metadataCardIndex = cardIndex;
        uint base = metadataCardIndex * texelsPerCard;
        uint requiredLastTexel = texelsPerCard >= 8u ? 7u : 5u;
        if (metadataWidth == 0u || metadataHeight == 0u ||
            row >= metadataHeight || base > metadataWidth || base + requiredLastTexel >= metadataWidth) {
            discard_fragment();
            return;
        }
        float4 rightRecord = float4(metadataTexture.read(uint2(base + 0u, row)));
        float4 upRecord = float4(metadataTexture.read(uint2(base + 1u, row)));
        float4 normalRecord = float4(metadataTexture.read(uint2(base + 2u, row)));
        float4 sizeRecord = float4(metadataTexture.read(uint2(base + 3u, row)));
        float4 rectRecord = float4(metadataTexture.read(uint2(base + 4u, row)));
        float4 rectTail = float4(metadataTexture.read(uint2(base + 5u, row)));
        cardCanonicalRight = rightRecord.xyz * 2.0f - 1.0f;
        cardCanonicalUp = upRecord.xyz * 2.0f - 1.0f;
        cardCanonicalNormal = normalRecord.xyz * 2.0f - 1.0f;
        // The opaque six-texel layout is:
        // 3=(W/s,H/s,signedCX/s), 4=(signedCY/s,signedCZ/s,u0),
        // 5=(v0,u1,v1). Alpha is deliberately ignored and remains 1.
        cardPhysicalSize = float4(sizeRecord.xy * u.metadata.z, 0.0f, 0.0f);
        cardPivotCenter = float3((sizeRecord.z * 2.0f - 1.0f) * u.metadata.z,
                                 (rectRecord.x * 2.0f - 1.0f) * u.metadata.z,
                                 (rectRecord.y * 2.0f - 1.0f) * u.metadata.z);
        if (texelsPerCard >= 8u) {
            // v3 keeps the fourteen frame scalars and stores integer XYXY
            // atlas edges as high/low bytes. Two RGB channels remain reserved
            // and all alpha channels are opaque. The dimensions are supplied
            // separately so this remains exact for each profile atlas size.
            float4 edge0 = float4(metadataTexture.read(uint2(base + 5u, row)));
            float4 edge1 = float4(metadataTexture.read(uint2(base + 6u, row)));
            float4 edge2 = float4(metadataTexture.read(uint2(base + 7u, row)));
            uint byte0 = uint(clamp(round(edge0.x * 255.0f), 0.0f, 255.0f));
            uint byte1 = uint(clamp(round(edge0.y * 255.0f), 0.0f, 255.0f));
            uint byte2 = uint(clamp(round(edge0.z * 255.0f), 0.0f, 255.0f));
            uint byte3 = uint(clamp(round(edge1.x * 255.0f), 0.0f, 255.0f));
            uint byte4 = uint(clamp(round(edge1.y * 255.0f), 0.0f, 255.0f));
            uint byte5 = uint(clamp(round(edge1.z * 255.0f), 0.0f, 255.0f));
            uint byte6 = uint(clamp(round(edge2.x * 255.0f), 0.0f, 255.0f));
            uint byte7 = uint(clamp(round(edge2.y * 255.0f), 0.0f, 255.0f));
            uint x0 = (byte0 << 8u) | byte1;
            uint y0 = (byte2 << 8u) | byte3;
            uint x1 = (byte4 << 8u) | byte5;
            uint y1 = (byte6 << 8u) | byte7;
            if (!(u.atlasDimensions.x > 0.0f) || !(u.atlasDimensions.y > 0.0f) ||
                x1 <= x0 || y1 <= y0 || x1 > uint(u.atlasDimensions.x + 0.5f) || y1 > uint(u.atlasDimensions.y + 0.5f)) {
                discard_fragment();
                return;
            }
            cardAtlasRect = float4(float(x0) / u.atlasDimensions.x,
                                   float(y0) / u.atlasDimensions.y,
                                   float(x1) / u.atlasDimensions.x,
                                   float(y1) / u.atlasDimensions.y);
        } else {
            cardAtlasRect = float4(rectRecord.z, rectTail.x, rectTail.y, rectTail.z);
        }
        if (length(cardCanonicalRight) <= 1.0e-5f || length(cardCanonicalUp) <= 1.0e-5f ||
            length(cardCanonicalNormal) <= 1.0e-5f || cardPhysicalSize.x <= 0.0f ||
            cardPhysicalSize.y <= 0.0f || cardAtlasRect.x < 0.0f || cardAtlasRect.y < 0.0f ||
            cardAtlasRect.z <= cardAtlasRect.x || cardAtlasRect.w <= cardAtlasRect.y ||
            cardAtlasRect.z > 1.0f || cardAtlasRect.w > 1.0f) {
            discard_fragment();
            return;
        }
    }
    // Recover the complete world frame from the current card before any
    // camera/view or lighting selection.  The UV Jacobian is entry data and
    // therefore remains valid for every surviving fragment; no per-instance
    // model_to_world() assumption is needed.  R maps the card's canonical
    // local basis into world space, while the original bounds center and
    // pivot recover the owner-relative camera/light frame.
    float3 recoveredWorldRight = du / max(duLength, 1.0e-8f);
    float3 recoveredWorldUp = dv / max(dvLength, 1.0e-8f);
    float3 recoveredWorldNormal = normalize(cross(recoveredWorldRight, recoveredWorldUp));
    float3 localRightForFrame = normalize(cardCanonicalRight);
    float3 localUpForFrame = normalize(cardCanonicalUp);
    float3 localNormalForFrame = normalize(cardCanonicalNormal);
    float3 recoveredAxisX = recoveredWorldRight * localRightForFrame.x
                           + recoveredWorldUp * localUpForFrame.x
                           + recoveredWorldNormal * localNormalForFrame.x;
    float3 recoveredAxisY = recoveredWorldRight * localRightForFrame.y
                           + recoveredWorldUp * localUpForFrame.y
                           + recoveredWorldNormal * localNormalForFrame.y;
    float3 recoveredAxisZ = recoveredWorldRight * localRightForFrame.z
                           + recoveredWorldUp * localUpForFrame.z
                           + recoveredWorldNormal * localNormalForFrame.z;
    float recoveredScaleU = duLength / max(cardPhysicalSize.x, 1.0e-6f);
    float recoveredScaleV = dvLength / max(cardPhysicalSize.y, 1.0e-6f);
    float recoveredScale = 0.5f * (recoveredScaleU + recoveredScaleV);
    float3 recoveredQuadCenter = worldPosition - du * (rawUV.x - 0.5f) - dv * (rawUV.y - 0.5f);
    float3 recoveredLocalCenter = cardPivotCenter;
    float3 recoveredPivot = recoveredQuadCenter -
        (recoveredWorldRight * dot(recoveredLocalCenter, localRightForFrame) +
         recoveredWorldUp * dot(recoveredLocalCenter, localUpForFrame) +
         recoveredWorldNormal * dot(recoveredLocalCenter, localNormalForFrame)) * recoveredScale;
    float3 recoveredBoundsWorldCenter = recoveredPivot +
        recoveredAxisX * (u.boundsCenter.x * recoveredScale) +
        recoveredAxisY * (u.boundsCenter.y * recoveredScale) +
        recoveredAxisZ * (u.boundsCenter.z * recoveredScale);
    bool recoveredFrameValid = frameValid &&
        all(isfinite(recoveredAxisX)) && all(isfinite(recoveredAxisY)) && all(isfinite(recoveredAxisZ)) &&
        all(isfinite(recoveredBoundsWorldCenter)) && recoveredScale > 1.0e-6f &&
        abs(recoveredScaleU - recoveredScaleV) <= max(0.02f * recoveredScale, 1.0e-4f);
    if (!recoveredFrameValid && (u.selection.z > 0.5f || u.metadata.w > 0.5f)) {
        discard_fragment();
        return;
    }
    if (u.gridSelection.y > 0.5f && u.grid.z > 1.0f) {
        float3 ownerZ = recoveredAxisZ;
        float ownerHorizontal = length(float2(ownerZ.x, ownerZ.z));
        if (!(ownerHorizontal > 1.0e-5f) || abs(ownerZ.y) > ownerHorizontal * 1.0e-3f || !all(isfinite(ownerZ))) {
            lightBucketValid = false;
        } else {
            float ownerYaw = atan2(ownerZ.x, ownerZ.z) * 57.29577951308232f;
            bool relativeAuthoredSun = u.gridSelection.z <= 0.5f;
            if (relativeAuthoredSun) ownerYaw = -ownerYaw;
            // Keep an exact half-step stable when atan2 contributes one ulp
            // of error (for example 315.00003f), while preserving a real
            // epsilon on either side of the boundary.
            float nearestOwnerYaw = round(ownerYaw);
            if (abs(ownerYaw - nearestOwnerYaw) < 1.0e-4f) ownerYaw = nearestOwnerYaw;
            uint bucketCount = uint(max(u.grid.z, 1.0f) + 0.5f);
            float normalizedOwnerYaw = ownerYaw - floor(ownerYaw / 360.0f) * 360.0f;
            float bucketStep = 360.0f / float(bucketCount);
            float rawLightIndex = normalizedOwnerYaw / bucketStep;
            float lowerIndexFloat = floor(rawLightIndex);
            int lowerIndex = int(lowerIndexFloat) % int(bucketCount);
            if (lowerIndex < 0) lowerIndex += int(bucketCount);
            lightBucket = uint(lowerIndex);
            lightBucketUpper = (lightBucket + 1u) % bucketCount;
            // The typed ABI marker is required before adjacent shelves are
            // sampled. A disabled marker retains the historical nearest
            // bucket behavior for older materials.
            if (u.metadata.w > 0.5f && u.gridLightInterpolation.x > 0.5f && u.gridLightInterpolation.y >= 1.0f &&
                abs(u.gridLightInterpolation.w - 2931.0f) < 0.5f) {
                lightInterpolationWeight = clamp(rawLightIndex - lowerIndexFloat, 0.0f, 1.0f);
                lightInterpolationEnabled = lightInterpolationWeight > 1.0e-6f &&
                    lightBucketUpper != lightBucket;
            } else {
                float nearestIndex = floor(rawLightIndex + 0.5f);
                int wrappedNearest = int(nearestIndex) % int(bucketCount);
                if (wrappedNearest < 0) wrappedNearest += int(bucketCount);
                lightBucket = uint(wrappedNearest);
                lightBucketUpper = lightBucket;
            }
        }
    }
    if (!lightBucketValid) { discard_fragment(); return; }
    // Geometry is shared across lighting buckets. Once the bucket is known,
    // read only its rectangle/edge records; basis, physical size and pivot
    // remain the bucket-zero values used above for frame recovery.
    if (u.metadata.w > 0.5f && u.gridSelection.y > 0.5f && u.grid.z > 1.0f && lightBucket > 0u) {
        uint row = uint(max(u.metadata.x, 0.0f) + 0.5f);
        uint texelsPerCard = uint(max(u.metadata.y, 1.0f) + 0.5f);
        float4 selectedRect = rangeFixedFanDecodeBucketRect(
            metadataTexture, u, row, texelsPerCard, lightBucket, uint(max(cardID, 0.0f)));
        if (selectedRect.x < 0.0f || selectedRect.y < 0.0f ||
            selectedRect.z <= selectedRect.x || selectedRect.w <= selectedRect.y) {
            discard_fragment(); return;
        }
        cardAtlasRect = selectedRect;
    }
    if (u.metadata.w > 0.5f && u.gridSelection.y > 0.5f &&
        u.grid.z > 1.0f && lightInterpolationEnabled) {
        uint row = uint(max(u.metadata.x, 0.0f) + 0.5f);
        uint texelsPerCard = uint(max(u.metadata.y, 1.0f) + 0.5f);
        cardAtlasRectHigh = rangeFixedFanDecodeBucketRect(
            metadataTexture, u, row, texelsPerCard, lightBucketUpper,
            uint(max(cardID, 0.0f)));
        if (cardAtlasRectHigh.x < 0.0f || cardAtlasRectHigh.y < 0.0f ||
            cardAtlasRectHigh.z <= cardAtlasRectHigh.x ||
            cardAtlasRectHigh.w <= cardAtlasRectHigh.y) {
            discard_fragment(); return;
        }
    }
    // Fixed-fan resources carry an exact integer card ID in UV1.x. When the
    // planner supplies explicit pair IDs, use them.  A hash-bound candidate
    // material may instead leave those IDs unset; for the two-card contract
    // the shader derives the nearest pair directly from the recovered view
    // direction and the two metadata normals. This keeps one shared material
    // usable by every instance without per-instance material copies.
    float2 screen = params.geometry().screen_position().xy;
    if (u.selection.z <= 0.5f && u.metadata.w > 0.5f && u.gridSelection.y > 0.5f && u.grid.y > 0.5f) {
        // Select from the four bilinear neighbors of the regular spherical
        // grid.  The candidate IDs are sorted before cumulative ownership so
        // the hash interval is stable when the nearest pair changes order at
        // an azimuth/elevation midpoint.  Duplicate pole/end-point entries
        // are harmless: their weights select the same plane.
        uint rowCount = min(uint(max(u.grid.y, 0.0f) + 0.5f), 8u);
        if (rowCount == 0u) { discard_fragment(); return; }
        auto worldToView = params.uniforms().world_to_view();
        float3 centerView = (float4(recoveredBoundsWorldCenter, 1.0f) * worldToView).xyz;
        float3 cameraView = normalize(-centerView);
        float3 axisXView = normalize((float4(recoveredAxisX, 0.0f) * worldToView).xyz);
        float3 axisYView = normalize((float4(recoveredAxisY, 0.0f) * worldToView).xyz);
        float3 axisZView = normalize((float4(recoveredAxisZ, 0.0f) * worldToView).xyz);
        float3 localCamera = float3(dot(cameraView, axisXView), dot(cameraView, axisYView), dot(cameraView, axisZView));
        bool viewValid = all(isfinite(centerView)) && all(isfinite(localCamera)) && length(localCamera) > 1.0e-5f;
        if (!viewValid) { discard_fragment(); return; }
        localCamera = normalize(localCamera);
        float requestedElevation = asin(clamp(localCamera.y, -1.0f, 1.0f)) * 57.29577951308232f;
        float requestedAzimuth = atan2(localCamera.x, -localCamera.z) * 57.29577951308232f;
        requestedAzimuth = requestedAzimuth - floor(requestedAzimuth / 360.0f) * 360.0f;
        uint lowRow = 0u, highRow = 0u;
        float vertical = 0.0f;
        float firstElevation = rangeFixedFanGridElevation(u, 0u);
        float lastElevation = rangeFixedFanGridElevation(u, rowCount - 1u);
        // Exact +Y Overhead is outside a finite top ring unless the manifest
        // publishes an explicit bounded approximation.  gridSelection.w is
        // that maximum top-ring-to-pole error in degrees; zero is fail-closed
        // and keeps the source hero responsible for uncovered Overhead views.
        if (requestedElevation > lastElevation + 1.0e-4f &&
            (u.gridSelection.w <= 0.0f || requestedElevation - lastElevation > u.gridSelection.w + 1.0e-4f)) {
            discard_fragment();
            return;
        }
        if (requestedElevation <= firstElevation) {
            lowRow = highRow = 0u;
        } else if (requestedElevation >= lastElevation) {
            lowRow = highRow = rowCount - 1u;
        } else {
            for (uint row = 0u; row + 1u < rowCount; ++row) {
                float lo = rangeFixedFanGridElevation(u, row);
                float hi = rangeFixedFanGridElevation(u, row + 1u);
                if (requestedElevation >= lo && requestedElevation <= hi) {
                    lowRow = row; highRow = row + 1u;
                    vertical = (requestedElevation - lo) / max(1.0e-6f, hi - lo);
                    break;
                }
            }
        }
        uint cardIDs[4]; float cardWeights[4];
        uint rowsForSelection[2] = { lowRow, highRow };
        float rowWeights[2] = { lowRow == highRow ? 1.0f - vertical : 1.0f - vertical, lowRow == highRow ? 0.0f : vertical };
        for (uint side = 0u; side < 2u; ++side) {
            uint row = rowsForSelection[side];
            uint count = rangeFixedFanGridRowCount(u, row);
            float step = count > 1u ? 360.0f / float(count) : 360.0f;
            float wrapped = requestedAzimuth - rangeFixedFanGridRowAzimuth(u, row);
            wrapped = wrapped - floor(wrapped / 360.0f) * 360.0f;
            float rawIndex = count > 1u ? wrapped / step : 0.0f;
            uint low = min(uint(floor(rawIndex)), count - 1u);
            uint high = count > 1u ? ((low + 1u) % count) : low;
            float horizontal = count > 1u ? rawIndex - floor(rawIndex) : 0.0f;
            uint rowOffset = rangeFixedFanGridRowOffset(u, row);
            cardIDs[side * 2u + 0u] = rowOffset + low;
            cardIDs[side * 2u + 1u] = rowOffset + high;
            cardWeights[side * 2u + 0u] = rowWeights[side] * (1.0f - horizontal);
            cardWeights[side * 2u + 1u] = rowWeights[side] * horizontal;
        }
        // Stable insertion sort by card ID; no dynamic loops or metadata scan.
        for (uint i = 1u; i < 4u; ++i) {
            uint id = cardIDs[i]; float weight = cardWeights[i]; uint j = i;
            while (j > 0u && id < cardIDs[j - 1u]) {
                cardIDs[j] = cardIDs[j - 1u]; cardWeights[j] = cardWeights[j - 1u]; --j;
            }
            cardIDs[j] = id; cardWeights[j] = weight;
        }
        float totalWeight = cardWeights[0] + cardWeights[1] + cardWeights[2] + cardWeights[3];
        if (!(totalWeight > 1.0e-6f) || !isfinite(totalWeight)) { discard_fragment(); return; }
        uint2 pixel = uint2(floor(screen));
        float hash = float(rangeFixedFanPixelHash(pixel.x, pixel.y)) / 4294967296.0f;
        float cursor = 0.0f; uint chosen = cardIDs[3];
        for (uint i = 0u; i < 4u; ++i) {
            cursor += cardWeights[i] / totalWeight;
            if (hash < cursor) { chosen = cardIDs[i]; break; }
        }
        if (abs(cardID - float(chosen)) > 0.001f) { discard_fragment(); return; }
    } else if (u.selection.z <= 0.5f && u.metadata.w > 0.5f) {
        uint metadataWidth = metadataTexture.get_width();
        uint metadataHeight = metadataTexture.get_height();
        uint texelsPerCard = uint(max(u.metadata.y, 1.0f) + 0.5f);
        uint cardCount = texelsPerCard > 0u ? metadataWidth / texelsPerCard : 0u;
        // The non-grid fallback is deliberately bounded to the historical
        // two-card contract.  A malformed or stale multi-card material must
        // fail closed; silently letting every plane survive here would turn
        // an unvalidated fan into an O(viewCount) overdraw path.
        if (cardCount > 2u) {
            discard_fragment();
            return;
        }
        // The current portable candidate is a bounded two-card fan. Larger
        // grids must be admitted with explicit planner pair IDs rather than
        // turning this fragment path into an O(viewCount) metadata scan.
        if (metadataHeight > uint(max(u.metadata.x, 0.0f) + 0.5f) &&
            texelsPerCard >= 6u && cardCount == 2u) {
            uint row = uint(max(u.metadata.x, 0.0f) + 0.5f);
            float3 localNormal0 = normalize(float3(metadataTexture.read(uint2(2u, row)).xyz) * 2.0f - 1.0f);
            float3 localNormal1 = normalize(float3(metadataTexture.read(uint2(texelsPerCard + 2u, row)).xyz) * 2.0f - 1.0f);
            auto worldToView = params.uniforms().world_to_view();
            float3 normalWorld0 = normalize(recoveredAxisX * localNormal0.x + recoveredAxisY * localNormal0.y + recoveredAxisZ * localNormal0.z);
            float3 normalWorld1 = normalize(recoveredAxisX * localNormal1.x + recoveredAxisY * localNormal1.y + recoveredAxisZ * localNormal1.z);
            float3 normalView0 = normalize((float4(normalWorld0, 0.0f) * worldToView).xyz);
            float3 normalView1 = normalize((float4(normalWorld1, 0.0f) * worldToView).xyz);
            float3 cameraView = normalize(-(float4(recoveredBoundsWorldCenter, 1.0f) * worldToView).xyz);
            float score0 = abs(dot(normalView0, cameraView));
            float score1 = abs(dot(normalView1, cameraView));
            float distance0 = acos(clamp(score0, 0.0f, 1.0f));
            float distance1 = acos(clamp(score1, 0.0f, 1.0f));
            float primaryWeight = distance1 / max(distance0 + distance1, 1.0e-6f);
            uint2 pixel = uint2(floor(screen));
            float rayHash = float(rangeFixedFanPixelHash(pixel.x, pixel.y)) / 4294967296.0f;
            float chosenCard = rayHash < primaryWeight ? 0.0f : 1.0f;
            if (abs(cardID - chosenCard) > 0.001f) {
                discard_fragment();
                return;
            }
        }
    }
    // Explicit planner pair IDs remain useful for a larger admitted grid or
    // a light-bucket-specific selection. One card is selected per pixel with
    // a shared integer screen-pixel hash so paired planes never cross-fade
    // their alpha or leave a coverage hole at a view boundary.
    if (u.selection.z > 0.5f) {
        // screen_position().xy is a documented fragment input and is shared
        // by both overlapping fan planes at the same pixel.  Hash the signed
        // integer pixel coordinates directly so paired cards cannot disagree
        // at a world-ray/ULP boundary or require an undocumented per-instance
        // camera uniform.  Swift/JS use the same floor-to-int contract.
        uint2 pixel = uint2(floor(screen));
        float rayHash = float(rangeFixedFanPixelHash(pixel.x, pixel.y)) / 4294967296.0f;
        float secondary = u.selection.y;
        float chosenCard = (secondary >= 0.0f && rayHash >= clamp(u.selection.w, 0.0f, 1.0f)) ? secondary : u.selection.x;
        if (abs(cardID - chosenCard) > 0.001f) {
            discard_fragment();
            return;
        }
    }
    // The recovered frame above is the authoritative selection frame.  Do not
    // recompute a late model-space frame after divergent card selection: that
    // would turn a validity check into a second, unused basis path.
    if ((u.selection.z > 0.5f || u.metadata.w > 0.5f) && !recoveredFrameValid) {
        discard_fragment();
        return;
    }
    float2 atlasSpan = max(cardAtlasRect.zw - cardAtlasRect.xy, float2(1.0e-8f));
    // Metadata rectangles are top-left origin while USD card UV0 is raw
    // bottom-left (v=0 at the physical bottom).  Flip only the texture sample
    // coordinate and its gradient; raw UV remains untouched for frame recovery.
    // The rect is stored in top-left row coordinates while raw USD UV0 has
    // v=0 at the physical bottom. Flip the card-local V before mapping it
    // into the rect; flipping the complete atlas after mapping would mirror
    // unrelated rows and swap endpoint shelves. The texture coordinate is
    // therefore already top-left and the explicit V gradient remains
    // negative.
    float2 atlasTopLeftUV = float2(
        mix(cardAtlasRect.x, cardAtlasRect.z, uv.x),
        mix(cardAtlasRect.y, cardAtlasRect.w, 1.0f - uv.y));
    float2 atlasUV = atlasTopLeftUV;
    // Card selection discards fragments divergently.  Use the derivatives
    // captured before that branch to choose a stable atlas mip explicitly;
    // implicit sampling derivatives would be undefined for surviving card
    // fragments at a view transition and could bleed a neighboring shelf.
    float2 atlasDdx = float2(dUVdx.x * atlasSpan.x, -dUVdx.y * atlasSpan.y);
    float2 atlasDdy = float2(dUVdy.x * atlasSpan.x, -dUVdy.y * atlasSpan.y);
    float4 associatedLow = float4(params.textures().base_color().sample(
        rangeGrassColorSampler, atlasUV, gradient2d(atlasDdx, atlasDdy)));
    float4 associatedLowEndpoint = associatedLow;
    if (u.sourceRandomEndpoint.y > 0.5f) {
        // The packed high endpoint occupies the second shelf of the same
        // associated-linear atlas.  Sampling and interpolating associated
        // RGBA keeps the proven branch/trunk invariant and avoids the
        // transparent-edge darkening caused by straight-color blending.
        float shelfScale = clamp(u.sourceRandomEndpoint.z, 1.0e-4f, 1.0f);
        // atlasUV is already normalized against the vertically combined
        // low/high resource.  Move the same normalized low-shelf coordinate
        // by the shelf offset; multiplying by shelfScale would double-shrink
        // V and sample the wrong endpoint rows.
        float2 highTopLeftUV = float2(
            atlasTopLeftUV.x,
            atlasTopLeftUV.y + (u.sharedPhysicalShelf.x > 0.5f ? 0.0f : (1.0f - shelfScale)));
        float2 highUV = highTopLeftUV;
        float2 highDdx = atlasDdx;
        float2 highDdy = atlasDdy;
        float4 associatedHighEndpoint = float4(params.textures().base_color().sample(
            rangeGrassColorSampler, highUV, gradient2d(highDdx, highDdy)));
        associatedLowEndpoint = mix(associatedLow, associatedHighEndpoint,
                                    clamp(u.sourceRandomEndpoint.x, 0.0f, 1.0f));
    }
    // Resolve the independent source-Random endpoint shelf for the adjacent
    // light bucket first, then blend the two light responses. This ordering
    // preserves separate light and Random semantics and avoids treating a
    // preblended .5 diagnostic shelf as a runtime endpoint.
    float4 associated = associatedLowEndpoint;
    if (lightInterpolationEnabled) {
        float2 highSpan = max(cardAtlasRectHigh.zw - cardAtlasRectHigh.xy, float2(1.0e-8f));
        float2 highAtlasTopLeftUV = float2(
            mix(cardAtlasRectHigh.x, cardAtlasRectHigh.z, uv.x),
            mix(cardAtlasRectHigh.y, cardAtlasRectHigh.w, 1.0f - uv.y));
        float2 highAtlasDdx = float2(dUVdx.x * highSpan.x, -dUVdx.y * highSpan.y);
        float2 highAtlasDdy = float2(dUVdy.x * highSpan.x, -dUVdy.y * highSpan.y);
        float4 associatedHighLow = float4(params.textures().base_color().sample(
            rangeGrassColorSampler, highAtlasTopLeftUV,
            gradient2d(highAtlasDdx, highAtlasDdy)));
        float4 associatedHighEndpoint = associatedHighLow;
        if (u.sourceRandomEndpoint.y > 0.5f) {
            float shelfScale = clamp(u.sourceRandomEndpoint.z, 1.0e-4f, 1.0f);
            float2 highShelfUV = float2(
                highAtlasTopLeftUV.x,
                highAtlasTopLeftUV.y + (u.sharedPhysicalShelf.x > 0.5f ? 0.0f : (1.0f - shelfScale)));
            float4 associatedHighShelf = float4(params.textures().base_color().sample(
                rangeGrassColorSampler, highShelfUV,
                gradient2d(highAtlasDdx, highAtlasDdy)));
            associatedHighEndpoint = mix(associatedHighLow, associatedHighShelf,
                                         clamp(u.sourceRandomEndpoint.x, 0.0f, 1.0f));
        }
        associated = mix(associatedLowEndpoint, associatedHighEndpoint,
                         clamp(lightInterpolationWeight, 0.0f, 1.0f));
    }
    float alpha = clamp(associated.a, 0.0f, 1.0f);
    if (alpha <= u.decode.y) {
        discard_fragment();
        return;
    }
    float3 radiance = max(associated.rgb / max(alpha, 1.0e-6f), float3(0.0f)) * u.decode.x;
    params.surface().set_base_color(half3(float3(0.0f)));
    params.surface().set_metallic(half(0.0f));
    params.surface().set_roughness(half(1.0f));
    params.surface().set_opacity(half(alpha));
    params.surface().set_emissive_color(half3(radiance));
}

// Source roof Generated/Noise/Bump closure.  The current Pass24 shingle
// family is constant-color, while the same route also accepts a source base
// texture when present.  Generated is reconstructed from the original
// Native object bounds rather than a runtime world/family box.
static float rangeRoofFBM(float3 point, constant RangeRoofSurfaceUniforms &u)
{
    float total = 0.0f;
    float amplitude = 1.0f;
    float frequency = 1.0f;
    float maximum = 0.0f;
    int detail = int(clamp(u.noise.y, 0.0f, 8.0f));
    for (int i = 0; i <= detail; ++i) {
        total += rangeLeafSNoise(point * frequency) * amplitude;
        maximum += amplitude;
        amplitude *= u.noise.z;
        frequency *= u.noise.w;
    }
    return clamp(0.5f * total / max(maximum, 1.0e-8f) + 0.5f, 0.0f, 1.0f);
}

[[stitchable]]
void opsLaunchRangeRoofSurface(realitykit::surface_parameters params,
                               constant RangeRoofSurfaceUniforms &u)
{
    auto model = params.geometry().model_position();
    float3 objectNative = float3(-model.z, -model.x, model.y);
    float3 span = max(u.generatedMax.xyz - u.generatedMin.xyz, float3(1.0e-6f));
    float3 generated = clamp((objectNative - u.generatedMin.xyz) / span, float3(0.0f), float3(1.0f));
    float3 base = u.baseColor.rgb;
    if (u.flags.x > 0.5f) {
        base = float3(params.textures().base_color().sample(rangeGrassColorSampler, generated.xy).rgb);
    }
    // Roof constants/textures are already the authored base color. The PBR
    // source material carries the same scalar in its tint for construction,
    // so multiplying by base_color_tint here would apply the grade twice.
    params.surface().set_base_color(half3(base));
    params.surface().set_metallic(half(clamp(params.material_constants().metallic_scale(), 0.0f, 1.0f)));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));
    params.surface().set_roughness(half(clamp(params.material_constants().roughness_scale(), 0.0f, 1.0f)));

    params.surface().set_normal(float3(0.0f, 0.0f, 1.0f));
    float height = rangeRoofFBM(generated * u.noise.x, u);
    float filterWidth = max(u.bump.y, 1.0e-4f);
    float heightX = rangeRoofFBM((generated + dfdx(generated) * filterWidth) * u.noise.x, u);
    float heightY = rangeRoofFBM((generated + dfdy(generated) * filterWidth) * u.noise.x, u);
    float dHeightDx = (heightX - height) / filterWidth;
    float dHeightDy = (heightY - height) / filterWidth;
    // Reuse the accepted source Bump/TBN route. Generated is only the source
    // scalar field; imported tangent/bitangent/normal remain authoritative.
    float3 tangentWorld;
    float3 bitangentWorld;
    float3 frameNormalWorld;
    float3 tangentNormal;
    float3 bumpedWorld;
    bool validFrame = u.flags.y > 0.5f &&
                      rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, frameNormalWorld);
    if (validFrame) {
        validFrame = rangeGrassBumpToTangent(
            params.geometry().world_position(), dHeightDx, dHeightDy, u.bump.x, u.bump.z,
            frameNormalWorld, tangentWorld, bitangentWorld, frameNormalWorld,
            tangentNormal, bumpedWorld);
    }
    if (validFrame) { params.surface().set_normal(float3(tangentNormal)); }

    params.surface().set_opacity(half(params.material_constants().opacity_scale()));
    params.surface().set_emissive_color(half3(float3(0.0f)));
}

// Versioned filter-before-grade consumer. Native image decode/UV/TBN and source
// appearance remain separate gates; no original recipe/ABI is reinterpreted.
[[stitchable]]
void opsLaunchRangeSourceImageGradeSurfaceV1(realitykit::surface_parameters params,
                                            constant RangeSourceImageGradeUniformsV1 &u)
{
    if (u.operations.w != 791.0f) { discard_fragment(); return; }
    float2 imageUV;
    if (u.operations.z > 0.5f) {
        // Compiled axis and separately rounded source utility operations;
        // native coordinate evidence remains distinct from source ORCO.
        float3 generated = rangeSourceImageGeneratedV1(params.geometry().model_position(), u.texscale.xyz, u.texloc.xyz);
        imageUV = (generated * u.mapping.xyz).xy;
    } else {
        imageUV = params.geometry().uv0();
        imageUV.y = 1.0f - imageUV.y; // imported USD texture lookup convention
        imageUV *= u.mapping.xy;
    }
    if (!all(isfinite(imageUV))) { discard_fragment(); return; }
    auto textures = params.textures();
    float3 base = float3(textures.base_color().sample(rangeFloorMicroSampler, imageUV).rgb);
    float3 ao = float3(textures.ambient_occlusion().sample(rangeFloorMicroSampler, imageUV).rgb);
    float3 color = rangeSourceImageGradeV1(base, ao, u);
    if (!all(isfinite(color))) { discard_fragment(); return; }
    params.surface().set_base_color(half3(color));
    params.surface().set_roughness(half(textures.roughness().sample(rangeFloorMicroSampler, imageUV).r));
    params.surface().set_metallic(half(clamp(params.material_constants().metallic_scale(), 0.0f, 1.0f)));
    params.surface().set_specular(half(max(params.material_constants().specular_scale(), 0.0f)));
    // Image lookup follows its independent route above; the active source
    // tangent UV is the resolved imported channel0, not Generated coordinates.
    float3 decoded = float3(textures.normal().sample(rangeFloorMicroSampler, imageUV).rgb) * 2.0f - 1.0f;
    float3 candidate = float3(decoded.xy * u.operations.x, mix(1.0f, decoded.z, saturate(u.operations.x)));
    float3 mapped;
    if (rangeGrassDirection(candidate, mapped)) {
        // Preserve the actual original signed world frame and setter contract.
        // This is native frame consistency, not source Mikk interpolation proof.
        float3 t, b, n, worldNormal, tangentNormal;
        if (rangeGrassWorldFrame(params, t, b, n) &&
            rangeGrassDirection(t * mapped.x + b * mapped.y + n * mapped.z, worldNormal) &&
            rangeGrassWorldToTangent(worldNormal, t, b, n, tangentNormal)) {
            params.surface().set_normal(tangentNormal);
        } else { params.surface().set_normal(float3(0.0f, 0.0f, 1.0f)); }
    } else { params.surface().set_normal(float3(0.0f, 0.0f, 1.0f)); }
    params.surface().set_ambient_occlusion(half(1.0f));
    params.surface().set_opacity(half(1.0f));
    params.surface().set_emissive_color(half3(0.0f));
}

// Normal-only V1 custom float4 is [strength, source R, G, B]. No legacy ABI changes.
[[visible]]
void opsLaunchRangeSourceNormalSurfaceV1(realitykit::surface_parameters params)
{
    auto surface = params.surface();
    auto constants = params.material_constants();
    surface.set_base_color(half3(0.0f));
    surface.set_roughness(half(1.0f));
    surface.set_metallic(half(0.0f));
    surface.set_specular(half(0.0f));
    surface.set_ambient_occlusion(half(1.0f));
    surface.set_opacity(half(1.0f));
    surface.set_emissive_color(half3(0.0f));
    surface.set_normal(float3(0.0f, 0.0f, 1.0f));
    float4 operation = params.uniforms().custom_parameter();
    if (!all(isfinite(operation)) || operation.x < 0.0f ||
        any(operation.yzw < 0.0f) || any(operation.yzw > 65504.0f)) { return; }
    float roughness = constants.roughness_scale();
    float metallic = constants.metallic_scale();
    float specular = constants.specular_scale();
    if (!isfinite(roughness) || !isfinite(metallic) || !isfinite(specular) || specular > 65504.0f) { return; }
    surface.set_base_color(half3(operation.yzw));
    surface.set_roughness(half(clamp(roughness, 0.0f, 1.0f)));
    surface.set_metallic(half(clamp(metallic, 0.0f, 1.0f)));
    surface.set_specular(half(max(specular, 0.0f)));
    float2 uv = params.geometry().uv0();
    uv.y = 1.0f - uv.y;
    if (!all(isfinite(uv))) { return; }
    float3 packed = float3(params.textures().normal().sample(rangeFloorMicroSampler, uv).rgb);
    float3 mapped, tangentWorld, bitangentWorld, normalWorld;
    if (rangeSourceNormalMapStrengthV1(packed, operation.x, mapped) &&
        rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, normalWorld)) {
        // Getters are world-space, setter is tangent-space. No extra model
        // transform or orthogonalized frame; this is native consistency only.
        surface.set_normal(mapped);
    }
}

// Distinct four-image V1 ABI. Old entrypoints and uniform layouts are unchanged.
[[visible]]
void opsLaunchRangeSourceFourImageSurfaceV1(realitykit::surface_parameters params)
{
    auto surface = params.surface();
    surface.set_base_color(half3(0.0f));
    surface.set_roughness(half(1.0f));
    surface.set_metallic(half(0.0f));
    surface.set_specular(half(0.0f));
    surface.set_ambient_occlusion(half(1.0f));
    surface.set_opacity(half(1.0f));
    surface.set_emissive_color(half3(0.0f));
    surface.set_normal(float3(0.0f, 0.0f, 1.0f));
    float4 operation = params.uniforms().custom_parameter();
    if (any(as_type<uint4>(operation) != uint4(1046068752u, 1060574547u, 1033099722u, 1065353216u))) { return; }
    float2 uv = params.geometry().uv0();
    uv.y = 1.0f - uv.y;
    if (!all(isfinite(uv))) { return; }
    auto textures = params.textures();
    float3 base = float3(textures.base_color().sample(rangeFloorMicroSampler, uv).rgb);
    float3 packed = float3(textures.normal().sample(rangeFloorMicroSampler, uv).rgb);
    float3 roughRGB = float3(textures.roughness().sample(rangeFloorMicroSampler, uv).rgb);
    float3 metalRGB = float3(textures.metallic().sample(rangeFloorMicroSampler, uv).rgb);
    float roughness, metallic;
    float specular = params.material_constants().specular_scale();
    if (!all(isfinite(base)) || any(abs(base) > 65504.0f) || !isfinite(specular) || specular < 0.0f || specular > 65504.0f ||
        !rangeSourceFourImageScalarV1(roughRGB, operation.xyz, roughness) ||
        !rangeSourceFourImageScalarV1(metalRGB, operation.xyz, metallic)) { return; }
    surface.set_base_color(half3(base));
    surface.set_roughness(half(roughness));
    surface.set_metallic(half(metallic));
    surface.set_specular(half(specular));
    float3 mapped, tangentWorld, bitangentWorld, normalWorld;
    if (rangeSourceNormalMapStrengthV1(packed, operation.w, mapped) &&
        rangeGrassWorldFrame(params, tangentWorld, bitangentWorld, normalWorld)) {
        // Native UV0 frame/setter contract only; no claimed source Mikk frame.
        surface.set_normal(mapped);
    }
}
