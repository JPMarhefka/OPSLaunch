// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import RealityKit
import OPSLaunchRangeRenderSupport

#if DEBUG

/// This is an unpublished, DEBUG diagnostic candidate.  It owns the generated
/// copy and its source identity; it never mutates the imported resource or a
/// scene/model cache.
@MainActor
@available(iOS 26.0, macOS 26.0, *)
final class RangeSourceGeneratedConstantBumpDiagnosticCandidate {
    let mesh: MeshResource
    let variantIdentity: String
    let programIdentity: String
    let sourceCarrierSHA256: String
    let preparedTangentSHA256: String
    let preparedBitangentSHA256: String
    let originalPositionSHA256: String
    let originalNormalSHA256: String
    let originalIndexSHA256: String
    let sourceFrameIdentity: String
    let sealedMeshFingerprint: String
    let modelID: String
    let partID: String
    let materialIndex: Int

    fileprivate init(mesh: MeshResource, variantIdentity: String, programIdentity: String,
         sourceCarrierSHA256: String, preparedTangentSHA256: String,
         preparedBitangentSHA256: String, originalPositionSHA256: String,
         originalNormalSHA256: String, originalIndexSHA256: String,
         sourceFrameIdentity: String, sealedMeshFingerprint: String,
         modelID: String, partID: String, materialIndex: Int) {
        self.mesh = mesh
        self.variantIdentity = variantIdentity
        self.programIdentity = programIdentity
        self.sourceCarrierSHA256 = sourceCarrierSHA256
        self.preparedTangentSHA256 = preparedTangentSHA256
        self.preparedBitangentSHA256 = preparedBitangentSHA256
        self.originalPositionSHA256 = originalPositionSHA256
        self.originalNormalSHA256 = originalNormalSHA256
        self.originalIndexSHA256 = originalIndexSHA256
        self.sourceFrameIdentity = sourceFrameIdentity
        self.sealedMeshFingerprint = sealedMeshFingerprint
        self.modelID = modelID
        self.partID = partID
        self.materialIndex = materialIndex
    }
}

@MainActor
@available(iOS 26.0, macOS 26.0, *)
enum RangeSourceGeneratedConstantBumpMeshRuntime {
    static let programIdentity = "opsLaunchRangeSourceGeneratedConstantBumpSurfaceV1"
    static let carrierSHA256 = RangeSourceGeneratedConstantBumpContract.modelSHA256
    static let expectedModelID = "Prototype"
    static let expectedPartID = "MeshPart"
    static let expectedPositionSHA256 = "9e197ce60aa2f62a5013e06ab96dda9ed8b525aba54717448ca9abbbd2fc3946"
    static let expectedNormalSHA256 = "3ce4f395813e220507270d36d9deac30081a8473509aee045b7946271a1567f2"
    static let expectedIndexSHA256 = "a26941def62054623f823da4843fc2e4faea01aa38530ea47b0cb9cf5670146d"
    static let expectedTangentSHA256 = "21fdff7283b68790caf482a22456540490133a1ac709dd5168ebcc81f0d95d9c"
    static let expectedBitangentSHA256 = "1de2b48c6c1794983253d9c0e444937253583b11b62eb77591a47ad800fd6f17"
    static let expectedInstanceID = "Prototype-0"
    static let expectedInstanceTransformSHA256 = "5998e9d1dd9bf48af6af87a1ef8c7783b818ac8329637ada08cc5fb329042376"
    private static let expectedBounds = BoundsSignature(
        minimum: [3252739113, 1030394403, 1109207941],
        maximum: [3251105956, 1065361722, 1111518740])
    static let tolerance: Float = 1.0e-5

    enum Error: Swift.Error, CustomStringConvertible {
        case invalid(String)
        case missing(String)
        case preservation(String)
        case basis(String)

        var description: String {
            switch self {
            case .invalid(let value): return "source-generated-bump-invalid:\(value)"
            case .missing(let value): return "source-generated-bump-missing:\(value)"
            case .preservation(let value): return "source-generated-bump-preservation:\(value)"
            case .basis(let value): return "source-generated-bump-basis:\(value)"
            }
        }
    }

    private struct BufferSignature: Equatable {
        let name: String
        let custom: Bool
        let blendShape: Bool
        let count: Int
        let rate: String
        let elementType: String
        let logicalHash: String?
        let logicalBytes: Int?
    }

    private struct PartSignature: Equatable {
        let id: String
        let materialIndex: Int
        let buffers: [BufferSignature]
    }

    private struct ModelSignature: Equatable {
        let id: String
        let parts: [PartSignature]
    }

    private struct InstanceSignature: Equatable {
        let id: String
        let model: String
        let transformHash: String
        let transformWordCount: Int
    }

    private struct ContentsSignature: Equatable {
        let models: [ModelSignature]
        let instances: [InstanceSignature]
    }

    private struct BoundsSignature: Equatable {
        let minimum: [UInt32]
        let maximum: [UInt32]
    }

    private static let expectedInputBuffers: [BufferSignature] = [
        BufferSignature(name: "indexTriangles", custom: false, blendShape: false, count: 72,
                        rate: "faceVarying", elementType: "uInt16",
                        logicalHash: "8687d0ab681cf3148658d18cc447afa677816ae16370f9fa80b7e522c4af82ac", logicalBytes: 144),
        BufferSignature(name: "normals", custom: true, blendShape: false, count: 48,
                        rate: "vertex", elementType: "simd3Float",
                        logicalHash: expectedNormalSHA256, logicalBytes: 576),
        BufferSignature(name: "originalModelVertexIndex", custom: true, blendShape: false, count: 48,
                        rate: "vertex", elementType: "uInt32",
                        logicalHash: "32429e4a724bb7c53df44a3813329d8167eb3e9879736e8de18f8a4894c0cd86", logicalBytes: 192),
        BufferSignature(name: "originalPartVertexIndex", custom: true, blendShape: false, count: 48,
                        rate: "vertex", elementType: "uInt32",
                        logicalHash: "22b63b61c3969fcddd901c68f7e5c8a4c665168ef813243d5fdd4930e912b3ad", logicalBytes: 192),
        BufferSignature(name: "points", custom: true, blendShape: false, count: 48,
                        rate: "vertex", elementType: "simd3Float",
                        logicalHash: expectedPositionSHA256, logicalBytes: 576),
        BufferSignature(name: "vertexNormal", custom: false, blendShape: false, count: 48,
                        rate: "vertex", elementType: "simd3Float",
                        logicalHash: expectedNormalSHA256, logicalBytes: 576),
        BufferSignature(name: "vertexPosition", custom: false, blendShape: false, count: 48,
                        rate: "vertex", elementType: "simd3Float",
                        logicalHash: expectedPositionSHA256, logicalBytes: 576)
    ]

    /// Reuses the accepted row41 basis-copy algorithm.  All source geometry
    /// remains read-only; only copied MeshResource.Contents receives T/B.
    static func prepareDiagnosticCandidate(
        originalMesh: MeshResource,
        resolved: RangeResolvedSourceGeneratedConstantBump,
        sourceCarrierSHA256: String
    ) async throws -> RangeSourceGeneratedConstantBumpDiagnosticCandidate {
        try Task.checkCancellation()
        guard resolved.model.modelResourceID == RangeSourceGeneratedConstantBumpContract.modelResourceID,
              resolved.model.modelSHA256 == carrierSHA256,
              sourceCarrierSHA256.caseInsensitiveCompare(carrierSHA256) == .orderedSame else {
            throw Error.invalid("carrier-identity")
        }
        guard resolved.model.ownerID == RangeSourceGeneratedConstantBumpContract.modelOwnerID,
              resolved.model.prototypeID == RangeSourceGeneratedConstantBumpContract.modelPrototypeID else {
            throw Error.invalid("owner-prototype-identity")
        }

        let originalContents = originalMesh.contents
        guard originalContents.skeletons.count == 0 else { throw Error.invalid("unsupported-skeletons") }
        let originalSignature = try contentsSignature(originalContents)
        let originalBounds = boundsSignature(originalMesh.bounds)
        guard originalSignature.models.count == 1,
              originalSignature.models[0].id == expectedModelID,
              originalSignature.models[0].parts.count == 1,
              originalSignature.models[0].parts[0].id == expectedPartID,
              originalSignature.models[0].parts[0].materialIndex == 0,
              originalSignature.instances.count == 1,
              originalSignature.instances[0].id == expectedInstanceID,
              originalSignature.instances[0].model == expectedModelID,
              originalSignature.instances[0].transformHash == expectedInstanceTransformSHA256,
              originalSignature.instances[0].transformWordCount == 16,
              originalBounds == expectedBounds else {
            throw Error.invalid("row41-model-part-instance-shape")
        }
        let originalPart = try solePart(originalContents)
        guard bufferSignatures(originalPart) == expectedInputBuffers else {
            throw Error.invalid("row41-input-attribute-table")
        }
        let originalPositions = try positions(of: originalPart)
        let originalNormals = try normals(of: originalPart)
        let originalIndices = try indices(of: originalPart)
        guard originalPositions.count == 48, originalNormals.count == 48, originalIndices.count == 72,
              digest(simd3Bytes(originalPositions)) == expectedPositionSHA256,
              digest(simd3Bytes(originalNormals)) == expectedNormalSHA256,
              digest(uint32Bytes(originalIndices)) == expectedIndexSHA256,
              (originalPart.tangents?.elements ?? []).isEmpty,
              (originalPart.bitangents?.elements ?? []).isEmpty else {
            throw Error.invalid("row41-pni-or-existing-basis-mismatch")
        }

        var copiedContents = originalContents
        var preparedTangents = [SIMD3<Float>](), preparedBitangents = [SIMD3<Float>]()
        preparedTangents.reserveCapacity(originalNormals.count)
        preparedBitangents.reserveCapacity(originalNormals.count)
        for storedNormal in originalNormals {
            guard storedNormal.x.isFinite, storedNormal.y.isFinite, storedNormal.z.isFinite else {
                throw Error.basis("nonfinite-normal")
            }
            let length = simd_length(storedNormal)
            guard length.isFinite, length > 1.0e-12 else { throw Error.basis("zero-normal") }
            let n = storedNormal / length
            let axis = canonicalAxis(for: n)
            let crossValue = simd_cross(axis, n)
            guard simd_length(crossValue).isFinite, simd_length(crossValue) > 1.0e-12 else {
                throw Error.basis("axis-parallel-normal")
            }
            let tangent = simd_normalize(crossValue)
            let bitangent = simd_cross(n, tangent)
            preparedTangents.append(tangent)
            preparedBitangents.append(bitangent)
        }
        try Task.checkCancellation()
        guard var model = Array(copiedContents.models).first,
              var copiedPart = Array(model.parts).first else {
            throw Error.missing("copied-model-part")
        }
        var parts = model.parts
        copiedPart.tangents = MeshBuffers.Tangents(preparedTangents)
        copiedPart.bitangents = MeshBuffers.Tangents(preparedBitangents)
        parts.update(copiedPart)
        model.parts = parts
        copiedContents.models.update(model)

        let generatedMesh: MeshResource
        do { generatedMesh = try MeshResource.generate(from: copiedContents) }
        catch { throw Error.invalid("mesh-generate:\(error)") }
        try Task.checkCancellation()

        let generatedContents = generatedMesh.contents
        guard generatedContents.skeletons.count == 0 else { throw Error.preservation("generated-skeletons") }
        let generatedSignature = try contentsSignature(generatedContents)
        guard preservationMatches(original: originalSignature, generated: generatedSignature) else {
            throw Error.preservation("unaffected-contents-or-identities")
        }
        guard boundsSignature(generatedMesh.bounds) == originalBounds else {
            throw Error.preservation("bounds-changed")
        }
        let generatedPart = try solePart(generatedContents)
        let generatedPositions = try positions(of: generatedPart)
        let generatedNormals = try normals(of: generatedPart)
        let generatedIndices = try indices(of: generatedPart)
        guard simd3Bytes(generatedPositions) == simd3Bytes(originalPositions),
              simd3Bytes(generatedNormals) == simd3Bytes(originalNormals),
              uint32Bytes(generatedIndices) == uint32Bytes(originalIndices) else {
            throw Error.preservation("pni-changed")
        }
        guard digest(simd3Bytes(preparedTangents)) == expectedTangentSHA256,
              digest(simd3Bytes(preparedBitangents)) == expectedBitangentSHA256,
              generatedPart.tangents?.elements.count == preparedTangents.count,
              generatedPart.bitangents?.elements.count == preparedBitangents.count,
              simd3Bytes(generatedPart.tangents!.elements) == simd3Bytes(preparedTangents),
              simd3Bytes(generatedPart.bitangents!.elements) == simd3Bytes(preparedBitangents) else {
            throw Error.basis("prepared-basis-bits")
        }
        try validateBasis(normals: generatedNormals, tangents: generatedPart.tangents!.elements,
                          bitangents: generatedPart.bitangents!.elements)

        // Re-read the original resource after generate.  This is intentionally
        // not a comparison against generatedMesh or copiedContents.
        let originalAfter = originalMesh.contents
        guard try contentsSignature(originalAfter) == originalSignature,
              boundsSignature(originalMesh.bounds) == originalBounds else {
            throw Error.preservation("original-resource-mutated")
        }
        return RangeSourceGeneratedConstantBumpDiagnosticCandidate(
            mesh: generatedMesh,
            variantIdentity: resolved.variantIdentity,
            programIdentity: programIdentity,
            sourceCarrierSHA256: sourceCarrierSHA256,
            preparedTangentSHA256: expectedTangentSHA256,
            preparedBitangentSHA256: expectedBitangentSHA256,
            originalPositionSHA256: expectedPositionSHA256,
            originalNormalSHA256: expectedNormalSHA256,
            originalIndexSHA256: expectedIndexSHA256,
            sourceFrameIdentity: frameIdentity(for: resolved),
            sealedMeshFingerprint: meshFingerprint(contents: generatedContents,
                                                    bounds: boundsSignature(generatedMesh.bounds)),
            modelID: expectedModelID, partID: expectedPartID, materialIndex: 0)
    }

    private static func solePart(_ contents: MeshResource.Contents) throws -> MeshResource.Part {
        let parts = contents.models.flatMap { Array($0.parts) }
        guard parts.count == 1, let part = parts.first else { throw Error.missing("one-part") }
        return part
    }

    /// Stable identity for the source affine carried by the resolved binding.
    /// This is checked together with the variant identity so a candidate from
    /// another texspace cannot be reused with the same model resource.
    static func frameIdentity(for resolved: RangeResolvedSourceGeneratedConstantBump) -> String {
        var data = Data()
        let model = resolved.binding.models[0]
        for bits in model.texspaceCenterBits + model.texspaceSizeBits {
            appendUInt32(bits, to: &data)
        }
        return digest(data)
    }

    /// Revalidate the generated resource immediately before and after the
    /// asynchronous CustomMaterial.Program construction. MeshResource is a
    /// reference value; the immutable candidate strings alone cannot prove
    /// that its contents were not changed between those points.
    static func validateCandidate(
        _ candidate: RangeSourceGeneratedConstantBumpDiagnosticCandidate,
        resolved: RangeResolvedSourceGeneratedConstantBump
    ) throws {
        guard candidate.programIdentity == programIdentity,
              candidate.sourceCarrierSHA256.caseInsensitiveCompare(carrierSHA256) == .orderedSame,
              candidate.variantIdentity == resolved.variantIdentity,
              candidate.sourceFrameIdentity == frameIdentity(for: resolved),
              candidate.modelID == expectedModelID,
              candidate.partID == expectedPartID,
              candidate.materialIndex == 0 else {
            throw Error.invalid("candidate-identity")
        }
        let contents = candidate.mesh.contents
        guard contents.skeletons.count == 0 else { throw Error.invalid("candidate-skeletons") }
        let signature = try contentsSignature(contents)
        let bounds = boundsSignature(candidate.mesh.bounds)
        guard bounds == expectedBounds,
              meshFingerprint(contents: contents, bounds: bounds) == candidate.sealedMeshFingerprint else {
            throw Error.preservation("candidate-state-changed")
        }
        guard signature.models.count == 1,
              signature.models[0].id == expectedModelID,
              signature.models[0].parts.count == 1,
              signature.models[0].parts[0].id == expectedPartID,
              signature.models[0].parts[0].materialIndex == 0,
              signature.instances.count == 1,
              signature.instances[0].id == expectedInstanceID,
              signature.instances[0].model == expectedModelID,
              signature.instances[0].transformHash == expectedInstanceTransformSHA256,
              signature.instances[0].transformWordCount == 16 else {
            throw Error.invalid("candidate-contents-identity")
        }
        let part = try solePart(contents)
        let names = Set(part.buffers.map { $0.key.name })
        let expectedNames = Set(expectedInputBuffers.map(\.name)).union(
            [MeshBuffers.tangents.id.name, MeshBuffers.bitangents.id.name])
        let currentNonTangentBuffers = bufferSignatures(part).filter {
            ![MeshBuffers.tangents.id.name, MeshBuffers.bitangents.id.name].contains($0.name)
        }
        guard names == expectedNames, expectedInputBuffers == currentNonTangentBuffers else {
            throw Error.invalid("candidate-attribute-table")
        }
        let positions = try positions(of: part)
        let normals = try normals(of: part)
        let indices = try indices(of: part)
        guard positions.count == 48, normals.count == 48, indices.count == 72,
              digest(simd3Bytes(positions)) == expectedPositionSHA256,
              digest(simd3Bytes(normals)) == expectedNormalSHA256,
              digest(uint32Bytes(indices)) == expectedIndexSHA256,
              let tangents = part.tangents?.elements,
              let bitangents = part.bitangents?.elements,
              tangents.count == 48, bitangents.count == 48,
              digest(simd3Bytes(tangents)) == expectedTangentSHA256,
              digest(simd3Bytes(bitangents)) == expectedBitangentSHA256 else {
            throw Error.invalid("candidate-payload")
        }
        try validateBasis(normals: normals, tangents: tangents, bitangents: bitangents)
    }

    private static func positions(of part: MeshResource.Part) throws -> [SIMD3<Float>] {
        let values = part.positions.elements
        guard !values.isEmpty else { throw Error.missing("positions") }
        return values
    }

    private static func normals(of part: MeshResource.Part) throws -> [SIMD3<Float>] {
        guard let values = part.normals?.elements, !values.isEmpty else { throw Error.missing("normals") }
        return values
    }

    private static func indices(of part: MeshResource.Part) throws -> [UInt32] {
        guard let values = part.triangleIndices?.elements, !values.isEmpty else { throw Error.missing("indices") }
        return values
    }

    private static func canonicalAxis(for normal: SIMD3<Float>) -> SIMD3<Float> {
        let values = SIMD3(abs(normal.x), abs(normal.y), abs(normal.z))
        if values.x <= values.y && values.x <= values.z { return SIMD3(1, 0, 0) }
        if values.y <= values.z { return SIMD3(0, 1, 0) }
        return SIMD3(0, 0, 1)
    }

    private static func preservationMatches(original: ContentsSignature,
                                            generated: ContentsSignature) -> Bool {
        guard original.models.count == generated.models.count,
              original.instances == generated.instances else { return false }
        let tangentNames = Set([MeshBuffers.tangents.id.name, MeshBuffers.bitangents.id.name])
        for (lhs, rhs) in zip(original.models, generated.models) {
            guard lhs.id == rhs.id, lhs.parts.count == rhs.parts.count else { return false }
            for (leftPart, rightPart) in zip(lhs.parts, rhs.parts) {
                guard leftPart.id == rightPart.id, leftPart.materialIndex == rightPart.materialIndex else { return false }
                let expectedNames = Set(leftPart.buffers.map(\.name)).union(tangentNames)
                guard Set(rightPart.buffers.map(\.name)) == expectedNames else { return false }
                for buffer in leftPart.buffers where !tangentNames.contains(buffer.name) {
                    guard rightPart.buffers.first(where: { $0.name == buffer.name }) == buffer else { return false }
                    guard buffer.logicalHash != nil else { return false }
                }
            }
        }
        return true
    }

    private static func contentsSignature(_ contents: MeshResource.Contents) throws -> ContentsSignature {
        let models = try contents.models.map { model in
            ModelSignature(id: model.id, parts: try model.parts.map { part in
                PartSignature(id: part.id, materialIndex: part.materialIndex,
                              buffers: bufferSignatures(part))
            })
        }
        let instances = contents.instances.map {
            InstanceSignature(id: $0.id, model: $0.model,
                              transformHash: digest(matrixBytes($0.transform)), transformWordCount: 16)
        }.sorted { $0.id < $1.id }
        return ContentsSignature(models: models, instances: instances)
    }

    private static func bufferSignatures(_ part: MeshResource.Part) -> [BufferSignature] {
        part.buffers.sorted { $0.key.name < $1.key.name }.map { pair in
            let logical = logicalBytes(pair.value)
            return BufferSignature(name: pair.key.name, custom: pair.key.isCustom,
                                   blendShape: pair.key.isBlendShape, count: pair.value.count,
                                   rate: String(describing: pair.value.rate),
                                   elementType: String(describing: pair.value.elementType),
                                   logicalHash: logical.map(digest), logicalBytes: logical?.count)
        }
    }

    private static func logicalBytes(_ buffer: AnyMeshBuffer) -> Data? {
        switch buffer.elementType {
        case .uInt8: return buffer.get(UInt8.self).map { scalarBytes($0.elements) }
        case .uInt16: return buffer.get(UInt16.self).map { scalarBytes($0.elements) }
        case .uInt32: return buffer.get(UInt32.self).map { scalarBytes($0.elements) }
        case .int8: return buffer.get(Int8.self).map { scalarBytes($0.elements) }
        case .int16: return buffer.get(Int16.self).map { scalarBytes($0.elements) }
        case .int32: return buffer.get(Int32.self).map { scalarBytes($0.elements) }
        case .float: return buffer.get(Float.self).map { scalarBytes($0.elements) }
        case .double: return buffer.get(Double.self).map { scalarBytes($0.elements) }
        case .simd2Float: return buffer.get(SIMD2<Float>.self).map { simd2Bytes($0.elements) }
        case .simd3Float: return buffer.get(SIMD3<Float>.self).map { simd3Bytes($0.elements) }
        case .simd4Float: return buffer.get(SIMD4<Float>.self).map { simd4Bytes($0.elements) }
        case .jointInfluence: return nil
        @unknown default: return nil
        }
    }

    private static func scalarBytes<T>(_ values: [T]) -> Data {
        values.withUnsafeBytes { Data($0) }
    }

    private static func simd2Bytes(_ values: [SIMD2<Float>]) -> Data {
        var data = Data(); data.reserveCapacity(values.count * 8)
        for value in values { appendFloat(value.x, to: &data); appendFloat(value.y, to: &data) }
        return data
    }

    private static func simd3Bytes(_ values: [SIMD3<Float>]) -> Data {
        var data = Data(); data.reserveCapacity(values.count * 12)
        for value in values { appendFloat(value.x, to: &data); appendFloat(value.y, to: &data); appendFloat(value.z, to: &data) }
        return data
    }

    private static func simd4Bytes(_ values: [SIMD4<Float>]) -> Data {
        var data = Data(); data.reserveCapacity(values.count * 16)
        for value in values { appendFloat(value.x, to: &data); appendFloat(value.y, to: &data); appendFloat(value.z, to: &data); appendFloat(value.w, to: &data) }
        return data
    }

    private static func uint32Bytes(_ values: [UInt32]) -> Data {
        var data = Data(); data.reserveCapacity(values.count * 4)
        for value in values { var little = value.littleEndian; withUnsafeBytes(of: &little) { data.append(contentsOf: $0) } }
        return data
    }

    private static func matrixBytes(_ value: simd_float4x4) -> Data {
        var data = Data(); data.reserveCapacity(64)
        for column in 0..<4 { for row in 0..<4 { appendFloat(value[column][row], to: &data) } }
        return data
    }

    private static func appendFloat(_ value: Float, to data: inout Data) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    private static func appendUInt64(_ value: UInt64, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }

    private static func appendString(_ value: String, to data: inout Data) {
        let bytes = Data(value.utf8)
        appendUInt64(UInt64(bytes.count), to: &data)
        data.append(bytes)
    }

    private static func appendBool(_ value: Bool, to data: inout Data) {
        data.append(value ? 1 : 0)
    }

    private static func meshFingerprint(contents: MeshResource.Contents,
                                       bounds: BoundsSignature) -> String {
        guard let signature = try? contentsSignature(contents) else { return "invalid" }
        var data = Data()
        for model in signature.models {
            appendString(model.id, to: &data)
            appendUInt64(UInt64(model.parts.count), to: &data)
            for part in model.parts {
                appendString(part.id, to: &data)
                appendUInt64(UInt64(part.materialIndex), to: &data)
                appendUInt64(UInt64(part.buffers.count), to: &data)
                for buffer in part.buffers {
                    appendString(buffer.name, to: &data)
                    appendBool(buffer.custom, to: &data)
                    appendBool(buffer.blendShape, to: &data)
                    appendUInt64(UInt64(buffer.count), to: &data)
                    appendString(buffer.rate, to: &data)
                    appendString(buffer.elementType, to: &data)
                    appendString(buffer.logicalHash ?? "<opaque>", to: &data)
                    appendUInt64(UInt64(buffer.logicalBytes ?? 0), to: &data)
                }
            }
        }
        appendUInt64(UInt64(signature.instances.count), to: &data)
        for instance in signature.instances {
            appendString(instance.id, to: &data)
            appendString(instance.model, to: &data)
            appendString(instance.transformHash, to: &data)
            appendUInt64(UInt64(instance.transformWordCount), to: &data)
        }
        for bits in bounds.minimum + bounds.maximum { appendUInt32(bits, to: &data) }
        return digest(data)
    }

    private static func digest(_ data: Data) -> String { RangeCanonicalWire.sha256Hex(data) }

    private static func boundsSignature(_ bounds: BoundingBox) -> BoundsSignature {
        BoundsSignature(minimum: [bounds.min.x.bitPattern, bounds.min.y.bitPattern, bounds.min.z.bitPattern],
                        maximum: [bounds.max.x.bitPattern, bounds.max.y.bitPattern, bounds.max.z.bitPattern])
    }

    private static func validateBasis(normals: [SIMD3<Float>], tangents: [SIMD3<Float>],
                                      bitangents: [SIMD3<Float>]) throws {
        guard normals.count == tangents.count, tangents.count == bitangents.count else {
            throw Error.basis("count-mismatch")
        }
        for index in normals.indices {
            let normalLength = simd_length(normals[index])
            let tangentLength = simd_length(tangents[index])
            let bitangentLength = simd_length(bitangents[index])
            let dotTN = abs(simd_dot(normals[index] / normalLength, tangents[index]))
            let dotNB = abs(simd_dot(normals[index] / normalLength, bitangents[index]))
            let dotBT = abs(simd_dot(tangents[index], bitangents[index]))
            let determinant = simd_dot(simd_cross(tangents[index], bitangents[index]), normals[index] / normalLength)
            guard normalLength.isFinite, tangentLength.isFinite, bitangentLength.isFinite,
                  abs(tangentLength - 1) <= tolerance, abs(bitangentLength - 1) <= tolerance,
                  dotTN <= tolerance, dotNB <= tolerance, dotBT <= tolerance,
                  determinant > 0, abs(determinant - 1) <= tolerance else {
                throw Error.basis("finite-unit-orthogonal-right-handed")
            }
        }
    }
}

#endif
