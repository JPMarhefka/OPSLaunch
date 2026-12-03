// SPDX-License-Identifier: AGPL-3.0-or-later
#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;
#pragma METAL fp math_mode(safe)
#pragma METAL fp contract(off)
#include "RangeSourceBunkerOperationsShared.h"
#include "RangeSourceBunkerNoiseShared.h"

constexpr sampler bunkerSampler(coord::normalized,address::repeat,filter::linear,mip_filter::linear,max_anisotropy(4));

static float bunkerWave(float3 generated,constant RangeSourceBunkerUniforms &u) {
    float3 p=(generated*u.noiseWave.y+1e-6f)*0.999999f;
    float phase=p.x*20.0f+u.wave.z;
    float4 settings=float4(1.0f,u.noiseWave.w,u.wave.y,2.0f);
    phase+=u.noiseWave.z*(rangeBunkerFBM(p*u.wave.x,settings)*2.0f-1.0f);
    return 0.5f*(1.0f-cos(phase));
}
static float bunkerHeight(float3 generated,float3 rawHeight,constant RangeSourceBunkerUniforms &u) {
    float grain=rangeBunkerFBM(generated,u.noise),wave=bunkerWave(generated,u);
    float rake=grain+u.factors.w*(grain*wave-grain);
    float3 height=range_bunker::multiply(rawHeight,float3(rake),u.factors.z);
    return range_mulch_reference::ordered_dot(height,u.weights.xyz);
}
static bool bunkerBump(float3 p,float dx,float dy,float3 inputNormal,constant RangeSourceBunkerUniforms &u,thread float3 &out) {
    float3 px=dfdx(p),py=dfdy(p),rx=cross(py,inputNormal),ry=cross(inputNormal,px);
    float determinant=dot(px,rx),area=length(px)*length(py);
    if(!all(isfinite(px))||!all(isfinite(py))||!isfinite(area)||area<=0||!isfinite(determinant)||abs(determinant)<=1e-4f*area)return false;
    float3 full;
    if(!range_bunker::unit(inputNormal-u.bump.y*(dx*rx+dy*ry)/determinant,full))return false;
    return range_bunker::unit(inputNormal+u.bump.x*(full-inputNormal),out);
}
static void bunkerInvalid(realitykit::surface_parameters p) {
    p.surface().set_base_color(half3(0));p.surface().set_emissive_color(half3(1,0,1));p.surface().set_opacity(half(1));
}

// Typed-uniform asynchronous Program route. The old traditional entrypoints and
// ABIs remain untouched. Source filtering/noise/raster Bump/native BRDF are
// explicitly diagnostic approximations, not Cycles execution equivalence.
[[stitchable]]
void opsLaunchRangeSourceBunkerSurfaceV1(realitykit::surface_parameters p,constant RangeSourceBunkerUniforms &u) RK_AVAILABILITY_IOS_18 RK_AVAILABILITY_MACOS_15 {
    float3 nativeT=p.geometry().tangent(),nativeB=p.geometry().bitangent(),nativeN=p.geometry().normal();
    float3 frontN,nativeNUnit;
    if(!range_bunker::unit(cross(nativeT,nativeB),frontN)||!range_bunker::unit(nativeN,nativeNUnit)){bunkerInvalid(p);return;}
    float faceComparison=dot(nativeNUnit,frontN);
    // The admitted flat carrier has parallel/opposed N and frontN. Ambiguous
    // face classification is rejected; this is not a normal-repair threshold.
    if(!isfinite(faceComparison)||abs(faceComparison)<0.999f){bunkerInvalid(p);return;}
    bool back=faceComparison<0;
    float4x4 model4=p.uniforms().model_to_world();
    float3x3 model=float3x3(model4[0].xyz,model4[1].xyz,model4[2].xyz);
    float3 c0=cross(model[1],model[2]),c1=cross(model[2],model[0]),c2=cross(model[0],model[1]);
    float determinant=dot(model[0],c0);
    if(!isfinite(determinant)||determinant==0){bunkerInvalid(p);return;}
    float3x3 normalToWorld=float3x3(c0,c1,c2)/determinant;
    // Native getter N is already face-oriented. Derive unoriented carrier Ng
    // separately, then undo only presentation inverse-transpose and Q.
    float3 localNg;
    if(!range_bunker::unit(transpose(model)*frontN,localNg)){bunkerInvalid(p);return;}
    float3 sourceNg=range_bunker::inverse_q(localNg);
    float4 rawNsign=p.geometry().uv2(),rawTgenX=p.geometry().uv3();
    float3 generated=float3(rawTgenX.w,p.geometry().uv1());
    float3 objectSource=range_bunker::inverse_q(p.geometry().model_position());
    // This exact source cohort has identity source owners. Source WORLD equals
    // its authored source Object position. An optional native presentation
    // transform must not move the source slope/depth procedural coordinates.
    float3 worldSource=objectSource;
    // Supplied chains are top-down; source Object XY is bottom-up.
    float2 sourceUV=objectSource.xy*u.mapping.xy;
    float2 uv=float2(sourceUV.x,1.0f-sourceUV.y);
    auto textures=p.textures();
    float3 normalRGB=float3(textures.normal().sample(bunkerSampler,uv).rgb),mapped,sdN;
    if(!range_bunker::mapped_normal(normalRGB,rawNsign.xyz,rawTgenX.xyz,rawNsign.w,u.factors.y,sourceNg,normalToWorld,back,mapped,sdN)){bunkerInvalid(p);return;}
    float3 sourceSdN;
    if(!range_bunker::unit(rawNsign.xyz,sourceSdN))sourceSdN=sourceNg;
    if(back)sourceSdN=-sourceSdN;
    float3 base;
    float grain=rangeBunkerFBM(generated,u.noise);
    if(!range_bunker::color(float3(textures.base_color().sample(bunkerSampler,uv).rgb),grain,sourceSdN.z,worldSource.z,u,base)){bunkerInvalid(p);return;}
    float roughness;
    if(!range_mulch_reference::roughness(float3(textures.roughness().sample(bunkerSampler,uv).rgb),u.weights.xyz,roughness)){bunkerInvalid(p);return;}
    const float width=u.bump.z;
    float h=bunkerHeight(generated,float3(textures.emissive_color().sample(bunkerSampler,uv).rgb),u);
    float hx=bunkerHeight(generated+dfdx(generated)*width,float3(textures.emissive_color().sample(bunkerSampler,uv+dfdx(uv)*width).rgb),u);
    float hy=bunkerHeight(generated+dfdy(generated)*width,float3(textures.emissive_color().sample(bunkerSampler,uv+dfdy(uv)*width).rgb),u);
    float3 bumped,setter;
    if(!bunkerBump(p.geometry().world_position(),(hx-h)/width,(hy-h)/width,mapped,u,bumped)||
       !range_bunker::world_to_setter(bumped,nativeT,nativeB,nativeN,setter)||any(abs(base)>65504.0f)){bunkerInvalid(p);return;}
    p.surface().set_base_color(half3(base));p.surface().set_roughness(half(roughness));
    p.surface().set_metallic(half(0));p.surface().set_specular(p.material_constants().specular_scale());
    p.surface().set_ambient_occlusion(half(1));p.surface().set_opacity(half(1));p.surface().set_emissive_color(half3(0));
    // No signed-Z clamp or blue repair. Legacy setter lighting limits remain
    // explicit; the unresolved positive-back reference is not admitted here.
    p.surface().set_normal(setter);
}
