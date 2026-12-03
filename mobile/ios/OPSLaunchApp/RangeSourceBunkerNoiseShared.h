// SPDX-License-Identifier: AGPL-3.0-or-later
#pragma once
#include <metal_stdlib>
using namespace metal;
// Existing native procedural approximation copied without arithmetic changes.
// Source graph parameters are authenticated separately; this is not Cycles
// compiler/filter equivalence. Old RangeGrassMaterial entrypoints are unchanged.
static uint rangeBunkerRotl(uint value, uint shift)
{
    return (value << shift) | (value >> (32u - shift));
}

static uint rangeBunkerHash3(int3 coordinate)
{
    uint a = 0xDEADBEEFu + 25u;
    uint b = a;
    uint c = a;
    c += uint(coordinate.z); b += uint(coordinate.y); a += uint(coordinate.x);
    c ^= b; c -= rangeBunkerRotl(b, 14u);
    a ^= c; a -= rangeBunkerRotl(c, 11u);
    b ^= a; b -= rangeBunkerRotl(a, 25u);
    c ^= b; c -= rangeBunkerRotl(b, 16u);
    a ^= c; a -= rangeBunkerRotl(c, 4u);
    b ^= a; b -= rangeBunkerRotl(a, 14u);
    c ^= b; c -= rangeBunkerRotl(b, 24u);
    return c;
}

static float rangeBunkerFade(float x)
{
    return x * x * x * (x * (x * 6.0f - 15.0f) + 10.0f);
}

static float rangeBunkerGrad(uint hashValue, float3 d)
{
    uint h = hashValue & 15u;
    float u = h < 8u ? d.x : d.y;
    float v = h < 4u ? d.y : ((h == 12u || h == 14u) ? d.x : d.z);
    return ((h & 1u) != 0u ? -u : u) + ((h & 2u) != 0u ? -v : v);
}

static float rangeBunkerPerlin(float3 point)
{
    int3 base = int3(floor(point));
    float3 f = point - float3(base);
    float3 fade = float3(rangeBunkerFade(f.x), rangeBunkerFade(f.y), rangeBunkerFade(f.z));
    float v000 = rangeBunkerGrad(rangeBunkerHash3(base + int3(0,0,0)), f - float3(0,0,0));
    float v100 = rangeBunkerGrad(rangeBunkerHash3(base + int3(1,0,0)), f - float3(1,0,0));
    float v010 = rangeBunkerGrad(rangeBunkerHash3(base + int3(0,1,0)), f - float3(0,1,0));
    float v110 = rangeBunkerGrad(rangeBunkerHash3(base + int3(1,1,0)), f - float3(1,1,0));
    float v001 = rangeBunkerGrad(rangeBunkerHash3(base + int3(0,0,1)), f - float3(0,0,1));
    float v101 = rangeBunkerGrad(rangeBunkerHash3(base + int3(1,0,1)), f - float3(1,0,1));
    float v011 = rangeBunkerGrad(rangeBunkerHash3(base + int3(0,1,1)), f - float3(0,1,1));
    float v111 = rangeBunkerGrad(rangeBunkerHash3(base + int3(1,1,1)), f - float3(1,1,1));
    float x0 = mix(v000, v100, fade.x);
    float x1 = mix(v010, v110, fade.x);
    float x2 = mix(v001, v101, fade.x);
    float x3 = mix(v011, v111, fade.x);
    return mix(mix(x0, x1, fade.y), mix(x2, x3, fade.y), fade.z);
}

static float rangeBunkerSNoise(float3 point)
{
    float3 corrected = select(float3(0.0f), float3(0.5f), abs(point) >= float3(1000000.0f));
    return 0.982f * rangeBunkerPerlin(fmod(point, float3(100000.0f)) + corrected);
}

static float rangeBunkerFBMScaled(float3 scaledPoint, float4 settings)
{
    float total = 0.0f;
    float amplitude = 1.0f;
    float frequency = 1.0f;
    float maximum = 0.0f;
    int detail = int(clamp(settings.y, 0.0f, 8.0f));
    for (int i = 0; i <= detail; ++i) {
        total += rangeBunkerSNoise(scaledPoint * frequency) * amplitude;
        maximum += amplitude;
        amplitude *= settings.z;
        frequency *= settings.w;
    }
    return clamp(0.5f * total / max(maximum, 1.0e-8f) + 0.5f, 0.0f, 1.0f);
}

static float rangeBunkerFBM(float3 point, float4 settings)
{
    return rangeBunkerFBMScaled(point * max(settings.x, 1.0e-6f), settings);
}

