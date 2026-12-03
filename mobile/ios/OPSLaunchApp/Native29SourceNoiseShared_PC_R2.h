/*
 * SPDX-FileCopyrightText: 2009-2010 Sony Pictures Imageworks Inc., et al. All Rights Reserved.
 * SPDX-FileCopyrightText: 2011-2022 Blender Foundation
 * SPDX-License-Identifier: BSD-3-Clause AND Apache-2.0
 *
 * Native29 source-noise portability candidate.  The scalar equations below
 * are adapted from Blender 9e2066aef7ef intern/cycles/kernel/svm/noise.h,
 * kernel/svm/fractal_noise.h, and util/hash.h.  They intentionally expose
 * only the admitted 3D normalized FBM path used by the row-41 candidate.
 * This header is not a replacement for a Blender/Cycles device kernel.
 */
#pragma once

#if defined(__METAL_VERSION__)
#  include <metal_stdlib>
using native29_u32 = unsigned int;
static_assert(sizeof(native29_u32) == 4, "Native29 requires 32-bit unsigned words");
#else
#  include <cmath>
#  include <cstdint>
using native29_u32 = std::uint32_t;
static_assert(sizeof(native29_u32) == 4, "Native29 requires 32-bit unsigned words");
#endif

namespace native29_source_noise {

inline float native29_abs(const float value)
{
#if defined(__METAL_VERSION__)
  return metal::fabs(value);
#else
  return std::fabs(value);
#endif
}

inline float native29_floor(const float value)
{
#if defined(__METAL_VERSION__)
  return metal::floor(value);
#else
  return std::floor(value);
#endif
}

inline float native29_fmod(const float value, const float modulus)
{
#if defined(__METAL_VERSION__)
  return metal::fmod(value, modulus);
#else
  return std::fmod(value, modulus);
#endif
}

inline native29_u32 native29_rotl(const native29_u32 value, const native29_u32 shift)
{
  return (value << shift) | (value >> (32u - shift));
}

/* Exact lookup3 final() sequence from util/hash.h. */
inline native29_u32 native29_hash_uint3(const native29_u32 kx,
                                        const native29_u32 ky,
                                        const native29_u32 kz)
{
  native29_u32 a = 0xdeadbeefu + (3u << 2u) + 13u;
  native29_u32 b = a;
  native29_u32 c = a;
  c += kz;
  b += ky;
  a += kx;
  c ^= b;
  c -= native29_rotl(b, 14u);
  a ^= c;
  a -= native29_rotl(c, 11u);
  b ^= a;
  b -= native29_rotl(a, 25u);
  c ^= b;
  c -= native29_rotl(b, 16u);
  a ^= c;
  a -= native29_rotl(c, 4u);
  b ^= a;
  b -= native29_rotl(a, 14u);
  c ^= b;
  c -= native29_rotl(b, 24u);
  return c;
}

inline float native29_fade(const float value)
{
  return value * value * value * (value * (value * 6.0f - 15.0f) + 10.0f);
}

inline float native29_negate_if(const float value, const native29_u32 condition)
{
  return condition ? -value : value;
}

/* Exact grad3() branch from noise.h. */
inline float native29_grad3(const native29_u32 hash,
                            const float x,
                            const float y,
                            const float z)
{
  const native29_u32 h = hash & 15u;
  const float u = h < 8u ? x : y;
  const float vt = (h == 12u || h == 14u) ? x : z;
  const float v = h < 4u ? y : vt;
  return native29_negate_if(u, h & 1u) + native29_negate_if(v, h & 2u);
}

inline float native29_mix(const float a, const float b, const float t)
{
  return a + t * (b - a);
}

/* Exact tri_mix() ordering from the scalar noise.h branch. */
inline float native29_tri_mix(const float v0,
                              const float v1,
                              const float v2,
                              const float v3,
                              const float v4,
                              const float v5,
                              const float v6,
                              const float v7,
                              const float x,
                              const float y,
                              const float z)
{
  const float x1 = 1.0f - x;
  const float y1 = 1.0f - y;
  const float z1 = 1.0f - z;
  return z1 * (y1 * (v0 * x1 + v1 * x) + y * (v2 * x1 + v3 * x)) +
         z * (y1 * (v4 * x1 + v5 * x) + y * (v6 * x1 + v7 * x));
}

#if defined(__METAL_VERSION__)
inline float native29_floorfrac(const float value, thread int *integer_part)
#else
inline float native29_floorfrac(const float value, int *integer_part)
#endif
{
  const float floored = native29_floor(value);
  *integer_part = static_cast<int>(floored);
  return value - floored;
}

inline float native29_perlin3(const float x, const float y, const float z)
{
  int X;
  int Y;
  int Z;
  const float fx = native29_floorfrac(x, &X);
  const float fy = native29_floorfrac(y, &Y);
  const float fz = native29_floorfrac(z, &Z);
  const float u = native29_fade(fx);
  const float v = native29_fade(fy);
  const float w = native29_fade(fz);
  return native29_tri_mix(
      native29_grad3(native29_hash_uint3(native29_u32(X), native29_u32(Y), native29_u32(Z)),
                     fx,
                     fy,
                     fz),
      native29_grad3(native29_hash_uint3(native29_u32(X + 1), native29_u32(Y), native29_u32(Z)),
                     fx - 1.0f,
                     fy,
                     fz),
      native29_grad3(native29_hash_uint3(native29_u32(X), native29_u32(Y + 1), native29_u32(Z)),
                     fx,
                     fy - 1.0f,
                     fz),
      native29_grad3(native29_hash_uint3(native29_u32(X + 1), native29_u32(Y + 1), native29_u32(Z)),
                     fx - 1.0f,
                     fy - 1.0f,
                     fz),
      native29_grad3(native29_hash_uint3(native29_u32(X), native29_u32(Y), native29_u32(Z + 1)),
                     fx,
                     fy,
                     fz - 1.0f),
      native29_grad3(native29_hash_uint3(native29_u32(X + 1), native29_u32(Y), native29_u32(Z + 1)),
                     fx - 1.0f,
                     fy,
                     fz - 1.0f),
      native29_grad3(native29_hash_uint3(native29_u32(X), native29_u32(Y + 1), native29_u32(Z + 1)),
                     fx,
                     fy - 1.0f,
                     fz - 1.0f),
      native29_grad3(
          native29_hash_uint3(native29_u32(X + 1), native29_u32(Y + 1), native29_u32(Z + 1)),
          fx - 1.0f,
          fy - 1.0f,
          fz - 1.0f),
      u,
      v,
      w);
}

inline float native29_snoise3(float x, float y, float z)
{
  const float x_correction = 0.5f * (native29_abs(x) >= 1000000.0f ? 1.0f : 0.0f);
  const float y_correction = 0.5f * (native29_abs(y) >= 1000000.0f ? 1.0f : 0.0f);
  const float z_correction = 0.5f * (native29_abs(z) >= 1000000.0f ? 1.0f : 0.0f);
  x = native29_fmod(x, 100000.0f) + x_correction;
  y = native29_fmod(y, 100000.0f) + y_correction;
  z = native29_fmod(z, 100000.0f) + z_correction;
  return 0.9820f * native29_perlin3(x, y, z);
}

/*
 * Admitted public entry.  Inputs are already source-generated coordinates
 * multiplied by the exact Float32 scale 30.0.  The caller must use the
 * separately rounded source affine and pass normalized FBM parameters
 * detail=2, roughness=.5, lacunarity=2, distortion=0.
 */
inline float native29_source_noise_fbm3_scaled(const float x,
                                               const float y,
                                               const float z)
{
  float fscale = 1.0f;
  float amp = 1.0f;
  float maxamp = 0.0f;
  float sum = 0.0f;
  for (int octave = 0; octave <= 2; ++octave) {
    const float t = native29_snoise3(fscale * x, fscale * y, fscale * z);
    sum += t * amp;
    maxamp += amp;
    amp *= 0.5f;
    fscale *= 2.0f;
  }
  return 0.5f * sum / maxamp + 0.5f;
}

/* Convenience entry when the caller's generated coordinates are Float32. */
inline float native29_source_noise_fbm3_generated(const float x,
                                                 const float y,
                                                 const float z)
{
  return native29_source_noise_fbm3_scaled(x * 30.0f, y * 30.0f, z * 30.0f);
}

}  // namespace native29_source_noise

using native29_source_noise::native29_source_noise_fbm3_generated;
using native29_source_noise::native29_source_noise_fbm3_scaled;
