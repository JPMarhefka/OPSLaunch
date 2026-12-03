// SPDX-License-Identifier: AGPL-3.0-or-later
// Scalar HSV branches follow Blender 9e2066aef7ef util/color.h and svm/hsv.h
// (Blender Foundation, Apache-2.0). This separate V1 interface does not alter
// the legacy Wood ABI. Inputs are filtered linear RGB, including RGB AO.
#ifndef OPS_RANGE_SOURCE_IMAGE_GRADE_V1
#define OPS_RANGE_SOURCE_IMAGE_GRADE_V1
#include <metal_stdlib>
using namespace metal;

struct RangeSourceImageGradeUniformsV1 {
    float4 warm;       // factor, tint RGB
    float4 hsv;        // hue, saturation, value, factor
    float4 finalMix;   // factor, tint RGB
    float4 operations;// normal strength, AO factor, Generated route, V1 marker
    float4 mapping;    // source POINT scale XYZ
    float4 texscale;   // matching source Float32 texspace scale
    float4 texloc;     // matching source Float32 texspace loc
};

static float3 rangeSourceImageGeneratedV1(float3 modelPosition, float3 scale, float3 location)
{
#pragma clang fp contract(off) reassociate(off)
    float3 sourceLocal(-modelPosition.z, -modelPosition.x, modelPosition.y);
    float3 scaled = sourceLocal * scale;
    return scaled - location;
}

static float3 rangeSourceImageRGBToHSVV1(float3 rgb)
{
    float maximum = max(rgb.x, max(rgb.y, rgb.z));
    float minimum = min(rgb.x, min(rgb.y, rgb.z));
    float delta = maximum - minimum;
    float saturation = maximum != 0.0f ? delta / maximum : 0.0f;
    float hue = 0.0f;
    if (saturation != 0.0f) {
        float3 c = (float3(maximum) - rgb) / delta;
        if (rgb.x == maximum) hue = c.z - c.y;
        else if (rgb.y == maximum) hue = 2.0f + c.x - c.z;
        else hue = 4.0f + c.y - c.x;
        hue /= 6.0f;
        if (hue < 0.0f) hue += 1.0f;
    }
    return float3(hue, saturation, maximum);
}

static float3 rangeSourceImageHSVToRGBV1(float3 hsv)
{
    if (hsv.y == 0.0f) return float3(hsv.z);
    float h = hsv.x == 1.0f ? 0.0f : hsv.x;
    h *= 6.0f;
    float sector = floor(h), f = h - sector;
    float p = hsv.z * (1.0f - hsv.y);
    float q = hsv.z * (1.0f - hsv.y * f);
    float t = hsv.z * (1.0f - hsv.y * (1.0f - f));
    if (sector == 0.0f) return float3(hsv.z, t, p);
    if (sector == 1.0f) return float3(q, hsv.z, p);
    if (sector == 2.0f) return float3(p, hsv.z, t);
    if (sector == 3.0f) return float3(p, q, hsv.z);
    if (sector == 4.0f) return float3(t, p, hsv.z);
    return float3(hsv.z, p, q);
}

static float3 rangeSourceImageGradeV1(float3 filteredBase, float3 filteredAO,
                                     constant RangeSourceImageGradeUniformsV1 &u)
{
    // Source interp(a,b,t) operation; no pregrade/filter interchange.
    float3 warmed = filteredBase + u.warm.x * (filteredBase * u.warm.yzw - filteredBase);
    float3 hsv = rangeSourceImageRGBToHSVV1(warmed);
    hsv.x = fract(hsv.x + u.hsv.x + 0.5f);
    hsv.y = saturate(hsv.y * u.hsv.y);
    hsv.z *= u.hsv.z;
    float3 adjusted = rangeSourceImageHSVToRGBV1(hsv);
    adjusted = max(u.hsv.w * adjusted + (1.0f - u.hsv.w) * warmed, float3(0.0f));
    float3 ao = adjusted + u.operations.y * (adjusted * filteredAO - adjusted);
    return ao + u.finalMix.x * (u.finalMix.yzw - ao);
}
#endif
