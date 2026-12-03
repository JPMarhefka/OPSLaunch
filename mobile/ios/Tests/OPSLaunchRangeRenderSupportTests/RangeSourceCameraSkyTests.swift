import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport
#if canImport(CoreGraphics)
import CoreGraphics
#endif

final class RangeSourceCameraSkyTests: XCTestCase {
    private let skyID = "source.sky.processed"
    private let skySHA = "0ffc0f7fb61b0b3b68bc7e917c8d66fc9ec00626628503c0511f648df35f2cfa"

    private func program(width: Int = 8, height: Int = 4,
                         a: [Double] = RangeBakedSourceCameraSkyProgram.verifiedCameraToSourceAColumnMajor,
                         q: [Double] = RangeBakedSourceCameraSkyProgram.verifiedSourceToNativeQColumnMajor,
                         colorGrade: RangeSourceCameraSkyColorGrade? = nil,
                         schemaID: String? = nil) -> RangeBakedSourceCameraSkyProgram {
        RangeBakedSourceCameraSkyProgram(
            schemaID: schemaID,
            cameraSkyResourceID: skyID,
            cameraSkyResourceSHA256: skySHA,
            width: width, height: height,
            cameraToSourceAColumnMajor: a,
            sourceToNativeQColumnMajor: q,
            provenance: "pc-source-sky-basis-r4-authenticated",
            colorGrade: colorGrade)
    }

    private func rawProgram(width: Int = 2048, height: Int = 1024,
                            q: [Double] = RangeBakedSourceCameraSkyProgram.verifiedSourceToNativeQColumnMajor,
                            grade: RangeSourceCameraSkyColorGrade = .sourceKloppenheim03,
                            authoredExposure: Float = 1,
                            appliedExposureStops: Float = 0) -> RangeBakedSourceCameraSkyProgram {
        RangeBakedSourceCameraSkyProgram(
            schemaID: RangeBakedSourceCameraSkyProgram.expectedRawSchemaID,
            cameraSkyResourceID: "source.sky",
            cameraSkyResourceSHA256: RangeBakedSourceCameraSkyProgram.expectedRawResourceSHA256,
            width: width,
            height: height,
            cameraToSourceAColumnMajor: RangeBakedSourceCameraSkyProgram.identityBasis,
            sourceToNativeQColumnMajor: q,
            provenance: RangeBakedSourceCameraSkyProgram.expectedRawProvenance,
            colorGrade: grade,
            rawProjection: RangeBakedSourceCameraSkyProgram.expectedRawProjection,
            authoredViewExposure: authoredExposure,
            appliedCameraExposureStops: appliedExposureStops,
            exposurePolicy: RangeBakedSourceCameraSkyProgram.expectedRawExposurePolicy)
    }

    private func rawImage(withDistinctAxisPixel: Bool = false) throws -> RangeSourceCameraSkyRGBAImage {
        let width = RangeBakedSourceCameraSkyProgram.expectedRawWidth
        let height = RangeBakedSourceCameraSkyProgram.expectedRawHeight
        var rgba = [Float](repeating: 1, count: width * height * 4)
        if withDistinctAxisPixel {
            let bottomRow = (height - 1) * width * 4
            let bottomLeft = bottomRow
            let bottomRight = bottomRow + (width - 1) * 4
            for offset in [bottomLeft, bottomRight] {
                rgba[offset] = 0
                rgba[offset + 1] = 0
                rgba[offset + 2] = 0
                rgba[offset + 3] = 1
            }
        }
        return try RangeSourceCameraSkyRGBAImage(width: width, height: height, rgba: rgba)
    }

    func testRawV3UsesIdentityAAndBlenderEnvironmentProjectionBranches() throws {
        let raw = rawProgram()
        XCTAssertEqual(raw.schemaID, RangeBakedSourceCameraSkyProgram.expectedRawSchemaID)
        XCTAssertNoThrow(try raw.validate())
        let image = try rawImage(withDistinctAxisPixel: true)
        // The raw GLSL contract intentionally maps x==0 or y==0 to (0,0),
        // which is observably different from the legacy atan2 path.
        let axis = try image.sample(direction: Vector3D(0, 1, 0), program: raw)
        XCTAssertTrue(axis.x.isFinite)
        // A non-axis direction uses the captured U/V formula and the pinned
        // identity A rather than silently reusing the old processed pano A.
        let diagonal = try image.sample(direction: Vector3D(1, 1, 1), program: raw)
        XCTAssertNotEqual(diagonal.x, axis.x)
    }

    func testRawV3AppliesExposureOnceAfterGradeAndLeavesLegacyFingerprintUntouched() throws {
        let legacy = program()
        let legacyJSON = try JSONEncoder().encode(legacy)
        let raw0 = rawProgram(appliedExposureStops: 0)
        let raw1 = rawProgram(appliedExposureStops: 1)
        let decodedLegacy = try JSONDecoder().decode(
            RangeBakedSourceCameraSkyProgram.self, from: legacyJSON)
        // JSON key ordering is not a contract; the decoded model is.
        XCTAssertEqual(decodedLegacy, legacy)
        XCTAssertNotEqual(try raw0.fingerprint(), try raw1.fingerprint())
        let image = try rawImage()
        let a = try image.sample(direction: Vector3D(1, 1, 0), program: raw0)
        let b = try image.sample(direction: Vector3D(1, 1, 0), program: raw1)
        XCTAssertEqual(b.x, a.x * 2, accuracy: 1e-5)
        XCTAssertEqual(b.y, a.y * 2, accuracy: 1e-5)
        XCTAssertEqual(b.z, a.z * 2, accuracy: 1e-5)
    }

    func testRawV3RejectsCapturedProgramDrift() {
        let wrongQ = rawProgram(q: identity)
        XCTAssertThrowsError(try wrongQ.validate())
        let captured = RangeSourceCameraSkyColorGrade.sourceKloppenheim03
        let wrongGrade = rawProgram(grade: RangeSourceCameraSkyColorGrade(
            hue: captured.hue,
            saturation: captured.saturation,
            value: captured.value,
            fac: captured.fac,
            gamma: captured.gamma,
            tintFactor: captured.tintFactor,
            tintRGBA: captured.tintRGBA,
            backgroundStrength: captured.backgroundStrength,
            sourceProvenance: "tampered"))
        XCTAssertThrowsError(try wrongGrade.validate())
        XCTAssertThrowsError(try rawProgram(authoredExposure: 0.5).validate())
        XCTAssertThrowsError(try rawProgram(appliedExposureStops: 0.5).validate())
    }

    func testRawDerivedManifestChangesOnlyPinnedSkyRowAndLightingBinding() throws {
        let source = RangeBakedSourceReceipt(blendSHA256: String(repeating: "b", count: 64),
                                              assetFileCount: 1,
                                              assetTotalBytes: 1)
        let sky = RangeBakedResource(id: "source.sky", kind: .environment,
                                      path: "lighting/source.sky.processed.exr",
                                      sha256: String(repeating: "c", count: 64),
                                      residencyGroup: "lighting", estimatedDecodedBytes: 16,
                                      width: 2048, height: 1024)
        let environment = RangeBakedResource(id: "source.environment", kind: .environment,
                                             path: "lighting/source.environment.exr",
                                             sha256: String(repeating: "d", count: 64),
                                             residencyGroup: "lighting", estimatedDecodedBytes: 16,
                                             width: 2, height: 1)
        let manifest = RangeBakedAssetManifest(
            sceneID: "fixture", source: source,
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1,
            axisTransformApplied: true, resources: [sky, environment],
            materials: [], prototypes: [], cells: [], profiles: [],
            cameraPresets: [], anchorsOPS: [], physicsScenePath: "physics.json",
            lighting: RangeBakedLightingContract(environmentResourceID: environment.id))
        let raw = rawProgram()
        let derived = try RangeSourceCameraSkyRawManifest.derivedManifest(
            from: manifest, program: raw,
            sourcePath: "Native29SourceCameraSky/kloppenheim_03_puresky_2k.exr",
            estimatedDecodedBytes: 234_881_024)
        XCTAssertEqual(derived.sceneID, manifest.sceneID)
        XCTAssertEqual(derived.materials, manifest.materials)
        XCTAssertEqual(derived.prototypes, manifest.prototypes)
        XCTAssertEqual(derived.cells, manifest.cells)
        XCTAssertEqual(derived.profiles, manifest.profiles)
        XCTAssertEqual(derived.resources.count, manifest.resources.count)
        let derivedSky = try XCTUnwrap(derived.resources.first { $0.id == sky.id })
        XCTAssertEqual(derivedSky.path,
                       "Native29SourceCameraSky/kloppenheim_03_puresky_2k.exr")
        XCTAssertEqual(derivedSky.width, raw.width)
        XCTAssertEqual(derivedSky.height, raw.height)
        XCTAssertEqual(derivedSky.estimatedDecodedBytes, 234_881_024)
        XCTAssertEqual(derived.lighting?.cameraSkyResourceID, sky.id)
        XCTAssertEqual(derived.lighting?.sourceCameraSkyProgram, raw)
        XCTAssertEqual(derived.lighting?.environmentResourceID, manifest.lighting?.environmentResourceID)
    }

    func testRawSkyColorInteropUsesOnlyAuthenticatedRecipeForAbsentHeader() throws {
        guard let rootPath = ProcessInfo.processInfo.environment["NATIVE29_RAW_CAMERA_SKY_ROOT"],
              !rootPath.isEmpty else {
            throw XCTSkip("NATIVE29_RAW_CAMERA_SKY_ROOT is required for the authenticated raw-sky color test")
        }
        let authenticated = try RangeSourceCameraSkyRawContext.loadAuthenticated(
            root: URL(fileURLWithPath: rootPath, isDirectory: true))
        let rawResource = RangeBakedResource(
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
        let fixtureBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("raw-sky-color-interop-\(UUID().uuidString)", isDirectory: true)
        let fixtureAssets = fixtureBase.appendingPathComponent("RangeAssets", isDirectory: true)
        let bindingRoot = fixtureAssets.appendingPathComponent(
            RangeSourceCameraSkyRawContext.namespace, isDirectory: true)
        let binding = try RangeAuthenticatedRawCameraSkyBinding(
            context: authenticated.context,
            root: bindingRoot,
            sourceURL: bindingRoot.appendingPathComponent(
                RangeSourceCameraSkyRawContext.sourceFilename),
            sourceData: authenticated.sourceData)
        let lighting = RangeBakedLightingContract(
            environmentResourceID: "source.environment",
            cameraSkyResourceID: rawResource.id,
            sourceCameraSkyProgram: authenticated.context.program)
        let packageRoot = fixtureAssets
            .appendingPathComponent("Native29Diagnostic", isDirectory: true)
            .appendingPathComponent("package", isDirectory: true)
        let metadata = { (interop: String?) in
            RangeOpenEXRMetadata(width: rawResource.width!, height: rawResource.height!,
                                 dataWindowMinX: 0, dataWindowMinY: 0,
                                 pixelBytes: RangeOpenEXRRuntime.floatPixelBytes,
                                 channelKind: RangeOpenEXRRuntime.rgbaChannelKind,
                                 compression: 0, colorInteropID: interop)
        }
        let decoded = RangeOpenEXRDecodedImage(
            width: rawResource.width!, height: rawResource.height!,
            dataWindowMinX: 0, dataWindowMinY: 0,
            pixelBytes: RangeOpenEXRRuntime.floatPixelBytes,
            channelKind: RangeOpenEXRRuntime.rgbaChannelKind,
            compression: 0, rgbaData: Data())

        XCTAssertEqual(try RangeEnvironmentColorInteropResolver.sourceColorSpace(
            resource: rawResource, metadata: metadata(nil), decoded: decoded,
            lighting: lighting, packageRoot: packageRoot,
            rawCameraSkyBinding: binding,
            diagnosticPermit: Native29DiagnosticPermit(pendingSparseRowIDs: [])), "linear-srgb")
        XCTAssertEqual(try RangeEnvironmentColorInteropResolver.sourceColorSpace(
            resource: rawResource, metadata: metadata("lin_rec709_scene"), decoded: decoded,
            lighting: lighting, packageRoot: packageRoot,
            rawCameraSkyBinding: binding,
            diagnosticPermit: Native29DiagnosticPermit(pendingSparseRowIDs: [])), "linear-srgb")
        XCTAssertThrowsError(try RangeEnvironmentColorInteropResolver.sourceColorSpace(
            resource: rawResource, metadata: metadata("srgb_rec709_display"), decoded: decoded,
            lighting: lighting, packageRoot: packageRoot,
            rawCameraSkyBinding: binding,
            diagnosticPermit: Native29DiagnosticPermit(pendingSparseRowIDs: [])))
        XCTAssertThrowsError(try RangeEnvironmentColorInteropResolver.sourceColorSpace(
            resource: rawResource, metadata: metadata("untrusted-profile"), decoded: decoded,
            lighting: lighting, packageRoot: packageRoot,
            rawCameraSkyBinding: binding,
            diagnosticPermit: Native29DiagnosticPermit(pendingSparseRowIDs: [])))
        XCTAssertThrowsError(try RangeEnvironmentColorInteropResolver.sourceColorSpace(
            resource: rawResource, metadata: metadata(nil), decoded: decoded,
            lighting: lighting, packageRoot: packageRoot,
            rawCameraSkyBinding: nil, diagnosticPermit: nil))

        let driftedResource = RangeBakedResource(
            id: rawResource.id, kind: rawResource.kind, path: rawResource.path,
            sha256: String(repeating: "0", count: 64),
            residencyGroup: rawResource.residencyGroup,
            estimatedDecodedBytes: rawResource.estimatedDecodedBytes,
            width: rawResource.width, height: rawResource.height,
            mipLevels: rawResource.mipLevels, colorSpace: rawResource.colorSpace,
            semantic: rawResource.semantic, channels: rawResource.channels)
        XCTAssertThrowsError(try RangeEnvironmentColorInteropResolver.sourceColorSpace(
            resource: driftedResource, metadata: metadata(nil), decoded: decoded,
            lighting: lighting, packageRoot: packageRoot,
            rawCameraSkyBinding: binding,
            diagnosticPermit: Native29DiagnosticPermit(pendingSparseRowIDs: [])))

        let genericResource = RangeBakedResource(
            id: "source.environment", kind: .environment,
            path: "lighting/source.environment.exr",
            sha256: String(repeating: "1", count: 64),
            residencyGroup: "lighting", estimatedDecodedBytes: 1,
            width: 8, height: 4)
        let genericMetadata = RangeOpenEXRMetadata(
            width: 8, height: 4, dataWindowMinX: 0, dataWindowMinY: 0,
            pixelBytes: RangeOpenEXRRuntime.floatPixelBytes,
            channelKind: RangeOpenEXRRuntime.rgbChannelKind,
            compression: 0, colorInteropID: "srgb_rec709_display")
        let genericDecoded = RangeOpenEXRDecodedImage(
            width: 8, height: 4, dataWindowMinX: 0, dataWindowMinY: 0,
            pixelBytes: RangeOpenEXRRuntime.floatPixelBytes,
            channelKind: RangeOpenEXRRuntime.rgbChannelKind,
            compression: 0, rgbaData: Data())
        XCTAssertEqual(try RangeEnvironmentColorInteropResolver.sourceColorSpace(
            resource: genericResource, metadata: genericMetadata, decoded: genericDecoded,
            lighting: nil, packageRoot: packageRoot,
            rawCameraSkyBinding: nil, diagnosticPermit: nil), "srgb")
        XCTAssertThrowsError(try RangeEnvironmentColorInteropResolver.sourceColorSpace(
            resource: genericResource,
            metadata: RangeOpenEXRMetadata(width: 8, height: 4,
                                           dataWindowMinX: 0, dataWindowMinY: 0,
                                           pixelBytes: RangeOpenEXRRuntime.floatPixelBytes,
                                           channelKind: RangeOpenEXRRuntime.rgbChannelKind,
                                           compression: 0, colorInteropID: nil),
            decoded: genericDecoded, lighting: nil, packageRoot: packageRoot,
            rawCameraSkyBinding: nil, diagnosticPermit: nil))
    }

    func testAuthenticatedRawContextPinsCourierAndObservedMappingFields() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment[
            "OPSLAUNCH_NATIVE29_RAW_SOURCE"] ?? "/private/var/empty/OPSLaunch/native29-raw-source",
            isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(
            RangeSourceCameraSkyRawContext.contextFilename).path) else {
            throw XCTSkip("Requires authenticated raw camera sky courier")
        }
        let context = try RangeSourceCameraSkyRawContext.load(root: root)
        XCTAssertEqual(context.sourceEXRBytes, 19_658_210)
        XCTAssertEqual(context.sourceEXRSHA256,
                       "ded1d56d1f7a7462cced247f53a193b8e4f995d4e53f9f734addcd58cad42eee")
        XCTAssertEqual(context.program.cameraToSourceAColumnMajor,
                       RangeBakedSourceCameraSkyProgram.identityBasis)
        XCTAssertEqual(context.program.appliedCameraExposureStops, 1)
        XCTAssertEqual(context.program.cameraSkyResourceSHA256,
                       RangeBakedSourceCameraSkyProgram.expectedRawResourceSHA256)
        XCTAssertEqual(context.mappingMetadataSHA256,
                       RangeSourceCameraSkyRawContext.expectedMappingMetadataSHA256)
        XCTAssertEqual(context.terminalReceiptSHA256,
                       RangeSourceCameraSkyRawContext.expectedTerminalReceiptSHA256)
        XCTAssertEqual(context.workerDiagnosticsSHA256,
                       RangeSourceCameraSkyRawContext.expectedWorkerDiagnosticsSHA256)
    }

    func testRawContextAuthenticatesCompactContextAndRejectsRootSymlink() throws {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment[
            "OPSLAUNCH_NATIVE29_RAW_SOURCE"] ?? "/private/var/empty/OPSLaunch/native29-raw-source",
            isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(
            RangeSourceCameraSkyRawContext.contextFilename).path) else {
            throw XCTSkip("Requires authenticated raw camera sky context")
        }
        let contextURL = root.appendingPathComponent(RangeSourceCameraSkyRawContext.contextFilename)
        let contextBytes = try Data(contentsOf: contextURL)
        XCTAssertEqual(contextBytes.count, RangeSourceCameraSkyRawContext.expectedContextBytes)
        XCTAssertEqual(RangeCanonicalWire.sha256Hex(contextBytes),
                       RangeSourceCameraSkyRawContext.expectedContextSHA256)
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("raw-camera-sky-root-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        try FileManager.default.createSymbolicLink(at: temp, withDestinationURL: root)
        XCTAssertThrowsError(try RangeSourceCameraSkyRawContext.load(root: temp))
    }

    func testCapturedCameraGradePresetPinsSourceFloat32ValuesAndProvenance() throws {
        let grade = RangeSourceCameraSkyColorGrade.sourceKloppenheim03
        XCTAssertEqual(grade.hue.bitPattern, 0x3f000000)
        XCTAssertEqual(grade.saturation.bitPattern, 0x3fc66666)
        XCTAssertEqual(grade.value.bitPattern, 0x3f8f5c29)
        XCTAssertEqual(grade.fac.bitPattern, 0x3f800000)
        XCTAssertEqual(grade.gamma.bitPattern, 0x3f51eb85)
        XCTAssertEqual(grade.tintFactor.bitPattern, 0x3ed70a3d)
        XCTAssertEqual(grade.tintRGBA.x.bitPattern, 0x3dcccccd)
        XCTAssertEqual(grade.tintRGBA.y.bitPattern, 0x3eae147b)
        XCTAssertEqual(grade.tintRGBA.z.bitPattern, 0x3f7ae148)
        XCTAssertEqual(grade.tintRGBA.w.bitPattern, 0x3f800000)
        XCTAssertEqual(grade.backgroundStrength.bitPattern, 0x3f47ae14)
        XCTAssertTrue(grade.sourceProvenance.contains("9e2066aef7ef"))
        XCTAssertNoThrow(try grade.validate())
    }

    func testCameraGradeUsesSourceStageOrderAndBlenderColorMath() throws {
        let grade = RangeSourceCameraSkyColorGrade(
            hue: 0.0, saturation: 1.5, value: 1.2, fac: 1.0,
            gamma: 0.8, tintFactor: 0.25,
            tintRGBA: SIMD4(0.1, 0.34, 0.98, 1.0),
            backgroundStrength: 0.78,
            sourceProvenance: "fixture")
        let result = try grade.applying(to: SIMD4<Float>(0.2, 0.5, 0.8, 0.37))
        XCTAssertEqual(result.x, 0.58570391, accuracy: 2e-6)
        XCTAssertEqual(result.y, 0.39149871, accuracy: 2e-6)
        XCTAssertEqual(result.z, 0.19110000, accuracy: 2e-6)
        XCTAssertEqual(result.w, 0.5275, accuracy: 1e-6)
    }

    func testCameraGradeHueSaturationFactorMixesOriginalAndChangedColor() throws {
        let grade = RangeSourceCameraSkyColorGrade(
            hue: 0.0, saturation: 1.0, value: 1.0, fac: 0.5,
            gamma: 1.0, tintFactor: 0.0,
            tintRGBA: SIMD4(repeating: 0), backgroundStrength: 1.0,
            sourceProvenance: "fixture")
        let result = try grade.applying(to: SIMD4<Float>(1, 0, 0, 0.25))
        // Hue offset +0.5 turns red into cyan; Fac=.5 interpolates the
        // original red and changed cyan, while alpha remains unchanged.
        XCTAssertEqual(result.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(result.y, 0.5, accuracy: 1e-6)
        XCTAssertEqual(result.z, 0.5, accuracy: 1e-6)
        XCTAssertEqual(result.w, 0.25, accuracy: 0)
    }

    func testCameraGradeClampsOnlyHueSaturationAndPreservesHDRNegativeAndAlpha() throws {
        let grade = RangeSourceCameraSkyColorGrade(
            hue: 0.0, saturation: 9.0, value: 1.0, fac: 0.0,
            gamma: 1.0, tintFactor: 0.0,
            tintRGBA: SIMD4(0, 0, 0, 1), backgroundStrength: 1.0,
            sourceProvenance: "fixture")
        let result = try grade.applying(to: SIMD4<Float>(-0.25, 2.0, 0.5, -0.2))
        XCTAssertEqual(result.w, -0.2, accuracy: 0)
        XCTAssertTrue(result.x.isFinite && result.y.isFinite && result.z.isFinite)
        XCTAssertLessThan(result.x, 0)
        XCTAssertGreaterThan(result.y, 1)
        XCTAssertGreaterThan(result.z, 0)

        let saturationClamped = RangeSourceCameraSkyColorGrade(
            hue: 0.0, saturation: 9.0, value: 1.0, fac: 1.0,
            gamma: 1.0, tintFactor: 0.0,
            tintRGBA: SIMD4(0, 0, 0, 1), backgroundStrength: 1.0,
            sourceProvenance: "fixture")
        let clampedResult = try saturationClamped.applying(to: SIMD4<Float>(-0.25, 2.0, 0.5, 1))
        XCTAssertEqual(clampedResult.x, 2, accuracy: 1e-6)
        XCTAssertEqual(clampedResult.y, 0, accuracy: 1e-6)
        XCTAssertEqual(clampedResult.z, 1.3333334, accuracy: 1e-6)

        let noTint = RangeSourceCameraSkyColorGrade(
            hue: 0.0, saturation: 1.0, value: 1.0, fac: 0.0,
            gamma: 1.0, tintFactor: 0.0,
            tintRGBA: SIMD4(repeating: 100), backgroundStrength: 2.0,
            sourceProvenance: "fixture")
        XCTAssertEqual(try noTint.applying(to: SIMD4<Float>(2, -3, 4, 0.25)),
                       SIMD4<Float>(4, -6, 8, 0.25))
    }

    func testCameraGradeSupportsGammaCompatiblePowForNonPositiveChannels() throws {
        let grade = RangeSourceCameraSkyColorGrade(
            hue: 0.0, saturation: 1.0, value: 1.0, fac: 0.0,
            gamma: 3.0, tintFactor: 0.0,
            tintRGBA: SIMD4(repeating: 0), backgroundStrength: 1.0,
            sourceProvenance: "fixture")
        let result = try grade.applying(to: SIMD4<Float>(-2, 0, 2, 0.6))
        XCTAssertEqual(result.x, -2, accuracy: 0)
        XCTAssertEqual(result.y, 0, accuracy: 0)
        XCTAssertEqual(result.z, 8, accuracy: 1e-5)
        XCTAssertEqual(result.w, 0.6, accuracy: 0)
    }

    func testCameraGradeRejectsNonFiniteAndOutOfDomainParameters() {
        let invalids = [
            RangeSourceCameraSkyColorGrade(hue: .nan, saturation: 1, value: 1, fac: 1,
                                           gamma: 1, tintFactor: 0, tintRGBA: .zero,
                                           backgroundStrength: 1, sourceProvenance: "fixture"),
            RangeSourceCameraSkyColorGrade(hue: 0, saturation: 1, value: 1, fac: 1.1,
                                           gamma: 1, tintFactor: 0, tintRGBA: .zero,
                                           backgroundStrength: 1, sourceProvenance: "fixture"),
            RangeSourceCameraSkyColorGrade(hue: 0, saturation: 1, value: 1, fac: 1,
                                           gamma: 0, tintFactor: 0, tintRGBA: .zero,
                                           backgroundStrength: 1, sourceProvenance: "fixture"),
            RangeSourceCameraSkyColorGrade(hue: 0, saturation: 1, value: 1, fac: 1,
                                           gamma: 1, tintFactor: 0, tintRGBA: .zero,
                                           backgroundStrength: -1, sourceProvenance: "fixture"),
        ]
        for invalid in invalids {
            XCTAssertThrowsError(try invalid.validate())
        }
    }

    func testGradeUsesNewSchemaAndChangesOnlyV2Fingerprint() throws {
        let legacy = program()
        XCTAssertEqual(legacy.schemaID, RangeBakedSourceCameraSkyProgram.expectedSchemaID)
        XCTAssertNil(legacy.colorGrade)
        let legacyDecoded = try JSONDecoder().decode(
            RangeBakedSourceCameraSkyProgram.self,
            from: JSONEncoder().encode(legacy))
        XCTAssertEqual(legacyDecoded, legacy)
        let legacyObject = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(legacy)) as? [String: Any])
        XCTAssertNil(legacyObject["colorGrade"])

        let graded = program(colorGrade: .sourceKloppenheim03)
        XCTAssertEqual(graded.schemaID, RangeBakedSourceCameraSkyProgram.expectedGradeSchemaID)
        XCTAssertNotEqual(try graded.fingerprint(), try legacy.fingerprint())
        let gradedDecoded = try JSONDecoder().decode(
            RangeBakedSourceCameraSkyProgram.self,
            from: JSONEncoder().encode(graded))
        XCTAssertEqual(gradedDecoded, graded)

        let invalidV1 = program(colorGrade: .sourceKloppenheim03,
                                schemaID: RangeBakedSourceCameraSkyProgram.expectedSchemaID)
        XCTAssertThrowsError(try invalidV1.validate())
    }

    func testCubeSamplesBilinearlyBeforeApplyingNonlinearGrade() throws {
        let grade = RangeSourceCameraSkyColorGrade(
            hue: 0.0, saturation: 1.0, value: 1.0, fac: 0.0,
            gamma: 2.0, tintFactor: 0.0,
            tintRGBA: SIMD4(repeating: 0), backgroundStrength: 1.0,
            sourceProvenance: "fixture")
        let p = program(width: 4, height: 2, a: identity, q: identity, colorGrade: grade)
        let pixels: [SIMD4<Float>] = [
            SIMD4(0, 0, 0, 1), SIMD4(1, 0, 0, 1), SIMD4(0, 0, 0, 1), SIMD4(1, 0, 0, 1),
            SIMD4(0, 1, 1, 1), SIMD4(1, 1, 1, 1), SIMD4(0, 1, 1, 1), SIMD4(1, 1, 1, 1),
        ]
        let image = try RangeSourceCameraSkyRGBAImage(width: 4, height: 2,
                                                      rgba: pixels.flatMap { [$0.x, $0.y, $0.z, $0.w] })
        let raw = try image.sample(direction: Vector3D(0, 1, 0),
                                   program: program(width: 4, height: 2, a: identity, q: identity))
        XCTAssertEqual(raw, SIMD4<Float>(0.5, 0.5, 0.5, 1))
        let result = try image.sample(direction: Vector3D(0, 1, 0), program: p)
        // At +Y the source lookup is exactly the four-pixel midpoint. The
        // expected result is gamma applied after the bilinear average.
        XCTAssertEqual(result.x, 0.25, accuracy: 1e-5)
        XCTAssertEqual(result.y, 0.25, accuracy: 1e-5)
        XCTAssertEqual(result.z, 0.25, accuracy: 1e-5)
        XCTAssertEqual(result.w, 1, accuracy: 0)
    }

    private var identity: [Double] { [1, 0, 0, 0, 1, 0, 0, 0, 1] }

    func testProgramValidatesIndependentResourceAndMatrixPins() throws {
        let p = program()
        XCTAssertNoThrow(try p.validate(expectedResourceID: skyID,
                                        expectedResourceSHA256: skySHA))
        XCTAssertThrowsError(try p.validate(expectedResourceID: "source.environment",
                                            expectedResourceSHA256: skySHA))
        XCTAssertThrowsError(try p.validate(expectedResourceID: skyID,
                                            expectedResourceSHA256: String(repeating: "0", count: 64)))
        var invalid = p
        invalid = RangeBakedSourceCameraSkyProgram(
            cameraSkyResourceID: p.cameraSkyResourceID,
            cameraSkyResourceSHA256: p.cameraSkyResourceSHA256,
            width: p.width, height: p.height,
            cameraToSourceAColumnMajor: [Double](repeating: 0, count: 9),
            sourceToNativeQColumnMajor: p.sourceToNativeQColumnMajor,
            provenance: p.provenance)
        XCTAssertThrowsError(try invalid.validate())
    }

    func testActualManifestLightingRejectsCameraSkyAliasOfEnvironmentResource() throws {
        let p = program()
        let lighting = RangeBakedLightingContract(
            environmentResourceID: skyID,
            cameraSkyResourceID: skyID,
            sourceCameraSkyProgram: p)
        let decoded = try JSONDecoder().decode(
            RangeBakedLightingContract.self,
            from: JSONEncoder().encode(lighting))
        let resource = RangeBakedResource(
            id: skyID,
            kind: .environment,
            path: "lighting/source.sky.processed.exr",
            sha256: skySHA,
            residencyGroup: "lighting",
            estimatedDecodedBytes: 1)
        XCTAssertThrowsError(try decoded.validateSourceCameraSkyProgram(resource: resource))
    }

    func testCameraSkyPresentationTransitionRestoresOwnedBackgroundState() {
        XCTAssertEqual(
            RangeSourceCameraSkyPresentationTransition.action(
                currentSignature: nil, incomingSignature: nil),
            .unchanged)
        XCTAssertEqual(
            RangeSourceCameraSkyPresentationTransition.action(
                currentSignature: nil, incomingSignature: "sky:v1"),
            .install(signature: "sky:v1"))
        XCTAssertEqual(
            RangeSourceCameraSkyPresentationTransition.action(
                currentSignature: "sky:v1", incomingSignature: "sky:v2"),
            .replace(signature: "sky:v2"))
        XCTAssertEqual(
            RangeSourceCameraSkyPresentationTransition.action(
                currentSignature: "sky:v2", incomingSignature: nil),
            .restore)
    }

    func testMalformedIntMaxDimensionsFailBeforeRatioArithmetic() {
        let hostile = program(width: Int.max, height: Int.max)
        XCTAssertThrowsError(try hostile.validate())
    }

    func testCurrentBasisCardinalsAndGenericNonCommutingRoundTrip() throws {
        let p = program()
        XCTAssertEqual(try p.processedDirection(fromNativeDirection: Vector3D(1, 0, 0)), Vector3D(0, 0, -1))
        XCTAssertEqual(try p.processedDirection(fromNativeDirection: Vector3D(0, 1, 0)), Vector3D(-1, 0, 0))
        XCTAssertEqual(try p.processedDirection(fromNativeDirection: Vector3D(0, 0, 1)), Vector3D(0, 1, 0))

        // A and Q are intentionally distinct here. This catches a future
        // implementation that collapses the named source frames because the
        // currently authenticated producer happens to use equal matrices.
        let genericA = [0, 1, 0, 0, 0, -1, -1, 0, 0].map(Double.init)
        let genericQ = [1, 0, 0, 0, 0, -1, 0, 1, 0].map(Double.init)
        let generic = program(a: genericA, q: genericQ)
        let native = Vector3D(0.31, -0.77, 0.54)
        let processed = try generic.processedDirection(fromNativeDirection: native)
        let roundTrip = try generic.nativeDirection(fromProcessedDirection: processed)
        XCTAssertEqual(roundTrip.x, native.normalized()!.x, accuracy: 1e-12)
        XCTAssertEqual(roundTrip.y, native.normalized()!.y, accuracy: 1e-12)
        XCTAssertEqual(roundTrip.z, native.normalized()!.z, accuracy: 1e-12)
    }

    func testEquirectangularSeamPolesAndPixelCenterBilinearSampling() throws {
        let p = program()
        var rgba = [Float](repeating: 0, count: 8 * 4 * 4)
        for y in 0..<4 {
            for x in 0..<8 {
                let offset = (y * 8 + x) * 4
                rgba[offset] = Float(x)
                rgba[offset + 1] = Float(y)
                rgba[offset + 2] = Float(x + y)
                rgba[offset + 3] = 1
            }
        }
        let image = try RangeSourceCameraSkyRGBAImage(width: 8, height: 4, rgba: rgba)
        // +X maps to p=(0,0,-1): v=0 and u=.5. With the authenticated
        // file-row formula y=(1-v)*H-.5 this is the last (bottom) row.
        let center = try image.sample(direction: Vector3D(1, 0, 0), program: p)
        XCTAssertEqual(center.x, 3.5, accuracy: 1e-5)
        XCTAssertEqual(center.y, 3, accuracy: 1e-5)
        // Directions straddling the U seam must wrap rather than clamp.
        let seam = try image.sample(direction: Vector3D(0, -1, 0), program: p)
        XCTAssertEqual(seam.w, 1, accuracy: 1e-5)
        XCTAssertGreaterThan(seam.x, 0)
        // -X maps through the two named bases to p=(0,0,+1), the north
        // pole; V clamps to the top row.
        let pole = try image.sample(direction: Vector3D(-1, 0, 0), program: p)
        XCTAssertEqual(pole.y, 0, accuracy: 1e-5)
    }

    func testNilGradeCubeFacesPreserveLegacyOutputResolutionAndFaceOrder() throws {
        let p = program()
        let rgba = [Float](repeating: 1, count: 8 * 4 * 4)
        let image = try RangeSourceCameraSkyRGBAImage(width: 8, height: 4, rgba: rgba)
        let faces = try RangeSourceCameraSkyCubeFactory.makeCubeFaces(from: image, program: p)
        let explicitLegacy = program(schemaID: RangeBakedSourceCameraSkyProgram.expectedSchemaID)
        let legacyFaces = try RangeSourceCameraSkyCubeFactory.makeCubeFaces(from: image,
                                                                             program: explicitLegacy)
        XCTAssertEqual(faces, legacyFaces)
        XCTAssertEqual(faces.count, 6)
        XCTAssertTrue(faces.allSatisfy { $0.width == 4 && $0.height == 4 })
        XCTAssertTrue(faces.allSatisfy { $0.rgba.allSatisfy { $0 == 1 } })
    }

    func testCubeResampleHonorsCancellationBeforeWork() async throws {
        let p = program()
        let image = try RangeSourceCameraSkyRGBAImage(
            width: 8, height: 4,
            rgba: [Float](repeating: 1, count: 8 * 4 * 4))
        let worker = Task {
            try RangeSourceCameraSkyCubeFactory.makeCubeFaces(from: image, program: p)
        }
        worker.cancel()
        do {
            _ = try await worker.value
            XCTFail("cancelled cube resample unexpectedly completed")
        } catch is CancellationError {
            // The production loader cancels this same worker handle when its
            // parent task is cancelled; the worker checks at each row.
        }
    }

#if canImport(CoreGraphics)
    func testCubeProviderConversionHonorsCancellationBeforeProviderCreation() async throws {
        let p = program()
        let image = try RangeSourceCameraSkyRGBAImage(
            width: 8, height: 4,
            rgba: [Float](repeating: 1, count: 8 * 4 * 4))
        let faces = try RangeSourceCameraSkyCubeFactory.makeCubeFaces(from: image, program: p)
        let worker = Task {
            try RangeSourceCameraSkyCubeFactory.makeCGImages(from: faces)
        }
        worker.cancel()
        do {
            _ = try await worker.value
            XCTFail("cancelled provider conversion unexpectedly completed")
        } catch is CancellationError {
            // The loader cancels this worker before provider allocation when
            // its parent task is cancelled.
        }
    }
#endif

    func testCubeFaceCentersUseDeclaredRightHandedAxes() {
        let centers = (0..<6).map {
            RangeSourceCameraSkyCubeFactory.cubeDirection(face: $0, x: 0, y: 0)
        }
        XCTAssertEqual(centers, [
            Vector3D(1, 0, 0), Vector3D(-1, 0, 0),
            Vector3D(0, 1, 0), Vector3D(0, -1, 0),
            Vector3D(0, 0, 1), Vector3D(0, 0, -1)
        ])
    }

    func testCubeMemoryEstimateIncludesProviderCopies() throws {
        let estimate = try RangeSourceCameraSkyCubeFactory.memoryEstimate(faceSize: 4)
        XCTAssertEqual(estimate.sourceBytes, 8 * 4 * 4 * MemoryLayout<Float>.size)
        XCTAssertEqual(estimate.faceFloatBytes, 6 * 4 * 4 * 4 * MemoryLayout<Float>.size)
        XCTAssertEqual(estimate.providerBytes, estimate.faceFloatBytes)
        XCTAssertEqual(estimate.cpuTransientBytes,
                       estimate.sourceBytes + estimate.faceFloatBytes + estimate.providerBytes)
        XCTAssertGreaterThanOrEqual(estimate.minimumGeneratedBytes, estimate.gpuInputBytes)
        XCTAssertThrowsError(try RangeSourceCameraSkyCubeFactory.memoryEstimate(faceSize: 8192))
    }

    func testCanonicalRoundTripAndLegacyFingerprintRemainDistinct() throws {
        let p = program()
        let lighting = RangeBakedLightingContract(environmentResourceID: "source.environment",
                                                   cameraSkyResourceID: skyID,
                                                   sourceCameraSkyProgram: p)
        let decoded = try JSONDecoder().decode(RangeBakedLightingContract.self,
                                                from: JSONEncoder().encode(lighting))
        XCTAssertEqual(decoded.sourceCameraSkyProgram, p)
        let resource = RangeBakedResource(id: "source.environment", kind: .environment,
                                           path: "lighting/source.environment.exr",
                                           sha256: "05539bc75f0a3c53403e393174b42a299e38345fdcc2a07cd6328699a511d7c0",
                                           residencyGroup: "lighting", estimatedDecodedBytes: 16)
        let legacy = RangeRoleScopedShadowSelection.lightingFingerprint(
            RangeBakedLightingContract(environmentResourceID: resource.id), environment: resource)
        XCTAssertEqual(legacy, "environment=source.environment:catalog=05539bc75f0a3c53403e393174b42a299e38345fdcc2a07cd6328699a511d7c0:rotation=0.0,0.0,0.0:intensity=0.0:exposure=0.0:sunDirection=0.0,-1.0,0.0:sunColor=1.0,1.0,1.0:sunIntensity=0.0:twin=none")
        XCTAssertNotEqual(legacy, RangeRoleScopedShadowSelection.lightingFingerprint(lighting, environment: resource))
    }

    func testTypedCameraSkyCannotSilentlyDecodeWithoutCanonicalLightingFields() throws {
        let p = program()
        let lighting = RangeBakedLightingContract(environmentResourceID: "source.environment",
                                                   cameraSkyResourceID: skyID,
                                                   sourceCameraSkyProgram: p)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(lighting)) as? [String: Any])
        object.removeValue(forKey: "environmentResourceID")
        object.removeValue(forKey: "rotationEulerRadians")
        object.removeValue(forKey: "intensityExponent")
        object.removeValue(forKey: "exposure")
        let data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(RangeBakedLightingContract.self, from: data))
    }

    func testPresentationIdentityPreservesLegacyAndTracksProgramChanges() throws {
        let legacy = try RangeSourceCameraSkyPresentationIdentity.signature(
            resourceID: skyID, resourceSHA256: skySHA, program: nil)
        XCTAssertEqual(legacy, "\(skyID):\(skySHA)")
        let first = try RangeSourceCameraSkyPresentationIdentity.signature(
            resourceID: skyID, resourceSHA256: skySHA, program: program())
        let changedProgram = program()
        let changed = try RangeSourceCameraSkyPresentationIdentity.signature(
            resourceID: skyID, resourceSHA256: skySHA,
            program: RangeBakedSourceCameraSkyProgram(
                cameraSkyResourceID: changedProgram.cameraSkyResourceID,
                cameraSkyResourceSHA256: changedProgram.cameraSkyResourceSHA256,
                width: changedProgram.width, height: changedProgram.height,
                cameraToSourceAColumnMajor: changedProgram.cameraToSourceAColumnMajor,
                sourceToNativeQColumnMajor: changedProgram.sourceToNativeQColumnMajor,
                provenance: "changed-program-recipe"))
        XCTAssertNotEqual(first, legacy)
        XCTAssertNotEqual(changed, first)
        XCTAssertThrowsError(try RangeSourceCameraSkyPresentationIdentity.signature(
            resourceID: "other.sky", resourceSHA256: skySHA, program: program()))
    }

#if canImport(CoreGraphics)
    func testCGImageCanonicalizationUsesTopOriginRows() throws {
        let width = 4, height = 2
        var rgba = [Float](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                rgba[offset] = Float(y * 10 + x)
                rgba[offset + 3] = 1
            }
        }
        var data = Data()
        rgba.withUnsafeBytes { data.append(contentsOf: $0) }
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let image = try XCTUnwrap(CGImage(width: width, height: height,
                                          bitsPerComponent: 32, bitsPerPixel: 128,
                                          bytesPerRow: width * 16, space: colorSpace,
                                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
                                              .union(.floatComponents).union(.byteOrder32Little),
                                          provider: provider, decode: nil,
                                          shouldInterpolate: false, intent: .defaultIntent))
        let canonical = try RangeSourceCameraSkyCubeFactory.makeSourceImage(from: image)
        XCTAssertEqual(canonical.rgba[0], 0, accuracy: 1e-6)
        XCTAssertEqual(canonical.rgba[(height - 1) * width * 4], 10, accuracy: 1e-6)
    }
#endif
}
