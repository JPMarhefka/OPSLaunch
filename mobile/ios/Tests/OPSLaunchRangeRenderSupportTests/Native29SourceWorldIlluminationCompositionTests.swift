import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29SourceWorldIlluminationCompositionTests: XCTestCase {
    private let environmentID = RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceID
    private let environmentSHA = RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceSHA256

    private func manifest(lighting: RangeBakedLightingContract? = nil) -> RangeBakedAssetManifest {
        let environment = RangeBakedResource(
            id: environmentID,
            kind: .environment,
            path: "lighting/source.environment.exr",
            sha256: environmentSHA,
            residencyGroup: "lighting",
            estimatedDecodedBytes: 16,
            width: 2,
            height: 1)
        return RangeBakedAssetManifest(
            sceneID: "fixture-world",
            source: RangeBakedSourceReceipt(
                blendSHA256: Native29RangeSourceContext.geometrySourceSHA256,
                assetFileCount: 1,
                assetTotalBytes: 1),
            visualCoordinateSystem: "realityKitYUp",
            metersPerUnit: 1,
            axisTransformApplied: true,
            resources: [environment],
            materials: [],
            prototypes: [],
            cells: [],
            profiles: [],
            cameraPresets: [],
            anchorsOPS: [],
            physicsScenePath: "physics.json",
            lighting: lighting ?? RangeBakedLightingContract(
                environmentResourceID: environmentID,
                rotationEulerRadians: Vector3D(0.1, 0.2, 0.3),
                intensityExponent: 0.25,
                exposure: 1,
                sunDirectionRealityKit: Vector3D(0, -1, 0),
                sunColorLinear: Vector3D(0.8, 0.9, 1),
                sunIntensity: 2.799999952316284))
    }

    private func context(for manifest: RangeBakedAssetManifest,
                         sourceManifestSHA256: String = Native29RangeSourceContext.visualManifestSHA256,
                         permitManifestSHA256: String = Native29RangeSourceContext.visualManifestSHA256,
                         permitSourceMasterSHA256: String = Native29RangeSourceContext.geometrySourceSHA256,
                         environmentSHA256: String = RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceSHA256) -> Native29DiagnosticContext {
        let source = Native29RangeSourceContext(
            rootPath: "fixture://world",
            visualManifest: manifest,
            sceneManifest: .privateCourseDrivingRange,
            visualManifestSHA256: sourceManifestSHA256,
            physicsSHA256: Native29RangeSourceContext.physicsSHA256)
        let permit = Native29DiagnosticPermit(
            pendingSparseRowIDs: [],
            sourceMasterSHA256: permitSourceMasterSHA256,
            defaultManifestSHA256: permitManifestSHA256,
            physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            runtimeResourceIDs: [environmentID])
        return Native29DiagnosticContext(
            source: source,
            permit: permit,
            runtimeResourceCount: 1,
            runtimeResourceBytes: 16,
            diagnosticContractByteCount: 1,
            diagnosticContractSHA256: String(repeating: "a", count: 64))
    }

    func testAuthenticatedDiagnosticCompositionUsesSourceFloat32RadianceOnce() throws {
        let original = manifest()
        let result = try Native29SourceWorldIlluminationComposition.applying(
            to: original,
            context: context(for: original))
        let lighting = try XCTUnwrap(result.lighting)
        let program = try XCTUnwrap(lighting.sourceWorldIlluminationProgram)
        let radiance = try program.finalRadianceFloat32()

        XCTAssertEqual(radiance.x.bitPattern, 0x3d923a2a)
        XCTAssertEqual(radiance.y.bitPattern, 0x3df0d844)
        XCTAssertEqual(radiance.z.bitPattern, 0x3e2c0831)
        XCTAssertEqual(lighting.exposure, 1)
        XCTAssertEqual(lighting.intensityExponent, 0.25)
        XCTAssertEqual(lighting.sunIntensity, 1912.399967432022, accuracy: 0.0000001)
        XCTAssertEqual(result.sceneID, original.sceneID)
        XCTAssertEqual(result.resources, original.resources)
        XCTAssertEqual(result.prototypes, original.prototypes)
        XCTAssertEqual(result.cells, original.cells)
    }

    func testNilContextPreservesLegacyManifestAndFingerprintExactly() throws {
        let original = manifest()
        let result = try Native29SourceWorldIlluminationComposition.applying(to: original, context: nil)
        XCTAssertEqual(result, original)
        XCTAssertEqual(
            try RangeRoleScopedShadowSelection.lightingFingerprint(
                original.lighting!,
                environment: original.resources[0]),
            try RangeRoleScopedShadowSelection.lightingFingerprint(
                result.lighting!,
                environment: result.resources[0]))
        XCTAssertNil(result.lighting?.sourceWorldIlluminationProgram)
    }

    func testSourceSunConversionUsesPinnedConventionAndRejectsInvalidValues() {
        XCTAssertEqual(
            Native29SourceWorldIlluminationComposition.nativeSunLux(fromNormalizedEnergy: 2.799999952316284)!,
            1912.399967432022,
            accuracy: 0.0000001)
        XCTAssertEqual(Native29SourceWorldIlluminationComposition.nativeSunLux(fromNormalizedEnergy: 0), 0)
        XCTAssertNil(Native29SourceWorldIlluminationComposition.nativeSunLux(fromNormalizedEnergy: -.leastNormalMagnitude))
        XCTAssertNil(Native29SourceWorldIlluminationComposition.nativeSunLux(fromNormalizedEnergy: .infinity))
        XCTAssertNil(Native29SourceWorldIlluminationComposition.nativeSunLux(fromNormalizedEnergy: .nan))
    }

    func testCompositionAlwaysDerivesSunFromOriginalSourceNotEffectiveManifest() throws {
        let original = manifest()
        let effective = RangeBakedAssetManifest(
            schemaVersion: original.schemaVersion,
            sceneID: original.sceneID,
            source: original.source,
            nativeToOPSCalibration: original.nativeToOPSCalibration,
            visualCoordinateSystem: original.visualCoordinateSystem,
            metersPerUnit: original.metersPerUnit,
            axisTransformApplied: original.axisTransformApplied,
            resources: original.resources,
            materials: original.materials,
            prototypes: original.prototypes,
            cells: original.cells,
            globalCellIDs: original.globalCellIDs,
            profiles: original.profiles,
            cameraPresets: original.cameraPresets,
            anchorsOPS: original.anchorsOPS,
            physicsScenePath: original.physicsScenePath,
            attribution: original.attribution,
            lighting: RangeBakedLightingContract(
                environmentResourceID: environmentID,
                rotationEulerRadians: Vector3D(0.1, 0.2, 0.3),
                intensityExponent: 0.25,
                exposure: 1,
                sunDirectionRealityKit: Vector3D(0, -1, 0),
                sunColorLinear: Vector3D(0.8, 0.9, 1),
                sunIntensity: 1912.399967432022),
            roleScopedShadowSelection: original.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: original.wholeCandidateReconciliationV28)
        let result = try Native29SourceWorldIlluminationComposition.applying(
            to: effective,
            context: context(for: original))
        XCTAssertEqual(try XCTUnwrap(result.lighting).sunIntensity,
                       1912.399967432022,
                       accuracy: 0.0000001)
    }

    func testCompositionIsIdempotentAndRejectsConflictingTypedProgram() throws {
        let original = manifest()
        let once = try Native29SourceWorldIlluminationComposition.applying(
            to: original,
            context: context(for: original))
        let twice = try Native29SourceWorldIlluminationComposition.applying(
            to: once,
            context: context(for: original))
        XCTAssertEqual(twice, once)

        let conflicting = RangeBakedSourceWorldIlluminationProgram(
            schemaID: RangeBakedSourceWorldIlluminationProgram.expectedSchemaID,
            sourceBuildID: RangeBakedSourceWorldIlluminationProgram.expectedSourceBuildID,
            sourceBuildSHA256: RangeBakedSourceWorldIlluminationProgram.expectedSourceBuildSHA256,
            lightPathShaderSHA256: RangeBakedSourceWorldIlluminationProgram.expectedLightPathShaderSHA256,
            eeveeViewSHA256: RangeBakedSourceWorldIlluminationProgram.expectedEEVEEViewSHA256,
            surfaceShaderSHA256: RangeBakedSourceWorldIlluminationProgram.expectedSurfaceShaderSHA256,
            worldMixNodeID: RangeBakedSourceWorldIlluminationProgram.expectedWorldMixNodeID,
            lightPathSelector: RangeBakedSourceWorldIlluminationProgram.expectedLightPathSelector,
            isCameraRayValue: 0,
            constantSocketIndex: 1,
            constantSocketName: RangeBakedSourceWorldIlluminationProgram.expectedConstantSocketName,
            linearRGBRec709: RangeBakedSourceWorldIlluminationProgram.expectedLinearRGBRec709,
            strength: 0.5,
            environmentResourceID: environmentID,
            environmentResourceSHA256: environmentSHA,
            arithmetic: RangeBakedSourceWorldIlluminationProgram.expectedArithmetic)
        let conflictingManifest = manifest(lighting: RangeBakedLightingContract(
            environmentResourceID: environmentID,
            exposure: 1,
            sourceWorldIlluminationProgram: conflicting))
        XCTAssertThrowsError(try Native29SourceWorldIlluminationComposition.applying(
            to: conflictingManifest,
            context: context(for: conflictingManifest)))
    }

    func testBadSourcePermitAndEnvironmentPinsFailClosed() {
        let original = manifest()
        XCTAssertThrowsError(try Native29SourceWorldIlluminationComposition.applying(
            to: original,
            context: context(for: original, sourceManifestSHA256: "wrong-source")))
        XCTAssertThrowsError(try Native29SourceWorldIlluminationComposition.applying(
            to: original,
            context: context(for: original, permitManifestSHA256: "wrong-permit")))
        XCTAssertThrowsError(try Native29SourceWorldIlluminationComposition.applying(
            to: original,
            context: context(for: original, permitSourceMasterSHA256: "wrong-master")))

        var mixedScene = original
        mixedScene = RangeBakedAssetManifest(
            schemaVersion: mixedScene.schemaVersion,
            sceneID: "mixed-scene",
            source: mixedScene.source,
            nativeToOPSCalibration: mixedScene.nativeToOPSCalibration,
            visualCoordinateSystem: mixedScene.visualCoordinateSystem,
            metersPerUnit: mixedScene.metersPerUnit,
            axisTransformApplied: mixedScene.axisTransformApplied,
            resources: mixedScene.resources,
            materials: mixedScene.materials,
            prototypes: mixedScene.prototypes,
            cells: mixedScene.cells,
            globalCellIDs: mixedScene.globalCellIDs,
            profiles: mixedScene.profiles,
            cameraPresets: mixedScene.cameraPresets,
            anchorsOPS: mixedScene.anchorsOPS,
            physicsScenePath: mixedScene.physicsScenePath,
            attribution: mixedScene.attribution,
            lighting: mixedScene.lighting,
            roleScopedShadowSelection: mixedScene.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: mixedScene.wholeCandidateReconciliationV28)
        XCTAssertThrowsError(try Native29SourceWorldIlluminationComposition.applying(
            to: mixedScene,
            context: context(for: original)))

        let wrongEnvironment = RangeBakedAssetManifest(
            sceneID: original.sceneID,
            source: original.source,
            visualCoordinateSystem: original.visualCoordinateSystem,
            metersPerUnit: original.metersPerUnit,
            axisTransformApplied: original.axisTransformApplied,
            resources: [RangeBakedResource(
                id: environmentID,
                kind: .environment,
                path: "lighting/source.environment.exr",
                sha256: String(repeating: "0", count: 64),
                residencyGroup: "lighting",
                estimatedDecodedBytes: 16,
                width: 2,
                height: 1)],
            materials: original.materials,
            prototypes: original.prototypes,
            cells: original.cells,
            globalCellIDs: original.globalCellIDs,
            profiles: original.profiles,
            cameraPresets: original.cameraPresets,
            anchorsOPS: original.anchorsOPS,
            physicsScenePath: original.physicsScenePath,
            attribution: original.attribution,
            lighting: original.lighting,
            roleScopedShadowSelection: original.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: original.wholeCandidateReconciliationV28)
        XCTAssertThrowsError(try Native29SourceWorldIlluminationComposition.applying(
            to: wrongEnvironment,
            context: context(for: wrongEnvironment)))
    }

    func testTypedProgramChangesEffectiveLightingIdentityWithoutChangingLegacyIdentity() throws {
        let original = manifest()
        let composed = try Native29SourceWorldIlluminationComposition.applying(
            to: original,
            context: context(for: original))
        let legacyFingerprint = try RangeRoleScopedShadowSelection.lightingFingerprint(
            original.lighting!, environment: original.resources[0])
        let composedFingerprint = try RangeRoleScopedShadowSelection.lightingFingerprint(
            composed.lighting!, environment: composed.resources[0])
        XCTAssertNotEqual(composedFingerprint, legacyFingerprint)
        XCTAssertTrue(composedFingerprint.contains("sourceWorld="))
    }
}
