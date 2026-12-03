// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeLiveFloorMaterialPreparationError: Error, Equatable {
    case invalidBinding
}

/// Validates and prepares only values consumed by the live floor constructor.
/// This is not a native uniform ABI or a source/profile admission capability.
/// The runtime keeps its existing ABI defaults for the other family's lanes.
public struct RangeLiveFloorMaterialPreparation: Equatable, Sendable {
    public struct Turf: Equatable, Sendable {
        public let worldMapping, worldPalette, weights, scanRange: SIMD4<Float>
        public let broad0, broad1, mowing0, mowing1: SIMD4<Float>
    }
    public struct Sand: Equatable, Sendable {
        public let color0, color1, grain0, grain1, mix: SIMD4<Float>
    }
    public enum Family: Equatable, Sendable {
        case turf(Turf)
        case sand(Sand)
    }
    public let sourceBounds, sourceZAndKind, mapping: SIMD4<Float>
    public let noise, wave, roughnessRange, heightRange, bump, flags: SIMD4<Float>
    public let family: Family

    public init(binding: RangeBakedLiveFloorMaterialBinding,
                generatedBoundsNative: [Double]? = nil,
                hasOpacityTexture: Bool = false) throws {
        guard binding.isValid,
              let familyKind = binding.program["familyKind"],
              let minimum = binding.sourceBoundsNative["minimum"],
              let maximum = binding.sourceBoundsNative["maximum"] else {
            throw RangeLiveFloorMaterialPreparationError.invalidBinding
        }
        func float(_ value: Double) throws -> Float {
            let result = Float(value)
            guard result.isFinite else {
                throw RangeLiveFloorMaterialPreparationError.invalidBinding
            }
            return result
        }
        func parameter(_ key: String) throws -> Float {
            guard let value = binding.parameters[key], value.isFinite else {
                throw RangeLiveFloorMaterialPreparationError.invalidBinding
            }
            return try float(value)
        }
        func values(_ keys: [String]) throws -> SIMD4<Float> {
            SIMD4<Float>(try parameter(keys[0]), try parameter(keys[1]),
                         try parameter(keys[2]), try parameter(keys[3]))
        }
        func ramp(_ key: String) throws -> (SIMD4<Float>, SIMD4<Float>) {
            guard let stops = binding.ramps[key], stops.count == 2 else {
                throw RangeLiveFloorMaterialPreparationError.invalidBinding
            }
            func vector(_ stop: RangeBakedGrassRampStop) throws -> SIMD4<Float> {
                SIMD4<Float>(try float(stop.position), try float(stop.colorLinear.r),
                             try float(stop.colorLinear.g), try float(stop.colorLinear.b))
            }
            return (try vector(stops[0]), try vector(stops[1]))
        }
        let coordinateMinimum: [Double]
        let coordinateMaximum: [Double]
        if familyKind == "turf" {
            coordinateMinimum = minimum; coordinateMaximum = maximum
        } else {
            // The runtime supplies the selected model's existing captured bounds.
            // This preparation does not qualify their source Generated/ORCO basis.
            guard let bounds = generatedBoundsNative, bounds.count == 6,
                  bounds.allSatisfy(\.isFinite),
                  bounds[0] < bounds[3], bounds[1] < bounds[4], bounds[2] < bounds[5] else {
                throw RangeLiveFloorMaterialPreparationError.invalidBinding
            }
            coordinateMinimum = Array(bounds[0..<3]); coordinateMaximum = Array(bounds[3..<6])
        }
        sourceBounds = SIMD4<Float>(try float(coordinateMinimum[0]), try float(coordinateMinimum[1]),
                                    try float(coordinateMaximum[0]), try float(coordinateMaximum[1]))
        let kind: Float = familyKind == "pocketBeach" ? 2 : (familyKind == "bunker" ? 1 : 0)
        sourceZAndKind = SIMD4<Float>(try float(coordinateMinimum[2]), try float(coordinateMaximum[2]), kind, 1)
        let rotation = try parameter("mapping.rotationRadians")
        mapping = SIMD4<Float>(try parameter("mapping.scale[0]"), try parameter("mapping.scale[1]"), cos(rotation), sin(rotation))
        flags = SIMD4<Float>(1, 1, 1, hasOpacityTexture ? 1 : 0)
        if familyKind == "turf" {
            let worldRotation = try parameter("worldMapping.rotationRadians")
            let worldMapping = SIMD4<Float>(try parameter("worldMapping.scale[0]"), try parameter("worldMapping.scale[1]"), cos(worldRotation), sin(worldRotation))
            let worldPalette = try values(["worldPaletteColor1[0]", "worldPaletteColor1[1]", "worldPaletteColor1[2]", "worldPaletteColor1[3]"])
            let weights = SIMD4<Float>(try parameter("mowingMixFactor"), try parameter("ambientOcclusionMixFactor"), try parameter("fineScanScale"), 1)
            noise = try values(["broadNoise.Scale", "broadNoise.Detail", "broadNoise.Roughness", "broadNoise.Lacunarity"])
            wave = try values(["mowingWave.Scale", "mowingWave.Distortion", "mowingWave.Detail", "mowingWave.DetailScale"])
            roughnessRange = try values(["roughnessRange.fromMinimum", "roughnessRange.fromMaximum", "roughnessRange.toMinimum", "roughnessRange.toMaximum"])
            heightRange = try values(["heightRange.fromMinimum", "heightRange.fromMaximum", "heightRange.toMinimum", "heightRange.toMaximum"])
            bump = SIMD4<Float>(try parameter("bump.strength"), try parameter("bump.distanceMeters"), try parameter("bump.filterWidth"), 0)
            let broad = try ramp("broadTone"), mowing = try ramp("mowingTone")
            family = .turf(Turf(worldMapping: worldMapping, worldPalette: worldPalette, weights: weights,
                                scanRange: try values(["scanRange.fromMinimum", "scanRange.fromMaximum", "scanRange.toMinimum", "scanRange.toMaximum"]),
                                broad0: broad.0, broad1: broad.1, mowing0: mowing.0, mowing1: mowing.1))
        } else {
            noise = try values(["grainNoise.Scale", "grainNoise.Detail", "grainNoise.Roughness", "grainNoise.Lacunarity"])
            wave = try values(["rakeWave.scale", "rakeWave.distortion", "rakeWave.detail", "rakeWave.detailScale"])
            roughnessRange = try values(["slopeRange.fromMinimum", "slopeRange.fromMaximum", "slopeRange.toMinimum", "slopeRange.toMaximum"])
            heightRange = try values(["depthRange.fromMinimum", "depthRange.fromMaximum", "depthRange.toMinimum", "depthRange.toMaximum"])
            // Preserve the separate image NormalMap and Height/Bump strengths.
            bump = SIMD4<Float>(0.35, try parameter("bump.distanceMeters"), try parameter("bump.filterWidth"), try parameter("bump.strength"))
            let color = try ramp("colorVariation"), grain = try ramp("grainColor")
            family = .sand(Sand(color0: color.0, color1: color.1, grain0: grain.0, grain1: grain.1,
                                mix: try values(["grainMixFactor", "rakeMixFactor", "surfaceMixFactor", "heightMixFactor"])))
        }
    }
}
