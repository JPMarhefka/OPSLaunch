// SPDX-License-Identifier: AGPL-3.0-or-later
#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;
// Preserve actual app fast/fp32-fast command flags, with source-local ordered
// arithmetic. This does not override fast attributes inside SDK inline methods.
#pragma METAL fp math_mode(safe)
#pragma METAL fp contract(off)
#include "RangeSourceFloorOperationsShared.h"
#include "RangeSourceBunkerNoiseShared.h"

constexpr sampler floorSampler(coord::normalized,address::repeat,filter::linear,mip_filter::linear,max_anisotropy(4));
static void floor_invalid(realitykit::surface_parameters p){p.surface().set_base_color(half3(0));p.surface().set_emissive_color(half3(1,0,1));p.surface().set_opacity(half(1));}
static bool floor_raster_bump(float3 sourceWorld,float dx,float dy,float3 n,constant RangeSourceFloorUniforms &u,thread float3 &out){
    float3 px=dfdx(sourceWorld),py=dfdy(sourceWorld),rx=cross(py,n),ry=cross(n,px);
    float determinant=dot(px,rx),area=length(px)*length(py);
    if(!all(isfinite(px))||!all(isfinite(py))||!isfinite(dx)||!isfinite(dy)||!isfinite(area)||area<=0||!isfinite(determinant)||abs(determinant)<=1e-4f*area)return false;
    float3 full;if(!range_floor::unit(n-u.bump.y*(dx*rx+dy*ry)/determinant,full))return false;
    return range_floor::unit(n+u.bump.x*(full-n),out);
}
// Ordinary shared body permits an eventual getter witness without nesting
// stitchable entrypoints. No source Noise/raster/BRDF or signed-Z equivalence.
static void range_source_floor_surface(realitykit::surface_parameters p,constant RangeSourceFloorUniforms &u) RK_AVAILABILITY_IOS_18 RK_AVAILABILITY_MACOS_15 {
    float3 t=p.geometry().tangent(),b=p.geometry().bitangent(),n=p.geometry().normal(),frontN,nUnit;
    if(!range_floor::unit(cross(t,b),frontN)||!range_floor::unit(n,nUnit)){floor_invalid(p);return;}
    float face=dot(frontN,nUnit);if(!isfinite(face)||abs(face)<0.999f){floor_invalid(p);return;}
    float4x4 m4=p.uniforms().model_to_world();float3x3 model=float3x3(m4[0].xyz,m4[1].xyz,m4[2].xyz);
    float3 c0=cross(model[1],model[2]),c1=cross(model[2],model[0]),c2=cross(model[0],model[1]);float det=dot(model[0],c0);
    if(!isfinite(det)||det==0){floor_invalid(p);return;}float3x3 normalToWorld=float3x3(c0,c1,c2)/det;
    float3 localNg;if(!range_floor::unit(transpose(model)*frontN,localNg)){floor_invalid(p);return;}
    float3 sourceN;if(!range_floor::source_normal(p.geometry().uv2().xyz,range_floor::inverse_q(localNg),face<0,sourceN)){floor_invalid(p);return;}
    float3 sourceObject=range_floor::inverse_q(p.geometry().model_position());
    // The strict model binding pins source owner identity. Native presentation
    // never changes source WORLD Noise/mowing/Bump units or image coordinates.
    float3 sourceWorld=sourceObject;
    float3 mapped=range_floor::point_mapping(sourceObject,u.objectScaleScan.xyz,u.objectLocationRotation);
    float2 sourceUV=mapped.xy*u.objectScaleScan.w,uv=float2(sourceUV.x,1.0f-sourceUV.y);
    float noise=rangeBunkerFBM(sourceWorld,u.noise);
    float3 mowPoint=range_floor::point_mapping(sourceWorld,u.mowingScaleWave.xyz,u.mowingLocationRotation);
    // Same recorded BANDS_X/SIN expression; distortion is exactly zero.
    float3 wavePoint=(mowPoint*u.mowingScaleWave.w+1e-6f)*0.999999f;
    float wave=0.5f*(1.0f-cos(wavePoint.x*20.0f)),mowing;
    if(!range_mulch_reference::color_to_float(float3(wave),u.weights.xyz,mowing)){floor_invalid(p);return;}
    auto textures=p.textures();float3 base;float rough,h,hx,hy;
    // Storage roles: base_color=base, roughness=rough, normal=height,
    // emissive_color=AO. Height is NOT decoded as a normal map; AO is NOT emission.
    if(!range_floor::color(float3(textures.base_color().sample(floorSampler,uv).rgb),noise,mowing,float3(textures.emissive_color().sample(floorSampler,uv).rgb),u,base)||
       !range_floor::scalar(float3(textures.roughness().sample(floorSampler,uv).rgb),u.roughness,u.weights.xyz,rough)||
       !range_floor::scalar(float3(textures.normal().sample(floorSampler,uv).rgb),u.height,u.weights.xyz,h)||
       !range_floor::scalar(float3(textures.normal().sample(floorSampler,uv+dfdx(uv)*u.bump.z).rgb),u.height,u.weights.xyz,hx)||
       !range_floor::scalar(float3(textures.normal().sample(floorSampler,uv+dfdy(uv)*u.bump.z).rgb),u.height,u.weights.xyz,hy)){floor_invalid(p);return;}
    float3 bumpedSource,world,setter;
    if(!floor_raster_bump(sourceWorld,(hx-h)/u.bump.z,(hy-h)/u.bump.z,sourceN,u,bumpedSource)||
       !range_floor::unit(normalToWorld*range_floor::q(bumpedSource),world)||
       !range_floor::world_to_setter(world,t,b,n,setter)||any(abs(base)>65504.0f)){floor_invalid(p);return;}
    p.surface().set_base_color(half3(base));p.surface().set_roughness(half(rough));p.surface().set_metallic(half(0));
    p.surface().set_specular(p.material_constants().specular_scale());p.surface().set_ambient_occlusion(half(1));
    p.surface().set_emissive_color(half3(0));p.surface().set_opacity(half(1));p.surface().set_normal(setter);
}
[[stitchable]]
void opsLaunchRangeSourceFloorSurfaceV1(realitykit::surface_parameters p,constant RangeSourceFloorUniforms &u) RK_AVAILABILITY_IOS_18 RK_AVAILABILITY_MACOS_15 {
    range_source_floor_surface(p,u);
}
