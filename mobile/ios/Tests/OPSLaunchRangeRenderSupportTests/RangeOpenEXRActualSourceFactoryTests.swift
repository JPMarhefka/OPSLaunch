// SPDX-License-Identifier: AGPL-3.0-or-later

#if os(macOS) && canImport(RealityKit)
import CryptoKit
import Foundation
import Metal
import RealityKit
import XCTest
@testable import OPSLaunchRangeRenderSupport

/// Production-factory integration against the sealed Native29 package.  This
/// deliberately consumes the complete manifest resource/material tables and
/// asks the production transport resolver for each policy; it does not build
/// a test-only material subset or alter an authenticated resource row.
@available(macOS 15.0, *)
final class RangeOpenEXRActualSourceFactoryTests: XCTestCase {
    private enum FixtureError: Error {
        case noQualifiedResource(String)
    }

    private let canonicalManifestSHA256 =
        "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b"

    private func packageRoot() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE_ROOT"],
              !path.isEmpty else {
            throw XCTSkip("set NATIVE29_DIAGNOSTIC_PACKAGE_ROOT for the sealed production factory gate")
        }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw XCTSkip("sealed Native29 package is unavailable: \(root.path)")
        }
        return root
    }

    private func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func productionRows(at root: URL) throws ->
        (manifest: Data, resources: [RangeBakedResource], materials: [RangeBakedMaterial]) {
        let manifestURL = root.appendingPathComponent("mobile_manifest.json")
        let manifestData = try Data(contentsOf: manifestURL, options: [.mappedIfSafe])
        XCTAssertEqual(sha256(manifestData), canonicalManifestSHA256,
                       "the factory test must use the canonical mobile manifest bytes")
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
            "canonical mobile manifest must be a JSON object")
        let decoder = JSONDecoder()
        let resourcesObject = try XCTUnwrap(object["resources"] as? [[String: Any]],
                                            "canonical manifest resources table missing")
        let materialsObject = try XCTUnwrap(object["materials"] as? [[String: Any]],
                                            "canonical manifest materials table missing")
        let resources = try resourcesObject.map {
            try decoder.decode(RangeBakedResource.self,
                               from: JSONSerialization.data(withJSONObject: $0))
        }
        let materials = try materialsObject.map {
            try decoder.decode(RangeBakedMaterial.self,
                               from: JSONSerialization.data(withJSONObject: $0))
        }
        XCTAssertEqual(resources.count, 1158, "unexpected production resource table")
        XCTAssertEqual(materials.count, 1568, "unexpected production material table")
        return (manifestData, resources, materials)
    }

    private func selectActualResource(
        id: String,
        policy expectedPolicy: RangeOpenEXRTextureTransportPolicy,
        resources: [RangeBakedResource],
        materials: [RangeBakedMaterial]
    ) throws -> (resource: RangeBakedResource,
                 resolution: RangeOpenEXRTransportPolicyResolution) {
        guard let resource = resources.first(where: { $0.id == id }) else {
            XCTFail("sealed production manifest is missing required resource \(id)")
            throw FixtureError.noQualifiedResource(id)
        }
        XCTAssertEqual(resource.kind, .texture, id)
        XCTAssertEqual(URL(fileURLWithPath: resource.path).pathExtension.lowercased(), "exr", id)
        XCTAssertGreaterThan(resource.mipLevels ?? 0, 1, id)
        let resolution = RangeOpenEXRTransportPolicyResolver.resolve(
            resource: resource, materials: materials)
        XCTAssertEqual(resolution.policy, expectedPolicy, id)
        return (resource, resolution)
    }

    private func semantic(for policy: RangeOpenEXRTextureTransportPolicy) -> TextureResource.Semantic {
        switch policy {
        case .rawXYZCustomNormalV1: return .normal
        case .rawScalarV1, .rawRedScalarV1: return .scalar
        case .managedLinearRec709ColorV1: return .color
        case .semanticImportV1: return .color
        }
    }

    @MainActor
    private func makeAndAssert(
        root: URL,
        resource: RangeBakedResource,
        resolution: RangeOpenEXRTransportPolicyResolution,
        policy: RangeOpenEXRTextureTransportPolicy
    ) async throws {
        let url = root.appendingPathComponent(resource.path)
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        XCTAssertEqual(sha256(data), resource.sha256,
                       "authenticated bytes changed for \(resource.id)")
        let metadata = try RangeOpenEXRRuntime.inspectMetadata(data: data)
        XCTAssertGreaterThan(resource.mipLevels ?? 0, 1)
        XCTAssertEqual(resolution.policy, policy)
        XCTAssertEqual(resolution.identity, policy.identity)
        let texture: TextureResource
        do {
            texture = try await RangeOpenEXRTextureFactory.makeTexture(
                resource: resource,
                semantic: semantic(for: policy),
                transportPolicy: policy,
                verifiedData: data)
        }
        XCTAssertEqual(texture.width, metadata.width, resource.id)
        XCTAssertEqual(texture.height, metadata.height, resource.id)
        XCTAssertEqual(texture.mipmapLevelCount, resource.mipLevels, resource.id)
        switch policy {
        case .rawXYZCustomNormalV1, .rawScalarV1:
            let expected: MTLPixelFormat = metadata.pixelBytes == RangeOpenEXRRuntime.halfPixelBytes
                ? .rgba16Float : .rgba32Float
            XCTAssertEqual(texture.pixelFormat, expected, resource.id)
        case .rawRedScalarV1:
            let expected: MTLPixelFormat = metadata.pixelBytes == RangeOpenEXRRuntime.halfPixelBytes
                ? .r16Float : .r32Float
            XCTAssertEqual(texture.pixelFormat, expected, resource.id)
        case .managedLinearRec709ColorV1:
            XCTAssertEqual(texture.pixelFormat, .rgba32Float, resource.id)
        case .semanticImportV1:
            XCTFail("this integration case must use a qualified native policy")
        }
        print("RangeOpenEXRFactoryActual resource=\(resource.id) path=\(resource.path) " +
              "policy=\(resolution.identity) format=\(texture.pixelFormat) " +
              "size=\(texture.width)x\(texture.height) mips=\(texture.mipmapLevelCount) " +
              "sha256=\(resource.sha256)")
    }

    func testSealedProductionManifestRoutesRealEXRsThroughRealityKitFactory() async throws {
        let root = try packageRoot()
        let rows = try productionRows(at: root)
        let cases: [(id: String, policy: RangeOpenEXRTextureTransportPolicy)] = [
            ("tex-sha2563f6bb8092a62ee228c9e10f17f51a1aed216995a66b0d14230ee0ee77706dc1e-exr-normal", .rawXYZCustomNormalV1),
            ("tex-sha256e861246599433314ef278386ca73cdaab85b5f61c9f1484cc02c51e095214b81-png-roughness", .rawRedScalarV1),
            ("tex-sha256b32dcd5e52c0c714db89dea3278f132e121be8057786fef9059efc144f49c83c-png-baseColor", .managedLinearRec709ColorV1),
        ]
        for (id, policy) in cases {
            let selected = try selectActualResource(
                id: id, policy: policy, resources: rows.resources, materials: rows.materials)
            try await makeAndAssert(
                root: root,
                resource: selected.resource,
                resolution: selected.resolution,
                policy: policy)
        }
    }

    @MainActor
    func testNativeRawRedTinyFormatsAndMips() async throws {
        struct SmokeCase {
            let name: String
            let width: Int
            let height: Int
            let pixelFormat: MTLPixelFormat
            let bytesPerPixel: Int
        }
        let cases = [
            SmokeCase(name: "r16", width: 2, height: 2, pixelFormat: .r16Float, bytesPerPixel: 2),
            SmokeCase(name: "r32", width: 4, height: 4, pixelFormat: .r32Float, bytesPerPixel: 4)
        ]
        for item in cases {
            let levelData = (0..<2).map { level in
                let width = max(1, item.width >> level)
                let height = max(1, item.height >> level)
                return Data(repeating: UInt8(level + 1), count: width * height * item.bytesPerPixel)
            }
            let levels = levelData.enumerated().map { level, data in
                TextureResource.Contents.MipmapLevel.mip(
                    data: data,
                    bytesPerRow: max(1, item.width >> level) * item.bytesPerPixel)
            }
            let texture: TextureResource
            do {
                texture = try await TextureResource(
                    dimensions: .dimensions(width: item.width, height: item.height),
                    format: .raw(pixelFormat: item.pixelFormat),
                    contents: TextureResource.Contents(mipmapLevels: levels))
            } catch {
                throw XCTSkip("RealityKit raw \(item.name) smoke unavailable: \(error)")
            }
            XCTAssertEqual(texture.width, item.width, item.name)
            XCTAssertEqual(texture.height, item.height, item.name)
            XCTAssertEqual(texture.mipmapLevelCount, 2, item.name)
            XCTAssertEqual(texture.pixelFormat, item.pixelFormat, item.name)
        }
    }

}
#endif
