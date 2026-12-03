// SPDX-License-Identifier: AGPL-3.0-or-later
import Darwin
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeResidencyPlannerStackRegressionTests: XCTestCase {
    func testPublicPlanningPreservesMaterialClosureAndFixedFanSelectionOn512KiBStack() throws {
        // Keep fixture construction, manifest admission, and request storage
        // on the XCTest thread. The bounded worker must exercise only the
        // public planning call chain that previously exhausted its stack.
        let assets = try Self.fixture()
        let planner = try RangeResidencyPlanner(assets: assets)
        let request = RangeResidencyPlanningRequest(
            planner: planner,
            samples: [Self.sample],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: [],
            nowSeconds: 0)
        let job = SmallStackJob(request: request)
        let run = try runOn512KiBStack(job)
        let stackBytes = 512 * 1024
        XCTAssertEqual(run.stackSizeBytes, stackBytes)
        let stackLow = run.stackAddress
        let stackHigh = stackLow + UInt(stackBytes)
        XCTAssertTrue(run.stackAddressObserved == stackLow || run.stackAddressObserved == stackHigh,
                      "pthread stack address escaped guarded region: 0x\(String(run.stackAddressObserved, radix: 16))")
        let decision = run.decision

        // Hand-derived from the fixture: the visible native LOD plus the
        // ordinary base-color map are the only required resources. The
        // fixed-fan atlas/metadata are not leased because the candidate fan
        // remains fail-closed at the default allowCandidateFixedFan=false.
        XCTAssertEqual(decision.requiredResourceIDs, Set(["hero-model", "base-color"]))
        XCTAssertEqual(decision.selectedLODByPrototype["tree"], "native")
        XCTAssertEqual(decision.selectedLODByInstance["tree-owner"], "native")
        XCTAssertEqual(Set(decision.selectedFixedFanViewByPrototype.keys), Set(["tree"]))
        XCTAssertEqual(Set(decision.selectedFixedFanViewByInstance.keys), Set(["tree-owner"]))
        XCTAssertFalse(decision.selectedFixedFanViewByPrototype["tree"]?.isEmpty ?? true)
        XCTAssertFalse(decision.selectedFixedFanViewByInstance["tree-owner"]?.isEmpty ?? true)
    }

    func testPlannerValueCopyKeepsRequiredLeaseHistoryIndependent() throws {
        let assets = try Self.fixture()
        let original = try RangeResidencyPlanner(assets: assets)
        var updatedCopy = original
        var untouchedCopy = original

        _ = try updatedCopy.update(
            samples: [Self.sample],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: [],
            nowSeconds: 0,
            additionalRequiredResourceIDs: ["lease-only"])

        let updatedEviction = try updatedCopy.update(
            samples: [],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: ["lease-only"],
            nowSeconds: 1).evictableResourceIDs
        let untouchedEviction = try untouchedCopy.update(
            samples: [],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: ["lease-only"],
            nowSeconds: 1).evictableResourceIDs

        XCTAssertFalse(updatedEviction.contains("lease-only"), "the updated copy should retain its recent lease")
        XCTAssertTrue(untouchedEviction.contains("lease-only"), "the untouched copy must not inherit mutable lease history")
    }

    private static let sample = RangeCameraSample(
        timeSeconds: 0,
        positionRealityKit: Vector3D(0, 0, 5),
        lookAtRealityKit: Vector3D(0, 0, 0),
        upRealityKit: Vector3D(0, 1, 0),
        verticalFOVDegrees: 60,
        aspect: 1,
        nearMeters: 0.05,
        farMeters: 100,
        viewportHeightPixels: 1000,
        cellIDs: ["cell"])

    private static func fixture() throws -> RangeBakedAssetManifest {
        let source = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest
        let blendSHA = source.source.blendSHA256
        let heroSHA = String(repeating: "a", count: 64)
        let cardSHA = String(repeating: "b", count: 64)
        let atlasSHA = String(repeating: "c", count: 64)
        let metadataSHA = String(repeating: "d", count: 64)
        let baseColorSHA = String(repeating: "e", count: 64)

        let resources = [
            RangeBakedResource(id: "hero-model", kind: .model, path: "hero.usdz",
                               sha256: heroSHA, residencyGroup: "fixture",
                               estimatedDecodedBytes: 64, triangleCount: 1),
            RangeBakedResource(id: "card-model", kind: .model, path: "card.usdz",
                               sha256: cardSHA, residencyGroup: "fixture",
                               estimatedDecodedBytes: 64, triangleCount: 2),
            RangeBakedResource(id: "fan-atlas", kind: .texture, path: "fan.png",
                               sha256: atlasSHA, residencyGroup: "fixture",
                               estimatedDecodedBytes: 64, width: 4, height: 4,
                               mipLevels: 1, colorSpace: "Non-Color",
                               semantic: "fixedFanRadiance", channels: 4),
            RangeBakedResource(id: "fan-metadata", kind: .texture, path: "metadata.bin",
                               sha256: metadataSHA, residencyGroup: "fixture",
                               estimatedDecodedBytes: 64, width: 12, height: 1,
                               mipLevels: 1, colorSpace: "Non-Color",
                               semantic: "fixedFanMetadata", channels: 4),
            RangeBakedResource(id: "base-color", kind: .texture, path: "base.png",
                               sha256: baseColorSHA, residencyGroup: "fixture",
                               estimatedDecodedBytes: 64, width: 1, height: 1,
                               mipLevels: 1, colorSpace: "sRGB", semantic: "baseColor",
                               channels: 4)
        ]

        let heroMaterial = RangeBakedMaterial(
            id: "hero-material",
            mode: .pbr,
            mapResourceIDs: ["baseColorResourceID": "base-color"])

        let cardParameters: [String: Double] = [
            "fixedFan.rectMinX": 0, "fixedFan.rectMinY": 0,
            "fixedFan.rectMaxX": 0.25, "fixedFan.rectMaxY": 1,
            "fixedFan.physicalWidth": 1, "fixedFan.physicalHeight": 1,
            "fixedFan.boundsCenter.x": 0, "fixedFan.boundsCenter.y": 0,
            "fixedFan.boundsCenter.z": 0, "fixedFan.decodeScale": 1,
            "fixedFan.metadataEnabled": 1,
            "fixedFan.metadataTexelsPerCard": 6,
            "fixedFan.metadataRow": 0,
            "fixedFan.metadataRowNormalized": 0,
            "fixedFan.metadataScale": 1,
            "fixedFan.gridEnabled": 1,
            "fixedFan.gridAzimuthCount": 2,
            "fixedFan.gridElevationCount": 2,
            "fixedFan.gridViewCount": 2,
            "fixedFan.gridLightBucketCount": 1,
            "fixedFan.gridLightBucketIndex": 0,
            "fixedFan.grid.elevation0": -1,
            "fixedFan.grid.rowOffset0": 0,
            "fixedFan.grid.rowCount0": 1,
            "fixedFan.grid.rowAzimuth0": 0,
            "fixedFan.grid.elevation1": 1,
            "fixedFan.grid.rowOffset1": 1,
            "fixedFan.grid.rowCount1": 1,
            "fixedFan.grid.rowAzimuth1": 0
        ]
        let cardMaterial = RangeBakedMaterial(
            id: "card-material",
            mode: .pbr,
            mapResourceIDs: ["fixedFanAtlasResourceID": "fan-atlas",
                             "fixedFanMetadataResourceID": "fan-metadata"],
            scalarParameters: cardParameters,
            opacityMode: "blend",
            doubleSided: true,
            shaderRecipeID: RangeBakedTreeLeafRecipe.fixedFanRadianceV1,
            shaderContractID: RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1)

        let basis0 = RangeBakedFixedFanBasis(
            right: Vector3D(1, 0, 0), up: Vector3D(0, 1, 0), normal: Vector3D(0, 0, 1))
        let basis1 = RangeBakedFixedFanBasis(
            right: Vector3D(1, 0, 0), up: Vector3D(0, -1, 0), normal: Vector3D(0, 0, -1))
        let views = [
            RangeBakedFixedFanView(id: "fan-view-0", azimuthDegrees: 0,
                                   elevationDegrees: -1, lightBucketID: "sun0",
                                   atlasResourceID: "fan-atlas", atlasRectPixels: [0, 0, 1, 1],
                                   physicalSizeMeters: [1, 1], pivotOffsetMeters: .zero,
                                   canonicalBasis: basis0),
            RangeBakedFixedFanView(id: "fan-view-1", azimuthDegrees: 0,
                                   elevationDegrees: 1, lightBucketID: "sun0",
                                   atlasResourceID: "fan-atlas", atlasRectPixels: [1, 0, 2, 1],
                                   physicalSizeMeters: [1, 1], pivotOffsetMeters: .zero,
                                   canonicalBasis: basis1)
        ]
        let grid = RangeBakedFixedFanGridDescriptor(
            azimuthDegrees: [0, 180], elevationDegrees: [-1, 1],
            azimuthCount: 2, elevationCount: 2,
            rowOffsets: [0, 1], rowAzimuthCounts: [1, 1],
            rowAzimuthDegrees: [0, 0], lightBucketIDs: ["sun0"],
            viewCount: 2, geometryPlaneCount: 2, tileCount: 2)
        let fan = RangeBakedFixedFanContract(
            sourcePrototypeID: "tree", sourceModelResourceID: "hero-model",
            sourceModelSHA256: heroSHA, sourceBlendSHA256: blendSHA,
            cardModelResourceID: "card-model", atlasResourceIDs: ["fan-atlas"],
            encoding: "png-rgba8-associated-linear-scale-v1", alphaMode: "associated",
            decodeScale: 1, selectionMode: "complementary-screen-pixel-dither-v1",
            minimumProjectedPixels: 24, sourceHeroMinProjectedPixels: 96,
            fixedWorldLighting: true, grid: grid, canonicalBasis: basis0, views: views,
            metadataEncoding: "six-rgba-texels-per-card-opaque-nearest-v2",
            metadataResourceID: "fan-metadata", metadataTexelsPerCard: 6,
            metadataRow: 0, metadataRowNormalized: 0, metadataScale: 1,
            atlasCoordinateOrigin: "metal-top-left",
            atlasRectConvention: "x0-y0-x1-y1-normalized-against-combined-top-down-rows",
            uv0Primvar: "primvars:st", uv1Primvar: "primvars:st1",
            textureCoordinateOrdering: "st=UV0;st1=UV1(cardID)",
            uv0Type: "texCoord2f[]", uv1Type: "texCoord2f[]",
            uv0Interpolation: "faceVarying", uv1Interpolation: "faceVarying")

        let native = RangeBakedLODVariant(id: "native", resourceID: "hero-model",
                                           minProjectedPixels: 96, triangleCount: 1,
                                           textureTier: "fixture")
        let card = RangeBakedLODVariant(id: "card", resourceID: "card-model",
                                        minProjectedPixels: 0, maxProjectedPixels: 95,
                                        triangleCount: 2, textureTier: "fixture")
        let prototype = RangeBakedPrototype(
            id: "tree", category: "tree", lods: [native, card],
            materialBindings: ["slot0": "hero-material"],
            lodMaterialBindings: ["card": ["slot0": "card-material"]],
            boundsMinimum: Vector3D(-1, -1, -1), boundsMaximum: Vector3D(1, 1, 1),
            fixedFan: fan)
        let instance = RangeBakedInstance(
            id: "tree-owner", prototypeID: "tree",
            transformColumnMajor: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1],
            lodID: "native")
        let cell = RangeBakedCell(
            id: "cell", boundsMinimum: Vector3D(-2, -2, -2),
            boundsMaximum: Vector3D(2, 2, 2), instances: [instance], isGlobal: true)

        return RangeBakedAssetManifest(
            sceneID: "stack-regression", source: source.source,
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1,
            axisTransformApplied: true, resources: resources,
            materials: [heroMaterial, cardMaterial], prototypes: [prototype],
            cells: [cell], globalCellIDs: ["cell"], profiles: source.profiles,
            cameraPresets: source.cameraPresets, anchorsOPS: source.anchorsOPS,
            physicsScenePath: source.physicsScenePath)
    }
}

private enum SmallStackRegressionError: Error {
    case attributeInit(Int32)
    case stackSize(Int32)
    case stackConfiguration(Int32)
    case stackBounds
    case stackMapping
    case stackProtection(Int32)
    case stackUnmapping(Int32)
    case create(Int32)
    case join(Int32)
    case missingResult
    case missingStackSize
}

private final class SmallStackJob: @unchecked Sendable {
    let request: RangeResidencyPlanningRequest
    var result: Result<RangeResidencyDecision, Error>?
    var observedStackSizeBytes: Int?
    var observedStackAddress: UInt?

    init(request: RangeResidencyPlanningRequest) {
        self.request = request
    }
}

private func runSmallStackJob(_ raw: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer? {
    let job = Unmanaged<SmallStackJob>.fromOpaque(raw).takeUnretainedValue()
    job.observedStackSizeBytes = pthread_get_stacksize_np(pthread_self())
    job.observedStackAddress = UInt(bitPattern: pthread_get_stackaddr_np(pthread_self()))
    job.result = Result {
        try RangeResidencyPlanningWorker.plan(job.request).decision
    }
    return nil
}

private struct GuardedWorkerStack {
    let mapping: UnsafeMutableRawPointer
    let mappingBytes: Int
    let usableAddress: UnsafeMutableRawPointer
    let usableBytes: Int

    init(usableBytes: Int) throws {
        let pageBytes = Int(getpagesize())
        guard pageBytes > 0, usableBytes > 0, usableBytes % pageBytes == 0 else {
            throw SmallStackRegressionError.stackMapping
        }
        let mappingBytes = usableBytes + (2 * pageBytes)
        guard let mapping = mmap(nil, mappingBytes, PROT_READ | PROT_WRITE,
                                 MAP_PRIVATE | MAP_ANON, -1, 0),
              mapping != UnsafeMutableRawPointer(bitPattern: -1) else {
            throw SmallStackRegressionError.stackMapping
        }
        let usableAddress = mapping.advanced(by: pageBytes)
        let upperGuard = usableAddress.advanced(by: usableBytes)
        guard mprotect(mapping, pageBytes, PROT_NONE) == 0,
              mprotect(upperGuard, pageBytes, PROT_NONE) == 0 else {
            _ = munmap(mapping, mappingBytes)
            throw SmallStackRegressionError.stackProtection(errno)
        }
        self.mapping = mapping
        self.mappingBytes = mappingBytes
        self.usableAddress = usableAddress
        self.usableBytes = usableBytes
    }

    func unmap() throws {
        let result = munmap(mapping, mappingBytes)
        guard result == 0 else { throw SmallStackRegressionError.stackUnmapping(errno) }
    }
}

private func runOn512KiBStack(_ job: SmallStackJob) throws -> (decision: RangeResidencyDecision, stackSizeBytes: Int, stackAddress: UInt, stackAddressObserved: UInt) {
    var attributes = pthread_attr_t()
    let initialized = pthread_attr_init(&attributes)
    guard initialized == 0 else { throw SmallStackRegressionError.attributeInit(initialized) }
    defer { pthread_attr_destroy(&attributes) }

    let stackSize = 512 * 1024
    let guardedStack = try GuardedWorkerStack(usableBytes: stackSize)
    var configuredAddress: UnsafeMutableRawPointer?
    var configuredSize = 0
    let configured = pthread_attr_setstack(&attributes, guardedStack.usableAddress, stackSize)
    guard configured == 0 else {
        try? guardedStack.unmap()
        throw SmallStackRegressionError.stackSize(configured)
    }
    let readBack = pthread_attr_getstack(&attributes, &configuredAddress, &configuredSize)
    guard readBack == 0,
          let configuredAddress,
          configuredSize == stackSize,
          configuredAddress == guardedStack.usableAddress else {
        try? guardedStack.unmap()
        throw SmallStackRegressionError.stackConfiguration(readBack)
    }

    let opaque = Unmanaged.passUnretained(job).toOpaque()
    var thread: pthread_t?
    let created = pthread_create(&thread, &attributes, runSmallStackJob, opaque)
    guard created == 0 else {
        try? guardedStack.unmap()
        throw SmallStackRegressionError.create(created)
    }
    guard let thread else { throw SmallStackRegressionError.create(EINVAL) }
    let joined = pthread_join(thread, nil)
    guard joined == 0 else { throw SmallStackRegressionError.join(joined) }
    try guardedStack.unmap()
    guard let result = job.result else { throw SmallStackRegressionError.missingResult }
    guard let stackSizeBytes = job.observedStackSizeBytes else {
        throw SmallStackRegressionError.missingStackSize
    }
    guard let stackAddressObserved = job.observedStackAddress else {
        throw SmallStackRegressionError.stackBounds
    }
    let stackLow = UInt(bitPattern: guardedStack.usableAddress)
    let stackHigh = stackLow + UInt(stackSize)
    guard stackAddressObserved == stackLow || stackAddressObserved == stackHigh else {
        throw SmallStackRegressionError.stackBounds
    }
    return (try result.get(), stackSizeBytes, stackLow, stackAddressObserved)
}
