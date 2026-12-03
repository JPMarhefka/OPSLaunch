// SPDX-License-Identifier: AGPL-3.0-or-later

import CryptoKit
import Foundation

/// Renderer-neutral values for the first Blender v58 experiment. This file
/// deliberately contains the sealed provenance and fixed-Tee identity only;
/// it does not describe a production scene or authorize runtime replacement.
public struct BlenderTeeVector2: Codable, Equatable, Hashable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct BlenderTeeVector3: Codable, Equatable, Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = BlenderTeeVector3(x: 0, y: 0, z: 0)
}

public struct BlenderTeeNormalizedPoint: Codable, Equatable, Hashable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    /// The receipt's `v` is bottom-origin. ImageIO/Metal display surfaces use
    /// top-origin rows, so callers must opt into this conversion explicitly.
    public var topOriginY: Double { 1 - y }
}

public struct BlenderTeeViewport: Codable, Equatable, Hashable, Sendable {
    public var width: Int
    public var height: Int
    public var pixelAspectX: Double
    public var pixelAspectY: Double

    public init(width: Int, height: Int, pixelAspectX: Double, pixelAspectY: Double) {
        self.width = width
        self.height = height
        self.pixelAspectX = pixelAspectX
        self.pixelAspectY = pixelAspectY
    }

    public var aspect: Double {
        guard height > 0, pixelAspectY > 0 else { return .nan }
        return (Double(width) * pixelAspectX) / (Double(height) * pixelAspectY)
    }

    public var pixelAspect: Double {
        guard pixelAspectY != 0 else { return .nan }
        return pixelAspectX / pixelAspectY
    }
}

public struct BlenderTeeProjection: Codable, Equatable, Hashable, Sendable {
    public let matrixWorld: [Double]
    public let matrixSHA256: String
    public let viewport: BlenderTeeViewport
    public let clipStart: Double
    public let clipEnd: Double
    public let viewFrameUnitCorners: [BlenderTeeVector2]

    public init(matrixWorld: [Double], matrixSHA256: String, viewport: BlenderTeeViewport,
                clipStart: Double, clipEnd: Double, viewFrameUnitCorners: [BlenderTeeVector2]) {
        self.matrixWorld = matrixWorld
        self.matrixSHA256 = matrixSHA256
        self.viewport = viewport
        self.clipStart = clipStart
        self.clipEnd = clipEnd
        self.viewFrameUnitCorners = viewFrameUnitCorners
    }

    public var horizontalHalfFrame: Double {
        guard viewFrameUnitCorners.count == 4 else { return .nan }
        return abs(viewFrameUnitCorners[0].x)
    }

    public var verticalHalfFrame: Double {
        guard viewFrameUnitCorners.count == 4 else { return .nan }
        return abs(viewFrameUnitCorners[0].y)
    }

    /// Hashes every authored projection input that affects a pixel ray. The
    /// matrix digest alone is insufficient because the receipt also binds the
    /// viewport, clip range, pixel aspect, and supplied frame corners.
    public var identitySHA256: String {
        let corners = viewFrameUnitCorners.map { "\($0.x),\($0.y)" }.joined(separator: ";")
        let matrix = matrixWorld.map { String($0) }.joined(separator: ",")
        let canonical = [
            "matrixSHA256=\(matrixSHA256)",
            "matrixWorld=\(matrix)",
            "viewport=\(viewport.width)x\(viewport.height)",
            "pixelAspect=\(viewport.pixelAspectX):\(viewport.pixelAspectY)",
            "clip=\(clipStart)..\(clipEnd)",
            "frame=\(corners)"
        ].joined(separator: "|")
        return SHA256.hash(data: Data(canonical.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// Converts the authored Blender camera matrix into camera-local space.
    /// The matrix is orthonormal for this receipt, so the inverse rotation is
    /// its transpose; no guessed FOV or reconstructed orientation is used.
    public func cameraLocal(of world: BlenderTeeVector3) -> BlenderTeeVector3? {
        guard matrixWorld.count == 16 else { return nil }
        let dx = world.x - matrixWorld[3]
        let dy = world.y - matrixWorld[7]
        let dz = world.z - matrixWorld[11]
        return BlenderTeeVector3(
            x: matrixWorld[0] * dx + matrixWorld[4] * dy + matrixWorld[8] * dz,
            y: matrixWorld[1] * dx + matrixWorld[5] * dy + matrixWorld[9] * dz,
            z: matrixWorld[2] * dx + matrixWorld[6] * dy + matrixWorld[10] * dz
        )
    }

    /// Projects into the receipt's normalized coordinates. Blender's receipt
    /// uses bottom-origin `v`; display code must use `topOriginY` when it
    /// overlays an ImageIO/Metal surface. This is an aspect-preserving
    /// contract, not a display fit.
    public func project(_ world: BlenderTeeVector3) -> BlenderTeeNormalizedPoint? {
        guard let local = cameraLocal(of: world), local.z < -clipStart,
              horizontalHalfFrame.isFinite, verticalHalfFrame.isFinite,
              horizontalHalfFrame > 0, verticalHalfFrame > 0 else { return nil }
        let cameraZ = -local.z
        guard cameraZ <= clipEnd else { return nil }
        let u = 0.5 + local.x / (cameraZ * horizontalHalfFrame * 2)
        let v = 0.5 + local.y / (cameraZ * verticalHalfFrame * 2)
        guard u.isFinite, v.isFinite else { return nil }
        return BlenderTeeNormalizedPoint(x: u, y: v)
    }

    /// Returns the normalized camera ray for a receipt bottom-origin UV.
    public func rayDirection(for uv: BlenderTeeNormalizedPoint) -> BlenderTeeVector3? {
        guard horizontalHalfFrame.isFinite, verticalHalfFrame.isFinite,
              horizontalHalfFrame > 0, verticalHalfFrame > 0 else { return nil }
        let raw = BlenderTeeVector3(
            x: (uv.x - 0.5) * horizontalHalfFrame * 2,
            y: (uv.y - 0.5) * verticalHalfFrame * 2,
            z: -1
        )
        let length = sqrt(raw.x * raw.x + raw.y * raw.y + raw.z * raw.z)
        guard length.isFinite, length > 0 else { return nil }
        return BlenderTeeVector3(x: raw.x / length, y: raw.y / length, z: raw.z / length)
    }

    public func rayDirection(forTopOrigin uv: BlenderTeeNormalizedPoint) -> BlenderTeeVector3? {
        rayDirection(for: BlenderTeeNormalizedPoint(x: uv.x, y: uv.topOriginY))
    }

    public func cameraZ(of world: BlenderTeeVector3) -> Double? {
        guard let local = cameraLocal(of: world), local.z < -clipStart, -local.z <= clipEnd else { return nil }
        return -local.z
    }
}

public enum BlenderTeeResourceSemantic: String, Codable, Equatable, Hashable, Sendable {
    case referencePNG
    case sceneLinearColor
    case cameraZ
}

public struct BlenderTeeResource: Codable, Equatable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let byteCount: Int
    public let dimensions: BlenderTeeViewport
    public let channels: Int
    public let semantic: BlenderTeeResourceSemantic
    public let cameraZSentinel: Double?

    public init(path: String, sha256: String, byteCount: Int, dimensions: BlenderTeeViewport,
                channels: Int, semantic: BlenderTeeResourceSemantic, cameraZSentinel: Double? = nil) {
        self.path = path
        self.sha256 = sha256
        self.byteCount = byteCount
        self.dimensions = dimensions
        self.channels = channels
        self.semantic = semantic
        self.cameraZSentinel = cameraZSentinel
    }
}

public struct BlenderTeeResourcePair: Equatable, Sendable {
    public let reference: BlenderTeeResource
    public let color: BlenderTeeResource
    public let depth: BlenderTeeResource

    public init(reference: BlenderTeeResource, color: BlenderTeeResource, depth: BlenderTeeResource) throws {
        guard reference.semantic == .referencePNG,
              color.semantic == .sceneLinearColor,
              depth.semantic == .cameraZ else { throw BlenderTeeAdmissionError.resourceSemanticMismatch }
        guard reference.dimensions == color.dimensions, color.dimensions == depth.dimensions else {
            throw BlenderTeeAdmissionError.resourceDimensionsMismatch
        }
        guard color.channels == 4, depth.channels == 1 else {
            throw BlenderTeeAdmissionError.resourceChannelMismatch
        }
        guard depth.cameraZSentinel == 1_000_000_000 else {
            throw BlenderTeeAdmissionError.invalidDepthSentinel
        }
        self.reference = reference
        self.color = color
        self.depth = depth
    }
}

public struct BlenderTeeManifestIdentity: Codable, Equatable, Hashable, Sendable {
    public let path: String
    public let sha256: String
    public let generation: String

    public init(path: String, sha256: String, generation: String) {
        self.path = path
        self.sha256 = sha256
        self.generation = generation
    }
}

public struct BlenderTeeCameraIdentity: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let sourceSHA256: String
    public let projection: BlenderTeeProjection

    public init(id: String, sourceSHA256: String, projection: BlenderTeeProjection) {
        self.id = id
        self.sourceSHA256 = sourceSHA256
        self.projection = projection
    }
}

public enum BlenderTeeDiagnosticMode: String, Codable, CaseIterable, Hashable, Sendable {
    case referencePNG
    case sceneLinearEXR
    case cameraZDepthEXR
    case occlusionProbe
}

public struct BlenderTeeAdmissionKey: Codable, Equatable, Hashable, Sendable {
    public var cameraID: String
    public var targetState: String
    public var cameraSourceSHA256: String
    public var cameraMatrixSHA256: String
    public var projectionHash: String
    public var viewport: BlenderTeeViewport
    public var sourceManifestGeneration: String
    public var sourceManifestSHA256: String
    public var authoredStaticSceneState: String
    public var frame: Int
    /// The source receipt does not qualify a procedural seed. `nil` is
    /// intentional: a guessed seed must never become an admission fact.
    public var seed: UInt64?
    public var ballExclusionPolicy: String
    public var mode: BlenderTeeDiagnosticMode

    public init(cameraID: String, targetState: String, cameraSourceSHA256: String, cameraMatrixSHA256: String, projectionHash: String,
                viewport: BlenderTeeViewport, sourceManifestGeneration: String, sourceManifestSHA256: String,
                authoredStaticSceneState: String, frame: Int, seed: UInt64?, ballExclusionPolicy: String,
                mode: BlenderTeeDiagnosticMode) {
        self.cameraID = cameraID
        self.targetState = targetState
        self.cameraSourceSHA256 = cameraSourceSHA256
        self.cameraMatrixSHA256 = cameraMatrixSHA256
        self.projectionHash = projectionHash
        self.viewport = viewport
        self.sourceManifestGeneration = sourceManifestGeneration
        self.sourceManifestSHA256 = sourceManifestSHA256
        self.authoredStaticSceneState = authoredStaticSceneState
        self.frame = frame
        self.seed = seed
        self.ballExclusionPolicy = ballExclusionPolicy
        self.mode = mode
    }

    public var isExactTee: Bool {
        cameraID == "camera.tee" && targetState == "tee.fixed" && mode == .occlusionProbe
    }
}

public enum BlenderTeeAdmissionError: Error, Equatable, Sendable {
    case unsupportedManifest
    case dynamicCameraExcluded
    case targetStateMismatch
    case viewportMismatch
    case projectionMismatch
    case sourceMismatch
    case staticSceneMismatch
    case modeMismatch
    case resourceSemanticMismatch
    case resourceDimensionsMismatch
    case resourceChannelMismatch
    case invalidDepthSentinel
    case incompletePair
}

public struct BlenderTeeDiagnosticContract: Codable, Equatable, Sendable {
    public let admissionAuthorized: Bool
    public let defaultManifest: BlenderTeeManifestIdentity
    public let camera: BlenderTeeCameraIdentity
    public let staticSceneState: String
    public let ballExclusionPolicy: String
    public let requiredResources: [BlenderTeeResource]

    public init(admissionAuthorized: Bool, defaultManifest: BlenderTeeManifestIdentity,
                camera: BlenderTeeCameraIdentity, staticSceneState: String,
                ballExclusionPolicy: String, requiredResources: [BlenderTeeResource]) {
        self.admissionAuthorized = admissionAuthorized
        self.defaultManifest = defaultManifest
        self.camera = camera
        self.staticSceneState = staticSceneState
        self.ballExclusionPolicy = ballExclusionPolicy
        self.requiredResources = requiredResources
    }

    public var admissionKey: BlenderTeeAdmissionKey {
        BlenderTeeAdmissionKey(cameraID: camera.id, targetState: "tee.fixed",
                               cameraSourceSHA256: camera.sourceSHA256,
                               cameraMatrixSHA256: camera.projection.matrixSHA256,
                               projectionHash: camera.projection.identitySHA256,
                               viewport: camera.projection.viewport,
                               sourceManifestGeneration: defaultManifest.generation,
                               sourceManifestSHA256: defaultManifest.sha256,
                               authoredStaticSceneState: staticSceneState, frame: 1, seed: nil,
                               ballExclusionPolicy: ballExclusionPolicy, mode: .occlusionProbe)
    }

    public func requiredPair() throws -> BlenderTeeResourcePair {
        guard let reference = requiredResources.first(where: { $0.semantic == .referencePNG }),
              let color = requiredResources.first(where: { $0.semantic == .sceneLinearColor }),
              let depth = requiredResources.first(where: { $0.semantic == .cameraZ }) else {
            throw BlenderTeeAdmissionError.incompletePair
        }
        return try BlenderTeeResourcePair(reference: reference, color: color, depth: depth)
    }

    public func validate(key: BlenderTeeAdmissionKey) throws {
        guard key.sourceManifestSHA256 == defaultManifest.sha256,
              key.sourceManifestGeneration == defaultManifest.generation else { throw BlenderTeeAdmissionError.unsupportedManifest }
        guard key.cameraID == camera.id else { throw BlenderTeeAdmissionError.dynamicCameraExcluded }
        guard key.cameraSourceSHA256 == camera.sourceSHA256 else { throw BlenderTeeAdmissionError.sourceMismatch }
        guard key.targetState == "tee.fixed" else { throw BlenderTeeAdmissionError.targetStateMismatch }
        guard key.viewport == camera.projection.viewport else { throw BlenderTeeAdmissionError.viewportMismatch }
        guard key.cameraMatrixSHA256 == camera.projection.matrixSHA256,
              key.projectionHash == camera.projection.identitySHA256 else { throw BlenderTeeAdmissionError.projectionMismatch }
        guard key.authoredStaticSceneState == staticSceneState,
              key.ballExclusionPolicy == ballExclusionPolicy,
              key.frame == 1, key.seed == nil else { throw BlenderTeeAdmissionError.staticSceneMismatch }
        guard key.mode == .occlusionProbe else { throw BlenderTeeAdmissionError.modeMismatch }
    }

    /// Validates both the authored admission key and the physical diagnostic
    /// presentation identity. A fitted drawable must fail this boundary even
    /// when its cached authored key is otherwise valid.
    public func validate(token: BlenderTeePresentationToken) throws {
        try validate(key: token.key)
        guard token.presentationMode == .occlusionProbe else { throw BlenderTeeAdmissionError.modeMismatch }
        guard token.presentationViewport == camera.projection.viewport else {
            throw BlenderTeeAdmissionError.viewportMismatch
        }
    }

    public static let diagnosticDefault: BlenderTeeDiagnosticContract = {
        let viewport = BlenderTeeViewport(width: 2622, height: 1206, pixelAspectX: 1, pixelAspectY: 1)
        let projection = BlenderTeeProjection(
            matrixWorld: [
                -1.6292068494294654e-7, 0.015838036313652992, -0.9998745918273926, -17.600000381469727,
                -1.0, -3.2613979072948496e-8, 1.6242451295056526e-7, 0,
                -3.003740189910786e-8, 0.9998745918273926, 0.015838036313652992, 1.7000000476837158,
                0, 0, 0, 1
            ],
            matrixSHA256: "4678cafa2224dbb28f7141306654f1dbe19c5ed52a8349017c56112a63b5cc69",
            viewport: viewport, clipStart: 0.029999999329447746, clipEnd: 2000,
            viewFrameUnitCorners: [
                BlenderTeeVector2(x: 0.4402611799998957, y: 0.2025000033795834),
                BlenderTeeVector2(x: 0.4402611799998957, y: -0.2025000033795834),
                BlenderTeeVector2(x: -0.4402611799998957, y: -0.2025000033795834),
                BlenderTeeVector2(x: -0.4402611799998957, y: 0.2025000033795834)
            ]
        )
        return BlenderTeeDiagnosticContract(
            admissionAuthorized: false,
            defaultManifest: BlenderTeeManifestIdentity(
                path: "package/mobile_manifest.json",
                sha256: "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b",
                generation: "v47-sealed-default"
            ),
            camera: BlenderTeeCameraIdentity(
                id: "camera.tee",
                sourceSHA256: "1e36259f1cd9274bdb4ea2816e9307803d73bd0edd8315107b32a5b228bcbdb7",
                projection: projection
            ),
            staticSceneState: "World|lights:Fill_Area,Jacaranda_Fill,Rim_Area,Sun_Daylight|view:AgX|exposure:1|filmTransparent:false|seed:unqualified",
            ballExclusionPolicy: "Shot_Teed_Ball excluded from static export; dynamic sphere probe only",
            requiredResources: [
                BlenderTeeResource(path: "BlenderTeeReference.png", sha256: "b2712b57dbbcfdcfa506a64801344aabac208cbf8b688861f9d1797dd8be7247", byteCount: 14914180, dimensions: viewport, channels: 4, semantic: .referencePNG),
                BlenderTeeResource(path: "BlenderTeeColor.exr", sha256: "4a154c96459503a40831f781145a297e5543cf7ff654f6a1b44bc1f98dc76ae0", byteCount: 13133430, dimensions: viewport, channels: 4, semantic: .sceneLinearColor),
                BlenderTeeResource(path: "BlenderTeeDepth.exr", sha256: "3a5d4b5df4ad8838a744173ce99fb5c162f4685353a070db370a311fc269e861", byteCount: 12668644, dimensions: viewport, channels: 1, semantic: .cameraZ, cameraZSentinel: 1_000_000_000)
            ]
        )
    }()
}

public struct BlenderTeeDepthSample: Equatable, Sendable {
    public let cameraZ: Double

    public init(cameraZ: Double) { self.cameraZ = cameraZ }

    public func isFiniteSurface(sentinel: Double) -> Bool {
        cameraZ.isFinite && cameraZ > 0 && cameraZ < sentinel
    }
}

public struct BlenderTeeSphere: Equatable, Sendable {
    public let center: BlenderTeeVector3
    public let radius: Double

    public init(center: BlenderTeeVector3, radius: Double) {
        self.center = center
        self.radius = radius
    }
}

public enum BlenderTeeOcclusionProbe {
    public static func sphereFrontCameraZ(at uv: BlenderTeeNormalizedPoint, sphere: BlenderTeeSphere,
                                          projection: BlenderTeeProjection) -> Double? {
        guard sphere.radius.isFinite, sphere.radius > 0,
              let origin = projection.cameraLocal(of: .zero),
              let center = projection.cameraLocal(of: sphere.center),
              let direction = projection.rayDirection(for: uv) else { return nil }
        // The authored camera is represented in camera-local coordinates with
        // its origin at (0,0,0); keep `origin` in the guard to make malformed
        // matrices fail closed without reconstructing a camera pose.
        _ = origin
        let b = center.x * direction.x + center.y * direction.y + center.z * direction.z
        let c = center.x * center.x + center.y * center.y + center.z * center.z - sphere.radius * sphere.radius
        let discriminant = b * b - c
        guard discriminant >= 0, discriminant.isFinite else { return nil }
        let nearT = b - sqrt(discriminant)
        guard nearT > 0 else { return nil }
        let pointZ = nearT * direction.z
        let cameraZ = -pointZ
        return cameraZ.isFinite && cameraZ > 0 ? cameraZ : nil
    }

    public static func isSurfaceInFront(staticCameraZ: Double, sphereFrontCameraZ: Double, sentinel: Double,
                                        tolerance: Double = 0.0005) -> Bool {
        guard staticCameraZ.isFinite, staticCameraZ > 0, staticCameraZ < sentinel,
              sphereFrontCameraZ.isFinite, sphereFrontCameraZ > 0 else { return false }
        return staticCameraZ <= sphereFrontCameraZ + max(0, tolerance)
    }

    public static func isSphereVisible(staticCameraZ: Double, sphereFrontCameraZ: Double, sentinel: Double,
                                       tolerance: Double = 0.0005) -> Bool {
        !isSurfaceInFront(staticCameraZ: staticCameraZ, sphereFrontCameraZ: sphereFrontCameraZ, sentinel: sentinel, tolerance: tolerance)
    }
}

public struct BlenderTeePresentationToken: Equatable, Sendable {
    public let generation: UInt64
    public let key: BlenderTeeAdmissionKey
    public let resourceIDs: Set<String>
    /// The physical drawable identity used by the diagnostic presentation.
    /// It is deliberately separate from the authored admission viewport in
    /// `key`; a fitted drawable can therefore never masquerade as an exact
    /// runtime capture.
    public let presentationViewport: BlenderTeeViewport
    public let presentationMode: BlenderTeeDiagnosticMode

    public init(generation: UInt64, key: BlenderTeeAdmissionKey, resourceIDs: Set<String>,
                presentationViewport: BlenderTeeViewport? = nil,
                presentationMode: BlenderTeeDiagnosticMode? = nil) {
        self.generation = generation
        self.key = key
        self.resourceIDs = resourceIDs
        self.presentationViewport = presentationViewport ?? key.viewport
        self.presentationMode = presentationMode ?? key.mode
    }
}

/// Bounded recovery budget for a drawable that never acknowledges presentation
/// (or reports a skipped presentation). The view owns the actual timer; this
/// value type keeps the retry bound and reset semantics testable without a
/// GPU or run-loop.
public struct BlenderTeePresentationRetryBudget: Equatable, Sendable {
    public let maximumRetries: Int
    public private(set) var retriesUsed: Int = 0

    public init(maximumRetries: Int = 2) {
        self.maximumRetries = max(0, maximumRetries)
    }

    @discardableResult
    public mutating func consumeRetry() -> Bool {
        guard retriesUsed < maximumRetries else { return false }
        retriesUsed += 1
        return true
    }

    public mutating func reset() {
        retriesUsed = 0
    }
}

/// Retained-token state for the diagnostic viewer. GPU completion is recorded
/// separately from drawable presentation acknowledgement; only the latter
/// commits a new visible generation and releases the prior lease.
public struct BlenderTeePresentationState: Equatable, Sendable {
    public private(set) var committed: BlenderTeePresentationToken?
    public private(set) var pending: BlenderTeePresentationToken?
    public private(set) var gpuCompleted: BlenderTeePresentationToken?
    public private(set) var drawablePresented: BlenderTeePresentationToken?
    private var highestPreparedGeneration: UInt64 = 0

    public init() {}

    @discardableResult
    public mutating func prepare(_ token: BlenderTeePresentationToken) -> Bool {
        guard token.generation > highestPreparedGeneration,
              token.generation > (committed?.generation ?? 0) else { return false }
        highestPreparedGeneration = token.generation
        pending = token
        gpuCompleted = nil
        drawablePresented = nil
        return true
    }

    public func isCurrent(_ token: BlenderTeePresentationToken) -> Bool {
        pending == token && token.generation > (committed?.generation ?? 0)
    }

    @discardableResult
    public mutating func markGPUCompleted(_ token: BlenderTeePresentationToken) -> Bool {
        guard isCurrent(token) else { return false }
        gpuCompleted = token
        return true
    }

    @discardableResult
    public mutating func markDrawablePresented(_ token: BlenderTeePresentationToken) -> Bool {
        guard isCurrent(token) else { return false }
        drawablePresented = token
        return true
    }

    @discardableResult
    public mutating func acknowledgePresented(_ token: BlenderTeePresentationToken) -> Bool {
        guard isCurrent(token), gpuCompleted == token, drawablePresented == token else { return false }
        committed = token
        pending = nil
        gpuCompleted = nil
        drawablePresented = nil
        return true
    }

    @discardableResult
    public mutating func reject(_ token: BlenderTeePresentationToken) -> Bool {
        guard isCurrent(token) else { return false }
        pending = nil
        gpuCompleted = nil
        drawablePresented = nil
        return true
    }

    @discardableResult
    public mutating func cancel(_ token: BlenderTeePresentationToken) -> Bool {
        reject(token)
    }

    /// Abandons an attempt whose drawable never acknowledged presentation.
    /// This is intentionally equivalent to cancellation: it retains the last
    /// committed token and leaves the generation watermark untouched.
    @discardableResult
    public mutating func timeout(_ token: BlenderTeePresentationToken) -> Bool {
        cancel(token)
    }
}
