// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

/// Only an internal, exact-context resolved cohort can reach this factory.
/// The provider must read the owning loader's current state without retaining
/// a texture dictionary across the Program await. No scene admission is minted here.
@MainActor
@available(iOS 18.0, macOS 15.0, *)
enum RangeSourceFloorMaterialRuntime {
    struct LiveResources {
        let preparation: RangeSourceFloorPreparation
        let ticket: RangeSourceFloorPreparation.Ticket
        let textures: [String: TextureResource]
        let residentResourceIDs: Set<String>
    }
    private static func handles(cohort: RangeResolvedSourceFloorCohort,
        ticket: RangeSourceFloorPreparation.Ticket, live: LiveResources) throws -> [TextureResource] {
        guard live.ticket == ticket else { throw RangeSourceFloorError.invalid("native-floor-ticket") }
        try live.preparation.requireCurrent(ticket, cohort: cohort, residentIDs: live.residentResourceIDs)
        return try cohort.resources.map { resource in
            guard let texture = live.textures[resource.id], live.residentResourceIDs.contains(resource.id) else {
                throw RangeSourceFloorError.invalid("native-floor-resource-lease")
            }
            try RangeSuppliedTextureRuntime.validate(texture, for: resource)
            return texture
        }
    }
    private static func validateBeforeProgram(cohort: RangeResolvedSourceFloorCohort,
        ticket: RangeSourceFloorPreparation.Ticket, resources: @MainActor () throws -> LiveResources) throws {
        // The temporary handle array is confined to this synchronous scope.
        _ = try handles(cohort: cohort, ticket: ticket, live: resources())
    }
    static func makeMaterials(cohort: RangeResolvedSourceFloorCohort,
        ticket: RangeSourceFloorPreparation.Ticket,
        resources: @escaping @MainActor () throws -> LiveResources,
        library suppliedLibrary: MTLLibrary? = nil) async throws -> [CustomMaterial] {
        let uniforms = try RangeSourceFloorUniforms(cohort.binding)
        return try await RangeSourceFloorPreparation.withProgram(preflight: {
            try validateBeforeProgram(cohort: cohort, ticket: ticket, resources: resources)
        }, createProgram: {
            guard let library = suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else {
                throw RangeSourceFloorError.invalid("native-floor-default-library")
            }
            var descriptor = CustomMaterial.Program.Descriptor()
            descriptor.lightingModel = .lit
            return try await CustomMaterial.Program(surfaceShader: .init(named: "opsLaunchRangeSourceFloorSurfaceV1", in: library), descriptor: descriptor)
        }, construct: { program in
            // Reacquire the exact live ticket/generation, model and four maps.
            let maps = try handles(cohort: cohort, ticket: ticket, live: resources())
            var materials: [CustomMaterial] = []
            for _ in cohort.model.sections {
                var base = PhysicallyBasedMaterial()
                base.baseColor.texture = .init(maps[0])
                base.roughness = .init(scale: 1, texture: .init(maps[1]))
                // Storage only: shared shader samples height from normal and
                // AO from emissive, then explicitly supplies normal/emission.
                base.normal = .init(texture: .init(maps[2]))
                base.emissiveColor.texture = .init(maps[3])
                base.metallic = .init(scale: 0)
                var material = CustomMaterial(program: program)
                material.baseColor = .init(base.baseColor)
                material.roughness = .init(base.roughness)
                material.normal = .init(base.normal)
                material.emissiveColor = .init(base.emissiveColor)
                material.metallic = .init(base.metallic)
                material.specular = .init(base.specular) // Named native default; not source IOR identity.
                material.faceCulling = .none
                material.blending = .opaque
                material.withMutableUniforms(ofType: RangeSourceFloorUniforms.self, stage: .surfaceShader) { value, _ in value = uniforms }
                materials.append(material)
            }
            // No suspension or partial publication between sections.
            return materials
        })
    }
}

struct RangeSourceFloorMeshObservation {
    let mesh: MeshResource
    let authoredVertexBytes, authoredIndexBytes, returnedVertexExtent, returnedIndexExtent: Int
    let vertexSHA256, indexSHA256: String
    let partSourceSlots, partByteOffsets, partIndexCounts, partMaterialIndices: [Int]
    let optionalGetterPresent, referenceIdentityRetained: Bool
}

@MainActor
@available(iOS 18.0, macOS 15.0, *)
enum RangeSourceFloorMeshRuntime {
    static func makeMesh(cohort: RangeResolvedSourceFloorCohort, frame: RangeSourceFloorFrame) async throws -> RangeSourceFloorMeshObservation {
        try cohort.validate(frame: frame)
        try Task.checkCancellation()
        let descriptor = LowLevelMesh.Descriptor(vertexCapacity: frame.cornerCount, vertexAttributes: [
            .init(semantic: .position, format: .float3, offset: 0),
            .init(semantic: .normal, format: .float3, offset: 16),
            .init(semantic: .tangent, format: .float3, offset: 32),
            .init(semantic: .bitangent, format: .float3, offset: 48),
            .init(semantic: .uv0, format: .float2, offset: 64),
            .init(semantic: .uv2, format: .float4, offset: 80)
        ], vertexLayouts: [.init(bufferIndex: 0, bufferStride: RangeSourceFloorFrame.vertexStride)],
            indexCapacity: frame.cornerCount, indexType: .uint32)
        let low = try LowLevelMesh(descriptor: descriptor)
        low.withUnsafeMutableBytes(bufferIndex: 0) { $0.copyBytes(from: frame.vertexData) }
        low.withUnsafeMutableIndices { $0.copyBytes(from: frame.indexData) }
        // Public LowLevelMesh.Part.indexOffset is bytes, while the authenticated
        // frame table stores UInt32 index counts. Stable gather preserves each
        // source triangle's winding, but changes cross-slot submission order.
        for part in frame.parts {
            low.parts.append(.init(indexOffset: part.indexOffset * MemoryLayout<UInt32>.stride,
                indexCount: part.indexCount, topology: .triangle, materialIndex: part.materialIndex,
                bounds: .init(min: frame.minimum, max: frame.maximum)))
        }
        let mesh = try await MeshResource(from: low)
        try Task.checkCancellation()
        var vb = Data(), ib = Data(), ve = 0, ie = 0
        low.withUnsafeBytes(bufferIndex: 0) { ve = $0.count; vb = Data($0.prefix(frame.vertexData.count)) }
        low.withUnsafeIndices { ie = $0.count; ib = Data($0.prefix(frame.indexData.count)) }
        guard ve >= frame.vertexData.count, ie >= frame.indexData.count, vb == frame.vertexData, ib == frame.indexData else {
            throw RangeSourceFloorError.invalid("native-floor-buffer-roundtrip")
        }
        return .init(mesh: mesh, authoredVertexBytes: vb.count, authoredIndexBytes: ib.count,
            returnedVertexExtent: ve, returnedIndexExtent: ie,
            vertexSHA256: RangeCanonicalWire.sha256Hex(vb), indexSHA256: RangeCanonicalWire.sha256Hex(ib),
            partSourceSlots: frame.parts.map(\.sourceSlot), partByteOffsets: frame.parts.map { $0.indexOffset * 4 },
            partIndexCounts: frame.parts.map(\.indexCount), partMaterialIndices: frame.parts.map(\.materialIndex),
            optionalGetterPresent: mesh.lowLevelMesh != nil, referenceIdentityRetained: mesh.lowLevelMesh === low)
    }
}
