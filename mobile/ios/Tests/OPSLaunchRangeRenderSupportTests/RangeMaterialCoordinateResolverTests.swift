import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeMaterialCoordinateResolverTests: XCTestCase {
    private let identity = RangeBakedTextureCoordinateContract(
        uvIndex: 1,
        uvName: "UV1",
        scale: [1, 1],
        offset: [0, 0],
        rotationRadians: 0,
        tangentUVIndex: 0)

    private func model(kind: RangeBakedResourceKind = .model,
                       uvNames: [String]? = ["UV0", "UV1"],
                       attributeContract: String? = "surf-mask-uv1-y-v1") -> RangeBakedResource {
        RangeBakedResource(id: "model",
                           kind: kind,
                           path: "model.usdz",
                           sha256: String(repeating: "a", count: 64),
                           residencyGroup: "model",
                           estimatedDecodedBytes: 1,
                           uvNames: uvNames,
                           attributeContract: attributeContract)
    }

    private func surfMaterial(coordinate: RangeBakedTextureCoordinateContract? = nil,
                              recipe: String? = RangeBakedTreeLeafRecipe.coastalSurfV1,
                              contract: String? = RangeBakedTreeLeafRecipe.coastalSurfContractV1,
                              mode: RangeBakedMaterialMode = .pbr,
                              opacityMode: String? = "masked",
                              mapResourceIDs: [String: String] = [:]) -> RangeBakedMaterial {
        RangeBakedMaterial(id: "surf",
                           mode: mode,
                           mapResourceIDs: mapResourceIDs,
                           opacityMode: opacityMode,
                           textureCoordinates: [RangeMaterialCoordinateResolver.surfMaskKey: coordinate ?? identity],
                           shaderRecipeID: recipe,
                           shaderContractID: contract)
    }

    func testTypedSurfMaskResolvesAsAttributeOnly() throws {
        let result = try RangeMaterialCoordinateResolver.resolve(material: surfMaterial(),
                                                                 modelResource: model())

        XCTAssertTrue(result.imageBindings.isEmpty)
        XCTAssertEqual(result.attributeBindings.map(\.key), [RangeMaterialCoordinateResolver.surfMaskKey])
        XCTAssertTrue(result.hasCoastalSurfMask)
        XCTAssertEqual(result.attributeBindings[0].contract, identity)
    }

    func testGenericImageCoordinateRetainsActualMapBinding() throws {
        let contract = RangeBakedTextureCoordinateContract(
            uvIndex: 0,
            uvName: "UV0",
            scale: [0.5, 0.75],
            offset: [0.1, 0.2],
            rotationRadians: 0.25,
            tangentUVIndex: 0)
        let material = RangeBakedMaterial(
            id: "generic",
            mode: .pbr,
            mapResourceIDs: ["baseColorResourceID": "texture-1"],
            textureCoordinates: ["baseColorResourceID": contract])

        let result = try RangeMaterialCoordinateResolver.resolve(material: material,
                                                                 modelResource: model(attributeContract: nil))

        XCTAssertEqual(result.attributeBindings, [])
        XCTAssertEqual(result.imageBindings, [RangeMaterialImageCoordinateBinding(
            mapKey: "baseColorResourceID", resourceID: "texture-1", contract: contract)])
    }

    func testTypedSurfMaskRejectsUnqualifiedConsumersAndNonRepresentableTransforms() {
        let invalidMaterials: [RangeBakedMaterial] = [
            surfMaterial(recipe: nil),
            surfMaterial(contract: "wrong-contract"),
            surfMaterial(mode: .unlit),
            surfMaterial(opacityMode: "opaque"),
            surfMaterial(mapResourceIDs: ["baseColorResourceID": "texture-1"]),
            surfMaterial(coordinate: RangeBakedTextureCoordinateContract(uvIndex: 0, uvName: "UV1")),
            surfMaterial(coordinate: RangeBakedTextureCoordinateContract(uvIndex: 1, uvName: "UV0")),
            surfMaterial(coordinate: RangeBakedTextureCoordinateContract(uvIndex: 1, uvName: "UV1", scale: [2, 1])),
            surfMaterial(coordinate: RangeBakedTextureCoordinateContract(uvIndex: 1, uvName: "UV1", offset: [1, 0])),
            surfMaterial(coordinate: RangeBakedTextureCoordinateContract(uvIndex: 1, uvName: "UV1", rotationRadians: .pi))
        ]

        for material in invalidMaterials {
            XCTAssertThrowsError(try RangeMaterialCoordinateResolver.resolve(material: material,
                                                                            modelResource: model()),
                                 "unqualified surfMask consumer must fail closed")
        }
    }

    func testTypedSurfMaskRejectsMissingOrWrongModelProof() {
        let invalidModels: [RangeBakedResource] = [
            model(uvNames: ["UV0"]),
            model(attributeContract: "water-depth-uv1-x-v1"),
            model(kind: .texture),
            model(uvNames: ["UV1"], attributeContract: nil)
        ]

        for resource in invalidModels {
            XCTAssertThrowsError(try RangeMaterialCoordinateResolver.resolve(material: surfMaterial(),
                                                                            modelResource: resource),
                                 "surfMask requires the exact signed model proof")
        }
    }

    func testUnknownOrUnboundCoordinateKeysFailClosed() {
        let unknown = RangeBakedMaterial(
            id: "unknown",
            mode: .pbr,
            textureCoordinates: ["unknownAttribute": identity])
        XCTAssertThrowsError(try RangeMaterialCoordinateResolver.resolve(material: unknown,
                                                                         modelResource: model()))

        let unboundImage = RangeBakedMaterial(
            id: "unbound-image",
            mode: .pbr,
            textureCoordinates: ["baseColorResourceID": identity])
        XCTAssertThrowsError(try RangeMaterialCoordinateResolver.resolve(material: unboundImage,
                                                                         modelResource: model()))

        let surfImage = RangeBakedMaterial(
            id: "surf-image",
            mode: .pbr,
            mapResourceIDs: [RangeMaterialCoordinateResolver.surfMaskKey: "texture-1"])
        XCTAssertThrowsError(try RangeMaterialCoordinateResolver.resolve(material: surfImage,
                                                                         modelResource: model()))
    }

    func testCanonicalSignedCoordinateAudit() throws {
        guard let path = ProcessInfo.processInfo.environment["OPSLAUNCH_SIGNED_MANIFEST"] else {
            throw XCTSkip("set OPSLAUNCH_SIGNED_MANIFEST for the signed-package audit")
        }
        struct Wire: Decodable {
            let materials: [RangeBakedMaterial]
            let resources: [RangeBakedResource]
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let wire = try JSONDecoder().decode(Wire.self, from: data)
        let coordinateMaterials = wire.materials.filter { !($0.textureCoordinates ?? [:]).isEmpty }
        XCTAssertEqual(coordinateMaterials.count, 39)
        XCTAssertEqual(coordinateMaterials.reduce(0) { $0 + ($1.textureCoordinates?.count ?? 0) }, 123)

        guard let genericModel = wire.resources.first(where: { $0.kind == .model }) else {
            return XCTFail("signed manifest has no model resource")
        }
        let surfModels = wire.resources.filter {
            $0.kind == .model &&
            $0.attributeContract == RangeMaterialCoordinateResolver.surfMaskAttributeContract
        }
        XCTAssertEqual(surfModels.count, 2)

        var attributeMaterialCount = 0
        var imageEntryCount = 0
        for material in coordinateMaterials {
            let modelResource = material.shaderRecipeID == RangeBakedTreeLeafRecipe.coastalSurfV1
                ? try XCTUnwrap(surfModels.first)
                : genericModel
            let result = try RangeMaterialCoordinateResolver.resolve(material: material,
                                                                     modelResource: modelResource)
            imageEntryCount += result.imageBindings.count
            if result.hasCoastalSurfMask {
                attributeMaterialCount += 1
                XCTAssertEqual(result.attributeBindings.map(\.key), [RangeMaterialCoordinateResolver.surfMaskKey])
            } else {
                XCTAssertEqual(result.attributeBindings, [])
            }
        }
        XCTAssertEqual(attributeMaterialCount, 1)
        XCTAssertEqual(imageEntryCount, 122)
    }
}
