// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import CryptoKit
import simd

/// The exact, typed input boundary for the DEBUG GN234 source baseline.
///
/// This contract deliberately sits beside (rather than inside) the normal
/// Native29 permit. It can describe a source experiment without making a
/// source row production-loadable, changing candidateQA, or shrinking the
/// sealed 918-resource closure.
public struct Native29SourceBaselineContract: Equatable, Sendable {
    public static let resourceName = "native29-source-baseline-v75"
    public static let expectedInputSHA256 = "997b82d47f4c4111bc65b823f9cc64d4d984d3ec1d5be9563469c48c0eae8af5"
    public static let expectedManifestSHA256 = Native29RangeSourceContext.visualManifestSHA256
    public static let expectedPhysicsSHA256 = Native29RangeSourceContext.physicsSHA256
    public static let expectedDiagnosticContractSHA256 = "e1f81be45ac62c93d3abe1ced1c07131c7db498625d998543825c718ead2793c"
    public static let expectedDiagnosticContractBytes = 58638
    public static let expectedCanonicalUSDZSHA256 = "e7810a8705922efb192712396d8bad71a30b9345210e6a9835d7bfdcb15ecef2"
    public static let expectedGeometrySourceSHA256 = Native29RangeSourceContext.geometrySourceSHA256
    public static let expectedPrototypeID = "gn-prototype-234f12cdf0ad0fee"

    public enum ValidationFailure: Equatable, Sendable {
        case schemaMismatch
        case readOnlyRequired
        case productionAdmissionNotBlocked
        case manifestPinMismatch
        case physicsPinMismatch
        case diagnosticContractPinMismatch
        case canonicalModelMismatch
        case prototypeMismatch
        case sourceProofMismatch
        case materialLineageMismatch
        case textureClosureMismatch
        case ownerMismatch
        case nonFiniteOrInvalidTransform
        case cameraMismatch
        case lightingMismatch
        case randomEndpointMismatch
        case missingRequiredDependency(String)
        case malformed(String)
    }

    public struct Pin: Equatable, Sendable {
        public let path: String
        public let bytes: Int
        public let sha256: String
    }

    public struct UVBinding: Equatable, Sendable {
        public let uvName: String
        public let uvIndex: Int
        public let tangentUVIndex: Int
        public let scale: [Double]
        public let offset: [Double]
        public let rotationRadians: Double
    }

    public struct Material: Equatable, Sendable {
        public let id: String
        public let mode: String
        public let opacityMode: String
        public let doubleSided: Bool
        public let mapResourceIDs: [String: String]
        public let scalarParameters: [String: Double]
        public let slotBindings: [String: String]
        public let coordinates: [String: UVBinding]
        public let shaderRecipeID: String?
        public let shaderContractID: String?
        public let shaderProvenance: String

        public var baseColor: UVBinding? { coordinates["baseColorResourceID"] }
        public var normal: UVBinding? { coordinates["normalResourceID"] }
        public var roughness: UVBinding? { coordinates["roughnessResourceID"] }
        public var opacity: UVBinding? { coordinates["opacityResourceID"] }
        public var opacityChannel: String? {
            shaderProvenance.contains("opacity-v4-channel-red") ? "red" : nil
        }
    }

    public struct Texture: Equatable, Sendable {
        public let id: String
        public let path: String
        public let bytes: Int
        public let sha256: String
        public let semantic: String
        public let colorSpace: String
        public let width: Int
        public let height: Int
    }

    public struct Owner: Equatable, Sendable {
        public let id: String
        public let prototypeID: String
        public let sourceRandom: Double
        public let transformColumnMajor: [Double]
        public let visibilityCellIDs: [String]

        public var transformIsFiniteAffine: Bool {
            transformColumnMajor.count == 16 &&
            transformColumnMajor.allSatisfy(\.isFinite) &&
            abs(transformColumnMajor[15] - 1) < 0.0001 &&
            abs(transformColumnMajor[3]) < 0.0001 &&
            abs(transformColumnMajor[7]) < 0.0001 &&
            abs(transformColumnMajor[11]) < 0.0001
        }
    }

    public struct Camera: Equatable, Sendable {
        public let id: String
        public let position: SIMD3<Double>
        public let lookAt: SIMD3<Double>
        public let up: SIMD3<Double>
        public let verticalFOVDegrees: Double
        public let nearMeters: Double
        public let farMeters: Double
        public let aspect: Double
        public let viewportHeightPixels: Int
        public let cellIDsCount: Int
        public let cellIDsSHA256: String
    }

    public struct Environment: Equatable, Sendable {
        public let resourceID: String
        public let path: String
        public let bytes: Int
        public let sha256: String
        public let colorSpace: String
        public let format: String
        public let sourceStrength: Double
        public let intensityExponent: Double
        public let exposure: Double
        public let rotationEulerRadians: SIMD3<Double>
    }

    public struct Sun: Equatable, Sendable {
        public let identity: String
        public let directionRealityKit: SIMD3<Double>
        public let colorLinear: SIMD3<Double>
        public let intensity: Double
        public let runtimeDirectionalIntensity: Double
        public let angularDiameterDegrees: Double
    }

    public struct RandomEndpoints: Equatable, Sendable {
        public let authoredOwnerIDs: [String]
        public let diagnosticInputs: [Int: Double]

        public func diagnostic(_ input: Int) -> Double? { diagnosticInputs[input] }
    }

    public struct SourceProof: Equatable, Sendable {
        public let triangleCount: Int
        public let vertexCount: Int
        public let loopCount: Int
        public let uvNames: [String]
        public let uvLayerCounts: [String: Int]
    }

    public struct ResolvedLOD: Equatable, Sendable {
        public let id: String
        public let resourceID: String
        public let profileIDs: [String]
        public let triangleCount: Int
        public let textureTier: String
        public let candidateOnly: Bool
    }

    public let schema: String
    public let readOnly: Bool
    public let productionAdmission: Bool
    public let manifest: Pin
    public let physics: Pin
    public let diagnosticContract: Pin
    public let canonicalUSDZSHA256: String
    public let prototypeID: String
    /// The V75 transport intentionally contains no bounds row.  Runtime
    /// bounds are resolved from the sealed manifest by `resolvedPrototype`;
    /// this contract never synthesizes a geometry bound.
    public let lods: [ResolvedLOD]
    public let materials: [Material]
    public let textures: [Texture]
    public let sourceProof: SourceProof
    public let sourceUVNames: [String]
    public let owners: [Owner]
    public let cameras: [String: Camera]
    public let environment: Environment
    public let sun: Sun
    public let randomEndpoints: RandomEndpoints

    public static func bundledData() throws -> Data {
        guard let url = Bundle.module.url(forResource: resourceName, withExtension: "json") else {
            throw Native29SourceBaselineContractError.resourceMissing
        }
        return try Data(contentsOf: url, options: [.mappedIfSafe])
    }

    public static func loadBundled() throws -> Self {
        let data = try bundledData()
        guard sha256(data) == expectedInputSHA256 else {
            throw Native29SourceBaselineContractError.resourceHashMismatch
        }
        return try decode(data: data)
    }

    public static func decode(data: Data) throws -> Self {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Native29SourceBaselineContractError.malformedJSON
        }
        return try Self(root: root)
    }

    /// Validation is intentionally nonthrowing so host tests can inspect all
    /// independent rejection reasons for a changed fixture.
    public func validate() -> [ValidationFailure] {
        var failures: [ValidationFailure] = []
        if schema != "Native29.GN234ReadOnlyPreflight.v75" { failures.append(.schemaMismatch) }
        if !readOnly { failures.append(.readOnlyRequired) }
        if productionAdmission { failures.append(.productionAdmissionNotBlocked) }
        if manifest.sha256 != Self.expectedManifestSHA256 { failures.append(.manifestPinMismatch) }
        if physics.sha256 != Self.expectedPhysicsSHA256 { failures.append(.physicsPinMismatch) }
        if diagnosticContract.sha256 != Self.expectedDiagnosticContractSHA256 { failures.append(.diagnosticContractPinMismatch) }
        if canonicalUSDZSHA256 != Self.expectedCanonicalUSDZSHA256 { failures.append(.canonicalModelMismatch) }
        if prototypeID != Self.expectedPrototypeID { failures.append(.prototypeMismatch) }
        if sourceProof != Self.expectedSourceProof { failures.append(.sourceProofMismatch) }
        if sourceUVNames != ["UVMap", "UV_map_01"] { failures.append(.materialLineageMismatch) }
        failures.append(contentsOf: validateMaterials())
        failures.append(contentsOf: validateTextures())
        failures.append(contentsOf: validateOwners())
        failures.append(contentsOf: validateCameras())
        failures.append(contentsOf: validateLighting())
        failures.append(contentsOf: validateRandomEndpoints())
        if lods != Self.expectedLODs { failures.append(.materialLineageMismatch) }
        return failures
    }

    /// The V75 experiment is bound to one reviewed diagnostic contract.  The
    /// generic context intentionally remains fixture-friendly; this check is
    /// only used after that context has loaded and before the baseline opens
    /// any resources.
    public func validateDiagnosticContract(byteCount: Int, sha256: String) -> ValidationFailure? {
        guard byteCount == Self.expectedDiagnosticContractBytes,
              sha256.caseInsensitiveCompare(Self.expectedDiagnosticContractSHA256) == .orderedSame else {
            return .diagnosticContractPinMismatch
        }
        return nil
    }

    /// Joins the compact source fixture to the authoritative sealed manifest.
    /// V75 intentionally carries no prototype bounds/LOD/binding rows; those
    /// are resolved here from the pinned runtime record at presentation time.
    /// Resolve an actual sealed-manifest LOD for the selected profile.  The
    /// compact V75 JSON only carries the expected profile/resource allowlist;
    /// the returned row is always the decoded manifest row.
    public func resolvedLOD(in manifest: RangeBakedAssetManifest,
                            profileID: String) -> RangeBakedLODVariant? {
        guard manifest.source.blendSHA256.caseInsensitiveCompare(Self.expectedGeometrySourceSHA256) == .orderedSame,
              let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }) else { return nil }
        return prototype.lods.first { lod in
            guard lod.triangleCount == sourceProof.triangleCount,
                  manifest.resources.first(where: { $0.id == lod.resourceID })?.sha256.caseInsensitiveCompare(Self.expectedCanonicalUSDZSHA256) == .orderedSame,
                  let profiles = lod.profileIDs, profiles.contains(profileID) else { return false }
            return true
        }
    }

    public func resolvedPrototype(in manifest: RangeBakedAssetManifest) -> RangeBakedPrototype? {
        guard manifest.source.blendSHA256.caseInsensitiveCompare(Self.expectedGeometrySourceSHA256) == .orderedSame else { return nil }
        return manifest.prototypes.first(where: { $0.id == prototypeID })
    }

    public func validate(manifest: RangeBakedAssetManifest) -> [ValidationFailure] {
        var failures = validate()
        guard manifest.source.blendSHA256.caseInsensitiveCompare(Self.expectedGeometrySourceSHA256) == .orderedSame,
              let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }) else {
            failures.append(.prototypeMismatch)
            return failures
        }
        guard prototype.boundsMinimum.isFinite,
              prototype.boundsMaximum.isFinite,
              prototype.boundsMinimum.x < prototype.boundsMaximum.x,
              prototype.boundsMinimum.y < prototype.boundsMaximum.y,
              prototype.boundsMinimum.z < prototype.boundsMaximum.z else {
            failures.append(.prototypeMismatch)
            return failures
        }
        let canonicalLODs = prototype.lods.filter { lod in
            manifest.resources.first(where: { $0.id == lod.resourceID })?.sha256.caseInsensitiveCompare(Self.expectedCanonicalUSDZSHA256) == .orderedSame &&
            lod.triangleCount == sourceProof.triangleCount
        }
        guard !canonicalLODs.isEmpty,
              canonicalLODs.allSatisfy({ $0.triangleCount == sourceProof.triangleCount }),
              resolvedLOD(in: manifest, profileID: "performance") != nil,
              resolvedLOD(in: manifest, profileID: "balanced") != nil,
              resolvedLOD(in: manifest, profileID: "quality") != nil else {
            failures.append(.prototypeMismatch)
            return failures
        }
        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        for texture in textures {
            // V75's path is the producer/source provenance path; the sealed
            // mobile manifest may package the same byte identity under its
            // runtime-relative `textures/` path.  Resource ID + SHA is the
            // closure authority here; never infer a path rewrite as a byte
            // substitution.
            guard let sealed = resourcesByID[texture.id],
                  sealed.kind == .texture,
                  sealed.sha256.caseInsensitiveCompare(texture.sha256) == .orderedSame else {
                failures.append(.textureClosureMismatch)
                break
            }
        }
        guard let sealedEnvironment = resourcesByID[environment.resourceID],
              sealedEnvironment.kind == .environment,
              sealedEnvironment.path == environment.path,
              sealedEnvironment.sha256.caseInsensitiveCompare(environment.sha256) == .orderedSame else {
            failures.append(.textureClosureMismatch)
            return failures
        }
        let expectedMaterialIDs = Set(materials.map(\.id))
        guard prototype.materialBindings.values.allSatisfy(expectedMaterialIDs.contains) else {
            failures.append(.materialLineageMismatch)
            return failures
        }
        let manifestMaterials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        for material in materials {
            guard let sealed = manifestMaterials[material.id],
                  sealed.mode.rawValue == material.mode,
                  sealed.opacityMode == material.opacityMode,
                  sealed.doubleSided == material.doubleSided,
                  sealed.mapResourceIDs == material.mapResourceIDs,
                  sealed.scalarParameters == material.scalarParameters,
                  sealed.slotBindings == material.slotBindings,
                  sealed.shaderRecipeID == material.shaderRecipeID,
                  sealed.shaderContractID == material.shaderContractID,
                  sealed.shaderProvenance == material.shaderProvenance else {
                failures.append(.materialLineageMismatch)
                break
            }
        }
        return failures
    }

    public enum RandomMode: String, Sendable { case authored, diagnosticEndpoint }

    public func sourceRandom(ownerID: String, mode: RandomMode) -> Double? {
        guard let owner = owners.first(where: { $0.id == ownerID }) else { return nil }
        switch mode {
        case .authored: return owner.sourceRandom
        case .diagnosticEndpoint: return nil
        }
    }

    public func diagnosticUniform(input: Int) throws -> Double {
        guard let value = randomEndpoints.diagnostic(input) else {
            throw Native29SourceBaselineContractError.invalidDiagnosticRandomInput
        }
        return value
    }

    public struct FittedCamera: Equatable, Sendable {
        public let ownerID: String
        public let position: SIMD3<Double>
        public let lookAt: SIMD3<Double>
        public let up: SIMD3<Double>
        public let verticalFOVDegrees: Double
        public let nearMeters: Double
        public let farMeters: Double
        public let viewportPixels: SIMD2<Int>
        public let paddingFraction: Double
        public let allEightCornersFit: Bool
    }

    /// The scene witness uses the source camera pose verbatim.  It is kept as
    /// the same typed camera value as the fitted witness so the presenter can
    /// share RealityKit installation and evidence code without silently
    /// treating a source framing as a fit result.
    public func sourceCamera(for ownerID: String, cameraID: String) throws -> FittedCamera {
        guard owners.contains(where: { $0.id == ownerID }),
              let camera = cameras[cameraID],
              vectorIsFinite(camera.position),
              vectorIsFinite(camera.lookAt),
              vectorIsFinite(camera.up),
              camera.verticalFOVDegrees > 0,
              camera.verticalFOVDegrees < 179,
              camera.nearMeters > 0,
              camera.farMeters > camera.nearMeters,
              camera.aspect.isFinite,
              camera.aspect > 0,
              camera.viewportHeightPixels > 0 else {
            throw Native29SourceBaselineContractError.invalidFitParameters
        }
        let viewportWidth = Int((Double(camera.viewportHeightPixels) * camera.aspect).rounded())
        guard viewportWidth > 0 else { throw Native29SourceBaselineContractError.invalidFitParameters }
        return FittedCamera(ownerID: ownerID,
                            position: camera.position,
                            lookAt: camera.lookAt,
                            up: camera.up,
                            verticalFOVDegrees: camera.verticalFOVDegrees,
                            nearMeters: camera.nearMeters,
                            farMeters: camera.farMeters,
                            viewportPixels: SIMD2(viewportWidth, camera.viewportHeightPixels),
                            paddingFraction: 0,
                            allEightCornersFit: false)
    }

    /// Deterministic diagnostic-only fit. The source camera's view direction,
    /// roll and vertical FOV are retained; only position/look-at are derived
    /// from the selected owner's transformed bounds.
    public func fittedCamera(for ownerID: String,
                             cameraID: String,
                             boundsRK: [Double],
                             viewportPixels: SIMD2<Int> = SIMD2(96, 96),
                             paddingFraction: Double = 0.10) throws -> FittedCamera {
        guard owners.contains(where: { $0.id == ownerID }),
              boundsRK.count == 6,
              boundsRK.allSatisfy(\.isFinite),
              let sourceCamera = cameras[cameraID] else {
            throw Native29SourceBaselineContractError.ownerNotFound
        }
        guard viewportPixels.x > 0, viewportPixels.y > 0,
              paddingFraction >= 0, paddingFraction < 0.5,
              boundsRK[0] < boundsRK[3], boundsRK[1] < boundsRK[4], boundsRK[2] < boundsRK[5],
              vectorIsFinite(sourceCamera.position),
              vectorIsFinite(sourceCamera.lookAt),
              vectorIsFinite(sourceCamera.up),
              sourceCamera.verticalFOVDegrees > 0,
              sourceCamera.verticalFOVDegrees < 179,
              sourceCamera.nearMeters > 0,
              sourceCamera.farMeters > sourceCamera.nearMeters else {
            throw Native29SourceBaselineContractError.invalidFitParameters
        }
        let bounds = (0..<3).map { axis in
            (boundsRK[axis], boundsRK[axis + 3])
        }
        let center = SIMD3<Double>(bounds.map { ($0.0 + $0.1) * 0.5 })
        let rawForward = sourceCamera.lookAt - sourceCamera.position
        let rawUp = sourceCamera.up
        let rawRight = cross(rawForward, rawUp)
        let rawCameraUp = cross(rawRight, rawForward)
        guard dot(rawForward, rawForward) > 1e-18,
              dot(rawUp, rawUp) > 1e-18,
              dot(rawRight, rawRight) > 1e-18,
              dot(rawCameraUp, rawCameraUp) > 1e-18 else {
            throw Native29SourceBaselineContractError.invalidFitParameters
        }
        let forward = normalized(rawForward)
        let right = normalized(rawRight)
        let up = normalized(rawCameraUp)
        // The fit intentionally avoids any source mesh access; these are the
        // eight bounds corners from the hash-bound owner record.
        let explicitCorners = [
            SIMD3(bounds[0].0, bounds[1].0, bounds[2].0), SIMD3(bounds[0].0, bounds[1].0, bounds[2].1),
            SIMD3(bounds[0].0, bounds[1].1, bounds[2].0), SIMD3(bounds[0].0, bounds[1].1, bounds[2].1),
            SIMD3(bounds[0].1, bounds[1].0, bounds[2].0), SIMD3(bounds[0].1, bounds[1].0, bounds[2].1),
            SIMD3(bounds[0].1, bounds[1].1, bounds[2].0), SIMD3(bounds[0].1, bounds[1].1, bounds[2].1)
        ]
        let horizontalFOV = 2 * atan(tan(sourceCamera.verticalFOVDegrees * .pi / 360) * Double(viewportPixels.x) / Double(viewportPixels.y))
        let requiredDistance = explicitCorners.reduce(0.0) { partial, corner in
            let delta = corner - center
            let vertical = abs(dot(delta, up)) / tan(sourceCamera.verticalFOVDegrees * .pi / 360)
            let horizontal = abs(dot(delta, right)) / tan(horizontalFOV * 0.5)
            return max(partial, max(vertical, horizontal))
        } * (1 + paddingFraction)
        let radius = explicitCorners.reduce(0.0) { max($0, sqrt(dot($1 - center, $1 - center))) }
        let distance = max(requiredDistance + radius, 0.01)
        let position = center - forward * distance
        let far = max(sourceCamera.farMeters, distance * 2 + 1)
        let fit = explicitCorners.allSatisfy { corner in
            let delta = corner - position
            let depth = dot(delta, forward)
            guard depth > sourceCamera.nearMeters else { return false }
            let vertical = abs(dot(delta, up) / depth)
            let horizontal = abs(dot(delta, right) / depth)
            return depth < far &&
                vertical <= tan(sourceCamera.verticalFOVDegrees * .pi / 360) &&
                horizontal <= tan(horizontalFOV * 0.5)
        }
        return FittedCamera(ownerID: ownerID, position: position, lookAt: center,
                            up: up, verticalFOVDegrees: sourceCamera.verticalFOVDegrees,
                            nearMeters: sourceCamera.nearMeters, farMeters: far,
                            viewportPixels: viewportPixels, paddingFraction: paddingFraction,
                            allEightCornersFit: fit)
    }

    private init(root: [String: Any]) throws {
        schema = try root.string("schema")
        readOnly = try root.bool("readOnly")
        productionAdmission = try root.bool("productionAdmission")
        manifest = try Pin(root: root.dictionary("manifest"))
        physics = try Pin(root: root.dictionary("pinnedInputs").dictionary("physics"))
        diagnosticContract = try Pin(root: root.dictionary("pinnedInputs").dictionary("macDiagnosticContract"))
        canonicalUSDZSHA256 = try root.dictionary("sourceContract").string("canonicalUSDZSHA256")
        prototypeID = try root.dictionary("prototype").string("id")
        let materialsObject = try root.dictionary("materials")
        materials = try ["slot0", "slot1", "slot2"].map { try Material(root: materialsObject.dictionary($0)) }
        let texturesObject = try root.dictionary("textures")
        textures = try texturesObject.keys.sorted().map { try Texture(root: texturesObject.dictionary($0)) }
        let sourceProofRoot = try root.dictionary("sourceProof")
        sourceProof = try SourceProof(root: sourceProofRoot)
        sourceUVNames = try sourceProofRoot.dictionary("header").stringArray("uvNames")
        let framing = try root.dictionary("sourceContract").dictionary("macBaselineFraming")
        owners = try framing.array("representativeOwners").map { try Owner(root: $0) }
        // Dictionary key assignment preserves camera IDs without teaching the
        // JSON fixture another schema field.
        var keyedCameras: [String: Camera] = [:]
        for (id, value) in try framing.dictionary("cameras") {
            guard let camera = value as? [String: Any] else { throw Native29SourceBaselineContractError.malformedField("cameras.\(id)") }
            keyedCameras[id] = try Camera(root: camera, id: id)
        }
        self.cameras = keyedCameras
        environment = try Environment(root: framing.dictionary("sourceEnvironment"))
        sun = try Sun(root: framing.dictionary("sourceSun"))
        randomEndpoints = try RandomEndpoints(root: framing.dictionary("sourceRandomEndpoints"))
        // Bounds and LOD rows are intentionally absent from V75.  They are
        // resolved from the immutable manifest at runtime.
        lods = Self.expectedLODs
    }

    private func validateMaterials() -> [ValidationFailure] {
        let expectedIDs = ["mat-tree-small-02-trunk-0192", "mat-tree-small-02-branches-0190", "mat-tree-small-02-leaves-0191"]
        guard materials.count == 3 else { return [.materialLineageMismatch] }
        var failures: [ValidationFailure] = []
        for (material, id) in zip(materials, expectedIDs) where material.id != id || material.mode != "pbr" || !material.doubleSided {
            failures.append(.materialLineageMismatch)
        }
        guard let trunkBase = materials[0].baseColor,
              let branchBase = materials[1].baseColor,
              let leafBase = materials[2].baseColor else { return [.materialLineageMismatch] }
        if trunkBase.uvName != "UVMap" || trunkBase.uvIndex != 0 || trunkBase.tangentUVIndex != 0 { failures.append(.materialLineageMismatch) }
        if branchBase.uvName != "UV_map_01" || branchBase.uvIndex != 1 || branchBase.tangentUVIndex != 0 || branchBase.scale != [3, 0.5999999046325684] { failures.append(.materialLineageMismatch) }
        if leafBase.uvName != "UVMap" || leafBase.uvIndex != 0 || materials[2].shaderRecipeID != "treeSmall02LiveV1" || materials[2].shaderContractID != "Native29TreeLeafLiveColorContractV1" || materials[2].opacityMode != "blend" || materials[2].opacityChannel != "red" { failures.append(.materialLineageMismatch) }
        return failures
    }

    private func validateTextures() -> [ValidationFailure] {
        let actual = Set(textures.map { "\($0.id)|\($0.bytes)|\($0.sha256)" })
        let expected = Set(Self.expectedTexturePins.map { "\($0.0)|\($0.1)|\($0.2)" })
        return actual == expected && textures.count == 10 ? [] : [.textureClosureMismatch]
    }

    private func validateOwners() -> [ValidationFailure] {
        let expected = [0.09524142742156982, 0.28502312302589417, 0.45916885137557983]
        guard owners.count == 3 else { return [.ownerMismatch] }
        var result: [ValidationFailure] = []
        if owners.contains(where: { !$0.transformIsFiniteAffine || !$0.sourceRandom.isFinite || !(0...1).contains($0.sourceRandom) }) { result.append(.nonFiniteOrInvalidTransform) }
        for (owner, random) in zip(owners, expected) where owner.prototypeID != Self.expectedPrototypeID || abs(owner.sourceRandom - random) > 0.0000001 { result.append(.ownerMismatch) }
        return result
    }

    private func validateCameras() -> [ValidationFailure] {
        guard cameras.count == 2,
              let tee = cameras["tee"], let overhead = cameras["overhead"],
              abs(tee.aspect - 2.174129353233831) < 0.0000001,
              abs(overhead.aspect - 2.174129353233831) < 0.0000001,
              tee.viewportHeightPixels == 1206, overhead.viewportHeightPixels == 1206,
              tee.nearMeters > 0, tee.farMeters > tee.nearMeters,
              tee.verticalFOVDegrees > 0, overhead.verticalFOVDegrees > 0 else { return [.cameraMismatch] }
        return []
    }

    private func validateLighting() -> [ValidationFailure] {
        guard environment.resourceID == "source.environment",
              environment.format == "RGBA16Float",
              environment.colorSpace == "scene-linear-HDR",
              sun.identity == "source.sun / Sun_Daylight",
              [sun.directionRealityKit.x, sun.directionRealityKit.y, sun.directionRealityKit.z].allSatisfy(\.isFinite),
              sun.colorLinear == SIMD3(1, 1, 1),
              abs(sun.runtimeDirectionalIntensity - 5.599999904632568) < 0.000001 else { return [.lightingMismatch] }
        return []
    }

    private func validateRandomEndpoints() -> [ValidationFailure] {
        guard randomEndpoints.authoredOwnerIDs.count == 3,
              abs(randomEndpoints.diagnosticInputs[0, default: -1] - 0.015625) < 0.000001,
              abs(randomEndpoints.diagnosticInputs[1, default: -1] - 0.984375) < 0.000001 else { return [.randomEndpointMismatch] }
        return []
    }

    private static let expectedSourceProof = SourceProof(triangleCount: 339819, vertexCount: 505975, loopCount: 879443, uvNames: ["UVMap", "UV_map_01"], uvLayerCounts: ["UVMap": 879443, "UV_map_01": 879443])
    /// Expected profile/resource allowlist used to validate the compact V75
    /// transport.  These are not runtime geometry rows; runtime always uses
    /// `resolvedLOD(in:profileID:)`.
    private static let expectedLODs = [
        ResolvedLOD(id: "near-quality", resourceID: "model-gn-source-full-v1-gn-prototype-234f12cdf0ad0fee-near-quality", profileIDs: ["quality", "balanced"], triangleCount: 339819, textureTier: "hero4k", candidateOnly: true),
        ResolvedLOD(id: "near-performance", resourceID: "model-gn-source-full-v1-gn-prototype-234f12cdf0ad0fee-near-performance", profileIDs: ["performance"], triangleCount: 339819, textureTier: "hero4k", candidateOnly: true)
    ]
    private static let expectedTexturePins: [(String, Int, String)] = [
        ("tex-sha2560338a1400391893fdf6c6cbd1c22a573d6ab2300ad771d4916184bf206e1a671-png", 5754879, "0338a1400391893fdf6c6cbd1c22a573d6ab2300ad771d4916184bf206e1a671"),
        ("tex-sha2561ed5ad24397c065beb2b2d3521470730f24e957cbd5fb323ad3f9b6d267b4585-exr", 978557, "1ed5ad24397c065beb2b2d3521470730f24e957cbd5fb323ad3f9b6d267b4585"),
        ("tex-sha2561f6ac90adb54ae60cedc4061685f1a9687c9427b202520921de35dad1afc845a-png-opacity-linear16", 446561, "1f6ac90adb54ae60cedc4061685f1a9687c9427b202520921de35dad1afc845a"),
        ("tex-sha2564e0093f407b3a1120a36de49a48ebe5a465a9a9b77e361c7a3e66866e115e404-jpg-baseColor", 863246, "4e0093f407b3a1120a36de49a48ebe5a465a9a9b77e361c7a3e66866e115e404"),
        ("tex-sha256a93ce54213c4a98cd01cb5c5f7ab46b77defcd66e1dd082e6912f6e60632e630-png-baseColor", 1277270, "a93ce54213c4a98cd01cb5c5f7ab46b77defcd66e1dd082e6912f6e60632e630"),
        ("tex-sha256cf999e30663267b55b6fab43ca97c1e96176bdc67268e6c25854d53f15267d64-exr", 2462999, "cf999e30663267b55b6fab43ca97c1e96176bdc67268e6c25854d53f15267d64"),
        ("tex-sha256d3fc48522c76aa1f91076c6b86f302669822ebe4e2acabd67d42c4d57eaa5ba0-png-baseColor", 2338424, "d3fc48522c76aa1f91076c6b86f302669822ebe4e2acabd67d42c4d57eaa5ba0"),
        ("tex-sha256f005213467e38bcb355b00c9a6eb9896b8d810ee885d5c7fa308d9f3326ef602-png", 1043665, "f005213467e38bcb355b00c9a6eb9896b8d810ee885d5c7fa308d9f3326ef602"),
        ("tex-sha256f285a54d141f30e39c7741e84a813c5cbccd9e9ee397af687176213f77d3e9a5-png", 421614, "f285a54d141f30e39c7741e84a813c5cbccd9e9ee397af687176213f77d3e9a5"),
        ("tex-sha256fa4ad390f2e68b745db8f568cad64c3272696c5e01312ae564795e37724d79b8-png", 4903387, "fa4ad390f2e68b745db8f568cad64c3272696c5e01312ae564795e37724d79b8")
    ]

    private static func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private func normalized(_ value: SIMD3<Double>) -> SIMD3<Double> { let l = sqrt(dot(value, value)); return l > 0 ? value / l : SIMD3(0, 0, -1) }
    private func dot(_ lhs: SIMD3<Double>, _ rhs: SIMD3<Double>) -> Double { lhs.x * rhs.x + lhs.y * rhs.y + lhs.z * rhs.z }
    private func cross(_ lhs: SIMD3<Double>, _ rhs: SIMD3<Double>) -> SIMD3<Double> { SIMD3(lhs.y * rhs.z - lhs.z * rhs.y, lhs.z * rhs.x - lhs.x * rhs.z, lhs.x * rhs.y - lhs.y * rhs.x) }
    private func vectorIsFinite(_ value: SIMD3<Double>) -> Bool { value.x.isFinite && value.y.isFinite && value.z.isFinite }
}

public enum Native29SourceBaselineContractError: Error, Equatable, Sendable {
    case resourceMissing
    case resourceHashMismatch
    case malformedJSON
    case malformedField(String)
    case invalidDiagnosticRandomInput
    case ownerNotFound
    case invalidFitParameters
}

public struct Native29SourceBaselineSession: Equatable, Sendable {
    public enum State: Equatable, Sendable { case idle, loading, ready, failed(String), cancelled }
    public private(set) var generation: UInt64 = 0
    public private(set) var ownerID: String?
    public private(set) var cameraID: String?
    public private(set) var state: State = .idle

    public init() {}
    @discardableResult public mutating func begin(ownerID: String, cameraID: String) -> UInt64 {
        generation &+= 1; self.ownerID = ownerID; self.cameraID = cameraID; state = .loading; return generation
    }
    public func accepts(generation: UInt64) -> Bool { state == .loading && self.generation == generation }
    public mutating func finish(generation: UInt64) {
        guard accepts(generation: generation) else { return }; state = .ready
    }
    public mutating func fail(generation: UInt64, message: String) {
        guard accepts(generation: generation) else { return }; state = .failed(message)
    }
    public mutating func cancel() { generation &+= 1; state = .cancelled }
}

private extension Dictionary where Key == String, Value == Any {
    func value(_ key: String) throws -> Any { guard let value = self[key] else { throw Native29SourceBaselineContractError.malformedField(key) }; return value }
    func string(_ key: String) throws -> String { guard let value = self[key] as? String else { throw Native29SourceBaselineContractError.malformedField(key) }; return value }
    func bool(_ key: String) throws -> Bool { guard let value = self[key] as? Bool else { throw Native29SourceBaselineContractError.malformedField(key) }; return value }
    func dictionary(_ key: String) throws -> [String: Any] { guard let value = self[key] as? [String: Any] else { throw Native29SourceBaselineContractError.malformedField(key) }; return value }
    func array(_ key: String) throws -> [[String: Any]] { guard let value = self[key] as? [[String: Any]] else { throw Native29SourceBaselineContractError.malformedField(key) }; return value }
    func stringArray(_ key: String) throws -> [String] { guard let value = self[key] as? [String] else { throw Native29SourceBaselineContractError.malformedField(key) }; return value }
    func double(_ key: String) throws -> Double { guard let value = self[key] as? NSNumber else { throw Native29SourceBaselineContractError.malformedField(key) }; return value.doubleValue }
    func int(_ key: String) throws -> Int { guard let value = self[key] as? NSNumber else { throw Native29SourceBaselineContractError.malformedField(key) }; return value.intValue }
    func doubleArray(_ key: String) throws -> [Double] { guard let value = self[key] as? [NSNumber] else { throw Native29SourceBaselineContractError.malformedField(key) }; return value.map(\.doubleValue) }
    func vector3(_ key: String) throws -> SIMD3<Double> {
        let values = try doubleArray(key)
        guard values.count == 3, values.allSatisfy(\.isFinite) else { throw Native29SourceBaselineContractError.malformedField(key) }
        return SIMD3(values[0], values[1], values[2])
    }
}

private extension Native29SourceBaselineContract.Pin {
    init(root: [String: Any]) throws { self.path = try root.string("path"); self.bytes = try root.int("bytes"); self.sha256 = try root.string("sha256").lowercased() }
}

private extension Native29SourceBaselineContract.UVBinding {
    init(root: [String: Any]) throws {
        self.uvName = try root.string("uvName")
        self.uvIndex = try root.int("uvIndex")
        self.tangentUVIndex = try root.int("tangentUVIndex")
        self.scale = try root.doubleArray("scale")
        self.offset = try root.doubleArray("offset")
        guard scale.count == 2, offset.count == 2,
              scale.allSatisfy(\.isFinite), offset.allSatisfy(\.isFinite) else {
            throw Native29SourceBaselineContractError.malformedField("textureCoordinates.scaleOffset")
        }
        self.rotationRadians = try root.double("rotationRadians")
        guard rotationRadians.isFinite else { throw Native29SourceBaselineContractError.malformedField("textureCoordinates.rotationRadians") }
    }
}

private extension Native29SourceBaselineContract.Material {
    init(root: [String: Any]) throws {
        id = try root.string("id")
        mode = try root.string("mode")
        opacityMode = try root.string("opacityMode")
        doubleSided = try root.bool("doubleSided")
        let maps = try root.dictionary("mapResourceIDs")
        guard maps.values.allSatisfy({ $0 is String }) else { throw Native29SourceBaselineContractError.malformedField("mapResourceIDs") }
        mapResourceIDs = maps.compactMapValues { $0 as? String }
        let scalars = try root.dictionary("scalarParameters")
        guard scalars.values.allSatisfy({ $0 is NSNumber }) else { throw Native29SourceBaselineContractError.malformedField("scalarParameters") }
        scalarParameters = scalars.compactMapValues { ($0 as? NSNumber)?.doubleValue }
        let slots = try root.dictionary("slotBindings")
        guard slots.values.allSatisfy({ $0 is String }) else { throw Native29SourceBaselineContractError.malformedField("slotBindings") }
        slotBindings = slots.compactMapValues { $0 as? String }
        shaderRecipeID = root["shaderRecipeID"] as? String
        shaderContractID = root["shaderContractID"] as? String
        shaderProvenance = try root.string("shaderProvenance")
        let coordinatesRoot = try root.dictionary("textureCoordinates")
        var parsed: [String: Native29SourceBaselineContract.UVBinding] = [:]
        for (key, raw) in coordinatesRoot {
            guard let dictionary = raw as? [String: Any] else { throw Native29SourceBaselineContractError.malformedField("textureCoordinates.\(key)") }
            parsed[key] = try Native29SourceBaselineContract.UVBinding(root: dictionary)
        }
        coordinates = parsed
    }
}

private extension Native29SourceBaselineContract.Texture {
    init(root: [String: Any]) throws { id = try root.string("id"); path = try root.string("path"); bytes = try root.int("bytes"); sha256 = try root.string("sha256").lowercased(); let d = try root.dictionary("declared"); semantic = try d.string("semantic"); colorSpace = try d.string("colorSpace"); width = try d.int("width"); height = try d.int("height") }
}

private extension Native29SourceBaselineContract.Owner {
    init(root: [String: Any]) throws {
        id = try root.string("instanceID")
        prototypeID = try root.string("prototypeID")
        sourceRandom = try root.double("sourceRandom")
        transformColumnMajor = try root.doubleArray("transformColumnMajor")
        visibilityCellIDs = try root.stringArray("visibilityCellIDs")
    }
}

private extension Native29SourceBaselineContract.Camera {
    init(root: [String: Any], id: String) throws { self.id = id; position = try root.vector3("position"); lookAt = try root.vector3("lookAt"); up = try root.vector3("up"); verticalFOVDegrees = try root.double("verticalFOVDegrees"); nearMeters = try root.double("nearMeters"); farMeters = try root.double("farMeters"); aspect = try root.double("aspect"); viewportHeightPixels = try root.int("viewportHeightPixels"); cellIDsCount = try root.int("cellIDsCount"); cellIDsSHA256 = try root.string("cellIDsSHA256") }
}

private extension Native29SourceBaselineContract.Environment {
    init(root: [String: Any]) throws { resourceID = try root.string("resourceID"); path = try root.string("path"); bytes = try root.int("bytes"); sha256 = try root.string("sha256"); colorSpace = try root.string("colorSpace"); format = try root.string("format"); sourceStrength = try root.double("sourceStrength"); intensityExponent = try root.double("intensityExponent"); exposure = try root.double("exposure"); rotationEulerRadians = try root.vector3("rotationEulerRadians") }
}

private extension Native29SourceBaselineContract.Sun {
    init(root: [String: Any]) throws { identity = try root.string("identity"); directionRealityKit = try root.vector3("directionRealityKit"); colorLinear = try root.vector3("colorLinear"); intensity = try root.double("intensity"); runtimeDirectionalIntensity = try root.double("runtimeDirectionalIntensity"); angularDiameterDegrees = try root.double("angularDiameterDegrees") }
}

private extension Native29SourceBaselineContract.RandomEndpoints {
    init(root: [String: Any]) throws { authoredOwnerIDs = try root.stringArray("ownerExampleIDs"); diagnosticInputs = try root.array("diagnosticInputs").reduce(into: [:]) { result, item in result[try item.int("input")] = try item.double("runtimeMidpoint") } }
}

private extension Native29SourceBaselineContract.SourceProof {
    init(root: [String: Any]) throws { let h = try root.dictionary("header"); triangleCount = try h.int("triangleCount"); vertexCount = try h.int("vertexCount"); loopCount = try h.int("loopCount"); uvNames = try h.stringArray("uvNames"); uvLayerCounts = try h.dictionary("uvLayerCounts").compactMapValues { ($0 as? NSNumber)?.intValue } }
}

/// The two source attributes that the DEBUG Water2 probe can ask RealityKit
/// to deliver.  This is an observation route only; it is not a production
/// material/admission mode.
public enum Native29WaterUVProbeMode: String, Codable, CaseIterable, Sendable {
    case uv1X
    case normalizedUV0X
}

public enum Native29WaterUVProbeMathError: Error, Equatable, Sendable {
    case nonFiniteInput
    case invalidBarycentric
    case missingAttribute
    case invalidCategoryValue
    case invalidUV0Range
    case invalidRay
    case degenerateTriangle
    case noVisibleHit
    case invalidReference
}

public struct Native29WaterUVProbeRay: Equatable, Sendable {
    public let origin: SIMD3<Float>
    public let direction: SIMD3<Float>

    public init(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        self.origin = origin
        self.direction = direction
    }
}

/// One actual imported triangle. The app creates these values from the
/// retained MeshResource positions, indices, UV0 and exact named UV1 buffers;
/// no source or generated geometry is accepted by this type.
public struct Native29WaterUVProbeTriangle: Equatable, Sendable {
    public let positions: [SIMD3<Float>]
    public let uv0: [SIMD2<Float>]
    public let uv1: [SIMD2<Float>]

    public init(positions: [SIMD3<Float>], uv0: [SIMD2<Float>], uv1: [SIMD2<Float>]) {
        self.positions = positions
        self.uv0 = uv0
        self.uv1 = uv1
    }
}

public struct Native29WaterUVProbeHit: Equatable, Sendable {
    public let triangleIndex: Int
    public let distance: Float
    public let barycentric: SIMD3<Float>

    public init(triangleIndex: Int, distance: Float, barycentric: SIMD3<Float>) {
        self.triangleIndex = triangleIndex
        self.distance = distance
        self.barycentric = barycentric
    }
}

public struct Native29WaterUVProbeReference: Equatable, Sendable {
    public let category: Int
    public let pixels: [SIMD4<Float>]
    public let inFrame: Bool
    public let unoccluded: Bool

    public init(category: Int, pixels: [SIMD4<Float>], inFrame: Bool = true, unoccluded: Bool = true) {
        self.category = category
        self.pixels = pixels
        self.inFrame = inFrame
        self.unoccluded = unoccluded
    }
}

public struct Native29WaterUVProbeComparison: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case pass
        case controlInvalid
        case mismatch
    }

    public let status: Status
    public let expectedCategory: Int
    public let observedCategory: Int?
    public let bestDistance: Float
    public let runnerUpGap: Float

    public init(status: Status, expectedCategory: Int, observedCategory: Int?, bestDistance: Float, runnerUpGap: Float) {
        self.status = status
        self.expectedCategory = expectedCategory
        self.observedCategory = observedCategory
        self.bestDistance = bestDistance
        self.runnerUpGap = runnerUpGap
    }
}

/// Platform-independent Water2 witness math. Category intervals and all
/// tolerances are fixed here before an image is observed.
public enum Native29WaterUVProbeMath {
    public static let categoryCount = 4
    public static let categoryRepresentatives: [Float] = [0.125, 0.375, 0.625, 0.875]
    public static let internalBoundaries: [Float] = [0.25, 0.5, 0.75]
    public static let witnessBoundaryMargin: Float = 1.0 / 64.0
    public static let barycentricInteriorMargin: Float = 1.0 / 64.0
    public static let triangleEpsilon: Float = 1.0e-7
    public static let rayEpsilon: Float = 1.0e-5
    public static let pixelChannelTolerance: Float = 8.0 / 255.0
    public static let runnerUpGapRequirement: Float = 16.0 / 255.0

    public static func normalizedUV0X(_ value: Float, minimum: Float, maximum: Float) throws -> Float {
        guard value.isFinite, minimum.isFinite, maximum.isFinite,
              maximum > minimum else { throw Native29WaterUVProbeMathError.invalidUV0Range }
        let normalized = (value - minimum) / (maximum - minimum)
        guard normalized.isFinite, normalized >= 0, normalized <= 1 else {
            throw Native29WaterUVProbeMathError.invalidCategoryValue
        }
        return normalized
    }

    public static func interpolate(
        mode: Native29WaterUVProbeMode,
        uv0: [SIMD2<Float>]?,
        uv1: [SIMD2<Float>]?,
        barycentric: SIMD3<Float>,
        uv0Minimum: Float? = nil,
        uv0Maximum: Float? = nil
    ) throws -> Float {
        guard [barycentric.x, barycentric.y, barycentric.z].allSatisfy(\.isFinite) else {
            throw Native29WaterUVProbeMathError.nonFiniteInput
        }
        guard barycentric.x >= 0, barycentric.y >= 0, barycentric.z >= 0,
              abs(barycentric.x + barycentric.y + barycentric.z - 1) <= 0.0001 else {
            throw Native29WaterUVProbeMathError.invalidBarycentric
        }
        switch mode {
        case .uv1X:
            guard let values = uv1, values.count == 3 else { throw Native29WaterUVProbeMathError.missingAttribute }
            guard values.flatMap({ [$0.x, $0.y] }).allSatisfy(\.isFinite) else {
                throw Native29WaterUVProbeMathError.nonFiniteInput
            }
            return values[0].x * barycentric.x + values[1].x * barycentric.y + values[2].x * barycentric.z
        case .normalizedUV0X:
            guard let values = uv0, values.count == 3,
                  let uv0Minimum, let uv0Maximum else { throw Native29WaterUVProbeMathError.missingAttribute }
            guard values.flatMap({ [$0.x, $0.y] }).allSatisfy(\.isFinite) else {
                throw Native29WaterUVProbeMathError.nonFiniteInput
            }
            let raw = values[0].x * barycentric.x + values[1].x * barycentric.y + values[2].x * barycentric.z
            return try normalizedUV0X(raw, minimum: uv0Minimum, maximum: uv0Maximum)
        }
    }

    /// Categorizes every finite value in [0, 1] using the fixed half-open
    /// intervals [0,.25), [.25,.5), [.5,.75), [.75,1].
    public static func category(for value: Float) throws -> Int {
        guard value.isFinite, value >= 0, value <= 1 else {
            throw Native29WaterUVProbeMathError.invalidCategoryValue
        }
        if value < 0.25 { return 0 }
        if value < 0.5 { return 1 }
        if value < 0.75 { return 2 }
        return 3
    }

    /// CPU witnesses are chosen with a fixed margin from internal category
    /// boundaries. Endpoints 0 and 1 are valid and need no extra margin.
    public static func witnessCategory(for value: Float) throws -> Int {
        let category = try category(for: value)
        guard internalBoundaries.allSatisfy({ abs(value - $0) >= witnessBoundaryMargin }) else {
            throw Native29WaterUVProbeMathError.invalidCategoryValue
        }
        return category
    }

    public static func referenceValue(for category: Int) throws -> Float {
        guard categoryRepresentatives.indices.contains(category) else {
            throw Native29WaterUVProbeMathError.invalidCategoryValue
        }
        return categoryRepresentatives[category]
    }

    public static func intersect(
        ray: Native29WaterUVProbeRay,
        triangle: Native29WaterUVProbeTriangle,
        triangleIndex: Int,
        interiorMargin: Float = barycentricInteriorMargin
    ) throws -> Native29WaterUVProbeHit? {
        guard triangle.positions.count == 3, triangle.uv0.count == 3, triangle.uv1.count == 3 else {
            throw Native29WaterUVProbeMathError.missingAttribute
        }
        let values = [ray.origin.x, ray.origin.y, ray.origin.z,
                      ray.direction.x, ray.direction.y, ray.direction.z]
            + triangle.positions.flatMap { [$0.x, $0.y, $0.z] }
        guard values.allSatisfy(\.isFinite) else { throw Native29WaterUVProbeMathError.nonFiniteInput }
        guard interiorMargin >= 0, interiorMargin < 1.0 / 3.0 else { throw Native29WaterUVProbeMathError.invalidBarycentric }
        let edge1 = triangle.positions[1] - triangle.positions[0]
        let edge2 = triangle.positions[2] - triangle.positions[0]
        // Canonical Möller–Trumbore ordering. The same p/q vectors are used
        // for every numerator so the determinant sign cannot disagree with
        // u, v, or t for a front-facing or back-facing triangle.
        let pVector = cross(ray.direction, edge2)
        let determinant = dot(edge1, pVector)
        guard determinant.isFinite else { throw Native29WaterUVProbeMathError.nonFiniteInput }
        guard abs(determinant) > triangleEpsilon else { throw Native29WaterUVProbeMathError.degenerateTriangle }
        let inverse = 1 / determinant
        let offset = ray.origin - triangle.positions[0]
        let u = dot(offset, pVector) * inverse
        let qVector = cross(offset, edge1)
        let v = dot(ray.direction, qVector) * inverse
        let w = 1 - u - v
        guard u >= interiorMargin, v >= interiorMargin, w >= interiorMargin,
              u <= 1 - interiorMargin, v <= 1 - interiorMargin, w <= 1 - interiorMargin else {
            return nil
        }
        let distance = dot(edge2, qVector) * inverse
        guard distance.isFinite, distance > rayEpsilon else { return nil }
        return Native29WaterUVProbeHit(triangleIndex: triangleIndex, distance: distance,
                                       barycentric: SIMD3(w, u, v))
    }

    public static func nearestHit(
        ray: Native29WaterUVProbeRay,
        triangles: [Native29WaterUVProbeTriangle],
        interiorMargin: Float = barycentricInteriorMargin
    ) throws -> Native29WaterUVProbeHit {
        guard [ray.origin.x, ray.origin.y, ray.origin.z,
               ray.direction.x, ray.direction.y, ray.direction.z].allSatisfy(\.isFinite),
              simd_length_squared(ray.direction) > triangleEpsilon else {
            throw Native29WaterUVProbeMathError.invalidRay
        }
        guard interiorMargin >= 0, interiorMargin < 1.0 / 3.0 else {
            throw Native29WaterUVProbeMathError.invalidBarycentric
        }
        var nearest: Native29WaterUVProbeHit?
        for (index, triangle) in triangles.enumerated() {
            let hit: Native29WaterUVProbeHit?
            do {
                // Select visibility by the nearest geometric intersection
                // first. Applying the witness interior margin here would let
                // a farther triangle show through a nearer edge hit.
                hit = try intersect(ray: ray, triangle: triangle,
                                    triangleIndex: index, interiorMargin: 0)
            } catch Native29WaterUVProbeMathError.degenerateTriangle {
                // Imported meshes may retain zero-area source faces. They do
                // not make an otherwise valid ray invalid; skip them while
                // preserving a typed noVisibleHit result when nothing else
                // intersects.
                continue
            }
            guard let hit else { continue }
            if nearest == nil || hit.distance < nearest!.distance { nearest = hit }
        }
        guard let nearest else { throw Native29WaterUVProbeMathError.noVisibleHit }
        let barycentric = nearest.barycentric
        guard barycentric.x >= interiorMargin, barycentric.y >= interiorMargin, barycentric.z >= interiorMargin,
              barycentric.x <= 1 - interiorMargin, barycentric.y <= 1 - interiorMargin,
              barycentric.z <= 1 - interiorMargin else {
            // A nearest edge/vertex hit is geometrically visible but cannot
            // provide a stable interior witness. Do not fall through to a
            // farther surface.
            throw Native29WaterUVProbeMathError.noVisibleHit
        }
        return nearest
    }

    public static func expectedCategory(
        mode: Native29WaterUVProbeMode,
        hit: Native29WaterUVProbeHit,
        triangle: Native29WaterUVProbeTriangle,
        uv0Minimum: Float,
        uv0Maximum: Float
    ) throws -> Int {
        let value = try interpolate(mode: mode,
                                    uv0: [triangle.uv0[0], triangle.uv0[1], triangle.uv0[2]],
                                    uv1: [triangle.uv1[0], triangle.uv1[1], triangle.uv1[2]],
                                    barycentric: hit.barycentric,
                                    uv0Minimum: uv0Minimum,
                                    uv0Maximum: uv0Maximum)
        return try witnessCategory(for: value)
    }

    /// Validates the contemporaneous unlit reference controls before any
    /// witness is classified. This keeps a bad/occluded/unstable control in
    /// the typed control-invalid bucket instead of relabeling it as a shader
    /// binding mismatch.
    public static func validateReferences(_ references: [Native29WaterUVProbeReference]) throws {
        guard references.count == categoryCount,
              references.allSatisfy({ $0.inFrame && $0.unoccluded && !$0.pixels.isEmpty }),
              Set(references.map(\.category)) == Set(0..<categoryCount) else {
            throw Native29WaterUVProbeMathError.invalidReference
        }
        var means: [Float] = []
        means.reserveCapacity(categoryCount)
        for reference in references.sorted(by: { $0.category < $1.category }) {
            var channelSums = SIMD4<Float>(repeating: 0)
            var channelMins = SIMD4<Float>(repeating: Float.greatestFiniteMagnitude)
            var channelMaxes = SIMD4<Float>(repeating: -Float.greatestFiniteMagnitude)
            for pixel in reference.pixels {
                let channels = [pixel.x, pixel.y, pixel.z, pixel.w]
                guard channels.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 }) else {
                    throw Native29WaterUVProbeMathError.invalidReference
                }
                guard pixel.w >= 1 - pixelChannelTolerance,
                      max(pixel.x, max(pixel.y, pixel.z)) - min(pixel.x, min(pixel.y, pixel.z)) <= pixelChannelTolerance else {
                    throw Native29WaterUVProbeMathError.invalidReference
                }
                for channel in 0..<4 {
                    channelSums[channel] += pixel[channel]
                    channelMins[channel] = min(channelMins[channel], pixel[channel])
                    channelMaxes[channel] = max(channelMaxes[channel], pixel[channel])
                }
            }
            guard (0..<4).allSatisfy({ channelMaxes[$0] - channelMins[$0] <= pixelChannelTolerance }) else {
                throw Native29WaterUVProbeMathError.invalidReference
            }
            means.append((channelSums.x + channelSums.y + channelSums.z) / Float(reference.pixels.count * 3))
        }
        guard zip(means, means.dropFirst()).allSatisfy({ current, next in
            next > current && next - current >= runnerUpGapRequirement
        }) else {
            throw Native29WaterUVProbeMathError.invalidReference
        }
    }

    public static func compare(
        measured: [SIMD4<Float>],
        references: [Native29WaterUVProbeReference],
        expectedCategory: Int
    ) throws -> Native29WaterUVProbeComparison {
        try validateReferences(references)
        guard !measured.isEmpty,
              categoryRepresentatives.indices.contains(expectedCategory),
              measured.allSatisfy({ [$0.x, $0.y, $0.z, $0.w].allSatisfy(\.isFinite) }),
              references.flatMap(\.pixels).allSatisfy({ [$0.x, $0.y, $0.z, $0.w].allSatisfy(\.isFinite) }) else {
            throw Native29WaterUVProbeMathError.invalidReference
        }
        func median(_ values: [Float]) -> Float {
            let sorted = values.sorted()
            return sorted[sorted.count / 2]
        }
        let measuredMedian = SIMD3(median(measured.map(\.x)), median(measured.map(\.y)), median(measured.map(\.z)))
        let distances: [(Int, Float)] = references.map { reference in
            let color = SIMD3(median(reference.pixels.map(\.x)), median(reference.pixels.map(\.y)), median(reference.pixels.map(\.z)))
            return (reference.category, max(abs(measuredMedian.x - color.x),
                                            max(abs(measuredMedian.y - color.y), abs(measuredMedian.z - color.z))))
        }.sorted { $0.1 < $1.1 }
        let best = distances[0]
        let runnerUp = distances[1]
        let gap = runnerUp.1 - best.1
        let status: Native29WaterUVProbeComparison.Status =
            best.0 == expectedCategory && best.1 <= pixelChannelTolerance && gap >= runnerUpGapRequirement
                ? .pass : .mismatch
        return Native29WaterUVProbeComparison(status: status, expectedCategory: expectedCategory,
                                               observedCategory: best.0, bestDistance: best.1, runnerUpGap: gap)
    }

    private static func dot(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> Float {
        lhs.x * rhs.x + lhs.y * rhs.y + lhs.z * rhs.z
    }

    private static func cross(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(lhs.y * rhs.z - lhs.z * rhs.y,
              lhs.z * rhs.x - lhs.x * rhs.z,
              lhs.x * rhs.y - lhs.y * rhs.x)
    }
}
