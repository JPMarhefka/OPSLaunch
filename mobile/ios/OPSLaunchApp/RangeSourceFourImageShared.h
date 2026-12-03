// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef OPS_RANGE_SOURCE_FOUR_IMAGE_V1
#define OPS_RANGE_SOURCE_FOUR_IMAGE_V1
#include <metal_stdlib>
#include "RangeSourceNormalMapShared.h"
using namespace metal;

// Source Color->Float after RGB sampling, then Principled scalar clamp.
// Normal map RGB deliberately bypasses this operation.
static bool rangeSourceFourImageScalarV1(float3 rgb, float3 weights, thread float &scalar)
{
    scalar = 0.0f;
    if (!all(isfinite(rgb)) || !all(isfinite(weights))) { return false; }
    float value = ((rgb.x * weights.x) + (rgb.y * weights.y)) + (rgb.z * weights.z);
    if (!isfinite(value)) { return false; }
    scalar = clamp(value, 0.0f, 1.0f);
    return true;
}
#endif
