// SPDX-License-Identifier: AGPL-3.0-or-later
// Source-generated row41 diagnostic surface.  This entrypoint is intentionally
// not wired into the generic manifest/material route: the native getter and
// tangent-setter contract remains a caller qualification, not a source-math
// assertion.

#pragma METAL fp math_mode(safe)
#pragma METAL fp contract(off)
#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
#include "Native29SourceNoiseShared_PC_R2.h"

using namespace metal;

static float3 rangeSourceGeneratedConstantBumpModelToSource(float3 modelP)
{
    return float3(-modelP.z, -modelP.x, modelP.y);
}

static float3 rangeSourceGeneratedConstantBumpSourceToModel(float3 sourceP)
{
    return float3(-sourceP.y, sourceP.z, -sourceP.x);
}

// Each multiply and subtract is a separate Float32 expression.  Callers must
// provide the exact captured texspace scale/location; no AABB/clamp is valid.
static float3 rangeSourceGeneratedConstantBumpGenerated(float3 modelP,
                                                        float3 texspaceScale,
                                                        float3 texspaceLocation)
{
    float3 sourceP = rangeSourceGeneratedConstantBumpModelToSource(modelP);
    return float3(sourceP.x * texspaceScale.x - texspaceLocation.x,
                  sourceP.y * texspaceScale.y - texspaceLocation.y,
                  sourceP.z * texspaceScale.z - texspaceLocation.z);
}

static float3 rangeSourceGeneratedConstantBumpCross(float3 a, float3 b)
{
    return float3(a.y * b.z - a.z * b.y,
                  a.z * b.x - a.x * b.z,
                  a.x * b.y - a.y * b.x);
}

static float rangeSourceGeneratedConstantBumpDot(float3 a, float3 b)
{
    return (a.x * b.x + a.y * b.y) + a.z * b.z;
}

static float rangeSourceGeneratedConstantBumpLength(float3 value)
{
    return sqrt(rangeSourceGeneratedConstantBumpDot(value, value));
}

// Keep the shader-side admission predicate identical to the CPU frame type:
// nonfinite/zero transforms and scale-relative ill-conditioned transforms are
// rejected before either normal direction is returned.
static bool rangeSourceGeneratedConstantBumpTransformValid(
    float3 column0, float3 column1, float3 column2)
{
    if (!all(isfinite(column0)) || !all(isfinite(column1)) || !all(isfinite(column2))) { return false; }
    float3 cofactor0 = rangeSourceGeneratedConstantBumpCross(column1, column2);
    float3 cofactor1 = rangeSourceGeneratedConstantBumpCross(column2, column0);
    float3 cofactor2 = rangeSourceGeneratedConstantBumpCross(column0, column1);
    float determinant = rangeSourceGeneratedConstantBumpDot(column0, cofactor0);
    float maximumColumnLength = max(rangeSourceGeneratedConstantBumpLength(column0),
                                    max(rangeSourceGeneratedConstantBumpLength(column1),
                                        rangeSourceGeneratedConstantBumpLength(column2)));
    float maximumCofactorLength = max(rangeSourceGeneratedConstantBumpLength(cofactor0),
                                      max(rangeSourceGeneratedConstantBumpLength(cofactor1),
                                          rangeSourceGeneratedConstantBumpLength(cofactor2)));
    float conditionEstimate = (maximumColumnLength * maximumCofactorLength) / abs(determinant);
    return isfinite(determinant) && determinant != 0.0f &&
           isfinite(maximumColumnLength) && maximumColumnLength > 0.0f &&
           isfinite(maximumCofactorLength) && maximumCofactorLength > 0.0f &&
           isfinite(conditionEstimate) && conditionEstimate <= 1000000.0f;
}

static bool rangeSourceGeneratedConstantBumpNormalize(float3 value,
                                                      thread float3 &normalized)
{
    float lengthSquared = rangeSourceGeneratedConstantBumpDot(value, value);
    if (!isfinite(lengthSquared) || lengthSquared <= 0.0f) { return false; }
    normalized = value * rsqrt(lengthSquared);
    return all(isfinite(normalized));
}

// Q^T * M^T * runtimeWorldN.  This is a mathematical source-frame direction
// conversion only; it does not assert RealityKit geometry.normal space.
static bool rangeSourceGeneratedConstantBumpWorldToSourceNormal(
    float3 runtimeWorldN, float3 modelToWorldColumn0,
    float3 modelToWorldColumn1, float3 modelToWorldColumn2,
    thread float3 &sourceN)
{
    if (!rangeSourceGeneratedConstantBumpTransformValid(
            modelToWorldColumn0, modelToWorldColumn1, modelToWorldColumn2)) { return false; }
    float3 worldN;
    if (!rangeSourceGeneratedConstantBumpNormalize(runtimeWorldN, worldN)) { return false; }
    float3 modelCovector = float3(
        rangeSourceGeneratedConstantBumpDot(modelToWorldColumn0, worldN),
        rangeSourceGeneratedConstantBumpDot(modelToWorldColumn1, worldN),
        rangeSourceGeneratedConstantBumpDot(modelToWorldColumn2, worldN));
    float3 sourceCovector = rangeSourceGeneratedConstantBumpModelToSource(modelCovector);
    return rangeSourceGeneratedConstantBumpNormalize(sourceCovector, sourceN);
}

// M^-T * Q * sourceN.  The signed determinant is retained, including mirror
// transforms; no backface convention is invented here.
static bool rangeSourceGeneratedConstantBumpSourceToWorldNormal(
    float3 sourceN, float3 modelToWorldColumn0,
    float3 modelToWorldColumn1, float3 modelToWorldColumn2,
    thread float3 &worldN)
{
    if (!rangeSourceGeneratedConstantBumpTransformValid(
            modelToWorldColumn0, modelToWorldColumn1, modelToWorldColumn2)) { return false; }
    float3 normalizedSource;
    if (!rangeSourceGeneratedConstantBumpNormalize(sourceN, normalizedSource)) { return false; }
    float3 modelN = rangeSourceGeneratedConstantBumpSourceToModel(normalizedSource);
    float3 cofactor0 = rangeSourceGeneratedConstantBumpCross(modelToWorldColumn1, modelToWorldColumn2);
    float3 cofactor1 = rangeSourceGeneratedConstantBumpCross(modelToWorldColumn2, modelToWorldColumn0);
    float3 cofactor2 = rangeSourceGeneratedConstantBumpCross(modelToWorldColumn0, modelToWorldColumn1);
    float determinant = rangeSourceGeneratedConstantBumpDot(modelToWorldColumn0, cofactor0);
    float3 transformed = (cofactor0 * modelN.x + cofactor1 * modelN.y + cofactor2 * modelN.z) / determinant;
    return rangeSourceGeneratedConstantBumpNormalize(transformed, worldN);
}

// Exact PC-proven 3-D FBM substrate: generated coordinates are Float32 and
// the shared entry applies the authored Scale=30 once.  This scalar is not a
// Bump derivative or a surface binding.
static float rangeSourceGeneratedConstantBumpNoise(float3 generated)
{
    return native29_source_noise_fbm3_generated(generated.x, generated.y, generated.z);
}

// The exact captured PC node_bump operator.  This is deliberately a helper,
// not a stitchable surface: native normal getter/setter and backface space
// remain unqualified even though source front-facing/invert linkage is pinned.
static bool rangeSourceGeneratedConstantBumpApply(
    float strength, float distance, float filterWidth, float height,
    float2 heightXY, float3 normal, float3 dPdx, float3 dPdy,
    bool frontFacing, float invertSign, thread float3 &result)
{
    if (!isfinite(strength) || !isfinite(distance) || !isfinite(filterWidth) ||
        !isfinite(height) || !all(isfinite(heightXY)) ||
        !all(isfinite(normal)) || !all(isfinite(dPdx)) || !all(isfinite(dPdy)) ||
        !isfinite(invertSign) || distance <= 0.0f || filterWidth <= 0.0f ||
        (invertSign != 1.0f && invertSign != -1.0f)) { return false; }

    float3 unitNormal;
    if (!rangeSourceGeneratedConstantBumpNormalize(normal, unitNormal)) { return false; }
    float3 Rx = rangeSourceGeneratedConstantBumpCross(dPdy, unitNormal);
    float3 Ry = rangeSourceGeneratedConstantBumpCross(unitNormal, dPdx);
    float det = rangeSourceGeneratedConstantBumpDot(dPdx, Rx);
    if (!isfinite(det) || det == 0.0f) { return false; }

    float2 dHd = heightXY - float2(height);
    float3 surfgrad = dHd.x * Rx + dHd.y * Ry;
    float effectiveDistance = distance * (frontFacing ? invertSign : -invertSign);
    float determinantSign = det > 0.0f ? 1.0f : -1.0f;
    float3 full = filterWidth * abs(det) * unitNormal -
                  effectiveDistance * determinantSign * surfgrad;
    float3 fullNormal;
    if (!rangeSourceGeneratedConstantBumpNormalize(full, fullNormal)) { return false; }

    float appliedStrength = max(strength, 0.0f);
    float3 mixed = mix(unitNormal, fullNormal, appliedStrength);
    return rangeSourceGeneratedConstantBumpNormalize(mixed, result);
}

// EEVEE's GPU path re-evaluates the height at generated-coordinate offsets;
// it does not differentiate height and divide by filterWidth.  The caller
// supplies the generated-coordinate derivatives and the explicit derivative
// scale, so this helper remains independent of any native surface ABI.
static bool rangeSourceGeneratedConstantBumpNoiseHeightSamples(
    float3 generated, float3 dGeneratedDx, float3 dGeneratedDy,
    float filterWidth, float derivativeScale, thread float &height,
    thread float2 &heightXY)
{
    if (!all(isfinite(generated)) || !all(isfinite(dGeneratedDx)) ||
        !all(isfinite(dGeneratedDy)) || !isfinite(filterWidth) ||
        !isfinite(derivativeScale) || filterWidth <= 0.0f) { return false; }
    float delta = filterWidth * derivativeScale;
    if (!isfinite(delta)) { return false; }
    height = rangeSourceGeneratedConstantBumpNoise(generated);
    heightXY = float2(
        rangeSourceGeneratedConstantBumpNoise(generated + dGeneratedDx * delta),
        rangeSourceGeneratedConstantBumpNoise(generated + dGeneratedDy * delta));
    return isfinite(height) && all(isfinite(heightXY));
}

// Five Float4 lanes are the complete immutable row41 binding.  The runtime
// model-to-world matrix is read from RealityKit's per-draw uniforms so the
// caller cannot accidentally bind a second, stale transform ABI.
struct RangeSourceGeneratedConstantBumpUniforms {
    float4 frameScale;     // xyz: captured 0.5 / source texspace size; w: derivativeScale
    float4 frameLocation;  // xyz: separately-rounded Generated location
    float4 baseColor;      // authored linear RGB + opaque alpha
    float4 surface;        // metallic, roughness, strength, distance
    float4 bump;           // filterWidth, invertSign (+1 for authored false), marker
};

static void rangeSourceGeneratedConstantBumpInvalid(realitykit::surface_parameters p)
{
    p.surface().set_base_color(half3(0.0f));
    p.surface().set_emissive_color(half3(1.0f, 0.0f, 1.0f));
    p.surface().set_roughness(half(1.0f));
    p.surface().set_metallic(half(0.0f));
    p.surface().set_opacity(half(1.0f));
}

static bool rangeSourceGeneratedConstantBumpWorldToSetter(
    float3 worldNormal, float3 tangent, float3 bitangent, float3 frameNormal,
    thread float3 &setter)
{
    float3 t, b, n, normalizedWorld;
    if (!rangeSourceGeneratedConstantBumpNormalize(tangent, t) ||
        !rangeSourceGeneratedConstantBumpNormalize(bitangent, b) ||
        !rangeSourceGeneratedConstantBumpNormalize(frameNormal, n) ||
        !rangeSourceGeneratedConstantBumpNormalize(worldNormal, normalizedWorld)) { return false; }
    float3 frameCross;
    if (!rangeSourceGeneratedConstantBumpNormalize(
            rangeSourceGeneratedConstantBumpCross(t, b), frameCross)) { return false; }
    float handed = rangeSourceGeneratedConstantBumpDot(n, frameCross);
    if (!isfinite(handed) || abs(handed) < 0.999f) { return false; }

    // Solve world = tangent*x + bitangent*y + normal*z with the signed
    // cofactor system.  Dot projections are valid only for an orthonormal
    // frame and silently skew sheared/non-uniform frames.
    float3 cofactor0 = rangeSourceGeneratedConstantBumpCross(b, n);
    float3 cofactor1 = rangeSourceGeneratedConstantBumpCross(n, t);
    float3 cofactor2 = rangeSourceGeneratedConstantBumpCross(t, b);
    float determinant = rangeSourceGeneratedConstantBumpDot(t, cofactor0);
    if (!isfinite(determinant) || abs(determinant) <= 1.0e-4f) { return false; }
    float3 coefficients = float3(
        rangeSourceGeneratedConstantBumpDot(normalizedWorld, cofactor0),
        rangeSourceGeneratedConstantBumpDot(normalizedWorld, cofactor1),
        rangeSourceGeneratedConstantBumpDot(normalizedWorld, cofactor2)) / determinant;
    return rangeSourceGeneratedConstantBumpNormalize(coefficients, setter);
}

// Dedicated diagnostic construction target.  It performs source-coordinate
// Noise/Bump and writes the actual source constant PBR values, but no caller
// in the ordinary scene publishes this material until the native frame and
// backface behavior have a rendered qualification.
[[stitchable]]
void opsLaunchRangeSourceGeneratedConstantBumpSurfaceV1(
    realitykit::surface_parameters p,
    constant RangeSourceGeneratedConstantBumpUniforms &u)
    RK_AVAILABILITY_IOS_18 RK_AVAILABILITY_MACOS_15
{
    if (!all(isfinite(u.frameScale)) || !all(isfinite(u.frameLocation)) ||
        !all(isfinite(u.baseColor)) || !all(isfinite(u.surface)) ||
        !all(isfinite(u.bump)) || u.frameScale.x <= 0.0f ||
        u.frameScale.y <= 0.0f || u.frameScale.z <= 0.0f ||
        u.frameScale.w <= 0.0f || u.surface.x < 0.0f || u.surface.x > 1.0f ||
        u.surface.y < 0.0f || u.surface.y > 1.0f || u.surface.z < 0.0f ||
        u.surface.w <= 0.0f || u.bump.x <= 0.0f ||
        (u.bump.y != 1.0f && u.bump.y != -1.0f) ||
        u.bump.z != 1.0f) { rangeSourceGeneratedConstantBumpInvalid(p); return; }

    float3 tangent, bitangent, nativeNormal;
    if (!rangeSourceGeneratedConstantBumpNormalize(p.geometry().tangent(), tangent) ||
        !rangeSourceGeneratedConstantBumpNormalize(p.geometry().bitangent(), bitangent) ||
        !rangeSourceGeneratedConstantBumpNormalize(p.geometry().normal(), nativeNormal)) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }
    float3 frameCross;
    if (!rangeSourceGeneratedConstantBumpNormalize(
            rangeSourceGeneratedConstantBumpCross(tangent, bitangent), frameCross)) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }
    float handed = rangeSourceGeneratedConstantBumpDot(nativeNormal, frameCross);
    // The imported carrier is split-normal and the getter is expected to be
    // face-oriented.  An ambiguous frame is a typed diagnostic failure, not
    // a permission to use a flat normal.
    if (!isfinite(handed) || abs(handed) < 0.999f) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }
    bool frontFacing = handed > 0.0f;

    float4x4 model4 = p.uniforms().model_to_world();
    float3x3 model = float3x3(model4[0].xyz, model4[1].xyz, model4[2].xyz);
    float3 modelColumn0 = model[0], modelColumn1 = model[1], modelColumn2 = model[2];
    if (!rangeSourceGeneratedConstantBumpTransformValid(modelColumn0, modelColumn1, modelColumn2) ||
        rangeSourceGeneratedConstantBumpDot(modelColumn0,
            rangeSourceGeneratedConstantBumpCross(modelColumn1, modelColumn2)) <= 0.0f) {
        // Mirrored presentation is held out until the native caller's
        // front/back convention is measured.  The mathematical helper keeps
        // signed determinants for independent CPU tests.
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }

    float3 modelPosition = p.geometry().model_position();
    float3 sourcePosition = rangeSourceGeneratedConstantBumpModelToSource(modelPosition);
    float3 generated = float3(
        sourcePosition.x * u.frameScale.x - u.frameLocation.x,
        sourcePosition.y * u.frameScale.y - u.frameLocation.y,
        sourcePosition.z * u.frameScale.z - u.frameLocation.z);
    float3 sourceDerivativeX = rangeSourceGeneratedConstantBumpModelToSource(
        dfdx(modelPosition));
    float3 sourceDerivativeY = rangeSourceGeneratedConstantBumpModelToSource(
        dfdy(modelPosition));
    // Noise offsets differentiate the actual Float32 Generated value, not an
    // analytically reassociated affine expression.  Bump still receives the
    // source-position derivatives below, in source-world units.
    float3 generatedDerivativeX = dfdx(generated);
    float3 generatedDerivativeY = dfdy(generated);
    if (!all(isfinite(generated)) || !all(isfinite(sourceDerivativeX)) ||
        !all(isfinite(sourceDerivativeY)) || !all(isfinite(generatedDerivativeX)) ||
        !all(isfinite(generatedDerivativeY))) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }

    float3 sourceNormal;
    if (!rangeSourceGeneratedConstantBumpWorldToSourceNormal(
            nativeNormal, modelColumn0, modelColumn1, modelColumn2, sourceNormal)) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }
    float height;
    float2 heightXY;
    if (!rangeSourceGeneratedConstantBumpNoiseHeightSamples(
            generated, generatedDerivativeX, generatedDerivativeY, u.bump.x,
            u.frameScale.w, height, heightXY)) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }
    float3 bumpedSource;
    if (!rangeSourceGeneratedConstantBumpApply(
            u.surface.z, u.surface.w, u.bump.x, height, heightXY, sourceNormal,
            sourceDerivativeX, sourceDerivativeY, frontFacing, u.bump.y, bumpedSource)) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }
    float3 worldNormal;
    if (!rangeSourceGeneratedConstantBumpSourceToWorldNormal(
            bumpedSource, modelColumn0, modelColumn1, modelColumn2, worldNormal)) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }
    float3 tangentNormal;
    if (!rangeSourceGeneratedConstantBumpWorldToSetter(
            worldNormal, tangent, bitangent, nativeNormal, tangentNormal)) {
        rangeSourceGeneratedConstantBumpInvalid(p); return;
    }

    p.surface().set_base_color(half3(u.baseColor.xyz));
    p.surface().set_roughness(half(u.surface.y));
    p.surface().set_metallic(half(u.surface.x));
    p.surface().set_specular(half(p.material_constants().specular_scale()));
    p.surface().set_ambient_occlusion(half(1.0f));
    p.surface().set_opacity(half(u.baseColor.w));
    p.surface().set_emissive_color(half3(0.0f));
    p.surface().set_normal(tangentNormal);
}
