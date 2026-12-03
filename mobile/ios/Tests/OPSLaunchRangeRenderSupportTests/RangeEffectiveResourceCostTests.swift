// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeEffectiveResourceCostTests: XCTestCase {
    @MainActor
    private final class Loader: RangeAssetLoading {
        private(set) var loaded = Set<String>()
        private(set) var released = Set<String>()

        func load(resourceID: String) async throws {
            loaded.insert(resourceID)
        }

        func release(resourceID: String) {
            released.insert(resourceID)
            loaded.remove(resourceID)
        }
    }

    private func resource(
        id: String = "fixture",
        estimate: Int64 = 1,
        width: Int? = 512,
        height: Int? = 512,
        mips: Int? = 10,
        channels: Int? = 3,
        sha: String = String(repeating: "a", count: 64),
        kind: RangeBakedResourceKind = .texture
    ) -> RangeBakedResource {
        RangeBakedResource(
            id: id, kind: kind, path: "textures/\(id).exr", sha256: sha,
            residencyGroup: "fixture", estimatedDecodedBytes: estimate,
            width: width, height: height, mipLevels: mips,
            colorSpace: "Non-Color", semantic: "raw", channels: channels)
    }

    private func metadata(width: Int = 512, height: Int = 512,
                          pixelBytes: Int = 4, channelKind: Int32 = 3) -> RangeOpenEXRMetadata {
        RangeOpenEXRMetadata(width: width, height: height,
                             dataWindowMinX: 0, dataWindowMinY: 0,
                             pixelBytes: pixelBytes, channelKind: channelKind,
                             compression: 0, colorInteropID: nil)
    }

    private func authenticatedRawSkyFixture() throws ->
        (binding: RangeAuthenticatedRawCameraSkyBinding,
         manifest: RangeBakedAssetManifest,
         permit: Native29DiagnosticPermit) {
        guard let rootPath = ProcessInfo.processInfo.environment["NATIVE29_RAW_CAMERA_SKY_ROOT"],
              !rootPath.isEmpty else {
            throw XCTSkip("NATIVE29_RAW_CAMERA_SKY_ROOT is required for the authenticated raw-sky cost test")
        }
        let stagedRoot = URL(fileURLWithPath: rootPath, isDirectory: true)
        let authenticated = try RangeSourceCameraSkyRawContext.loadAuthenticated(root: stagedRoot)

        // The production bundle has this exact sibling layout. The fixture
        // keeps the authenticated original bytes but uses an isolated path
        // identity so the test cannot accidentally read the package root.
        let fixtureBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("raw-sky-cost-\(UUID().uuidString)", isDirectory: true)
        let siblingRoot = fixtureBase
            .appendingPathComponent("RangeAssets", isDirectory: true)
            .appendingPathComponent(RangeSourceCameraSkyRawContext.namespace, isDirectory: true)
        let binding = try RangeAuthenticatedRawCameraSkyBinding(
            context: authenticated.context,
            root: siblingRoot,
            sourceURL: siblingRoot.appendingPathComponent(RangeSourceCameraSkyRawContext.sourceFilename),
            sourceData: authenticated.sourceData)
        let source = RangeBakedSourceReceipt(blendSHA256: String(repeating: "b", count: 64),
                                              assetFileCount: 1,
                                              assetTotalBytes: 1)
        let sky = RangeBakedResource(
            id: "source.sky", kind: .environment,
            path: "\(RangeSourceCameraSkyRawContext.namespace)/\(RangeSourceCameraSkyRawContext.sourceFilename)",
            sha256: authenticated.context.sourceEXRSHA256,
            residencyGroup: "lighting",
            estimatedDecodedBytes: authenticated.context.estimatedDecodedBytes,
            width: authenticated.context.program.width,
            height: authenticated.context.program.height,
            mipLevels: 1,
            colorSpace: "scene-linear-HDR",
            semantic: "authoredCameraSky",
            channels: 4)
        let manifest = RangeBakedAssetManifest(
            schemaVersion: 1, sceneID: "fixture", source: source,
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1,
            axisTransformApplied: true, resources: [sky],
            materials: [], prototypes: [], cells: [], globalCellIDs: [], profiles: [],
            cameraPresets: [], anchorsOPS: [], physicsScenePath: "physics.json",
            lighting: RangeBakedLightingContract(
                environmentResourceID: "source.environment",
                cameraSkyResourceID: sky.id,
                sourceCameraSkyProgram: authenticated.context.program))
        let permit = Native29DiagnosticPermit(pendingSparseRowIDs: [])
        return (binding, manifest, permit)
    }

    func testKnownHalfAndFloatMipChainsUseCheckedRGBABytes() throws {
        let floatCost = try RangeEffectiveResourceCostMap.make(
            resource: resource(id: "b32", estimate: 1), metadata: metadata())
        XCTAssertEqual(floatCost.nativeLogicalBytes, 5_592_400)
        XCTAssertEqual(floatCost.effectiveBytes, 5_592_400)

        let halfCost = try RangeEffectiveResourceCostMap.make(
            resource: resource(id: "cf48", estimate: 89_478_484,
                               width: 4096, height: 4096, mips: 13),
            metadata: metadata(width: 4096, height: 4096, pixelBytes: 2))
        XCTAssertEqual(halfCost.nativeLogicalBytes, 178_956_968)
        XCTAssertEqual(halfCost.effectiveBytes, 178_956_968)
        XCTAssertTrue(halfCost.nativeLogicalBytes > halfCost.declaredEstimateBytes)
    }

    func testPartialMipAndDeclaredEstimateFloorAreChecked() throws {
        let resource = resource(estimate: 4096, width: 4, height: 2, mips: 1)
        let cost = try RangeEffectiveResourceCostMap.make(
            resource: resource, metadata: metadata(width: 4, height: 2))
        XCTAssertEqual(cost.nativeLogicalBytes, 4 * 2 * 4 * 4)
        XCTAssertEqual(cost.effectiveBytes, 4096)
    }

    func testMalformedDimensionsMipAndOverflowInputsFailClosed() {
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap.make(
            resource: resource(width: 4), metadata: metadata(width: 8)))
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap.make(
            resource: resource(width: 4, height: 4, mips: 4), metadata: metadata(width: 4, height: 4)))
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap.rgbaMipChainBytes(
            width: Int.max, height: Int.max, pixelBytes: 4, mipLevels: 1,
            resourceID: "overflow"))
    }

    func testWrongSHAAndUnknownOverridesAreRejected() throws {
        let row = resource()
        let entry = try RangeEffectiveResourceCostMap.make(resource: row, metadata: metadata())
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap(
            entries: [row.id: entry]).validated(against: [resource(sha: String(repeating: "b", count: 64))]))
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap(
            entries: ["missing": entry]).validated(against: [row]))
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap(
            entries: [row.id: RangeEffectiveResourceCost(
                resourceID: row.id, expectedSHA256: row.sha256,
                decoderPolicyVersion: "wrong-policy", nativeLogicalBytes: 1,
                declaredEstimateBytes: row.estimatedDecodedBytes,
                sourcePixelBytes: 4, sourceChannelKind: 3,
                width: 512, height: 512, mipLevels: 10,
                isEnvironmentSourceLowerBound: false)]).validated(against: [row]))
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap(
            entries: [row.id: RangeEffectiveResourceCost(
                resourceID: row.id, expectedSHA256: row.sha256,
                decoderPolicyVersion: RangeOpenEXRRuntime.decoderPolicyVersion,
                nativeLogicalBytes: entry.nativeLogicalBytes,
                declaredEstimateBytes: row.estimatedDecodedBytes,
                sourcePixelBytes: entry.sourcePixelBytes,
                sourceChannelKind: entry.sourceChannelKind,
                width: 256, height: 512, mipLevels: 10,
                isEnvironmentSourceLowerBound: false)]).validated(against: [row]))
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap(
            entries: [row.id: RangeEffectiveResourceCost(
                resourceID: "different-id", expectedSHA256: row.sha256,
                decoderPolicyVersion: RangeOpenEXRRuntime.decoderPolicyVersion,
                nativeLogicalBytes: entry.nativeLogicalBytes,
                declaredEstimateBytes: row.estimatedDecodedBytes,
                sourcePixelBytes: entry.sourcePixelBytes,
                sourceChannelKind: entry.sourceChannelKind,
                width: entry.width, height: entry.height, mipLevels: entry.mipLevels,
                isEnvironmentSourceLowerBound: false)]).validated(against: [row]))
        let environment = resource(id: "environment", kind: .environment)
        let environmentEntry = try RangeEffectiveResourceCostMap.make(
            resource: environment, metadata: metadata())
        XCTAssertThrowsError(try RangeEffectiveResourceCostMap(
            entries: [environment.id: RangeEffectiveResourceCost(
                resourceID: environment.id, expectedSHA256: environment.sha256,
                decoderPolicyVersion: RangeOpenEXRRuntime.decoderPolicyVersion,
                nativeLogicalBytes: environmentEntry.nativeLogicalBytes,
                declaredEstimateBytes: environment.estimatedDecodedBytes,
                sourcePixelBytes: environmentEntry.sourcePixelBytes,
                sourceChannelKind: environmentEntry.sourceChannelKind,
                width: environmentEntry.width, height: environmentEntry.height,
                mipLevels: environmentEntry.mipLevels,
                isEnvironmentSourceLowerBound: false)]).validated(against: [environment]))
    }

    func testAuthenticatedRawCameraSkyUsesSiblingBindingForCostPreparation() async throws {
        let fixture = try authenticatedRawSkyFixture()
        let packageRoot = fixture.binding.root
            .deletingLastPathComponent()
            .appendingPathComponent("Native29Diagnostic", isDirectory: true)
            .appendingPathComponent("package", isDirectory: true)
        let costs = try await RangeEffectiveResourceCostMap.prepare(
            manifest: fixture.manifest,
            rootURL: packageRoot,
            rawCameraSkyBinding: fixture.binding,
            diagnosticPermit: fixture.permit)
        let cost = try XCTUnwrap(costs.cost(for: "source.sky"))
        XCTAssertEqual(cost.expectedSHA256, fixture.binding.context.sourceEXRSHA256)
        XCTAssertEqual(cost.width, fixture.binding.context.program.width)
        XCTAssertEqual(cost.height, fixture.binding.context.program.height)
        XCTAssertGreaterThan(cost.nativeLogicalBytes, 0)
    }

    func testRawCameraSkyBindingRejectsPackageRootAndResourceDrift() throws {
        let fixture = try authenticatedRawSkyFixture()
        let wrongPackage = FileManager.default.temporaryDirectory
            .appendingPathComponent("wrong-package-\(UUID().uuidString)", isDirectory: true)
        XCTAssertThrowsError(try fixture.binding.validate(
            resource: fixture.manifest.resources[0],
            lighting: fixture.manifest.lighting,
            packageRoot: wrongPackage,
            diagnosticPermit: fixture.permit))

        var wrongResources = fixture.manifest.resources
        wrongResources[0] = RangeBakedResource(
            id: "source.sky", kind: .environment,
            path: fixture.manifest.resources[0].path,
            sha256: String(repeating: "e", count: 64),
            residencyGroup: "lighting", estimatedDecodedBytes: fixture.binding.context.estimatedDecodedBytes,
            width: fixture.binding.context.program.width,
            height: fixture.binding.context.program.height,
            mipLevels: 1, colorSpace: "scene-linear-HDR",
            semantic: "authoredCameraSky", channels: 4)
        XCTAssertThrowsError(try fixture.binding.validate(
            resource: wrongResources[0],
            lighting: fixture.manifest.lighting,
            packageRoot: fixture.binding.root
                .deletingLastPathComponent()
                .appendingPathComponent("Native29Diagnostic", isDirectory: true)
                .appendingPathComponent("package", isDirectory: true),
            diagnosticPermit: fixture.permit))

        var wrongID = fixture.manifest.resources[0]
        wrongID = RangeBakedResource(
            id: "source.sky.wrong", kind: wrongID.kind, path: wrongID.path,
            sha256: wrongID.sha256, residencyGroup: wrongID.residencyGroup,
            estimatedDecodedBytes: wrongID.estimatedDecodedBytes,
            width: wrongID.width, height: wrongID.height, mipLevels: wrongID.mipLevels,
            colorSpace: wrongID.colorSpace, semantic: wrongID.semantic,
            channels: wrongID.channels)
        XCTAssertThrowsError(try fixture.binding.validate(
            resource: wrongID,
            lighting: fixture.manifest.lighting,
            packageRoot: fixture.binding.root
                .deletingLastPathComponent()
                .appendingPathComponent("Native29Diagnostic", isDirectory: true)
                .appendingPathComponent("package", isDirectory: true),
            diagnosticPermit: fixture.permit))

        var wrongPath = fixture.manifest.resources[0]
        wrongPath = RangeBakedResource(
            id: wrongPath.id, kind: wrongPath.kind, path: "Native29SourceCameraSky/not-the-sky.exr",
            sha256: wrongPath.sha256, residencyGroup: wrongPath.residencyGroup,
            estimatedDecodedBytes: wrongPath.estimatedDecodedBytes,
            width: wrongPath.width, height: wrongPath.height, mipLevels: wrongPath.mipLevels,
            colorSpace: wrongPath.colorSpace, semantic: wrongPath.semantic,
            channels: wrongPath.channels)
        XCTAssertThrowsError(try fixture.binding.validate(
            resource: wrongPath,
            lighting: fixture.manifest.lighting,
            packageRoot: fixture.binding.root
                .deletingLastPathComponent()
                .appendingPathComponent("Native29Diagnostic", isDirectory: true)
                .appendingPathComponent("package", isDirectory: true),
            diagnosticPermit: fixture.permit))
    }

    func testRawCameraSkyBindingRejectsMutatedOrTruncatedAuthenticatedBytes() throws {
        let fixture = try authenticatedRawSkyFixture()
        var mutated = fixture.binding.sourceData
        mutated[mutated.startIndex] ^= 0x01
        XCTAssertThrowsError(try RangeAuthenticatedRawCameraSkyBinding(
            context: fixture.binding.context,
            root: fixture.binding.root,
            sourceURL: fixture.binding.sourceURL,
            sourceData: mutated))

        XCTAssertThrowsError(try RangeAuthenticatedRawCameraSkyBinding(
            context: fixture.binding.context,
            root: fixture.binding.root,
            sourceURL: fixture.binding.sourceURL,
            sourceData: fixture.binding.sourceData + Data([0])))
    }

    func testRawCameraSkyWithoutBindingCannotEscapePackageBoundary() async throws {
        let fixture = try authenticatedRawSkyFixture()
        let packageRoot = fixture.binding.root
            .deletingLastPathComponent()
            .appendingPathComponent("Native29Diagnostic", isDirectory: true)
            .appendingPathComponent("package", isDirectory: true)
        do {
            _ = try await RangeEffectiveResourceCostMap.prepare(
                manifest: fixture.manifest,
                rootURL: packageRoot,
                diagnosticPermit: fixture.permit)
            XCTFail("an unbound sibling raw source must not escape the package boundary")
        } catch {
            // Expected: raw camera-sky preparation requires the typed binding.
        }
    }

    func testOrdinaryMissingEXRStillFailsClosed() async throws {
        let row = resource(id: "missing", sha: String(repeating: "f", count: 64))
        let source = RangeBakedSourceReceipt(blendSHA256: String(repeating: "b", count: 64),
                                              assetFileCount: 1,
                                              assetTotalBytes: 1)
        let manifest = RangeBakedAssetManifest(
            schemaVersion: 1, sceneID: "fixture", source: source,
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1,
            axisTransformApplied: true, resources: [row], materials: [],
            prototypes: [], cells: [], globalCellIDs: [], profiles: [], cameraPresets: [],
            anchorsOPS: [], physicsScenePath: "physics.json")
        let packageRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-exr-\(UUID().uuidString)", isDirectory: true)
        do {
            _ = try await RangeEffectiveResourceCostMap.prepare(
                manifest: manifest, rootURL: packageRoot)
            XCTFail("a missing ordinary EXR must fail closed")
        } catch {
            // Expected missing-source failure.
        }
    }

    func testOrdinaryInPackageEXRStillUsesPackageAuthentication() async throws {
        let fixture = try XCTUnwrap(SyntheticOpenEXRFixtures.all.first { $0.name == "rgb-float-none" })
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("ordinary-exr-cost-\(UUID().uuidString)", isDirectory: true)
        let packageRoot = base.appendingPathComponent("Native29Diagnostic/package", isDirectory: true)
        let textureURL = packageRoot.appendingPathComponent("textures/ordinary.exr")
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(
            at: textureURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fixture.data.write(to: textureURL, options: .atomic)

        let row = RangeBakedResource(
            id: "ordinary", kind: .texture, path: "textures/ordinary.exr",
            sha256: RangeCanonicalWire.sha256Hex(fixture.data), residencyGroup: "fixture",
            estimatedDecodedBytes: 1, width: fixture.width, height: fixture.height,
            mipLevels: 1, colorSpace: "Non-Color", semantic: "raw", channels: Int(fixture.channelKind))
        let source = RangeBakedSourceReceipt(blendSHA256: String(repeating: "b", count: 64),
                                              assetFileCount: 1, assetTotalBytes: Int64(fixture.data.count))
        let manifest = RangeBakedAssetManifest(
            schemaVersion: 1, sceneID: "fixture", source: source,
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1,
            axisTransformApplied: true, resources: [row], materials: [], prototypes: [],
            cells: [], globalCellIDs: [], profiles: [], cameraPresets: [], anchorsOPS: [],
            physicsScenePath: "physics.json")
        let costs = try await RangeEffectiveResourceCostMap.prepare(
            manifest: manifest, rootURL: packageRoot)
        let cost = try XCTUnwrap(costs.cost(for: row.id))
        XCTAssertEqual(cost.expectedSHA256, row.sha256)
        XCTAssertEqual(cost.width, fixture.width)
        XCTAssertEqual(cost.height, fixture.height)
        XCTAssertEqual(cost.sourcePixelBytes, fixture.pixelBytes)
        XCTAssertEqual(cost.sourceChannelKind, fixture.channelKind)
        XCTAssertGreaterThan(cost.nativeLogicalBytes, row.estimatedDecodedBytes)
    }

    func testPlannerDecisionCarriesEffectiveMapAndNeverLowersEstimate() throws {
        let assets = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest
        let exrRows = assets.resources.filter {
            $0.kind == .texture && $0.path.lowercased().hasSuffix(".exr") &&
            $0.width != nil && $0.height != nil
        }
        let mapEntries = try exrRows.reduce(into: [String: RangeEffectiveResourceCost]()) { result, row in
            let sourceChannels = Int32(row.channels == 3 ? 3 : 4)
            let entry = try RangeEffectiveResourceCostMap.make(
                resource: row,
                metadata: metadata(width: row.width!, height: row.height!,
                                   pixelBytes: 4, channelKind: sourceChannels))
            result[row.id] = entry
        }
        let costs = RangeEffectiveResourceCostMap(entries: mapEntries)
        var planner = try RangeResidencyPlanner(assets: assets, effectiveResourceCosts: costs)
        let sample = RangeCameraSample(
            timeSeconds: 0, positionRealityKit: Vector3D(0, 0, 5),
            lookAtRealityKit: Vector3D(0, 0, 0), upRealityKit: Vector3D(0, 1, 0),
            verticalFOVDegrees: 60, aspect: 1, nearMeters: 0.05,
            farMeters: 100, viewportHeightPixels: 1000,
            cellIDs: assets.globalCellIDs)
        let decision = try planner.update(
            samples: [sample], currentTimeSeconds: 0,
            profileID: assets.profiles.first?.id ?? "balanced",
            residentResourceIDs: [], nowSeconds: 0)
        XCTAssertEqual(decision.effectiveResourceCosts, costs)
        for (id, bytes) in decision.estimatedDecodedBytesByResource {
            guard let row = assets.resources.first(where: { $0.id == id }) else { continue }
            XCTAssertGreaterThanOrEqual(bytes, row.estimatedDecodedBytes, id)
            XCTAssertEqual(bytes, costs.effectiveBytes(for: row), id)
        }
    }

    @MainActor
    func testCoordinatorWarmCacheUsesEffectiveResourceBytes() async throws {
        let loader = Loader()
        let resource = resource(id: "cached", estimate: 64, width: 4, height: 4, mips: 1)
        let cost = try RangeEffectiveResourceCostMap.make(
            resource: resource, metadata: metadata(width: 4, height: 4))
        let costs = RangeEffectiveResourceCostMap(entries: [resource.id: cost])
        let decision = RangeResidencyDecision(
            visibleCellIDs: ["fixture"],
            requiredResourceIDs: ["required"],
            preloadResourceIDs: [resource.id],
            evictableResourceIDs: [],
            selectedLODByPrototype: [:],
            estimatedRequiredBytes: 100,
            estimatedDecodedBytesByResource: [
                "required": 100,
                resource.id: costs.effectiveBytes(for: resource)
            ],
            effectiveResourceCosts: costs,
            maxConcurrentLoads: 2,
            warmCacheLimitBytes: 128)

        let coordinator = RangeResidencyCoordinator(loader: loader)
        let snapshot = try await coordinator.reconcile(decision)

        XCTAssertEqual(snapshot.requiredResourceIDs, ["required"])
        XCTAssertEqual(snapshot.residentResourceIDs, ["required"])
        XCTAssertTrue(snapshot.cachedResourceIDs.isEmpty,
                      "the effective 256-byte preload must not survive a 128-byte warm cache")
        XCTAssertEqual(snapshot.cachedBytes, 0)
        XCTAssertTrue(loader.loaded.contains("required"))
        XCTAssertTrue(loader.released.contains(resource.id))
    }

    @MainActor
    func testCoordinatorEvictsAggregateWarmCacheOverflowWithoutUndercounting() async throws {
        let loader = Loader()
        let preloadA = "overflow-a"
        let preloadB = "overflow-b"
        let allLoadedDecision = RangeResidencyDecision(
            visibleCellIDs: ["fixture"],
            requiredResourceIDs: ["required", preloadA, preloadB],
            preloadResourceIDs: [],
            evictableResourceIDs: [],
            selectedLODByPrototype: [:],
            estimatedRequiredBytes: 1,
            estimatedDecodedBytesByResource: [
                "required": 1,
                preloadA: Int64.max,
                preloadB: Int64.max
            ],
            maxConcurrentLoads: 3,
            warmCacheLimitBytes: 128)

        let coordinator = RangeResidencyCoordinator(loader: loader)
        _ = try await coordinator.reconcile(allLoadedDecision)

        // Both entries are individually representable, but their aggregate is
        // not. They become warm entries only on this second decision, which
        // exercises checkedCachedBytes() rather than per-resource accounting.
        let warmDecision = RangeResidencyDecision(
            visibleCellIDs: ["fixture"],
            requiredResourceIDs: ["required"],
            preloadResourceIDs: [preloadA, preloadB],
            evictableResourceIDs: [],
            selectedLODByPrototype: [:],
            estimatedRequiredBytes: 1,
            estimatedDecodedBytesByResource: [
                "required": 1,
                preloadA: Int64.max,
                preloadB: Int64.max
            ],
            maxConcurrentLoads: 3,
            warmCacheLimitBytes: 128)

        let snapshot = try await coordinator.reconcile(warmDecision)
        XCTAssertTrue(snapshot.cachedResourceIDs.isEmpty,
                      "aggregate overflow must conservatively release unprotected warm entries")
        XCTAssertEqual(snapshot.cachedBytes, 0)
        XCTAssertTrue(snapshot.evictedResourceIDs.isSuperset(of: [preloadA, preloadB]))
        XCTAssertTrue(loader.released.isSuperset(of: [preloadA, preloadB]))
        XCTAssertGreaterThanOrEqual(snapshot.cachedBytes, 0,
                                    "overflow handling must never report a wrapped negative cache size")
    }
}
