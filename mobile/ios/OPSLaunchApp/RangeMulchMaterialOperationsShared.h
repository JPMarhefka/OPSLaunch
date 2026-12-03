// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef OPS_RANGE_MULCH_MATERIAL_OPERATIONS_REFERENCE
#define OPS_RANGE_MULCH_MATERIAL_OPERATIONS_REFERENCE
#include <metal_stdlib>
using namespace metal;

// Pure reference only; no entrypoint, material ABI, sampler or asset admission.
// Blender 9e2066aef7ef; NUMERICAL_WITNESSES_R1 SHA16f210...0a27 contains
// real-arithmetic equations, not executed source-shader samples. Corresponding
// Swift reference specifies row-major matrix bits and bounded Float32 semantics.
namespace range_mulch_reference {
static float3 bits(uint x, uint y, uint z) { return as_type<float3>(uint3(x,y,z)); }
static float ordered_dot(float3 a, float3 b) { return ((a.x*b.x)+(a.y*b.y))+(a.z*b.z); }
static bool finite_result(float3 v, thread float3 &result) {
    result = float3(0.0f);
    if (!all(isfinite(v))) { return false; }
    result = v; return true;
}
static bool object_xy(float3 sourceLocal, thread float2 &uv) {
    uv = float2(0.0f);
    if (!all(isfinite(sourceLocal))) { return false; }
    uv = sourceLocal.xy * 0.625f; return true;
}
static bool object_xy_from_q(float3 nativeQPosition, thread float2 &uv) {
    return object_xy(float3(-nativeQPosition.z,-nativeQPosition.x,nativeQPosition.y),uv);
}
static bool multiply_source_linear(float3 rgb, thread float3 &result) {
    result = float3(0.0f);
    if (!all(isfinite(rgb))) { return false; }
    const float factor = as_type<float>(1061662228u);
    const float3 tint = bits(1047233823u,1036160860u,1021665346u);
    const float3 product = rgb * tint;
    return finite_result(rgb + saturate(factor) * (product-rgb),result);
}
static bool to_display_p3(float3 rgb, thread float3 &result) {
    return finite_result(float3(
        ordered_dot(bits(1062374622u,1043713162u,846934414u),rgb),
        ordered_dot(bits(1023932063u,1064796310u,3004016349u),rgb),
        ordered_dot(bits(1015804119u,1033127196u,1063851989u),rgb)),result);
}
static bool to_source_linear(float3 rgb, thread float3 &result) {
    // Inverse of exact pinned Float32 B, Decimal70 inverse -> one Float32 RNTE.
    return finite_result(float3(
        ordered_dot(bits(1067240151u,3194377914u,3002004721u),rgb),
        ordered_dot(bits(3173794788u,1065706015u,858063897u),rgb),
        ordered_dot(bits(3164659430u,3181448176u,1066177595u),rgb)),result);
}
static bool multiply_display_p3(float3 rgb, thread float3 &result) {
    result = float3(0.0f); float3 source, multiplied;
    return to_source_linear(rgb,source) && multiply_source_linear(source,multiplied)
        && to_display_p3(multiplied,result);
}
// Raw full-RGB vector BEFORE TBN. At fixed strength this equation is affine in
// RGB. Normalizing/reconstructing per texel before filtering is a different operation.
static bool normal_before_basis(float3 rgb, float strength, thread float3 &result) {
    result = float3(0.0f);
    if (!all(isfinite(rgb)) || !isfinite(strength) || strength < 0.0f) { return false; }
    const float3 c = 2.0f * (rgb-float3(0.5f));
    if (!all(isfinite(c))) { return false; }
    return finite_result(float3(c.xy*strength,1.0f+saturate(strength)*(c.z-1.0f)),result);
}
// Unit TS reference only; source normalizes AFTER its actual TBN and can fall
// back to sd.N. This helper rejects zero; it cannot establish world/source parity.
static bool unit_tangent_reference(float3 rgb, float strength, thread float3 &result) {
    result = float3(0.0f); float3 c;
    if (!normal_before_basis(rgb,strength,c)) { return false; }
    const float squared = ordered_dot(c,c);
    if (!isfinite(squared) || squared <= 0.0f) { return false; }
    return finite_result(c/sqrt(squared),result);
}
static bool color_to_float(float3 rgb, float3 rgbToY, thread float &result) {
    result = 0.0f;
    if (!all(isfinite(rgb)) || !all(isfinite(rgbToY))) { return false; }
    const float v = ordered_dot(rgb,rgbToY);
    if (!isfinite(v)) { return false; }
    result = v; return true;
}
static bool roughness(float3 rgb, float3 rgbToY, thread float &result) {
    if (!color_to_float(rgb,rgbToY,result)) { return false; }
    result = saturate(result); return true;
}
static float conditional_srgb_channel(float c) {
    if (c < 0.04045f) { return c < 0.0f ? 0.0f : c*(1.0f/12.92f); }
    return pow((c+0.055f)*(1.0f/1.055f),2.4f);
}
// Conditional byte-sRGB branch, AFTER sampling. Linear inputs bypass this;
// actual Mulch JPEG buffer/backend/mip/filter interpretation remains unselected.
static bool decode_conditional_byte_srgb(float3 rgb, thread float3 &result) {
    result = float3(0.0f);
    if (!all(isfinite(rgb))) { return false; }
    return finite_result(float3(conditional_srgb_channel(rgb.x),
        conditional_srgb_channel(rgb.y),conditional_srgb_channel(rgb.z)),result);
}
} // namespace range_mulch_reference
#endif
