// SPDX-License-Identifier: AGPL-3.0-or-later
#ifndef OPS_RANGE_SOURCE_NORMAL_MAP_V1
#define OPS_RANGE_SOURCE_NORMAL_MAP_V1
#include <metal_stdlib>
using namespace metal;

// Input is the sampled Non-Color RGB, after native filtering/mip selection.
// Keep blue: the native intensity overload reconstructs Z and is different.
static bool rangeSourceNormalMapStrengthV1(float3 packed, float strength,
                                           thread float3 &unit)
{
    unit = float3(0.0f, 0.0f, 1.0f);
    if (!all(isfinite(packed)) || !isfinite(strength) || strength < 0.0f) { return false; }
    float3 decoded = packed * 2.0f - 1.0f;
    float3 candidate(decoded.xy * strength,
                     1.0f + (decoded.z - 1.0f) * saturate(strength));
    float lengthSquared = dot(candidate, candidate);
    if (!all(isfinite(candidate)) || !isfinite(lengthSquared) || lengthSquared <= 0.0f) { return false; }
    float3 normalized = candidate * rsqrt(lengthSquared);
    if (!all(isfinite(normalized))) { return false; }
    unit = normalized;
    return true;
}
#endif
