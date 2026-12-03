import Foundation
import OPSLaunchCore

/// The one authenticated diagnostic composition that selects the authored
/// non-camera World branch.  The source manifest and permit have already
/// passed their full validation before this policy is called; this boundary
/// repeats only the small identity/provenance checks needed to prevent a
/// derived camera manifest or an untyped candidate from gaining authority.
public enum Native29SourceWorldIlluminationComposition {
    public enum Error: Swift.Error, Equatable, Sendable {
        case sourceIdentityMismatch
        case permitIdentityMismatch
        case environmentMissing
        case environmentIdentityMismatch
        case sourceLightingMissing
        case invalidSourceSunIntensity
        case conflictingProgram
    }

    /// Blender's normalized SPEC Sun exporter expresses authored energy in
    /// watts and converts it to glTF lux with the pinned industry convention.
    /// Keep this conversion at the authenticated diagnostic bridge only;
    /// generic manifests retain their authored lighting bytes.
    public static let blenderSpecSunWattsToLumens: Double = 683

    public static func nativeSunLux(fromNormalizedEnergy energy: Double) -> Double? {
        guard energy.isFinite, energy >= 0 else { return nil }
        let lux = energy * blenderSpecSunWattsToLumens
        guard lux.isFinite, lux >= 0 else { return nil }
        return lux
    }

    public static func applying(to manifest: RangeBakedAssetManifest,
                                context: Native29DiagnosticContext?) throws -> RangeBakedAssetManifest {
        guard let context else { return manifest }

        let source = context.source
        guard source.visualManifestSHA256.caseInsensitiveCompare(Native29RangeSourceContext.visualManifestSHA256) == .orderedSame,
              source.physicsSHA256.caseInsensitiveCompare(Native29RangeSourceContext.physicsSHA256) == .orderedSame,
              source.visualManifest.source.blendSHA256.caseInsensitiveCompare(Native29RangeSourceContext.geometrySourceSHA256) == .orderedSame else {
            throw Error.sourceIdentityMismatch
        }
        guard context.permit.defaultManifestSHA256.caseInsensitiveCompare(Native29RangeSourceContext.visualManifestSHA256) == .orderedSame,
              context.permit.physicsSHA256.caseInsensitiveCompare(Native29RangeSourceContext.physicsSHA256) == .orderedSame,
              context.permit.sourceMasterSHA256.caseInsensitiveCompare(Native29RangeSourceContext.geometrySourceSHA256) == .orderedSame,
              context.permit.diagnosticOnly,
              context.permit.productionAdmission == "BLOCKED",
              !context.permit.appAdmissionBypass else {
            throw Error.permitIdentityMismatch
        }
        guard manifest.source.blendSHA256.caseInsensitiveCompare(source.visualManifest.source.blendSHA256) == .orderedSame else {
            throw Error.sourceIdentityMismatch
        }
        guard manifest.sceneID == source.visualManifest.sceneID else {
            throw Error.sourceIdentityMismatch
        }

        let sourceEnvironment = source.visualManifest.resources.first {
            $0.id == RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceID
        }
        let effectiveEnvironment = manifest.resources.first {
            $0.id == RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceID
        }
        guard let sourceEnvironment, let effectiveEnvironment,
              sourceEnvironment.kind == .environment,
              effectiveEnvironment.kind == .environment,
              sourceEnvironment.sha256.caseInsensitiveCompare(RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceSHA256) == .orderedSame,
              effectiveEnvironment.sha256.caseInsensitiveCompare(RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceSHA256) == .orderedSame else {
            throw Error.environmentMissing
        }
        guard let lighting = manifest.lighting,
              lighting.environmentResourceID == RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceID else {
            throw Error.environmentIdentityMismatch
        }
        guard let sourceLighting = source.visualManifest.lighting else {
            throw Error.sourceLightingMissing
        }
        guard let sourceSunLux = nativeSunLux(fromNormalizedEnergy: sourceLighting.sunIntensity) else {
            throw Error.invalidSourceSunIntensity
        }

        let program = try authenticatedProgram()
        if let existing = lighting.sourceWorldIlluminationProgram {
            guard existing == program else { throw Error.conflictingProgram }
            try existing.validate(expectedEnvironmentResourceSHA256: effectiveEnvironment.sha256)
        }

        let composedLighting = RangeBakedLightingContract(
            environmentResourceID: lighting.environmentResourceID,
            cameraSkyResourceID: lighting.cameraSkyResourceID,
            rotationEulerRadians: lighting.rotationEulerRadians,
            intensityExponent: lighting.intensityExponent,
            exposure: lighting.exposure,
            sunDirectionRealityKit: lighting.sunDirectionRealityKit,
            sunColorLinear: lighting.sunColorLinear,
            sunIntensity: sourceSunLux,
            twinSun: lighting.twinSun,
            sunAngularDiameterDegrees: lighting.sunAngularDiameterDegrees,
            sourceWorldIlluminationProgram: program,
            sourceCameraSkyProgram: lighting.sourceCameraSkyProgram)
        try composedLighting.validateSourceWorldProgram(
            environmentResourceSHA256: effectiveEnvironment.sha256)

        // Keep the already validated envelope and its copy-on-write payloads;
        // only the narrow lighting contract changes at this boundary.
        return RangeBakedAssetManifest(
            schemaVersion: manifest.schemaVersion,
            sceneID: manifest.sceneID,
            source: manifest.source,
            nativeToOPSCalibration: manifest.nativeToOPSCalibration,
            visualCoordinateSystem: manifest.visualCoordinateSystem,
            metersPerUnit: manifest.metersPerUnit,
            axisTransformApplied: manifest.axisTransformApplied,
            resources: manifest.resources,
            materials: manifest.materials,
            prototypes: manifest.prototypes,
            cells: manifest.cells,
            globalCellIDs: manifest.globalCellIDs,
            profiles: manifest.profiles,
            cameraPresets: manifest.cameraPresets,
            anchorsOPS: manifest.anchorsOPS,
            physicsScenePath: manifest.physicsScenePath,
            attribution: manifest.attribution,
            lighting: composedLighting,
            roleScopedShadowSelection: manifest.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: manifest.wholeCandidateReconciliationV28)
    }

    public static func authenticatedProgram() throws -> RangeBakedSourceWorldIlluminationProgram {
        let program = RangeBakedSourceWorldIlluminationProgram(
            schemaID: RangeBakedSourceWorldIlluminationProgram.expectedSchemaID,
            sourceBuildID: RangeBakedSourceWorldIlluminationProgram.expectedSourceBuildID,
            sourceBuildSHA256: RangeBakedSourceWorldIlluminationProgram.expectedSourceBuildSHA256,
            lightPathShaderSHA256: RangeBakedSourceWorldIlluminationProgram.expectedLightPathShaderSHA256,
            eeveeViewSHA256: RangeBakedSourceWorldIlluminationProgram.expectedEEVEEViewSHA256,
            surfaceShaderSHA256: RangeBakedSourceWorldIlluminationProgram.expectedSurfaceShaderSHA256,
            worldMixNodeID: RangeBakedSourceWorldIlluminationProgram.expectedWorldMixNodeID,
            lightPathSelector: RangeBakedSourceWorldIlluminationProgram.expectedLightPathSelector,
            isCameraRayValue: 0,
            constantSocketIndex: RangeBakedSourceWorldIlluminationProgram.expectedConstantSocketIndex,
            constantSocketName: RangeBakedSourceWorldIlluminationProgram.expectedConstantSocketName,
            linearRGBRec709: RangeBakedSourceWorldIlluminationProgram.expectedLinearRGBRec709,
            strength: RangeBakedSourceWorldIlluminationProgram.expectedStrength,
            environmentResourceID: RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceID,
            environmentResourceSHA256: RangeBakedSourceWorldIlluminationProgram.expectedEnvironmentResourceSHA256,
            arithmetic: RangeBakedSourceWorldIlluminationProgram.expectedArithmetic)
        try program.validate()
        return program
    }
}
