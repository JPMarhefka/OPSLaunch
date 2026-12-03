import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeSourceGeneratedConstantBumpTests: XCTestCase {
    private func fixture() -> RangeSourceGeneratedConstantBumpBinding {
        .init(
            bump: .init(distanceBits: 1000593162, filterWidthBits: 1036831949, invert: false, normalSource: "geometry", strengthBits: 1039516303),
            models: [.init(
                modelPositionToSourceLocal: "native29LocalQInverseV1",
                modelResourceID: RangeSourceGeneratedConstantBumpContract.modelResourceID,
                modelSHA256: RangeSourceGeneratedConstantBumpContract.modelSHA256,
                ownerID: RangeSourceGeneratedConstantBumpContract.modelOwnerID,
                positionAttribute: "evaluatedModelPosition",
                prototypeID: RangeSourceGeneratedConstantBumpContract.modelPrototypeID,
                sourceEvidence: .init(documentSHA256: RangeSourceGeneratedConstantBumpContract.sourceEvidenceSHA256, jsonPointer: RangeSourceGeneratedConstantBumpContract.sourceEvidencePointer),
                texspaceCenterBits: [3257846988, 1104438886, 1057453515],
                texspaceSizeBits: [1082985020, 1070029864, 1056020818]
            )],
            noise: .init(detailBits: 1073741824, dimensions: 3, distortionBits: 0, lacunarityBits: 1073741824, noiseType: "FBM", normalize: true, roughnessBits: 1056964608, scaleBits: 1106247680),
            principled: .init(alphaBits: 1065353216, baseColorBits: [1040522936, 1041529569, 1040187392, 1065353216], metallicBits: 1056964608, roughnessBits: 1060655596),
            schemaVersion: 1,
            sourceBlendSHA256: RangeSourceGeneratedConstantBumpContract.sourceBlendSHA256,
            sourceMaterialID: RangeSourceGeneratedConstantBumpContract.sourceMaterialID,
            sourceNodes: .init(documentSHA256: RangeSourceGeneratedConstantBumpContract.sourceNodesSHA256, jsonPointer: RangeSourceGeneratedConstantBumpContract.sourceNodesPointer)
        )
    }

    private func material(_ binding: RangeSourceGeneratedConstantBumpBinding) -> RangeBakedMaterial {
        .init(id: RangeSourceGeneratedConstantBumpContract.sourceMaterialID, mode: .pbr,
              mapResourceIDs: [:], opacityMode: "opaque", doubleSided: true,
              shaderRecipeID: RangeSourceGeneratedConstantBumpContract.recipeID,
              shaderContractID: RangeSourceGeneratedConstantBumpContract.contractID,
              sourceGeneratedConstantBump: binding)
    }

    private func modelResource() -> RangeBakedResource {
        .init(id: RangeSourceGeneratedConstantBumpContract.modelResourceID, kind: .model,
              path: "models/usdz/non_gn/prototype-a46be4ba04b716e2.usdz",
              sha256: RangeSourceGeneratedConstantBumpContract.modelSHA256,
              residencyGroup: "row41", estimatedDecodedBytes: 3217)
    }

    func testPCRow41CanonicalDigestAndCodableRoundTrip() throws {
        let binding = fixture()
        try RangeSourceGeneratedConstantBumpContract.validate(binding, expectedModelIDs: [RangeSourceGeneratedConstantBumpContract.modelResourceID])
        let bytes = try RangeSourceGeneratedConstantBumpCanonical.bytes(binding)
        XCTAssertEqual(RangeCanonicalWire.sha256Hex(bytes), "6dcc0595a01cbd78403db237e76e61ae3f25cf7af6c94b92e9237e986e898d92")
        let decoded = try JSONDecoder().decode(RangeSourceGeneratedConstantBumpBinding.self, from: JSONEncoder().encode(binding))
        XCTAssertEqual(decoded, binding)
        let resolved = try RangeSourceGeneratedConstantBumpResolver.resolve(material: material(binding), resourcesByID: [modelResource().id: modelResource()], expectedModelIDs: [RangeSourceGeneratedConstantBumpContract.modelResourceID])
        XCTAssertEqual(resolved.digest, RangeSourceGeneratedConstantBumpContract.canonicalSHA256)
        XCTAssertEqual(resolved.normalTransport, "unverified-native-tangent-basis")
    }

    func testUnknownFieldAndNonBooleanNormalizeAreRejected() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(fixture())) as? [String: Any])
        object["unexpected"] = true
        XCTAssertThrowsError(try JSONDecoder().decode(RangeSourceGeneratedConstantBumpBinding.self, from: JSONSerialization.data(withJSONObject: object)))
        var noise = try XCTUnwrap(object["noise"] as? [String: Any])
        noise.removeValue(forKey: "unexpected")
        noise["normalize"] = 1
        object.removeValue(forKey: "unexpected")
        object["noise"] = noise
        XCTAssertThrowsError(try JSONDecoder().decode(RangeSourceGeneratedConstantBumpBinding.self, from: JSONSerialization.data(withJSONObject: object)))
    }

    func testNonFiniteAndMutatedSourceBitsCannotBeReauthenticatedByRecomputedDigest() throws {
        var nonFinite = fixture()
        nonFinite = .init(bump: nonFinite.bump, models: nonFinite.models,
                          noise: .init(detailBits: nonFinite.noise.detailBits, dimensions: nonFinite.noise.dimensions, distortionBits: nonFinite.noise.distortionBits, lacunarityBits: nonFinite.noise.lacunarityBits, noiseType: nonFinite.noise.noiseType, normalize: nonFinite.noise.normalize, roughnessBits: nonFinite.noise.roughnessBits, scaleBits: 0x7f800000),
                          principled: nonFinite.principled, schemaVersion: nonFinite.schemaVersion, sourceBlendSHA256: nonFinite.sourceBlendSHA256, sourceMaterialID: nonFinite.sourceMaterialID, sourceNodes: nonFinite.sourceNodes)
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpContract.validate(nonFinite))
        var changed = fixture()
        changed = .init(bump: .init(distanceBits: changed.bump.distanceBits, filterWidthBits: changed.bump.filterWidthBits, invert: changed.bump.invert, normalSource: changed.bump.normalSource, strengthBits: 1039516304),
                        models: changed.models, noise: changed.noise, principled: changed.principled, schemaVersion: changed.schemaVersion, sourceBlendSHA256: changed.sourceBlendSHA256, sourceMaterialID: changed.sourceMaterialID, sourceNodes: changed.sourceNodes)
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpCanonical.bytes(changed))
    }

    func testOwnerPrototypeResourceAndSourceProofCrossWiresAreRejected() throws {
        let base = fixture()
        let crosswired = RangeSourceGeneratedConstantBumpModel(
            modelPositionToSourceLocal: base.models[0].modelPositionToSourceLocal,
            modelResourceID: base.models[0].modelResourceID,
            modelSHA256: base.models[0].modelSHA256,
            ownerID: "obj-other-owner",
            positionAttribute: base.models[0].positionAttribute,
            prototypeID: base.models[0].prototypeID,
            sourceEvidence: base.models[0].sourceEvidence,
            texspaceCenterBits: base.models[0].texspaceCenterBits,
            texspaceSizeBits: base.models[0].texspaceSizeBits)
        let badOwner = RangeSourceGeneratedConstantBumpBinding(bump: base.bump, models: [crosswired], noise: base.noise, principled: base.principled, schemaVersion: base.schemaVersion, sourceBlendSHA256: base.sourceBlendSHA256, sourceMaterialID: base.sourceMaterialID, sourceNodes: base.sourceNodes)
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpContract.validate(badOwner))
        let badProof = RangeSourceGeneratedConstantBumpBinding(bump: base.bump, models: [RangeSourceGeneratedConstantBumpModel(modelPositionToSourceLocal: base.models[0].modelPositionToSourceLocal, modelResourceID: base.models[0].modelResourceID, modelSHA256: base.models[0].modelSHA256, ownerID: base.models[0].ownerID, positionAttribute: base.models[0].positionAttribute, prototypeID: base.models[0].prototypeID, sourceEvidence: .init(documentSHA256: RangeSourceGeneratedConstantBumpContract.sourceNodesSHA256, jsonPointer: "/owners/0"), texspaceCenterBits: base.models[0].texspaceCenterBits, texspaceSizeBits: base.models[0].texspaceSizeBits)], noise: base.noise, principled: base.principled, schemaVersion: base.schemaVersion, sourceBlendSHA256: base.sourceBlendSHA256, sourceMaterialID: base.sourceMaterialID, sourceNodes: base.sourceNodes)
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpContract.validate(badProof))
        XCTAssertThrowsError(try RangeSourceGeneratedConstantBumpContract.validate(base, expectedModelIDs: ["other-model"]))
    }

    func testFloat32GeneratedCenterAndOutOfRangeAreNotClamped() throws {
        let resolved = try RangeSourceGeneratedConstantBumpResolver.resolve(material: material(fixture()), resourcesByID: [modelResource().id: modelResource()], expectedModelIDs: [RangeSourceGeneratedConstantBumpContract.modelResourceID])
        let centerModel = SIMD3<Float>(-26.549999237060547, 0.5291411280632019, 43.69999694824219)
        XCTAssertEqual(try resolved.generated(modelPosition: centerModel), SIMD3<Float>(repeating: 0.5))
        let outside = try resolved.generated(modelPosition: centerModel + SIMD3<Float>(repeating: 100))
        XCTAssertTrue(outside.x < 0 || outside.x > 1 || outside.y < 0 || outside.y > 1 || outside.z < 0 || outside.z > 1)
    }
}
