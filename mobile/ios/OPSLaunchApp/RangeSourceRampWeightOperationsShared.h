#ifndef OPS_RANGE_RAMP_WEIGHT_OPERATIONS
#define OPS_RANGE_RAMP_WEIGHT_OPERATIONS
#include <metal_stdlib>
using namespace metal;
// Source-local arithmetic applies under the real app's fast-mode command.
// Native no-FMA behavior still needs the later selected compute/surface proof.
#pragma METAL fp math_mode(safe)
#pragma METAL fp contract(off)
struct RangeSourceRampWeightUniforms {
    float4 endpoint0,endpoint1,row0,row1,row2,surface;
};
namespace range_ramp_weight {
inline float3 literal_ramp(float w,float3 e0,float3 e1) {
    float3 delta=e1-e0;
    float3 product=delta*w;
    return e0+product;
}
inline float ordered_row(float3 rgb,float3 row) {
    float r=rgb.x*row.x,g=rgb.y*row.y,b=rgb.z*row.z;
    float rg=r+g;
    return rg+b;
}
inline float3 output_rgb(float3 rgb,constant RangeSourceRampWeightUniforms &u) {
    return float3(ordered_row(rgb,u.row0.xyz),ordered_row(rgb,u.row1.xyz),ordered_row(rgb,u.row2.xyz));
}
inline bool valid(constant RangeSourceRampWeightUniforms &u) {
    return all(isfinite(u.endpoint0))&&all(isfinite(u.endpoint1))&&all(isfinite(u.row0))&&all(isfinite(u.row1))&&all(isfinite(u.row2))&&
        u.endpoint0.w>=0&&u.endpoint0.w<=2&&floor(u.endpoint0.w)==u.endpoint0.w&&u.endpoint1.w==0&&u.row0.w==0&&u.row1.w==0&&u.row2.w==0&&
        as_type<uint>(u.surface.x)==1058810102u&&u.surface.y==0&&u.surface.z==1&&u.surface.w==18437;
}
}
#endif
