// SPDX-License-Identifier: AGPL-3.0-or-later
#pragma once
#include <metal_stdlib>
#include "RangeMulchMaterialOperationsShared.h"
using namespace metal;

struct RangeSourceBunkerUniforms {
    float4 mapping,tint,factors,noise,noiseWave,wave,grain0,grain1;
    float4 slope,depth,flags,bump,weights,reserved;
};
static_assert(sizeof(RangeSourceBunkerUniforms)==224,"bunker uniform ABI");

namespace range_bunker {
static bool unit(float3 v,thread float3 &out) {
    out=float3(0);float d=range_mulch_reference::ordered_dot(v,v);
    if(!all(isfinite(v))||!isfinite(d)||d<=0)return false;
    out=v/precise::sqrt(d);return all(isfinite(out));
}
static float3 q(float3 source) { return float3(-source.y,source.z,-source.x); }
static float3 inverse_q(float3 native) { return float3(-native.z,-native.x,native.y); }
static bool mapped_normal(float3 rgb,float3 rawN,float3 literalT,float sign,float strength,
    float3 unorientedSourceNg,float3x3 normalToWorld,bool back,
    thread float3 &mapped,thread float3 &sdN) {
    mapped=float3(0);sdN=float3(0);float3 ng;
    if(!all(isfinite(rawN))||!all(isfinite(literalT))||!isfinite(sign)||!isfinite(strength)||!unit(unorientedSourceNg,ng))return false;
    const float face=back ? -1.0f:1.0f;
    float3 smooth;bool validSmooth=unit(rawN,smooth);
    float3 n=validSmooth ? smooth:ng*face;
    if(!unit(normalToWorld*q(validSmooth ? smooth:ng),sdN))return false;
    sdN*=face;
    // Full RGB, no positive-Z reconstruction, literal T and fractional sign.
    float3 decoded=2.0f*(rgb-0.5f);decoded.xy*=strength;
    decoded.z=1.0f+saturate(strength)*(decoded.z-1.0f);
    float3 b=sign*cross(n,literalT);
    float3 local;
    if(!unit((literalT*decoded.x+b*decoded.y)+n*decoded.z,local) || !unit(normalToWorld*q(local),mapped)) {
        mapped=sdN;return true;
    }
    mapped*=face;return true;
}
static float3 multiply(float3 a,float3 b,float f) { return a+f*(a*b-a); }
static float map_range(float x,float4 r,bool clampValue) {
    float y=r.z+((x-r.x)/(r.y-r.x))*(r.w-r.z);
    return clampValue ? clamp(y,min(r.z,r.w),max(r.z,r.w)):y;
}
static bool color(float3 sampledP3,float grain,float sourceNormalZ,float sourcePositionZ,
    constant RangeSourceBunkerUniforms &u,thread float3 &out) {
    float3 source;
    if(!range_mulch_reference::to_source_linear(sampledP3,source))return false;
    float f=saturate((grain-u.grain0.w)/(u.grain1.w-u.grain0.w));
    float3 ramp=u.grain0.xyz+f*(u.grain1.xyz-u.grain0.xyz);
    float3 tint=multiply(source,u.tint.xyz,u.tint.w);
    // AO factor0/use_clamp=false eliminated only for the exact finite contract.
    float3 surface=multiply(tint,ramp,u.factors.x);
    float3 slope=multiply(surface,float3(map_range(sourceNormalZ,u.slope,u.flags.x>0.5f)),1.0f);
    float3 depth=multiply(slope,float3(map_range(sourcePositionZ,u.depth,u.flags.y>0.5f)),1.0f);
    return range_mulch_reference::to_display_p3(depth,out);
}
static bool world_to_setter(float3 world,float3 t,float3 b,float3 n,thread float3 &out) {
    float3 c0=cross(b,n),c1=cross(n,t),c2=cross(t,b);float d=dot(t,c0);
    float scale=length(t)*length(b)*length(n);
    if(!isfinite(d)||!isfinite(scale)||scale<=0||abs(d)<=1e-4f*scale)return false;
    return unit(float3(dot(world,c0),dot(world,c1),dot(world,c2))/d,out);
}
} // namespace range_bunker
