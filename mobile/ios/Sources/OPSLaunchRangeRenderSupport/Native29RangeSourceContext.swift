// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import CryptoKit
import OPSLaunchCore

/// Immutable identity for the exact visual/physics pair used by Native29.
/// Camera and geometry provenance intentionally remain distinct source hashes:
/// a valid pass-29 join is not required to make those source files identical.
public struct Native29RangeContextIdentity: Equatable, Hashable, Sendable {
    public let visualManifestSHA256: String
    public let physicsSHA256: String
    public let geometrySourceSHA256: String
    public let cameraSourceSHA256: String
    public let visualSceneID: String
    public let physicsSceneID: String

    public init(visualManifestSHA256: String,
                physicsSHA256: String,
                geometrySourceSHA256: String,
                cameraSourceSHA256: String,
                visualSceneID: String,
                physicsSceneID: String) {
        self.visualManifestSHA256 = visualManifestSHA256.lowercased()
        self.physicsSHA256 = physicsSHA256.lowercased()
        self.geometrySourceSHA256 = geometrySourceSHA256.lowercased()
        self.cameraSourceSHA256 = cameraSourceSHA256.lowercased()
        self.visualSceneID = visualSceneID
        self.physicsSceneID = physicsSceneID
    }

    public var composite: String {
        [visualManifestSHA256, physicsSHA256, geometrySourceSHA256,
         cameraSourceSHA256, visualSceneID, physicsSceneID].joined(separator: "|")
    }
}

public enum Native29RangeSourceContextError: Error, Equatable, Sendable {
    case missingRoot
    case missingManifest
    case missingPhysics(String)
    case manifestHashMismatch(expected: String, actual: String)
    case physicsHashMismatch(expected: String, actual: String)
    case invalidManifest(String)
    case invalidPhysics(String)
    case sourceIdentityMismatch(String)
}

/// The one decoded source pair shared by target selection, shot analysis and
/// the baked renderer.  The package root is a path string so this value can be
/// safely returned from a detached loader without carrying a main-actor URL
/// or an open file handle.
public struct Native29RangeSourceContext: Equatable, @unchecked Sendable {
    public static let visualManifestSHA256 = "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b"
    public static let physicsSHA256 = "585fbb1d09e0b82b93f84d85833909c79a481dfd5d053a4697dc2d98104132df"
    public static let geometrySourceSHA256 = "d81499809097b81f1a5435363219fb413defd136f0c68c619debbbc3f85800a4"
    public static let cameraSourceSHA256 = "1e36259f1cd9274bdb4ea2816e9307803d73bd0edd8315107b32a5b228bcbdb7"

    public let rootPath: String
    public let visualManifest: RangeBakedAssetManifest
    public let sceneManifest: RangeSceneManifest
    public let visualManifestSHA256: String
    public let physicsSHA256: String
    public let identity: Native29RangeContextIdentity

    public init(rootPath: String,
                visualManifest: RangeBakedAssetManifest,
                sceneManifest: RangeSceneManifest,
                visualManifestSHA256: String = Native29RangeSourceContext.visualManifestSHA256,
                physicsSHA256: String = Native29RangeSourceContext.physicsSHA256,
                geometrySourceSHA256: String = Native29RangeSourceContext.geometrySourceSHA256,
                cameraSourceSHA256: String = Native29RangeSourceContext.cameraSourceSHA256) {
        self.rootPath = rootPath
        self.visualManifest = visualManifest
        self.sceneManifest = sceneManifest
        self.visualManifestSHA256 = visualManifestSHA256.lowercased()
        self.physicsSHA256 = physicsSHA256.lowercased()
        self.identity = Native29RangeContextIdentity(
            visualManifestSHA256: visualManifestSHA256,
            physicsSHA256: physicsSHA256,
            geometrySourceSHA256: geometrySourceSHA256,
            cameraSourceSHA256: cameraSourceSHA256,
            visualSceneID: visualManifest.sceneID,
            physicsSceneID: sceneManifest.id)
    }

    /// A tiny in-memory visual envelope for portable shot-analysis tests. It
    /// is internal and never reachable by the app loader.
    internal static func fixture(scene: RangeSceneManifest) -> Self {
        let cameras = scene.cameraPresets.prefix(5).map { preset in
            let family: String
            switch preset.id {
            case "camera.tee": family = "tee"
            case "camera.follow": family = "followBall"
            case "camera.landing": family = "landing"
            case "camera.overhead": family = "overhead"
            default: family = preset.id.hasPrefix("camera.hole") ? "hole" : preset.id
            }
            return RangeBakedCameraPreset(
                id: preset.id,
                family: family,
                positionRealityKit: preset.positionMeters,
                lookAtRealityKit: preset.lookAtMeters,
                verticalFOVDegrees: preset.fieldOfViewDegrees)
        }
        let visual = RangeBakedAssetManifest(
            sceneID: scene.id,
            source: RangeBakedSourceReceipt(blendSHA256: geometrySourceSHA256,
                                            assetFileCount: 1,
                                            assetTotalBytes: 1),
            visualCoordinateSystem: "realityKitYUp",
            metersPerUnit: 1,
            axisTransformApplied: true,
            resources: [], materials: [], prototypes: [], cells: [],
            profiles: [
                RangeBakedQualityProfile(id: "performance", preloadHorizonSeconds: 1.5, warmCacheLimitBytes: 1, textureTier: "fixture"),
                RangeBakedQualityProfile(id: "balanced", preloadHorizonSeconds: 1.5, warmCacheLimitBytes: 1, textureTier: "fixture"),
                RangeBakedQualityProfile(id: "quality", preloadHorizonSeconds: 1.5, warmCacheLimitBytes: 1, textureTier: "fixture")
            ], cameraPresets: cameras,
            anchorsOPS: [RangeBakedAnchor(id: "tee", positionOPS: scene.launchAnchor.groundPositionMeters)],
            physicsScenePath: "physics/range_scene_native29.json")
        return Self(rootPath: "fixture://native29",
                    visualManifest: visual,
                    sceneManifest: scene,
                    visualManifestSHA256: "fixture-visual",
                    physicsSHA256: "fixture-physics")
    }

    public static func loadOffMain(rootPath: String) async -> Result<Self, Error> {
        let worker = Task.detached(priority: .userInitiated) {
            () -> Result<Self, Error> in
            do {
                try Task.checkCancellation()
                let context = try load(rootURL: URL(fileURLWithPath: rootPath, isDirectory: true))
                try Task.checkCancellation()
                return .success(context)
            } catch {
                return .failure(error)
            }
        }
        return await withTaskCancellationHandler(operation: {
            await worker.value
        }, onCancel: {
            worker.cancel()
        })
    }

    public static func load(rootURL: URL) throws -> Self {
        try load(rootURL: rootURL,
                 expectedVisualManifestSHA256: visualManifestSHA256,
                 expectedPhysicsSHA256: physicsSHA256,
                 expectedGeometrySourceSHA256: geometrySourceSHA256)
    }

    /// Testable seam for validating changed, schema-valid fixture bytes while
    /// production keeps the immutable v58 pins above. The caller must supply
    /// the exact expected hashes for that fixture; there is no production
    /// fallback that derives a pin from bytes it just loaded.
    internal static func load(rootURL: URL,
                              expectedVisualManifestSHA256: String,
                              expectedPhysicsSHA256: String,
                              expectedGeometrySourceSHA256: String = geometrySourceSHA256) throws -> Self {
        guard rootURL.isFileURL else { throw Native29RangeSourceContextError.missingRoot }
        let manifestURL = rootURL.appendingPathComponent("mobile_manifest.json")
        let manifestData: Data
        do { manifestData = try Data(contentsOf: manifestURL, options: [.mappedIfSafe]) }
        catch { throw Native29RangeSourceContextError.missingManifest }
        let manifestDigest = SHA256.hex(manifestData)
        guard manifestDigest == expectedVisualManifestSHA256.lowercased() else {
            throw Native29RangeSourceContextError.manifestHashMismatch(expected: expectedVisualManifestSHA256, actual: manifestDigest)
        }
        let visual: RangeBakedAssetManifest
        do {
            visual = try JSONDecoder().decode(RangeBakedAssetManifest.self, from: manifestData).validated()
        } catch {
            throw Native29RangeSourceContextError.invalidManifest(String(describing: error))
        }
        let physicsURL = rootURL.appendingPathComponent(visual.physicsScenePath)
        let physicsData: Data
        do { physicsData = try Data(contentsOf: physicsURL, options: [.mappedIfSafe]) }
        catch { throw Native29RangeSourceContextError.missingPhysics(visual.physicsScenePath) }
        let physicsDigest = SHA256.hex(physicsData)
        guard physicsDigest == expectedPhysicsSHA256.lowercased() else {
            throw Native29RangeSourceContextError.physicsHashMismatch(expected: expectedPhysicsSHA256, actual: physicsDigest)
        }
        let scene: RangeSceneManifest
        do { scene = try Native29RangeScene.decode(data: physicsData) }
        catch { throw Native29RangeSourceContextError.invalidPhysics(String(describing: error)) }
        guard visual.physicsScenePath == "physics/range_scene_native29.json",
              visual.source.blendSHA256.caseInsensitiveCompare(expectedGeometrySourceSHA256) == .orderedSame,
              scene.id == "ops-private-range-pass29-native29",
              scene.cameraPresets.count >= 5 else {
            throw Native29RangeSourceContextError.sourceIdentityMismatch("manifest/physics composite provenance")
        }
        return Self(rootPath: rootURL.path,
                    visualManifest: visual,
                    sceneManifest: scene,
                    visualManifestSHA256: manifestDigest,
                    physicsSHA256: physicsDigest)
    }
}

/// Main-actor UI boundaries must not carry the decoded manifest/physics value
/// as a SwiftUI-comparable field. Keep the immutable payload behind one
/// reference and expose only its authenticated identity and monotonic
/// replacement revision to the boundary.
public final class Native29RangeSourceContextReference {
    public private(set) var value: Native29RangeSourceContext?
    public private(set) var identity: Native29RangeContextIdentity?
    public private(set) var revision: UInt64 = 0

    public init(_ value: Native29RangeSourceContext? = nil) {
        self.value = value
        self.identity = value?.identity
    }

    @discardableResult
    public func replace(_ value: Native29RangeSourceContext?) -> Bool {
        let nextIdentity = value?.identity
        self.value = value
        guard identity != nextIdentity else { return false }
        identity = nextIdentity
        revision &+= 1
        return true
    }
}

private enum SHA256 {
    static func hex(_ data: Data) -> String {
        let digest = CryptoKit.SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
