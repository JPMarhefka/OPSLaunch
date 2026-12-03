// SPDX-License-Identifier: AGPL-3.0-or-later
#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;
// Source-local safe arithmetic preserves interp/ordered dots and finite guards.
// Old translation units retain their existing compiler settings. Square roots
// below select precise functions explicitly, independently of the build default.
#pragma METAL fp math_mode(safe)
#pragma METAL fp contract(off)
#include "RangeMulchMaterialOperationsShared.h"

constexpr sampler rangeMulchDiagnosticSampler(coord::normalized, address::repeat,
    filter::linear, mip_filter::linear, max_anisotropy(4));

static bool rangeMulchNativeFrameNormal(realitykit::surface_parameters params,
                                        float3 beforeBasis, thread float3 &tangentNormal) {
    // Native UV0 diagnostic only. These getters are world vectors; preserve
    // their signed, possibly nonorthogonal frame rather than inventing T/B.
    const float3 t = float3(params.geometry().tangent());
    const float3 b = float3(params.geometry().bitangent());
    const float3 n = float3(params.geometry().normal());
    tangentNormal = float3(0.0f);
    if (!all(isfinite(t)) || !all(isfinite(b)) || !all(isfinite(n)) || !all(isfinite(beforeBasis))) { return false; }
    const float scale = precise::sqrt(dot(t,t))*precise::sqrt(dot(b,b))*precise::sqrt(dot(n,n));
    const float3 c0 = cross(b,n), c1 = cross(n,t), c2 = cross(t,b);
    const float d = dot(t,c0);
    if (!isfinite(scale) || scale <= 0.0f || !isfinite(d) || abs(d) <= 1.0e-4f*scale) { return false; }
    const float3 world = t*beforeBasis.x+b*beforeBasis.y+n*beforeBasis.z;
    const float length2 = dot(world,world);
    if (!all(isfinite(world)) || !isfinite(length2) || length2 <= 0.0f) { return false; }
    const float3 unitWorld = world/precise::sqrt(length2);
    const float3 coefficients = float3(dot(unitWorld,c0),dot(unitWorld,c1),dot(unitWorld,c2))/d;
    const float coefficientLength2 = dot(coefficients,coefficients);
    if (!all(isfinite(coefficients)) || !isfinite(coefficientLength2) || coefficientLength2 <= 0.0f) { return false; }
    tangentNormal = coefficients/precise::sqrt(coefficientLength2);
    return all(isfinite(tangentNormal));
}

[[visible]]
void opsLaunchRangeMulchLinearDiagnosticSurfaceV1(realitykit::surface_parameters params) {
    auto surface = params.surface();
    // Invalid inputs are opaque emissive magenta, not a plausible flat material.
    // Swift cannot receive a fragment error; this diagnostic failure is visible.
    surface.set_base_color(half3(0.0f));
    surface.set_emissive_color(half3(1.0f,0.0f,1.0f));
    surface.set_roughness(half(1.0f)); surface.set_metallic(half(0.0f));
    surface.set_specular(half(0.0f)); surface.set_ambient_occlusion(half(1.0f));
    surface.set_opacity(half(1.0f)); surface.set_normal(float3(0.0f,0.0f,1.0f));
    const float4 operation = params.uniforms().custom_parameter();
    if (any(as_type<uint4>(operation) != uint4(1046068752u,1060574547u,1033099722u,1051595899u))) { return; }
    float2 uv = params.geometry().uv0();
    uv.y = 1.0f-uv.y; // Existing imported UV0 already contains ObjectXY*.625.
    if (!all(isfinite(uv))) { return; }
    const auto textures = params.textures();
    const float3 baseSample = float3(textures.base_color().sample(rangeMulchDiagnosticSampler,uv).rgb);
    const float3 normalSample = float3(textures.normal().sample(rangeMulchDiagnosticSampler,uv).rgb);
    const float3 roughSample = float3(textures.roughness().sample(rangeMulchDiagnosticSampler,uv).rgb);
    float3 base, beforeBasis, tangentNormal; float roughness;
    const float specular = params.material_constants().specular_scale();
    if (!range_mulch_reference::multiply_display_p3(baseSample,base) || any(abs(base)>65504.0f) ||
        !range_mulch_reference::roughness(roughSample,operation.xyz,roughness) ||
        !range_mulch_reference::normal_before_basis(normalSample,operation.w,beforeBasis) ||
        !rangeMulchNativeFrameNormal(params,beforeBasis,tangentNormal) ||
        !isfinite(specular) || specular<0.0f || specular>65504.0f) { return; }
    surface.set_base_color(half3(base)); surface.set_roughness(half(roughness));
    surface.set_specular(half(specular)); surface.set_normal(tangentNormal);
    surface.set_emissive_color(half3(0.0f));
}
