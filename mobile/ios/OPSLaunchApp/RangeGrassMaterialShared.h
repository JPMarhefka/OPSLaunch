// SPDX-License-Identifier: AGPL-3.0-or-later
// Keep this layout in lock-step with RangeGrassSurfaceUniforms in
// RangeGrassMaterialRuntime.swift. The texture is supplied through the
// iOS 26 custom-uniform resource table; UInt64 is its Swift-side handle.
#ifndef OPSLAUNCH_RANGE_GRASS_MATERIAL_SHARED_H
#define OPSLAUNCH_RANGE_GRASS_MATERIAL_SHARED_H

#ifdef __METAL_VERSION__
#define RANGE_GRASS_TEXTURE metal::texture2d<float>
#else
#include <stdint.h>
#define RANGE_GRASS_TEXTURE uint64_t
#endif

typedef struct {
    RANGE_GRASS_TEXTURE fieldTexture;
    float4 domainMinimum;
    float4 domainMaximum;
    float4 dimensions; // x/y/z sample counts, w uploaded texture width
    float4 baseDaylight;
    float4 sourceRootNormal;
    float4 weights; // leaf normal, root normal, roughness, specular
    float4 appearance; // translucent mix, atlas layout, attr contract, texture lookup allowed
    float4 rampCounts; // broad/root stop counts, remaining lanes reserved
    float4 mapFlags; // normal, metallic, roughness, emissive texture present
    float4 broad0;
    float4 broad1;
    float4 broad2;
    float4 broad3;
    float4 broad4;
    float4 broad5;
    float4 broad6;
    float4 broad7;
    float4 root0;
    float4 root1;
    float4 root2;
    float4 root3;
    float4 root4;
    float4 root5;
    float4 root6;
    float4 root7;
} RangeGrassSurfaceUniforms;

typedef struct {
    RANGE_GRASS_TEXTURE microColorTexture;
    RANGE_GRASS_TEXTURE microAOTexture;
    RANGE_GRASS_TEXTURE heightTexture;
    RANGE_GRASS_TEXTURE worldPaletteTexture;
    RANGE_GRASS_TEXTURE mowingToneTexture;
    RANGE_GRASS_TEXTURE forestShadowFieldTexture;
    RANGE_GRASS_TEXTURE forestShadowMaskTexture;
    float4 sourceBounds;   // minX, minY, maxX, maxY in Native29 source XY
    float4 microMapping;   // scaleX, scaleY, cos(rotation), sin(rotation)
    float4 scanRange;      // fromMin, fromMax, toMin, toMax
    float4 roughnessRange;  // fromMin, fromMax, toMin, toMax
    float4 heightParameters; // fromMin, fromMax, toMin, toMax
    float4 heightTextureInfo; // texelX, texelY, bumpDistanceMeters, hasHeight
    float4 blendWeights;   // mowing, AO, fineScanScale, bumpFilterWidth
    float4 materialFlags;  // height, metallic, roughness, opacity
    float4 materialValues; // normalStrength, emission, AO, reserved
    float4 forestShadowBounds; // minX, minY, maxX, maxY in Native XY
    float4 forestShadowInfo; // enabled, packed-top-down, reserved, reserved
} RangeFloorSurfaceUniforms;

// Shared live source program for Fairway/Rough/Green/Fringe/Bunker.  Unlike
// RangeFloorSurfaceUniforms this ABI has no custom resource handles: the
// standard RealityKit base/normal/roughness/AO slots carry the staged maps.
typedef struct {
    RANGE_GRASS_TEXTURE forestShadowFieldTexture;
    RANGE_GRASS_TEXTURE forestShadowMaskTexture;
    float4 sourceBounds;
    float4 sourceZAndKind; // minZ,maxZ, familyKind (0 turf/1 bunker/2 pocketBeach/3 tee), flags
    float4 mapping;
    float4 worldMapping;
    float4 worldPalette;
    float4 noise;
    float4 wave;
    float4 scanRange;
    float4 roughnessRange;
    float4 heightRange;
    float4 bump;
    float4 weights;
    float4 flags;
    float4 broad0;
    float4 broad1;
    float4 mowing0;
    float4 mowing1;
    float4 bunkerColor0;
    float4 bunkerColor1;
    float4 bunkerGrain0;
    float4 bunkerGrain1;
    float4 bunkerMix;
    float4 forestShadowBounds; // minX, minY, maxX, maxY in Native XY
    float4 forestShadowInfo; // enabled, packed-top-down, reserved, reserved
    float4 teeJoinRange; // fromMin, fromMax, toMin, toMax
    float4 teeJoinSemantics; // interpolation, clamp, steps, reserved
    float4 teeColor0;
    float4 teeColor1;
} RangeLiveFloorSurfaceUniforms;

// Numeric-only companion for the function-constant prelight witness. Keep
// this field order identical to the numeric tail of RangeLiveFloorSurfaceUniforms;
// the two forest handles intentionally remain outside this immutable payload.
typedef struct {
    float4 sourceBounds;
    float4 sourceZAndKind;
    float4 mapping;
    float4 worldMapping;
    float4 worldPalette;
    float4 noise;
    float4 wave;
    float4 scanRange;
    float4 roughnessRange;
    float4 heightRange;
    float4 bump;
    float4 weights;
    float4 flags;
    float4 broad0;
    float4 broad1;
    float4 mowing0;
    float4 mowing1;
    float4 bunkerColor0;
    float4 bunkerColor1;
    float4 bunkerGrain0;
    float4 bunkerGrain1;
    float4 bunkerMix;
    float4 forestShadowBounds;
    float4 forestShadowInfo;
    float4 teeJoinRange;
    float4 teeJoinSemantics;
    float4 teeColor0;
    float4 teeColor1;
} RangeLiveFloorNumericUniforms;

// Shared source-image rock grade. The standard texture slots carry the
// verified BaseColor/Roughness/Normal roles; only the compact source HSV
// grade is mutable per material. The wet-toe/noise lanes remain reserved
// until their source closure is qualified.
typedef struct {
    float4 hsv;
    float4 wet;
    float4 bump;       // connected source distance, filter width, strength, reserved
    float4 contact;    // Weathered AO distance, gamma, map-range min/max
    float4 flags;
} RangeRockSurfaceUniforms;

// Coast_Seabed_Rock has no image endpoints: its authored base/roughness are
// constants and its unlinked Noise vector uses Blender's implicit Generated
// coordinate. Keep the object bounds in the ABI so LODs preserve that frame.
typedef struct {
    float4 baseColor;
    float4 noise;
    float4 bump;
    float4 flags;
    float4 generatedMinimum;
    float4 generatedMaximum;
} RangeSeabedSurfaceUniforms;

typedef struct {
    float4 baseColor;
    float4 noise;       // scale, detail, roughness, lacunarity
    float4 ramp;        // low, high, reserved, roughness
    float4 flags;       // distortion, mask transport marker, reserved, marker
} RangeSurfSurfaceUniforms;

// Source-qualified Coast_ResolvedSwell_Water closure. UV1.x transports the
// authored POINT coast_depth attribute; UV0 is a frame-only Object XY chart
// used by the procedural Bump derivative. The source transmission lobe is
// represented as an explicit bounded PBR residual because the current
// surface setter ABI has no transmission setter.
typedef struct {
    float4 depth0;
    float4 depth1;
    float4 depth2;
    float4 noise;       // scale, detail, roughness, lacunarity
    float4 bump;        // distance, filter width, strength, distortion
    float4 surface;     // roughness, IOR, transmission, depth UV marker
} RangeWaterSurfaceUniforms;

// Source nested foliage contract.  The four ordinary texture slots retain
// the ordered Color outputs from the source group: base color, roughness,
// tangent normal, and the scalar opacity image.  `opacity.w` selects the
// actual source channel (0 = Color/R, 1 = Alpha) and `grade` carries the
// captured HSV/value and thin-lobe approximation.  It is deliberately
// separate from the accepted TreeLeaf ABI so a missing nested-group proof
// cannot silently select the leaf recipe.
typedef struct {
    float4 grade;       // hue shift, saturation scale, value scale, translucency
    float4 opacity;     // channel, scalar alpha, threshold, color decode flag
    float4 flags;       // normal/roughness/emission map presence, typed marker
    float4 variant;     // family mode, branch controls, periwinkle translucent saturation
} RangeFoliageSurfaceUniforms;

// Small roof closure.  The source's unlinked Noise vector uses object-local
// Generated coordinates.  Bounds are therefore part of the immutable recipe
// and are carried in Native object space; the surface shader computes the
// inverse-Q frame before normalising them.
typedef struct {
    float4 baseColor;       // authored constant linear RGB, alpha reserved
    float4 generatedMin;    // Native object-space Generated minimum XYZ
    float4 generatedMax;    // Native object-space Generated maximum XYZ
    float4 noise;           // scale, detail, roughness, lacunarity
    float4 bump;            // distance, filter width, strength, reserved
    float4 flags;           // base texture present, reserved, reserved, marker
} RangeRoofSurfaceUniforms;

// Fixed-fan prelit foliage card. The custom texture is an associated
// scene-linear RGBA8/16 payload; the surface shader divides RGB by alpha once
// before applying decodeScale and discards exact-zero coverage. Camera fan
// selection uses exact UV1 card IDs and a complementary screen-pixel selector;
// one shared atlas/material can decode each card's metadata row without
// multiplying draw groups by fan-view count.
typedef struct {
    float4 atlasRect;       // normalized minX, minY, maxX, maxY
    float4 decode;          // x = radiance scale, y = alpha discard epsilon
    float4 canonicalRight;  // source card basis, provenance/derivative route
    float4 canonicalUp;
    float4 canonicalNormal;
    float4 physicalSize;    // width, height, pivot x/y
    float4 pivotCenter;     // canonical local card center, XYZ
    float4 selection;       // selected card ID, epsilon, require-ID, marker
    // x = metadata row normalized to [0,1] using height-1, y = texels/card,
    // z = physical-size decode scale, w = enabled.
    float4 metadata;
    float4 grid;             // azimuth count, elevation count, light buckets, view count
    float4 gridElevations;   // bounded row elevations
    float4 gridRowOffsets;   // bounded row offsets
    float4 gridRowCounts;    // bounded row sizes
    float4 gridRowAzimuths;  // actual prototype-local row start azimuths
    // Rows 0...3 retain the original ABI fields above. Rows 4...7 are
    // carried in a second vector quartet so shallow-negative, mid, high and
    // exact-pole rings can share the same bounded O(1) selector without
    // falling back to a source hero merely because the old four-row ABI was
    // exhausted.
    float4 gridElevationsHi;
    float4 gridRowOffsetsHi;
    float4 gridRowCountsHi;
    float4 gridRowAzimuthsHi;
    float4 gridSelection;    // x = fallback bucket, y = enabled, z = absolute-yaw mode
    float4 gridLightInterpolation; // x = enabled, y = equation ABI version, w = marker
    float4 sourceRandomEndpoint; // midpoint, shelf enabled, shelf scale, ABI marker
    float4 boundsCenter;     // source prototype-local RK bounds center
    float4 atlasDimensions;  // combined atlas width/height for v3 edge decode
    // x = shared physical shelf enabled, y/z = physical width/height, w = ABI marker.
    // When enabled both logical endpoint records sample the same shelf-local
    // rectangle. Legacy full atlases leave this lane disabled and retain the
    // historical second-shelf V offset.
    float4 sharedPhysicalShelf;
} RangeFixedFanSurfaceUniforms;

#undef RANGE_GRASS_TEXTURE
#endif
