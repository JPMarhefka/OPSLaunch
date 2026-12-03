// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

enum RangeWaterUV1MeshRuntimeError: Error, CustomStringConvertible {
    case unavailable
    case unsupportedLayout(String)
    case missingAttribute(String)
    case roundTripMismatch(String)

    var description: String {
        switch self {
        case .unavailable: return "water-uv1-native-mesh-api-unavailable"
        case .unsupportedLayout(let detail): return "water-uv1-unsupported-layout:\(detail)"
        case .missingAttribute(let detail): return "water-uv1-missing-attribute:\(detail)"
        case .roundTripMismatch(let detail): return "water-uv1-round-trip-mismatch:\(detail)"
        }
    }
}

/// A prepared explicit carrier. The original LowLevelMesh is retained for as
/// long as the MeshResource can be selected by a live model variant; the
/// optional getter is only an observation and is never used as the retention
/// authority.
@MainActor
@available(iOS 18.0, macOS 15.0, *)
final class RangeWaterUV1PreparedMesh {
    let mesh: MeshResource
    let lowLevelMesh: LowLevelMesh
    let returnedLowLevelMesh: LowLevelMesh?
    let vertexData: Data
    let indexData: Data
    let vertexCount: Int
    let indexCount: Int
    let sourceBounds: BoundingBox

    init(mesh: MeshResource, lowLevelMesh: LowLevelMesh,
         returnedLowLevelMesh: LowLevelMesh?, vertexData: Data,
         indexData: Data, vertexCount: Int, indexCount: Int,
         sourceBounds: BoundingBox) {
        self.mesh = mesh
        self.lowLevelMesh = lowLevelMesh
        self.returnedLowLevelMesh = returnedLowLevelMesh
        self.vertexData = vertexData
        self.indexData = indexData
        self.vertexCount = vertexCount
        self.indexCount = indexCount
        self.sourceBounds = sourceBounds
    }
}

@MainActor
@available(iOS 18.0, macOS 15.0, *)
enum RangeWaterUV1MeshRuntime {
    static let attributeContract = "water-depth-uv1-x-v1"

    static func prepare(sourceMesh: MeshResource) async throws -> RangeWaterUV1PreparedMesh {
        try Task.checkCancellation()
        let contents = sourceMesh.contents
        guard contents.skeletons.isEmpty else {
            throw RangeWaterUV1MeshRuntimeError.unsupportedLayout("skeletons")
        }
        let models = contents.models
        let parts = models.flatMap { Array($0.parts) }
        guard models.count == 1, parts.count == 1, let part = parts.first else {
            throw RangeWaterUV1MeshRuntimeError.unsupportedLayout("requires-one-model-one-part")
        }
        let instances = Array(contents.instances)
        guard instances.isEmpty ||
              (instances.count == 1 &&
               instances[0].model == models[0].id &&
               identityTransform(instances[0].transform)) else {
            // Replacing ModelComponent.mesh with a LowLevelMesh cannot retain
            // an authored non-identity internal instance transform. Reject it
            // explicitly instead of silently flattening source placement.
            throw RangeWaterUV1MeshRuntimeError.unsupportedLayout("mesh-instances")
        }
        guard part.materialIndex == 0,
              let sourceIndices = part.triangleIndices?.elements,
              !sourceIndices.isEmpty else {
            throw RangeWaterUV1MeshRuntimeError.unsupportedLayout("part-layout")
        }

        guard let normals = part.normals?.elements,
              let tangents = part.tangents?.elements,
              let bitangents = part.bitangents?.elements else {
            throw RangeWaterUV1MeshRuntimeError.missingAttribute("TBN")
        }
        guard let uv0 = part.textureCoordinates?.elements else {
            throw RangeWaterUV1MeshRuntimeError.missingAttribute("UV0")
        }

        let uv1Names = Set(["UV1", "primvars:UV1"])
        let uv1Candidates = part.buffers.filter { entry in
            let name = entry.key.name
            let lowercased = name.lowercased()
            return lowercased.contains("uv1") || lowercased.contains("primvars:uv1")
        }
        guard uv1Candidates.count == 2,
              Set(uv1Candidates.map { $0.key.name }) == uv1Names else {
            throw RangeWaterUV1MeshRuntimeError.unsupportedLayout("uv1-aliases")
        }
        let uv1Aliases = try uv1Names.sorted().map { name -> [SIMD2<Float>] in
            guard let buffer = uv1Candidates.first(where: { $0.key.name == name })?.value,
                  let values = buffer.get(SIMD2<Float>.self)?.elements else {
                throw RangeWaterUV1MeshRuntimeError.missingAttribute("UV1-format")
            }
            return values
        }
        do {
            try RangeWaterUV1Packing.validateUV1Aliases(uv1Aliases)
        } catch {
            throw RangeWaterUV1MeshRuntimeError.unsupportedLayout("\(error)")
        }

        let positions = part.positions.elements
        let frame = RangeWaterUV1VertexFrame(positions: positions,
                                             normals: normals,
                                             tangents: tangents,
                                             bitangents: bitangents,
                                             uv0: uv0,
                                             uv1: uv1Aliases[0])
        do {
            try RangeWaterUV1Packing.validateIndices(sourceIndices, vertexCount: positions.count)
        } catch {
            throw RangeWaterUV1MeshRuntimeError.unsupportedLayout("indices-\(error)")
        }
        try Task.checkCancellation()
        let packed: RangeWaterUV1PackedData
        do {
            // The imported arrays are immutable value copies before this
            // suspension. Keep the potentially large 58,200-vertex pack off
            // the MainActor; native mesh allocation/publication remains on
            // the actor below and is guarded on both sides of the CPU work.
            packed = try await Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let value = try RangeWaterUV1Packing.pack(frame, indices: sourceIndices)
                try Task.checkCancellation()
                return value
            }.value
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RangeWaterUV1MeshRuntimeError.unsupportedLayout("packing-\(error)")
        }
        try Task.checkCancellation()
        let bounds = sourceMesh.bounds
        let descriptor = LowLevelMesh.Descriptor(
            vertexCapacity: packed.vertexCount,
            vertexAttributes: [
                .init(semantic: .position, format: .float3, offset: 0),
                .init(semantic: .normal, format: .float3, offset: 16),
                .init(semantic: .tangent, format: .float3, offset: 32),
                .init(semantic: .bitangent, format: .float3, offset: 48),
                .init(semantic: .uv0, format: .float2, offset: 64),
                .init(semantic: .uv1, format: .float2, offset: 72)
            ],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: RangeWaterUV1Packing.vertexStride)],
            indexCapacity: packed.indexCount,
            indexType: .uint32)
        let low = try LowLevelMesh(descriptor: descriptor)
        low.withUnsafeMutableBytes(bufferIndex: 0) { $0.copyBytes(from: packed.vertexData) }
        low.withUnsafeMutableIndices { $0.copyBytes(from: packed.indexData) }
        low.parts.append(.init(indexOffset: 0,
                               indexCount: packed.indexCount,
                               topology: .triangle,
                               materialIndex: 0,
                               bounds: bounds))
        try Task.checkCancellation()
        let mesh = try await MeshResource(from: low)
        try Task.checkCancellation()

        guard let returned = mesh.lowLevelMesh else {
            throw RangeWaterUV1MeshRuntimeError.roundTripMismatch("getter-missing")
        }
        try validateReturnedMesh(returned,
                                 expectedDescriptor: descriptor,
                                 expectedVertexData: packed.vertexData,
                                 expectedIndexData: packed.indexData,
                                 expectedBounds: bounds)
        return RangeWaterUV1PreparedMesh(mesh: mesh,
                                         lowLevelMesh: low,
                                         returnedLowLevelMesh: returned,
                                         vertexData: packed.vertexData,
                                         indexData: packed.indexData,
                                         vertexCount: packed.vertexCount,
                                         indexCount: packed.indexCount,
                                         sourceBounds: bounds)
    }

    private static func validateReturnedMesh(
        _ returned: LowLevelMesh,
        expectedDescriptor: LowLevelMesh.Descriptor,
        expectedVertexData: Data,
        expectedIndexData: Data,
        expectedBounds: BoundingBox
    ) throws {
        var vertexData = Data()
        var vertexExtent = 0
        returned.withUnsafeBytes(bufferIndex: 0) {
            vertexExtent = $0.count
            vertexData = Data($0.prefix(expectedVertexData.count))
        }
        var indexData = Data()
        var indexExtent = 0
        returned.withUnsafeIndices {
            indexExtent = $0.count
            indexData = Data($0.prefix(expectedIndexData.count))
        }
        guard vertexExtent >= expectedVertexData.count,
              indexExtent >= expectedIndexData.count,
              vertexData == expectedVertexData,
              indexData == expectedIndexData else {
            throw RangeWaterUV1MeshRuntimeError.roundTripMismatch("payload")
        }
        let actual = returned.descriptor
        guard actual.vertexCapacity == expectedDescriptor.vertexCapacity,
              actual.indexCapacity == expectedDescriptor.indexCapacity,
              actual.indexType == expectedDescriptor.indexType,
              actual.vertexAttributes.count == expectedDescriptor.vertexAttributes.count,
              zip(actual.vertexAttributes, expectedDescriptor.vertexAttributes).allSatisfy({ lhs, rhs in
                  lhs.semantic == rhs.semantic && lhs.format == rhs.format &&
                  lhs.layoutIndex == rhs.layoutIndex && lhs.offset == rhs.offset
              }),
              actual.vertexLayouts.count == expectedDescriptor.vertexLayouts.count,
              zip(actual.vertexLayouts, expectedDescriptor.vertexLayouts).allSatisfy({ lhs, rhs in
                  lhs.bufferIndex == rhs.bufferIndex && lhs.bufferOffset == rhs.bufferOffset &&
                  lhs.bufferStride == rhs.bufferStride
              }) else {
            throw RangeWaterUV1MeshRuntimeError.roundTripMismatch("descriptor")
        }
        let parts = Array(returned.parts)
        guard parts.count == 1, let part = parts.first,
              part.indexOffset == 0,
              part.indexCount == expectedDescriptor.indexCapacity,
              part.topology == .triangle,
              part.materialIndex == 0,
              exactBounds(part.bounds, expectedBounds) else {
            throw RangeWaterUV1MeshRuntimeError.roundTripMismatch("parts")
        }
    }

    private static func exactBounds(_ lhs: BoundingBox, _ rhs: BoundingBox) -> Bool {
        [lhs.min.x, lhs.min.y, lhs.min.z, lhs.max.x, lhs.max.y, lhs.max.z]
            .map(\.bitPattern) == [rhs.min.x, rhs.min.y, rhs.min.z, rhs.max.x, rhs.max.y, rhs.max.z]
                .map(\.bitPattern)
    }

    private static func identityTransform(_ transform: simd_float4x4) -> Bool {
        let identity = matrix_identity_float4x4
        let lhs = [transform.columns.0, transform.columns.1, transform.columns.2, transform.columns.3]
        let rhs = [identity.columns.0, identity.columns.1, identity.columns.2, identity.columns.3]
        return zip(lhs, rhs).allSatisfy { left, right in
            left.x.bitPattern == right.x.bitPattern &&
            left.y.bitPattern == right.y.bitPattern &&
            left.z.bitPattern == right.z.bitPattern &&
            left.w.bitPattern == right.w.bitPattern
        }
    }
}
