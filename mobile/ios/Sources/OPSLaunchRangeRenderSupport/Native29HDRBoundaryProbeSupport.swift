// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import simd

/// Pure policy and geometry helpers for the DEBUG-only ARView HDR boundary
/// witness.  This file intentionally has no RealityKit/Metal dependency so
/// the route contract and ROI safety checks remain testable on the package
/// host without starting a renderer.
public enum Native29HDRBoundaryProbePolicy {
    public static let callbackLimit = 3
    public static let readbackPairLimit = 3
    public static let deadlineSeconds: TimeInterval = 15
    public static let aggregateFileLimit = 128 * 1024
    public static let ROIWidth = 4
    public static let ROIHeight = 4
    public static let rowAlignment = 256
    public static let patchSide: Float = 0.5
    public static let patchCenters: [Float] = [-1.25, -0.75, -0.25, 0.25, 0.75, 1.25]
    public static let rasterConvention = "NDC-to-pixel top-left: x=(ndc.x+1)*width/2, y=(1-ndc.y)*height/2"

    public static func alignedRowBytes(bytesPerPixel: Int) throws -> Int {
        guard bytesPerPixel > 0, bytesPerPixel <= 64 else {
            throw Native29HDRBoundaryProbeLayoutError.invalidBytesPerPixel(bytesPerPixel)
        }
        let unaligned = ROIWidth * bytesPerPixel
        let aligned = ((unaligned + rowAlignment - 1) / rowAlignment) * rowAlignment
        guard aligned > 0, aligned % rowAlignment == 0 else {
            throw Native29HDRBoundaryProbeLayoutError.invalidRowAlignment
        }
        return aligned
    }

    public static func accepts(callbackEvent: Int, acceptedReadbacks: Int) -> Bool {
        callbackEvent > 0 && callbackEvent <= callbackLimit &&
            acceptedReadbacks < readbackPairLimit
    }

    /// A SceneEvents.Update is only a public scene-update signal. It is not a
    /// GPU/display completion acknowledgement and must not be treated as one.
    public static func isSceneUpdateEligible(windowAttached: Bool,
                                             viewportWidth: Double,
                                             viewportHeight: Double) -> Bool {
        windowAttached && viewportWidth.isFinite && viewportHeight.isFinite &&
            viewportWidth > 0 && viewportHeight > 0
    }
}

/// The DEBUG probe always publishes one comparable capture representation. The
/// source texture remains separately identified in the app result metadata;
/// this policy only describes the typed Metal read used to fill the bounded
/// RGBA32Float ROI buffer.
public enum Native29HDRBoundaryProbeCaptureRepresentation: String, Equatable, Sendable {
    case metalTypedTextureReadRGBA32Float = "Metal typed texture read -> rgba32Float"
}

public struct Native29HDRBoundaryProbeSourceFormat: Equatable, Sendable {
    public let rawValue: UInt64
    public let label: String
    public let colorEncoding: String

    public init(rawValue: UInt64, label: String, colorEncoding: String) {
        self.rawValue = rawValue
        self.label = label
        self.colorEncoding = colorEncoding
    }
}

/// Raw values mirror the public MTLPixelFormat SDK constants. Keeping this
/// table value-only makes selection testable without importing Metal into the
/// package host tests; the app still gets the authoritative labels from the
/// MTLPixelFormat values at runtime.
public enum Native29HDRBoundaryProbeCapturePolicy {
    public static let captureBytesPerPixel = 16
    public static let captureRepresentation =
        Native29HDRBoundaryProbeCaptureRepresentation.metalTypedTextureReadRGBA32Float

    public static func sourceFormat(rawValue: UInt64) -> Native29HDRBoundaryProbeSourceFormat? {
        switch rawValue {
        case 70:
            return .init(rawValue: rawValue, label: "rgba8Unorm",
                         colorEncoding: "Metal typed read; source transfer function not inferred")
        case 71:
            return .init(rawValue: rawValue, label: "rgba8Unorm_srgb",
                         colorEncoding: "Metal typed read; sRGB conversion semantics")
        case 80:
            return .init(rawValue: rawValue, label: "bgra8Unorm",
                         colorEncoding: "Metal typed read; source transfer function not inferred")
        case 81:
            return .init(rawValue: rawValue, label: "bgra8Unorm_srgb",
                         colorEncoding: "Metal typed read; sRGB conversion semantics")
        case 115:
            return .init(rawValue: rawValue, label: "rgba16Float",
                         colorEncoding: "Metal typed read; source primaries and transfer function not inferred")
        case 125:
            return .init(rawValue: rawValue, label: "rgba32Float",
                         colorEncoding: "Metal typed read; source primaries and transfer function not inferred")
        case 552:
            return .init(rawValue: rawValue, label: "bgra10_xr",
                         colorEncoding: "Metal typed read; extended-range XR conversion semantics")
        case 553:
            return .init(rawValue: rawValue, label: "bgra10_xr_srgb",
                         colorEncoding: "Metal typed read; extended-range XR plus sRGB conversion semantics")
        default:
            return nil
        }
    }
}

public enum Native29HDRBoundaryProbeCaptureDecoder {
    public static func decodeRGBA32Float(_ data: Data, offset: Int) throws -> SIMD4<Float> {
        guard offset >= 0, offset <= data.count - 16 else {
            throw Native29HDRBoundaryProbeLayoutError.invalidCapturePixelOffset
        }
        func byte(_ index: Int) -> UInt8 { data[offset + index] }
        func lane(_ index: Int) -> Float {
            let bits = UInt32(byte(index)) |
                UInt32(byte(index + 1)) << 8 |
                UInt32(byte(index + 2)) << 16 |
                UInt32(byte(index + 3)) << 24
            return Float(bitPattern: bits)
        }
        return SIMD4<Float>(lane(0), lane(4), lane(8), lane(12))
    }
}

/// Value-only one-shot gate for the DEBUG callback registration boundary.
/// RealityKit/UI state is deliberately supplied by the caller so this gate
/// remains host-testable without starting a renderer.
public struct Native29HDRBoundaryProbeReadinessGate: Sendable {
    public private(set) var generation: UInt64 = 0
    public private(set) var waitingForSceneUpdate = false
    public private(set) var installationReserved = false
    public private(set) var terminal = false

    public init() {}

    @discardableResult
    public mutating func beginWaiting() -> UInt64? {
        guard !terminal, !waitingForSceneUpdate, !installationReserved else { return nil }
        waitingForSceneUpdate = true
        return generation
    }

    @discardableResult
    public mutating func reserveInstallation(generation: UInt64,
                                             eligible: Bool) -> Bool {
        guard eligible, !terminal, waitingForSceneUpdate,
              !installationReserved, generation == self.generation else { return false }
        waitingForSceneUpdate = false
        installationReserved = true
        return true
    }

    /// Invalidates queued update work while leaving this value reusable for a
    /// newer session generation.
    public mutating func invalidateWaiting() {
        guard !terminal else { return }
        generation &+= 1
        waitingForSceneUpdate = false
        installationReserved = false
    }

    public mutating func cancel() {
        guard !terminal else { return }
        generation &+= 1
        waitingForSceneUpdate = false
        terminal = true
    }

    public mutating func fail() {
        cancel()
    }
}

public enum Native29HDRBoundaryProbePatch: Int, CaseIterable, Sendable {
    case black
    case white
    case hdr
    case red
    case green
    case blue

    public var emissiveRGB: SIMD3<Float> {
        switch self {
        case .black: return SIMD3<Float>(0, 0, 0)
        case .white: return SIMD3<Float>(1, 1, 1)
        case .hdr: return SIMD3<Float>(4, 4, 4)
        case .red: return SIMD3<Float>(1, 0, 0)
        case .green: return SIMD3<Float>(0, 1, 0)
        case .blue: return SIMD3<Float>(0, 0, 1)
        }
    }

    public var centerX: Float {
        Native29HDRBoundaryProbePolicy.patchCenters[rawValue]
    }
}

/// Small value-only ledger for the DEBUG callback session. A ticket captures
/// the generation that was current when its readback was reserved. Retirement
/// invalidates all older tickets, while the ordinary three-ticket cap merely
/// stops new reservations and still accepts the current tickets' completions.
public struct Native29HDRBoundaryProbeTicket: Equatable, Hashable, Sendable {
    public let index: Int
    public let generation: UInt64

    public init(index: Int, generation: UInt64) {
        self.index = index
        self.generation = generation
    }
}

public enum Native29HDRBoundaryProbeTicketCompletion: Equatable, Sendable {
    case published
    case drainedRetired
    case drainedFailure
    case duplicate
}

public struct Native29HDRBoundaryProbeTicketLedger: Sendable {
    public private(set) var generation: UInt64 = 0
    public private(set) var retired = false
    public private(set) var reservationsStopped = false
    public private(set) var reservedCount = 0
    public private(set) var pendingCount = 0
    private var pending: Set<Native29HDRBoundaryProbeTicket> = []

    public init() {}

    public mutating func reserve() -> Native29HDRBoundaryProbeTicket? {
        guard !retired, !reservationsStopped,
              reservedCount < Native29HDRBoundaryProbePolicy.readbackPairLimit else {
            return nil
        }
        let ticket = Native29HDRBoundaryProbeTicket(index: reservedCount, generation: generation)
        reservedCount += 1
        pending.insert(ticket)
        pendingCount = pending.count
        return ticket
    }

    public mutating func stopReservations() {
        reservationsStopped = true
    }

    public mutating func retire() {
        guard !retired else { return }
        retired = true
        reservationsStopped = true
        generation &+= 1
    }

    public func canPublish(_ ticket: Native29HDRBoundaryProbeTicket) -> Bool {
        !retired && ticket.generation == generation && pending.contains(ticket)
    }

    @discardableResult
    public mutating func complete(_ ticket: Native29HDRBoundaryProbeTicket,
                                  publish: Bool) -> Native29HDRBoundaryProbeTicketCompletion {
        guard pending.remove(ticket) != nil else { return .duplicate }
        pendingCount = pending.count
        guard publish, !retired, ticket.generation == generation else {
            return retired ? .drainedRetired : .drainedFailure
        }
        return .published
    }
}

public struct Native29HDRBoundaryProbeROI: Equatable, Sendable {
    public let patch: Native29HDRBoundaryProbePatch
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    public let projectedBounds: SIMD4<Float> // minX, minY, maxX, maxY in pixel space

    public init(patch: Native29HDRBoundaryProbePatch, x: Int, y: Int,
                width: Int = Native29HDRBoundaryProbePolicy.ROIWidth,
                height: Int = Native29HDRBoundaryProbePolicy.ROIHeight,
                projectedBounds: SIMD4<Float>) throws {
        guard x >= 0, y >= 0, width > 0, height > 0,
              projectedBounds.x.isFinite, projectedBounds.y.isFinite,
              projectedBounds.z.isFinite, projectedBounds.w.isFinite,
              projectedBounds.z > projectedBounds.x,
              projectedBounds.w > projectedBounds.y else {
            throw Native29HDRBoundaryProbeLayoutError.invalidROI
        }
        self.patch = patch
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.projectedBounds = projectedBounds
    }
}

public enum Native29HDRBoundaryProbeLayoutError: Error, Equatable, Sendable {
    case invalidViewport
    case invalidProjectionMatrix
    case invalidBytesPerPixel(Int)
    case invalidRowAlignment
    case invalidROI
    case projectedCornerOutsideFrame(Int)
    case projectedQuadTooSmall(Int)
    case projectedROINotInterior(Int)
    case projectedROIOutOfBounds(Int)
    case projectedROIOverlap(Int, Int)
    case readbackTooLarge(Int)
    case invalidCapturePixelOffset
}

public enum Native29HDRBoundaryProbeLayout {
    /// Derive fixed 4×4 interior ROIs from the actual callback projection and
    /// the frozen camera world transform.  The caller must pass the combined
    /// callback projection × inverse(cameraWorld) matrix; no orthographic or
    /// fixed-resolution assumption is made here.
    public static func deriveROIs(viewProjection: simd_float4x4,
                                  width: Int,
                                  height: Int) throws -> [Native29HDRBoundaryProbeROI] {
        guard width > 0, height > 0, width <= 16_384, height <= 16_384 else {
            throw Native29HDRBoundaryProbeLayoutError.invalidViewport
        }
        guard isFinite(viewProjection) else {
            throw Native29HDRBoundaryProbeLayoutError.invalidProjectionMatrix
        }

        var result: [Native29HDRBoundaryProbeROI] = []
        result.reserveCapacity(Native29HDRBoundaryProbePatch.allCases.count)
        for patch in Native29HDRBoundaryProbePatch.allCases {
            let half = Native29HDRBoundaryProbePolicy.patchSide * 0.5
            let center = SIMD3<Float>(patch.centerX, 0, 0)
            let corners = [
                center + SIMD3<Float>(-half, -half, 0),
                center + SIMD3<Float>(half, -half, 0),
                center + SIMD3<Float>(half, half, 0),
                center + SIMD3<Float>(-half, half, 0),
            ]
            let pixels = try corners.map { point -> SIMD2<Float> in
                let clip = viewProjection * SIMD4<Float>(point, 1)
                guard clip.w.isFinite, clip.w > 0.000001,
                      clip.x.isFinite, clip.y.isFinite else {
                    throw Native29HDRBoundaryProbeLayoutError.projectedCornerOutsideFrame(patch.rawValue)
                }
                let ndc = SIMD2<Float>(clip.x / clip.w, clip.y / clip.w)
                let pixel = SIMD2<Float>(
                    (ndc.x + 1) * 0.5 * Float(width),
                    (1 - ndc.y) * 0.5 * Float(height))
                guard pixel.x.isFinite, pixel.y.isFinite else {
                    throw Native29HDRBoundaryProbeLayoutError.projectedCornerOutsideFrame(patch.rawValue)
                }
                return pixel
            }
            let minX = pixels.map(\.x).min()!
            let minY = pixels.map(\.y).min()!
            let maxX = pixels.map(\.x).max()!
            let maxY = pixels.map(\.y).max()!
            guard maxX - minX > Float(Native29HDRBoundaryProbePolicy.ROIWidth + 2),
                  maxY - minY > Float(Native29HDRBoundaryProbePolicy.ROIHeight + 2) else {
                throw Native29HDRBoundaryProbeLayoutError.projectedQuadTooSmall(patch.rawValue)
            }
            guard minX >= 0, minY >= 0, maxX <= Float(width), maxY <= Float(height) else {
                throw Native29HDRBoundaryProbeLayoutError.projectedCornerOutsideFrame(patch.rawValue)
            }

            let centerX = (minX + maxX) * 0.5
            let centerY = (minY + maxY) * 0.5
            let roiX = Int(floor(centerX - Float(Native29HDRBoundaryProbePolicy.ROIWidth) * 0.5))
            let roiY = Int(floor(centerY - Float(Native29HDRBoundaryProbePolicy.ROIHeight) * 0.5))
            let roiRight = roiX + Native29HDRBoundaryProbePolicy.ROIWidth
            let roiBottom = roiY + Native29HDRBoundaryProbePolicy.ROIHeight
            guard Float(roiX) > minX, Float(roiY) > minY,
                  Float(roiRight) < maxX, Float(roiBottom) < maxY else {
                throw Native29HDRBoundaryProbeLayoutError.projectedROINotInterior(patch.rawValue)
            }
            guard roiX >= 0, roiY >= 0, roiRight <= width, roiBottom <= height else {
                throw Native29HDRBoundaryProbeLayoutError.projectedROIOutOfBounds(patch.rawValue)
            }
            result.append(try Native29HDRBoundaryProbeROI(
                patch: patch, x: roiX, y: roiY,
                projectedBounds: SIMD4<Float>(minX, minY, maxX, maxY)))
        }

        for i in result.indices {
            for j in result.indices where j > i {
                let lhs = result[i]
                let rhs = result[j]
                let intersects = lhs.x < rhs.x + rhs.width && rhs.x < lhs.x + lhs.width &&
                    lhs.y < rhs.y + rhs.height && rhs.y < lhs.y + lhs.height
                guard !intersects else {
                    throw Native29HDRBoundaryProbeLayoutError.projectedROIOverlap(
                        lhs.patch.rawValue, rhs.patch.rawValue)
                }
            }
        }
        return result
    }

    public static func viewProjection(callbackProjection: simd_float4x4,
                                      cameraWorldTransform: simd_float4x4) throws -> simd_float4x4 {
        guard isFinite(callbackProjection), isFinite(cameraWorldTransform) else {
            throw Native29HDRBoundaryProbeLayoutError.invalidProjectionMatrix
        }
        let inverseCamera = simd_inverse(cameraWorldTransform)
        guard isFinite(inverseCamera) else {
            throw Native29HDRBoundaryProbeLayoutError.invalidProjectionMatrix
        }
        let combined = callbackProjection * inverseCamera
        guard isFinite(combined) else {
            throw Native29HDRBoundaryProbeLayoutError.invalidProjectionMatrix
        }
        return combined
    }

    private static func isFinite(_ matrix: simd_float4x4) -> Bool {
        matrix.columns.0.x.isFinite && matrix.columns.0.y.isFinite && matrix.columns.0.z.isFinite && matrix.columns.0.w.isFinite &&
        matrix.columns.1.x.isFinite && matrix.columns.1.y.isFinite && matrix.columns.1.z.isFinite && matrix.columns.1.w.isFinite &&
        matrix.columns.2.x.isFinite && matrix.columns.2.y.isFinite && matrix.columns.2.z.isFinite && matrix.columns.2.w.isFinite &&
        matrix.columns.3.x.isFinite && matrix.columns.3.y.isFinite && matrix.columns.3.z.isFinite && matrix.columns.3.w.isFinite
    }
}

public struct Native29HDRBoundaryProbeReadbackLayout: Equatable, Sendable {
    public let bytesPerPixel: Int
    public let rowBytes: Int
    public let bytesPerROI: Int
    public let totalBytes: Int
    public let offsets: [Int]

    public init(bytesPerPixel: Int,
                roiCount: Int = Native29HDRBoundaryProbePatch.allCases.count) throws {
        guard roiCount == Native29HDRBoundaryProbePatch.allCases.count else {
            throw Native29HDRBoundaryProbeLayoutError.invalidROI
        }
        let alignedRowBytes = try Native29HDRBoundaryProbePolicy.alignedRowBytes(bytesPerPixel: bytesPerPixel)
        let bytesPerROI = alignedRowBytes * Native29HDRBoundaryProbePolicy.ROIHeight
        let totalBytes = bytesPerROI * roiCount
        guard totalBytes > 0, totalBytes <= Native29HDRBoundaryProbePolicy.aggregateFileLimit else {
            throw Native29HDRBoundaryProbeLayoutError.readbackTooLarge(totalBytes)
        }
        self.bytesPerPixel = bytesPerPixel
        self.rowBytes = alignedRowBytes
        self.bytesPerROI = bytesPerROI
        self.totalBytes = totalBytes
        self.offsets = (0..<roiCount).map { $0 * bytesPerROI }
    }
}
