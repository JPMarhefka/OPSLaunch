// SPDX-License-Identifier: AGPL-3.0-or-later

import simd

/// Errors from the source Generated/frame transport preparation.  These are
/// mathematical transport failures only; none of them authorize a native
/// material or normal-setter route.
public enum RangeSourceGeneratedConstantBumpFrameError: Error, Equatable, Sendable {
    case invalid(String)
    case singularTransform
    case illConditionedTransform
}

/// The runtime model-to-world linear part needed by the source normal frame.
/// Columns are used explicitly so this type has no dependence on a particular
/// RealityKit matrix storage or getter-space convention.
public struct RangeSourceGeneratedConstantBumpLinearTransform: Equatable, Sendable {
    public static let maximumConditionEstimate: Float = 1_000_000

    public let column0: SIMD3<Float>
    public let column1: SIMD3<Float>
    public let column2: SIMD3<Float>
    public let determinant: Float
    public let conditionEstimate: Float

    public init(column0: SIMD3<Float>, column1: SIMD3<Float>, column2: SIMD3<Float>) throws {
        let columns = [column0.x, column0.y, column0.z,
                       column1.x, column1.y, column1.z,
                       column2.x, column2.y, column2.z]
        guard columns.allSatisfy(\.isFinite) else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("nonfinite-transform")
        }
        let cofactors = [Self.cross(column1, column2), Self.cross(column2, column0), Self.cross(column0, column1)]
        let determinant = Self.dot(column0, cofactors[0])
        guard determinant.isFinite, determinant != 0 else {
            throw RangeSourceGeneratedConstantBumpFrameError.singularTransform
        }
        let maximumColumnLength = max(Self.length(column0), max(Self.length(column1), Self.length(column2)))
        let maximumCofactorLength = max(Self.length(cofactors[0]), max(Self.length(cofactors[1]), Self.length(cofactors[2])))
        let conditionEstimate = (maximumColumnLength * maximumCofactorLength) / abs(determinant)
        guard maximumColumnLength.isFinite, maximumColumnLength > 0,
              maximumCofactorLength.isFinite, maximumCofactorLength > 0,
              conditionEstimate.isFinite else {
            throw RangeSourceGeneratedConstantBumpFrameError.singularTransform
        }
        guard conditionEstimate <= Self.maximumConditionEstimate else {
            throw RangeSourceGeneratedConstantBumpFrameError.illConditionedTransform
        }
        self.column0 = column0
        self.column1 = column1
        self.column2 = column2
        self.determinant = determinant
        self.conditionEstimate = conditionEstimate
    }

    public static let identity: Self = try! .init(column0: SIMD3<Float>(1, 0, 0),
                                                   column1: SIMD3<Float>(0, 1, 0),
                                                   column2: SIMD3<Float>(0, 0, 1))

    public func applying(_ value: SIMD3<Float>) -> SIMD3<Float> {
        column0 * value.x + column1 * value.y + column2 * value.z
    }

    public func transposeApplying(_ value: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(Self.dot(column0, value), Self.dot(column1, value), Self.dot(column2, value))
    }

    /// Applies M^-T using the signed cofactor columns.  The determinant sign
    /// is retained, including a mirrored model; no normal flip is inferred.
    public func inverseTransposeApplying(_ value: SIMD3<Float>) -> SIMD3<Float> {
        let cofactor0 = Self.cross(column1, column2)
        let cofactor1 = Self.cross(column2, column0)
        let cofactor2 = Self.cross(column0, column1)
        return (cofactor0 * value.x + cofactor1 * value.y + cofactor2 * value.z) / determinant
    }

    private static func dot(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> Float {
        (lhs.x * rhs.x + lhs.y * rhs.y) + lhs.z * rhs.z
    }

    private static func cross(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(lhs.y * rhs.z - lhs.z * rhs.y,
              lhs.z * rhs.x - lhs.x * rhs.z,
              lhs.x * rhs.y - lhs.y * rhs.x)
    }

    private static func length(_ value: SIMD3<Float>) -> Float {
        sqrt(dot(value, value))
    }
}

/// Source-object frame preparation for the row41 Generated Noise/Bump route.
/// The source Bump distance remains in source-world units; conversion to a
/// future native surface is deliberately outside this type.
public struct RangeSourceGeneratedConstantBumpFrame: Equatable, Sendable {
    public static let authoredSourceBumpDistance: Float = 0.005

    public let texspaceCenter: SIMD3<Float>
    public let texspaceSize: SIMD3<Float>
    public let scale: SIMD3<Float>
    public let location: SIMD3<Float>

    @inline(never) private static func multiply(_ a: Float, _ b: Float) -> Float { a * b }
    @inline(never) private static func subtract(_ a: Float, _ b: Float) -> Float { a - b }

    public init(center: SIMD3<Float>, size: SIMD3<Float>) throws {
        let values = [center.x, center.y, center.z, size.x, size.y, size.z]
        guard values.allSatisfy(\.isFinite), size.x > 0, size.y > 0, size.z > 0 else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("texspace-domain")
        }
        let half = Float(0.5)
        let scale = SIMD3(half / size.x, half / size.y, half / size.z)
        let location = SIMD3(Self.subtract(Self.multiply(center.x, scale.x), half),
                             Self.subtract(Self.multiply(center.y, scale.y), half),
                             Self.subtract(Self.multiply(center.z, scale.z), half))
        guard [scale.x, scale.y, scale.z, location.x, location.y, location.z].allSatisfy(\.isFinite) else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("texspace-derived")
        }
        self.texspaceCenter = center
        self.texspaceSize = size
        self.scale = scale
        self.location = location
    }

    /// Q^-1: model local -> captured source local.
    public static func modelToSourcePosition(_ modelPosition: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(-modelPosition.z, -modelPosition.x, modelPosition.y)
    }

    /// Q: captured source local -> runtime model local.
    public static func sourceToModelPosition(_ sourcePosition: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(-sourcePosition.y, sourcePosition.z, -sourcePosition.x)
    }

    public func generated(modelPosition: SIMD3<Float>) throws -> SIMD3<Float> {
        guard [modelPosition.x, modelPosition.y, modelPosition.z].allSatisfy(\.isFinite) else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("model-position")
        }
        let source = Self.modelToSourcePosition(modelPosition)
        // Keep each multiply and subtract as an independent Float32 stage.
        let result = SIMD3(Self.subtract(Self.multiply(source.x, scale.x), location.x),
                           Self.subtract(Self.multiply(source.y, scale.y), location.y),
                           Self.subtract(Self.multiply(source.z, scale.z), location.z))
        guard [result.x, result.y, result.z].allSatisfy(\.isFinite) else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("generated-result")
        }
        return result
    }

    /// Q^T * M^T * runtimeWorldN.  This is a direction conversion only; it
    /// does not assert that RealityKit's geometry.normal uses this space.
    public static func worldToSourceNormal(runtimeWorldNormal: SIMD3<Float>,
                                           modelToWorld: RangeSourceGeneratedConstantBumpLinearTransform) throws -> SIMD3<Float> {
        guard let world = normalized(runtimeWorldNormal) else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("world-normal")
        }
        let source = modelToSourcePosition(modelToWorld.transposeApplying(world))
        guard let normalizedSource = normalized(source) else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("source-normal")
        }
        return normalizedSource
    }

    /// M^-T * Q * sourceN.  The signed determinant is retained for mirrored
    /// transforms; no backface convention is invented here.
    public static func sourceToWorldNormal(sourceNormal: SIMD3<Float>,
                                           modelToWorld: RangeSourceGeneratedConstantBumpLinearTransform) throws -> SIMD3<Float> {
        guard let source = normalized(sourceNormal) else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("source-normal")
        }
        let model = sourceToModelPosition(source)
        guard let world = normalized(modelToWorld.inverseTransposeApplying(model)) else {
            throw RangeSourceGeneratedConstantBumpFrameError.invalid("world-normal")
        }
        return world
    }

    private static func normalized(_ value: SIMD3<Float>) -> SIMD3<Float>? {
        let length = sqrt((value.x * value.x + value.y * value.y) + value.z * value.z)
        guard length.isFinite, length > 0 else { return nil }
        let result = value / length
        return [result.x, result.y, result.z].allSatisfy(\.isFinite) ? result : nil
    }
}
