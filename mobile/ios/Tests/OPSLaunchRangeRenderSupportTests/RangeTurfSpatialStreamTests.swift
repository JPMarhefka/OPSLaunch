// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import CryptoKit
import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeTurfSpatialStreamTests: XCTestCase {
    func testAuthenticatedNative29PackageLoadsEveryPointStream() throws {
        let packageRoot = try Self.packageRoot()
        XCTAssertTrue(packageRoot.path.contains("build-candidate-v59-profile-fix-r1"),
                      "fixture must be tied to the Root-reviewed signed v59 candidate")
        let contract = try Self.contract(packageRoot)
        XCTAssertEqual(contract["defaultManifestSHA256"] as? String,
                       "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b")
        XCTAssertEqual(contract["schema"] as? String,
                       "Native29.source-completion-diagnostic-contract.v59r2")
        let sourceMasterSHA256 = try XCTUnwrap(contract["sourceMasterSHA256"] as? String)
        XCTAssertEqual(sourceMasterSHA256,
                       "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4")
        XCTAssertEqual(contract["physicsSHA256"] as? String,
                       "585fbb1d09e0b82b93f84d85833909c79a481dfd5d053a4697dc2d98104132df")
        XCTAssertEqual(contract["productionAdmission"] as? String, "BLOCKED")
        XCTAssertEqual(contract["diagnosticOnly"] as? Bool, true)
        XCTAssertEqual(contract["runtimeResourceCount"] as? Int, 918)
        let manifestData = try Data(contentsOf: packageRoot.appendingPathComponent("mobile_manifest.json"),
                                    options: [.mappedIfSafe])
        let manifestSHA256 = SHA256.hash(data: manifestData).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(manifestSHA256, contract["defaultManifestSHA256"] as? String,
                       "fixture must be the exact Root-reviewed signed manifest")
        let indexesURL = packageRoot.appendingPathComponent("streams/indexes", isDirectory: true)
        let pointsURL = packageRoot.appendingPathComponent("streams/points", isDirectory: true)
        let names = try FileManager.default.contentsOfDirectory(at: indexesURL,
                                                                  includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && $0.lastPathComponent.hasSuffix(".p29index.json") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let manifestResources = try Self.manifestResources(packageRoot)
        XCTAssertEqual(names.count, 9, "the signed starting-view package must retain all nine point indexes")

        var loaded = 0
        for indexURL in names {
            let indexData = try Data(contentsOf: indexURL, options: [.mappedIfSafe])
            let index = try RangeTurfSpatialIndex.decode(data: indexData)
            let indexObject = try XCTUnwrap(JSONSerialization.jsonObject(with: indexData) as? [String: Any])
            let chunkingObject = try XCTUnwrap(indexObject["chunking"] as? [String: Any])
            XCTAssertNil(chunkingObject["indexSpace"], "v1 producer omits indexSpace; decoder supplies authenticated RK-Y-up default")
            XCTAssertEqual(index.sourceHash, sourceMasterSHA256)
            let streamURL = pointsURL.appendingPathComponent(index.stream.path)
            let header = try Self.streamHeader(streamURL)
            XCTAssertEqual(index.stream.pointIdentity, "final-instance-index from final RENDER component")
            XCTAssertEqual(header["poseApplied"] as? Bool, true)
            let rkMatrix = try XCTUnwrap(header["sourceObjectMatrixWorldRKApplied"] as? [[Any]])
            XCTAssertEqual(rkMatrix.count, 4)
            XCTAssertTrue(rkMatrix.allSatisfy { $0.count == 4 })
            let relativeIndexPath = "streams/indexes/\(indexURL.lastPathComponent)"
            let resource = try XCTUnwrap(manifestResources.first {
                ($0["path"] as? String) == relativeIndexPath
            }, "missing typed manifest resource for \(relativeIndexPath)")
            let descriptorObject = try XCTUnwrap(resource["turfSpatial"] as? [String: Any])
            let descriptorData = try JSONSerialization.data(withJSONObject: descriptorObject)
            let descriptor = try JSONDecoder().decode(RangeBakedTurfSpatialStreamDescriptor.self,
                                                       from: descriptorData)
            let started = Date()
            let preparation = try RangeTurfSpatialLoadPreparation.prepare(
                indexData: indexData, streamURL: streamURL, descriptor: descriptor)
            try preparation.stream.verifyStreamHash()
            var decodedBlocks = 0
            for blockIndex in Set([0, max(0, index.blockCount - 1)]).sorted() {
                let resident = try preparation.blockCache.load(blockIndex: blockIndex)
                XCTAssertFalse(resident.records.isEmpty)
                XCTAssertTrue(resident.records.allSatisfy {
                    $0.sourcePointID >= 0 && $0.positionRK.isFinite && $0.rotationNative.isFinite &&
                    $0.scaleNative.isFinite && $0.prototypeVariant >= 0
                })
                decodedBlocks += 1
                XCTAssertLessThanOrEqual(preparation.blockCache.stats.residentBytes,
                                         descriptor.maxResidentBytes)
                preparation.blockCache.release(blockIndex: blockIndex)
            }
            XCTAssertEqual(preparation.blockCache.stats.residentBytes, descriptor.indexDecodedBytes)
            loaded += 1
            let elapsed = Date().timeIntervalSince(started) * 1_000
            print("Native29TurfLoad row=\(indexURL.deletingPathExtension().deletingPathExtension().lastPathComponent) indexSpace=omitted poseApplied=true rkMatrix=4x4 indexBytes=\(indexData.count) points=\(index.pointCount) blocks=\(index.blockCount) decodedBlocks=\(decodedBlocks) elapsedMs=\(String(format: "%.1f", elapsed))")
        }
        XCTAssertEqual(loaded, names.count)
    }

    func testMalformedIndexPreservesBoundedDecoderPath() throws {
        let packageRoot = try Self.packageRoot()
        let indexURL = packageRoot.appendingPathComponent("streams/indexes/TurfPoints_fairway.p29index.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
        var blocks = try XCTUnwrap(object["blocks"] as? [[String: Any]])
        blocks[0]["rootBoundsRK"] = 1
        object["blocks"] = blocks
        let data = try JSONSerialization.data(withJSONObject: object)

        XCTAssertThrowsError(try RangeTurfSpatialIndex.decode(data: data)) { error in
            guard case let RangeTurfSpatialStreamError.invalidSchemaDetail(detail) = error else {
                return XCTFail("expected bounded decoder detail, got \(error)")
            }
            XCTAssertTrue(detail.contains("rootBoundsRK"), "missing decoder coding path: \(detail)")
            XCTAssertLessThanOrEqual(detail.utf8.count, 192)
        }
    }

    func testPreparationRejectsAuthenticatedDescriptorMismatchAndBudget() throws {
        let packageRoot = try Self.packageRoot()
        let indexRelativePath = "streams/indexes/TurfPoints_fairway.p29index.json"
        let indexURL = packageRoot.appendingPathComponent(indexRelativePath)
        let pointsURL = packageRoot.appendingPathComponent("streams/points/TurfPoints_fairway.p29points")
        let resources = try Self.manifestResources(packageRoot)
        let resource = try XCTUnwrap(resources.first { ($0["path"] as? String) == indexRelativePath })
        var descriptorObject = try XCTUnwrap(resource["turfSpatial"] as? [String: Any])
        let indexData = try Data(contentsOf: indexURL, options: [.mappedIfSafe])

        descriptorObject["cellSizeMeters"] = 1234.0
        let mismatched = try JSONDecoder().decode(
            RangeBakedTurfSpatialStreamDescriptor.self,
            from: JSONSerialization.data(withJSONObject: descriptorObject))
        XCTAssertThrowsError(try RangeTurfSpatialLoadPreparation.prepare(
            indexData: indexData, streamURL: pointsURL, descriptor: mismatched)) { error in
            guard case let RangeTurfSpatialStreamError.invalidSchemaDetail(detail) = error else {
                return XCTFail("expected descriptor mismatch, got \(error)")
            }
            XCTAssertTrue(detail.contains("descriptorMismatch:cellSizeMeters"), "missing field detail: \(detail)")
        }

        descriptorObject["cellSizeMeters"] = 8.0
        descriptorObject["maxResidentBytes"] = 1
        let undersized = try JSONDecoder().decode(
            RangeBakedTurfSpatialStreamDescriptor.self,
            from: JSONSerialization.data(withJSONObject: descriptorObject))
        XCTAssertThrowsError(try RangeTurfSpatialLoadPreparation.prepare(
            indexData: indexData, streamURL: pointsURL, descriptor: undersized)) { error in
            guard case let RangeTurfSpatialStreamError.invalidSchemaDetail(detail) = error else {
                return XCTFail("expected bounded budget detail, got \(error)")
            }
            XCTAssertTrue(detail.contains("descriptor.maxResidentBytes"), "missing budget detail: \(detail)")
        }
    }

    @MainActor
    func testCoordinatorPreservesTypedTurfDecoderReason() async throws {
        let loader = ThrowingLoader(error: RangeTurfSpatialStreamError.invalidSchemaDetail(
            "typeMismatch:blocks[0].rootBoundsRK"))
        let coordinator = RangeResidencyCoordinator(loader: loader)
        let decision = RangeResidencyDecision(
            visibleCellIDs: ["cell"], requiredResourceIDs: ["TurfPoints_fairway"],
            preloadResourceIDs: [], evictableResourceIDs: [], selectedLODByPrototype: [:],
            estimatedRequiredBytes: 1)

        do {
            _ = try await coordinator.reconcile(decision)
            XCTFail("the typed loader failure must fail the required lease")
        } catch let RangeResidencyCoordinatorError.loadFailed(message) {
            XCTAssertEqual(message, "turf-stream-load:TurfPoints_fairway:invalidSchemaDetail:typeMismatch:blocks[0].rootBoundsRK")
        }
    }

    @MainActor
    func testCoordinatorPreservesBoundedNonTurfErrorDomainAndCode() async throws {
        let loader = ThrowingLoader(error: NSError(
            domain: "Native29TextureDecoder",
            code: 42,
            userInfo: [NSLocalizedDescriptionKey: "decode failed at /private/var/containers/private-map.bin"]))
        let coordinator = RangeResidencyCoordinator(loader: loader)
        let decision = RangeResidencyDecision(
            visibleCellIDs: ["cell"], requiredResourceIDs: ["base-color"],
            preloadResourceIDs: [], evictableResourceIDs: [], selectedLODByPrototype: [:],
            estimatedRequiredBytes: 1)

        do {
            _ = try await coordinator.reconcile(decision)
            XCTFail("the non-turf loader failure must fail the required lease")
        } catch let RangeResidencyCoordinatorError.loadFailed(message) {
            XCTAssertTrue(message.contains("Native29TextureDecoder"), "missing domain: \(message)")
            XCTAssertTrue(message.contains("code=42"), "missing code: \(message)")
            XCTAssertTrue(message.contains("decode failed at <path>"), "missing bounded description: \(message)")
            XCTAssertFalse(message.contains("/private/var"), "private path leaked: \(message)")
        }
    }

    func testLegacyAndShippedV1WireFormsDecodeUnconditionally() throws {
        let legacy = try JSONDecoder().decode(
            RangeTurfBounds.self,
            from: Data("[0,1,2,3,4,5]".utf8))
        XCTAssertEqual(legacy.minimum, Vector3D(0, 1, 2))
        XCTAssertEqual(legacy.maximum, Vector3D(3, 4, 5))

        let shippedObject = try JSONDecoder().decode(
            RangeTurfBounds.self,
            from: Data("{\"min\":[0,1,2],\"max\":[3,4,5]}".utf8))
        XCTAssertEqual(shippedObject, legacy)

        let omittedIndexSpace = try JSONDecoder().decode(
            RangeTurfSpatialChunking.self,
            from: Data("{\"blockRecords\":4096,\"cellSizeM\":8,\"envelopeRadiusM\":0.2,\"conformanceEnvelopeM\":0.0001}".utf8))
        XCTAssertEqual(omittedIndexSpace.indexSpace, "realityKitYUp")

        let explicitIndexSpace = try JSONDecoder().decode(
            RangeTurfSpatialChunking.self,
            from: Data("{\"blockRecords\":4096,\"cellSizeM\":8,\"envelopeRadiusM\":0.2,\"conformanceEnvelopeM\":0.0001,\"indexSpace\":\"realityKitYUp\"}".utf8))
        XCTAssertEqual(explicitIndexSpace.indexSpace, "realityKitYUp")
    }

    func testUnknownCoordinateNonV1SchemaAndMalformedBoundsFailClosed() throws {
        let unknownSpace = Data("{\"blockRecords\":1,\"cellSizeM\":1,\"envelopeRadiusM\":0,\"conformanceEnvelopeM\":0,\"indexSpace\":\"nativeYUp\"}".utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeTurfSpatialChunking.self, from: unknownSpace)) { error in
            XCTAssertEqual(error as? RangeTurfSpatialStreamError, .invalidSchema)
        }

        let malformedBounds = Data("{\"min\":[0,1],\"max\":[2,3,4]}".utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeTurfBounds.self, from: malformedBounds)) { error in
            XCTAssertEqual(error as? RangeTurfSpatialStreamError, .invalidBounds)
        }

        let nonV1 = Self.minimalIndexJSON(schemaVersion: "pass29.turf-spatial-index.v0")
        XCTAssertThrowsError(try RangeTurfSpatialIndex.decode(data: nonV1)) { error in
            XCTAssertEqual(error as? RangeTurfSpatialStreamError, .invalidSchema)
        }

        var missingKey = try XCTUnwrap(JSONSerialization.jsonObject(with: Self.minimalIndexJSON(schemaVersion: "pass29.turf-spatial-index.v1")) as? [String: Any])
        missingKey["chunking"] = nil
        let missingKeyData = try JSONSerialization.data(withJSONObject: missingKey)
        XCTAssertThrowsError(try RangeTurfSpatialIndex.decode(data: missingKeyData)) { error in
            guard case let RangeTurfSpatialStreamError.invalidSchemaDetail(detail) = error else {
                return XCTFail("expected bounded key-not-found detail, got \(error)")
            }
            XCTAssertTrue(detail.contains("keyNotFound:chunking"), "missing actual key in decoder path: \(detail)")
        }
    }

    private static func packageRoot() throws -> URL {
        guard let raw = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE_ROOT"],
              !raw.isEmpty else {
            throw XCTSkip("set NATIVE29_DIAGNOSTIC_PACKAGE_ROOT to run against the signed Native29 package")
        }
        return URL(fileURLWithPath: raw, isDirectory: true)
    }

    private static func manifestResources(_ packageRoot: URL) throws -> [[String: Any]] {
        let manifestURL = packageRoot.appendingPathComponent("mobile_manifest.json")
        let data = try Data(contentsOf: manifestURL, options: [.mappedIfSafe])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(object["resources"] as? [[String: Any]])
    }

    private static func contract(_ packageRoot: URL) throws -> [String: Any] {
        let url = packageRoot.appendingPathComponent("diagnostic_contract.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private static func streamHeader(_ url: URL) throws -> [String: Any] {
        let handle = try FileHandle(forReadingFrom: url)
        let prefix = try XCTUnwrap(try handle.read(upToCount: 13))
        guard prefix.count == 13 else { throw NSError(domain: "Native29Test", code: 1) }
        let headerSize = Int(prefix[9]) | (Int(prefix[10]) << 8) |
            (Int(prefix[11]) << 16) | (Int(prefix[12]) << 24)
        let headerData = try XCTUnwrap(try handle.read(upToCount: headerSize))
        guard headerData.count == headerSize else { throw NSError(domain: "Native29Test", code: 2) }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: headerData) as? [String: Any])
    }

    private static func minimalIndexJSON(schemaVersion: String) -> Data {
        let hash = String(repeating: "a", count: 64)
        return Data("""
        {"schemaVersion":"\(schemaVersion)","sourceHash":"\(hash)","stream":{"path":"empty.p29points","sha256":"\(hash)","recordBytes":48,"pointCount":0,"headerBytes":13,"pointIdentity":"authored sequential full-stream point index"},"chunking":{"blockRecords":1,"cellSizeM":1,"envelopeRadiusM":0,"conformanceEnvelopeM":0,"indexSpace":"realityKitYUp"},"pointCount":0,"blockCount":0,"blocks":[]}
        """.utf8)
    }
}

@MainActor
private final class ThrowingLoader: RangeAssetLoading {
    let error: Error

    init(error: Error) { self.error = error }

    func load(resourceID: String) async throws { throw error }
    func release(resourceID: String) {}
}
