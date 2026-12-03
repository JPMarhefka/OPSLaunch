// SPDX-License-Identifier: AGPL-3.0-or-later
#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
#include "RangeSourceRampWeightOperationsShared.h"
using namespace metal;
constexpr sampler rampWeightSampler(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear,max_anisotropy(4));

inline void opsLaunchRangeSourceRampWeightSurfaceImplementationV1(realitykit::surface_parameters p,constant RangeSourceRampWeightUniforms &u) RK_AVAILABILITY_IOS_18 RK_AVAILABILITY_MACOS_15 {
    float2 uv=p.geometry().uv0();uv.y=1.0f-uv.y;
    float w=float(p.textures().custom().sample(rampWeightSampler,uv).r);
    float3 rgb=range_ramp_weight::output_rgb(range_ramp_weight::literal_ramp(w,u.endpoint0.xyz,u.endpoint1.xyz),u);
    if(!range_ramp_weight::valid(u)||!all(isfinite(uv))||!isfinite(w)||w<-.00002f||w>1.00002f||!all(isfinite(rgb))) {
        p.surface().set_base_color(half3(0));p.surface().set_emissive_color(half3(1,0,1));p.surface().set_opacity(half(1));return;
    }
    p.surface().set_base_color(half3(rgb));p.surface().set_roughness(half(u.surface.x));p.surface().set_metallic(half(0));
    p.surface().set_specular(p.material_constants().specular_scale());p.surface().set_ambient_occlusion(half(1));
    p.surface().set_opacity(half(1));p.surface().set_emissive_color(half3(0));
}

[[stitchable]] void opsLaunchRangeSourceRampWeightSurfaceV1(realitykit::surface_parameters p,constant RangeSourceRampWeightUniforms &u) RK_AVAILABILITY_IOS_18 RK_AVAILABILITY_MACOS_15 {
    opsLaunchRangeSourceRampWeightSurfaceImplementationV1(p,u);
}
