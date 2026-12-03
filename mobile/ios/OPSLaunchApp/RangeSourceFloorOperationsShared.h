// SPDX-License-Identifier: AGPL-3.0-or-later
#pragma once
#include <metal_stdlib>
#include "RangeMulchMaterialOperationsShared.h"
using namespace metal;

struct RangeSourceFloorUniforms {
    float4 objectScaleScan,objectLocationRotation,mowingLocationRotation,mowingScaleWave;
    float4 palette,factors,noise,broad0,broad1,mowing0,mowing1,scan,roughness,height,bump,weights;
};
static_assert(sizeof(RangeSourceFloorUniforms)==256,"source floor uniform ABI");
namespace range_floor {
static bool unit(float3 v,thread float3 &out) {
    out=float3(0);float d=range_mulch_reference::ordered_dot(v,v);
    if(!all(isfinite(v))||!isfinite(d)||d<=0)return false;
    out=v/precise::sqrt(d);return all(isfinite(out));
}
static float3 q(float3 v){return float3(-v.y,v.z,-v.x);}
static float3 inverse_q(float3 v){return float3(-v.z,-v.x,v.y);}
static float3 point_mapping(float3 p,float3 scale,float4 locationRotation) {
    float3 v=p*scale;float c=cos(locationRotation.w),s=sin(locationRotation.w);
    return float3(c*v.x-s*v.y,s*v.x+c*v.y,v.z)+locationRotation.xyz;
}
static float3 multiply(float3 a,float3 b,float f){return a+f*(a*b-a);}
static float map_range(float x,float4 r){return clamp(r.z+((x-r.x)/(r.y-r.x))*(r.w-r.z),min(r.z,r.w),max(r.z,r.w));}
static float3 ramp(float x,float4 a,float4 b){float f=clamp((x-a.w)/(b.w-a.w),0.0f,1.0f);return a.xyz+f*(b.xyz-a.xyz);}
static bool color(float3 filteredP3,float noise,float mowing,float3 ao,constant RangeSourceFloorUniforms &u,thread float3 &out) {
    float3 source;float scan;
    if(!all(isfinite(ao))||!isfinite(noise)||!isfinite(mowing)||!range_mulch_reference::to_source_linear(filteredP3,source)||!range_mulch_reference::color_to_float(source,u.weights.xyz,scan))return false;
    float3 broad=multiply(u.palette.xyz,ramp(noise,u.broad0,u.broad1),u.factors.x);
    float3 value=multiply(broad,float3(map_range(scan,u.scan)),u.factors.y);
    float3 stripes=multiply(value,ramp(mowing,u.mowing0,u.mowing1),u.factors.z);
    return range_mulch_reference::to_display_p3(multiply(stripes,ao,u.factors.w),out);
}
static bool scalar(float3 rgb,float4 range,float3 weights,thread float &out){float value;if(!range_mulch_reference::color_to_float(rgb,weights,value))return false;out=map_range(value,range);return isfinite(out);}
static bool source_normal(float3 raw,float3 unorientedNg,bool back,thread float3 &out){
    float3 n,ng;if(!all(isfinite(raw))||!unit(unorientedNg,ng))return false;
    if(all(raw==float3(0)))n=ng;else if(!unit(raw,n))return false;
    out=back ? -n:n;return true;
}
// Inversion of the observed native getter basis, not a source tangent frame.
static bool world_to_setter(float3 world,float3 t,float3 b,float3 n,thread float3 &out){
    float3 c0=cross(b,n),c1=cross(n,t),c2=cross(t,b);float determinant=dot(t,c0),scale=length(t)*length(b)*length(n);
    if(!isfinite(determinant)||!isfinite(scale)||scale<=0||abs(determinant)<=1e-4f*scale)return false;
    return unit(float3(dot(world,c0),dot(world,c1),dot(world,c2))/determinant,out);
}
} // namespace range_floor
