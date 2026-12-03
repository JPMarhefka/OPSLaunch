// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore
import CryptoKit

/// Conservative static-caster broad phase shared by the residency planner and
/// compact Turf assembly. A source unit is eligible for an active receiver
/// only when the authenticated full Source Sun angular cap can carry some
/// point of its complete AABB into the receiver bounds. The sweep is an
/// AABB over t=0...tEnd with analytic component extrema over the cap. Thus the
/// source Y interval is continuous (an interior Y can be the valid origin),
/// rather than only the two endpoint planes, and a cone-edge ray is retained.
/// It may retain a few extra units at a boundary but cannot reject a source
/// whose authored bounds can cast onto the footprint. It never turns
/// parent-stream membership into unconditional whole-stream admission.
public enum RangeTurfShadowCone {
    public static func canAffect(source: RangeTurfBounds,
                                 receiver: RangeTurfBounds,
                                 sunDirection: Vector3D,
                                 sunAngularDiameterDegrees: Double? = nil) -> Bool {
        guard source.isFinite, receiver.isFinite,
              let direction = sunDirection.normalized(), direction.isFinite else { return false }
        if source.intersects(receiver) { return true }

        // A missing angle is not an implicit 8-degree Sun. It is an
        // unauthenticated cone claim, so disjoint source/receiver pairs stay
        // conservative until the producer binds the full diameter.
        guard let fullDiameter = sunAngularDiameterDegrees,
              fullDiameter.isFinite, fullDiameter > 0, fullDiameter <= 180 else { return false }
        let halfAngle = fullDiameter * .pi / 360
        let cosHalfAngle = cos(halfAngle)
        guard cosHalfAngle.isFinite else { return false }
        // For one Cartesian component a unit axis has cap extrema
        // c*cos(theta) +/- sqrt(1-c*c)*sin(theta), where c is the axis dot
        // the authenticated Sun direction. This includes edge-only rays
        // without sampling a guessed direction list.
        func componentExtrema(_ axis: Vector3D) -> (Double, Double) {
            let center = axis.dot(direction)
            let radial = sqrt(max(0, 1 - center * center))
            let centerTerm = center * cos(halfAngle)
            let edgeTerm = radial * sin(halfAngle)
            if center >= cosHalfAngle { return (centerTerm - edgeTerm, 1) }
            if center <= -cosHalfAngle { return (-1, centerTerm + edgeTerm) }
            return (centerTerm - edgeTerm, centerTerm + edgeTerm)
        }
        let xExtrema = componentExtrema(Vector3D(1, 0, 0))
        let yExtrema = componentExtrema(Vector3D(0, 1, 0))
        let zExtrema = componentExtrema(Vector3D(0, 0, 1))
        let tEnd: Double
        if yExtrema.1 < -1.0e-12 {
            // All authenticated rays travel downward. The last possible
            // receiver-slab entry starts at the highest source point and
            // ends at the lowest receiver point. An entirely-below source
            // cannot cast upward into this receiver.
            guard source.maximum.y >= receiver.minimum.y else { return false }
            tEnd = max(0, (source.maximum.y - receiver.minimum.y) / (-yExtrema.1))
        } else {
            // A horizon-crossing cap has no finite vertical-slab bound. A
            // max-distance bound between the two boxes remains finite and
            // conservative without a guessed angular denominator.
            let sourceCenter = (source.minimum + source.maximum) * 0.5
            let receiverCenter = (receiver.minimum + receiver.maximum) * 0.5
            let centerDistance = (receiverCenter - sourceCenter).magnitude
            let sourceDiagonal = (source.maximum - source.minimum).magnitude
            let receiverDiagonal = (receiver.maximum - receiver.minimum).magnitude
            tEnd = centerDistance + sourceDiagonal + receiverDiagonal
        }
        guard tEnd.isFinite, tEnd >= 0 else { return false }
        let sweptMinimum = Vector3D(
            source.minimum.x + min(0, tEnd * xExtrema.0),
            source.minimum.y + min(0, tEnd * yExtrema.0),
            source.minimum.z + min(0, tEnd * zExtrema.0))
        let sweptMaximum = Vector3D(
            source.maximum.x + max(0, tEnd * xExtrema.1),
            source.maximum.y + max(0, tEnd * yExtrema.1),
            source.maximum.z + max(0, tEnd * zExtrema.1))
        guard let swept = try? RangeTurfBounds(minimum: sweptMinimum, maximum: sweptMaximum) else { return false }
        return swept.intersects(receiver)
    }

    public static func canAffect(source: RangeTurfBounds,
                                 receivers: [RangeTurfBounds],
                                 sunDirection: Vector3D?,
                                 sunAngularDiameterDegrees: Double? = nil) -> Bool {
        guard let sunDirection else { return false }
        return receivers.contains {
            canAffect(source: source,
                      receiver: $0,
                      sunDirection: sunDirection,
                      sunAngularDiameterDegrees: sunAngularDiameterDegrees)
        }
    }
}

/// Shared byte-exact ordering and numeric encoding for the compact Source
/// qualification wire.  Swift's default String ordering is Unicode scalar
/// based; the producer wire is explicitly ordered by UTF-8 bytes so Python,
/// Node, and Swift emit the same digest for non-ASCII IDs.
public enum RangeCanonicalWire {
    public static func utf8OrdinalLess(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    public static func utf8Sorted(_ values: [String]) -> [String] {
        values.sorted(by: utf8OrdinalLess)
    }

    public static func lowercaseHex16(_ value: UInt64) -> String {
        let raw = String(value, radix: 16, uppercase: false)
        return String(repeating: "0", count: max(0, 16 - raw.count)) + raw
    }

    public static func lowercaseHex32(_ value: UInt32) -> String {
        let raw = String(value, radix: 16, uppercase: false)
        return String(repeating: "0", count: max(0, 8 - raw.count)) + raw
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

public enum RangeBakedManifestError: Error, Equatable, Sendable {
    case unsupportedSchemaVersion(Int)
    case emptyID
    case duplicateID(String)
    case invalidPath(String)
    case invalidHash(String)
    case invalidAxisContract
    case invalidBounds(String)
    case invalidTransform(String)
    case invalidValue(String)
    case unresolvedReference(String)
    case missingQualityProfile(String)
    case dependencyCycle(String)
    case duplicateInstance(String)
}

/// The Native29 Blender-to-OPS calibration is part of the wire contract.  It
/// is deliberately represented as data rather than a name which could be
/// interpreted differently by a future importer.
public struct RangeNativeToOPSCalibration: Codable, Equatable, Sendable {
    public let mode: String
    public let columnMajor: [Double]

    public init(mode: String = "nativeBlenderYLeftToOPSYRight", columnMajor: [Double] = [1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]) {
        self.mode = mode
        self.columnMajor = columnMajor
    }

    public static let nativeBlenderYLeftToOPSYRight = Self()
}

public struct RangeBakedSourceReceipt: Codable, Equatable, Sendable {
    public let blendSHA256: String
    public let assetFileCount: Int
    public let assetTotalBytes: Int64

    public init(blendSHA256: String, assetFileCount: Int, assetTotalBytes: Int64) {
        self.blendSHA256 = blendSHA256; self.assetFileCount = assetFileCount; self.assetTotalBytes = assetTotalBytes
    }
}

/// `scalarField` is a typed source-derived data resource. It is intentionally
/// distinct from a 2-D texture: the runtime decodes the P29NF3D1 payload and
/// samples full XYZ with no mip filtering or clamping.
public enum RangeBakedResourceKind: String, Codable, Equatable, Sendable { case model, texture, environment, scalarField, turfSpatialStream, turfOperationFields, sourceRoleQualificationCatalog }

public enum RangeBakedTurfGeometryStage: String, Codable, Equatable, Sendable {
    case basicAuthoredAffine = "basic-authored-affine-v1"
    /// Point/clump operation data is retained for diagnostics only. It cannot
    /// represent separate blade vertices or component trimming.
    case pointDiagnosticOperation = "point-diagnostic-operation-v1"
    /// Final source instance transforms after the authored Geometry Nodes
    /// operations have run. This representation has no operation sidecar.
    case finalInstanceStream = "final-instance-stream-v1"
}

/// The compact turf stream has two intentionally separate stages.  A BASIC
/// stream contains authored point placement plus palette affine transforms. A
/// point-diagnostic stream contains per-point fields useful for offline
/// comparison. It cannot represent authored per-vertex downstream edits.
/// A final instance stream is admitted only with independent source-final
/// geometry, prototype, material, and LOD receipts. Point-diagnostic sidecars
/// remain offline-only.
public struct RangeBakedTurfOperationAdmission: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let stage: String
    public let status: String
    public let sourceHash: String
    public let representation: String
    public let operationResourceID: String?
    public let operationVersion: String?
    public let conformanceEnvelopeM: Double
    public let admitted: Bool
    /// Independent receipts prevent an operation sidecar from being paired
    /// with an unrelated palette/material/LOD package merely because the
    /// frozen source hash matches.
    public let sourceOperationReceiptSHA256: String?
    public let prototypeBindingSHA256: String?
    public let materialBindingSHA256: String?
    public let lodBindingSHA256: String?

    public init(schemaVersion: String = "pass29.turf-operation-admission.v1",
                stage: String = "basic-authored-affine-v1",
                status: String = "basic-source-placement-only",
                sourceHash: String,
                representation: String = "authored-affine-v1",
                operationResourceID: String? = nil,
                operationVersion: String? = nil,
                conformanceEnvelopeM: Double = 0,
                admitted: Bool = false,
                sourceOperationReceiptSHA256: String? = nil,
                prototypeBindingSHA256: String? = nil,
                materialBindingSHA256: String? = nil,
                lodBindingSHA256: String? = nil) {
        self.schemaVersion = schemaVersion
        self.stage = stage
        self.status = status
        self.sourceHash = sourceHash
        self.representation = representation
        self.operationResourceID = operationResourceID
        self.operationVersion = operationVersion
        self.conformanceEnvelopeM = conformanceEnvelopeM
        self.admitted = admitted
        self.sourceOperationReceiptSHA256 = sourceOperationReceiptSHA256
        self.prototypeBindingSHA256 = prototypeBindingSHA256
        self.materialBindingSHA256 = materialBindingSHA256
        self.lodBindingSHA256 = lodBindingSHA256
    }

    public func validate(streamID: String) throws {
        guard schemaVersion == "pass29.turf-operation-admission.v1",
              stage == "basic-authored-affine-v1" || stage == "point-diagnostic-operation-v1" || stage == "final-instance-stream-v1",
              status == "basic-source-placement-only" || status == "pending-source-final-operation-envelope" || status == "point-diagnostic-only" || status == "source-final-instance-stream-qualified",
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceHash),
              representation == "authored-affine-v1" || representation == "point-diagnostic-v1" || representation == "final-instance-stream-v1",
              conformanceEnvelopeM.isFinite, conformanceEnvelopeM >= 0 else {
            throw RangeBakedManifestError.invalidValue("turf-operation-admission:\(streamID)")
        }
        if stage == "basic-authored-affine-v1" {
            guard !admitted, representation == "authored-affine-v1",
                  status == "basic-source-placement-only" || status == "pending-source-final-operation-envelope",
                  operationResourceID == nil, operationVersion == nil,
                  sourceOperationReceiptSHA256 == nil, prototypeBindingSHA256 == nil,
                  materialBindingSHA256 == nil, lodBindingSHA256 == nil else {
                throw RangeBakedManifestError.invalidValue("turf-operation-basic:\(streamID)")
            }
        } else if stage == "point-diagnostic-operation-v1" {
            guard !admitted,
                  status == "point-diagnostic-only",
                  representation == "point-diagnostic-v1",
                  operationResourceID?.isEmpty == false,
                  operationVersion == "pass29.turf-point-operation.v1",
                  conformanceEnvelopeM.isFinite, conformanceEnvelopeM >= 0,
                  Self.isSHA256(sourceOperationReceiptSHA256),
                  Self.isSHA256(prototypeBindingSHA256),
                  Self.isSHA256(materialBindingSHA256),
                  Self.isSHA256(lodBindingSHA256) else {
                throw RangeBakedManifestError.invalidValue("turf-operation-final:\(streamID)")
            }
        } else {
            guard admitted,
                  status == "source-final-instance-stream-qualified",
                  representation == "final-instance-stream-v1",
                  operationResourceID == nil,
                  operationVersion == "pass29.turf-final-instance-stream.v1",
                  conformanceEnvelopeM.isFinite, conformanceEnvelopeM > 0,
                  Self.isSHA256(sourceOperationReceiptSHA256),
                  Self.isSHA256(prototypeBindingSHA256),
                  Self.isSHA256(materialBindingSHA256),
                  Self.isSHA256(lodBindingSHA256) else {
                throw RangeBakedManifestError.invalidValue("turf-operation-final-instance:\(streamID)")
            }
        }
    }

    private static func isSHA256(_ value: String?) -> Bool {
        guard let value else { return false }
        return RangeBakedTurfSpatialStreamDescriptor.isSHA256(value)
    }

    /// Only a qualified final instance stream reaches the compact renderer.
    /// Diagnostic operation sidecars never upgrade the source placement path.
    public var isSourceOperationStage: Bool {
        admitted && stage == "final-instance-stream-v1" && representation == "final-instance-stream-v1"
    }
}

/// Descriptor for an aligned, byte-range point-diagnostic operation stream.  The payload
/// uses the same source point index and block boundaries as its parent
/// `turfSpatialStream`, allowing a renderer to apply fields while processing a
/// single selected block.  Vectors are already in RealityKit Y-up metres;
/// the producer owns the Native-to-RealityKit conversion exactly once.
public struct RangeBakedTurfOperationFieldsDescriptor: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let operationPath: String
    public let operationSHA256: String
    public let sourceHash: String
    public let recordBytes: Int
    public let headerBytes: Int
    public let pointCount: Int
    public let blockRecords: Int
    public let coordinateSystem: String
    public let fieldEncoding: String
    public let indexDecodedBytes: Int64
    public let maxBlockDecodedBytes: Int64
    public let maxResidentBytes: Int64
    public let sourceOperationReceiptSHA256: String
    public let prototypeBindingSHA256: String
    public let materialBindingSHA256: String
    public let lodBindingSHA256: String

    public init(schemaVersion: String = "pass29.turf-point-operation.v1",
                operationPath: String,
                operationSHA256: String,
                sourceHash: String,
                headerBytes: Int,
                pointCount: Int,
                blockRecords: Int,
                coordinateSystem: String = "realityKitYUp",
                fieldEncoding: String = "point-anchor-compression-lift-trim-v1",
                indexDecodedBytes: Int64,
                maxBlockDecodedBytes: Int64,
                maxResidentBytes: Int64,
                recordBytes: Int = 48,
                sourceOperationReceiptSHA256: String,
                prototypeBindingSHA256: String,
                materialBindingSHA256: String,
                lodBindingSHA256: String) {
        self.schemaVersion = schemaVersion
        self.operationPath = operationPath
        self.operationSHA256 = operationSHA256
        self.sourceHash = sourceHash
        self.recordBytes = recordBytes
        self.headerBytes = headerBytes
        self.pointCount = pointCount
        self.blockRecords = blockRecords
        self.coordinateSystem = coordinateSystem
        self.fieldEncoding = fieldEncoding
        self.indexDecodedBytes = indexDecodedBytes
        self.maxBlockDecodedBytes = maxBlockDecodedBytes
        self.maxResidentBytes = maxResidentBytes
        self.sourceOperationReceiptSHA256 = sourceOperationReceiptSHA256
        self.prototypeBindingSHA256 = prototypeBindingSHA256
        self.materialBindingSHA256 = materialBindingSHA256
        self.lodBindingSHA256 = lodBindingSHA256
    }

    public func validate(resourceID: String) throws {
        let normalized = operationPath.replacingOccurrences(of: "\\", with: "/")
        guard schemaVersion == "pass29.turf-point-operation.v1",
              !normalized.isEmpty, !normalized.hasPrefix("/"), !normalized.contains(":"),
              !normalized.split(separator: "/").contains(".."), normalized.hasSuffix(".p29ops"),
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(operationSHA256),
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceHash), recordBytes == 48,
              headerBytes >= 12, pointCount >= 0, (1...65_536).contains(blockRecords),
              coordinateSystem == "realityKitYUp",
              fieldEncoding == "point-anchor-compression-lift-trim-v1",
              indexDecodedBytes > 0, maxBlockDecodedBytes >= Int64(recordBytes),
              maxResidentBytes >= indexDecodedBytes,
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceOperationReceiptSHA256),
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(prototypeBindingSHA256),
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(materialBindingSHA256),
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(lodBindingSHA256) else {
            throw RangeBakedManifestError.invalidValue("turf-operation-fields:\(resourceID)")
        }
    }
}

/// Source-authored distance envelope for a turf distribution.  The source
/// graph evaluates both clamped linear map ranges against the original
/// active-camera distance before distributing points.  The runtime may apply
/// this envelope before its finite screen-space thinning, but it must retain
/// the complete source stream and must not present the thinning as an exact
/// reproduction of Blender's per-triangle random draw order.
public struct RangeBakedTurfDensityEnvelope: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let source: String
    public let cameraSpace: String
    public let viewportDensity: Double
    public let nearMeters: Double
    public let farMeters: Double
    public let outerFarMeters: Double
    public let densityMax: Double
    public let renderDensity: Double
    public let selection: String
    public let runtimeStatus: String

    public init(schemaVersion: String = "pass29.turf-authored-density.v1",
                source: String = "native29-active-camera-map-range",
                cameraSpace: String = "source-original-world-active-camera-location",
                viewportDensity: Double,
                nearMeters: Double,
                farMeters: Double,
                outerFarMeters: Double,
                densityMax: Double,
                renderDensity: Double = 1,
                selection: String = "source-distribution-envelope-then-screen-space-budget",
                runtimeStatus: String = "source-envelope-captured-runtime-thinning-pending") {
        self.schemaVersion = schemaVersion
        self.source = source
        self.cameraSpace = cameraSpace
        self.viewportDensity = viewportDensity
        self.nearMeters = nearMeters
        self.farMeters = farMeters
        self.outerFarMeters = outerFarMeters
        self.densityMax = densityMax
        self.renderDensity = renderDensity
        self.selection = selection
        self.runtimeStatus = runtimeStatus
    }

    public func validate(resourceID: String) throws {
        guard schemaVersion == "pass29.turf-authored-density.v1",
              source == "native29-active-camera-map-range",
              cameraSpace == "source-original-world-active-camera-location",
              viewportDensity.isFinite, viewportDensity > 0, viewportDensity <= 1,
              nearMeters.isFinite, farMeters.isFinite, outerFarMeters.isFinite,
              nearMeters >= 0, nearMeters < farMeters, farMeters < outerFarMeters,
              densityMax.isFinite, densityMax > 0,
              renderDensity.isFinite, renderDensity > 0,
              selection == "source-distribution-envelope-then-screen-space-budget",
              runtimeStatus == "source-envelope-captured-runtime-thinning-pending" else {
            throw RangeBakedManifestError.invalidValue("turf-density:\(resourceID)")
        }
    }
}

/// The source-final evidence carried by a sparse exception row.  This is a
/// wire contract rather than a free-form receipt: every hash is bound to the
/// exact model resource selected by `resourceID`, its prototype, and the
/// source-final mesh/attribute payload used to produce that model.  Candidate
/// rows may omit this contract while they are being compared offline; a row
/// cannot become production-loadable without it.
public enum RangeBakedTurfAdmissionMode: String, Codable, Sendable {
    /// The default application path.  Every selected sparse model must be
    /// hash-bound and source-final qualified before this mode can load it.
    case production
    /// An explicit offline/diagnostic path.  It may inspect a candidate row
    /// with pending appearance or attribute evidence, but still requires the
    /// typed manifest graph and model references to decode successfully.  This
    /// mode is never selected by the production scene loader.
    case candidateQA
    /// A separately typed Developer Mode validation path. This is deliberately
    /// distinct from candidateQA: it admits only the sealed v59r2 source
    /// closure and its fixed appearance-pending rows after the diagnostic
    /// permit has validated every source identity and runtime payload.
    case diagnosticValidation
}

public struct RangeBakedTurfSparseNormalBakeEvidence: Codable, Equatable, Sendable {
    public let id: String
    public let sourceMaterialSlots: [String]
    public let leafNormalWeight: Double
    public let rootNormalWeight: Double
    public let inputCornerNormalSpace: String
    public let rootNormalSpace: String
    public let rootNormalConversion: String
    public let outputSpace: String
    public let runtimeRootNormalMix: String
    public let originalCornerNormalSHA256: String
    public let posePreservedFrom: String
    public let sourceMeshbinSHA256: String

    public init(id: String, sourceMaterialSlots: [String], leafNormalWeight: Double,
                rootNormalWeight: Double, inputCornerNormalSpace: String,
                rootNormalSpace: String, rootNormalConversion: String,
                outputSpace: String, runtimeRootNormalMix: String,
                originalCornerNormalSHA256: String, posePreservedFrom: String,
                sourceMeshbinSHA256: String) {
        self.id = id
        self.sourceMaterialSlots = sourceMaterialSlots
        self.leafNormalWeight = leafNormalWeight
        self.rootNormalWeight = rootNormalWeight
        self.inputCornerNormalSpace = inputCornerNormalSpace
        self.rootNormalSpace = rootNormalSpace
        self.rootNormalConversion = rootNormalConversion
        self.outputSpace = outputSpace
        self.runtimeRootNormalMix = runtimeRootNormalMix
        self.originalCornerNormalSHA256 = originalCornerNormalSHA256
        self.posePreservedFrom = posePreservedFrom
        self.sourceMeshbinSHA256 = sourceMeshbinSHA256
    }
}

/// Source-final evidence for the Pass29 edge component.  Edge is a legitimate
/// mesh-only branch: its sparse sidecar carries clump/base-center/blade-shift
/// and Height/Tone attributes, while the source uses the regular grass
/// default-up root policy rather than Pass17's varying RootNormalWorld field.
/// Keeping this as a distinct contract prevents a tempting but false
/// pass17-trimmed evidence claim while still allowing exact resource binding.
public struct RangeBakedTurfSparseEdgeEvidence: Codable, Equatable, Sendable {
    public let id: String
    public let sourceMeshbinSHA256: String
    public let sourceAttributesSHA256: String
    public let sourceAttributeSidecar: String
    public let sourceClumpIDAttribute: String
    public let sourceBaseCenterAttribute: String
    public let sourceBladeShiftAttribute: String
    public let heightAttribute: String
    public let toneAttribute: String
    public let normalPolicy: String
    public let outputSpace: String
    public let posePreservedFrom: String

    public init(id: String, sourceMeshbinSHA256: String,
                sourceAttributesSHA256: String, sourceAttributeSidecar: String,
                sourceClumpIDAttribute: String, sourceBaseCenterAttribute: String,
                sourceBladeShiftAttribute: String, heightAttribute: String,
                toneAttribute: String, normalPolicy: String, outputSpace: String,
                posePreservedFrom: String) {
        self.id = id
        self.sourceMeshbinSHA256 = sourceMeshbinSHA256
        self.sourceAttributesSHA256 = sourceAttributesSHA256
        self.sourceAttributeSidecar = sourceAttributeSidecar
        self.sourceClumpIDAttribute = sourceClumpIDAttribute
        self.sourceBaseCenterAttribute = sourceBaseCenterAttribute
        self.sourceBladeShiftAttribute = sourceBladeShiftAttribute
        self.heightAttribute = heightAttribute
        self.toneAttribute = toneAttribute
        self.normalPolicy = normalPolicy
        self.outputSpace = outputSpace
        self.posePreservedFrom = posePreservedFrom
    }
}

public struct RangeBakedTurfSparseLODResource: Codable, Equatable, Sendable {
    public let resourceID: String
    public let prototypeID: String
    public let tier: String
    public let chunkCell: String
    public let triangleCount: Int
    public let vertexCount: Int
    public let boundsRK: [Double]
    public let uvNames: [String]
    public let heightToneUV1: Bool
    public let retentionFraction: Double?
    public let sourceSHA256: String?
    /// Compressed model bytes read when this sparse chunk is selected.  This
    /// is deliberately distinct from the decoded residency estimate on the
    /// model resource and lets the camera-wide turf range budget gate the
    /// request before USDZ I/O begins.
    public let estimatedReadBytes: Int64?
    /// Explicit producer admission state. Legacy rows may still decode for
    /// offline comparison, but omitted evidence is pending and can never
    /// silently enter the final renderer.
    public let runtimeLoadable: Bool?
    public let candidateOnly: Bool?
    public let attributesComplete: Bool?
    public let appearanceConformanceAdmitted: Bool?
    /// Hash of the exact model bytes referenced by `resourceID`.  The old
    /// `sourceSHA256` is the source bundle lineage and is insufficient to
    /// protect against a model replacement under a stable logical ID.
    public let runtimeModelSHA256: String?
    /// Hashes and path for the source-final mesh and typed attribute sidecar.
    public let sourceMeshbinSHA256: String?
    public let sourceAttributesSHA256: String?
    public let sourceAttributeSidecar: String?
    public let rootNormalWorldAttribute: String?
    public let sourceInstanceIDAttribute: String?
    public let normalBaked: Bool?
    public let runtimeRootNormalMix: String?
    public let posePreserved: Bool?
    public let posePreservedFrom: String?
    public let sourceNormalBake: RangeBakedTurfSparseNormalBakeEvidence?
    public let sourceEdgeEvidence: RangeBakedTurfSparseEdgeEvidence?

    public init(resourceID: String, prototypeID: String, tier: String,
                chunkCell: String, triangleCount: Int, vertexCount: Int,
                boundsRK: [Double], uvNames: [String] = [],
                heightToneUV1: Bool = false, retentionFraction: Double? = nil,
                sourceSHA256: String? = nil,
                estimatedReadBytes: Int64? = nil,
                runtimeLoadable: Bool? = nil, candidateOnly: Bool? = nil,
                attributesComplete: Bool? = nil,
                appearanceConformanceAdmitted: Bool? = nil,
                runtimeModelSHA256: String? = nil,
                sourceMeshbinSHA256: String? = nil,
                sourceAttributesSHA256: String? = nil,
                sourceAttributeSidecar: String? = nil,
                rootNormalWorldAttribute: String? = nil,
                sourceInstanceIDAttribute: String? = nil,
                normalBaked: Bool? = nil,
                runtimeRootNormalMix: String? = nil,
                posePreserved: Bool? = nil,
                posePreservedFrom: String? = nil,
                sourceNormalBake: RangeBakedTurfSparseNormalBakeEvidence? = nil,
                sourceEdgeEvidence: RangeBakedTurfSparseEdgeEvidence? = nil) {
        self.resourceID = resourceID
        self.prototypeID = prototypeID
        self.tier = tier
        self.chunkCell = chunkCell
        self.triangleCount = triangleCount
        self.vertexCount = vertexCount
        self.boundsRK = boundsRK
        self.uvNames = uvNames
        self.heightToneUV1 = heightToneUV1
        self.retentionFraction = retentionFraction
        self.sourceSHA256 = sourceSHA256
        self.estimatedReadBytes = estimatedReadBytes
        self.runtimeLoadable = runtimeLoadable
        self.candidateOnly = candidateOnly
        self.attributesComplete = attributesComplete
        self.appearanceConformanceAdmitted = appearanceConformanceAdmitted
        self.runtimeModelSHA256 = runtimeModelSHA256
        self.sourceMeshbinSHA256 = sourceMeshbinSHA256
        self.sourceAttributesSHA256 = sourceAttributesSHA256
        self.sourceAttributeSidecar = sourceAttributeSidecar
        self.rootNormalWorldAttribute = rootNormalWorldAttribute
        self.sourceInstanceIDAttribute = sourceInstanceIDAttribute
        self.normalBaked = normalBaked
        self.runtimeRootNormalMix = runtimeRootNormalMix
        self.posePreserved = posePreserved
        self.posePreservedFrom = posePreservedFrom
        self.sourceNormalBake = sourceNormalBake
        self.sourceEdgeEvidence = sourceEdgeEvidence
    }

    public var isPendingCandidate: Bool {
        candidateOnly != false || runtimeLoadable != true ||
        attributesComplete != true || appearanceConformanceAdmitted != true
    }

    public var isFinalRuntimeLoadable: Bool {
        // Legacy rows that only happen to carry UV1/HeightTone are useful for
        // offline comparison, but they do not prove the sparse component's
        // source-final attributes or authored appearance. Production package
        // admission therefore requires explicit positive evidence fields.
        runtimeLoadable == true && candidateOnly == false &&
        attributesComplete == true && appearanceConformanceAdmitted == true &&
        heightToneUV1 && hasHashBoundSourceEvidence
    }

    /// This check is intentionally independent of the appearance flag.  It
    /// proves the row is attached to a concrete model/mesh/attribute payload;
    /// source-vs-consumer appearance and Apple execution remain separate gates.
    public var hasHashBoundSourceEvidence: Bool {
        guard let runtimeModelSHA256,
              let sourceMeshbinSHA256,
              let sourceAttributesSHA256,
              let sourceAttributeSidecar,
              let sourceInstanceIDAttribute,
              let normalBaked,
              let runtimeRootNormalMix,
              let posePreserved,
              let posePreservedFrom else { return false }
        guard RangeBakedTurfSpatialStreamDescriptor.isSHA256(runtimeModelSHA256),
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceMeshbinSHA256),
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceAttributesSHA256),
              !sourceAttributeSidecar.isEmpty,
              !sourceInstanceIDAttribute.isEmpty,
              normalBaked, posePreserved,
              !runtimeRootNormalMix.isEmpty, !posePreservedFrom.isEmpty,
              !posePreservedFrom.isEmpty else {
            return false
        }
        if let sourceNormalBake {
            guard sourceEdgeEvidence == nil,
                  sourceNormalBake.id == "pass17-trimmed-bsdf-root-normal-v1",
                  sourceNormalBake.sourceMeshbinSHA256.caseInsensitiveCompare(sourceMeshbinSHA256) == .orderedSame,
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceNormalBake.originalCornerNormalSHA256),
                  sourceNormalBake.sourceMaterialSlots.contains(where: { !$0.isEmpty }),
                  sourceNormalBake.leafNormalWeight.isFinite,
                  sourceNormalBake.rootNormalWeight.isFinite,
                  sourceNormalBake.leafNormalWeight >= 0,
                  sourceNormalBake.rootNormalWeight >= 0,
                  abs(sourceNormalBake.leafNormalWeight + sourceNormalBake.rootNormalWeight - 1) <= 1e-6 else {
                return false
            }
            guard self.rootNormalWorldAttribute != nil, !self.rootNormalWorldAttribute!.isEmpty else { return false }
            return true
        }
        if let sourceEdgeEvidence {
            guard self.rootNormalWorldAttribute == nil,
                  sourceEdgeEvidence.id == "pass29-edge-grass-default-up-v1",
                  sourceEdgeEvidence.sourceMeshbinSHA256.caseInsensitiveCompare(sourceMeshbinSHA256) == .orderedSame,
                  sourceEdgeEvidence.sourceAttributesSHA256.caseInsensitiveCompare(sourceAttributesSHA256) == .orderedSame,
                  sourceEdgeEvidence.sourceAttributeSidecar == sourceAttributeSidecar,
                  sourceEdgeEvidence.normalPolicy == "source-corner-normal-plus-default-up-root-v1",
                  sourceEdgeEvidence.outputSpace == "realityKitYUp",
                  !sourceEdgeEvidence.sourceClumpIDAttribute.isEmpty,
                  !sourceEdgeEvidence.sourceBaseCenterAttribute.isEmpty,
                  !sourceEdgeEvidence.sourceBladeShiftAttribute.isEmpty,
                  !sourceEdgeEvidence.heightAttribute.isEmpty,
                  !sourceEdgeEvidence.toneAttribute.isEmpty,
                  !sourceEdgeEvidence.posePreservedFrom.isEmpty else { return false }
            return true
        }
        return false
    }

    fileprivate func validate() throws {
        guard !resourceID.isEmpty, !prototypeID.isEmpty,
              tier == "quality" || tier == "performance",
              !chunkCell.isEmpty, triangleCount > 0, vertexCount > 0,
              boundsRK.count == 6, boundsRK.allSatisfy(\.isFinite),
              uvNames.contains("UV1") || uvNames.contains("Pass29HeightToneUV1"),
              heightToneUV1,
              retentionFraction.map({ $0.isFinite && $0 > 0 && $0 <= 1 }) ?? true,
              sourceSHA256.map(RangeBakedTurfSpatialStreamDescriptor.isSHA256) ?? true,
              runtimeModelSHA256.map(RangeBakedTurfSpatialStreamDescriptor.isSHA256) ?? true,
              sourceMeshbinSHA256.map(RangeBakedTurfSpatialStreamDescriptor.isSHA256) ?? true,
              sourceAttributesSHA256.map(RangeBakedTurfSpatialStreamDescriptor.isSHA256) ?? true,
              estimatedReadBytes.map({ $0 > 0 }) ?? true else {
            throw RangeBakedManifestError.invalidValue("turf-sparse-lod:\(resourceID)")
        }
        if let sourceAttributeSidecar {
            let normalized = sourceAttributeSidecar.replacingOccurrences(of: "\\", with: "/")
            guard !normalized.isEmpty, !normalized.hasPrefix("/"), !normalized.contains(":"),
                  !normalized.split(separator: "/").contains("..") else {
                throw RangeBakedManifestError.invalidValue("turf-sparse-attribute-path:\(resourceID)")
            }
        }
        if let sourceNormalBake {
            guard sourceNormalBake.id == "pass17-trimmed-bsdf-root-normal-v1",
                  sourceNormalBake.sourceMaterialSlots.allSatisfy({ !$0.isEmpty }),
                  sourceNormalBake.leafNormalWeight.isFinite,
                  sourceNormalBake.rootNormalWeight.isFinite,
                  sourceNormalBake.leafNormalWeight >= 0,
                  sourceNormalBake.rootNormalWeight >= 0,
                  abs(sourceNormalBake.leafNormalWeight + sourceNormalBake.rootNormalWeight - 1) <= 1e-6,
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceNormalBake.originalCornerNormalSHA256),
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceNormalBake.sourceMeshbinSHA256) else {
                throw RangeBakedManifestError.invalidValue("turf-sparse-normal-evidence:\(resourceID)")
            }
        }
        if let sourceEdgeEvidence {
            guard sourceNormalBake == nil,
                  sourceEdgeEvidence.id == "pass29-edge-grass-default-up-v1",
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceEdgeEvidence.sourceMeshbinSHA256),
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceEdgeEvidence.sourceAttributesSHA256),
                  !sourceEdgeEvidence.sourceAttributeSidecar.isEmpty,
                  !sourceEdgeEvidence.sourceClumpIDAttribute.isEmpty,
                  !sourceEdgeEvidence.sourceBaseCenterAttribute.isEmpty,
                  !sourceEdgeEvidence.sourceBladeShiftAttribute.isEmpty,
                  !sourceEdgeEvidence.heightAttribute.isEmpty,
                  !sourceEdgeEvidence.toneAttribute.isEmpty,
                  sourceEdgeEvidence.normalPolicy == "source-corner-normal-plus-default-up-root-v1",
                  sourceEdgeEvidence.outputSpace == "realityKitYUp",
                  !sourceEdgeEvidence.posePreservedFrom.isEmpty,
                  sourceEdgeEvidence.sourceMeshbinSHA256.caseInsensitiveCompare(sourceMeshbinSHA256 ?? "") == .orderedSame,
                  sourceEdgeEvidence.sourceAttributesSHA256.caseInsensitiveCompare(sourceAttributesSHA256 ?? "") == .orderedSame,
                  sourceEdgeEvidence.sourceAttributeSidecar == sourceAttributeSidecar else {
                throw RangeBakedManifestError.invalidValue("turf-sparse-edge-evidence:\(resourceID)")
            }
        }
    }
}

/// Additive manifest binding for a compact, indexed distribution stream.  The
/// index is the resource's `path`; `streamPath` points at the separately
/// hashed byte-range payload.  The descriptor deliberately carries the cache
/// budget and variant mapping so a loader never has to infer a working set
/// from the compressed file size or expand the full stream.
public struct RangeBakedTurfSpatialStreamDescriptor: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let streamPath: String
    public let streamSHA256: String
    public let sourceHash: String
    public let recordBytes: Int
    public let headerBytes: Int
    public let pointCount: Int
    public let blockCount: Int
    public let blockRecords: Int
    public let cellSizeMeters: Double
    public let indexDecodedBytes: Int64
    public let maxBlockDecodedBytes: Int64
    public let maxResidentBytes: Int64
    public let gpuBytesPerInstance: Int64
    /// Triangles in the sparse final mesh component (Pass17/Pass29 trimmed
    /// islands). They share the turf profile budget even though they are not
    /// represented as point transforms.
    public let sparseExceptionTriangleCount: Int64?
    /// Decimal variant token -> canonical prototype id.  Decimal strings are
    /// used because the producer's record stores an integer variant token.
    public let variantPrototypeIDs: [String: String]
    /// Scalar field resources needed by stream prototypes.  They remain
    /// explicit dependencies even when the current view selects a model LOD
    /// that does not sample a field, so late field arrival cannot produce a
    /// partially shaded batch.
    public let fieldResourceIDs: [String]
    /// Omitted by legacy manifests, which are explicitly BASIC placement
    /// streams. A present admission never upgrades BASIC to source-operation
    /// output unless every referenced field stream is resident and validated.
    public let operation: RangeBakedTurfOperationAdmission?
    /// Optional source-authored density envelope. Legacy BASIC manifests may
    /// omit it; a staged Native29 stream carries it explicitly.
    public let authoredDensity: RangeBakedTurfDensityEnvelope?
    /// A mesh-only sparse stream has no point/index payload. Profile-specific
    /// USDZ chunks are selected through this descriptor and consumed as shared
    /// model resources. These fields remain optional for legacy point streams.
    public let meshOnlySparse: Bool?
    public let sparseLODResources: [RangeBakedTurfSparseLODResource]?

    /// Final production admission is explicit for both stream shapes. A
    /// point stream needs the independently qualified final-instance
    /// operation; a mesh-only stream needs every selected sparse row to carry
    /// the same typed/runtime/appearance evidence. Keeping this decision on
    /// the descriptor prevents the app loader from accidentally treating the
    /// absence of an operation sidecar as evidence for a mesh-only candidate.
    public var isFinalRuntimeLoadable: Bool {
        if meshOnlySparse == true {
            guard let rows = sparseLODResources, !rows.isEmpty else { return false }
            return rows.allSatisfy(\.isFinalRuntimeLoadable)
        }
        return operation?.isSourceOperationStage == true
    }

    public func admits(_ mode: RangeBakedTurfAdmissionMode) -> Bool {
        switch mode {
        case .production:
            return isFinalRuntimeLoadable
        case .candidateQA:
            if meshOnlySparse == true {
                return !(sparseLODResources ?? []).isEmpty
            }
            return operation != nil
        case .diagnosticValidation:
            // The exact permit owns this decision. A bare manifest must never
            // become diagnostic-loadable by changing a generic enum value.
            return false
        }
    }

    public var geometryStage: RangeBakedTurfGeometryStage {
        guard let operation else { return .basicAuthoredAffine }
        switch operation.stage {
        case "point-diagnostic-operation-v1": return .pointDiagnosticOperation
        case "final-instance-stream-v1": return .finalInstanceStream
        default: return .basicAuthoredAffine
        }
    }

    public init(schemaVersion: String = "pass29.turf-spatial-resource.v1",
                streamPath: String,
                streamSHA256: String,
                sourceHash: String,
                headerBytes: Int,
                recordBytes: Int = 48,
                pointCount: Int,
                blockCount: Int,
                blockRecords: Int,
                cellSizeMeters: Double,
                indexDecodedBytes: Int64,
                maxBlockDecodedBytes: Int64,
                maxResidentBytes: Int64,
                gpuBytesPerInstance: Int64,
                variantPrototypeIDs: [String: String],
                sparseExceptionTriangleCount: Int64 = 0,
                fieldResourceIDs: [String] = [],
                operation: RangeBakedTurfOperationAdmission? = nil,
                authoredDensity: RangeBakedTurfDensityEnvelope? = nil,
                meshOnlySparse: Bool = false,
                sparseLODResources: [RangeBakedTurfSparseLODResource]? = nil) {
        self.schemaVersion = schemaVersion
        self.streamPath = streamPath
        self.streamSHA256 = streamSHA256
        self.sourceHash = sourceHash
        self.recordBytes = recordBytes
        self.headerBytes = headerBytes
        self.pointCount = pointCount
        self.blockCount = blockCount
        self.blockRecords = blockRecords
        self.cellSizeMeters = cellSizeMeters
        self.indexDecodedBytes = indexDecodedBytes
        self.maxBlockDecodedBytes = maxBlockDecodedBytes
        self.maxResidentBytes = maxResidentBytes
        self.gpuBytesPerInstance = gpuBytesPerInstance
        self.sparseExceptionTriangleCount = sparseExceptionTriangleCount
        self.variantPrototypeIDs = variantPrototypeIDs
        self.fieldResourceIDs = fieldResourceIDs
        self.operation = operation
        self.authoredDensity = authoredDensity
        self.meshOnlySparse = meshOnlySparse ? true : nil
        self.sparseLODResources = sparseLODResources
    }

    public func validateWire(resourceID: String) throws {
        let normalized = streamPath.replacingOccurrences(of: "\\", with: "/")
        guard schemaVersion == "pass29.turf-spatial-resource.v1",
              !normalized.isEmpty, !normalized.hasPrefix("/"), !normalized.contains(":"),
              !normalized.split(separator: "/").contains(".."),
              Self.isSHA256(streamSHA256), Self.isSHA256(sourceHash),
              cellSizeMeters.isFinite && cellSizeMeters > 0,
              indexDecodedBytes > 0, maxResidentBytes >= indexDecodedBytes,
              (sparseExceptionTriangleCount ?? 0) >= 0,
              Set(fieldResourceIDs).count == fieldResourceIDs.count,
              fieldResourceIDs.allSatisfy({ !$0.isEmpty }) else {
            throw RangeBakedManifestError.invalidValue("turf-stream:\(resourceID)")
        }
        if meshOnlySparse == true {
            guard normalized.hasSuffix(".json"),
                  recordBytes == 0, headerBytes == 0, pointCount == 0,
                  blockCount == 0, blockRecords == 0,
                  maxBlockDecodedBytes > 0, gpuBytesPerInstance == 0,
                  variantPrototypeIDs.isEmpty,
                  let sparseLODResources, !sparseLODResources.isEmpty,
                  Set(sparseLODResources.map(\.resourceID)).count == sparseLODResources.count else {
                throw RangeBakedManifestError.invalidValue("turf-sparse-stream:\(resourceID)")
            }
            for sparse in sparseLODResources { try sparse.validate() }
        } else {
            guard normalized.hasSuffix(".p29points"), recordBytes == 48, headerBytes >= 13,
                  pointCount >= 0, blockCount >= 0, blockRecords >= 1 && blockRecords <= 65_536,
                  (pointCount == 0 ? blockCount == 0 : blockCount > 0 && blockCount <= pointCount),
                  maxBlockDecodedBytes >= Int64(recordBytes), gpuBytesPerInstance > 0,
                  !variantPrototypeIDs.isEmpty,
                  variantPrototypeIDs.keys.allSatisfy({ Int($0) != nil && Int($0)! >= 0 }),
                  variantPrototypeIDs.values.allSatisfy({ !$0.isEmpty }) else {
                throw RangeBakedManifestError.invalidValue("turf-stream:\(resourceID)")
            }
        }
        if let operation {
            try operation.validate(streamID: resourceID)
            guard operation.sourceHash.caseInsensitiveCompare(sourceHash) == .orderedSame else {
                throw RangeBakedManifestError.invalidValue("turf-operation-source:\(resourceID)")
            }
        }
        if let authoredDensity {
            try authoredDensity.validate(resourceID: resourceID)
        }
    }

    fileprivate static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit }
    }
}

/// Metadata for the producer's `pass29.auxiliary-uv0.v1` mesh variant.  The
/// generated UV0 is a face-varying tangent-frame chart only: it is never an
/// authored image coordinate and must not enable any texture lookup.  A model
/// with genuine source UV0 omits this contract and keeps normal material UV
/// semantics.
public struct RangeBakedAuxiliaryUV0Contract: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let layer: String
    public let semantic: String
    public let sourceUV0Present: Bool
    public let textureLookupAllowed: Bool
    public let geometryChanged: Bool
    public let triangleVertexIndicesPreserved: Bool
    public let triangleMaterialIndicesPreserved: Bool
    public let sourceCornerNormalsCopied: Bool
    public let sourceTriangleCount: Int
    public let outputTriangleCount: Int
    public let sourceMeshbinSHA256: String
    /// Blender's imported tangent calculation can reject a small number of
    /// isolated corner loops even though the mesh/UV chart is valid.  The
    /// floor shader initializes a neutral tangent normal for those corners;
    /// this is explicit data, rather than silently treating the height slot
    /// as a normal when the frame is unavailable.
    public let invalidTBNLoopCount: Int?
    public let tbnFallbackPolicy: String?

    public init(schemaVersion: String = "pass29.auxiliary-uv0.v1",
                layer: String = "UV0",
                semantic: String = "runtime-tangent-frame-only",
                sourceUV0Present: Bool = false,
                textureLookupAllowed: Bool = false,
                geometryChanged: Bool = false,
                triangleVertexIndicesPreserved: Bool = true,
                triangleMaterialIndicesPreserved: Bool = true,
                sourceCornerNormalsCopied: Bool = true,
                sourceTriangleCount: Int,
                outputTriangleCount: Int,
                sourceMeshbinSHA256: String,
                invalidTBNLoopCount: Int? = nil,
                tbnFallbackPolicy: String? = nil) {
        self.schemaVersion = schemaVersion
        self.layer = layer
        self.semantic = semantic
        self.sourceUV0Present = sourceUV0Present
        self.textureLookupAllowed = textureLookupAllowed
        self.geometryChanged = geometryChanged
        self.triangleVertexIndicesPreserved = triangleVertexIndicesPreserved
        self.triangleMaterialIndicesPreserved = triangleMaterialIndicesPreserved
        self.sourceCornerNormalsCopied = sourceCornerNormalsCopied
        self.sourceTriangleCount = sourceTriangleCount
        self.outputTriangleCount = outputTriangleCount
        self.sourceMeshbinSHA256 = sourceMeshbinSHA256
        self.invalidTBNLoopCount = invalidTBNLoopCount
        self.tbnFallbackPolicy = tbnFallbackPolicy
    }

    fileprivate func validate(resource: RangeBakedResource) throws {
        guard resource.kind == .model,
              schemaVersion == "pass29.auxiliary-uv0.v1",
              layer == "UV0",
              semantic == "runtime-tangent-frame-only",
              sourceUV0Present == false,
              textureLookupAllowed == false,
              resource.uvNames?.contains(layer) == true,
              geometryChanged == false,
              triangleVertexIndicesPreserved,
              triangleMaterialIndicesPreserved,
              sourceCornerNormalsCopied,
              sourceTriangleCount > 0,
              outputTriangleCount == sourceTriangleCount,
              outputTriangleCount == resource.triangleCount,
              sourceMeshbinSHA256.count == 64,
              sourceMeshbinSHA256.allSatisfy(\.isHexDigit),
              invalidTBNLoopCount.map({ $0 >= 0 && $0 <= outputTriangleCount * 3 }) ?? true,
              tbnFallbackPolicy.map({ $0 == "preserve-imported-source-normal-when-calculated-frame-is-degenerate" }) ?? true else {
            throw RangeBakedManifestError.invalidValue("auxiliary-uv0:\(resource.id)")
        }
    }
}

/// Evidence for the roof frame derivative export.  This is intentionally a
/// separate wire contract from `RangeBakedAuxiliaryUV0Contract`: the roof
/// exporter proves indexed point/loop preservation and imported TBN quality,
/// but it does not emit the meshbin triangle/material/corner-normal proof
/// required by the general auxiliary-frame contract.
public struct RangeBakedRoofFrameContract: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let layer: String
    public let semantic: String
    public let sourceUV0Present: Bool
    public let textureLookupAllowed: Bool
    public let geometryChanged: Bool
    public let indexedPointsPreserved: Bool
    public let sourcePointCount: Int
    public let sourceLoopCount: Int
    public let sourceTriangleCount: Int
    public let outputTriangleCount: Int
    public let importedUVNames: [String]
    public let invalidTBNLoopCount: Int?
    public let invalidTBNLoopFraction: Double?
    public let tbnFallbackPolicy: String?
    public let sourceMeshStagePointMaxAbsError: Double?
    public let chart: String?
    public let sourceSHA256: String
    public let candidateSHA256: String

    fileprivate func validate(resource: RangeBakedResource) throws {
        guard resource.kind == .model,
              schemaVersion == "pass29.roof-frame-uv0.v1",
              layer == "UV0",
              semantic == "runtime-tangent-frame-only",
              sourceUV0Present == false,
              textureLookupAllowed == false,
              geometryChanged == false,
              indexedPointsPreserved,
              sourcePointCount > 0,
              sourceLoopCount > 0,
              sourceTriangleCount > 0,
              outputTriangleCount == sourceTriangleCount,
              outputTriangleCount == resource.triangleCount,
              !importedUVNames.isEmpty,
              importedUVNames.allSatisfy({ !$0.isEmpty }),
              invalidTBNLoopCount.map({ $0 >= 0 && $0 <= sourceLoopCount }) ?? true,
              invalidTBNLoopFraction.map({ $0.isFinite && $0 >= 0 && $0 <= 1 }) ?? true,
              tbnFallbackPolicy == "preserve-imported-source-normal-on-degenerate-frame-loops",
              sourceMeshStagePointMaxAbsError.map({ $0.isFinite && $0 >= 0 && $0 <= 2e-5 }) ?? false,
              !(chart ?? "").isEmpty,
              sourceSHA256.count == 64,
              sourceSHA256.allSatisfy(\.isHexDigit),
              candidateSHA256 == resource.sha256,
              candidateSHA256.count == 64,
              candidateSHA256.allSatisfy(\.isHexDigit) else {
            throw RangeBakedManifestError.invalidValue("roof-frame:\(resource.id)")
        }
    }
}

public struct RangeBakedResource: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: RangeBakedResourceKind
    public let path: String
    public let sha256: String
    public let dependencies: [String]
    public let residencyGroup: String
    public let estimatedDecodedBytes: Int64
    public let triangleCount: Int
    public let submissionCount: Int
    public let width: Int?
    public let height: Int?
    public let mipLevels: Int?
    public let uvScale: Vector3D?
    /// Decode semantics are part of the cache key. The same bytes are not
    /// interchangeable when one binding is sRGB color and another is a
    /// linear scalar or tangent-space normal.
    public let colorSpace: String?
    public let semantic: String?
    public let channels: Int?
    /// Explicit raw texture storage format for numerical payloads. Image
    /// resources may leave this nil; packed forest receivers require
    /// `RGBA16Float` and are uploaded without image/EXR decoding.
    public let format: String?
    public let textureDecode: RangeTextureDecodePolicy?
    public let suppliedTextureMips: RangeSuppliedTextureMips?
    public let sourceRampWeightMips: RangeSourceRampWeightMips?
    public let scalarField: RangeBakedScalarFieldDescriptor?
    public let turfSpatial: RangeBakedTurfSpatialStreamDescriptor?
    public let turfOperationFields: RangeBakedTurfOperationFieldsDescriptor?
    public let auxiliaryUV0: RangeBakedAuxiliaryUV0Contract?
    public let roofFrame: RangeBakedRoofFrameContract?
    /// Producer proof for named model attributes and imported UV sets. A
    /// procedural recipe must not infer this from its own JSON fields.
    public let uvNames: [String]?
    public let attributeContract: String?

    // v59r2 keeps the resource identity fields stable, but a few legacy
    // texture/model rows omit the planner-only accounting fields.  Defaults
    // on the memberwise initializer are not used by Codable synthesis, so
    // decode those rows explicitly.  This is a parser compatibility shim;
    // it does not alter the sealed manifest bytes or resource admission.
    private enum CodingKeys: String, CodingKey {
        case id, kind, path, sha256, dependencies, residencyGroup
        case estimatedDecodedBytes, triangleCount, submissionCount
        case width, height, mipLevels, uvScale, colorSpace, semantic, channels, format, textureDecode, suppliedTextureMips, sourceRampWeightMips
        case scalarField, turfSpatial, turfOperationFields, auxiliaryUV0, roofFrame
        case uvNames, attributeContract
        case decodedBytes, bytes, rawBytes, estimatedRawBytes, decodedMemory
    }

    private struct DecodedMemory: Decodable {
        let bytes: Int64?
    }

    public init(id: String, kind: RangeBakedResourceKind, path: String, sha256: String, dependencies: [String] = [], residencyGroup: String, estimatedDecodedBytes: Int64, triangleCount: Int = 0, submissionCount: Int = 1, width: Int? = nil, height: Int? = nil, mipLevels: Int? = nil, uvScale: Vector3D? = nil, colorSpace: String? = nil, semantic: String? = nil, channels: Int? = nil, format: String? = nil, textureDecode: RangeTextureDecodePolicy? = nil, suppliedTextureMips: RangeSuppliedTextureMips? = nil, sourceRampWeightMips: RangeSourceRampWeightMips? = nil, scalarField: RangeBakedScalarFieldDescriptor? = nil, turfSpatial: RangeBakedTurfSpatialStreamDescriptor? = nil, turfOperationFields: RangeBakedTurfOperationFieldsDescriptor? = nil) {
        self.init(id: id, kind: kind, path: path, sha256: sha256, dependencies: dependencies,
                  residencyGroup: residencyGroup, estimatedDecodedBytes: estimatedDecodedBytes,
                  triangleCount: triangleCount, submissionCount: submissionCount, width: width,
                  height: height, mipLevels: mipLevels, uvScale: uvScale, colorSpace: colorSpace,
                  semantic: semantic, channels: channels, format: format, textureDecode: textureDecode, suppliedTextureMips: suppliedTextureMips, sourceRampWeightMips: sourceRampWeightMips, scalarField: scalarField,
                  turfSpatial: turfSpatial, turfOperationFields: turfOperationFields,
                  auxiliaryUV0: nil, roofFrame: nil, uvNames: nil, attributeContract: nil)
    }

    public init(id: String, kind: RangeBakedResourceKind, path: String, sha256: String, dependencies: [String] = [], residencyGroup: String, estimatedDecodedBytes: Int64, triangleCount: Int = 0, submissionCount: Int = 1, width: Int? = nil, height: Int? = nil, mipLevels: Int? = nil, uvScale: Vector3D? = nil, colorSpace: String? = nil, semantic: String? = nil, channels: Int? = nil, format: String? = nil, textureDecode: RangeTextureDecodePolicy? = nil, suppliedTextureMips: RangeSuppliedTextureMips? = nil, sourceRampWeightMips: RangeSourceRampWeightMips? = nil, scalarField: RangeBakedScalarFieldDescriptor? = nil, turfSpatial: RangeBakedTurfSpatialStreamDescriptor? = nil, turfOperationFields: RangeBakedTurfOperationFieldsDescriptor? = nil, auxiliaryUV0: RangeBakedAuxiliaryUV0Contract? = nil, roofFrame: RangeBakedRoofFrameContract? = nil, uvNames: [String]? = nil, attributeContract: String? = nil) {
        self.id=id; self.kind=kind; self.path=path; self.sha256=sha256; self.dependencies=dependencies; self.residencyGroup=residencyGroup; self.estimatedDecodedBytes=estimatedDecodedBytes; self.triangleCount=triangleCount; self.submissionCount=submissionCount; self.width=width; self.height=height; self.mipLevels=mipLevels; self.uvScale=uvScale; self.colorSpace=colorSpace; self.semantic=semantic; self.channels=channels; self.format=format; self.textureDecode=textureDecode; self.suppliedTextureMips=suppliedTextureMips; self.sourceRampWeightMips=sourceRampWeightMips; self.scalarField=scalarField; self.turfSpatial=turfSpatial; self.turfOperationFields=turfOperationFields; self.auxiliaryUV0=auxiliaryUV0; self.roofFrame=roofFrame; self.uvNames=uvNames; self.attributeContract=attributeContract
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(RangeBakedResourceKind.self, forKey: .kind)
        path = try container.decode(String.self, forKey: .path)
        sha256 = try container.decode(String.self, forKey: .sha256)
        dependencies = try container.decodeIfPresent([String].self, forKey: .dependencies) ?? []
        residencyGroup = try container.decode(String.self, forKey: .residencyGroup)

        let decodedMemoryBytes = try container.decodeIfPresent(DecodedMemory.self, forKey: .decodedMemory)?.bytes
        let explicitEstimate = try container.decodeIfPresent(Int64.self, forKey: .estimatedDecodedBytes)
        let decodedBytes = try container.decodeIfPresent(Int64.self, forKey: .decodedBytes)
        let encodedBytes = try container.decodeIfPresent(Int64.self, forKey: .bytes)
        let rawBytes = try container.decodeIfPresent(Int64.self, forKey: .rawBytes)
        let estimatedRawBytes = try container.decodeIfPresent(Int64.self, forKey: .estimatedRawBytes)
        estimatedDecodedBytes = explicitEstimate ?? decodedBytes ?? encodedBytes ?? rawBytes ?? estimatedRawBytes ?? decodedMemoryBytes ?? 1
        triangleCount = try container.decodeIfPresent(Int.self, forKey: .triangleCount) ?? 0
        submissionCount = try container.decodeIfPresent(Int.self, forKey: .submissionCount) ?? 1
        width = try container.decodeIfPresent(Int.self, forKey: .width)
        height = try container.decodeIfPresent(Int.self, forKey: .height)
        mipLevels = try container.decodeIfPresent(Int.self, forKey: .mipLevels)
        uvScale = try container.decodeIfPresent(Vector3D.self, forKey: .uvScale)
        let decodedSemantic = try container.decodeIfPresent(String.self, forKey: .semantic)
        semantic = decodedSemantic
        let decodedColorSpace = try container.decodeIfPresent(String.self, forKey: .colorSpace)
        // Captured fixed-fan numeric atlases/endpoints omit this redundant
        // field in v59r2; their semantic is the sealed non-color ABI.
        if decodedColorSpace == nil,
           kind == .texture,
           let decodedSemantic,
           ["fixedFanRadiance", "fixedFanRandomEndpointRadiance", "fixedFanMetadata"].contains(decodedSemantic) {
            colorSpace = "Non-Color"
        } else {
            colorSpace = decodedColorSpace
        }
        channels = try container.decodeIfPresent(Int.self, forKey: .channels)
        format = try container.decodeIfPresent(String.self, forKey: .format)
        textureDecode = try container.decodeIfPresent(RangeTextureDecodePolicy.self, forKey: .textureDecode)
        suppliedTextureMips = try container.decodeIfPresent(RangeSuppliedTextureMips.self, forKey: .suppliedTextureMips)
        sourceRampWeightMips = try container.decodeIfPresent(RangeSourceRampWeightMips.self, forKey: .sourceRampWeightMips)
        scalarField = try container.decodeIfPresent(RangeBakedScalarFieldDescriptor.self, forKey: .scalarField)
        turfSpatial = try container.decodeIfPresent(RangeBakedTurfSpatialStreamDescriptor.self, forKey: .turfSpatial)
        turfOperationFields = try container.decodeIfPresent(RangeBakedTurfOperationFieldsDescriptor.self, forKey: .turfOperationFields)
        auxiliaryUV0 = try container.decodeIfPresent(RangeBakedAuxiliaryUV0Contract.self, forKey: .auxiliaryUV0)
        roofFrame = try container.decodeIfPresent(RangeBakedRoofFrameContract.self, forKey: .roofFrame)
        uvNames = try container.decodeIfPresent([String].self, forKey: .uvNames)
        attributeContract = try container.decodeIfPresent(String.self, forKey: .attributeContract)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(path, forKey: .path)
        try container.encode(sha256, forKey: .sha256)
        try container.encode(dependencies, forKey: .dependencies)
        try container.encode(residencyGroup, forKey: .residencyGroup)
        try container.encode(estimatedDecodedBytes, forKey: .estimatedDecodedBytes)
        try container.encode(triangleCount, forKey: .triangleCount)
        try container.encode(submissionCount, forKey: .submissionCount)
        try container.encodeIfPresent(width, forKey: .width)
        try container.encodeIfPresent(height, forKey: .height)
        try container.encodeIfPresent(mipLevels, forKey: .mipLevels)
        try container.encodeIfPresent(uvScale, forKey: .uvScale)
        try container.encodeIfPresent(colorSpace, forKey: .colorSpace)
        try container.encodeIfPresent(semantic, forKey: .semantic)
        try container.encodeIfPresent(channels, forKey: .channels)
        try container.encodeIfPresent(format, forKey: .format)
        try container.encodeIfPresent(textureDecode, forKey: .textureDecode)
        try container.encodeIfPresent(suppliedTextureMips, forKey: .suppliedTextureMips)
        try container.encodeIfPresent(sourceRampWeightMips, forKey: .sourceRampWeightMips)
        try container.encodeIfPresent(scalarField, forKey: .scalarField)
        try container.encodeIfPresent(turfSpatial, forKey: .turfSpatial)
        try container.encodeIfPresent(turfOperationFields, forKey: .turfOperationFields)
        try container.encodeIfPresent(auxiliaryUV0, forKey: .auxiliaryUV0)
        try container.encodeIfPresent(roofFrame, forKey: .roofFrame)
        try container.encodeIfPresent(uvNames, forKey: .uvNames)
        try container.encodeIfPresent(attributeContract, forKey: .attributeContract)
    }
}

/// A declared receiver/caster split for the two-light field handoff. The
/// layer names are compile-time identities on Apple6+; keeping the role
/// contract in the portable manifest lets residency and renderer code make
/// the same decision before RealityKit is available. A field ratio covers
/// forest-to-ground receivers only, so matched close trees remain SunA
/// casters for self-shadow and non-ground receivers retain source fallback.
public struct RangeBakedTwinSunLayerRole: Codable, Equatable, Sendable {
    public let illuminationLayers: [String]
    public let shadowCasterLayers: [String]
    public let purpose: String?

    public init(illuminationLayers: [String], shadowCasterLayers: [String], purpose: String? = nil) {
        self.illuminationLayers = illuminationLayers
        self.shadowCasterLayers = shadowCasterLayers
        self.purpose = purpose
    }

    public var isValid: Bool {
        func validNames(_ values: [String]) -> Bool {
            !values.isEmpty && Set(values).count == values.count && values.allSatisfy {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        return validNames(illuminationLayers) && validNames(shadowCasterLayers) &&
            (purpose == nil || !purpose!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

public struct RangeBakedTwinSunLayerContract: Codable, Equatable, Sendable {
    public static let schema = "pass29.twin-sun-render-layer-contract.v1"
    public let schemaID: String
    public let status: String
    public let sunA: RangeBakedTwinSunLayerRole
    public let sunB: RangeBakedTwinSunLayerRole
    public let fieldCoverage: String?
    public let farPrelitCards: String?
    public let unsupportedFallback: String?
    /// Texture IDs that must be resident before the Apple6 twin-sun split can
    /// be activated.  An empty list deliberately leaves the contract in its
    /// PC-declared/pending state; it cannot accidentally suppress source
    /// forest casters on a manifest that forgot to bind the field.
    public let requiredFieldResourceIDs: [String]
    /// Immutable readiness evidence for the field/consumer pair.  This is
    /// checked alongside the live residency snapshot by the view; it is not a
    /// claim that Apple execution has run.
    public let readinessReceiptSHA256: String?

    private enum CodingKeys: String, CodingKey {
        case schemaID = "schema", status, sunA, sunB, fieldCoverage, farPrelitCards, unsupportedFallback
        case requiredFieldResourceIDs, readinessReceiptSHA256
    }

    public init(schemaID: String = RangeBakedTwinSunLayerContract.schema,
                status: String = "pc-declared-apple6-runtime-admission-pending",
                sunA: RangeBakedTwinSunLayerRole = RangeBakedTwinSunLayerRole(
                    illuminationLayers: ["receiver-nonfield"],
                    shadowCasterLayers: ["caster-a"],
                    purpose: "source-equivalent non-ground illumination plus retained close-tree self-shadow"),
                sunB: RangeBakedTwinSunLayerRole = RangeBakedTwinSunLayerRole(
                    illuminationLayers: ["receiver-field"],
                    shadowCasterLayers: ["caster-b"],
                    purpose: "terrain/turf field-ground illumination and balls/props/unmatched caster shadows"),
                fieldCoverage: String? = "forest-to-source-terrain/turf receiver ratio only; no automatic water/wood/roof/prop/forest-crown coverage",
                farPrelitCards: String? = "retain captured self-shading but do not register far cards as live forest casters",
                unsupportedFallback: String? = "retain source fallback owners and do not claim field/shadow equivalence",
                requiredFieldResourceIDs: [String] = [],
                readinessReceiptSHA256: String? = nil) {
        self.schemaID = schemaID
        self.status = status
        self.sunA = sunA
        self.sunB = sunB
        self.fieldCoverage = fieldCoverage
        self.farPrelitCards = farPrelitCards
        self.unsupportedFallback = unsupportedFallback
        self.requiredFieldResourceIDs = requiredFieldResourceIDs
        self.readinessReceiptSHA256 = readinessReceiptSHA256
    }

    public var isValid: Bool {
        guard schemaID == Self.schema,
              !status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              sunA.isValid,
              sunB.isValid,
              Set(sunA.illuminationLayers).isDisjoint(with: sunB.illuminationLayers),
              Set(sunA.shadowCasterLayers).isDisjoint(with: sunB.shadowCasterLayers),
              Set(requiredFieldResourceIDs).count == requiredFieldResourceIDs.count,
              requiredFieldResourceIDs.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              readinessReceiptSHA256.map(RangeBakedTurfSpatialStreamDescriptor.isSHA256) ?? true else {
            return false
        }
        return [fieldCoverage, farPrelitCards, unsupportedFallback].compactMap { $0 }.allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Legacy manifests remain decodable and use the single-sun fallback;
    /// Apple6 role activation additionally requires the independent four-bit
    /// layer contract introduced by R2.
    public var hasIndependentLayerBits: Bool {
        Set(sunA.illuminationLayers) == Set(["receiver-nonfield"]) &&
            Set(sunA.shadowCasterLayers) == Set(["caster-a"]) &&
            Set(sunB.illuminationLayers) == Set(["receiver-field"]) &&
            Set(sunB.shadowCasterLayers) == Set(["caster-b"])
    }

    /// A manifest may carry the complete role contract while still waiting
    /// for field resources/readiness evidence. Runtime activation requires
    /// this stronger state; source fallback remains active otherwise.
    public var isFieldReadyForAppleRuntime: Bool {
        isValid && hasIndependentLayerBits && !requiredFieldResourceIDs.isEmpty && readinessReceiptSHA256 != nil &&
            status == "apple6-field-ready"
    }
}

/// Source-qualified one-hop receiver/caster admission for the optional
/// role-scoped runtime path.  Legacy manifests omit this descriptor and keep
/// the conservative cell/owner semantics.  IDs are intentionally explicit:
/// runtime selection never infers a role from a family/category string.
public struct RangeRoleScopedShadowSources: Codable, Equatable, Sendable {
    public let instanceIDs: [String]
    public let staticResourceIDs: [String]

    public init(instanceIDs: [String] = [], staticResourceIDs: [String] = []) {
        self.instanceIDs = instanceIDs
        self.staticResourceIDs = staticResourceIDs
    }
}

public struct RangeRoleScopedShadowReceiverCell: Codable, Equatable, Sendable {
    public let receiverCellID: String
    public let sunA: RangeRoleScopedShadowSources
    public let sunB: RangeRoleScopedShadowSources

    public init(receiverCellID: String,
                sunA: RangeRoleScopedShadowSources = RangeRoleScopedShadowSources(),
                sunB: RangeRoleScopedShadowSources = RangeRoleScopedShadowSources()) {
        self.receiverCellID = receiverCellID
        self.sunA = sunA
        self.sunB = sunB
    }
}

/// A bounded Source receiver footprint.  The optional role descriptor keeps
/// this table separate from storage-cell membership so a large global cell
/// cannot make every Ocean owner (or its casters) active for every camera.
public struct RangeRoleScopedShadowReceiverScope: Codable, Equatable, Sendable {
    public let scopeID: String
    public let receiverInstanceIDs: [String]
    public let boundsMinimum: Vector3D
    public let boundsMaximum: Vector3D
    public let sunA: RangeRoleScopedShadowSources
    public let sunB: RangeRoleScopedShadowSources

    public init(scopeID: String,
                receiverInstanceIDs: [String],
                boundsMinimum: Vector3D,
                boundsMaximum: Vector3D,
                sunA: RangeRoleScopedShadowSources = RangeRoleScopedShadowSources(),
                sunB: RangeRoleScopedShadowSources = RangeRoleScopedShadowSources()) {
        self.scopeID = scopeID
        self.receiverInstanceIDs = receiverInstanceIDs
        self.boundsMinimum = boundsMinimum
        self.boundsMaximum = boundsMaximum
        self.sunA = sunA
        self.sunB = sunB
    }

    public var isStructurallyValid: Bool {
        !scopeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !receiverInstanceIDs.isEmpty &&
            Set(receiverInstanceIDs).count == receiverInstanceIDs.count &&
            receiverInstanceIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            boundsMinimum.isFinite && boundsMaximum.isFinite &&
            boundsMinimum.x <= boundsMaximum.x &&
            boundsMinimum.y <= boundsMaximum.y &&
            boundsMinimum.z <= boundsMaximum.z &&
            [sunA.instanceIDs, sunA.staticResourceIDs,
             sunB.instanceIDs, sunB.staticResourceIDs].allSatisfy {
                Set($0).count == $0.count &&
                    $0.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }
    }
}

/// Authenticated ordinary receiver geometry for a role-scoped projection.
/// This is the transformed Source geometry envelope for one receiver cell,
/// not the storage-cell box. The producer must derive it from the represented
/// instances, Turf point blocks and sparse chunks before writing the role
/// proof. A present table is sorted and bound into both role and graph
/// canonical projections; it is never inferred from cell membership.
public struct RangeRoleScopedShadowReceiverGeometryEnvelope: Codable, Equatable, Sendable {
    public let receiverCellID: String
    public let boundsMinimum: Vector3D
    public let boundsMaximum: Vector3D

    public init(receiverCellID: String,
                boundsMinimum: Vector3D,
                boundsMaximum: Vector3D) {
        self.receiverCellID = receiverCellID
        self.boundsMinimum = boundsMinimum
        self.boundsMaximum = boundsMaximum
    }

    public var isStructurallyValid: Bool {
        !receiverCellID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            boundsMinimum.isFinite && boundsMaximum.isFinite &&
            boundsMinimum.x <= boundsMaximum.x &&
            boundsMinimum.y <= boundsMaximum.y &&
            boundsMinimum.z <= boundsMaximum.z
    }
}

/// A typed binding to the selected packed receiver field.  The catalog digest
/// is checked against the decoded manifest resource; the format and source
/// qualification are checked as well, so a producer cannot activate an
/// optimized graph with a merely SHA-shaped placeholder.
public struct RangeRoleScopedShadowFieldProof: Codable, Equatable, Sendable {
    public let profileID: String
    public let resourceID: String
    public let catalogSHA256: String
    public let format: String
    public let sourceQualification: String

    public init(profileID: String,
                resourceID: String,
                catalogSHA256: String,
                format: String,
                sourceQualification: String) {
        self.profileID = profileID
        self.resourceID = resourceID
        self.catalogSHA256 = catalogSHA256
        self.format = format
        self.sourceQualification = sourceQualification
    }

    public var isStructurallyValid: Bool {
        !profileID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !resourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(catalogSHA256) &&
            !format.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !sourceQualification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Complete numerical camera context for a receiver-group override.  A
/// camera name is only a label; admission uses this immutable projection so
/// a copied Tee contract cannot silently activate for a different pose,
/// viewport, or projection.  The drawable dimensions are physical pixels,
/// matching the producer's runtime cost and QA authority.
public struct RangeRoleScopedShadowCameraContext: Codable, Equatable, Sendable {
    public let cameraID: String
    /// The producer-side mode authority for this numerical camera contract.
    /// It is optional on the wire for legacy decode, but a static receiver
    /// group requires the explicit `staticTee` value on both sides.
    public let contextAuthority: RangeCameraContextAuthority?
    public let positionRealityKit: Vector3D
    public let lookAtRealityKit: Vector3D
    public let upRealityKit: Vector3D
    public let verticalFOVDegrees: Double
    public let aspect: Double
    public let nearMeters: Double
    public let farMeters: Double
    public let drawableWidthPixels: Double
    public let drawableHeightPixels: Double
    public let expectedCellIDs: [String]
    public let projectionFingerprint: String

    public init(cameraID: String,
                contextAuthority: RangeCameraContextAuthority? = .staticTee,
                positionRealityKit: Vector3D,
                lookAtRealityKit: Vector3D,
                upRealityKit: Vector3D,
                verticalFOVDegrees: Double,
                aspect: Double,
                nearMeters: Double,
                farMeters: Double,
                drawableWidthPixels: Double,
                drawableHeightPixels: Double,
                expectedCellIDs: [String],
                projectionFingerprint: String) {
        self.cameraID = cameraID
        self.contextAuthority = contextAuthority
        self.positionRealityKit = positionRealityKit
        self.lookAtRealityKit = lookAtRealityKit
        self.upRealityKit = upRealityKit
        self.verticalFOVDegrees = verticalFOVDegrees
        self.aspect = aspect
        self.nearMeters = nearMeters
        self.farMeters = farMeters
        self.drawableWidthPixels = drawableWidthPixels
        self.drawableHeightPixels = drawableHeightPixels
        self.expectedCellIDs = expectedCellIDs
        self.projectionFingerprint = projectionFingerprint
    }

    public var isStructurallyValid: Bool {
        !cameraID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (contextAuthority == nil || contextAuthority == .staticTee) &&
            positionRealityKit.isFinite && lookAtRealityKit.isFinite && upRealityKit.isFinite &&
            verticalFOVDegrees.isFinite && verticalFOVDegrees > 0 && verticalFOVDegrees < 180 &&
            aspect.isFinite && aspect > 0 && nearMeters.isFinite && nearMeters > 0 &&
            farMeters.isFinite && farMeters > nearMeters &&
            drawableWidthPixels.isFinite && drawableWidthPixels > 0 &&
            drawableHeightPixels.isFinite && drawableHeightPixels > 0 &&
            !expectedCellIDs.isEmpty && Set(expectedCellIDs).count == expectedCellIDs.count &&
            expectedCellIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            !projectionFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Exact-static admission has a small numerical tolerance solely for
    /// Float-to-Double reconstruction at the Swift/JSON boundary. It is
    /// intentionally far below a meaningful camera or frustum change.
    public func matches(_ sample: RangeCameraSample) -> Bool {
        guard isStructurallyValid,
              cameraID == "camera.tee",
              contextAuthority == .staticTee,
              sample.contextAuthority == .staticTee,
              sample.positionRealityKit.isFinite,
              sample.lookAtRealityKit.isFinite,
              sample.upRealityKit.isFinite else { return false }
        let epsilon = 1e-7
        func close(_ a: Double, _ b: Double) -> Bool {
            abs(a - b) <= epsilon * max(1, abs(a), abs(b))
        }
        func close(_ a: Vector3D, _ b: Vector3D) -> Bool {
            close(a.x, b.x) && close(a.y, b.y) && close(a.z, b.z)
        }
        let sampleWidth = sample.viewportHeightPixels * sample.aspect
        return close(positionRealityKit, sample.positionRealityKit) &&
            close(lookAtRealityKit, sample.lookAtRealityKit) &&
            close(upRealityKit, sample.upRealityKit) &&
            close(verticalFOVDegrees, sample.verticalFOVDegrees) &&
            close(aspect, sample.aspect) &&
            close(nearMeters, sample.nearMeters) &&
            close(farMeters, sample.farMeters) &&
            close(drawableHeightPixels, sample.viewportHeightPixels) &&
            close(drawableWidthPixels, sampleWidth) &&
            Set(expectedCellIDs) == Set(sample.cellIDs)
    }
}

/// Live contract for one non-Headlands owner contributing to a mixed-cell
/// receiver remainder.  The selected LOD resource and its effective transform
/// are part of the contract; material/height closure is bound to the same
/// selected LOD rather than the prototype's base table.
public struct RangeRoleScopedShadowRemainderOwnerContract: Codable, Equatable, Sendable {
    public let ownerInstanceID: String
    public let prototypeID: String
    public let lodID: String
    public let modelResourceID: String
    public let modelResourceSHA256: String
    public let modelTriangleCount: Int
    public let effectiveTransformColumnMajor: [Double]
    public let materialIDs: [String]
    public let heightResourceIDs: [String]
    public let materialContractFingerprint: String

    public init(ownerInstanceID: String,
                prototypeID: String,
                lodID: String,
                modelResourceID: String,
                modelResourceSHA256: String,
                modelTriangleCount: Int,
                effectiveTransformColumnMajor: [Double],
                materialIDs: [String],
                heightResourceIDs: [String],
                materialContractFingerprint: String) {
        self.ownerInstanceID = ownerInstanceID
        self.prototypeID = prototypeID
        self.lodID = lodID
        self.modelResourceID = modelResourceID
        self.modelResourceSHA256 = modelResourceSHA256
        self.modelTriangleCount = modelTriangleCount
        self.effectiveTransformColumnMajor = effectiveTransformColumnMajor
        self.materialIDs = materialIDs
        self.heightResourceIDs = heightResourceIDs
        self.materialContractFingerprint = materialContractFingerprint
    }

    public var isStructurallyValid: Bool {
        !ownerInstanceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !prototypeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !lodID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !modelResourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(modelResourceSHA256) &&
            modelTriangleCount >= 0 &&
            effectiveTransformColumnMajor.count == 16 &&
            effectiveTransformColumnMajor.allSatisfy { $0.isFinite && Float($0).isFinite } &&
            effectiveTransformColumnMajor[3] == 0 && effectiveTransformColumnMajor[7] == 0 &&
            effectiveTransformColumnMajor[11] == 0 && effectiveTransformColumnMajor[15] == 1 &&
            Set(materialIDs).count == materialIDs.count &&
            materialIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            Set(heightResourceIDs).count == heightResourceIDs.count &&
            heightResourceIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(materialContractFingerprint)
    }
}

/// Live contract for every Source caster consulted while compiling a typed
/// receiver remainder.  Receiver-owner contracts alone are insufficient: a
/// caster whose bounds were negative for one receiver can move into the cone
/// without changing the receiver group.  The exact selected-LOD resource,
/// transform, material/height closure, and owner-cell membership are therefore
/// bound for every caster input used by the producer's negative decisions.
public struct RangeRoleScopedShadowCasterInputContract: Codable, Equatable, Sendable {
    public let ownerInstanceID: String
    public let cellIDs: [String]
    public let prototypeID: String
    public let lodID: String
    public let modelResourceID: String
    public let modelResourceSHA256: String
    public let modelTriangleCount: Int
    public let effectiveTransformColumnMajor: [Double]
    public let materialIDs: [String]
    public let heightResourceIDs: [String]
    public let materialContractFingerprint: String

    public init(ownerInstanceID: String,
                cellIDs: [String],
                prototypeID: String,
                lodID: String,
                modelResourceID: String,
                modelResourceSHA256: String,
                modelTriangleCount: Int,
                effectiveTransformColumnMajor: [Double],
                materialIDs: [String],
                heightResourceIDs: [String],
                materialContractFingerprint: String) {
        self.ownerInstanceID = ownerInstanceID
        self.cellIDs = cellIDs
        self.prototypeID = prototypeID
        self.lodID = lodID
        self.modelResourceID = modelResourceID
        self.modelResourceSHA256 = modelResourceSHA256
        self.modelTriangleCount = modelTriangleCount
        self.effectiveTransformColumnMajor = effectiveTransformColumnMajor
        self.materialIDs = materialIDs
        self.heightResourceIDs = heightResourceIDs
        self.materialContractFingerprint = materialContractFingerprint
    }

    public var isStructurallyValid: Bool {
        !ownerInstanceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !cellIDs.isEmpty && Set(cellIDs).count == cellIDs.count &&
            cellIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            !prototypeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !lodID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !modelResourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(modelResourceSHA256) &&
            modelTriangleCount >= 0 &&
            effectiveTransformColumnMajor.count == 16 &&
            effectiveTransformColumnMajor.allSatisfy { $0.isFinite && Float($0).isFinite } &&
            effectiveTransformColumnMajor[3] == 0 && effectiveTransformColumnMajor[7] == 0 &&
            effectiveTransformColumnMajor[11] == 0 && effectiveTransformColumnMajor[15] == 1 &&
            Set(materialIDs).count == materialIDs.count &&
            materialIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            Set(heightResourceIDs).count == heightResourceIDs.count &&
            heightResourceIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(materialContractFingerprint)
    }
}

/// Canonical owner-cell membership used by receiver-group live revalidation.
/// It intentionally covers every decoded cell, including cells unrelated to
/// the current camera, so an added/moved/removed caster cannot bypass a typed
/// negative-cone decision by changing only its owner cell.
public func rangeLiveReceiverMembershipFingerprint(_ assets: RangeBakedAssetManifest) -> String {
    let rows = assets.cells
        .sorted { RangeCanonicalWire.utf8OrdinalLess($0.id, $1.id) }
        .map { cell in
            let instanceIDs = RangeCanonicalWire.utf8Sorted(cell.instances.map(\.id)).joined(separator: ",")
            return "\(cell.id):\(instanceIDs)"
        }
        .joined(separator: "|")
    return RangeCanonicalWire.sha256Hex(Data(rows.utf8))
}

/// A producer-authenticated receiver-group replacement.  The ordinary cell
/// row remains present and is the fallback.  `remainder` is a fresh
/// per-receiver union produced without subtracting a caster-ID set from a
/// broad union; when another receiver needs the Headlands owner it retains
/// that owner in the remainder.  This makes a zero-saving group truthful
/// while preventing the historical global Tee-only scope regression.
public struct RangeRoleScopedShadowReceiverGroup: Codable, Equatable, Sendable {
    public let groupID: String
    public let receiverCellID: String
    public let receiverInstanceIDs: [String]
    public let scopeIDs: [String]
    public let sourceHash: String
    public let prototypeID: String
    public let modelResourceID: String
    public let modelResourceSHA256: String
    public let meshSHA256: String
    public let transformContract: String
    public let materialIDs: [String]
    public let heightResourceIDs: [String]
    public let materialContractFingerprint: String
    public let displacementBoundsPaddingMeters: Double
    public let graphFingerprint: String
    public let roleFingerprint: String
    public let camera: RangeRoleScopedShadowCameraContext
    public let sunDirectionRealityKit: Vector3D
    public let sunHalfAngleRadians: Double
    public let remainder: RangeRoleScopedShadowReceiverCell
    public let remainderEnvelope: RangeRoleScopedShadowReceiverGeometryEnvelope
    /// Producer evidence that the remainder was built by unioning each other
    /// owner in the mixed cell. The full per-owner rows remain an offline
    /// receipt; this typed identity prevents a copied whole-cell row from
    /// masquerading as that computation at runtime.
    public let remainderOwnerInstanceIDs: [String]
    public let remainderSourceReceiverCellIDs: [String]
    public let remainderOwnerDemandSHA256: String
    public let remainderOwnerContracts: [RangeRoleScopedShadowRemainderOwnerContract]
    public let casterInputMembershipFingerprint: String
    public let casterInputContracts: [RangeRoleScopedShadowCasterInputContract]
    public let preservedOverlappingCasterInstanceIDs: [String]

    private enum CodingKeys: String, CodingKey {
        case groupID, receiverCellID, receiverInstanceIDs, scopeIDs, sourceHash, prototypeID
        case modelResourceID, modelResourceSHA256, meshSHA256, transformContract
        case materialIDs, heightResourceIDs, materialContractFingerprint
        case displacementBoundsPaddingMeters, graphFingerprint, roleFingerprint
        case camera, sunDirectionRealityKit, sunHalfAngleRadians, remainder, remainderEnvelope
        case remainderOwnerInstanceIDs, remainderSourceReceiverCellIDs, remainderOwnerDemandSHA256
        case remainderOwnerContracts, casterInputMembershipFingerprint, casterInputContracts
        case preservedOverlappingCasterInstanceIDs
    }

    public init(groupID: String,
                receiverCellID: String,
                receiverInstanceIDs: [String],
                scopeIDs: [String],
                sourceHash: String,
                prototypeID: String,
                modelResourceID: String,
                modelResourceSHA256: String,
                meshSHA256: String,
                transformContract: String,
                materialIDs: [String],
                heightResourceIDs: [String],
                materialContractFingerprint: String,
                displacementBoundsPaddingMeters: Double,
                graphFingerprint: String,
                roleFingerprint: String,
                camera: RangeRoleScopedShadowCameraContext,
                sunDirectionRealityKit: Vector3D,
                sunHalfAngleRadians: Double,
                remainder: RangeRoleScopedShadowReceiverCell,
                remainderEnvelope: RangeRoleScopedShadowReceiverGeometryEnvelope,
                remainderOwnerInstanceIDs: [String] = [],
                remainderSourceReceiverCellIDs: [String] = [],
                remainderOwnerDemandSHA256: String = String(repeating: "0", count: 64),
                remainderOwnerContracts: [RangeRoleScopedShadowRemainderOwnerContract] = [],
                casterInputMembershipFingerprint: String = String(repeating: "0", count: 64),
                casterInputContracts: [RangeRoleScopedShadowCasterInputContract] = [],
                preservedOverlappingCasterInstanceIDs: [String] = []) {
        self.groupID = groupID
        self.receiverCellID = receiverCellID
        self.receiverInstanceIDs = receiverInstanceIDs
        self.scopeIDs = scopeIDs
        self.sourceHash = sourceHash
        self.prototypeID = prototypeID
        self.modelResourceID = modelResourceID
        self.modelResourceSHA256 = modelResourceSHA256
        self.meshSHA256 = meshSHA256
        self.transformContract = transformContract
        self.materialIDs = materialIDs
        self.heightResourceIDs = heightResourceIDs
        self.materialContractFingerprint = materialContractFingerprint
        self.displacementBoundsPaddingMeters = displacementBoundsPaddingMeters
        self.graphFingerprint = graphFingerprint
        self.roleFingerprint = roleFingerprint
        self.camera = camera
        self.sunDirectionRealityKit = sunDirectionRealityKit
        self.sunHalfAngleRadians = sunHalfAngleRadians
        self.remainder = remainder
        self.remainderEnvelope = remainderEnvelope
        self.remainderOwnerInstanceIDs = remainderOwnerInstanceIDs
        self.remainderSourceReceiverCellIDs = remainderSourceReceiverCellIDs
        self.remainderOwnerDemandSHA256 = remainderOwnerDemandSHA256
        self.remainderOwnerContracts = remainderOwnerContracts
        self.casterInputMembershipFingerprint = casterInputMembershipFingerprint
        self.casterInputContracts = casterInputContracts
        self.preservedOverlappingCasterInstanceIDs = preservedOverlappingCasterInstanceIDs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            groupID: try c.decode(String.self, forKey: .groupID),
            receiverCellID: try c.decode(String.self, forKey: .receiverCellID),
            receiverInstanceIDs: try c.decode([String].self, forKey: .receiverInstanceIDs),
            scopeIDs: try c.decode([String].self, forKey: .scopeIDs),
            sourceHash: try c.decode(String.self, forKey: .sourceHash),
            prototypeID: try c.decode(String.self, forKey: .prototypeID),
            modelResourceID: try c.decode(String.self, forKey: .modelResourceID),
            modelResourceSHA256: try c.decode(String.self, forKey: .modelResourceSHA256),
            meshSHA256: try c.decode(String.self, forKey: .meshSHA256),
            transformContract: try c.decode(String.self, forKey: .transformContract),
            materialIDs: try c.decode([String].self, forKey: .materialIDs),
            heightResourceIDs: try c.decode([String].self, forKey: .heightResourceIDs),
            materialContractFingerprint: try c.decode(String.self, forKey: .materialContractFingerprint),
            displacementBoundsPaddingMeters: try c.decode(Double.self, forKey: .displacementBoundsPaddingMeters),
            graphFingerprint: try c.decode(String.self, forKey: .graphFingerprint),
            roleFingerprint: try c.decode(String.self, forKey: .roleFingerprint),
            camera: try c.decode(RangeRoleScopedShadowCameraContext.self, forKey: .camera),
            sunDirectionRealityKit: try c.decode(Vector3D.self, forKey: .sunDirectionRealityKit),
            sunHalfAngleRadians: try c.decode(Double.self, forKey: .sunHalfAngleRadians),
            remainder: try c.decode(RangeRoleScopedShadowReceiverCell.self, forKey: .remainder),
            remainderEnvelope: try c.decode(RangeRoleScopedShadowReceiverGeometryEnvelope.self, forKey: .remainderEnvelope),
            remainderOwnerInstanceIDs: try c.decodeIfPresent([String].self, forKey: .remainderOwnerInstanceIDs) ?? [],
            remainderSourceReceiverCellIDs: try c.decodeIfPresent([String].self, forKey: .remainderSourceReceiverCellIDs) ?? [],
            remainderOwnerDemandSHA256: try c.decodeIfPresent(String.self, forKey: .remainderOwnerDemandSHA256) ?? String(repeating: "0", count: 64),
            remainderOwnerContracts: try c.decodeIfPresent([RangeRoleScopedShadowRemainderOwnerContract].self, forKey: .remainderOwnerContracts) ?? [],
            casterInputMembershipFingerprint: try c.decodeIfPresent(String.self, forKey: .casterInputMembershipFingerprint) ?? String(repeating: "0", count: 64),
            casterInputContracts: try c.decodeIfPresent([RangeRoleScopedShadowCasterInputContract].self, forKey: .casterInputContracts) ?? [],
            preservedOverlappingCasterInstanceIDs: try c.decodeIfPresent([String].self, forKey: .preservedOverlappingCasterInstanceIDs) ?? [])
    }

    public var isStructurallyValid: Bool {
        !groupID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !receiverCellID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !receiverInstanceIDs.isEmpty && Set(receiverInstanceIDs).count == receiverInstanceIDs.count &&
            receiverInstanceIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            !scopeIDs.isEmpty && Set(scopeIDs).count == scopeIDs.count &&
            scopeIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceHash) &&
            !prototypeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !modelResourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(modelResourceSHA256) &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(meshSHA256) &&
            !transformContract.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !materialIDs.isEmpty && Set(materialIDs).count == materialIDs.count &&
            materialIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            Set(heightResourceIDs).count == heightResourceIDs.count &&
            heightResourceIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(materialContractFingerprint) &&
            displacementBoundsPaddingMeters.isFinite && displacementBoundsPaddingMeters >= 0 &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(graphFingerprint) &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(roleFingerprint) &&
            camera.isStructurallyValid && sunDirectionRealityKit.isFinite &&
            sunDirectionRealityKit.magnitude > 1e-9 && sunHalfAngleRadians.isFinite &&
            sunHalfAngleRadians > 0 && sunHalfAngleRadians <= .pi / 2 &&
            !remainder.receiverCellID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            [remainder.sunA.instanceIDs, remainder.sunA.staticResourceIDs,
             remainder.sunB.instanceIDs, remainder.sunB.staticResourceIDs].allSatisfy {
                Set($0).count == $0.count &&
                    $0.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            } &&
            remainder.receiverCellID == receiverCellID &&
            remainderEnvelope.receiverCellID == receiverCellID &&
            remainderEnvelope.isStructurallyValid &&
            !remainderOwnerInstanceIDs.isEmpty &&
            Set(remainderOwnerInstanceIDs).count == remainderOwnerInstanceIDs.count &&
            remainderOwnerInstanceIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            !remainderSourceReceiverCellIDs.isEmpty &&
            Set(remainderSourceReceiverCellIDs).count == remainderSourceReceiverCellIDs.count &&
            remainderSourceReceiverCellIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(remainderOwnerDemandSHA256) &&
            remainderOwnerContracts.count == remainderOwnerInstanceIDs.count &&
            Set(remainderOwnerContracts.map(\.ownerInstanceID)).count == remainderOwnerContracts.count &&
            Set(remainderOwnerContracts.map(\.ownerInstanceID)) == Set(remainderOwnerInstanceIDs) &&
            remainderOwnerContracts.allSatisfy(\.isStructurallyValid) &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(casterInputMembershipFingerprint) &&
            !casterInputContracts.isEmpty &&
            Set(casterInputContracts.map(\.ownerInstanceID)).count == casterInputContracts.count &&
            casterInputContracts.allSatisfy(\.isStructurallyValid) &&
            Set(preservedOverlappingCasterInstanceIDs).count == preservedOverlappingCasterInstanceIDs.count &&
            preservedOverlappingCasterInstanceIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func admits(sample: RangeCameraSample,
                       sourceHash: String,
                       graphFingerprint: String,
                       roleFingerprint: String,
                       sunDirectionRealityKit: Vector3D,
                       sunAngularDiameterDegrees: Double?) -> Bool {
        guard isStructurallyValid,
              self.sourceHash.caseInsensitiveCompare(sourceHash) == .orderedSame,
              graphFingerprint.caseInsensitiveCompare(self.graphFingerprint) == .orderedSame,
              roleFingerprint.caseInsensitiveCompare(self.roleFingerprint) == .orderedSame,
              camera.matches(sample),
              let sunAngularDiameterDegrees,
              sunAngularDiameterDegrees.isFinite,
              sunAngularDiameterDegrees > 0,
              sunAngularDiameterDegrees <= 180,
              abs(sunHalfAngleRadians - (sunAngularDiameterDegrees * .pi / 180) / 2) <= 1e-12 else { return false }
        let epsilon = 1e-7
        return abs(sunDirectionRealityKit.x - self.sunDirectionRealityKit.x) <= epsilon &&
            abs(sunDirectionRealityKit.y - self.sunDirectionRealityKit.y) <= epsilon &&
            abs(sunDirectionRealityKit.z - self.sunDirectionRealityKit.z) <= epsilon
    }

    /// Camera/light-only portion of admission used after the immutable
    /// catalog/live-asset proof has been cached. `admits` remains defensive for
    /// independent callers, but the residency hot path must never walk the
    /// full receiver/caster contract set for every display sample.
    public func matchesCameraAndSun(sample: RangeCameraSample,
                                    sunDirectionRealityKit: Vector3D,
                                    sunAngularDiameterDegrees: Double?) -> Bool {
        guard camera.matches(sample),
              let sunAngularDiameterDegrees,
              sunAngularDiameterDegrees.isFinite,
              sunAngularDiameterDegrees > 0,
              sunAngularDiameterDegrees <= 180,
              abs(sunHalfAngleRadians - (sunAngularDiameterDegrees * .pi / 180) / 2) <= 1e-12 else {
            return false
        }
        let epsilon = 1e-7
        return abs(sunDirectionRealityKit.x - self.sunDirectionRealityKit.x) <= epsilon &&
            abs(sunDirectionRealityKit.y - self.sunDirectionRealityKit.y) <= epsilon &&
            abs(sunDirectionRealityKit.z - self.sunDirectionRealityKit.z) <= epsilon
    }

    /// Rebinds the typed override to the decoded live owner and material
    /// resources. Catalog equality alone is insufficient: a stale group must
    /// decline admission when the owner pose, selected model bytes, source
    /// mesh proof, material scalar/map closure, or height resource changes.
    public func matchesLiveAssets(in assets: RangeBakedAssetManifest) -> Bool {
        guard isStructurallyValid,
              receiverInstanceIDs.count == 1,
              let ownerID = receiverInstanceIDs.first,
              let owner = assets.cells.flatMap(\.instances).first(where: { $0.id == ownerID }),
              owner.prototypeID == prototypeID,
              let ownerLODID = owner.lodID,
              ownerLODID == "native",
              let prototype = assets.prototypes.first(where: { $0.id == prototypeID }),
              prototype.sourceMeshbinSHA256?.caseInsensitiveCompare(meshSHA256) == .orderedSame,
              let nativeLOD = prototype.lods.first(where: { $0.id == ownerLODID }),
              nativeLOD.resourceID == modelResourceID,
              let modelResource = assets.resources.first(where: { $0.id == modelResourceID }),
              modelResource.kind == .model,
              modelResource.sha256.caseInsensitiveCompare(modelResourceSHA256) == .orderedSame,
              let effectiveTransform = try? owner.effectiveTransformColumnMajor(forSelectedLODID: ownerLODID),
              effectiveTransform.count == 16,
              effectiveTransform.enumerated().allSatisfy({ index, value in
                  let expected = [1.0, 0, 0, 0,
                                  0, 1.0, 0, 0,
                                  0, 0, 1.0, 0,
                                  0, 0, 0, 1.0][index]
                  return abs(value - expected) <= 1e-9
              }),
              transformContract == "native-to-realitykit-Q=(-y,z,-x); identity-owner-transform-v1" else {
            return false
        }
        let liveInstanceIDs = Set(assets.cells.flatMap(\.instances).map(\.id))
        let liveCellIDs = Set(assets.cells.map(\.id))
        guard casterInputMembershipFingerprint == rangeLiveReceiverMembershipFingerprint(assets) else { return false }
        guard remainderSourceReceiverCellIDs.allSatisfy(liveCellIDs.contains),
              let remainderCell = assets.cells.first(where: { $0.id == receiverCellID }) else { return false }

        // The group was compiled for the complete mixed-cell remainder.  An
        // owner moving out, disappearing, or being added to that cell must
        // therefore invalidate the override even if its ID still exists
        // elsewhere in the manifest.
        let liveRemainderIDs = Set(remainderCell.instances.map(\.id).filter { !receiverInstanceIDs.contains($0) })
        guard liveRemainderIDs == Set(remainderOwnerInstanceIDs),
              remainderOwnerInstanceIDs.allSatisfy(liveInstanceIDs.contains),
              remainderOwnerContracts.count == remainderOwnerInstanceIDs.count else { return false }

        // Build immutable lookup tables once for this cold proof. The
        // previous implementation rebuilt the material dictionary and full
        // closure digest once for every caster contract (19,696 times).
        let materialByID = Dictionary(uniqueKeysWithValues: assets.materials.map { ($0.id, $0) })
        let resourcesByID = Dictionary(uniqueKeysWithValues: assets.resources.map { ($0.id, $0) })
        let prototypeByID = Dictionary(uniqueKeysWithValues: assets.prototypes.map { ($0.id, $0) })
        let liveInstancesByID = Dictionary(uniqueKeysWithValues: assets.cells.flatMap(\.instances).map { ($0.id, $0) })
        var materialClosureByID: [String: String] = [:]
        materialClosureByID.reserveCapacity(materialByID.count)
        for material in assets.materials {
            materialClosureByID[material.id] = material.sourceMaterialClosureDigest(resourcesByID: resourcesByID)
        }
        func liveMaterialFingerprint(_ materialIDs: [String]) -> String? {
            let ordered = RangeCanonicalWire.utf8Sorted(materialIDs)
            guard Set(ordered).count == ordered.count,
                  ordered.allSatisfy({ materialClosureByID[$0] != nil }) else { return nil }
            let rows = ordered.compactMap { id -> String? in
                guard let closure = materialClosureByID[id] else { return nil }
                return "\(id):\(closure)"
            }
            guard rows.count == ordered.count else { return nil }
            return RangeCanonicalWire.sha256Hex(Data(rows.joined(separator: "\n").utf8))
        }
        var liveCellIDsByInstanceID: [String: [String]] = [:]
        for cell in assets.cells {
            for instance in cell.instances {
                liveCellIDsByInstanceID[instance.id, default: []].append(cell.id)
            }
        }
        func casterContractMatches(_ contract: RangeRoleScopedShadowCasterInputContract) -> Bool {
            guard let liveOwner = liveInstancesByID[contract.ownerInstanceID],
                  let livePrototype = prototypeByID[liveOwner.prototypeID],
                  liveOwner.prototypeID == contract.prototypeID,
                  let liveLODID = liveOwner.lodID,
                  liveLODID == contract.lodID,
                  let selectedLOD = livePrototype.lods.first(where: { $0.id == liveLODID }),
                  selectedLOD.resourceID == contract.modelResourceID,
                  selectedLOD.triangleCount == contract.modelTriangleCount,
                  let selectedResource = resourcesByID[contract.modelResourceID],
                  selectedResource.kind == .model,
                  selectedResource.sha256.caseInsensitiveCompare(contract.modelResourceSHA256) == .orderedSame,
                  let liveTransform = try? liveOwner.effectiveTransformColumnMajor(forSelectedLODID: liveLODID),
                  liveTransform.count == contract.effectiveTransformColumnMajor.count,
                  liveTransform.enumerated().allSatisfy({ index, value in
                      abs(value - contract.effectiveTransformColumnMajor[index]) <= 1e-9
                  }),
                  Set(liveCellIDsByInstanceID[contract.ownerInstanceID] ?? []) == Set(contract.cellIDs) else {
                return false
            }
            let selectedBindings = livePrototype.lodMaterialBindings[selectedLOD.id] ?? livePrototype.materialBindings
            let liveMaterialIDs = Array(Set(selectedBindings.values)).sorted()
            guard liveMaterialIDs == contract.materialIDs.sorted(),
                   let liveFingerprint = liveMaterialFingerprint(liveMaterialIDs),
                  liveFingerprint.caseInsensitiveCompare(contract.materialContractFingerprint) == .orderedSame else {
                return false
            }
            let liveHeightIDs = Set(liveMaterialIDs.flatMap { materialByID[$0]?.mapResourceIDs.compactMap { entry -> String? in
                let (key, resourceID) = entry
                return key.lowercased().contains("height") ? resourceID : nil
            } ?? [] })
            return liveHeightIDs == Set(contract.heightResourceIDs) &&
                liveHeightIDs.allSatisfy({ resourcesByID[$0]?.kind == .texture && resourcesByID[$0]?.semantic?.lowercased() == "height" })
        }
        guard casterInputContracts.allSatisfy(casterContractMatches) else { return false }
        for contract in remainderOwnerContracts {
            guard let liveOwner = liveInstancesByID[contract.ownerInstanceID],
                  let livePrototype = prototypeByID[liveOwner.prototypeID],
                  liveOwner.prototypeID == contract.prototypeID,
                  let liveLODID = liveOwner.lodID,
                  liveLODID == contract.lodID,
                  let selectedLOD = livePrototype.lods.first(where: { $0.id == liveLODID }),
                  selectedLOD.resourceID == contract.modelResourceID,
                  selectedLOD.triangleCount == contract.modelTriangleCount,
                  let selectedResource = resourcesByID[contract.modelResourceID],
                  selectedResource.kind == .model,
                  selectedResource.sha256.caseInsensitiveCompare(contract.modelResourceSHA256) == .orderedSame,
                  let liveTransform = try? liveOwner.effectiveTransformColumnMajor(forSelectedLODID: liveLODID),
                  liveTransform.count == contract.effectiveTransformColumnMajor.count,
                  liveTransform.enumerated().allSatisfy({ index, value in
                      abs(value - contract.effectiveTransformColumnMajor[index]) <= 1e-9
                  }) else { return false }

            let selectedBindings = livePrototype.lodMaterialBindings[selectedLOD.id] ?? livePrototype.materialBindings
            let liveMaterialIDs = Array(Set(selectedBindings.values)).sorted()
            guard liveMaterialIDs == contract.materialIDs.sorted(),
                   let liveFingerprint = liveMaterialFingerprint(liveMaterialIDs),
                  liveFingerprint.caseInsensitiveCompare(contract.materialContractFingerprint) == .orderedSame else {
                return false
            }
            let liveHeightIDs = Set(liveMaterialIDs.flatMap { materialByID[$0]?.mapResourceIDs.compactMap { entry -> String? in
                let (key, resourceID) = entry
                return key.lowercased().contains("height") ? resourceID : nil
            } ?? [] })
            guard liveHeightIDs == Set(contract.heightResourceIDs),
                  liveHeightIDs.allSatisfy({ resourcesByID[$0]?.kind == .texture && resourcesByID[$0]?.semantic?.lowercased() == "height" }) else {
                return false
            }
        }

        let bindings = prototype.lodMaterialBindings[nativeLOD.id] ?? prototype.materialBindings
        let liveMaterialIDs = Array(Set(bindings.values))
        guard Set(liveMaterialIDs) == Set(materialIDs),
              let liveFingerprint = liveMaterialFingerprint(liveMaterialIDs),
              liveFingerprint.caseInsensitiveCompare(materialContractFingerprint) == .orderedSame else {
            return false
        }
        let liveHeightIDs = Set(liveMaterialIDs.flatMap { materialByID[$0]?.mapResourceIDs.compactMap { entry -> String? in
            let (key, resourceID) = entry
            return key.lowercased().contains("height") ? resourceID : nil
        } ?? [] })
        guard liveHeightIDs == Set(heightResourceIDs),
              liveHeightIDs.allSatisfy({ resourcesByID[$0]?.kind == .texture && resourcesByID[$0]?.semantic?.lowercased() == "height" }) else {
            return false
        }
        return true
    }
}

/// Lighting proof for a role graph.  `contractFingerprint` is a deterministic
/// snapshot of the current manifest lighting contract and selected environment
/// catalog entry, rather than an unrelated producer receipt.
public struct RangeRoleScopedShadowLightingProof: Codable, Equatable, Sendable {
    public let environmentResourceID: String
    public let catalogSHA256: String
    public let contractFingerprint: String

    public init(environmentResourceID: String,
                catalogSHA256: String,
                contractFingerprint: String) {
        self.environmentResourceID = environmentResourceID
        self.catalogSHA256 = catalogSHA256
        self.contractFingerprint = contractFingerprint
    }

    public var isStructurallyValid: Bool {
        !environmentResourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(catalogSHA256) &&
            !contractFingerprint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Source role/used-slot provenance for the graph.  Slot IDs are explicit
/// source material-slot indices; the runtime verifies that each referenced
/// prototype and slot exists in the decoded manifest before activation.
public struct RangeRoleScopedShadowRoleProof: Codable, Equatable, Sendable {
    public let sourceHash: String
    public let provenanceID: String
    public let usedSlotIDsByPrototype: [String: [Int]]
    public let fingerprint: String

    public init(sourceHash: String,
                provenanceID: String,
                usedSlotIDsByPrototype: [String: [Int]],
                fingerprint: String) {
        self.sourceHash = sourceHash
        self.provenanceID = provenanceID
        self.usedSlotIDsByPrototype = usedSlotIDsByPrototype
        self.fingerprint = fingerprint
    }

    public var isStructurallyValid: Bool {
        RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceHash) &&
            !provenanceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            usedSlotIDsByPrototype.allSatisfy { key, slots in
                !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    !slots.isEmpty && Set(slots).count == slots.count && slots.allSatisfy { $0 >= 0 }
            } &&
            !fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Immutable producer-side qualification catalog binding for the optional
/// role-scoped graph.  The catalog is a leased manifest resource, rather than
/// an opaque provenance string supplied by the same JSON graph.  Its bytes
/// carry the independently verified Source bounds/slot/influence evidence;
/// the graph can only activate when this reference and canonical fingerprint
/// remain unchanged.
public struct RangeRoleScopedShadowSourceQualificationProof: Codable, Equatable, Sendable {
    public let catalogResourceID: String
    public let catalogSHA256: String
    public let sourceQualification: String
    public let expectedGraphFingerprint: String

    public init(catalogResourceID: String,
                catalogSHA256: String,
                sourceQualification: String,
                expectedGraphFingerprint: String) {
        self.catalogResourceID = catalogResourceID
        self.catalogSHA256 = catalogSHA256
        self.sourceQualification = sourceQualification
        self.expectedGraphFingerprint = expectedGraphFingerprint
    }

    public var isStructurallyValid: Bool {
        !catalogResourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(catalogSHA256) &&
            !sourceQualification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            RangeBakedTurfSpatialStreamDescriptor.isSHA256(expectedGraphFingerprint)
    }
}

/// Immutable bytes produced by the independent Source influence verifier.
/// This is intentionally a small runtime projection of the producer evidence:
/// the full bounds/geometry receipts remain offline, while this exact JSON is
/// leased and SHA-verified through the normal resource loader before an
/// optimized role graph can be committed.
public struct RangeSourceRoleQualificationCatalog: Codable, Equatable, Sendable {
    public static let schema = "pass29.source-role-shadow-qualification-catalog.v1"
    public static let compactSchema = "pass29.source-role-shadow-qualification-catalog.v2"
    public let schemaID: String
    public let sourceHash: String
    public let sourceQualification: String
    public let graphFingerprint: String
    /// Compact v2 writes this digest under `graphFingerprint64`. The
    /// compatibility property keeps the v1 loader/API source-compatible while
    /// making the versioned wire name explicit.
    public let graphFingerprint64: String?
    public let roleFingerprint64: String?
    public let policyIdentity: String
    public let usedSlotIDsByPrototype: [String: [Int]]
    public let receiverCells: [RangeRoleScopedShadowReceiverCell]
    /// v1 may carry the typed scope table. Compact v2 binds it through the
    /// graph/role digests and intentionally omits this repeated projection.
    public let receiverScopes: [RangeRoleScopedShadowReceiverScope]?
    /// v1 may carry the typed ordinary receiver envelopes. Compact v2 binds
    /// them through the graph/role digests and intentionally omits this
    /// repeated projection.
    public let receiverGeometryEnvelopes: [RangeRoleScopedShadowReceiverGeometryEnvelope]?
    /// v1 may carry typed receiver-group overrides. Compact v2 binds them
    /// through the graph/role digests and omits the repeated projection.
    public let receiverGroups: [RangeRoleScopedShadowReceiverGroup]?
    /// Source casters whose shadows are already represented by the
    /// authenticated packed field on the active RangeLandform surface. This
    /// is independent from matchedForestInstanceIDs, which is a
    /// representation/SourceHero qualification list. Nil preserves the
    /// legacy catalog wire and its conservative matched-forest semantics.
    public let fieldCoveredSourceCasterInstanceIDs: [String]?
    public let matchedForestInstanceIDs: [String]
    public let fieldGroundInstanceIDs: [String]
    public let fieldGroundStaticResourceIDs: [String]
    public let mixedReceiverInstanceIDs: [String]
    public let mixedReceiverStaticResourceIDs: [String]
    public let sourceBoundsSHA256: String
    /// Digest of the canonical used-slot evidence projection. v2 requires it
    /// so a copied slot map cannot stand in for the validated role proof.
    public let usedSlotEvidenceSHA256: String?
    /// Digest of the exact typed mixed-child partition table. This keeps the
    /// compact catalog small while binding every child resource, role,
    /// triangle count, identity transform, used source slots, and imported
    /// material mapping to the immutable manifest/source appendix.
    public let partitionedChildrenFingerprint64: String?
    /// Optional immutable appendix receipt/counts. The runtime projection
    /// remains small, but when present these fields bind the producer's full
    /// Source evidence artifact without trusting a free-form provenance label.
    public let evidenceArtifactID: String?
    public let evidenceArtifactSHA256: String?
    public let evidenceCounts: [String: Int]?
    /// v2 writes counts under this compact key. `evidenceCounts` remains the
    /// v1 API/wire spelling for existing manifests.
    public let counts: [String: Int]?

    private enum CodingKeys: String, CodingKey {
        case schemaID = "schema"
        case sourceHash, sourceQualification, graphFingerprint, graphFingerprint64, roleFingerprint64, policyIdentity
        case usedSlotIDsByPrototype, receiverCells, receiverScopes, receiverGeometryEnvelopes, receiverGroups, fieldCoveredSourceCasterInstanceIDs
        case matchedForestInstanceIDs, fieldGroundInstanceIDs, fieldGroundStaticResourceIDs
        case mixedReceiverInstanceIDs, mixedReceiverStaticResourceIDs, sourceBoundsSHA256, usedSlotEvidenceSHA256, partitionedChildrenFingerprint64
        case evidenceArtifactID, evidenceArtifactSHA256, evidenceCounts
        case counts = "counts"
    }

    /// Appendix IDs are metadata for the separately packaged Source evidence.
    /// They must stay package-relative even though the runtime does not open
    /// the appendix on-device; this prevents a producer claim from naming an
    /// absolute path or escaping the evidence root.
    public static func isSafeEvidenceArtifactPath(_ path: String) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("\\"),
              !path.contains("\\"),
              !path.contains(":") && !path.contains("\0") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !components.isEmpty && components.allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }

    /// Canonical digest for source-preserving mixed-mesh children. The
    /// compact catalog carries only this 64-byte digest; the independently
    /// packaged Source appendix carries the full child evidence. Every value
    /// below is length-prefixed in UTF-8 where it is text so delimiters cannot
    /// make two distinct imported names share a digest.
    public static func partitionedChildrenFingerprint(
        in assets: RangeBakedAssetManifest,
        roleProof: RangeRoleScopedShadowRoleProof
    ) -> String {
        let prototypes = assets.prototypes.sorted {
            RangeCanonicalWire.utf8OrdinalLess($0.id, $1.id)
        }
        var canonical = "pass29.partitioned-children.v2\n"
        var hasPartitions = false
        func lengthPrefixed(_ value: String) -> String {
            "\(Data(value.utf8).count):\(value)"
        }
        func parentBindingText(_ bindings: [String: String]) -> String {
            RangeCanonicalWire.utf8Sorted(Array(bindings.keys)).map { key in
                "\(lengthPrefixed(key))=\(lengthPrefixed(bindings[key] ?? ""))"
            }.joined(separator: ",")
        }
        func materialText(_ values: [String]) -> String {
            RangeCanonicalWire.utf8Sorted(values).map(lengthPrefixed).joined(separator: ",")
        }
        func importedBindingText(_ bindings: [String: String]) -> String {
            RangeCanonicalWire.utf8Sorted(Array(bindings.keys)).map { key in
                "\(lengthPrefixed(key))=\(lengthPrefixed(bindings[key] ?? ""))"
            }.joined(separator: ",")
        }
        func parentMaterial(_ prototype: RangeBakedPrototype, slot: Int) -> String? {
            prototype.materialBindings["slot\(slot)"] ?? prototype.materialBindings[String(slot)]
        }
        for prototype in prototypes {
            guard let children = prototype.partitionedChildren, !children.isEmpty else { continue }
            hasPartitions = true
            guard let qualifiedParentSlots = roleProof.usedSlotIDsByPrototype[prototype.id],
                  !qualifiedParentSlots.isEmpty,
                  Set(qualifiedParentSlots).count == qualifiedParentSlots.count else { return "" }
            let sortedChildren = children.sorted {
                RangeCanonicalWire.utf8OrdinalLess($0.resourceID, $1.resourceID)
            }
            canonical += "parent=\(lengthPrefixed(prototype.id))|bindings=\(lengthPrefixed(parentBindingText(prototype.materialBindings)))|children=\(sortedChildren.count)\n"
            var claimedSlots = Set<Int>()
            for child in sortedChildren {
                guard child.isValid,
                      child.usedSlotIDs != nil,
                      let usedSlotIDs = child.usedSlotIDs,
                      let importedBindings = child.materialBindingsByImportedKey,
                      let resource = assets.resources.first(where: { $0.id == child.resourceID }),
                      resource.kind == .model,
                      child.triangleCount == resource.triangleCount,
                      child.identityTransform,
                      let resolvedBindings = child.resolvedMaterialBindings(parentBindings: prototype.materialBindings),
                      resolvedBindings == importedBindings,
                      Set(usedSlotIDs).isDisjoint(with: claimedSlots) else { return "" }
                let usedSlotSet = Set(usedSlotIDs)
                guard usedSlotSet.isSubset(of: Set(qualifiedParentSlots)),
                      usedSlotIDs.allSatisfy({ slot in
                          guard let parentMaterial = parentMaterial(prototype, slot: slot),
                                let importedMaterial = importedBindings.first(where: { _, value in value == parentMaterial })?.value else {
                              return false
                          }
                          return importedMaterial == parentMaterial
                      }),
                      Set(importedBindings.values) == Set(child.materialIDs),
                      child.materialIDs.allSatisfy({ materialID in
                          guard let material = assets.materials.first(where: { $0.id == materialID }) else { return false }
                          return child.role == "field-ground-receiver"
                              ? (material.grassField != nil || material.floorField != nil || material.floorLive != nil)
                              : (material.grassField == nil && material.floorField == nil && material.floorLive == nil)
                      }) else { return "" }
                claimedSlots.formUnion(usedSlotSet)
                let slots = usedSlotIDs.sorted().map(String.init).joined(separator: ",")
                let identity = child.identityTransform ? "1" : "0"
                canonical += "child=\(lengthPrefixed(child.resourceID))|sha=\(resource.sha256.lowercased())|role=\(child.role)|triangles=\(child.triangleCount)|identity=\(identity)|slots=\(slots)|materials=\(lengthPrefixed(materialText(child.materialIDs)))|imported=\(lengthPrefixed(importedBindingText(importedBindings)))\n"
            }
            guard claimedSlots == Set(qualifiedParentSlots) else { return "" }
        }
        if !hasPartitions { canonical += "empty\n" }
        return RangeCanonicalWire.sha256Hex(Data(canonical.utf8))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let schemaID = try c.decode(String.self, forKey: .schemaID)
        let sourceHash = try c.decode(String.self, forKey: .sourceHash)
        let sourceQualification = try c.decode(String.self, forKey: .sourceQualification)
        let policyIdentity = try c.decode(String.self, forKey: .policyIdentity)
        let slots = try c.decode([String: [Int]].self, forKey: .usedSlotIDsByPrototype)
        let sourceBounds = try c.decode(String.self, forKey: .sourceBoundsSHA256)
        if schemaID == Self.compactSchema {
            guard !c.contains(.graphFingerprint),
                  !c.contains(.evidenceCounts),
                  !c.contains(.receiverCells),
                  !c.contains(.receiverScopes),
                  !c.contains(.receiverGeometryEnvelopes),
                  !c.contains(.matchedForestInstanceIDs),
                  !c.contains(.fieldGroundInstanceIDs),
                  !c.contains(.fieldGroundStaticResourceIDs),
                  !c.contains(.mixedReceiverInstanceIDs),
                  !c.contains(.mixedReceiverStaticResourceIDs) else {
                throw DecodingError.dataCorruptedError(forKey: .schemaID,
                                                        in: c,
                                                        debugDescription: "compact v2 must omit legacy role arrays")
            }
            try self.init(compactSchemaID: schemaID,
                          sourceHash: sourceHash,
                          sourceQualification: sourceQualification,
                          graphFingerprint64: c.decode(String.self, forKey: .graphFingerprint64),
                          roleFingerprint64: c.decode(String.self, forKey: .roleFingerprint64),
                          policyIdentity: policyIdentity,
                          usedSlotIDsByPrototype: slots,
                          sourceBoundsSHA256: sourceBounds,
                          fieldCoveredSourceCasterInstanceIDs: c.decodeIfPresent([String].self, forKey: .fieldCoveredSourceCasterInstanceIDs),
                          receiverGroups: c.decodeIfPresent([RangeRoleScopedShadowReceiverGroup].self, forKey: .receiverGroups),
                          usedSlotEvidenceSHA256: c.decode(String.self, forKey: .usedSlotEvidenceSHA256),
                          partitionedChildrenFingerprint64: c.decode(String.self, forKey: .partitionedChildrenFingerprint64),
                          evidenceArtifactID: c.decode(String.self, forKey: .evidenceArtifactID),
                          evidenceArtifactSHA256: c.decode(String.self, forKey: .evidenceArtifactSHA256),
                          counts: c.decode([String: Int].self, forKey: .counts))
            return
        }
        self.init(schemaID: schemaID,
                  sourceHash: sourceHash,
                  sourceQualification: sourceQualification,
                  graphFingerprint: try c.decode(String.self, forKey: .graphFingerprint),
                  policyIdentity: policyIdentity,
                  usedSlotIDsByPrototype: slots,
                  receiverCells: try c.decode([RangeRoleScopedShadowReceiverCell].self, forKey: .receiverCells),
                  matchedForestInstanceIDs: try c.decode([String].self, forKey: .matchedForestInstanceIDs),
                  fieldGroundInstanceIDs: try c.decode([String].self, forKey: .fieldGroundInstanceIDs),
                  fieldGroundStaticResourceIDs: try c.decode([String].self, forKey: .fieldGroundStaticResourceIDs),
                  mixedReceiverInstanceIDs: try c.decode([String].self, forKey: .mixedReceiverInstanceIDs),
                  mixedReceiverStaticResourceIDs: try c.decode([String].self, forKey: .mixedReceiverStaticResourceIDs),
                  sourceBoundsSHA256: sourceBounds,
                  receiverScopes: try c.decodeIfPresent([RangeRoleScopedShadowReceiverScope].self, forKey: .receiverScopes),
                  receiverGeometryEnvelopes: try c.decodeIfPresent([RangeRoleScopedShadowReceiverGeometryEnvelope].self, forKey: .receiverGeometryEnvelopes),
                          receiverGroups: try c.decodeIfPresent([RangeRoleScopedShadowReceiverGroup].self, forKey: .receiverGroups),
                  fieldCoveredSourceCasterInstanceIDs: try c.decodeIfPresent([String].self, forKey: .fieldCoveredSourceCasterInstanceIDs),
                  evidenceArtifactID: try c.decodeIfPresent(String.self, forKey: .evidenceArtifactID),
                  evidenceArtifactSHA256: try c.decodeIfPresent(String.self, forKey: .evidenceArtifactSHA256),
                  evidenceCounts: try c.decodeIfPresent([String: Int].self, forKey: .evidenceCounts))
    }

    public init(schemaID: String = RangeSourceRoleQualificationCatalog.schema,
                sourceHash: String,
                sourceQualification: String,
                graphFingerprint: String,
                policyIdentity: String,
                usedSlotIDsByPrototype: [String: [Int]],
                receiverCells: [RangeRoleScopedShadowReceiverCell],
                matchedForestInstanceIDs: [String],
                fieldGroundInstanceIDs: [String],
                fieldGroundStaticResourceIDs: [String],
                mixedReceiverInstanceIDs: [String],
                mixedReceiverStaticResourceIDs: [String],
                sourceBoundsSHA256: String,
                receiverScopes: [RangeRoleScopedShadowReceiverScope]? = nil,
                receiverGeometryEnvelopes: [RangeRoleScopedShadowReceiverGeometryEnvelope]? = nil,
                receiverGroups: [RangeRoleScopedShadowReceiverGroup]? = nil,
                fieldCoveredSourceCasterInstanceIDs: [String]? = nil,
                evidenceArtifactID: String? = nil,
                evidenceArtifactSHA256: String? = nil,
                evidenceCounts: [String: Int]? = nil) {
        self.schemaID = schemaID
        self.sourceHash = sourceHash
        self.sourceQualification = sourceQualification
        self.graphFingerprint = graphFingerprint
        self.graphFingerprint64 = nil
        self.roleFingerprint64 = nil
        self.policyIdentity = policyIdentity
        self.usedSlotIDsByPrototype = usedSlotIDsByPrototype
        self.receiverCells = receiverCells
        self.receiverScopes = receiverScopes
        self.receiverGeometryEnvelopes = receiverGeometryEnvelopes
        self.receiverGroups = receiverGroups
        self.fieldCoveredSourceCasterInstanceIDs = fieldCoveredSourceCasterInstanceIDs
        self.matchedForestInstanceIDs = matchedForestInstanceIDs
        self.fieldGroundInstanceIDs = fieldGroundInstanceIDs
        self.fieldGroundStaticResourceIDs = fieldGroundStaticResourceIDs
        self.mixedReceiverInstanceIDs = mixedReceiverInstanceIDs
        self.mixedReceiverStaticResourceIDs = mixedReceiverStaticResourceIDs
        self.sourceBoundsSHA256 = sourceBoundsSHA256
        self.usedSlotEvidenceSHA256 = nil
        self.partitionedChildrenFingerprint64 = nil
        self.evidenceArtifactID = evidenceArtifactID
        self.evidenceArtifactSHA256 = evidenceArtifactSHA256
        self.evidenceCounts = evidenceCounts
        self.counts = evidenceCounts
    }

    /// Compact v2 payload. The omitted v1 arrays are intentionally not
    /// represented by this initializer, so an empty array cannot be mistaken
    /// for an explicitly qualified empty Source scope.
    public init(compactSchemaID: String = RangeSourceRoleQualificationCatalog.compactSchema,
                sourceHash: String,
                sourceQualification: String,
                graphFingerprint64: String,
                roleFingerprint64: String,
                policyIdentity: String,
                usedSlotIDsByPrototype: [String: [Int]],
                sourceBoundsSHA256: String,
                fieldCoveredSourceCasterInstanceIDs: [String]? = nil,
                receiverGroups: [RangeRoleScopedShadowReceiverGroup]? = nil,
                usedSlotEvidenceSHA256: String,
                partitionedChildrenFingerprint64: String,
                evidenceArtifactID: String,
                evidenceArtifactSHA256: String,
                counts: [String: Int]) {
        self.schemaID = compactSchemaID
        self.sourceHash = sourceHash
        self.sourceQualification = sourceQualification
        self.graphFingerprint = graphFingerprint64
        self.graphFingerprint64 = graphFingerprint64
        self.roleFingerprint64 = roleFingerprint64
        self.policyIdentity = policyIdentity
        self.usedSlotIDsByPrototype = usedSlotIDsByPrototype
        self.receiverCells = []
        self.receiverScopes = nil
        self.receiverGeometryEnvelopes = nil
        self.receiverGroups = receiverGroups
        self.fieldCoveredSourceCasterInstanceIDs = fieldCoveredSourceCasterInstanceIDs
        self.matchedForestInstanceIDs = []
        self.fieldGroundInstanceIDs = []
        self.fieldGroundStaticResourceIDs = []
        self.mixedReceiverInstanceIDs = []
        self.mixedReceiverStaticResourceIDs = []
        self.sourceBoundsSHA256 = sourceBoundsSHA256
        self.usedSlotEvidenceSHA256 = usedSlotEvidenceSHA256
        self.partitionedChildrenFingerprint64 = partitionedChildrenFingerprint64
        self.evidenceArtifactID = evidenceArtifactID
        self.evidenceArtifactSHA256 = evidenceArtifactSHA256
        self.evidenceCounts = counts
        self.counts = counts
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaID, forKey: .schemaID)
        try c.encode(sourceHash, forKey: .sourceHash)
        try c.encode(sourceQualification, forKey: .sourceQualification)
        try c.encode(policyIdentity, forKey: .policyIdentity)
        try c.encode(usedSlotIDsByPrototype, forKey: .usedSlotIDsByPrototype)
        try c.encode(sourceBoundsSHA256, forKey: .sourceBoundsSHA256)
        if schemaID == Self.compactSchema {
            try c.encode(graphFingerprint64 ?? graphFingerprint, forKey: .graphFingerprint64)
            try c.encode(roleFingerprint64, forKey: .roleFingerprint64)
            try c.encodeIfPresent(fieldCoveredSourceCasterInstanceIDs, forKey: .fieldCoveredSourceCasterInstanceIDs)
            try c.encodeIfPresent(receiverGroups, forKey: .receiverGroups)
            try c.encode(usedSlotEvidenceSHA256, forKey: .usedSlotEvidenceSHA256)
            try c.encode(partitionedChildrenFingerprint64, forKey: .partitionedChildrenFingerprint64)
            try c.encode(evidenceArtifactID, forKey: .evidenceArtifactID)
            try c.encode(evidenceArtifactSHA256, forKey: .evidenceArtifactSHA256)
            try c.encode(counts ?? evidenceCounts ?? [:], forKey: .counts)
            return
        }
        try c.encode(graphFingerprint, forKey: .graphFingerprint)
        try c.encode(receiverCells, forKey: .receiverCells)
        try c.encodeIfPresent(receiverScopes, forKey: .receiverScopes)
        try c.encodeIfPresent(receiverGeometryEnvelopes, forKey: .receiverGeometryEnvelopes)
        try c.encodeIfPresent(receiverGroups, forKey: .receiverGroups)
        try c.encodeIfPresent(fieldCoveredSourceCasterInstanceIDs, forKey: .fieldCoveredSourceCasterInstanceIDs)
        try c.encode(matchedForestInstanceIDs, forKey: .matchedForestInstanceIDs)
        try c.encode(fieldGroundInstanceIDs, forKey: .fieldGroundInstanceIDs)
        try c.encode(fieldGroundStaticResourceIDs, forKey: .fieldGroundStaticResourceIDs)
        try c.encode(mixedReceiverInstanceIDs, forKey: .mixedReceiverInstanceIDs)
        try c.encode(mixedReceiverStaticResourceIDs, forKey: .mixedReceiverStaticResourceIDs)
        try c.encodeIfPresent(evidenceArtifactID, forKey: .evidenceArtifactID)
        try c.encodeIfPresent(evidenceArtifactSHA256, forKey: .evidenceArtifactSHA256)
        try c.encodeIfPresent(evidenceCounts, forKey: .evidenceCounts)
    }

    public var isStructurallyValid: Bool {
        if schemaID == Self.compactSchema {
            guard graphFingerprint64 == graphFingerprint,
                  let graphFingerprint64,
                  let roleFingerprint64,
                  let usedSlotEvidenceSHA256,
                  let partitionedChildrenFingerprint64,
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceHash),
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(graphFingerprint64),
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(roleFingerprint64),
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(sourceBoundsSHA256),
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(usedSlotEvidenceSHA256),
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(partitionedChildrenFingerprint64),
                  !sourceQualification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !policyIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !usedSlotIDsByPrototype.isEmpty,
                  usedSlotIDsByPrototype.allSatisfy({ key, slots in
                      !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                      !slots.isEmpty && Set(slots).count == slots.count && slots.allSatisfy { $0 >= 0 }
                  }),
                  let evidenceArtifactID,
                  Self.isSafeEvidenceArtifactPath(evidenceArtifactID),
                  let evidenceArtifactSHA256,
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(evidenceArtifactSHA256),
                  let counts,
                  !counts.isEmpty,
                  counts.values.allSatisfy({ $0 >= 0 }),
                  receiverCells.isEmpty,
                  receiverScopes == nil,
                  receiverGeometryEnvelopes == nil,
                  receiverGroups?.isEmpty != true,
                  matchedForestInstanceIDs.isEmpty,
                  fieldGroundInstanceIDs.isEmpty,
                  fieldGroundStaticResourceIDs.isEmpty,
                  mixedReceiverInstanceIDs.isEmpty,
                  mixedReceiverStaticResourceIDs.isEmpty else { return false }
            if let fieldCoveredSourceCasterInstanceIDs {
                guard !fieldCoveredSourceCasterInstanceIDs.isEmpty,
                      Set(fieldCoveredSourceCasterInstanceIDs).count == fieldCoveredSourceCasterInstanceIDs.count,
                      fieldCoveredSourceCasterInstanceIDs.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return false }
            }
            if let receiverGroups {
                guard !receiverGroups.isEmpty,
                      Set(receiverGroups.map { $0.groupID }).count == receiverGroups.count,
                      receiverGroups.allSatisfy({ $0.isStructurallyValid }) else { return false }
            }
            return true
        }
        guard schemaID == Self.schema,
              [sourceHash, graphFingerprint, sourceBoundsSHA256].allSatisfy(RangeBakedTurfSpatialStreamDescriptor.isSHA256),
              !sourceQualification.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !policyIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard usedSlotIDsByPrototype.allSatisfy({ key, slots in
            !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !slots.isEmpty && Set(slots).count == slots.count && slots.allSatisfy { $0 >= 0 }
        }) else { return false }
        if let receiverScopes {
            guard !receiverScopes.isEmpty,
                  Set(receiverScopes.map(\.scopeID)).count == receiverScopes.count,
                  receiverScopes.allSatisfy(\.isStructurallyValid) else {
                return false
            }
        }
        if let receiverGeometryEnvelopes {
            guard !receiverGeometryEnvelopes.isEmpty,
                  Set(receiverGeometryEnvelopes.map(\.receiverCellID)).count == receiverGeometryEnvelopes.count,
                  receiverGeometryEnvelopes.allSatisfy(\.isStructurallyValid),
                  Set(receiverGeometryEnvelopes.map(\.receiverCellID)).isSubset(of: Set(receiverCells.map(\.receiverCellID))) else {
                return false
            }
        }
        if let receiverGroups {
            let receiverCellIDs = Set(receiverCells.map(\.receiverCellID))
            let scopeIDs = Set((receiverScopes ?? []).map(\.scopeID))
            guard !receiverGroups.isEmpty,
                  Set(receiverGroups.map(\.groupID)).count == receiverGroups.count,
                  receiverGroups.allSatisfy(\.isStructurallyValid),
                  receiverGroups.allSatisfy({ $0.receiverCellID != "" && receiverCellIDs.contains($0.receiverCellID) && $0.scopeIDs.allSatisfy(scopeIDs.contains) }) else {
                return false
            }
        }
        if let fieldCoveredSourceCasterInstanceIDs {
            guard !fieldCoveredSourceCasterInstanceIDs.isEmpty,
                  Set(fieldCoveredSourceCasterInstanceIDs).count == fieldCoveredSourceCasterInstanceIDs.count,
                  fieldCoveredSourceCasterInstanceIDs.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                return false
            }
        }
        let lists = [matchedForestInstanceIDs, fieldGroundInstanceIDs,
                     fieldGroundStaticResourceIDs, mixedReceiverInstanceIDs,
                     mixedReceiverStaticResourceIDs]
        guard lists.allSatisfy({ Set($0).count == $0.count && $0.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }),
              Set(receiverCells.map(\.receiverCellID)).count == receiverCells.count,
              receiverCells.allSatisfy({ cell in
                  !cell.receiverCellID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  [cell.sunA.instanceIDs, cell.sunA.staticResourceIDs,
                   cell.sunB.instanceIDs, cell.sunB.staticResourceIDs].allSatisfy {
                      Set($0).count == $0.count && $0.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                  }
              }) else { return false }
        if let evidenceArtifactID {
            guard Self.isSafeEvidenceArtifactPath(evidenceArtifactID) else { return false }
        }
        if let evidenceArtifactSHA256 {
            guard RangeBakedTurfSpatialStreamDescriptor.isSHA256(evidenceArtifactSHA256) else { return false }
        }
        if let evidenceCounts {
            guard evidenceCounts.values.allSatisfy({ $0 >= 0 }) else { return false }
        }
        return (evidenceArtifactID == nil) == (evidenceArtifactSHA256 == nil)
    }
}

public struct RangeRoleScopedShadowSelection: Codable, Equatable, Sendable {
    public static let schema = "pass29.role-scoped-shadow-selection.v1"
    public static let packedFieldSourceQualification = "pass29.forest-shadow-packed-rgba16float-native-xy-v1"
    public let schemaID: String
    public let sourceHash: String
    public let lightingProofSHA256: String
    public let fieldProofSHA256: String
    public let roleProofSHA256: String
    public let policyIdentity: String
    public let matchedForestInstanceIDs: [String]
    public let fieldGroundInstanceIDs: [String]
    public let fieldGroundStaticResourceIDs: [String]
    public let mixedReceiverInstanceIDs: [String]
    public let mixedReceiverStaticResourceIDs: [String]
    public let receiverCells: [RangeRoleScopedShadowReceiverCell]
    /// Optional typed local receiver footprints. nil preserves legacy
    /// storage-cell qualification; a present table is a required qualified
    /// projection and must be nonempty and fully validated.
    public let receiverScopes: [RangeRoleScopedShadowReceiverScope]?
    /// Optional actual receiver envelopes for ordinary cells. Nil preserves
    /// legacy canonical bytes; a present table is producer-authenticated and
    /// must contain one exact transformed-geometry envelope per represented
    /// receiver cell.
    public let receiverGeometryEnvelopes: [RangeRoleScopedShadowReceiverGeometryEnvelope]?
    /// Optional typed per-receiver replacement groups. The original
    /// receiverCells remain authoritative fallback rows; a group is admitted
    /// only for its complete numerical camera/light/source proof.
    public let receiverGroups: [RangeRoleScopedShadowReceiverGroup]?
    /// Independently authenticated Source caster IDs whose contribution is
    /// already represented by the active packed field. This is separate from
    /// matchedForestInstanceIDs, which describes representation qualification.
    public let fieldCoveredSourceCasterInstanceIDs: [String]?
    /// Additive typed proof binding. The older SHA fields remain decodable for
    /// legacy manifests, but optimized activation requires all three typed
    /// proofs and the canonical policy identity below.
    public let fieldProof: RangeRoleScopedShadowFieldProof?
    /// Profile-specific packed-field proofs. When present, the active
    /// profile must select its exact entry; the quality `fieldProof` is not a
    /// substitute for balanced/performance. When absent, legacy manifests
    /// may use `fieldProof` only when its profile matches the active policy.
    public let fieldProofsByProfile: [String: RangeRoleScopedShadowFieldProof]?
    public let lightingProof: RangeRoleScopedShadowLightingProof?
    public let roleProof: RangeRoleScopedShadowRoleProof?
    /// Dedicated immutable Source influence qualification catalog.  This is
    /// additive so old manifests remain decodable but cannot activate the
    /// optimized role graph without the producer's independent artifact.
    public let sourceQualificationProof: RangeRoleScopedShadowSourceQualificationProof?
    // This identity belongs to the immutable decoded descriptor instance, not
    // to its wire claims. It is intentionally absent from CodingKeys and from
    // value equality so a copied descriptor remains wire-equivalent while a
    // newly constructed/decoded descriptor cannot reuse a stale binding cache.
    private let runtimeIdentity: String
    /// Process-local identity for this immutable decoded descriptor. It is
    /// deliberately excluded from Codable/equality and exists only to fence
    /// binding caches across fresh manifest generations.
    public var runtimeDescriptorIdentity: String { runtimeIdentity }

    private enum CodingKeys: String, CodingKey {
        case schemaID
        case sourceHash, lightingProofSHA256, fieldProofSHA256, roleProofSHA256, policyIdentity
        case matchedForestInstanceIDs, fieldGroundInstanceIDs, fieldGroundStaticResourceIDs
        case mixedReceiverInstanceIDs, mixedReceiverStaticResourceIDs, receiverCells, receiverScopes, receiverGeometryEnvelopes, receiverGroups, fieldCoveredSourceCasterInstanceIDs
        case fieldProof, fieldProofsByProfile, lightingProof, roleProof
        case sourceQualificationProof
    }

    private enum LegacyCodingKeys: String, CodingKey {
        case schema
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let schemaID = try c.decodeIfPresent(String.self, forKey: .schemaID)
            ?? decoder.container(keyedBy: LegacyCodingKeys.self).decode(String.self, forKey: .schema)
        self.init(
            schemaID: schemaID,
            sourceHash: try c.decode(String.self, forKey: .sourceHash),
            lightingProofSHA256: try c.decode(String.self, forKey: .lightingProofSHA256),
            fieldProofSHA256: try c.decode(String.self, forKey: .fieldProofSHA256),
            roleProofSHA256: try c.decode(String.self, forKey: .roleProofSHA256),
            policyIdentity: try c.decode(String.self, forKey: .policyIdentity),
            matchedForestInstanceIDs: try c.decode([String].self, forKey: .matchedForestInstanceIDs),
            fieldGroundInstanceIDs: try c.decode([String].self, forKey: .fieldGroundInstanceIDs),
            fieldGroundStaticResourceIDs: try c.decode([String].self, forKey: .fieldGroundStaticResourceIDs),
            mixedReceiverInstanceIDs: try c.decode([String].self, forKey: .mixedReceiverInstanceIDs),
            mixedReceiverStaticResourceIDs: try c.decode([String].self, forKey: .mixedReceiverStaticResourceIDs),
            receiverCells: try c.decode([RangeRoleScopedShadowReceiverCell].self, forKey: .receiverCells),
            receiverScopes: try c.decodeIfPresent([RangeRoleScopedShadowReceiverScope].self, forKey: .receiverScopes),
            receiverGeometryEnvelopes: try c.decodeIfPresent([RangeRoleScopedShadowReceiverGeometryEnvelope].self, forKey: .receiverGeometryEnvelopes),
            receiverGroups: try c.decodeIfPresent([RangeRoleScopedShadowReceiverGroup].self, forKey: .receiverGroups),
            fieldCoveredSourceCasterInstanceIDs: try c.decodeIfPresent([String].self, forKey: .fieldCoveredSourceCasterInstanceIDs),
            fieldProof: try c.decodeIfPresent(RangeRoleScopedShadowFieldProof.self, forKey: .fieldProof),
            fieldProofsByProfile: try c.decodeIfPresent([String: RangeRoleScopedShadowFieldProof].self, forKey: .fieldProofsByProfile),
            lightingProof: try c.decodeIfPresent(RangeRoleScopedShadowLightingProof.self, forKey: .lightingProof),
            roleProof: try c.decodeIfPresent(RangeRoleScopedShadowRoleProof.self, forKey: .roleProof),
            sourceQualificationProof: try c.decodeIfPresent(RangeRoleScopedShadowSourceQualificationProof.self, forKey: .sourceQualificationProof))
    }

    public init(schemaID: String = RangeRoleScopedShadowSelection.schema,
                sourceHash: String,
                lightingProofSHA256: String,
                fieldProofSHA256: String,
                roleProofSHA256: String,
                policyIdentity: String,
                matchedForestInstanceIDs: [String] = [],
                fieldGroundInstanceIDs: [String] = [],
                fieldGroundStaticResourceIDs: [String] = [],
                mixedReceiverInstanceIDs: [String] = [],
                mixedReceiverStaticResourceIDs: [String] = [],
                receiverCells: [RangeRoleScopedShadowReceiverCell] = [],
                receiverScopes: [RangeRoleScopedShadowReceiverScope]? = nil,
                receiverGeometryEnvelopes: [RangeRoleScopedShadowReceiverGeometryEnvelope]? = nil,
                receiverGroups: [RangeRoleScopedShadowReceiverGroup]? = nil,
                fieldCoveredSourceCasterInstanceIDs: [String]? = nil,
                fieldProof: RangeRoleScopedShadowFieldProof? = nil,
                fieldProofsByProfile: [String: RangeRoleScopedShadowFieldProof]? = nil,
                lightingProof: RangeRoleScopedShadowLightingProof? = nil,
                roleProof: RangeRoleScopedShadowRoleProof? = nil,
                sourceQualificationProof: RangeRoleScopedShadowSourceQualificationProof? = nil) {
        self.schemaID = schemaID
        self.sourceHash = sourceHash
        self.lightingProofSHA256 = lightingProofSHA256
        self.fieldProofSHA256 = fieldProofSHA256
        self.roleProofSHA256 = roleProofSHA256
        self.policyIdentity = policyIdentity
        self.matchedForestInstanceIDs = matchedForestInstanceIDs
        self.fieldGroundInstanceIDs = fieldGroundInstanceIDs
        self.fieldGroundStaticResourceIDs = fieldGroundStaticResourceIDs
        self.mixedReceiverInstanceIDs = mixedReceiverInstanceIDs
        self.mixedReceiverStaticResourceIDs = mixedReceiverStaticResourceIDs
        self.receiverCells = receiverCells
        self.receiverScopes = receiverScopes
        self.receiverGeometryEnvelopes = receiverGeometryEnvelopes
        self.receiverGroups = receiverGroups
        self.fieldCoveredSourceCasterInstanceIDs = fieldCoveredSourceCasterInstanceIDs
        self.fieldProof = fieldProof
        self.fieldProofsByProfile = fieldProofsByProfile
        self.lightingProof = lightingProof
        self.roleProof = roleProof
        self.sourceQualificationProof = sourceQualificationProof
        self.runtimeIdentity = UUID().uuidString
    }
    public static func == (lhs: RangeRoleScopedShadowSelection,
                           rhs: RangeRoleScopedShadowSelection) -> Bool {
        // runtimeIdentity deliberately does not participate in wire/value
        // equality. Codable values with identical proof claims remain equal;
        // the planner cache uses runtimeDescriptorIdentity separately to
        // distinguish freshly decoded immutable graph instances.
        lhs.schemaID == rhs.schemaID &&
        lhs.sourceHash == rhs.sourceHash &&
        lhs.lightingProofSHA256 == rhs.lightingProofSHA256 &&
        lhs.fieldProofSHA256 == rhs.fieldProofSHA256 &&
        lhs.roleProofSHA256 == rhs.roleProofSHA256 &&
        lhs.policyIdentity == rhs.policyIdentity &&
        lhs.matchedForestInstanceIDs == rhs.matchedForestInstanceIDs &&
        lhs.fieldGroundInstanceIDs == rhs.fieldGroundInstanceIDs &&
        lhs.fieldGroundStaticResourceIDs == rhs.fieldGroundStaticResourceIDs &&
        lhs.mixedReceiverInstanceIDs == rhs.mixedReceiverInstanceIDs &&
        lhs.mixedReceiverStaticResourceIDs == rhs.mixedReceiverStaticResourceIDs &&
        lhs.receiverCells == rhs.receiverCells &&
        lhs.receiverScopes == rhs.receiverScopes &&
        lhs.receiverGeometryEnvelopes == rhs.receiverGeometryEnvelopes &&
        lhs.receiverGroups == rhs.receiverGroups &&
        lhs.fieldCoveredSourceCasterInstanceIDs == rhs.fieldCoveredSourceCasterInstanceIDs &&
        lhs.fieldProof == rhs.fieldProof &&
        lhs.fieldProofsByProfile == rhs.fieldProofsByProfile &&
        lhs.lightingProof == rhs.lightingProof &&
        lhs.roleProof == rhs.roleProof &&
        lhs.sourceQualificationProof == rhs.sourceQualificationProof
    }

    public var isStructurallyValid: Bool {
        guard schemaID == Self.schema,
              [sourceHash, lightingProofSHA256, fieldProofSHA256, roleProofSHA256].allSatisfy(RangeBakedTurfSpatialStreamDescriptor.isSHA256),
              !policyIdentity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let allIDLists = [matchedForestInstanceIDs, fieldGroundInstanceIDs,
                          fieldGroundStaticResourceIDs, mixedReceiverInstanceIDs,
                          mixedReceiverStaticResourceIDs]
        guard allIDLists.allSatisfy({ Set($0).count == $0.count && $0.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }),
              Set(receiverCells.map(\.receiverCellID)).count == receiverCells.count,
              receiverCells.allSatisfy({ cell in
                  !cell.receiverCellID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  Set(cell.sunA.instanceIDs).count == cell.sunA.instanceIDs.count &&
                  Set(cell.sunA.staticResourceIDs).count == cell.sunA.staticResourceIDs.count &&
                  Set(cell.sunB.instanceIDs).count == cell.sunB.instanceIDs.count &&
                  Set(cell.sunB.staticResourceIDs).count == cell.sunB.staticResourceIDs.count &&
                  (cell.sunA.instanceIDs + cell.sunA.staticResourceIDs + cell.sunB.instanceIDs + cell.sunB.staticResourceIDs)
                    .allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
              }) else { return false }
        if let receiverScopes {
            guard !receiverScopes.isEmpty,
                  Set(receiverScopes.map(\.scopeID)).count == receiverScopes.count,
                  receiverScopes.allSatisfy(\.isStructurallyValid) else {
                return false
            }
        }
        if let receiverGeometryEnvelopes {
            guard !receiverGeometryEnvelopes.isEmpty,
                  Set(receiverGeometryEnvelopes.map(\.receiverCellID)).count == receiverGeometryEnvelopes.count,
                  receiverGeometryEnvelopes.allSatisfy(\.isStructurallyValid),
                  Set(receiverGeometryEnvelopes.map(\.receiverCellID)).isSubset(of: Set(receiverCells.map(\.receiverCellID))) else {
                return false
            }
        }
        if let receiverGroups {
            let receiverCellIDs = Set(receiverCells.map(\.receiverCellID))
            let scopeIDs = Set((receiverScopes ?? []).map(\.scopeID))
            guard !receiverGroups.isEmpty,
                  Set(receiverGroups.map(\.groupID)).count == receiverGroups.count,
                  receiverGroups.allSatisfy(\.isStructurallyValid),
                  receiverGroups.allSatisfy({ group in
                      receiverCellIDs.contains(group.receiverCellID) &&
                      group.scopeIDs.allSatisfy(scopeIDs.contains)
                  }) else { return false }
        }
        if let fieldCoveredSourceCasterInstanceIDs {
            guard !fieldCoveredSourceCasterInstanceIDs.isEmpty,
                  Set(fieldCoveredSourceCasterInstanceIDs).count == fieldCoveredSourceCasterInstanceIDs.count,
                  fieldCoveredSourceCasterInstanceIDs.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                return false
            }
        }
        guard fieldProof?.isStructurallyValid ?? true,
              fieldProofsByProfile?.allSatisfy({ key, proof in
                  key == proof.profileID && proof.isStructurallyValid
              }) ?? true,
              lightingProof?.isStructurallyValid ?? true,
              roleProof?.isStructurallyValid ?? true else { return false }
        guard sourceQualificationProof?.isStructurallyValid ?? true else { return false }
        return true
    }

    /// The source role graph is an optional optimization claim and is only
    /// optimized when its typed proof binds to
    /// the exact current manifest/profile/light snapshot. Legacy descriptors
    /// lacking these proofs remain loadable but intentionally use conservative
    /// source semantics in the planner.
    private func allFieldProofs(fallback: RangeRoleScopedShadowFieldProof? = nil) -> [String: RangeRoleScopedShadowFieldProof] {
        // Presence is authoritative. An explicitly empty map is a producer
        // claim that no profile proof exists and must not silently revive the
        // legacy quality field proof.
        if let fieldProofsByProfile {
            return fieldProofsByProfile
        }
        if let fallback { return [fallback.profileID: fallback] }
        if let fieldProof { return [fieldProof.profileID: fieldProof] }
        return [:]
    }

    private func activeFieldProof(for profileID: String) -> RangeRoleScopedShadowFieldProof? {
        // A present map never falls through to the legacy single proof. A
        // missing active profile therefore rejects optimized activation.
        if let fieldProofsByProfile {
            return fieldProofsByProfile[profileID]
        }
        guard let fieldProof, fieldProof.profileID == profileID else { return nil }
        return fieldProof
    }

    /// The catalog wire identity is public so the app's leased-byte verifier
    /// can compare the immutable artifact before any optimized root commit.
    public var qualificationBasePolicyIdentity: String? {
        guard let lightingProof, let roleProof else { return nil }
        return Self.basePolicyIdentity(self,
                                       fields: allFieldProofs(),
                                       lighting: lightingProof,
                                       role: roleProof)
    }

    public func matchesCurrentBinding(in assets: RangeBakedAssetManifest,
                                      policy: RangeEffectiveForestShadowMaterialPolicy) -> Bool {
        guard isStructurallyValid,
              let lightingProof,
              let roleProof,
              policy.enabled,
              let profileID = policy.profileID,
              let fieldProof = activeFieldProof(for: profileID),
              policy.selectedPackedResourceID == fieldProof.resourceID,
              fieldProof.profileID == profileID,
              fieldProof.isStructurallyValid,
              fieldProof.sourceQualification == Self.packedFieldSourceQualification,
              let field = assets.resources.first(where: { $0.id == fieldProof.resourceID }),
              field.kind == .texture,
              field.sha256.caseInsensitiveCompare(fieldProof.catalogSHA256) == .orderedSame,
              field.format == fieldProof.format,
              field.format == "RGBA16Float",
              field.semantic?.lowercased() == "forest-shadow-packed-rgba16float",
              field.channels == 4,
              field.mipLevels == 1,
              (field.width ?? 0) > 0,
              (field.height ?? 0) > 0,
              lightingProof.isStructurallyValid,
              let lighting = assets.lighting,
              lightingProof.environmentResourceID == lighting.environmentResourceID,
              let environment = assets.resources.first(where: { $0.id == lighting.environmentResourceID }),
              environment.kind == .environment,
              environment.sha256.caseInsensitiveCompare(lightingProof.catalogSHA256) == .orderedSame,
              lightingProof.contractFingerprint == Self.lightingFingerprint(lighting, environment: environment),
              roleProof.isStructurallyValid,
              sourceHash.caseInsensitiveCompare(assets.source.blendSHA256) == .orderedSame,
              roleProof.sourceHash.caseInsensitiveCompare(assets.source.blendSHA256) == .orderedSame,
              roleProof.sourceHash.caseInsensitiveCompare(sourceHash) == .orderedSame,
              roleProof.fingerprint == Self.roleFingerprint(self, proof: roleProof),
              let sourceQualificationProof,
              sourceQualificationProof.isStructurallyValid,
              let qualification = assets.resources.first(where: { $0.id == sourceQualificationProof.catalogResourceID }),
              qualification.kind == .sourceRoleQualificationCatalog,
              qualification.sha256.caseInsensitiveCompare(sourceQualificationProof.catalogSHA256) == .orderedSame,
              qualification.semantic == sourceQualificationProof.sourceQualification,
              sourceQualificationProof.sourceQualification == Self.sourceRoleQualification,
              sourceQualificationProof.expectedGraphFingerprint == Self.sourceRoleGraphFingerprint(self, proof: roleProof),
              qualification.attributeContract.map { $0 == sourceQualificationProof.expectedGraphFingerprint } ?? true,
              policyIdentity == Self.policyIdentity(self, fields: allFieldProofs(fallback: fieldProof), lighting: lightingProof, role: roleProof) else {
            return false
        }
        let instanceIDs = Set(assets.cells.flatMap(\.instances).map(\.id))
        let resourceIDs = Set(assets.resources.map(\.id))
        let cellIDs = Set(assets.cells.map(\.id))
        let referencedInstances = matchedForestInstanceIDs +
            fieldGroundInstanceIDs + mixedReceiverInstanceIDs +
            (fieldCoveredSourceCasterInstanceIDs ?? []) +
            receiverCells.flatMap { $0.sunA.instanceIDs + $0.sunB.instanceIDs } +
            (receiverScopes ?? []).flatMap { $0.receiverInstanceIDs + $0.sunA.instanceIDs + $0.sunB.instanceIDs } +
            (receiverGroups ?? []).flatMap { $0.receiverInstanceIDs + $0.remainderOwnerInstanceIDs + $0.remainder.sunA.instanceIDs + $0.remainder.sunB.instanceIDs + $0.preservedOverlappingCasterInstanceIDs }
        let referencedResources = fieldGroundStaticResourceIDs +
            mixedReceiverStaticResourceIDs +
            receiverCells.flatMap { $0.sunA.staticResourceIDs + $0.sunB.staticResourceIDs } +
            (receiverScopes ?? []).flatMap { $0.sunA.staticResourceIDs + $0.sunB.staticResourceIDs } +
            (receiverGroups ?? []).flatMap { $0.remainder.sunA.staticResourceIDs + $0.remainder.sunB.staticResourceIDs }
        let fieldCoveredSet = Set(fieldCoveredSourceCasterInstanceIDs ?? matchedForestInstanceIDs)
        let fixedFanResourceIDs = Set(assets.prototypes.compactMap { prototype in
            prototype.fixedFan?.cardModelResourceID
        })
        guard referencedInstances.allSatisfy(instanceIDs.contains),
              referencedResources.allSatisfy(resourceIDs.contains),
              (receiverGeometryEnvelopes ?? []).allSatisfy({ envelope in
                  cellIDs.contains(envelope.receiverCellID) && envelope.isStructurallyValid
              }),
              receiverCells.allSatisfy({ cell in
                  cellIDs.contains(cell.receiverCellID) &&
                  cell.sunA.staticResourceIDs.allSatisfy { !fixedFanResourceIDs.contains($0) } &&
                  cell.sunB.instanceIDs.allSatisfy { !fieldCoveredSet.contains($0) } &&
                  cell.sunB.staticResourceIDs.allSatisfy { !fixedFanResourceIDs.contains($0) }
              }),
              (receiverScopes ?? []).allSatisfy({ scope in
                  scope.receiverInstanceIDs.allSatisfy(instanceIDs.contains) &&
                  scope.sunA.staticResourceIDs.allSatisfy { !fixedFanResourceIDs.contains($0) } &&
                  scope.sunB.instanceIDs.allSatisfy { !fieldCoveredSet.contains($0) } &&
                  scope.sunB.staticResourceIDs.allSatisfy { !fixedFanResourceIDs.contains($0) }
              }),
              (receiverGroups ?? []).allSatisfy({ group in
                  group.sourceHash.caseInsensitiveCompare(sourceHash) == .orderedSame &&
                  group.graphFingerprint.caseInsensitiveCompare(sourceQualificationProof.expectedGraphFingerprint) == .orderedSame &&
                  group.roleFingerprint.caseInsensitiveCompare(roleProof.fingerprint) == .orderedSame &&
                  group.receiverInstanceIDs.allSatisfy(instanceIDs.contains) &&
                  group.scopeIDs.allSatisfy({ scopeID in
                      receiverScopes?.contains(where: { $0.scopeID == scopeID }) == true
                  }) &&
                  group.matchesLiveAssets(in: assets) &&
                  group.remainder.receiverCellID == group.receiverCellID &&
                  group.remainderEnvelope.receiverCellID == group.receiverCellID &&
                  group.remainder.sunA.staticResourceIDs.allSatisfy { !fixedFanResourceIDs.contains($0) } &&
                  group.remainder.sunB.staticResourceIDs.allSatisfy { !fixedFanResourceIDs.contains($0) }
              }) else {
            return false
        }
        let prototypesByID = Dictionary(uniqueKeysWithValues: assets.prototypes.map { ($0.id, $0) })
        for (prototypeID, slots) in roleProof.usedSlotIDsByPrototype {
            guard let prototype = prototypesByID[prototypeID] else { return false }
            let declaredSlots = Set(prototype.materialBindings.keys)
                .union(prototype.lodMaterialBindings.values.flatMap { $0.keys })
            guard slots.allSatisfy({ declaredSlots.contains("slot\($0)") || declaredSlots.contains(String($0)) }) else {
                return false
            }
        }
        return true
    }

    /// Compares a decoded, hash-verified qualification projection with this
    /// staged graph. Manifest metadata may be stale or malicious; this helper
    /// is only called after the loader has verified the catalog bytes against
    /// the leased resource SHA.
    public func matchesQualifiedCatalog(_ catalog: RangeSourceRoleQualificationCatalog,
                                        in assets: RangeBakedAssetManifest,
                                        expectedSourceHash: String,
                                        expectedGraphFingerprint: String,
                                        expectedPolicyIdentity: String) -> Bool {
        guard catalog.isStructurallyValid,
              catalog.sourceHash.caseInsensitiveCompare(expectedSourceHash) == .orderedSame,
              catalog.sourceHash.caseInsensitiveCompare(sourceHash) == .orderedSame,
              catalog.sourceHash.caseInsensitiveCompare(assets.source.blendSHA256) == .orderedSame,
              catalog.sourceQualification == Self.sourceRoleQualification,
              catalog.graphFingerprint.caseInsensitiveCompare(expectedGraphFingerprint) == .orderedSame,
              catalog.policyIdentity == expectedPolicyIdentity,
              let roleProof,
              let lightingProof else { return false }
        guard catalog.policyIdentity == Self.basePolicyIdentity(
            self,
            fields: allFieldProofs(),
            lighting: lightingProof,
            role: roleProof) else { return false }
        func same(_ lhs: [String], _ rhs: [String]) -> Bool { Set(lhs) == Set(rhs) }
        func sameOptionalIDs(_ lhs: [String]?, _ rhs: [String]?) -> Bool {
            guard let lhs, let rhs else { return lhs == nil && rhs == nil }
            return same(lhs, rhs)
        }
        func sameSlots(_ lhs: [String: [Int]], _ rhs: [String: [Int]]) -> Bool {
            Set(lhs.keys) == Set(rhs.keys) && lhs.allSatisfy { key, values in Set(values) == Set(rhs[key] ?? []) }
        }
        func sameGroups(_ lhs: [RangeRoleScopedShadowReceiverGroup]?,
                        _ rhs: [RangeRoleScopedShadowReceiverGroup]?) -> Bool {
            guard let lhs, let rhs else { return lhs == nil && rhs == nil }
            let left = Dictionary(uniqueKeysWithValues: lhs.map { ($0.groupID, $0) })
            let right = Dictionary(uniqueKeysWithValues: rhs.map { ($0.groupID, $0) })
            guard Set(left.keys) == Set(right.keys) else { return false }
            return left.allSatisfy { key, a in right[key] == a }
        }
        guard roleProof.sourceHash.caseInsensitiveCompare(expectedSourceHash) == .orderedSame,
              catalog.sourceBoundsSHA256.caseInsensitiveCompare(Self.sourceBoundsFingerprint(in: assets)) == .orderedSame else {
            return false
        }
        if catalog.schemaID == RangeSourceRoleQualificationCatalog.compactSchema {
            guard let roleFingerprint64 = catalog.roleFingerprint64,
                  let graphFingerprint64 = catalog.graphFingerprint64,
                  let usedSlotEvidenceSHA256 = catalog.usedSlotEvidenceSHA256,
                  let partitionedChildrenFingerprint64 = catalog.partitionedChildrenFingerprint64,
                  graphFingerprint64.caseInsensitiveCompare(Self.sourceRoleGraphFingerprint(self, proof: roleProof)) == .orderedSame,
                  roleFingerprint64.caseInsensitiveCompare(Self.roleFingerprint(self, proof: roleProof)) == .orderedSame,
                  sameOptionalIDs(catalog.fieldCoveredSourceCasterInstanceIDs, fieldCoveredSourceCasterInstanceIDs),
                  usedSlotEvidenceSHA256.caseInsensitiveCompare(Self.usedSlotEvidenceFingerprint(proof: roleProof)) == .orderedSame,
                  partitionedChildrenFingerprint64.caseInsensitiveCompare(RangeSourceRoleQualificationCatalog.partitionedChildrenFingerprint(in: assets, roleProof: roleProof)) == .orderedSame,
                  catalog.evidenceArtifactID != nil,
                  catalog.evidenceArtifactSHA256.map(RangeBakedTurfSpatialStreamDescriptor.isSHA256) == true,
                  catalog.counts?.isEmpty == false else {
                return false
            }
            // v2 is intentionally a compact projection. Its actual graph and
            // role digests above were computed from this immutable descriptor,
            // while the catalog bytes were independently SHA-verified by the
            // loader. Never treat omitted v1 arrays as an empty scope.
            return sameSlots(catalog.usedSlotIDsByPrototype, roleProof.usedSlotIDsByPrototype) &&
                sameGroups(catalog.receiverGroups, receiverGroups)
        }
        func sameSources(_ lhs: RangeRoleScopedShadowSources, _ rhs: RangeRoleScopedShadowSources) -> Bool {
            same(lhs.instanceIDs, rhs.instanceIDs) && same(lhs.staticResourceIDs, rhs.staticResourceIDs)
        }
        func sameScopes(_ lhs: [RangeRoleScopedShadowReceiverScope]?, _ rhs: [RangeRoleScopedShadowReceiverScope]?) -> Bool {
            guard let lhs, let rhs else { return lhs == nil && rhs == nil }
            let left = Dictionary(uniqueKeysWithValues: lhs.map { ($0.scopeID, $0) })
            let right = Dictionary(uniqueKeysWithValues: rhs.map { ($0.scopeID, $0) })
            guard Set(left.keys) == Set(right.keys) else { return false }
            return left.allSatisfy { key, a in
                guard let b = right[key],
                      a.receiverInstanceIDs.count == b.receiverInstanceIDs.count,
                      Set(a.receiverInstanceIDs) == Set(b.receiverInstanceIDs),
                      a.boundsMinimum == b.boundsMinimum,
                      a.boundsMaximum == b.boundsMaximum else { return false }
                return sameSources(a.sunA, b.sunA) && sameSources(a.sunB, b.sunB)
            }
        }
        func sameReceiverGeometryEnvelopes(_ lhs: [RangeRoleScopedShadowReceiverGeometryEnvelope]?,
                                           _ rhs: [RangeRoleScopedShadowReceiverGeometryEnvelope]?) -> Bool {
            guard let lhs, let rhs else { return lhs == nil && rhs == nil }
            let left = Dictionary(uniqueKeysWithValues: lhs.map { ($0.receiverCellID, $0) })
            let right = Dictionary(uniqueKeysWithValues: rhs.map { ($0.receiverCellID, $0) })
            guard Set(left.keys) == Set(right.keys) else { return false }
            return left.allSatisfy { key, a in
                guard let b = right[key] else { return false }
                return a.boundsMinimum == b.boundsMinimum && a.boundsMaximum == b.boundsMaximum
            }
        }
        guard sameSlots(catalog.usedSlotIDsByPrototype, roleProof.usedSlotIDsByPrototype),
              same(catalog.matchedForestInstanceIDs, matchedForestInstanceIDs),
              same(catalog.fieldGroundInstanceIDs, fieldGroundInstanceIDs),
              same(catalog.fieldGroundStaticResourceIDs, fieldGroundStaticResourceIDs),
              same(catalog.mixedReceiverInstanceIDs, mixedReceiverInstanceIDs),
              same(catalog.mixedReceiverStaticResourceIDs, mixedReceiverStaticResourceIDs),
              sameOptionalIDs(catalog.fieldCoveredSourceCasterInstanceIDs, fieldCoveredSourceCasterInstanceIDs),
              sameScopes(catalog.receiverScopes, receiverScopes),
              sameReceiverGeometryEnvelopes(catalog.receiverGeometryEnvelopes, receiverGeometryEnvelopes),
              sameGroups(catalog.receiverGroups, receiverGroups) else { return false }
        let lhsCells = Dictionary(uniqueKeysWithValues: catalog.receiverCells.map { ($0.receiverCellID, $0) })
        let rhsCells = Dictionary(uniqueKeysWithValues: receiverCells.map { ($0.receiverCellID, $0) })
        guard Set(lhsCells.keys) == Set(rhsCells.keys) else { return false }
        return lhsCells.allSatisfy { key, lhs in
            guard let rhs = rhsCells[key] else { return false }
            return sameSources(lhs.sunA, rhs.sunA) && sameSources(lhs.sunB, rhs.sunB)
        }
    }

    /// Canonical Source bounds receipt shared by the compact catalog emitter
    /// and the runtime. This is a deliberately tiny binary64 wire, rather
    /// than JSON: authored IEEE-754 bit patterns (including signed zero) are
    /// preserved byte-for-byte across Swift/Node/Python.
    public static func sourceBoundsFingerprint(in assets: RangeBakedAssetManifest) -> String {
        var data = Data("pass29.source-bounds.binary64.v1\n".utf8)
        let prototypes = assets.prototypes.sorted {
            RangeCanonicalWire.utf8OrdinalLess($0.id, $1.id)
        }
        for prototype in prototypes {
            let id = Data(prototype.id.utf8)
            guard prototype.boundsMinimum.x.isFinite,
                  prototype.boundsMinimum.y.isFinite,
                  prototype.boundsMinimum.z.isFinite,
                  prototype.boundsMaximum.x.isFinite,
                  prototype.boundsMaximum.y.isFinite,
                  prototype.boundsMaximum.z.isFinite else { return "" }
            data.append(contentsOf: Data(String(id.count).utf8))
            data.append(58) // ':'
            data.append(contentsOf: id)
            data.append(124) // '|'
            let values = [prototype.boundsMinimum.x, prototype.boundsMinimum.y,
                          prototype.boundsMinimum.z, prototype.boundsMaximum.x,
                          prototype.boundsMaximum.y, prototype.boundsMaximum.z]
            for (index, value) in values.enumerated() {
                if index > 0 { data.append(44) } // ','
                data.append(contentsOf: Data(RangeCanonicalWire.lowercaseHex16(value.bitPattern).utf8))
            }
            data.append(10) // '\n'
        }
        return RangeCanonicalWire.sha256Hex(data)
    }

    /// Compact, deterministic digest for the actual role proof's slot map.
    /// This binds the small v2 map to the decoded descriptor without copying
    /// the complete receiver graph into every catalog/cache identity.
    public static func usedSlotEvidenceFingerprint(proof: RangeRoleScopedShadowRoleProof) -> String {
        let canonical = RangeCanonicalWire.utf8Sorted(Array(proof.usedSlotIDsByPrototype.keys)).map { prototypeID in
            let slots = (proof.usedSlotIDsByPrototype[prototypeID] ?? []).sorted().map(String.init).joined(separator: ",")
            return "\(prototypeID)=\(slots)"
        }.joined(separator: ",")
        return RangeCanonicalWire.sha256Hex(Data(canonical.utf8))
    }

    public static func lightingFingerprint(_ lighting: RangeBakedLightingContract,
                                           environment: RangeBakedResource) -> String {
        // The producer's typed lighting wire uses the Swift
        // `Array.description` representation for layer/resource IDs. Keep
        // this explicit so a later refactor cannot silently switch to the
        // comma-joined role representation below.
        func swiftArrayDescription(_ values: [String]) -> String {
            String(describing: RangeCanonicalWire.utf8Sorted(values))
        }
        let twin = lighting.twinSun.map { contract in
            let receipt = contract.readinessReceiptSHA256 ?? "nil"
            return "schema=\(contract.schemaID):status=\(contract.status):sunA.i=\(swiftArrayDescription(contract.sunA.illuminationLayers)):sunA.c=\(swiftArrayDescription(contract.sunA.shadowCasterLayers)):sunB.i=\(swiftArrayDescription(contract.sunB.illuminationLayers)):sunB.c=\(swiftArrayDescription(contract.sunB.shadowCasterLayers)):fields=\(swiftArrayDescription(contract.requiredFieldResourceIDs)):receipt=\(receipt)"
        } ?? "none"
        let angularDiameter = lighting.sunAngularDiameterDegrees.map {
            ":sunAngularDiameterDegreesBits=\(RangeCanonicalWire.lowercaseHex16($0.bitPattern))"
        } ?? ""
        // Keep the pre-program fingerprint byte-for-byte stable for legacy
        // manifests. A present program is an explicit opt-in and gets an
        // additional authenticated suffix; an absent program never hashes as
        // an "invalid" value.
        let worldProgramSuffix: String
        if let program = lighting.sourceWorldIlluminationProgram {
            worldProgramSuffix = ":sourceWorld=\((try? program.fingerprint()) ?? "invalid")"
        } else {
            worldProgramSuffix = ""
        }
        let cameraSkyProgramSuffix: String
        if let program = lighting.sourceCameraSkyProgram {
            cameraSkyProgramSuffix = ":cameraSky=\((try? program.fingerprint()) ?? "invalid")"
        } else {
            cameraSkyProgramSuffix = ""
        }
        return "environment=\(environment.id):catalog=\(environment.sha256):rotation=\(lighting.rotationEulerRadians.x),\(lighting.rotationEulerRadians.y),\(lighting.rotationEulerRadians.z):intensity=\(lighting.intensityExponent):exposure=\(lighting.exposure):sunDirection=\(lighting.sunDirectionRealityKit.x),\(lighting.sunDirectionRealityKit.y),\(lighting.sunDirectionRealityKit.z):sunColor=\(lighting.sunColorLinear.x),\(lighting.sunColorLinear.y),\(lighting.sunColorLinear.z):sunIntensity=\(lighting.sunIntensity)\(angularDiameter):twin=\(twin)\(worldProgramSuffix)\(cameraSkyProgramSuffix)"
    }

    public static func roleFingerprint(_ selection: RangeRoleScopedShadowSelection,
                                       proof: RangeRoleScopedShadowRoleProof) -> String {
        let canonical = canonicalRoleFingerprint(selection, proof: proof)
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Exact UTF-8/binary64 projection shared by the role and graph
    /// fingerprints.  Keeping this helper in the manifest module prevents
    /// planner-side or producer-side ad hoc rendering of scope bounds.
    private static func canonicalReceiverScopes(_ scopes: [RangeRoleScopedShadowReceiverScope]?) -> String {
        guard let scopes else { return "legacy" }
        func joined(_ values: [String]) -> String {
            RangeCanonicalWire.utf8Sorted(values).joined(separator: ",")
        }
        func bits(_ value: Double) -> String {
            RangeCanonicalWire.lowercaseHex16(value.bitPattern)
        }
        return scopes
            .sorted { RangeCanonicalWire.utf8OrdinalLess($0.scopeID, $1.scopeID) }
            .map { scope in
                let bounds = [scope.boundsMinimum.x, scope.boundsMinimum.y, scope.boundsMinimum.z,
                              scope.boundsMaximum.x, scope.boundsMaximum.y, scope.boundsMaximum.z]
                    .map(bits).joined(separator: ",")
                return "\(scope.scopeID):receivers=\(joined(scope.receiverInstanceIDs)):bounds=\(bounds):A.i=\(joined(scope.sunA.instanceIDs)):A.s=\(joined(scope.sunA.staticResourceIDs)):B.i=\(joined(scope.sunB.instanceIDs)):B.s=\(joined(scope.sunB.staticResourceIDs))"
            }
            .joined(separator: "|")
    }

    /// Exact UTF-8/binary64 projection for ordinary transformed receiver
    /// envelopes. The optional table is deliberately separate from storage
    /// cells; when absent, the old role/graph bytes are returned unchanged.
    private static func canonicalReceiverGeometryEnvelopes(_ envelopes: [RangeRoleScopedShadowReceiverGeometryEnvelope]?) -> String {
        guard let envelopes else { return "legacy" }
        func bits(_ value: Double) -> String {
            RangeCanonicalWire.lowercaseHex16(value.bitPattern)
        }
        return envelopes
            .sorted { RangeCanonicalWire.utf8OrdinalLess($0.receiverCellID, $1.receiverCellID) }
            .map { envelope in
                let bounds = [envelope.boundsMinimum.x, envelope.boundsMinimum.y, envelope.boundsMinimum.z,
                              envelope.boundsMaximum.x, envelope.boundsMaximum.y, envelope.boundsMaximum.z]
                    .map(bits).joined(separator: ",")
                return "\(envelope.receiverCellID):bounds=\(bounds)"
            }
            .joined(separator: "|")
    }

    private static func canonicalReceiverGroups(_ groups: [RangeRoleScopedShadowReceiverGroup]?) -> String {
        guard let groups else { return "legacy" }
        func joined(_ values: [String]) -> String {
            RangeCanonicalWire.utf8Sorted(values).joined(separator: ",")
        }
        func bits(_ value: Double) -> String {
            RangeCanonicalWire.lowercaseHex16(value.bitPattern)
        }
        func vector(_ value: Vector3D) -> String {
            [value.x, value.y, value.z].map(bits).joined(separator: ",")
        }
        func sources(_ value: RangeRoleScopedShadowSources) -> String {
            "i=\(joined(value.instanceIDs)):s=\(joined(value.staticResourceIDs))"
        }
        func remainderContracts(_ values: [RangeRoleScopedShadowRemainderOwnerContract]) -> String {
            values
                .sorted { RangeCanonicalWire.utf8OrdinalLess($0.ownerInstanceID, $1.ownerInstanceID) }
                .map { contract in
                    [
                        contract.ownerInstanceID,
                        contract.prototypeID,
                        contract.lodID,
                        contract.modelResourceID,
                        contract.modelResourceSHA256,
                        bits(Double(contract.modelTriangleCount)),
                        contract.effectiveTransformColumnMajor.map(bits).joined(separator: ","),
                        joined(contract.materialIDs),
                        joined(contract.heightResourceIDs),
                        contract.materialContractFingerprint,
                    ].joined(separator: ":")
                }
                .joined(separator: "|")
        }
        func casterContracts(_ values: [RangeRoleScopedShadowCasterInputContract]) -> String {
            values
                .sorted { RangeCanonicalWire.utf8OrdinalLess($0.ownerInstanceID, $1.ownerInstanceID) }
                .map { contract in
                    [
                        contract.ownerInstanceID,
                        joined(contract.cellIDs),
                        contract.prototypeID,
                        contract.lodID,
                        contract.modelResourceID,
                        contract.modelResourceSHA256,
                        bits(Double(contract.modelTriangleCount)),
                        contract.effectiveTransformColumnMajor.map(bits).joined(separator: ","),
                        joined(contract.materialIDs),
                        joined(contract.heightResourceIDs),
                        contract.materialContractFingerprint,
                    ].joined(separator: ":")
                }
                .joined(separator: "|")
        }
        return groups
            .sorted { RangeCanonicalWire.utf8OrdinalLess($0.groupID, $1.groupID) }
            .map { group in
                let camera = group.camera
                let remainder = group.remainder
                let envelope = group.remainderEnvelope
                let cameraText = [
                  camera.cameraID,
                    camera.contextAuthority?.rawValue ?? "nil",
                    vector(camera.positionRealityKit), vector(camera.lookAtRealityKit), vector(camera.upRealityKit),
                    bits(camera.verticalFOVDegrees), bits(camera.aspect), bits(camera.nearMeters), bits(camera.farMeters),
                    bits(camera.drawableWidthPixels), bits(camera.drawableHeightPixels), joined(camera.expectedCellIDs),
                    camera.projectionFingerprint
                ].joined(separator: ":")
                let envelopeText = [envelope.receiverCellID,
                                    vector(envelope.boundsMinimum), vector(envelope.boundsMaximum)].joined(separator: ":")
                return [
                    group.groupID, group.receiverCellID, joined(group.receiverInstanceIDs), joined(group.scopeIDs),
                    group.sourceHash, group.prototypeID, group.modelResourceID, group.modelResourceSHA256, group.meshSHA256, group.transformContract,
                    joined(group.materialIDs), joined(group.heightResourceIDs), group.materialContractFingerprint,
                    bits(group.displacementBoundsPaddingMeters),
                    cameraText, vector(group.sunDirectionRealityKit), bits(group.sunHalfAngleRadians),
                    "remainderA=\(sources(remainder.sunA))", "remainderB=\(sources(remainder.sunB))",
                    envelopeText, joined(group.remainderOwnerInstanceIDs), joined(group.remainderSourceReceiverCellIDs), group.remainderOwnerDemandSHA256,
                    "remainderContracts=\(remainderContracts(group.remainderOwnerContracts))",
                    group.casterInputMembershipFingerprint,
                    "casterContracts=\(casterContracts(group.casterInputContracts))",
                    joined(group.preservedOverlappingCasterInstanceIDs)
                ].joined(separator: "|")
            }
            .joined(separator: "||")
    }

    /// The role proof stores the digest of this complete canonical projection,
    /// rather than the projection itself. Keeping the large sorted cell/role
    /// lists out of policyIdentity is required for bounded mobile signatures;
    /// the decoded catalog still compares every list directly before admission.
    private static func canonicalRoleFingerprint(_ selection: RangeRoleScopedShadowSelection,
                                                 proof: RangeRoleScopedShadowRoleProof) -> String {
        let slots = RangeCanonicalWire.utf8Sorted(Array(proof.usedSlotIDsByPrototype.keys)).map { key in
            let values = (proof.usedSlotIDsByPrototype[key] ?? []).sorted().map(String.init).joined(separator: ",")
            return "\(key)=\(values)"
        }.joined(separator: ",")
        let cells = selection.receiverCells.sorted { RangeCanonicalWire.utf8OrdinalLess($0.receiverCellID, $1.receiverCellID) }.map { cell in
            let sunAInstances = RangeCanonicalWire.utf8Sorted(cell.sunA.instanceIDs).joined(separator: ",")
            let sunAStatic = RangeCanonicalWire.utf8Sorted(cell.sunA.staticResourceIDs).joined(separator: ",")
            let sunBInstances = RangeCanonicalWire.utf8Sorted(cell.sunB.instanceIDs).joined(separator: ",")
            let sunBStatic = RangeCanonicalWire.utf8Sorted(cell.sunB.staticResourceIDs).joined(separator: ",")
            return "\(cell.receiverCellID):A.i=\(sunAInstances):A.s=\(sunAStatic):B.i=\(sunBInstances):B.s=\(sunBStatic)"
        }.joined(separator: "|")
        let joined: ([String]) -> String = { RangeCanonicalWire.utf8Sorted($0).joined(separator: ",") }
        // Keep the nil form byte-for-byte compatible with pre-scope role
        // proofs. Only present typed receiver tables append projections.
        let legacy = "source=\(proof.sourceHash):provenance=\(proof.provenanceID):slots=\(slots):matched=\(joined(selection.matchedForestInstanceIDs)):fieldI=\(joined(selection.fieldGroundInstanceIDs)):fieldS=\(joined(selection.fieldGroundStaticResourceIDs)):mixedI=\(joined(selection.mixedReceiverInstanceIDs)):mixedS=\(joined(selection.mixedReceiverStaticResourceIDs)):cells=\(cells)"
        var canonical = legacy
        // Nil preserves legacy role bytes. A present list is an independent
        // field-coverage authority and therefore participates in both graph
        // and role digests.
        if let fieldCovered = selection.fieldCoveredSourceCasterInstanceIDs {
            canonical += ":fieldCovered=\(joined(fieldCovered))"
        }
        if let receiverGeometryEnvelopes = selection.receiverGeometryEnvelopes {
            canonical += ":receivers=\(canonicalReceiverGeometryEnvelopes(receiverGeometryEnvelopes))"
        }
        if let receiverScopes = selection.receiverScopes {
            canonical += ":scopes=\(canonicalReceiverScopes(receiverScopes))"
        }
        if let receiverGroups = selection.receiverGroups {
            canonical += ":groups=\(canonicalReceiverGroups(receiverGroups))"
        }
        return canonical
    }

    /// The semantic on the dedicated catalog resource is intentionally
    /// versioned independently from the packed field bytes. It identifies a
    /// producer-verified Source influence/slot artifact, not a runtime
    /// recomputation or an arbitrary receipt label.
    public static let sourceRoleQualification = "pass29.source-role-shadow-qualification-v1"

    public static func sourceRoleGraphFingerprint(_ selection: RangeRoleScopedShadowSelection,
                                                  proof: RangeRoleScopedShadowRoleProof) -> String {
        // The producer writes the canonical digest. Runtime preserves the
        // digest equality as a tamper fence while the catalog resource binds
        // the actual geometry evidence and SHA through the validated lease.
        // Keep this helper deterministic without introducing runtime file I/O;
        // a producer-generated expected digest is compared at admission.
        // Every ID list is sorted and comma-joined. This is deliberately the
        // same representation used by roleFingerprint, so static and mixed
        // role arrays cannot disappear from the graph projection merely
        // because the current real fixture happens to have empty arrays.
        func joined(_ values: [String]) -> String {
            RangeCanonicalWire.utf8Sorted(values).joined(separator: ",")
        }
        let slots = RangeCanonicalWire.utf8Sorted(Array(proof.usedSlotIDsByPrototype.keys)).map { prototypeID in
            let values = (proof.usedSlotIDsByPrototype[prototypeID] ?? [])
                .sorted()
                .map(String.init)
                .joined(separator: ",")
            return "\(prototypeID)=\(values)"
        }.joined(separator: ",")
        let cells = selection.receiverCells.sorted { RangeCanonicalWire.utf8OrdinalLess($0.receiverCellID, $1.receiverCellID) }.map { cell in
            let sunAInstances = joined(cell.sunA.instanceIDs)
            let sunAStatic = joined(cell.sunA.staticResourceIDs)
            let sunBInstances = joined(cell.sunB.instanceIDs)
            let sunBStatic = joined(cell.sunB.staticResourceIDs)
            return "\(cell.receiverCellID):A.i=\(sunAInstances):A.s=\(sunAStatic):B.i=\(sunBInstances):B.s=\(sunBStatic)"
        }.joined(separator: "|")
        // The digest is over the canonical graph projection only. The
        // producer stores this same value in the immutable qualification
        // catalog; the resource SHA then binds the evidence bytes themselves.
        let legacy = "source=\(proof.sourceHash):slots=\(slots):matched=\(joined(selection.matchedForestInstanceIDs)):fieldI=\(joined(selection.fieldGroundInstanceIDs)):fieldS=\(joined(selection.fieldGroundStaticResourceIDs)):mixedI=\(joined(selection.mixedReceiverInstanceIDs)):mixedS=\(joined(selection.mixedReceiverStaticResourceIDs)):cells=\(cells)"
        var canonical = legacy
        if let fieldCovered = selection.fieldCoveredSourceCasterInstanceIDs {
            canonical += ":fieldCovered=\(joined(fieldCovered))"
        }
        if let receiverGeometryEnvelopes = selection.receiverGeometryEnvelopes {
            canonical += ":receivers=\(canonicalReceiverGeometryEnvelopes(receiverGeometryEnvelopes))"
        }
        if let receiverScopes = selection.receiverScopes {
            canonical += ":scopes=\(canonicalReceiverScopes(receiverScopes))"
        }
        if let receiverGroups = selection.receiverGroups {
            canonical += ":groups=\(canonicalReceiverGroups(receiverGroups))"
        }
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func canonicalFieldProof(_ proof: RangeRoleScopedShadowFieldProof) -> String {
        "\(proof.profileID)=\(proof.resourceID):\(proof.catalogSHA256):\(proof.format):\(proof.sourceQualification)"
    }

    public static func basePolicyIdentity(_ selection: RangeRoleScopedShadowSelection,
                                          fields: [String: RangeRoleScopedShadowFieldProof],
                                          lighting: RangeRoleScopedShadowLightingProof,
                                          role: RangeRoleScopedShadowRoleProof) -> String {
        let fieldEntries = RangeCanonicalWire.utf8Sorted(Array(fields.keys)).map { key in
            canonicalFieldProof(fields[key]!)
        }.joined(separator: ",")
        let graph = selection.sourceQualificationProof?.expectedGraphFingerprint ?? "missing"
        return "fields=\(fieldEntries)|lighting=\(lighting.environmentResourceID):\(lighting.catalogSHA256):\(lighting.contractFingerprint)|role=\(role.provenanceID):\(role.fingerprint)|graph=\(graph)"
    }

    public static func basePolicyIdentity(_ selection: RangeRoleScopedShadowSelection,
                                          field: RangeRoleScopedShadowFieldProof,
                                          lighting: RangeRoleScopedShadowLightingProof,
                                          role: RangeRoleScopedShadowRoleProof) -> String {
        basePolicyIdentity(selection, fields: [field.profileID: field], lighting: lighting, role: role)
    }

    public static func policyIdentity(_ selection: RangeRoleScopedShadowSelection,
                                      fields: [String: RangeRoleScopedShadowFieldProof],
                                      lighting: RangeRoleScopedShadowLightingProof,
                                      role: RangeRoleScopedShadowRoleProof) -> String {
        let base = basePolicyIdentity(selection, fields: fields, lighting: lighting, role: role)
        let qualification = selection.sourceQualificationProof.map {
            "\($0.catalogResourceID):\($0.catalogSHA256):\($0.sourceQualification):\($0.expectedGraphFingerprint)"
        } ?? "missing"
        return "base=\(base)|qualification=\(qualification)"
    }

    public static func policyIdentity(_ selection: RangeRoleScopedShadowSelection,
                                      field: RangeRoleScopedShadowFieldProof,
                                      lighting: RangeRoleScopedShadowLightingProof,
                                      role: RangeRoleScopedShadowRoleProof) -> String {
        policyIdentity(selection, fields: [field.profileID: field], lighting: lighting, role: role)
    }
}

/// Optional source-lighting handoff for the portable renderer. Values stay in
/// authored linear units; RealityKit applies IBL intensity as 2^exponent.
public struct RangeBakedLightingContract: Codable, Equatable, Sendable {
    public let environmentResourceID: String
    /// Optional authored camera background. This remains independent from
    /// `environmentResourceID`, which is the IBL/illumination source.
    public let cameraSkyResourceID: String?
    public let rotationEulerRadians: Vector3D
    public let intensityExponent: Double
    public let exposure: Double
    public let sunDirectionRealityKit: Vector3D
    public let sunColorLinear: Vector3D
    public let sunIntensity: Double
    /// Full Source Sun angular diameter in degrees. The producer binds this
    /// value through `lightingFingerprint`; runtime derives a half-angle only
    /// for the conservative caster cone. Nil preserves the exact legacy
    /// lighting canonical bytes and cannot authorize disjoint cone casting.
    public let sunAngularDiameterDegrees: Double?
    /// Optional Apple6+ receiver/caster layer split for the forest ground
    /// shadow field. Nil preserves legacy single-sun manifests.
    public let twinSun: RangeBakedTwinSunLayerContract?
    /// Explicit opt-in source World illumination recipe. Nil preserves the
    /// legacy manifest route and never infers a branch from EXR pixels.
    public let sourceWorldIlluminationProgram: RangeBakedSourceWorldIlluminationProgram?
    /// Explicit opt-in source camera-background basis recipe. Nil preserves
    /// the legacy equirectangular skybox route and fingerprint bytes.
    public let sourceCameraSkyProgram: RangeBakedSourceCameraSkyProgram?

    public init(environmentResourceID: String,
                cameraSkyResourceID: String? = nil,
                rotationEulerRadians: Vector3D = .zero,
                intensityExponent: Double = 0,
                exposure: Double = 0,
                sunDirectionRealityKit: Vector3D = Vector3D(0, -1, 0),
                sunColorLinear: Vector3D = Vector3D(1, 1, 1),
                sunIntensity: Double = 0,
                twinSun: RangeBakedTwinSunLayerContract? = nil,
                sunAngularDiameterDegrees: Double? = nil,
                sourceWorldIlluminationProgram: RangeBakedSourceWorldIlluminationProgram? = nil,
                sourceCameraSkyProgram: RangeBakedSourceCameraSkyProgram? = nil) {
        self.environmentResourceID = environmentResourceID
        self.cameraSkyResourceID = cameraSkyResourceID
        self.rotationEulerRadians = rotationEulerRadians
        self.intensityExponent = intensityExponent
        self.exposure = exposure
        self.sunDirectionRealityKit = sunDirectionRealityKit
        self.sunColorLinear = sunColorLinear
        self.sunIntensity = sunIntensity
        self.sunAngularDiameterDegrees = sunAngularDiameterDegrees
        self.twinSun = twinSun
        self.sourceWorldIlluminationProgram = sourceWorldIlluminationProgram
        self.sourceCameraSkyProgram = sourceCameraSkyProgram
    }

    private enum CodingKeys: String, CodingKey {
        case environmentResourceID, cameraSkyResourceID, rotationEulerRadians, intensityExponent, exposure
        case sunDirectionRealityKit, sunColorLinear, sunIntensity, sunAngularDiameterDegrees
        case twinSun, sourceWorldIlluminationProgram, sourceCameraSkyProgram
        // Read-only migration aliases emitted by the pre-canonical Blender
        // handoff. New manifests always encode the canonical keys above.
        case resourceID, sourceRotationAndExposure
    }

    private struct LegacySourceRotationAndExposure: Decodable {
        let rotationEulerRadians: Vector3D?
        let rotationRadians: Vector3D?
        let exposure: Double?

        private enum CodingKeys: String, CodingKey { case rotationEulerRadians, rotationRadians, exposure }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            rotationEulerRadians = try c.decodeIfPresent(Vector3D.self, forKey: .rotationEulerRadians)
            rotationRadians = try c.decodeIfPresent(Vector3D.self, forKey: .rotationRadians)
            exposure = try c.decodeIfPresent(Double.self, forKey: .exposure)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let typedProgram = try c.decodeIfPresent(RangeBakedSourceWorldIlluminationProgram.self,
                                                   forKey: .sourceWorldIlluminationProgram)
        let typedCameraSkyProgram = try c.decodeIfPresent(RangeBakedSourceCameraSkyProgram.self,
                                                          forKey: .sourceCameraSkyProgram)
        let hasLegacyAliases = c.contains(.resourceID) || c.contains(.sourceRotationAndExposure)
        if (typedProgram != nil || typedCameraSkyProgram != nil) && hasLegacyAliases {
            throw DecodingError.dataCorruptedError(
                forKey: typedProgram != nil ? .sourceWorldIlluminationProgram : .sourceCameraSkyProgram,
                in: c,
                debugDescription: "typed source program cannot be combined with legacy lighting aliases")
        }
        if let resourceID = try c.decodeIfPresent(String.self, forKey: .environmentResourceID),
           let rotation = try c.decodeIfPresent(Vector3D.self, forKey: .rotationEulerRadians),
           let exponent = try c.decodeIfPresent(Double.self, forKey: .intensityExponent),
           let exposure = try c.decodeIfPresent(Double.self, forKey: .exposure) {
            self.init(environmentResourceID: resourceID,
                      cameraSkyResourceID: try c.decodeIfPresent(String.self, forKey: .cameraSkyResourceID),
                      rotationEulerRadians: rotation,
                      intensityExponent: exponent,
                      exposure: exposure,
                      sunDirectionRealityKit: try c.decodeIfPresent(Vector3D.self, forKey: .sunDirectionRealityKit) ?? Vector3D(0, -1, 0),
                      sunColorLinear: try c.decodeIfPresent(Vector3D.self, forKey: .sunColorLinear) ?? Vector3D(1, 1, 1),
                      sunIntensity: try c.decodeIfPresent(Double.self, forKey: .sunIntensity) ?? 0,
                      twinSun: try c.decodeIfPresent(RangeBakedTwinSunLayerContract.self, forKey: .twinSun),
                      sunAngularDiameterDegrees: try c.decodeIfPresent(Double.self, forKey: .sunAngularDiameterDegrees),
                      sourceWorldIlluminationProgram: typedProgram,
                      sourceCameraSkyProgram: typedCameraSkyProgram)
            return
        }

        if typedProgram != nil || typedCameraSkyProgram != nil {
            throw DecodingError.dataCorruptedError(
                forKey: typedProgram != nil ? .sourceWorldIlluminationProgram : .sourceCameraSkyProgram,
                in: c,
                debugDescription: "typed source program requires canonical lighting fields")
        }

        // The legacy producer used `resourceID` and a nested
        // `sourceRotationAndExposure` object. Require both authored rotation
        // and exposure when accepting that alias; silently inventing either
        // value would change the source lighting. The producer is migrating to
        // the canonical flat fields above.
        let resourceID = try c.decode(String.self, forKey: .resourceID)
        let legacy = try c.decode(LegacySourceRotationAndExposure.self, forKey: .sourceRotationAndExposure)
        guard let rotation = legacy.rotationEulerRadians ?? legacy.rotationRadians,
              let exposure = legacy.exposure else {
            throw DecodingError.dataCorruptedError(forKey: .sourceRotationAndExposure,
                                                    in: c,
                                                    debugDescription: "legacy lighting must author rotationEulerRadians/rotationRadians and exposure")
        }
        self.init(environmentResourceID: resourceID,
                  cameraSkyResourceID: nil,
                  rotationEulerRadians: rotation,
                  intensityExponent: 0,
                  exposure: exposure,
                  twinSun: try c.decodeIfPresent(RangeBakedTwinSunLayerContract.self, forKey: .twinSun),
                  sunAngularDiameterDegrees: try c.decodeIfPresent(Double.self, forKey: .sunAngularDiameterDegrees),
                  sourceWorldIlluminationProgram: nil,
                  sourceCameraSkyProgram: nil)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(environmentResourceID, forKey: .environmentResourceID)
        try c.encodeIfPresent(cameraSkyResourceID, forKey: .cameraSkyResourceID)
        try c.encode(rotationEulerRadians, forKey: .rotationEulerRadians)
        try c.encode(intensityExponent, forKey: .intensityExponent)
        try c.encode(exposure, forKey: .exposure)
        try c.encode(sunDirectionRealityKit, forKey: .sunDirectionRealityKit)
        try c.encode(sunColorLinear, forKey: .sunColorLinear)
        try c.encode(sunIntensity, forKey: .sunIntensity)
        try c.encodeIfPresent(sunAngularDiameterDegrees, forKey: .sunAngularDiameterDegrees)
        try c.encodeIfPresent(twinSun, forKey: .twinSun)
        try c.encodeIfPresent(sourceWorldIlluminationProgram, forKey: .sourceWorldIlluminationProgram)
        try c.encodeIfPresent(sourceCameraSkyProgram, forKey: .sourceCameraSkyProgram)
    }

    public func validateSourceWorldProgram(environmentResourceSHA256: String) throws {
        guard let program = sourceWorldIlluminationProgram else { return }
        guard environmentResourceID == program.environmentResourceID else {
            throw RangeSourceWorldIlluminationError.invalid("environment-id")
        }
        try program.validate(expectedEnvironmentResourceSHA256: environmentResourceSHA256)
    }

    public func validateSourceCameraSkyProgram(resource: RangeBakedResource) throws {
        guard let program = sourceCameraSkyProgram else { return }
        guard cameraSkyResourceID == resource.id,
              environmentResourceID != resource.id,
              resource.kind == .environment else {
            throw RangeSourceCameraSkyError.invalid(
                environmentResourceID == resource.id
                    ? "camera-sky-resource-alias"
                    : "camera-sky-resource")
        }
        try program.validate(expectedResourceID: resource.id,
                             expectedResourceSHA256: resource.sha256,
                             expectedResourceKind: resource.kind,
                             actualWidth: resource.width,
                             actualHeight: resource.height)
    }
}

public enum RangeBakedMaterialMode: String, Codable, Equatable, Sendable { case pbr, unlit }

public struct RangeBakedTextureCoordinateContract: Codable, Equatable, Sendable {
    public let uvIndex: Int
    public let uvName: String?
    public let scale: [Double]
    public let offset: [Double]
    public let rotationRadians: Double
    /// Source tangent frame used by the normal map. RealityKit samples the
    /// normal texture using uvIndex; this field records the source frame
    /// separately because image lookup UVs do not redefine imported tangents.
    public let tangentUVIndex: Int?

    public init(uvIndex: Int = 0, uvName: String? = nil, scale: [Double] = [1, 1], offset: [Double] = [0, 0], rotationRadians: Double = 0, tangentUVIndex: Int? = nil) {
        self.uvIndex = uvIndex
        self.uvName = uvName
        self.scale = scale
        self.offset = offset
        self.rotationRadians = rotationRadians
        self.tangentUVIndex = tangentUVIndex
    }

    public var isValid: Bool {
        uvIndex >= 0 && uvIndex <= 1 &&
        (tangentUVIndex == nil || (tangentUVIndex! >= 0 && tangentUVIndex! <= 1)) &&
        scale.count == 2 && offset.count == 2 &&
        scale.allSatisfy { $0.isFinite && $0 > 0 } &&
        offset.allSatisfy(\.isFinite) && rotationRadians.isFinite &&
        (uvName == nil || !uvName!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

/// Authenticated material-only SourceRandom invariant.  This contract lets a
/// fixed-fan consumer use its canonical captured base atlas when the Source
/// placement omitted ObjectInfo.Random, but it deliberately says nothing
/// about generated geometry, scale, yaw, normals, visibility, or lighting.
/// Those guards remain owned by the fixed-fan and source-hero admission path.
public struct RangeBakedSourceMaterialRandomInvariant: Codable, Equatable, Sendable {
    public let schema: String
    public let mode: String
    public let sourceMaterialName: String
    public let sourceBlendSHA256: String
    public let closureProofSHA256: String
    public let capturePrototypeID: String
    public let captureBankID: String
    public let captureReceiptSHA256: String
    public let captureSourceRandom: Double
    /// The exact qualified fixed-fan radiance atlas bank (including profile
    /// Q/P resources). Source PBR map IDs remain in RangeBakedMaterial and
    /// are intentionally a separate closure from this capture bank.
    public let captureAtlasResourceIDs: [String]
    /// Complete profile bank closure, including the card model and metadata
    /// resource.  The two atlas IDs above are retained for the historical
    /// wire; this typed closure prevents a partial self-declared atlas list
    /// from authenticating the invariant.
    public let captureBankResourceIDs: [String]?
    public let captureBankResourceSHA256ByID: [String: String]?
    public let captureBankProofSHA256: String?
    /// Digest of the complete effective consumed material binding.  The
    /// planner recomputes this over scalar/map/slot/UV fields and bound
    /// resource content before allowing the invariant to affect a card.
    public let materialClosureDigestSHA256: String?
    /// The material ID and digest from the independently pinned v20 closure
    /// reference.  This is distinct from the candidate's recomputed digest:
    /// changing a material and changing both self-declared fields together
    /// must remain fail-closed.
    public let qualifiedMaterialID: String?
    public let qualifiedMaterialClosureDigestSHA256: String?
    public let materialClosureReferenceSHA256: String?

    public init(schema: String = "pass29.source-material-random-invariant.v1",
                mode: String = "source-material-random-invariant-v1",
                sourceMaterialName: String,
                sourceBlendSHA256: String,
                closureProofSHA256: String,
                capturePrototypeID: String,
                captureBankID: String,
                captureReceiptSHA256: String,
                captureSourceRandom: Double,
                captureAtlasResourceIDs: [String],
                captureBankResourceIDs: [String]? = nil,
                captureBankResourceSHA256ByID: [String: String]? = nil,
                captureBankProofSHA256: String? = nil,
                materialClosureDigestSHA256: String? = nil,
                qualifiedMaterialID: String? = nil,
                qualifiedMaterialClosureDigestSHA256: String? = nil,
                materialClosureReferenceSHA256: String? = nil) {
        self.schema = schema
        self.mode = mode
        self.sourceMaterialName = sourceMaterialName
        self.sourceBlendSHA256 = sourceBlendSHA256
        self.closureProofSHA256 = closureProofSHA256
        self.capturePrototypeID = capturePrototypeID
        self.captureBankID = captureBankID
        self.captureReceiptSHA256 = captureReceiptSHA256
        self.captureSourceRandom = captureSourceRandom
        self.captureAtlasResourceIDs = captureAtlasResourceIDs
        self.captureBankResourceIDs = captureBankResourceIDs
        self.captureBankResourceSHA256ByID = captureBankResourceSHA256ByID
        self.captureBankProofSHA256 = captureBankProofSHA256
        self.materialClosureDigestSHA256 = materialClosureDigestSHA256
        self.qualifiedMaterialID = qualifiedMaterialID
        self.qualifiedMaterialClosureDigestSHA256 = qualifiedMaterialClosureDigestSHA256
        self.materialClosureReferenceSHA256 = materialClosureReferenceSHA256
    }

    /// Structural decoding contract for an optional proof.  Schema and mode
    /// are semantic qualification inputs, so an unknown but well-shaped
    /// record must reach the SourceHero fallback instead of making the whole
    /// package unloadable.
    public var isWireWellFormed: Bool {
        !sourceMaterialName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !capturePrototypeID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !captureBankID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        sourceBlendSHA256.count == 64 && sourceBlendSHA256.allSatisfy(\.isHexDigit) &&
        closureProofSHA256.count == 64 && closureProofSHA256.allSatisfy(\.isHexDigit) &&
        captureReceiptSHA256.count == 64 && captureReceiptSHA256.allSatisfy(\.isHexDigit) &&
        captureSourceRandom.isFinite && (0...1).contains(captureSourceRandom) &&
        !captureAtlasResourceIDs.isEmpty &&
        Set(captureAtlasResourceIDs).count == captureAtlasResourceIDs.count &&
        captureAtlasResourceIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        && (captureBankResourceIDs.map { !$0.isEmpty && Set($0).count == $0.count && $0.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } } ?? true)
        && (captureBankResourceSHA256ByID.map { values in
            !values.isEmpty && Set(values.keys) == Set(captureBankResourceIDs ?? []) && values.count == (captureBankResourceIDs?.count ?? 0) &&
            values.values.allSatisfy { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }
        } ?? true)
        && (captureBankProofSHA256.map { $0.count == 64 && $0.allSatisfy(\.isHexDigit) } ?? true)
        && (materialClosureDigestSHA256.map { $0.count == 64 && $0.allSatisfy(\.isHexDigit) } ?? true)
        && (qualifiedMaterialID.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? true)
        && (qualifiedMaterialClosureDigestSHA256.map { $0.count == 64 && $0.allSatisfy(\.isHexDigit) } ?? true)
        && (materialClosureReferenceSHA256.map { $0.count == 64 && $0.allSatisfy(\.isHexDigit) } ?? true)
    }

    public var isValid: Bool {
        isWireWellFormed &&
        schema == "pass29.source-material-random-invariant.v1" &&
        mode == "source-material-random-invariant-v1"
    }

    /// Independent admission identity for the only material-only invariant
    /// currently qualified by the Native29 evidence bank. The manifest's
    /// self-declared family, receipt, and bank strings are not sufficient.
    public var isAuthenticated: Bool {
        guard isValid,
              sourceBlendSHA256.caseInsensitiveCompare(RangeBakedSourceMaterialRandomAuthority.sourceBlendSHA256) == .orderedSame,
              closureProofSHA256.caseInsensitiveCompare("a1c0611c65c4db1db61c84fb7a7aebe8ecf6718943dd5c0c92b6ceba8cb02eba") == .orderedSame,
              captureSourceRandom == 0.5,
              let bankIDs = captureBankResourceIDs,
              let bankHashes = captureBankResourceSHA256ByID,
              let bankProof = captureBankProofSHA256,
              materialClosureDigestSHA256 != nil,
              let qualifiedMaterialID,
              let qualifiedMaterialDigest = qualifiedMaterialClosureDigestSHA256,
              materialClosureReferenceSHA256?.caseInsensitiveCompare("d42e69f2b71c9033272e2442a26e19996afa9e534c90751969682b23ba5f8b4b") == .orderedSame,
              let expected = RangeBakedSourceMaterialRandomAuthority.records[sourceMaterialName] else { return false }
        return sourceMaterialName == expected.family &&
            capturePrototypeID == expected.prototypeID &&
            captureBankID == expected.captureBankID &&
            captureReceiptSHA256.caseInsensitiveCompare(expected.captureReceiptSHA256) == .orderedSame &&
            Set(captureAtlasResourceIDs) == expected.captureAtlasResourceIDs &&
            Set(bankIDs) == Set(expected.bankResourceSHA256ByID.keys) &&
            bankHashes.count == expected.bankResourceSHA256ByID.count &&
            bankHashes.allSatisfy { key, value in expected.bankResourceSHA256ByID[key]?.caseInsensitiveCompare(value) == .orderedSame } &&
            bankProof.caseInsensitiveCompare(expected.bankReplayProofSHA256) == .orderedSame &&
            qualifiedMaterialID.hasPrefix("mat-\(sourceMaterialName.replacingOccurrences(of: "_", with: "-"))-") &&
            expected.profiles.values.compactMap { $0.materialClosureDigestSHA256ByID[qualifiedMaterialID] }.first?.caseInsensitiveCompare(qualifiedMaterialDigest) == .orderedSame
    }

    public var identity: String {
        let atlas = RangeCanonicalWire.utf8Sorted(captureAtlasResourceIDs).joined(separator: ",")
        let randomBits = RangeCanonicalWire.lowercaseHex16(captureSourceRandom.bitPattern)
        // Keep the historical identity byte-for-byte for records that do not
        // carry the optional invariant proof.  Authenticated records append
        // the complete bank and consumed-material digests so revoking either
        // proof changes every selected-card/cache identity that uses it.
        let bankProof = captureBankProofSHA256.map { "|bankProof=\($0.lowercased())" } ?? ""
        let materialClosure = materialClosureDigestSHA256.map { "|materialClosure=\($0.lowercased())" } ?? ""
        let bank = captureBankResourceIDs.map { "|bank=\(RangeCanonicalWire.utf8Sorted($0).joined(separator: ","))" } ?? ""
        let qualifiedMaterial = qualifiedMaterialID.map { "|qualifiedMaterial=\($0):\(qualifiedMaterialClosureDigestSHA256?.lowercased() ?? "")" } ?? ""
        let closureReference = materialClosureReferenceSHA256.map { "|closureReference=\($0.lowercased())" } ?? ""
        return "\(schema)|\(mode)|\(sourceMaterialName)|\(sourceBlendSHA256.lowercased())|\(closureProofSHA256.lowercased())|\(capturePrototypeID)|\(captureBankID)|\(captureReceiptSHA256.lowercased())|randomBits=\(randomBits)|\(atlas)\(bankProof)\(materialClosure)\(qualifiedMaterial)\(closureReference)\(bank)"
    }
}

public struct RangeBakedMaterial: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let mode: RangeBakedMaterialMode
    public let mapResourceIDs: [String: String]
    public let scalarParameters: [String: Double]
    public let opacityMode: String?
    /// Preserves the source material's verified face-culling contract.  A
    /// missing value keeps the historical RealityKit default for legacy
    /// records; true means the source explicitly rendered both faces.
    public let doubleSided: Bool?
    /// Per-image source UV lookup and transform. Missing entries preserve the
    /// historical primary UV identity contract.
    public let textureCoordinates: [String: RangeBakedTextureCoordinateContract]?
    /// Optional typed runtime recipe. Nil preserves legacy material loading;
    /// a non-nil value selects a source-qualified shader contract validated
    /// before material construction.
    public let shaderRecipeID: String?
    /// Immutable source contract identity paired with shaderRecipeID.
    public let shaderContractID: String?
    public let slotBindings: [String: String]
    public let shaderProvenance: String?
    /// Compact source-role identity for materials whose producer retained a
    /// complete source socket graph. The graph itself remains offline evidence;
    /// this pin prevents an ID-only material record from selecting that route.
    public let sourceRoleContract: RangeBakedSourceRoleContract?
    public let grassField: RangeBakedGrassMaterialBinding?
    public let floorField: RangeBakedFloorMaterialBinding?
    public let floorLive: RangeBakedLiveFloorMaterialBinding?
    /// A proof-bound material-only SourceRandom fallback. Nil preserves all
    /// historical material bytes and the existing sourceRandom requirements.
    public let sourceMaterialRandomInvariant: RangeBakedSourceMaterialRandomInvariant?
    /// Source-authenticated object-local Generated image sampling. Nil keeps
    /// legacy material identity bytes unchanged; the typed value selects the
    /// narrow source-generated PBR runtime branch for affected assets.
    public let sourceCoordinateContract: String?
    public let sourceImageGrade: RangeSourceImageGradeBinding?
    /// Source-authenticated constant PBR plus Generated Noise/Bump closure.
    /// Native normal transport remains a separate capability gate.
    public let sourceGeneratedConstantBump: RangeSourceGeneratedConstantBumpBinding?
    public let sourceNormalMap: RangeSourceNormalMapBinding?
    public let sourceBunker: RangeSourceBunkerBinding?
    public let sourceFloor: RangeSourceFloorBinding?
    public let sourceRampWeight: RangeSourceRampWeightBinding?
    public let mulchLinearDiagnostic: RangeMulchLinearDiagnosticBinding?
    public let sourceFourImagePBR: RangeSourceFourImagePBRBinding?

    public init(id: String, mode: RangeBakedMaterialMode, mapResourceIDs: [String: String] = [:], scalarParameters: [String: Double] = [:], opacityMode: String? = nil, doubleSided: Bool? = nil, textureCoordinates: [String: RangeBakedTextureCoordinateContract]? = nil, shaderRecipeID: String? = nil, shaderContractID: String? = nil, slotBindings: [String: String] = [:], shaderProvenance: String? = nil, sourceRoleContract: RangeBakedSourceRoleContract? = nil, grassField: RangeBakedGrassMaterialBinding? = nil, floorField: RangeBakedFloorMaterialBinding? = nil, floorLive: RangeBakedLiveFloorMaterialBinding? = nil, sourceMaterialRandomInvariant: RangeBakedSourceMaterialRandomInvariant? = nil, sourceCoordinateContract: String? = nil, sourceImageGrade: RangeSourceImageGradeBinding? = nil, sourceGeneratedConstantBump: RangeSourceGeneratedConstantBumpBinding? = nil, sourceNormalMap: RangeSourceNormalMapBinding? = nil, sourceFourImagePBR: RangeSourceFourImagePBRBinding? = nil, mulchLinearDiagnostic: RangeMulchLinearDiagnosticBinding? = nil, sourceBunker: RangeSourceBunkerBinding? = nil, sourceRampWeight: RangeSourceRampWeightBinding? = nil, sourceFloor: RangeSourceFloorBinding? = nil) {
        self.id=id; self.mode=mode; self.mapResourceIDs=mapResourceIDs; self.scalarParameters=scalarParameters; self.opacityMode=opacityMode; self.doubleSided=doubleSided; self.textureCoordinates=textureCoordinates; self.shaderRecipeID=shaderRecipeID; self.shaderContractID=shaderContractID; self.slotBindings=slotBindings; self.shaderProvenance=shaderProvenance; self.sourceRoleContract=sourceRoleContract; self.grassField=grassField; self.floorField=floorField; self.floorLive=floorLive; self.sourceMaterialRandomInvariant=sourceMaterialRandomInvariant; self.sourceCoordinateContract=sourceCoordinateContract; self.sourceImageGrade=sourceImageGrade; self.sourceGeneratedConstantBump=sourceGeneratedConstantBump; self.sourceNormalMap=sourceNormalMap; self.sourceFourImagePBR=sourceFourImagePBR; self.mulchLinearDiagnostic=mulchLinearDiagnostic; self.sourceBunker=sourceBunker; self.sourceRampWeight=sourceRampWeight; self.sourceFloor=sourceFloor
    }

}

/// A coordinate contract resolved against the material's actual image map.
/// Attribute-backed contracts are kept separate so callers cannot accidentally
/// turn a vertex payload into an image transform.
public struct RangeMaterialImageCoordinateBinding: Equatable, Sendable {
    public let mapKey: String
    public let resourceID: String
    public let contract: RangeBakedTextureCoordinateContract

    public init(mapKey: String,
                resourceID: String,
                contract: RangeBakedTextureCoordinateContract) {
        self.mapKey = mapKey
        self.resourceID = resourceID
        self.contract = contract
    }
}

/// A typed geometry/attribute coordinate contract.  The current supported
/// attribute consumer is the coastal surf shader's `surfMask` in UV1.y.
public struct RangeMaterialAttributeCoordinateBinding: Equatable, Sendable {
    public let key: String
    public let contract: RangeBakedTextureCoordinateContract

    public init(key: String, contract: RangeBakedTextureCoordinateContract) {
        self.key = key
        self.contract = contract
    }
}

public struct RangeMaterialCoordinateBindings: Equatable, Sendable {
    public let imageBindings: [RangeMaterialImageCoordinateBinding]
    public let attributeBindings: [RangeMaterialAttributeCoordinateBinding]

    public init(imageBindings: [RangeMaterialImageCoordinateBinding] = [],
                attributeBindings: [RangeMaterialAttributeCoordinateBinding] = []) {
        self.imageBindings = imageBindings
        self.attributeBindings = attributeBindings
    }

    public var hasCoastalSurfMask: Bool {
        attributeBindings.contains { $0.key == RangeMaterialCoordinateResolver.surfMaskKey }
    }
}

public enum RangeMaterialCoordinateBindingError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidContract(String)
    case unboundImageCoordinate(String)
    case unsupportedAttributeCoordinate(String)
    case surfMaskRequiresEmptyImageMaps
    case surfMaskConsumerMismatch
    case surfMaskModelProofMismatch
    case surfMaskTransformMismatch

    public var description: String {
        switch self {
        case .invalidContract(let key): return "invalid-contract:\(key)"
        case .unboundImageCoordinate(let key): return "unbound-image-coordinate:\(key)"
        case .unsupportedAttributeCoordinate(let key): return "unsupported-attribute-coordinate:\(key)"
        case .surfMaskRequiresEmptyImageMaps: return "surf-mask-requires-empty-image-maps"
        case .surfMaskConsumerMismatch: return "surf-mask-consumer-mismatch"
        case .surfMaskModelProofMismatch: return "surf-mask-model-proof-mismatch"
        case .surfMaskTransformMismatch: return "surf-mask-transform-mismatch"
        }
    }
}

/// Classifies material coordinate metadata before RealityKit material
/// construction. Image contracts must name an actual material map. The only
/// geometry-only contract admitted here is the already typed coastal surf
/// `surfMask` producer/consumer pair; all other unbound keys fail closed.
public enum RangeMaterialCoordinateResolver {
    public static let surfMaskKey = "surfMask"
    public static let surfMaskUVName = "UV1"
    public static let surfMaskAttributeContract = "surf-mask-uv1-y-v1"

    public static func resolve(material: RangeBakedMaterial,
                               modelResource: RangeBakedResource) throws -> RangeMaterialCoordinateBindings {
        // `surfMask` is a vertex attribute, never an image socket. Reject an
        // image binding even when no coordinate metadata was supplied.
        guard material.mapResourceIDs[surfMaskKey] == nil else {
            throw RangeMaterialCoordinateBindingError.surfMaskRequiresEmptyImageMaps
        }

        let contracts = material.textureCoordinates ?? [:]
        var imageBindings: [RangeMaterialImageCoordinateBinding] = []
        var attributeBindings: [RangeMaterialAttributeCoordinateBinding] = []

        for key in contracts.keys.sorted() {
            guard let contract = contracts[key], contract.isValid else {
                throw RangeMaterialCoordinateBindingError.invalidContract(key)
            }

            if key == surfMaskKey {
                guard material.mapResourceIDs.isEmpty else {
                    throw RangeMaterialCoordinateBindingError.surfMaskRequiresEmptyImageMaps
                }
                guard material.shaderRecipeID == RangeBakedTreeLeafRecipe.coastalSurfV1,
                      material.shaderContractID == RangeBakedTreeLeafRecipe.coastalSurfContractV1,
                      material.mode == .pbr,
                      material.opacityMode == "masked" else {
                    throw RangeMaterialCoordinateBindingError.surfMaskConsumerMismatch
                }
                guard RangeExplicitUV1CarrierPolicy.accepts(
                    resourceKind: modelResource.kind,
                    uvNames: modelResource.uvNames,
                    attributeContract: modelResource.attributeContract,
                    materialContracts: [RangeExplicitUV1MaterialContract(
                        shaderRecipeID: material.shaderRecipeID,
                        shaderContractID: material.shaderContractID)]) else {
                    throw RangeMaterialCoordinateBindingError.surfMaskModelProofMismatch
                }
                guard contract.uvIndex == 1,
                      contract.uvName == surfMaskUVName else {
                    throw RangeMaterialCoordinateBindingError.surfMaskModelProofMismatch
                }
                // The shader consumes UV1.y directly. A non-identity image
                // transform cannot be represented by that typed consumer.
                guard contract.scale == [1, 1],
                      contract.offset == [0, 0],
                      contract.rotationRadians == 0 else {
                    throw RangeMaterialCoordinateBindingError.surfMaskTransformMismatch
                }
                attributeBindings.append(RangeMaterialAttributeCoordinateBinding(
                    key: key, contract: contract))
            } else {
                guard let resourceID = material.mapResourceIDs[key], !resourceID.isEmpty else {
                    throw RangeMaterialCoordinateBindingError.unboundImageCoordinate(key)
                }
                imageBindings.append(RangeMaterialImageCoordinateBinding(
                    mapKey: key, resourceID: resourceID, contract: contract))
            }
        }

        return RangeMaterialCoordinateBindings(imageBindings: imageBindings,
                                               attributeBindings: attributeBindings)
    }
}

public extension RangeBakedMaterial {
    /// Stable digest over the fields that change the consumed nested-foliage
    /// response. Resource content hashes are included so an ID alias or stale
    /// file cannot satisfy a source-material closure by name alone.
    func sourceMaterialClosureDigest(resourcesByID: [String: RangeBakedResource]) -> String {
        func bits(_ value: Double) -> String { RangeCanonicalWire.lowercaseHex16(value.bitPattern) }
        var parts = [id, mode.rawValue, opacityMode ?? "nil", doubleSided.map { String($0) } ?? "nil", shaderRecipeID ?? "nil", shaderContractID ?? "nil", shaderProvenance ?? "nil"]
        // The optional Source Generated coordinate contract is a new typed
        // identity component.  Preserve the exact legacy digest bytes when
        // it is absent; old records must not gain a literal `nil` suffix.
        if let sourceCoordinateContract {
            parts.append("sourceCoordinateContract=\(sourceCoordinateContract)")
        }
        if sourceImageGrade != nil {
            // Invalid present contracts cannot collide with an admitted digest.
            let bytes = try? RangeSourceImageGradeCanonical.bytes(binding: sourceImageGrade, mapResourceIDs: mapResourceIDs, resourcesByID: resourcesByID)
            parts.append("sourceImageGrade=\(bytes.map(RangeCanonicalWire.sha256Hex) ?? "invalid")")
        }
        if let sourceGeneratedConstantBump {
            let bytes = try? RangeSourceGeneratedConstantBumpCanonical.bytes(sourceGeneratedConstantBump)
            let digest = bytes.map(RangeCanonicalWire.sha256Hex) ?? "invalid"
            parts.append("sourceGeneratedConstantBump=" + digest)
        }
        if sourceNormalMap != nil {
            let bytes = try? RangeSourceNormalMapCanonical.bytes(binding: sourceNormalMap, mapResourceIDs: mapResourceIDs, resourcesByID: resourcesByID)
            parts.append("sourceNormalMap=\(bytes.map(RangeCanonicalWire.sha256Hex) ?? "invalid")")
        }
        if mulchLinearDiagnostic != nil {
            let bytes = try? RangeMulchLinearDiagnosticCanonical.bytes(binding: mulchLinearDiagnostic, mapResourceIDs: mapResourceIDs, resourcesByID: resourcesByID)
            parts.append("mulchLinearDiagnostic=\(bytes.map(RangeCanonicalWire.sha256Hex) ?? "invalid")")
        }
        if let sourceFloor {
            let bytes = try? RangeSourceFloorContract.canonicalBytes(sourceFloor)
            parts.append("sourceFloor=\(bytes.map(RangeCanonicalWire.sha256Hex) ?? "invalid")")
        }
        if sourceRampWeight != nil {
            let bytes = try? RangeSourceRampWeightCanonical.bytes(binding: sourceRampWeight, mapResourceIDs: mapResourceIDs, resourcesByID: resourcesByID)
            parts.append("sourceRampWeight=\(bytes.map(RangeCanonicalWire.sha256Hex) ?? "invalid")")
        }
        if sourceBunker != nil {
            let bytes = try? RangeSourceBunkerCanonical.bytes(binding: sourceBunker, mapResourceIDs: mapResourceIDs, resourcesByID: resourcesByID)
            parts.append("sourceBunker=\(bytes.map(RangeCanonicalWire.sha256Hex) ?? "invalid")")
        }
        if sourceFourImagePBR != nil {
            let bytes = try? RangeSourceFourImagePBRCanonical.bytes(binding: sourceFourImagePBR, mapResourceIDs: mapResourceIDs, resourcesByID: resourcesByID)
            parts.append("sourceFourImagePBR=\(bytes.map(RangeCanonicalWire.sha256Hex) ?? "invalid")")
        }
        for (key, resourceID) in mapResourceIDs.sorted(by: { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }) {
            parts.append("map=\(key):\(resourceID):\(resourcesByID[resourceID]?.sha256.lowercased() ?? "missing")")
            if let resource = resourcesByID[resourceID], resource.sourceRampWeightMips != nil {
                let key = try? RangeSourceRampWeightContract.contentKey(for:resource)
                parts.append("sourceRampWeightMips=\(key?.canonicalDigest ?? "invalid")")
            }
            if let resource = resourcesByID[resourceID], resource.suppliedTextureMips != nil {
                let key = try? RangeSuppliedTextureContract.contentKey(for: resource)
                parts.append("suppliedTextureMips=\(key?.canonicalDigest ?? "invalid")")
            }
            if let resource = resourcesByID[resourceID], resource.textureDecode != nil {
                // Explicit import policy carries the complete shared content key.
                let key = try? RangeTextureDecodeContract.contentKey(for: resource)
                parts.append("textureDecode=\(key.map { "\($0.semantic):\($0.decodeSemantic):\($0.pixelFormat):\($0.width):\($0.height):\($0.mipLevels):\($0.channels):\($0.usage):\($0.decodeOptions)" } ?? "invalid")")
            }
        }
        for (key, value) in scalarParameters.sorted(by: { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }) {
            parts.append("scalar=\(key):\(bits(value))")
        }
        for (key, value) in slotBindings.sorted(by: { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }) {
            parts.append("slot=\(key):\(value)")
        }
        if let textureCoordinates {
            for (key, value) in textureCoordinates.sorted(by: { RangeCanonicalWire.utf8OrdinalLess($0.key, $1.key) }) {
                parts.append("uv=\(key):\(value.uvIndex):\(value.uvName ?? "nil"):\(value.scale.map(bits).joined(separator: ",")):\(value.offset.map(bits).joined(separator: ",")):\(bits(value.rotationRadians)):\(value.tangentUVIndex.map { String($0) } ?? "nil")")
            }
        }
        return SHA256.hash(data: Data(parts.joined(separator: "|").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The material-only SourceRandom proof is bound to the actual consumed
    /// family slot.  A proof copied from shrub_02 onto shrub_04 (or the
    /// reverse) must decline card admission even when the candidate replaces
    /// the self-declared material ID and digest with the target material's
    /// values.  The independent manifest qualifier carries the same slot
    /// relation; keeping it here makes planner and scene admission use the
    /// same rule.
    func isQualifiedForSourceMaterialRandomInvariant(_ invariant: RangeBakedSourceMaterialRandomInvariant) -> Bool {
        guard invariant.isAuthenticated,
              invariant.qualifiedMaterialID == id else { return false }
        let expectedBaseMaterialID: String
        switch invariant.sourceMaterialName {
        case "shrub_02": expectedBaseMaterialID = "mat-shrub-02-0188"
        case "shrub_04": expectedBaseMaterialID = "mat-shrub-04-0189"
        default: return false
        }
        return slotBindings[invariant.sourceMaterialName] == expectedBaseMaterialID
    }
}

/// Deterministic aggregate over the live material bindings consumed by a
/// typed receiver group. Each material's closure includes scalar values,
/// slot/UV contracts and the content SHA of every mapped resource, so a
/// resource or scalar mutation cannot retain an old group assertion.
public func rangeLiveMaterialContractFingerprint(materials: [RangeBakedMaterial],
                                                  materialIDs: [String],
                                                  resourcesByID: [String: RangeBakedResource]) -> String? {
    let byID = Dictionary(uniqueKeysWithValues: materials.map { ($0.id, $0) })
    let ordered = RangeCanonicalWire.utf8Sorted(materialIDs)
    // An empty material closure is legitimate for authored opaque geometry
    // whose mesh/resource contract is authoritative on its own. Its digest
    // is SHA256(empty), matching the producer wire; this does not establish
    // opacity or permit omission of geometry/resource validation.
    guard Set(ordered).count == ordered.count,
          ordered.allSatisfy({ byID[$0] != nil }) else { return nil }
    let rows = ordered.compactMap { id -> String? in
        guard let material = byID[id] else { return nil }
        return "\(id):\(material.sourceMaterialClosureDigest(resourcesByID: resourcesByID))"
    }
    guard rows.count == ordered.count else { return nil }
    return SHA256.hash(data: Data(rows.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
}

/// The effective field decision carried by one render/residency token.
///
/// This is intentionally a support-level value. The app owns the sidecar
/// profile record, while the planner, lease and material constructor all need
/// the same immutable decision without depending on an app-only type. A
/// qualified receiver with an enabled profile consumes exactly the selected
/// packed handle; a disabled receiver consumes no forest handle at all.
public struct RangeEffectiveForestShadowMaterialPolicy: Equatable, Hashable, Sendable {
    public let enabled: Bool
    public let profileID: String?
    public let selectedPackedResourceID: String?
    public let qualifiedMaterialIDs: Set<String>

    public init(enabled: Bool,
                profileID: String? = nil,
                selectedPackedResourceID: String? = nil,
                qualifiedMaterialIDs: Set<String> = []) {
        self.enabled = enabled
        self.profileID = profileID
        self.selectedPackedResourceID = selectedPackedResourceID
        self.qualifiedMaterialIDs = qualifiedMaterialIDs
    }

    public func qualifies(materialID: String) -> Bool {
        qualifiedMaterialIDs.contains(materialID)
    }

    public var identity: String {
        let materialIDs = RangeCanonicalWire.utf8Sorted(Array(qualifiedMaterialIDs)).joined(separator: ",")
        return "enabled=\(enabled)|profile=\(profileID ?? "none")|packed=\(selectedPackedResourceID ?? "none")|materials=\(materialIDs)"
    }
}

private func rangeStaticForestShadowResourceIDs(for material: RangeBakedMaterial) -> Set<String> {
    var ids = Set<String>()
    func add(_ field: String?, _ mask: String?, _ packed: String?) {
        if let packed {
            ids.insert(packed)
        } else {
            if let field { ids.insert(field) }
            if let mask { ids.insert(mask) }
        }
    }
    if let floor = material.floorField {
        add(floor.forestShadowFieldResourceID,
            floor.forestShadowMaskResourceID,
            floor.forestShadowPackedResourceID)
    }
    if let live = material.floorLive {
        add(live.forestShadowFieldResourceID,
            live.forestShadowMaskResourceID,
            live.forestShadowPackedResourceID)
    }
    // Preserve only the legacy aliases used by the authenticated floor
    // constructor. A reserved spelling on an unrelated material is not a
    // receiver contract. Live floor aliases are limited to the typed turf
    // recipe because bunker/other live floor constructors do not consume the
    // forest field lanes.
    if rangeUsesLegacyForestAliasContract(material) {
        for key in rangeLegacyForestShadowAliasKeys {
            if let resourceID = material.mapResourceIDs[key], !resourceID.isEmpty {
                ids.insert(resourceID)
            }
        }
    }
    return ids
}

private let rangeLegacyForestShadowAliasKeys: Set<String> = [
    "forestShadowField", "forestShadowFieldResourceID",
    "forestShadowMask", "forestShadowMaskResourceID",
    "forestShadowPacked", "forestShadowPackedResourceID"
]

private func rangeUsesLegacyForestAliasContract(_ material: RangeBakedMaterial) -> Bool {
    if material.floorField != nil { return true }
    guard let live = material.floorLive else { return false }
    return live.program["familyKind"]?.lowercased() == "turf"
}

/// Includes every authored alias for replacement bookkeeping. A manifest may
/// retain a packed Q handle alongside its legacy field/mask provenance; the
/// constructor consumes the packed handle, but an explicit P/disabled policy
/// must still evict all stale Q aliases from a map/dependency closure.
public func rangeAuthoredForestShadowResourceIDs(for material: RangeBakedMaterial) -> Set<String> {
    var ids = Set<String>()
    func add(_ field: String?, _ mask: String?, _ packed: String?) {
        if let field { ids.insert(field) }
        if let mask { ids.insert(mask) }
        if let packed { ids.insert(packed) }
    }
    if let floor = material.floorField {
        add(floor.forestShadowFieldResourceID,
            floor.forestShadowMaskResourceID,
            floor.forestShadowPackedResourceID)
    }
    if let live = material.floorLive {
        add(live.forestShadowFieldResourceID,
            live.forestShadowMaskResourceID,
            live.forestShadowPackedResourceID)
    }
    // Older sealed Native29 rows kept the optional forest handle in the
    // material map table for provenance while leaving the typed floor binding
    // nil until the runtime overlay is selected. Treat those named aliases as
    // authored forest resources only under the same constructor contract used
    // above.
    if rangeUsesLegacyForestAliasContract(material) {
        for key in rangeLegacyForestShadowAliasKeys {
            if let resourceID = material.mapResourceIDs[key], !resourceID.isEmpty {
                ids.insert(resourceID)
            }
        }
    }
    return ids
}

private func rangeMaterialIsForestShadowReceiver(_ material: RangeBakedMaterial) -> Bool {
    !rangeStaticForestShadowResourceIDs(for: material).isEmpty ||
        material.floorField != nil ||
        material.floorLive != nil
}

/// Returns the exact forest handles consumed by the selected material policy.
/// The packed profile handle replaces authored aliases only for qualified
/// receivers. Disabled receivers remove every forest alias, while unrelated
/// materials retain their source inputs.
public func rangeForestShadowResourceIDs(
    for material: RangeBakedMaterial,
    policy: RangeEffectiveForestShadowMaterialPolicy? = nil
) -> Set<String> {
    let authored = rangeStaticForestShadowResourceIDs(for: material)
    guard let policy else { return authored }
    if !rangeMaterialIsForestShadowReceiver(material) { return [] }
    if !policy.enabled { return [] }
    if policy.qualifies(materialID: material.id),
       let selected = policy.selectedPackedResourceID,
       !selected.isEmpty {
        return [selected]
    }
    return authored
}

/// Resource closure consumed by the portable material implementations.
/// Producers may retain source maps in mapResourceIDs for provenance, but
/// the selected floor shader consumes the live micro/height lanes instead of
/// the imported base image. The optional effective policy is shared by
/// residency planning and loader variant construction.
public func rangeConsumedResourceIDs(
    for material: RangeBakedMaterial,
    forestShadowPolicy: RangeEffectiveForestShadowMaterialPolicy? = nil
) -> Set<String> {
    var ids = Set(material.mapResourceIDs.values)
    // A validated fixed-fan shared shelf is one physical texture carrying two
    // logical endpoint records.  Keep metadata and the logical endpoint
    // identity in the manifest, but lease the physical payload in the active
    // closure instead of also leasing the legacy two-shelf atlas.  Invalid or
    // absent shared records continue through the historical full-atlas path.
    if material.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1,
       material.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1,
       material.scalarParameters["fixedFan.sharedPhysicalShelfEnabled"].map({ $0.isFinite && $0 > 0.5 }) == true,
       let physicalID = material.mapResourceIDs["fixedFanSharedPhysicalShelfResourceID"],
       !physicalID.isEmpty {
        if let logicalID = material.mapResourceIDs["fixedFanAtlasResourceID"] {
            ids.remove(logicalID)
        }
        ids.insert(physicalID)
    }
    let authoredForestIDs = rangeAuthoredForestShadowResourceIDs(for: material)
    let effectiveForestIDs = rangeForestShadowResourceIDs(for: material, policy: forestShadowPolicy)
    if forestShadowPolicy != nil {
        // Remove only forest-role map entries. If the same bytes are also
        // consumed by an active non-forest role, keep that ID in the closure;
        // a policy transaction must not discard a resource still required by
        // the selected material constructor.
        let activeNonForestMapIDs = material.mapResourceIDs.compactMap { key, resourceID in
            rangeLegacyForestShadowAliasKeys.contains(key) ? nil : resourceID
        }
        ids.subtract(authoredForestIDs)
        ids.formUnion(activeNonForestMapIDs)
        ids.formUnion(effectiveForestIDs)
    }
    if let grass = material.grassField {
        ids.insert(grass.fieldResourceID)
    }
    if let floor = material.floorField {
        for key in ["baseColor", "baseColorResourceID", "base_color", "base_color_resource_id"] {
            if let baseColor = material.mapResourceIDs[key] { ids.remove(baseColor) }
        }
        // The compact compatibility texture replaces the two legacy macro
        // lanes only when it is actually present and the forest overlay is
        // absent.  A field-enabled Grass_Tee consumer still binds the live
        // world-palette/mowing lanes in RangeFloorMaterialRuntime even when a
        // compatibility trailer is declared, so its residency closure must
        // retain those resources. Dropping them here makes the planner load
        // set disagree with the field-enabled material constructor.
        let fieldEnabled = !effectiveForestIDs.isEmpty
        if floor.compatibilityTextureResourceID != nil && !fieldEnabled {
            ids.remove(floor.macroWorldPaletteResourceID)
            ids.remove(floor.macroMowingToneResourceID)
        } else {
            ids.insert(floor.macroWorldPaletteResourceID)
            ids.insert(floor.macroMowingToneResourceID)
        }
        ids.insert(floor.microColorResourceID)
        ids.insert(floor.microAOResourceID)
        ids.insert(floor.heightResourceID)
        if let compatibility = floor.compatibilityTextureResourceID {
            ids.insert(compatibility)
        }
    }
    if let live = material.floorLive {
        ids.formUnion(live.imageResourceIDs.values)
    }
    if material.floorField != nil || material.floorLive != nil {
        ids.formUnion(effectiveForestIDs)
    }
    return ids
}

/// Typed source-qualified material recipes. Legacy records leave
/// `shaderRecipeID` nil and continue through the ordinary loader path.
public enum RangeBakedTreeLeafRecipe {
    public static let liveColorV1 = "treeSmall02LiveV1"
    public static let liveColorContractV1 = "Native29TreeLeafLiveColorContractV1"
    /// Generated-space wood is a typed source closure.  It keeps the shared
    /// authored maps in the standard PBR slots, then applies the captured
    /// Generated POINT grade in the CustomMaterial surface shader.
    public static let woodGeneratedGradeV1 = "woodGeneratedGradeV1"
    public static let woodGeneratedGradeContractV1 = "Native29WoodGeneratedGradeContractV1"
    /// Shared UV-image rock consumer.  It preserves the source image roles
    /// and applies only the captured HSV grade; wet-toe/noise closures remain
    /// separately represented until their ordered source parameters are
    /// qualified.
    public static let coastalRockGradeV1 = "coastalRockGradeV1"
    public static let coastalRockGradeContractV1 = "Native29CoastalRockGradeContractV1"
    /// WeatheredPaleRock retains the ordered Gamma/contact branch. The
    /// contact lane is a bounded geometry-normal derivative approximation;
    /// the source AO node remains explicit provenance in the manifest.
    public static let coastalWeatheredRockContactContractV1 = "Native29CoastalWeatheredRockContactContractV1"
    public static let coastalSeabedV1 = "coastalSeabedV1"
    public static let coastalSeabedContractV1 = "Native29CoastalSeabedContractV1"
    public static let coastalSurfV1 = "coastalSurfV1"
    public static let coastalSurfContractV1 = "Native29CoastalSurfContractV1"
    /// ConnectedRock keeps the authored Geometry.Position image phase live in
    /// the surface shader. Its normal slot carries the typed height image;
    /// the shader derives the Bump normal from world-coordinate samples.
    public static let coastalConnectedRockContractV1 = "Native29CoastalConnectedRockContractV1"
    /// Coast_ResolvedSwell_Water transports the authored POINT coast_depth
    /// attribute in UV1.x and evaluates the source 3-D Noise/Bump closure.
    public static let coastalWaterV1 = "coastalWaterV1"
    public static let coastalWaterContractV1 = "Native29CoastalWaterContractV1"
    /// Nested source foliage groups retain their ordered Color image roles,
    /// scalar opacity endpoint, and bounded thin-lobe approximation.
    public static let nestedFoliageV1 = "nestedFoliageV1"
    public static let nestedFoliageContractV1 = "Native29NestedFoliageContractV1"
    /// Small roof variants use source object-local Generated coordinates with
    /// the captured Noise/Bump closure and per-resource bounds.
    public static let roofGeneratedBumpV1 = "roofGeneratedBumpV1"
    public static let roofGeneratedBumpContractV1 = "Native29RoofGeneratedBumpContractV1"
    /// Source image sockets whose Vector input is unconnected in Blender and
    /// therefore consume object-local Generated coordinates. The runtime
    /// reconstructs that frame from the authenticated model-resource Native
    /// bounds instead of treating an unrelated USDZ UV chart as equivalent.
    public static let sourceGeneratedPBRV1 = "sourceGeneratedPBRV1"
    public static let sourceGeneratedPBRContractV1 = "Native29SourceGeneratedPBRContractV1"
    /// A fixed fan of source-derived, pre-lit foliage cards. The source mesh
    /// remains the close/hero LOD; this recipe is only selected for the
    /// explicitly authored projected-pixel range in the fixed-fan contract.
    public static let fixedFanRadianceV1 = "fixedFanRadianceV1"
    public static let fixedFanRadianceContractV1 = "Native29FixedFanRadianceContractV1"
}

/// The only model/material pairs that may enter the explicit UV1 transport
/// path.  The attribute contract and shader contract are intentionally
/// matched as one tuple: a model carrying UV1 is not sufficient on its own,
/// and a recipe from one family cannot borrow another family's attribute
/// semantics.
public struct RangeExplicitUV1MaterialContract: Equatable, Sendable {
    public let shaderRecipeID: String?
    public let shaderContractID: String?

    public init(shaderRecipeID: String?, shaderContractID: String?) {
        self.shaderRecipeID = shaderRecipeID
        self.shaderContractID = shaderContractID
    }
}

public enum RangeExplicitUV1CarrierPolicy {
    public static func accepts(resourceKind: RangeBakedResourceKind,
                               uvNames: [String]?,
                               attributeContract: String?,
                               materialContracts: [RangeExplicitUV1MaterialContract]) -> Bool {
        guard resourceKind == .model,
              uvNames?.contains("UV1") == true,
              let attributeContract else { return false }

        let expected: (recipe: String, contract: String)?
        switch attributeContract {
        case "water-depth-uv1-x-v1":
            expected = (RangeBakedTreeLeafRecipe.coastalWaterV1,
                        RangeBakedTreeLeafRecipe.coastalWaterContractV1)
        case "surf-mask-uv1-y-v1":
            expected = (RangeBakedTreeLeafRecipe.coastalSurfV1,
                        RangeBakedTreeLeafRecipe.coastalSurfContractV1)
        default:
            expected = nil
        }
        guard let expected else { return false }
        return materialContracts.contains {
            $0.shaderRecipeID == expected.recipe &&
            $0.shaderContractID == expected.contract
        }
    }
}

/// Canonical card basis carried by a fixed-fan atlas. These vectors are in the
/// source prototype frame; a runtime recovers the world frame from raw UV0
/// derivatives and the imported model transform, rather than assuming a
/// camera-facing billboard or an undocumented instance ID.
public struct RangeBakedFixedFanBasis: Codable, Equatable, Sendable {
    public let right: Vector3D
    public let up: Vector3D
    public let normal: Vector3D

    public init(right: Vector3D, up: Vector3D, normal: Vector3D) {
        self.right = right; self.up = up; self.normal = normal
    }
}

public struct RangeBakedFixedFanView: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let azimuthDegrees: Double
    public let elevationDegrees: Double
    public let lightBucketID: String
    public let atlasResourceID: String
    public let atlasRectPixels: [Int]
    public let physicalSizeMeters: [Double]
    public let pivotOffsetMeters: Vector3D
    public let canonicalBasis: RangeBakedFixedFanBasis

    public init(id: String, azimuthDegrees: Double, elevationDegrees: Double,
                lightBucketID: String, atlasResourceID: String,
                atlasRectPixels: [Int], physicalSizeMeters: [Double],
                pivotOffsetMeters: Vector3D,
                canonicalBasis: RangeBakedFixedFanBasis) {
        self.id=id; self.azimuthDegrees=azimuthDegrees; self.elevationDegrees=elevationDegrees
        self.lightBucketID=lightBucketID; self.atlasResourceID=atlasResourceID
        self.atlasRectPixels=atlasRectPixels; self.physicalSizeMeters=physicalSizeMeters
        self.pivotOffsetMeters=pivotOffsetMeters; self.canonicalBasis=canonicalBasis
    }
}

/// Descriptor for a regular fixed-fan view grid.  Geometry is one plane per
/// view row; lighting buckets are atlas tiles indexed as bucket-major
/// `(lightBucketIndex * viewCount + viewIndex)`.  The bounded row metadata
/// lets Metal select the bounded four-cell neighborhood without scanning all
/// captured views per fragment.
public struct RangeBakedFixedFanGridDescriptor: Codable, Equatable, Sendable {
    public let azimuthDegrees: [Double]
    public let elevationDegrees: [Double]
    public let azimuthCount: Int
    public let elevationCount: Int
    public let rowOffsets: [Int]
    public let rowAzimuthCounts: [Int]
    public let rowAzimuthDegrees: [Double]
    public let lightBucketIDs: [String]
    public let viewCount: Int
    public let geometryPlaneCount: Int
    public let tileCount: Int
    public let metadataTileOrder: String?

    public init(azimuthDegrees: [Double], elevationDegrees: [Double], azimuthCount: Int,
                elevationCount: Int, rowOffsets: [Int], rowAzimuthCounts: [Int],
                rowAzimuthDegrees: [Double],
                lightBucketIDs: [String], viewCount: Int, geometryPlaneCount: Int,
                tileCount: Int, metadataTileOrder: String? = nil) {
        self.azimuthDegrees = azimuthDegrees; self.elevationDegrees = elevationDegrees
        self.azimuthCount = azimuthCount; self.elevationCount = elevationCount
        self.rowOffsets = rowOffsets; self.rowAzimuthCounts = rowAzimuthCounts; self.rowAzimuthDegrees = rowAzimuthDegrees
        self.lightBucketIDs = lightBucketIDs; self.viewCount = viewCount
        self.geometryPlaneCount = geometryPlaneCount; self.tileCount = tileCount
        self.metadataTileOrder = metadataTileOrder
    }
}

/// Explicit policy for the exact +Y Overhead direction when the highest
/// captured elevation ring stops short of the pole.  A finite top-row card is
/// never allowed to approximate that last degree implicitly: publication must
/// either capture the pole or declare the bounded approximation error that
/// the portable selector and Metal surface also enforce.
public struct RangeBakedFixedFanPoleCoveragePolicy: Codable, Equatable, Sendable {
    public let mode: String
    public let coversPole: Bool
    public let maxAngularErrorDegrees: Double

    public init(mode: String, coversPole: Bool, maxAngularErrorDegrees: Double) {
        self.mode = mode
        self.coversPole = coversPole
        self.maxAngularErrorDegrees = maxAngularErrorDegrees
    }
}

/// A fixed-fan radiance card bypasses the live leaf material closure, so it
/// must carry a typed proof for the authored ObjectInfo.Random palette.  The
/// source d077 prototype currently spans 32 buckets.  A shape-only fan is
/// candidate diagnostics; production admission requires either a leaf-only
/// response payload or two endpoint radiance payloads with the same branch /
/// trunk response.
public struct RangeBakedFixedFanSourceRandomCoverage: Codable, Equatable, Sendable {
    public let schema: String
    public let mode: String
    public let bucketCount: Int
    public let sourceRandomField: String
    public let leafOnlyResponse: Bool
    public let branchTrunkInvariant: Bool
    public let responseResourceID: String?
    public let endpointAtlasResourceIDs: [String]?
    /// The shelf-combined resource consumed by the fixed-fan shader.  The
    /// two endpoint IDs remain separate residency dependencies so an
    /// incomplete endpoint pair cannot silently render the source midpoint.
    public let combinedAtlasResourceID: String?
    /// Immutable manifest aliases for the 32 sourceRandom midpoint buckets.
    /// The runtime may materialize these as uniform variants while retaining
    /// one shared card mesh and one shared endpoint shelf.
    public let variantMaterialIDs: [String]?
    /// Profile-scoped alias banks. When present, the renderer must select the
    /// exact admitted profile bank and must not fall back to another profile.
    /// Legacy manifests omit this map and use `variantMaterialIDs`.
    public let variantMaterialIDsByProfile: [String: [String]]?
    public let proofSHA256: String

    public init(schema: String = "pass29.fixed-fan-source-random.v1",
                mode: String,
                bucketCount: Int = 32,
                sourceRandomField: String = "instance.sourceRandom",
                leafOnlyResponse: Bool,
                branchTrunkInvariant: Bool,
                responseResourceID: String? = nil,
                endpointAtlasResourceIDs: [String]? = nil,
                combinedAtlasResourceID: String? = nil,
                variantMaterialIDs: [String]? = nil,
                variantMaterialIDsByProfile: [String: [String]]? = nil,
                proofSHA256: String) {
        self.schema = schema; self.mode = mode; self.bucketCount = bucketCount
        self.sourceRandomField = sourceRandomField
        self.leafOnlyResponse = leafOnlyResponse
        self.branchTrunkInvariant = branchTrunkInvariant
        self.responseResourceID = responseResourceID
        self.endpointAtlasResourceIDs = endpointAtlasResourceIDs
        self.combinedAtlasResourceID = combinedAtlasResourceID
        self.variantMaterialIDs = variantMaterialIDs
        self.variantMaterialIDsByProfile = variantMaterialIDsByProfile
        self.proofSHA256 = proofSHA256
    }

    /// Returns the alias bank for the exact active profile. A present profile
    /// map with no matching profile fails closed; legacy manifests without
    /// the map retain their single-bank behavior.
    public func variantMaterialIDs(forProfileID profileID: String?) -> [String]? {
        if let byProfile = variantMaterialIDsByProfile {
            guard let profileID else { return nil }
            return byProfile[profileID]
        }
        return variantMaterialIDs
    }
}

/// Independent source-hero context paired with one fixed-fan profile.  The
/// card is admissible only when the actual selected non-card LOD, model bytes,
/// affine lineage, used slots, and immutable material closures all match this
/// record.  Keeping this beside the fan contract prevents a card proof from
/// being copied onto another profile or family merely by changing a material
/// ID.
public struct RangeBakedSourceHeroProfileContext: Codable, Equatable, Sendable {
    public let lodID: String
    public let resourceID: String
    public let resourceSHA256: String
    public let sourceMeshbinSHA256: String
    public let sourcePrototypeID: String
    public let allowedPrototypeIDs: [String]
    public let affineLineageMode: String
    public let affineLineageProofSHA256: String
    public let usedSlotMaterialIDs: [String: String]
    public let materialClosureDigestSHA256ByID: [String: String]

    public init(lodID: String, resourceID: String, resourceSHA256: String,
                sourceMeshbinSHA256: String, sourcePrototypeID: String,
                allowedPrototypeIDs: [String], affineLineageMode: String,
                affineLineageProofSHA256: String,
                usedSlotMaterialIDs: [String: String],
                materialClosureDigestSHA256ByID: [String: String]) {
        self.lodID = lodID; self.resourceID = resourceID
        self.resourceSHA256 = resourceSHA256; self.sourceMeshbinSHA256 = sourceMeshbinSHA256
        self.sourcePrototypeID = sourcePrototypeID; self.allowedPrototypeIDs = allowedPrototypeIDs
        self.affineLineageMode = affineLineageMode; self.affineLineageProofSHA256 = affineLineageProofSHA256
        self.usedSlotMaterialIDs = usedSlotMaterialIDs
        self.materialClosureDigestSHA256ByID = materialClosureDigestSHA256ByID
    }

    public var isStructurallyValid: Bool {
        !lodID.isEmpty && !resourceID.isEmpty &&
        resourceSHA256.count == 64 && resourceSHA256.allSatisfy(\.isHexDigit) &&
        sourceMeshbinSHA256.count == 64 && sourceMeshbinSHA256.allSatisfy(\.isHexDigit) &&
        !sourcePrototypeID.isEmpty && !allowedPrototypeIDs.isEmpty &&
        allowedPrototypeIDs.contains(sourcePrototypeID) &&
        affineLineageMode == "identity-source-prototype-v1" &&
        affineLineageProofSHA256.count == 64 && affineLineageProofSHA256.allSatisfy(\.isHexDigit) &&
        !usedSlotMaterialIDs.isEmpty && usedSlotMaterialIDs.keys.allSatisfy { !$0.isEmpty } &&
        usedSlotMaterialIDs.values.allSatisfy { !$0.isEmpty } &&
        Set(materialClosureDigestSHA256ByID.keys) == Set(usedSlotMaterialIDs.values) &&
        materialClosureDigestSHA256ByID.values.allSatisfy { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }
    }

    /// Wire-shape validation is deliberately weaker than qualification.  A
    /// semantically unsupported affine mode or prototype relation is an
    /// optional card proof failure and must retain the SourceHero fallback;
    /// malformed JSON fields still fail package validation.
    public var isWireWellFormed: Bool {
        !lodID.isEmpty && !resourceID.isEmpty &&
        resourceSHA256.count == 64 && resourceSHA256.allSatisfy(\.isHexDigit) &&
        sourceMeshbinSHA256.count == 64 && sourceMeshbinSHA256.allSatisfy(\.isHexDigit) &&
        !sourcePrototypeID.isEmpty && !allowedPrototypeIDs.isEmpty &&
        allowedPrototypeIDs.allSatisfy { !$0.isEmpty } &&
        !affineLineageMode.isEmpty &&
        affineLineageProofSHA256.count == 64 && affineLineageProofSHA256.allSatisfy(\.isHexDigit) &&
        !usedSlotMaterialIDs.isEmpty && usedSlotMaterialIDs.keys.allSatisfy { !$0.isEmpty } &&
        usedSlotMaterialIDs.values.allSatisfy { !$0.isEmpty } &&
        Set(materialClosureDigestSHA256ByID.keys) == Set(usedSlotMaterialIDs.values) &&
        materialClosureDigestSHA256ByID.values.allSatisfy { $0.count == 64 && $0.allSatisfy(\.isHexDigit) }
    }
}

/// A lossless physical-storage alias for two logical sourceRandom endpoint
/// shelves.  The logical endpoint records remain part of the fixed-fan
/// contract; this descriptor only permits a loader that supports the typed
/// shelf ABI to bind one physical shelf and keep the legacy full atlas as a
/// fallback.  Equality of decoded source bytes is pinned by
/// `identityProofSHA256`; a matching filename or declared dimensions alone is
/// never sufficient.
public struct RangeBakedFixedFanSharedPhysicalStorage: Codable, Equatable, Sendable {
    public let schema: String
    public let physicalResourceID: String
    public let physicalResourceSHA256: String
    public let physicalWidth: Int
    public let physicalHeight: Int
    public let logicalWidth: Int
    public let logicalHeight: Int
    public let logicalEndpointIDs: [String]
    public let logicalEndpointStorageOffsetsPixels: [String: Int]
    public let logicalEndpointShelfHeightPixels: Int
    public let identityProofSHA256: String
    public let mipLevels: Int
    public let autogeneratedMipsValidated: Bool
    public let legacyFallbackResourceID: String?
    public let legacyFallbackResourceSHA256: String?

    public init(schema: String = "Native29.gn234-shared-physical-endpoint-storage.v1",
                physicalResourceID: String,
                physicalResourceSHA256: String,
                physicalWidth: Int,
                physicalHeight: Int,
                logicalWidth: Int,
                logicalHeight: Int,
                logicalEndpointIDs: [String],
                logicalEndpointStorageOffsetsPixels: [String: Int],
                logicalEndpointShelfHeightPixels: Int,
                identityProofSHA256: String,
                mipLevels: Int,
                autogeneratedMipsValidated: Bool,
                legacyFallbackResourceID: String? = nil,
                legacyFallbackResourceSHA256: String? = nil) {
        self.schema = schema
        self.physicalResourceID = physicalResourceID
        self.physicalResourceSHA256 = physicalResourceSHA256
        self.physicalWidth = physicalWidth
        self.physicalHeight = physicalHeight
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.logicalEndpointIDs = logicalEndpointIDs
        self.logicalEndpointStorageOffsetsPixels = logicalEndpointStorageOffsetsPixels
        self.logicalEndpointShelfHeightPixels = logicalEndpointShelfHeightPixels
        self.identityProofSHA256 = identityProofSHA256
        self.mipLevels = mipLevels
        self.autogeneratedMipsValidated = autogeneratedMipsValidated
        self.legacyFallbackResourceID = legacyFallbackResourceID
        self.legacyFallbackResourceSHA256 = legacyFallbackResourceSHA256
    }

    public var isStructurallyValid: Bool {
        guard schema == "Native29.gn234-shared-physical-endpoint-storage.v1",
              !physicalResourceID.isEmpty,
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(physicalResourceSHA256),
              physicalWidth > 0, physicalHeight > 0,
              logicalWidth == physicalWidth,
              logicalHeight == physicalHeight * 2,
              logicalEndpointIDs == ["random0", "random1"],
              logicalEndpointStorageOffsetsPixels == ["random0": 0, "random1": 0],
              logicalEndpointShelfHeightPixels == physicalHeight,
              RangeBakedTurfSpatialStreamDescriptor.isSHA256(identityProofSHA256),
              mipLevels == 1,
              !autogeneratedMipsValidated else {
            return false
        }
        if let fallbackID = legacyFallbackResourceID,
           let fallbackSHA = legacyFallbackResourceSHA256 {
            guard !fallbackID.isEmpty,
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(fallbackSHA) else { return false }
        } else if legacyFallbackResourceID != nil || legacyFallbackResourceSHA256 != nil {
            return false
        }
        return true
    }
}

/// Hash-bound source representation for a reusable fixed-fan foliage LOD.
/// PNG is deliberately used for the portable texture payload: the atlas is
/// stored as associated scene-linear radiance plus alpha, with one explicit
/// decodeScale applied by the consumer. EXR remains a PC diagnostic source,
/// never an assumed device texture format.
public struct RangeBakedFixedFanContract: Codable, Equatable, Sendable {
    public let schema: String
    public let status: String
    public let sourcePrototypeID: String
    public let sourceModelResourceID: String
    public let sourceModelSHA256: String
    /// Optional in the legacy wire. New source-hero contexts require the
    /// mesh lineage; absent legacy values simply cannot authenticate that
    /// optional context and keep the SourceHero fallback.
    public let sourceMeshbinSHA256: String?
    /// Independently qualified non-card SourceHero rows keyed by runtime
    /// profile. Optional for legacy/candidate fan records; an absent or
    /// unqualified context keeps the SourceHero fallback.
    public let sourceHeroContextByProfile: [String: RangeBakedSourceHeroProfileContext]?
    public let sourceBlendSHA256: String
    public let cardModelResourceID: String
    public let atlasResourceIDs: [String]
    /// Optional profile-specific atlas bank. Nil preserves legacy single-bank
    /// fixed-fan decoding and encoding.
    public let profileAtlasResourceIDs: [String: String]?
    /// Optional lossless two-endpoint physical shelf.  When absent, the
    /// historical combined atlas and endpoint shelf offsets remain the only
    /// valid path.  When present, admission still requires the full logical
    /// atlas resource so an older runtime can fall back safely.
    public let sharedPhysicalStorage: RangeBakedFixedFanSharedPhysicalStorage?
    public let encoding: String
    public let alphaMode: String
    public let decodeScale: Double
    public let selectionMode: String
    public let minimumProjectedPixels: Double
    public let sourceHeroMinProjectedPixels: Double
    /// Maximum angular error (in degrees) for which this finite card set is
    /// source-qualified.  A camera outside this coverage must keep the
    /// source hero; choosing the nearest card outside the declared domain
    /// silently turns an unqualified view into a production fallback.
    public let maxAngularErrorDegrees: Double?
    public let fixedWorldLighting: Bool
    /// A separate receipt-bound proof is required for production admission.
    /// `fixedWorldLighting` describes the intended recipe; this field records
    /// that the captured world/light frame actually passed the physical and
    /// source-vs-consumer checks.  Candidate QA may omit it while the source
    /// hero remains the fail-closed fallback.
    public let fixedWorldLightingQualified: Bool?
    /// `relative-authored-sun` means the captured sunN IDs are compensation
    /// rotations of the source Sun. `absolute-instance-yaw` is reserved for a
    /// capture whose receipt proves absolute runtime-light directions.
    public let lightBucketMode: String?
    /// Absolute owner yaws represented by the captured fixed-world-light
    /// radiance. A local card basis does not make a prelit capture valid for
    /// an arbitrarily rotated owner; unsupported yaws use the source hero.
    public let captureInstanceYawDegrees: [Double]?
    public let maxInstanceYawErrorDegrees: Double?
    /// Held-out source-vs-card renders at an owner yaw strictly between two
    /// absolute light buckets.  This prevents a relative authored-Sun
    /// substitution from being mistaken for fixed-world-light coverage.
    public let heldoutInstanceYawDegrees: [Double]?
    public let heldoutYawEvidenceReceiptSHA256: String?
    /// Captured-pole or explicit bounded approximation policy for exact
    /// Overhead (+Y).  Missing policy keeps the finite fan source-hero-only
    /// above its highest qualified ring.
    public let poleCoveragePolicy: RangeBakedFixedFanPoleCoveragePolicy?
    /// Proof that pre-lit radiance preserves the source ObjectInfo.Random leaf
    /// palette instead of collapsing all owners to the capture object's one
    /// random value. Missing coverage keeps the fan candidate/source-hero-only.
    public let sourceRandomCoverage: RangeBakedFixedFanSourceRandomCoverage?
    public let grid: RangeBakedFixedFanGridDescriptor?
    /// The fan basis is derived from captured Native-world geometry after the
    /// authored placement is removed exactly once.  Keeping these fields in
    /// the wire contract prevents a card captured in a legacy importer frame
    /// from being silently treated as runtime-local geometry.
    public let basisSpace: String
    public let coordinateTransform: String
    public let sourcePlacementAppliedOnce: Bool
    public let descendantLocalTransformIdentity: Bool
    public let canonicalBasis: RangeBakedFixedFanBasis
    public let views: [RangeBakedFixedFanView]
    /// Optional raw nearest-read metadata resource. When present, one shared
    /// fan material decodes each card's basis/rect/physical size from this
    /// separate opaque texture instead of requiring one material variant per
    /// view. It is never stored as a row in the radiance atlas.
    public let metadataEncoding: String?
    /// Separate opaque numeric texture.  Keeping this out of the associated
    /// radiance atlas prevents profile resizes/mips from blending basis/rect
    /// floats into card color or alpha.
    public let metadataResourceID: String?
    public let metadataTexelsPerCard: Int?
    public let metadataRow: Int?
    public let metadataRowNormalized: Double?
    public let metadataScale: Double?
    /// Profile-specific rows are used when one immutable metadata texture
    /// contains Q/P records for the same geometry/card layout.  The scalar
    /// material value still selects the active row; this map keeps manifest
    /// validation from pretending a single row describes both profiles.
    public let metadataRowsByProfile: [String: Int]?
    /// The published radiance atlas uses top-left pixel rows. RealityKit's
    /// USDZ UV import is normalized from its vertically flipped image
    /// convention to canonical bottom-origin UV before fixed-fan derivatives
    /// and frame recovery; atlas sampling then performs its own top-down V
    /// conversion exactly once.
    public let atlasCoordinateOrigin: String?
    public let atlasRectConvention: String?
    /// Conventional USD TexCoord2f primvars.  The PC USD readback and the
    /// future Apple import fixture both bind these explicitly; a custom
    /// primvar name alone is not evidence that RealityKit will expose UV1.
    public let uv0Primvar: String?
    public let uv1Primvar: String?
    public let textureCoordinateOrdering: String?
    public let uv0Type: String?
    public let uv1Type: String?
    public let uv0Interpolation: String?
    public let uv1Interpolation: String?

    public init(schema: String = "pass29.fixed-fan.v1", status: String = "candidate",
                sourcePrototypeID: String, sourceModelResourceID: String,
                sourceModelSHA256: String, sourceHeroContextByProfile: [String: RangeBakedSourceHeroProfileContext]? = nil,
                sourceMeshbinSHA256: String? = nil,
                sourceBlendSHA256: String,
                cardModelResourceID: String, atlasResourceIDs: [String],
                profileAtlasResourceIDs: [String: String]? = nil,
                sharedPhysicalStorage: RangeBakedFixedFanSharedPhysicalStorage? = nil,
                encoding: String = "png-rgba8-associated-linear-scale-v1",
                alphaMode: String = "associated", decodeScale: Double,
                selectionMode: String = "complementary-screen-pixel-dither-v1",
                minimumProjectedPixels: Double = 24,
                sourceHeroMinProjectedPixels: Double = 96,
                maxAngularErrorDegrees: Double? = nil,
                fixedWorldLighting: Bool = true,
                fixedWorldLightingQualified: Bool? = nil,
                lightBucketMode: String? = nil,
                captureInstanceYawDegrees: [Double]? = nil,
                maxInstanceYawErrorDegrees: Double? = nil,
                heldoutInstanceYawDegrees: [Double]? = nil,
                heldoutYawEvidenceReceiptSHA256: String? = nil,
                poleCoveragePolicy: RangeBakedFixedFanPoleCoveragePolicy? = nil,
                sourceRandomCoverage: RangeBakedFixedFanSourceRandomCoverage? = nil,
                grid: RangeBakedFixedFanGridDescriptor? = nil,
                basisSpace: String = "prototype-local-runtime-rk",
                coordinateTransform: String = "native-world-to-runtime-local-v1",
                sourcePlacementAppliedOnce: Bool = true,
                descendantLocalTransformIdentity: Bool = true,
                canonicalBasis: RangeBakedFixedFanBasis,
                views: [RangeBakedFixedFanView],
                metadataEncoding: String? = nil,
                metadataResourceID: String? = nil,
                metadataTexelsPerCard: Int? = nil,
                metadataRow: Int? = nil,
                metadataRowNormalized: Double? = nil,
                metadataScale: Double? = nil,
                metadataRowsByProfile: [String: Int]? = nil,
                atlasCoordinateOrigin: String? = nil,
                atlasRectConvention: String? = nil,
                uv0Primvar: String? = nil,
                uv1Primvar: String? = nil,
                textureCoordinateOrdering: String? = nil,
                uv0Type: String? = nil,
                uv1Type: String? = nil,
                uv0Interpolation: String? = nil,
                uv1Interpolation: String? = nil) {
        self.schema=schema; self.status=status; self.sourcePrototypeID=sourcePrototypeID
        self.sourceModelResourceID=sourceModelResourceID; self.sourceModelSHA256=sourceModelSHA256
        self.sourceMeshbinSHA256=sourceMeshbinSHA256
        self.sourceHeroContextByProfile=sourceHeroContextByProfile
        self.sourceBlendSHA256=sourceBlendSHA256; self.cardModelResourceID=cardModelResourceID
        self.atlasResourceIDs=atlasResourceIDs; self.profileAtlasResourceIDs=profileAtlasResourceIDs; self.sharedPhysicalStorage=sharedPhysicalStorage; self.encoding=encoding; self.alphaMode=alphaMode
        self.decodeScale=decodeScale; self.selectionMode=selectionMode
        self.minimumProjectedPixels=minimumProjectedPixels; self.sourceHeroMinProjectedPixels=sourceHeroMinProjectedPixels
        self.maxAngularErrorDegrees=maxAngularErrorDegrees
        self.fixedWorldLighting=fixedWorldLighting
        self.fixedWorldLightingQualified=fixedWorldLightingQualified
        self.lightBucketMode=lightBucketMode
        self.captureInstanceYawDegrees=captureInstanceYawDegrees
        self.maxInstanceYawErrorDegrees=maxInstanceYawErrorDegrees
        self.heldoutInstanceYawDegrees=heldoutInstanceYawDegrees
        self.heldoutYawEvidenceReceiptSHA256=heldoutYawEvidenceReceiptSHA256
        self.poleCoveragePolicy=poleCoveragePolicy
        self.sourceRandomCoverage=sourceRandomCoverage
        self.grid=grid
        self.basisSpace=basisSpace; self.coordinateTransform=coordinateTransform
        self.sourcePlacementAppliedOnce=sourcePlacementAppliedOnce
        self.descendantLocalTransformIdentity=descendantLocalTransformIdentity
        self.canonicalBasis=canonicalBasis; self.views=views
        self.metadataEncoding=metadataEncoding; self.metadataResourceID=metadataResourceID
        self.metadataTexelsPerCard=metadataTexelsPerCard
        self.metadataRow=metadataRow; self.metadataRowNormalized=metadataRowNormalized
        self.metadataScale=metadataScale
        self.metadataRowsByProfile=metadataRowsByProfile
        self.atlasCoordinateOrigin=atlasCoordinateOrigin
        self.atlasRectConvention=atlasRectConvention
        self.uv0Primvar=uv0Primvar; self.uv1Primvar=uv1Primvar
        self.textureCoordinateOrdering=textureCoordinateOrdering
        self.uv0Type=uv0Type; self.uv1Type=uv1Type
        self.uv0Interpolation=uv0Interpolation; self.uv1Interpolation=uv1Interpolation
    }

    fileprivate func validate(prototypeID: String, sourceHash: String,
                              heroResourceID: String,
                              resourcesByID: [String: RangeBakedResource]) throws {
        let admittedAtlasIDs = Set(atlasResourceIDs).union(profileAtlasResourceIDs.map { Set($0.values) } ?? [])
        guard schema == "pass29.fixed-fan.v1", status == "candidate" || status == "admitted",
              sourcePrototypeID == prototypeID,
              sourceBlendSHA256.caseInsensitiveCompare(sourceHash) == .orderedSame,
              sourceModelResourceID == heroResourceID,
              let source = resourcesByID[sourceModelResourceID], source.kind == .model,
              sourceModelSHA256.caseInsensitiveCompare(source.sha256) == .orderedSame,
              resourcesByID[cardModelResourceID]?.kind == .model,
              !atlasResourceIDs.isEmpty, Set(atlasResourceIDs).count == atlasResourceIDs.count,
              admittedAtlasIDs.allSatisfy({ resourcesByID[$0]?.kind == .texture }),
              admittedAtlasIDs.allSatisfy({ resourcesByID[$0]?.semantic?.lowercased() == "fixedfanradiance" }),
              admittedAtlasIDs.allSatisfy({ resourcesByID[$0]?.colorSpace?.lowercased() == "non-color" }),
              admittedAtlasIDs.allSatisfy({ resourcesByID[$0]?.channels == 4 }),
              profileAtlasResourceIDs.map({ !$0.isEmpty && $0.keys.allSatisfy { !$0.isEmpty } }) ?? true,
              encoding.range(of: #"^png-rgba(8|16)-associated-linear-scale-v1$"#, options: .regularExpression) != nil,
              alphaMode == "associated", selectionMode == "complementary-screen-pixel-dither-v1",
              decodeScale.isFinite, decodeScale > 0,
              minimumProjectedPixels.isFinite, minimumProjectedPixels >= 0,
              sourceHeroMinProjectedPixels.isFinite, sourceHeroMinProjectedPixels > minimumProjectedPixels,
              maxAngularErrorDegrees == nil || (maxAngularErrorDegrees!.isFinite && maxAngularErrorDegrees! > 0 && maxAngularErrorDegrees! <= 180),
              // Candidate QA can render a hash-bound card before the
              // absolute-yaw/fixed-world-light capture is complete. Final
              // admission remains fail-closed and requires the proof.
              (status == "candidate" ||
               (fixedWorldLighting && fixedWorldLightingQualified == true)),
              basisSpace == "prototype-local-runtime-rk",
              coordinateTransform == "native-world-to-runtime-local-v1",
              sourcePlacementAppliedOnce,
              descendantLocalTransformIdentity,
              views.count >= 2 else {
            throw RangeBakedManifestError.invalidValue("fixed-fan:\(prototypeID)")
        }
        if let shared = sharedPhysicalStorage {
            guard shared.isStructurallyValid,
                  shared.logicalWidth == resourcesByID[atlasResourceIDs[0]]?.width,
                  shared.logicalHeight == resourcesByID[atlasResourceIDs[0]]?.height,
                  let physical = resourcesByID[shared.physicalResourceID],
                  physical.kind == .texture,
                  physical.semantic?.lowercased() == "fixedfanradiance",
                  physical.colorSpace?.lowercased() == "non-color",
                  physical.channels == 4,
                  physical.format?.lowercased() == "rgba16float",
                  physical.width == shared.physicalWidth,
                  physical.height == shared.physicalHeight,
                  physical.mipLevels == shared.mipLevels,
                  physical.sha256.caseInsensitiveCompare(shared.physicalResourceSHA256) == .orderedSame,
                  let fallbackID = shared.legacyFallbackResourceID,
                  let fallbackSHA = shared.legacyFallbackResourceSHA256,
                  resourcesByID[fallbackID]?.sha256.caseInsensitiveCompare(fallbackSHA) == .orderedSame,
                  admittedAtlasIDs.contains(fallbackID) else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-shared-physical-storage:\(prototypeID)")
            }
        }
        if let heroContexts = sourceHeroContextByProfile {
            guard !heroContexts.isEmpty,
                  heroContexts.keys.allSatisfy({ !$0.isEmpty }),
                  heroContexts.values.allSatisfy(\.isWireWellFormed) else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-source-hero-context:\(prototypeID)")
            }
        }
        if metadataEncoding != nil || metadataResourceID != nil || metadataTexelsPerCard != nil || metadataRow != nil || metadataRowNormalized != nil || metadataScale != nil {
            guard atlasCoordinateOrigin == "metal-top-left",
                  atlasRectConvention == "x0-y0-x1-y1-normalized-against-combined-top-down-rows" else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-atlas-coordinate-contract")
            }
            guard let metadataEncoding,
                  metadataEncoding == "six-rgba-texels-per-card-opaque-nearest-v2" ||
                  metadataEncoding == "eight-rgb-texels-frame14-u16-edges-opaque-nearest-v3",
                  let metadataID = metadataResourceID,
                  let metadataResource = resourcesByID[metadataID],
                  metadataResource.kind == .texture,
                  metadataResource.semantic?.lowercased() == "fixedfanmetadata",
                  metadataResource.colorSpace?.lowercased() == "non-color",
                  metadataResource.channels == 4,
                  metadataResource.mipLevels == 1,
                  let metadataWidth = metadataResource.width,
                  let metadataHeight = metadataResource.height,
                  let texels = metadataTexelsPerCard,
                  ((metadataEncoding == "six-rgba-texels-per-card-opaque-nearest-v2" && texels == 6) ||
                   (metadataEncoding == "eight-rgb-texels-frame14-u16-edges-opaque-nearest-v3" && texels == 8)),
                  let scale = metadataScale, scale.isFinite, scale > 0,
                  metadataHeight >= 1,
                  metadataWidth >= texels * views.count else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-metadata:\(prototypeID)")
            }
            if let row = metadataRow {
                guard row >= 0, row < metadataHeight,
                      let normalized = metadataRowNormalized,
                      normalized.isFinite, 0...1 ~= normalized,
                      abs(normalized - (metadataHeight <= 1 ? 0 : Double(row) / Double(metadataHeight - 1))) <= 1.0e-6 else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-metadata-row:\(prototypeID)")
                }
            } else {
                guard let rowsByProfile = metadataRowsByProfile,
                      !rowsByProfile.isEmpty,
                      rowsByProfile.values.allSatisfy({ $0 >= 0 && $0 < metadataHeight }) else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-metadata-profile-rows:\(prototypeID)")
                }
            }
        }
        if let grid, grid.viewCount > 2 {
            guard metadataEncoding == "eight-rgb-texels-frame14-u16-edges-opaque-nearest-v3",
                  metadataTexelsPerCard == 8 else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-grid-metadata-precision:\(prototypeID)")
            }
        }
        guard views.allSatisfy({ $0.atlasResourceID == atlasResourceIDs[0] }) else {
            throw RangeBakedManifestError.invalidValue("fixed-fan-multi-atlas-geometry:\(prototypeID)")
        }
        guard uv0Primvar == "primvars:st",
              uv1Primvar == "primvars:st1",
              textureCoordinateOrdering == "st=UV0;st1=UV1(cardID)",
              uv0Type == "texCoord2f[]", uv1Type == "texCoord2f[]",
              uv0Interpolation == "faceVarying", uv1Interpolation == "faceVarying" else {
            throw RangeBakedManifestError.invalidValue("fixed-fan-uv-wire:\(prototypeID)")
        }
        if captureInstanceYawDegrees != nil || maxInstanceYawErrorDegrees != nil {
            guard let yawCoverage = captureInstanceYawDegrees,
                  !yawCoverage.isEmpty,
                  yawCoverage.allSatisfy({ $0.isFinite }),
                  let yawTolerance = maxInstanceYawErrorDegrees,
                  yawTolerance.isFinite, yawTolerance >= 0, yawTolerance <= 180 else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-yaw-coverage:\(prototypeID)")
            }
        }
        if heldoutInstanceYawDegrees != nil || heldoutYawEvidenceReceiptSHA256 != nil {
            guard let heldout = heldoutInstanceYawDegrees,
                  !heldout.isEmpty,
                  heldout.allSatisfy({ $0.isFinite }),
                  let evidence = heldoutYawEvidenceReceiptSHA256,
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(evidence) else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-heldout-yaw-evidence:\(prototypeID)")
            }
        }
        if status == "admitted" && fixedWorldLightingQualified == true {
            guard lightBucketMode == "absolute-instance-yaw",
                  let yawCoverage = captureInstanceYawDegrees,
                  !yawCoverage.isEmpty,
                  yawCoverage.allSatisfy({ $0.isFinite }),
                  let yawTolerance = maxInstanceYawErrorDegrees,
                  yawTolerance.isFinite, yawTolerance >= 0, yawTolerance <= 180 else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-admitted-yaw-coverage:\(prototypeID)")
            }
            guard let heldout = heldoutInstanceYawDegrees,
                  !heldout.isEmpty,
                  heldout.allSatisfy({ $0.isFinite }),
                  let evidence = heldoutYawEvidenceReceiptSHA256,
                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(evidence),
                  let grid,
                  grid.lightBucketIDs.count >= 2 else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-admitted-heldout-yaw:\(prototypeID)")
            }
            let bucketAngles: [Double] = grid.lightBucketIDs.compactMap { id in
                guard id.lowercased().hasPrefix("sun"),
                      let value = Double(id.dropFirst(3)), value.isFinite else { return nil }
                let normalized = value.truncatingRemainder(dividingBy: 360)
                return normalized < 0 ? normalized + 360 : normalized
            }
            guard bucketAngles.count == grid.lightBucketIDs.count else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-admitted-bucket-angles:\(prototypeID)")
            }
            let hasInterBucketHeldout = heldout.contains { yaw in
                let normalizedYaw = yaw.truncatingRemainder(dividingBy: 360) < 0
                    ? yaw.truncatingRemainder(dividingBy: 360) + 360
                    : yaw.truncatingRemainder(dividingBy: 360)
                return bucketAngles.indices.contains { index in
                    let start = bucketAngles[index]
                    let end = bucketAngles[(index + 1) % bucketAngles.count]
                    let span = (end - start + 360).truncatingRemainder(dividingBy: 360)
                    let offset = (normalizedYaw - start + 360).truncatingRemainder(dividingBy: 360)
                    return span > 1.0e-9 && offset > 1.0e-6 && offset < span - 1.0e-6
                }
            }
            guard hasInterBucketHeldout else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-admitted-inter-bucket-yaw:\(prototypeID)")
            }
        }
        if let grid {
            guard grid.azimuthCount >= 2,
                  grid.elevationCount == grid.elevationDegrees.count,
                  grid.rowOffsets.count == grid.elevationCount,
                  grid.rowAzimuthCounts.count == grid.elevationCount,
                  grid.rowAzimuthDegrees.count == grid.elevationCount,
                  grid.rowOffsets.first == 0,
                  grid.rowAzimuthCounts.allSatisfy({ $0 > 0 }),
                  grid.rowOffsets.enumerated().dropFirst().allSatisfy({ index, value in value == grid.rowOffsets[index - 1] + grid.rowAzimuthCounts[index - 1] }),
                  let lastOffset = grid.rowOffsets.last,
                  let lastCount = grid.rowAzimuthCounts.last,
                  lastOffset + lastCount == grid.viewCount,
                  grid.geometryPlaneCount == grid.viewCount,
                  grid.tileCount == views.count,
                  grid.lightBucketIDs.count > 0,
                  grid.tileCount == grid.viewCount * grid.lightBucketIDs.count,
                  grid.azimuthDegrees.count == grid.azimuthCount,
                  grid.elevationDegrees.count >= 2,
                  grid.elevationCount <= 8,
                  grid.azimuthDegrees.allSatisfy({ $0.isFinite }),
                  grid.elevationDegrees.allSatisfy({ $0.isFinite }),
                  grid.elevationDegrees.enumerated().dropFirst().allSatisfy({ index, value in value > grid.elevationDegrees[index - 1] }),
                  grid.rowAzimuthDegrees.allSatisfy({ $0.isFinite }),
                  grid.lightBucketIDs.allSatisfy({ !$0.isEmpty }) else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-grid")
            }
            // The Metal surface maps the recovered owner yaw to a bucket with
            // an equal O(1) step and then indexes the bucket-major metadata.
            // Reject nonuniform/unsorted IDs so Swift/portable nearest-ID
            // lookup cannot disagree with that shader index.
            let bucketStep = 360.0 / Double(grid.lightBucketIDs.count)
            func circularBucketError(_ lhs: Double, _ rhs: Double) -> Double {
                let delta = (lhs - rhs + 540).truncatingRemainder(dividingBy: 360) - 180
                return abs(delta)
            }
            for (index, id) in grid.lightBucketIDs.enumerated() {
                guard id.lowercased().hasPrefix("sun"),
                      let yaw = Double(id.dropFirst(3)), yaw.isFinite,
                      circularBucketError(yaw, Double(index) * bucketStep) <= 1.0e-6 else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-grid-light-order")
                }
            }
            // The portable package is bucket-major.  Validate the view rows
            // and bucket identity here so a later atlas reorder cannot bind a
            // valid texture to the wrong fixed-world light direction.
            for bucket in 0..<grid.lightBucketIDs.count {
                for viewIndex in 0..<grid.viewCount {
                    let index = bucket * grid.viewCount + viewIndex
                    guard index < views.count, views[index].lightBucketID == grid.lightBucketIDs[bucket] else {
                        throw RangeBakedManifestError.invalidValue("fixed-fan-grid-order")
                    }
                }
            }
            let topElevation = grid.elevationDegrees.max() ?? -90
            if let poleCoveragePolicy {
                guard (poleCoveragePolicy.mode == "captured-pole" ||
                       poleCoveragePolicy.mode == "bounded-approximation"),
                      poleCoveragePolicy.coversPole,
                      poleCoveragePolicy.maxAngularErrorDegrees.isFinite,
                      poleCoveragePolicy.maxAngularErrorDegrees >= 0,
                      poleCoveragePolicy.maxAngularErrorDegrees <= 180 else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-pole-policy")
                }
                if poleCoveragePolicy.mode == "captured-pole" && topElevation < 90 - 1.0e-6 {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-captured-pole-row")
                }
                if poleCoveragePolicy.mode == "bounded-approximation" &&
                   topElevation < 90 - 1.0e-6 &&
                   poleCoveragePolicy.maxAngularErrorDegrees + 1.0e-6 < 90 - topElevation {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-pole-range")
                }
            } else if status == "admitted" && fixedWorldLightingQualified == true && topElevation < 90 - 1.0e-6 {
                throw RangeBakedManifestError.invalidValue("fixed-fan-pole-policy-required")
            }
        } else if let poleCoveragePolicy {
            guard (poleCoveragePolicy.mode == "captured-pole" ||
                   poleCoveragePolicy.mode == "bounded-approximation"),
                  poleCoveragePolicy.coversPole,
                  poleCoveragePolicy.maxAngularErrorDegrees.isFinite,
                  poleCoveragePolicy.maxAngularErrorDegrees >= 0,
                  poleCoveragePolicy.maxAngularErrorDegrees <= 180 else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-pole-policy")
            }
        }
        let fanAdmitted = status == "admitted" && fixedWorldLightingQualified == true
        if let randomCoverage = sourceRandomCoverage {
            guard randomCoverage.schema == "pass29.fixed-fan-source-random.v1",
                  (randomCoverage.mode == "leaf-response-mask-v1" || randomCoverage.mode == "endpoint-radiance-affine-v1"),
                  randomCoverage.bucketCount == 32,
                  randomCoverage.sourceRandomField == "instance.sourceRandom",
                  randomCoverage.leafOnlyResponse,
                  randomCoverage.branchTrunkInvariant,
                  randomCoverage.proofSHA256.count == 64,
                  randomCoverage.proofSHA256.allSatisfy(\.isHexDigit) else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-source-random:\(prototypeID)")
            }
            if let byProfile = randomCoverage.variantMaterialIDsByProfile {
                guard !byProfile.isEmpty,
                      byProfile.keys.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                      byProfile.values.allSatisfy({ $0.count == randomCoverage.bucketCount && Set($0).count == $0.count }) else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-source-random-profile-aliases:\(prototypeID)")
                }
            }
            if randomCoverage.mode == "leaf-response-mask-v1" {
                guard let responseID = randomCoverage.responseResourceID,
                      let response = resourcesByID[responseID],
                      response.kind == .texture,
                      response.semantic?.lowercased() == "fixedfanleafrandomresponse",
                      response.colorSpace?.lowercased() == "non-color",
                      response.channels == 4,
                      (response.width ?? 0) > 0,
                      (response.height ?? 0) > 0 else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-source-random-response:\(prototypeID)")
                }
            } else {
                guard let endpointIDs = randomCoverage.endpointAtlasResourceIDs,
                      endpointIDs.count == 2,
                      Set(endpointIDs).count == 2 else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-source-random-endpoints:\(prototypeID)")
                }
                guard let combinedID = randomCoverage.combinedAtlasResourceID,
                      let combined = resourcesByID[combinedID],
                      combined.kind == .texture,
                      combined.semantic?.lowercased() == "fixedfanradiance",
                      combined.colorSpace?.lowercased() == "non-color",
                      combined.channels == 4,
                      (combined.width ?? 0) > 0, (combined.height ?? 0) > 0,
                      (randomCoverage.variantMaterialIDs?.count == randomCoverage.bucketCount &&
                       Set(randomCoverage.variantMaterialIDs ?? []).count == randomCoverage.bucketCount) ||
                      (randomCoverage.variantMaterialIDsByProfile?.isEmpty == false &&
                       randomCoverage.variantMaterialIDsByProfile?.values.allSatisfy({ $0.count == randomCoverage.bucketCount && Set($0).count == $0.count }) == true) else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-source-random-combined:\(prototypeID)")
                }
                let endpoints = endpointIDs.compactMap { resourcesByID[$0] }
                guard endpoints.count == 2,
                      endpoints.allSatisfy({ resource in
                          resource.kind == .texture &&
                          resource.semantic?.lowercased() == "fixedfanrandomendpointradiance" &&
                          resource.colorSpace?.lowercased() == "non-color" &&
                          resource.channels == 4 &&
                          (resource.width ?? 0) > 0 && (resource.height ?? 0) > 0
                      }),
                      let first = endpoints.first,
                      endpoints.allSatisfy({ resource in
                          resource.width == first.width && resource.height == first.height && resource.mipLevels == first.mipLevels
                      }) else {
                    throw RangeBakedManifestError.invalidValue("fixed-fan-source-random-endpoints:\(prototypeID)")
                }
            }
        } else if fanAdmitted {
            // A pre-lit fan bypasses the live ObjectInfo.Random leaf closure;
            // production admission must not collapse the source palette.
            throw RangeBakedManifestError.invalidValue("fixed-fan-source-random:\(prototypeID)")
        }
        func basisValid(_ basis: RangeBakedFixedFanBasis) -> Bool {
            let r = basis.right, u = basis.up, n = basis.normal
            guard r.isFinite, u.isFinite, n.isFinite,
                  r.magnitude > 0, u.magnitude > 0, n.magnitude > 0 else { return false }
            let rn = r / r.magnitude, un = u / u.magnitude, nn = n / n.magnitude
            return abs(rn.dot(un)) < 1e-4 && abs(rn.dot(nn)) < 1e-4 &&
                abs(un.dot(nn)) < 1e-4 && rn.cross(un).dot(nn) > 0.99
        }
        guard basisValid(canonicalBasis) else { throw RangeBakedManifestError.invalidValue("fixed-fan-basis:\(prototypeID)") }
        if let lightBucketMode,
           lightBucketMode != "relative-authored-sun" && lightBucketMode != "absolute-instance-yaw" {
            throw RangeBakedManifestError.invalidValue("fixed-fan-light-mode:\(prototypeID)")
        }
        // The Metal fallback only has a bounded two-card path.  A multi-card
        // contract without the regular grid would otherwise reach the
        // historical draw-all branch and silently render every plane.
        if grid == nil && views.count > 2 {
            throw RangeBakedManifestError.invalidValue("fixed-fan-grid-required:\(prototypeID)")
        }
        var viewIDs = Set<String>()
        var viewBasisLightIDs = Set<String>()
        for view in views {
            if let grid, !grid.lightBucketIDs.contains(view.lightBucketID) {
                throw RangeBakedManifestError.invalidValue("fixed-fan-view-light-bucket:\(prototypeID)")
            }
            guard !view.id.isEmpty, viewIDs.insert(view.id).inserted,
                  view.azimuthDegrees.isFinite, view.elevationDegrees.isFinite,
                  !view.lightBucketID.isEmpty, (atlasResourceIDs.contains(view.atlasResourceID) || profileAtlasResourceIDs?.values.contains(view.atlasResourceID) == true),
                  view.atlasRectPixels.count == 4,
                  view.physicalSizeMeters.count == 2,
                  view.atlasRectPixels[0] >= 0, view.atlasRectPixels[1] >= 0,
                  view.atlasRectPixels[2] > view.atlasRectPixels[0],
                  view.atlasRectPixels[3] > view.atlasRectPixels[1],
                  view.physicalSizeMeters.allSatisfy({ $0.isFinite && $0 > 0 }),
                  view.pivotOffsetMeters.isFinite, basisValid(view.canonicalBasis),
                  let atlas = resourcesByID[view.atlasResourceID],
                  view.atlasRectPixels[2] <= (atlas.width ?? 0),
                  view.atlasRectPixels[3] <= (atlas.height ?? 0) else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-view:\(prototypeID)")
            }
            let normal = view.canonicalBasis.normal / view.canonicalBasis.normal.magnitude
            let basisLightID = "\(Int((normal.x * 100000).rounded())):\(Int((normal.y * 100000).rounded())):\(Int((normal.z * 100000).rounded())):\(view.lightBucketID)"
            guard viewBasisLightIDs.insert(basisLightID).inserted else {
                throw RangeBakedManifestError.invalidValue("fixed-fan-duplicate-view-basis:\(prototypeID)")
            }
        }
    }
}

public struct RangeBakedLODVariant: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let resourceID: String
    public let minProjectedPixels: Double
    public let maxProjectedPixels: Double?
    public let triangleCount: Int
    public let textureTier: String?
    /// Profiles allowed to use this geometry tier.  When present this is a
    /// geometry/profile compatibility contract independent of the texture
    /// tier label; older manifests omit it and retain exact texture-tier
    /// compatibility for backwards compatibility.
    public let profileIDs: [String]?

    public init(id: String, resourceID: String, minProjectedPixels: Double = 0, maxProjectedPixels: Double? = nil, triangleCount: Int, textureTier: String? = nil, profileIDs: [String]? = nil) {
        self.id=id; self.resourceID=resourceID; self.minProjectedPixels=minProjectedPixels; self.maxProjectedPixels=maxProjectedPixels; self.triangleCount=triangleCount; self.textureTier=textureTier; self.profileIDs=profileIDs
    }
}

/// A source-preserving child ModelComponent emitted for a mixed mesh whose
/// authored material slots have different receiver/caster policies.  Child
/// transforms are intentionally identity: the parent instance transform is
/// applied once by the runtime, and the source triangle subsets retain their
/// original positions, normals, UVs, and material slot mapping.
public struct RangeBakedPartitionedChild: Codable, Equatable, Sendable, Identifiable {
    public let resourceID: String
    public let role: String
    public let triangleCount: Int
    public let materialIDs: [String]
    /// Exact source-used material slots for this child. When present, the
    /// producer must also provide `materialBindingsByImportedKey`; together
    /// they prevent a compacted importer slot from inheriting the parent's
    /// full authored table.
    public let usedSlotIDs: [Int]?
    /// Imported material-name/slot keys to stable manifest material IDs. This
    /// is the child binding authority; runtime never infers RealityKit slot
    /// order from an authored empty subset.
    public let materialBindingsByImportedKey: [String: String]?
    public let identityTransform: Bool

    public init(resourceID: String,
                role: String,
                triangleCount: Int,
                materialIDs: [String] = [],
                usedSlotIDs: [Int]? = nil,
                materialBindingsByImportedKey: [String: String]? = nil,
                identityTransform: Bool = true) {
        self.resourceID = resourceID
        self.role = role
        self.triangleCount = triangleCount
        self.materialIDs = materialIDs
        self.usedSlotIDs = usedSlotIDs
        self.materialBindingsByImportedKey = materialBindingsByImportedKey
        self.identityTransform = identityTransform
    }

    public var id: String { resourceID }

    public var isValid: Bool {
        !resourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (role == "field-ground-receiver" || role == "unbaked-caster") &&
            triangleCount > 0 && identityTransform &&
            Set(materialIDs).count == materialIDs.count &&
            materialIDs.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
            (usedSlotIDs.map { !$0.isEmpty && Set($0).count == $0.count && $0.allSatisfy { $0 >= 0 } } ?? true) &&
            (usedSlotIDs == nil || materialBindingsByImportedKey != nil) &&
            (materialBindingsByImportedKey.map { bindings in
                !bindings.isEmpty &&
                bindings.keys.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
                bindings.values.allSatisfy { materialIDs.contains($0) } &&
                Set(bindings.values) == Set(materialIDs)
            } ?? true)
    }

    /// Resolve the exact binding table for this child. Typed children use
    /// producer-supplied imported keys; legacy children may derive a filtered
    /// parent table only when they did not claim explicit used slots.
    public func resolvedMaterialBindings(parentBindings: [String: String]) -> [String: String]? {
        guard isValid else { return nil }
        if let materialBindingsByImportedKey {
            return materialBindingsByImportedKey
        }
        guard usedSlotIDs == nil else { return nil }
        let materialSet = Set(materialIDs)
        let filtered = parentBindings.filter { materialSet.contains($0.value) }
        return Set(filtered.values) == materialSet ? filtered : nil
    }
}

public struct RangeBakedPrototype: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let category: String
    public let lods: [RangeBakedLODVariant]
    public let materialBindings: [String: String]
    public let lodMaterialBindings: [String: [String: String]]
    public let boundsMinimum: Vector3D
    public let boundsMaximum: Vector3D
    /// Source mesh identity carried into the decoded prototype so a typed
    /// receiver-group admission can rebind the live owner to the authored
    /// mesh proof instead of trusting only the group/catalog bytes.
    public let sourceMeshbinSHA256: String?
    public let fixedFan: RangeBakedFixedFanContract?
    /// Optional source-preserving material-partition children for mixed
    /// receivers such as RangeLandform_VISUAL. Legacy prototypes omit this.
    public let partitionedChildren: [RangeBakedPartitionedChild]?

    public init(id: String, category: String, lods: [RangeBakedLODVariant], materialBindings: [String: String], lodMaterialBindings: [String: [String: String]] = [:], boundsMinimum: Vector3D, boundsMaximum: Vector3D, sourceMeshbinSHA256: String? = nil, fixedFan: RangeBakedFixedFanContract? = nil, partitionedChildren: [RangeBakedPartitionedChild]? = nil) {
        self.id=id; self.category=category; self.lods=lods; self.materialBindings=materialBindings; self.lodMaterialBindings=lodMaterialBindings; self.boundsMinimum=boundsMinimum; self.boundsMaximum=boundsMaximum; self.sourceMeshbinSHA256=sourceMeshbinSHA256; self.fixedFan=fixedFan; self.partitionedChildren=partitionedChildren
    }

    private enum CodingKeys: String, CodingKey { case id, category, lods, materialBindings, lodMaterialBindings, boundsMinimum, boundsMaximum, sourceMeshbinSHA256, fixedFan, partitionedChildren }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), category: try c.decode(String.self, forKey: .category), lods: try c.decode([RangeBakedLODVariant].self, forKey: .lods), materialBindings: try c.decode([String: String].self, forKey: .materialBindings), lodMaterialBindings: try c.decodeIfPresent([String: [String: String]].self, forKey: .lodMaterialBindings) ?? [:], boundsMinimum: try c.decode(Vector3D.self, forKey: .boundsMinimum), boundsMaximum: try c.decode(Vector3D.self, forKey: .boundsMaximum), sourceMeshbinSHA256: try c.decodeIfPresent(String.self, forKey: .sourceMeshbinSHA256), fixedFan: try c.decodeIfPresent(RangeBakedFixedFanContract.self, forKey: .fixedFan), partitionedChildren: try c.decodeIfPresent([RangeBakedPartitionedChild].self, forKey: .partitionedChildren))
    }
}

/// Shared SourceHero admission order used by planner, scene assembly, and
/// portable consumers.  A profile-compatible non-card tier at or above the
/// authenticated SourceHero threshold wins; native is preferred only within
/// that qualified set.  This keeps proof, selected geometry, and residency
/// identity on the same actual LOD resource.
public func rangeProfileCompatibleSourceHero(prototype: RangeBakedPrototype,
                                             profileID: String,
                                             textureTier: String?,
                                             minimumProjectedPixels: Double = 96) -> RangeBakedLODVariant? {
    let compatible = prototype.lods.filter { lod in
        guard lod.textureTier != "fixedFan",
              lod.resourceID != prototype.fixedFan?.cardModelResourceID else { return false }
        if let profileIDs = lod.profileIDs, !profileIDs.isEmpty {
            return profileIDs.contains(profileID)
        }
        return lod.textureTier == nil || lod.textureTier == textureTier
    }
    let qualified = compatible.filter { $0.minProjectedPixels >= minimumProjectedPixels }
    return qualified.first(where: { $0.id == "native" }) ?? qualified.first ?? compatible.first
}

/// Shared context gate for the material-only SourceRandom invariant.  The
/// selected card is tied to the exact profile-compatible SourceHero that was
/// independently qualified; checking only a family material or the fan's
/// generic sourceModelResourceID permits crossed-profile and crossed-family
/// substitutions.
public func rangeSourceHeroContextMatches(fan: RangeBakedFixedFanContract,
                                           prototype: RangeBakedPrototype,
                                           profileID: String,
                                           sourceHero: RangeBakedLODVariant,
                                           materialByID: [String: RangeBakedMaterial],
                                           resourceByID: [String: RangeBakedResource]) -> Bool {
    let authorityProfileID = profileID == "balanced" ? "quality" : profileID
    guard let contexts = fan.sourceHeroContextByProfile,
          let context = contexts[profileID] ?? contexts[authorityProfileID],
          context.isStructurallyValid,
          context.allowedPrototypeIDs.contains(prototype.id),
          context.sourcePrototypeID == fan.sourcePrototypeID,
          let fanMeshbin = fan.sourceMeshbinSHA256,
          fanMeshbin.caseInsensitiveCompare(context.sourceMeshbinSHA256) == .orderedSame,
          fan.sourceModelResourceID == contexts["quality"]?.resourceID,
          fan.sourceModelSHA256.caseInsensitiveCompare(contexts["quality"]?.resourceSHA256 ?? "") == .orderedSame,
          sourceHero.id == context.lodID,
          sourceHero.resourceID == context.resourceID,
          let heroResource = resourceByID[sourceHero.resourceID],
          heroResource.sha256.caseInsensitiveCompare(context.resourceSHA256) == .orderedSame,
          let quality = contexts["quality"],
          quality.sourcePrototypeID == context.sourcePrototypeID,
          quality.sourceMeshbinSHA256.caseInsensitiveCompare(context.sourceMeshbinSHA256) == .orderedSame else { return false }
    let bindings = prototype.lodMaterialBindings[sourceHero.id] ?? prototype.materialBindings
    guard Set(bindings.keys) == Set(context.usedSlotMaterialIDs.keys),
          bindings == context.usedSlotMaterialIDs,
          let family = bindings.values.compactMap({ materialByID[$0]?.sourceMaterialRandomInvariant?.sourceMaterialName }).first,
          let authority = RangeBakedSourceMaterialRandomAuthority.records[family],
          authority.profiles[authorityProfileID] == context,
          authority.prototypeID == context.sourcePrototypeID else { return false }
    for materialID in Set(bindings.values) {
        guard let material = materialByID[materialID],
              let invariant = material.sourceMaterialRandomInvariant,
              material.shaderRecipeID == RangeBakedTreeLeafRecipe.nestedFoliageV1,
              material.isQualifiedForSourceMaterialRandomInvariant(invariant),
              invariant.capturePrototypeID == context.sourcePrototypeID,
              invariant.captureBankID == authority.captureBankID,
              invariant.captureReceiptSHA256.caseInsensitiveCompare(authority.captureReceiptSHA256) == .orderedSame,
              invariant.captureBankProofSHA256?.caseInsensitiveCompare(authority.bankReplayProofSHA256) == .orderedSame,
              Set(invariant.captureBankResourceIDs ?? []) == Set(authority.bankResourceSHA256ByID.keys),
              let expectedClosure = context.materialClosureDigestSHA256ByID[materialID],
              invariant.materialClosureDigestSHA256?.caseInsensitiveCompare(expectedClosure) == .orderedSame,
              invariant.qualifiedMaterialClosureDigestSHA256?.caseInsensitiveCompare(expectedClosure) == .orderedSame,
              invariant.captureBankResourceSHA256ByID?.allSatisfy({ entry in
                  resourceByID[entry.key]?.sha256.caseInsensitiveCompare(entry.value) == .orderedSame
              }) == true else { return false }
    }
    return rangeFixedFanCardContextMatches(fan: fan,
                                           prototype: prototype,
                                           profileID: profileID,
                                           authorityProfileID: authorityProfileID,
                                           authority: authority,
                                           sourceHeroContext: context,
                                           materialByID: materialByID,
                                           resourceByID: resourceByID)
}

/// Card profile admission is separate from the SourceHero closure. Hero
/// materials do not consume fixed-fan atlas/metadata rows; only the exact
/// selected profile-compatible card LOD may be checked against that bank.
public func rangeFixedFanCardContextMatches(fan: RangeBakedFixedFanContract,
                                             prototype: RangeBakedPrototype,
                                             profileID: String,
                                             authorityProfileID: String,
                                             authority: RangeBakedSourceMaterialRandomAuthorityRecord,
                                             sourceHeroContext: RangeBakedSourceHeroProfileContext,
                                             materialByID: [String: RangeBakedMaterial],
                                             resourceByID: [String: RangeBakedResource]) -> Bool {
    guard let profileBank = authority.profileBanks[authorityProfileID],
          authority.profiles[authorityProfileID] == sourceHeroContext else { return false }
    let cardLods = prototype.lods.filter { lod in
        guard lod.resourceID == fan.cardModelResourceID,
              let profileIDs = lod.profileIDs,
              !profileIDs.isEmpty else { return false }
        return profileIDs.contains(profileID) || (profileID == "balanced" && profileIDs.contains("quality"))
    }
    guard cardLods.count == 1,
          let cardLOD = cardLods.first,
          let cardBindings = prototype.lodMaterialBindings[cardLOD.id],
          !cardBindings.isEmpty,
          let cardResource = resourceByID[fan.cardModelResourceID],
          cardResource.kind == .model,
          let expectedCardSHA = authority.bankResourceSHA256ByID[fan.cardModelResourceID],
          cardResource.sha256.caseInsensitiveCompare(expectedCardSHA) == .orderedSame,
          let atlasID = fan.profileAtlasResourceIDs?[profileID] ?? fan.profileAtlasResourceIDs?[authorityProfileID],
          atlasID == profileBank.atlasResourceID,
          let atlasResource = resourceByID[atlasID],
          atlasResource.kind == .texture,
          let expectedAtlasSHA = authority.bankResourceSHA256ByID[atlasID],
          atlasResource.sha256.caseInsensitiveCompare(expectedAtlasSHA) == .orderedSame,
          let metadataID = fan.metadataResourceID,
          metadataID == profileBank.metadataResourceID,
          let metadataResource = resourceByID[metadataID],
          metadataResource.kind == .texture,
          metadataResource.width == profileBank.metadataWidth,
          metadataResource.height == profileBank.metadataHeight,
          let expectedMetadataSHA = authority.bankResourceSHA256ByID[metadataID],
          metadataResource.sha256.caseInsensitiveCompare(expectedMetadataSHA) == .orderedSame,
          let metadataRow = fan.metadataRowsByProfile?[profileID] ?? fan.metadataRowsByProfile?[authorityProfileID],
          metadataRow == profileBank.metadataRow,
          metadataRow >= 0,
          metadataRow < profileBank.metadataHeight else { return false }
    for materialID in cardBindings.values {
        guard let material = materialByID[materialID],
              material.mapResourceIDs["fixedFanAtlasResourceID"] == atlasID,
              material.mapResourceIDs["fixedFanMetadataResourceID"] == metadataID,
              material.scalarParameters["fixedFan.metadataEnabled"] == 1,
              material.scalarParameters["fixedFan.metadataTexelsPerCard"] == Double(profileBank.metadataTexelsPerCard),
              let row = material.scalarParameters["fixedFan.metadataRow"], row.isFinite,
              abs(row - Double(profileBank.metadataRow)) <= 1.0e-6,
              let normalized = material.scalarParameters["fixedFan.metadataRowNormalized"], normalized.isFinite,
              abs(normalized - profileBank.metadataRowNormalized) <= 1.0e-9 else { return false }
    }
    return true
}

public struct RangeBakedInstance: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let prototypeID: String
    public let transformColumnMajor: [Double]
    /// Optional complete effective world transforms keyed by selected LOD id.
    /// The source transform remains the hero placement and LOD-choice
    /// authority.  An override is already in RealityKit Y-up metres and must
    /// be consumed verbatim; it is never normalized, origin-adjusted, or
    /// conjugated by the runtime.
    public let lodTransformColumnMajorOverrides: [String: [Double]]?
    public let lodID: String?
    /// Optional source-qualified ObjectInfo.Random for a material variant.
    /// It is deliberately absent on legacy placements: an instance id is not
    /// a Blender object name and must never be hashed as a substitute.
    public let sourceRandom: Double?
    /// Owner-cell coverage used to admit a broad or translated instance when
    /// the cell containing its owner is outside the current camera frustum.
    /// The instance remains owned by exactly one cell; these are lookup-only
    /// coverage cells and must never be used to duplicate render rows.
    public let visibilityCellIDs: [String]?

    public init(id: String, prototypeID: String, transformColumnMajor: [Double], lodID: String? = nil, sourceRandom: Double? = nil, visibilityCellIDs: [String]? = nil, lodTransformColumnMajorOverrides: [String: [Double]]? = nil) {
        self.id=id; self.prototypeID=prototypeID; self.transformColumnMajor=transformColumnMajor; self.lodTransformColumnMajorOverrides=lodTransformColumnMajorOverrides; self.lodID=lodID; self.sourceRandom=sourceRandom; self.visibilityCellIDs=visibilityCellIDs
    }

    /// Returns the complete effective matrix for the selected LOD.  A
    /// missing key intentionally falls back to the source transform.  A
    /// present malformed key throws so a transaction cannot silently render
    /// a different placement than the producer selected.
    public func effectiveTransformColumnMajor(forSelectedLODID lodID: String?) throws -> [Double] {
        guard isValidRuntimeAffineTransform(transformColumnMajor) else {
            throw RangeBakedManifestError.invalidTransform(id)
        }
        guard let lodID, let overrides = lodTransformColumnMajorOverrides,
              let override = overrides[lodID] else {
            return transformColumnMajor
        }
        guard isValidRuntimeAffineTransform(override) else {
            throw RangeBakedManifestError.invalidTransform("\(id):lod-transform:\(lodID)")
        }
        return override
    }
}

/// Runtime matrices cross a Double JSON boundary and a Float RealityKit
/// boundary.  Keep the wire contract affine and reject values that would
/// become non-finite when uploaded to Metal.
private func isValidRuntimeAffineTransform(_ values: [Double]) -> Bool {
    values.count == 16 &&
        values.allSatisfy { $0.isFinite && Float($0).isFinite } &&
        values[3] == 0 && values[7] == 0 && values[11] == 0 && values[15] == 1
}

/// Source-defined ObjectInfo.Random variant partitioning.  The source hash
/// receipt qualifies exact direct-owner values, while this helper only maps a
/// value that the producer has explicitly carried into an instance record.
/// Missing values remain unqualified.  A resource that is actually bound to
/// the live leaf recipe must reject such an instance rather than silently
/// falling back to a materially different ordinary path.
public struct RangeTreeLeafMaterialVariant: Hashable, Sendable {
    public static let bucketCount = 32
    public let bucket: Int
    public let sourceRandom: Double

    public init(sourceRandom: Double, bucketCount: Int = RangeTreeLeafMaterialVariant.bucketCount) throws {
        guard sourceRandom.isFinite, (0...1).contains(sourceRandom), (1...256).contains(bucketCount) else {
            throw RangeBakedManifestError.invalidValue("tree-leaf-source-random")
        }
        let index = min(bucketCount - 1, max(0, Int(floor(sourceRandom * Double(bucketCount)))))
        self.bucket = index
        self.sourceRandom = (Double(index) + 0.5) / Double(bucketCount)
    }

    public var token: String { "tree-leaf-random-bucket-\(bucket)" }

    public static func optional(_ sourceRandom: Double?) -> RangeTreeLeafMaterialVariant? {
        guard let sourceRandom else { return nil }
        return try? RangeTreeLeafMaterialVariant(sourceRandom: sourceRandom)
    }
}

public struct RangeBakedCell: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let boundsMinimum: Vector3D
    public let boundsMaximum: Vector3D
    public let staticResourceIDs: [String]
    public let instances: [RangeBakedInstance]
    public let neighbors: [String]
    /// Cells whose geometry can affect a visible receiver's authored shadow
    /// contribution.  This is a render admission contract, separate from
    /// the warm preload neighborhood: a caster in this set must be present
    /// in the committed root even while it is outside the camera frustum.
    public let shadowInfluenceCellIDs: [String]
    public let lightingDependencies: [String]
    public let fallbackResourceIDs: [String]
    public let isGlobal: Bool

    public init(id: String, boundsMinimum: Vector3D, boundsMaximum: Vector3D, staticResourceIDs: [String] = [], instances: [RangeBakedInstance] = [], neighbors: [String] = [], shadowInfluenceCellIDs: [String] = [], lightingDependencies: [String] = [], fallbackResourceIDs: [String] = [], isGlobal: Bool = false) {
        self.id=id; self.boundsMinimum=boundsMinimum; self.boundsMaximum=boundsMaximum; self.staticResourceIDs=staticResourceIDs; self.instances=instances; self.neighbors=neighbors; self.shadowInfluenceCellIDs=shadowInfluenceCellIDs; self.lightingDependencies=lightingDependencies; self.fallbackResourceIDs=fallbackResourceIDs; self.isGlobal=isGlobal
    }

    private enum CodingKeys: String, CodingKey {
        case id, boundsMinimum, boundsMaximum, staticResourceIDs, instances, neighbors,
             shadowInfluenceCellIDs, lightingDependencies, fallbackResourceIDs, isGlobal
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let neighbors = try c.decodeIfPresent([String].self, forKey: .neighbors) ?? []
        self.init(
            id: try c.decode(String.self, forKey: .id),
            boundsMinimum: try c.decode(Vector3D.self, forKey: .boundsMinimum),
            boundsMaximum: try c.decode(Vector3D.self, forKey: .boundsMaximum),
            staticResourceIDs: try c.decodeIfPresent([String].self, forKey: .staticResourceIDs) ?? [],
            instances: try c.decodeIfPresent([RangeBakedInstance].self, forKey: .instances) ?? [],
            neighbors: neighbors,
            // Legacy manifests have no dedicated caster contract.  Their
            // immediate cell neighborhood is the conservative fallback, so
            // old packages retain shadow continuity instead of silently
            // treating preload-only neighbors as renderable casters.
            shadowInfluenceCellIDs: try c.decodeIfPresent([String].self, forKey: .shadowInfluenceCellIDs) ?? neighbors,
            lightingDependencies: try c.decodeIfPresent([String].self, forKey: .lightingDependencies) ?? [],
            fallbackResourceIDs: try c.decodeIfPresent([String].self, forKey: .fallbackResourceIDs) ?? [],
            isGlobal: try c.decodeIfPresent(Bool.self, forKey: .isGlobal) ?? false)
    }

    public func contains(_ point: Vector3D) -> Bool {
        point.x >= boundsMinimum.x && point.x <= boundsMaximum.x && point.y >= boundsMinimum.y && point.y <= boundsMaximum.y && point.z >= boundsMinimum.z && point.z <= boundsMaximum.z
    }
}

public struct RangeBakedQualityProfile: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let preloadHorizonSeconds: Double
    public let evictionGraceSeconds: Double
    public let warmCacheLimitBytes: Int64
    public let maxConcurrentHeavyLoads: Int
    public let textureTier: String
    public let lodBias: Int
    /// Hard upper bounds for the compact turf renderer. These are admission
    /// limits for one committed view, not device-performance claims. The
    /// complete authored streams remain on disk and are selected through
    /// spatial blocks before any transforms are retained.
    public let maxTurfInstances: Int
    public let maxTurfTriangles: Int64
    public let maxTurfDrawGroups: Int
    public let turfReadBudgetBytes: Int64

    public init(id: String, preloadHorizonSeconds: Double, evictionGraceSeconds: Double = 1.5, warmCacheLimitBytes: Int64, maxConcurrentHeavyLoads: Int = 3, textureTier: String, lodBias: Int = 0, maxTurfInstances: Int? = nil, maxTurfTriangles: Int64? = nil, maxTurfDrawGroups: Int? = nil, turfReadBudgetBytes: Int64? = nil) {
        let defaults = Self.defaults(for: id)
        self.id=id; self.preloadHorizonSeconds=preloadHorizonSeconds; self.evictionGraceSeconds=evictionGraceSeconds; self.warmCacheLimitBytes=warmCacheLimitBytes; self.maxConcurrentHeavyLoads=maxConcurrentHeavyLoads; self.textureTier=textureTier; self.lodBias=lodBias
        self.maxTurfInstances = maxTurfInstances ?? defaults.instances
        self.maxTurfTriangles = maxTurfTriangles ?? defaults.triangles
        self.maxTurfDrawGroups = maxTurfDrawGroups ?? defaults.drawGroups
        self.turfReadBudgetBytes = turfReadBudgetBytes ?? defaults.readBytes
    }

    private static func defaults(for id: String) -> (instances: Int, triangles: Int64, drawGroups: Int, readBytes: Int64) {
        switch id.lowercased() {
        case "performance": return (8_192, 500_000, 96, 4 * 1024 * 1024)
        case "balanced": return (16_384, 1_000_000, 96, 8 * 1024 * 1024)
        default: return (32_768, 2_000_000, 96, 16 * 1024 * 1024)
        }
    }

    private enum CodingKeys: String, CodingKey { case id, preloadHorizonSeconds, evictionGraceSeconds, warmCacheLimitBytes, maxConcurrentHeavyLoads, textureTier, lodBias, maxTurfInstances, maxTurfTriangles, maxTurfDrawGroups, turfReadBudgetBytes }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), preloadHorizonSeconds: try c.decode(Double.self, forKey: .preloadHorizonSeconds), evictionGraceSeconds: try c.decodeIfPresent(Double.self, forKey: .evictionGraceSeconds) ?? 1.5, warmCacheLimitBytes: try c.decode(Int64.self, forKey: .warmCacheLimitBytes), maxConcurrentHeavyLoads: try c.decodeIfPresent(Int.self, forKey: .maxConcurrentHeavyLoads) ?? 3, textureTier: try c.decode(String.self, forKey: .textureTier), lodBias: try c.decodeIfPresent(Int.self, forKey: .lodBias) ?? 0, maxTurfInstances: try c.decodeIfPresent(Int.self, forKey: .maxTurfInstances), maxTurfTriangles: try c.decodeIfPresent(Int64.self, forKey: .maxTurfTriangles), maxTurfDrawGroups: try c.decodeIfPresent(Int.self, forKey: .maxTurfDrawGroups), turfReadBudgetBytes: try c.decodeIfPresent(Int64.self, forKey: .turfReadBudgetBytes))
    }
}

public struct RangeBakedCameraPreset: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let family: String
    public let targetID: String?
    public let positionRealityKit: Vector3D
    public let lookAtRealityKit: Vector3D
    public let upRealityKit: Vector3D
    public let verticalFOVDegrees: Double
    public let nearMeters: Double
    public let farMeters: Double
    public let cellIDs: [String]
    public let lightingDependencies: [String]

    public init(id: String, family: String, targetID: String? = nil, positionRealityKit: Vector3D, lookAtRealityKit: Vector3D, upRealityKit: Vector3D = Vector3D(0, 1, 0), verticalFOVDegrees: Double, nearMeters: Double = 0.05, farMeters: Double = 2_000, cellIDs: [String] = [], lightingDependencies: [String] = []) {
        self.id=id; self.family=family; self.targetID=targetID; self.positionRealityKit=positionRealityKit; self.lookAtRealityKit=lookAtRealityKit; self.upRealityKit=upRealityKit; self.verticalFOVDegrees=verticalFOVDegrees; self.nearMeters=nearMeters; self.farMeters=farMeters; self.cellIDs=cellIDs; self.lightingDependencies=lightingDependencies
    }
}

public struct RangeBakedAnchor: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let positionOPS: Vector3D
    public init(id: String, positionOPS: Vector3D) { self.id=id; self.positionOPS=positionOPS }
}

/// Whole-candidate source admission is a separate producer assertion from
/// the per-stream sparse row evidence.  Keeping it typed prevents a QA row
/// that happens to be individually loadable from promoting an unadmitted
/// candidate reconciliation into the production renderer.
public struct RangeBakedWholeCandidateReconciliationV28: Codable, Equatable, Sendable {
    public let appearanceConformanceAdmitted: Bool?

    public init(appearanceConformanceAdmitted: Bool? = nil) {
        self.appearanceConformanceAdmitted = appearanceConformanceAdmitted
    }

    public var isProductionRuntimeAdmitted: Bool {
        appearanceConformanceAdmitted == true
    }
}

public struct RangeBakedAssetManifest: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let sceneID: String
    public let source: RangeBakedSourceReceipt
    public let nativeToOPSCalibration: RangeNativeToOPSCalibration
    public let visualCoordinateSystem: String
    public let metersPerUnit: Double
    public let axisTransformApplied: Bool
    public let resources: [RangeBakedResource]
    public let materials: [RangeBakedMaterial]
    public let prototypes: [RangeBakedPrototype]
    public let cells: [RangeBakedCell]
    public let globalCellIDs: [String]
    public let profiles: [RangeBakedQualityProfile]
    public let cameraPresets: [RangeBakedCameraPreset]
    public let anchorsOPS: [RangeBakedAnchor]
    public let physicsScenePath: String
    public let attribution: [String]
    public let lighting: RangeBakedLightingContract?
    /// Typed global source policy for the whole candidate reconciliation.
    /// Missing is deliberately treated as unadmitted by the Native29
    /// production loader; candidate-QA cannot override it.
    public let wholeCandidateReconciliationV28: RangeBakedWholeCandidateReconciliationV28?
    /// Optional source-qualified one-hop forest receiver/caster scope.  Its
    /// absence preserves the conservative cell/owner path for older bundles.
    public let roleScopedShadowSelection: RangeRoleScopedShadowSelection?

    public init(schemaVersion: Int = 1, sceneID: String, source: RangeBakedSourceReceipt, nativeToOPSCalibration: RangeNativeToOPSCalibration = .nativeBlenderYLeftToOPSYRight, visualCoordinateSystem: String, metersPerUnit: Double, axisTransformApplied: Bool, resources: [RangeBakedResource], materials: [RangeBakedMaterial], prototypes: [RangeBakedPrototype], cells: [RangeBakedCell], globalCellIDs: [String] = [], profiles: [RangeBakedQualityProfile], cameraPresets: [RangeBakedCameraPreset], anchorsOPS: [RangeBakedAnchor], physicsScenePath: String, attribution: [String] = [], lighting: RangeBakedLightingContract? = nil, roleScopedShadowSelection: RangeRoleScopedShadowSelection? = nil, wholeCandidateReconciliationV28: RangeBakedWholeCandidateReconciliationV28? = nil) {
        self.schemaVersion=schemaVersion; self.sceneID=sceneID; self.source=source; self.nativeToOPSCalibration=nativeToOPSCalibration; self.visualCoordinateSystem=visualCoordinateSystem; self.metersPerUnit=metersPerUnit; self.axisTransformApplied=axisTransformApplied; self.resources=resources; self.materials=materials; self.prototypes=prototypes; self.cells=cells; self.globalCellIDs=globalCellIDs; self.profiles=profiles; self.cameraPresets=cameraPresets; self.anchorsOPS=anchorsOPS; self.physicsScenePath=physicsScenePath; self.attribution=attribution; self.lighting=lighting; self.roleScopedShadowSelection=roleScopedShadowSelection; self.wholeCandidateReconciliationV28=wholeCandidateReconciliationV28
    }

    /// Source manifests produced by the first Task 1 draft used the mode name
    /// as a string. Keep this source-compatible constructor while emitting the
    /// stronger object form on the wire.
    public init(schemaVersion: Int = 1, sceneID: String, source: RangeBakedSourceReceipt, nativeToOPSCalibration: String, visualCoordinateSystem: String, metersPerUnit: Double, axisTransformApplied: Bool, resources: [RangeBakedResource], materials: [RangeBakedMaterial], prototypes: [RangeBakedPrototype], cells: [RangeBakedCell], globalCellIDs: [String] = [], profiles: [RangeBakedQualityProfile], cameraPresets: [RangeBakedCameraPreset], anchorsOPS: [RangeBakedAnchor], physicsScenePath: String, attribution: [String] = [], lighting: RangeBakedLightingContract? = nil, roleScopedShadowSelection: RangeRoleScopedShadowSelection? = nil, wholeCandidateReconciliationV28: RangeBakedWholeCandidateReconciliationV28? = nil) {
        self.init(schemaVersion: schemaVersion, sceneID: sceneID, source: source, nativeToOPSCalibration: RangeNativeToOPSCalibration(mode: nativeToOPSCalibration), visualCoordinateSystem: visualCoordinateSystem, metersPerUnit: metersPerUnit, axisTransformApplied: axisTransformApplied, resources: resources, materials: materials, prototypes: prototypes, cells: cells, globalCellIDs: globalCellIDs, profiles: profiles, cameraPresets: cameraPresets, anchorsOPS: anchorsOPS, physicsScenePath: physicsScenePath, attribution: attribution, lighting: lighting, roleScopedShadowSelection: roleScopedShadowSelection, wholeCandidateReconciliationV28: wholeCandidateReconciliationV28)
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, sceneID, source, nativeToOPSCalibration, visualCoordinateSystem, metersPerUnit, axisTransformApplied, resources, materials, prototypes, cells, globalCellIDs, profiles, cameraPresets, anchorsOPS, physicsScenePath, attribution, lighting, roleScopedShadowSelection, wholeCandidateReconciliationV28 }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let calibration: RangeNativeToOPSCalibration
        if let value = try? c.decode(RangeNativeToOPSCalibration.self, forKey: .nativeToOPSCalibration) { calibration = value }
        else { calibration = RangeNativeToOPSCalibration(mode: try c.decode(String.self, forKey: .nativeToOPSCalibration)) }
        self.init(schemaVersion: try c.decode(Int.self, forKey: .schemaVersion), sceneID: try c.decode(String.self, forKey: .sceneID), source: try c.decode(RangeBakedSourceReceipt.self, forKey: .source), nativeToOPSCalibration: calibration, visualCoordinateSystem: try c.decode(String.self, forKey: .visualCoordinateSystem), metersPerUnit: try c.decode(Double.self, forKey: .metersPerUnit), axisTransformApplied: try c.decode(Bool.self, forKey: .axisTransformApplied), resources: try c.decode([RangeBakedResource].self, forKey: .resources), materials: try c.decode([RangeBakedMaterial].self, forKey: .materials), prototypes: try c.decode([RangeBakedPrototype].self, forKey: .prototypes), cells: try c.decode([RangeBakedCell].self, forKey: .cells), globalCellIDs: try c.decodeIfPresent([String].self, forKey: .globalCellIDs) ?? [], profiles: try c.decode([RangeBakedQualityProfile].self, forKey: .profiles), cameraPresets: try c.decode([RangeBakedCameraPreset].self, forKey: .cameraPresets), anchorsOPS: try c.decode([RangeBakedAnchor].self, forKey: .anchorsOPS), physicsScenePath: try c.decode(String.self, forKey: .physicsScenePath), attribution: try c.decodeIfPresent([String].self, forKey: .attribution) ?? [], lighting: try c.decodeIfPresent(RangeBakedLightingContract.self, forKey: .lighting), roleScopedShadowSelection: try c.decodeIfPresent(RangeRoleScopedShadowSelection.self, forKey: .roleScopedShadowSelection), wholeCandidateReconciliationV28: try c.decodeIfPresent(RangeBakedWholeCandidateReconciliationV28.self, forKey: .wholeCandidateReconciliationV28))
        let permit = decoder.userInfo[RangeSourceRampWeightManifestPermit.decoderKey] as? RangeSourceRampWeightManifestPermit
        let floorPermit = decoder.userInfo[RangeSourceFloorManifestPermit.decoderKey] as? RangeSourceFloorManifestPermit
        _ = try validated(rampMaterialIDs: (permit?.materialIDs ?? []).union(floorPermit?.rampMaterialIDs ?? []), floorModels: floorPermit?.models ?? [:])
    }

    public func validated() throws -> Self {
        try validated(rampMaterialIDs: [])
    }

    internal func validated(sourceRampWeightAuthority authority: RangeSourceRampWeightAuthority, sourceFloorAuthority: RangeSourceFloorDiagnosticAuthority? = nil) throws -> Self {
        let cohort = try authority.prepare(manifest: self)
        let floor = try sourceFloorAuthority?.prepare(manifest: self)
        return try validated(rampMaterialIDs: cohort.materialIDs, floorModels: floor?.models ?? [:])
    }

    internal func validated(sourceFloorAuthority: RangeSourceFloorDiagnosticAuthority) throws -> Self {
        let family = try sourceFloorAuthority.prepare(manifest: self)
        return try validated(rampMaterialIDs: [], floorModels: family.models)
    }


    private struct ValidationContext {
        let resourceIDs: Set<String>
        let modelIDs: Set<String>
        let textureIDs: Set<String>
        let fieldIDs: Set<String>
        let materialIDs: Set<String>
        let prototypeIDs: Set<String>
        let cellIDs: Set<String>
        let prototypesByID: [String: RangeBakedPrototype]
        let resourcesByID: [String: RangeBakedResource]
    }

    @inline(never)
    private func makeValidationContext() throws -> ValidationContext {
        // Visual assets have their own wire version. Physics/range scene
        // schema 2 is decoded by RangeSceneManifest; accepting it here would
        // silently conflate the two contracts and make a future breaking
        // visual change look loadable.
        guard schemaVersion == 1 else { throw RangeBakedManifestError.unsupportedSchemaVersion(schemaVersion) }
        guard !sceneID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RangeBakedManifestError.emptyID }
        guard source.blendSHA256.count == 64, source.blendSHA256.allSatisfy(\.isHexDigit), source.assetFileCount > 0, source.assetTotalBytes > 0 else { throw RangeBakedManifestError.invalidHash("source") }
        guard nativeToOPSCalibration.mode == "nativeBlenderYLeftToOPSYRight", nativeToOPSCalibration.columnMajor.count == 16, nativeToOPSCalibration.columnMajor.allSatisfy(\.isFinite), nativeToOPSCalibration.columnMajor == [1, 0, 0, 0, 0, -1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1], visualCoordinateSystem == "realityKitYUp", metersPerUnit == 1, axisTransformApplied else { throw RangeBakedManifestError.invalidAxisContract }
        try validatePath(physicsScenePath)
        try unique(resources.map(\.id), kind: "resource")
        try unique(materials.map(\.id), kind: "material")
        try unique(prototypes.map(\.id), kind: "prototype")
        try unique(cells.map(\.id), kind: "cell")
        try unique(profiles.map(\.id), kind: "profile")
        try unique(cameraPresets.map(\.id), kind: "camera")
        try unique(anchorsOPS.map(\.id), kind: "anchor")
        let resourceIDs = Set(resources.map(\.id))
        let modelIDs = Set(resources.filter { $0.kind == .model }.map(\.id))
        let textureIDs = Set(resources.filter { $0.kind == .texture }.map(\.id))
        let fieldIDs = Set(resources.filter { $0.kind == .scalarField }.map(\.id))
        let materialIDs = Set(materials.map(\.id))
        let prototypeIDs = Set(prototypes.map(\.id))
        let cellIDs = Set(cells.map(\.id))
        let prototypesByID = Dictionary(uniqueKeysWithValues: prototypes.map { ($0.id, $0) })
        let resourcesByID = Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) })
        return ValidationContext(
            resourceIDs: resourceIDs,
            modelIDs: modelIDs,
            textureIDs: textureIDs,
            fieldIDs: fieldIDs,
            materialIDs: materialIDs,
            prototypeIDs: prototypeIDs,
            cellIDs: cellIDs,
            prototypesByID: prototypesByID,
            resourcesByID: resourcesByID)
    }

    @inline(never)
    private func validateResources(
        _ context: ValidationContext,
        floorModels: [String: RangeSourceFloorModelBinding]
    ) throws {
        let resourceIDs = context.resourceIDs
        let modelIDs = context.modelIDs
        let fieldIDs = context.fieldIDs
        let prototypesByID = context.prototypesByID
        let resourcesByID = context.resourcesByID
        for resource in resources {
            try validatePath(resource.path)
            if resource.sourceRampWeightMips != nil { try RangeSourceRampWeightContract.validate(resource:resource) }
            try RangeSuppliedTextureContract.validate(resource: resource)
            guard resource.sha256.count == 64, resource.sha256.allSatisfy(\.isHexDigit), resource.estimatedDecodedBytes > 0, resource.triangleCount >= 0, resource.submissionCount > 0, (resource.width ?? 1) > 0, (resource.height ?? 1) > 0, (resource.mipLevels ?? 1) > 0, (resource.channels ?? 1) > 0, resource.uvScale.map(\.isFinite) ?? true else { throw RangeBakedManifestError.invalidValue(resource.id) }
            if resource.kind == .sourceRoleQualificationCatalog {
                guard resource.path.lowercased().hasSuffix(".json"),
                      resource.scalarField == nil,
                      resource.turfSpatial == nil,
                      resource.turfOperationFields == nil,
                      resource.estimatedDecodedBytes <= 8 * 1024 * 1024 else {
                    throw RangeBakedManifestError.invalidValue("source-role-qualification-catalog:\(resource.id)")
                }
            } else if resource.kind == .scalarField {
                guard resource.path.lowercased().hasSuffix(".p29nf"), resource.scalarField != nil else { throw RangeBakedManifestError.invalidValue("scalar-field:\(resource.id)") }
                try validateScalarFieldDescriptor(resource.scalarField!, resourceID: resource.id)
                guard resource.turfSpatial == nil, resource.turfOperationFields == nil else { throw RangeBakedManifestError.invalidValue("unexpected-turf-stream:\(resource.id)") }
            } else if resource.kind == .turfSpatialStream {
                guard resource.path.lowercased().hasSuffix(".json"), resource.scalarField == nil,
                      resource.turfOperationFields == nil, let stream = resource.turfSpatial else {
                    throw RangeBakedManifestError.invalidValue("turf-stream:\(resource.id)")
                }
                try stream.validateWire(resourceID: resource.id)
                guard resource.estimatedDecodedBytes >= stream.indexDecodedBytes else {
                    throw RangeBakedManifestError.invalidValue("turf-stream-estimate:\(resource.id)")
                }
                guard stream.fieldResourceIDs.allSatisfy(fieldIDs.contains),
                      Set(stream.fieldResourceIDs).isSubset(of: Set(resource.dependencies)) else {
                    throw RangeBakedManifestError.unresolvedReference("turf stream field dependency \(resource.id)")
                }
                if let sparse = stream.sparseLODResources {
                    guard sparse.allSatisfy({ resourceIDs.contains($0.resourceID) &&
                                             modelIDs.contains($0.resourceID) }) else {
                        throw RangeBakedManifestError.unresolvedReference("turf sparse model dependency \(resource.id)")
                    }
                    for row in sparse {
                        guard prototypesByID[row.prototypeID] != nil else {
                            throw RangeBakedManifestError.unresolvedReference("turf sparse prototype \(row.prototypeID)")
                        }
                        guard let model = resourcesByID[row.resourceID] else {
                            throw RangeBakedManifestError.unresolvedReference("turf sparse model \(row.resourceID)")
                        }
                        // A present runtime hash is an assertion about the
                        // exact bytes selected by resourceID.  Candidate rows
                        // may omit the assertion, but a stale assertion must
                        // never be tolerated merely because the row remains a
                        // QA candidate.
                        if let runtimeModelSHA256 = row.runtimeModelSHA256 {
                            guard runtimeModelSHA256.caseInsensitiveCompare(model.sha256) == .orderedSame else {
                                throw RangeBakedManifestError.invalidHash("turf sparse model \(row.resourceID)")
                            }
                        }
                        if let sourceNormalBake = row.sourceNormalBake,
                           let sourceMeshbinSHA256 = row.sourceMeshbinSHA256 {
                            guard sourceNormalBake.sourceMeshbinSHA256.caseInsensitiveCompare(sourceMeshbinSHA256) == .orderedSame else {
                                throw RangeBakedManifestError.invalidHash("turf sparse normal source \(row.resourceID)")
                            }
                        }
                        if row.isFinalRuntimeLoadable {
                            guard row.hasHashBoundSourceEvidence else {
                                throw RangeBakedManifestError.invalidValue("turf sparse final evidence \(row.resourceID)")
                            }
                        }
                    }
                }
            } else if resource.kind == .turfOperationFields {
                guard resource.path.lowercased().hasSuffix(".json"), resource.scalarField == nil,
                      resource.turfSpatial == nil, let operation = resource.turfOperationFields else {
                    throw RangeBakedManifestError.invalidValue("turf-operation-fields:\(resource.id)")
                }
                try operation.validate(resourceID: resource.id)
                guard resource.estimatedDecodedBytes >= operation.indexDecodedBytes else {
                    throw RangeBakedManifestError.invalidValue("turf-operation-estimate:\(resource.id)")
                }
            } else {
                guard resource.scalarField == nil, resource.turfSpatial == nil, resource.turfOperationFields == nil else { throw RangeBakedManifestError.invalidValue("unexpected-special-resource:\(resource.id)") }
            }
            try RangeTextureDecodeContract.validateExplicitPolicy(resource)
            if let auxiliaryUV0 = resource.auxiliaryUV0 {
                try auxiliaryUV0.validate(resource: resource)
            }
            if let roofFrame = resource.roofFrame {
                guard resource.auxiliaryUV0 == nil else {
                    throw RangeBakedManifestError.invalidValue("resource-frame-contract-collision:\(resource.id)")
                }
                try roofFrame.validate(resource: resource)
            }
            // Qualification catalogs are JSON proof projections. Their
            // optional attributeContract is descriptive metadata, not an
            // imported geometry UV contract, so it must not require uvNames.
            if resource.attributeContract == RangeSourceFloorMaterialContract.attributeContract {
                guard let model = floorModels[resource.id] else { throw RangeSourceFloorDiagnosticError.missingAuthority }
                try RangeSourceFloorMaterialContract.validateModel(resource, binding: model)
            } else if resource.attributeContract == "native29-source-bunker-corner112-v1" {
                let bindings = materials.compactMap(\.sourceBunker).flatMap(\.models).filter { $0.resourceID == resource.id }
                guard bindings.count == 1 else { throw RangeSourceBunkerError.invalid("bunker-frame-binding") }
                try RangeSourceBunkerCanonical.validateModel(resource, binding: bindings[0])
            } else if resource.kind != .sourceRoleQualificationCatalog,
               let attributeContract = resource.attributeContract {
                guard !attributeContract.isEmpty,
                      let uvNames = resource.uvNames,
                      !uvNames.isEmpty else {
                    throw RangeBakedManifestError.invalidValue("resource-attribute-contract:\(resource.id)")
                }
            }
            guard resource.dependencies.allSatisfy(resourceIDs.contains) else { throw RangeBakedManifestError.unresolvedReference("resource dependency \(resource.id)") }
        }

    }

    @inline(never)
    private func validateLighting(_ context: ValidationContext) throws {
        let resourceIDs = context.resourceIDs
        if let lighting {
            guard !lighting.environmentResourceID.isEmpty,
                  resources.first(where: { $0.id == lighting.environmentResourceID })?.kind == .environment else {
                throw RangeBakedManifestError.unresolvedReference("lighting")
            }
            if let skyID = lighting.cameraSkyResourceID {
                guard !skyID.isEmpty,
                      resources.first(where: { $0.id == skyID })?.kind == .environment else {
                    throw RangeBakedManifestError.unresolvedReference("lighting.cameraSkyResourceID")
                }
            }
            if let cameraSkyProgram = lighting.sourceCameraSkyProgram {
                guard let skyID = lighting.cameraSkyResourceID,
                      lighting.environmentResourceID != skyID,
                      let skyResource = resources.first(where: { $0.id == skyID }) else {
                    throw RangeBakedManifestError.invalidValue("lighting.sourceCameraSkyProgram")
                }
                do {
                    try cameraSkyProgram.validate(expectedResourceID: skyID,
                                                  expectedResourceSHA256: skyResource.sha256,
                                                  expectedResourceKind: skyResource.kind,
                                                  actualWidth: skyResource.width,
                                                  actualHeight: skyResource.height)
                } catch {
                    throw RangeBakedManifestError.invalidValue("lighting.sourceCameraSkyProgram")
                }
            }
            do {
                try lighting.validateSourceWorldProgram(
                    environmentResourceSHA256: resources.first(where: { $0.id == lighting.environmentResourceID })?.sha256 ?? "")
            } catch {
                throw RangeBakedManifestError.invalidValue("lighting.sourceWorldIlluminationProgram")
            }
            guard
                  lighting.rotationEulerRadians.isFinite,
                  lighting.intensityExponent.isFinite,
                  lighting.exposure.isFinite,
                  lighting.sunDirectionRealityKit.isFinite,
                  lighting.sunDirectionRealityKit.magnitude > 1e-9,
                  lighting.sunColorLinear.isFinite,
                  lighting.sunIntensity.isFinite,
                  lighting.sunIntensity >= 0 else {
                throw RangeBakedManifestError.unresolvedReference("lighting")
            }
            if let sunAngularDiameterDegrees = lighting.sunAngularDiameterDegrees {
                guard sunAngularDiameterDegrees.isFinite,
                      sunAngularDiameterDegrees > 0,
                      sunAngularDiameterDegrees <= 180 else {
                    throw RangeBakedManifestError.invalidValue("lighting.sunAngularDiameterDegrees")
                }
            }
            if let twinSun = lighting.twinSun, !twinSun.isValid {
                throw RangeBakedManifestError.invalidValue("lighting.twinSun")
            }
            if let twinSun = lighting.twinSun,
               !twinSun.requiredFieldResourceIDs.allSatisfy(resourceIDs.contains) {
                throw RangeBakedManifestError.unresolvedReference("lighting.twinSun.requiredFieldResourceIDs")
            }
        }

    }

    @inline(never)
    private func validateMaterials(
        _ context: ValidationContext,
        rampMaterialIDs: Set<String>,
        floorModels: [String: RangeSourceFloorModelBinding]
    ) throws {
        let resourceIDs = context.resourceIDs
        let textureIDs = context.textureIDs
        let materialIDs = context.materialIDs
        let fieldIDs = context.fieldIDs
        let resourcesByID = context.resourcesByID
        for material in materials {
            guard !material.id.isEmpty else { throw RangeBakedManifestError.emptyID }
            guard material.mapResourceIDs.values.allSatisfy(textureIDs.contains), material.slotBindings.values.allSatisfy(materialIDs.contains) else { throw RangeBakedManifestError.unresolvedReference("material \(material.id)") }
            let coordinates = material.textureCoordinates ?? [:]
            // `surfMask` is an authored vertex/attribute coordinate contract,
            // not an image slot. v59r2 carries it on the coastal surface
            // material with no corresponding mapResourceID; all other
            // coordinate names must remain explicitly resource-bound.
            guard coordinates.values.allSatisfy(\.isValid),
                  coordinates.keys.allSatisfy({ material.mapResourceIDs[$0] != nil || $0 == "surfMask" }) else {
                throw RangeBakedManifestError.invalidValue("texture-coordinates:\(material.id)")
            }
            guard material.scalarParameters.values.allSatisfy(\.isFinite) else { throw RangeBakedManifestError.invalidValue(material.id) }
            if let randomInvariant = material.sourceMaterialRandomInvariant {
                // Manifest validity only checks the optional record's wire
                // shape.  Authenticated admission is a card-selection
                // decision; an optional, well-formed but unqualified proof
                // must preserve the package's live SourceHero fallback.
                guard randomInvariant.isWireWellFormed else {
                    throw RangeBakedManifestError.invalidValue("source-material-random-invariant:\(material.id)")
                }
            }
            func hasTypedTexture(_ resourceID: String?, semantic: String, colorSpace: String) -> Bool {
                guard let resourceID,
                      let resource = resources.first(where: { $0.id == resourceID }),
                      resource.kind == .texture,
                      resource.semantic?.lowercased() == semantic.lowercased(),
                      resource.colorSpace?.lowercased() == colorSpace.lowercased() else { return false }
                return true
            }
            if material.sourceFloor != nil || material.shaderRecipeID == RangeSourceFloorMaterialContract.recipeID {
                guard !floorModels.isEmpty else { throw RangeSourceFloorDiagnosticError.missingAuthority }
                try RangeSourceFloorMaterialContract.validate(material: material, resourcesByID: resourcesByID)
            }
            if material.sourceRampWeight != nil || material.shaderRecipeID == RangeSourceRampWeightMaterialContract.recipeID {
                try RangeSourceRampWeightMaterialContract.validate(material:material,resourcesByID:resourcesByID)
                // Only a private exact-byte decode permit or an immutable
                // prepared authority can pass this gate. Public validation cannot.
                guard rampMaterialIDs.contains(material.id) else { throw RangeSourceRampWeightError.missingAuthority }
            }
            if material.sourceBunker != nil || material.shaderRecipeID == RangeSourceBunkerContract.recipeID {
                try RangeSourceBunkerContract.validate(material: material, resourcesByID: resourcesByID)
            }
            if material.mulchLinearDiagnostic != nil || material.shaderRecipeID == RangeMulchLinearDiagnosticContract.recipeID {
                try RangeMulchLinearDiagnosticContract.validate(material: material,
                    resourcesByID: Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) }))
            }
            if material.sourceFourImagePBR != nil || material.shaderRecipeID == RangeSourceFourImagePBRContract.recipeID {
                try RangeSourceFourImagePBRContract.validate(material: material,
                    resourcesByID: Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) }))
            }
            if material.sourceNormalMap != nil || material.shaderRecipeID == RangeSourceNormalMapContract.recipeID {
                try RangeSourceNormalMapContract.validate(material: material,
                    resourcesByID: Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) }))
            }
            if material.sourceImageGrade != nil || material.shaderRecipeID == RangeSourceImageGradeContract.recipeID {
                _ = try RangeSourceImageGradeResolver.resolve(material: material,
                    resourcesByID: Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) }),
                    expectedModelIDs: RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: self))
            }
            if material.sourceGeneratedConstantBump != nil || material.shaderRecipeID == RangeSourceGeneratedConstantBumpContract.recipeID {
                _ = try RangeSourceGeneratedConstantBumpResolver.resolve(
                    material: material,
                    resourcesByID: resourcesByID,
                    expectedModelTuples: RangeSourceGeneratedConstantBumpResolver.modelCoverage(materialID: material.id, manifest: self))
            }
            if let recipe = material.shaderRecipeID {
                if recipe == RangeSourceFloorMaterialContract.recipeID || recipe == RangeSourceRampWeightMaterialContract.recipeID || recipe == RangeSourceBunkerContract.recipeID || recipe == RangeMulchLinearDiagnosticContract.recipeID || recipe == RangeSourceImageGradeContract.recipeID || recipe == RangeSourceNormalMapContract.recipeID || recipe == RangeSourceFourImagePBRContract.recipeID || recipe == RangeSourceGeneratedConstantBumpContract.recipeID {
                    // The single shared resolver above owns this typed contract.
                } else if recipe == RangeBakedTreeLeafRecipe.liveColorV1 {
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.liveColorContractV1,
                          material.mode == .pbr,
                          material.doubleSided == true,
                          let sourceRandom = material.scalarParameters["sourceRandom"],
                          sourceRandom.isFinite, (0...1).contains(sourceRandom),
                          material.mapResourceIDs["baseColorResourceID"] != nil,
                          let baseCoordinate = coordinates["baseColorResourceID"],
                          baseCoordinate.uvIndex == 0,
                          baseCoordinate.tangentUVIndex == 0,
                          baseCoordinate.scale.count == 2,
                          baseCoordinate.offset.count == 2,
                          abs(baseCoordinate.scale[0] - 1) <= 1e-6,
                          abs(baseCoordinate.scale[1] - 1) <= 1e-6,
                          abs(baseCoordinate.offset[0]) <= 1e-6,
                          abs(baseCoordinate.offset[1]) <= 1e-6,
                          abs(baseCoordinate.rotationRadians) <= 1e-6 else {
                        throw RangeBakedManifestError.invalidValue("shader-recipe:\(material.id)")
                    }
                    let leafMapKeys = ["baseColorResourceID", "normalResourceID", "roughnessResourceID", "metallicResourceID", "opacityResourceID", "emissionResourceID", "emissiveResourceID"]
                    for key in leafMapKeys where material.mapResourceIDs[key] != nil {
                        guard let coordinate = coordinates[key],
                              coordinate.uvIndex == 0,
                              coordinate.tangentUVIndex == 0,
                              coordinate.scale.count == 2,
                              coordinate.offset.count == 2,
                              abs(coordinate.scale[0] - 1) <= 1e-6,
                              abs(coordinate.scale[1] - 1) <= 1e-6,
                              abs(coordinate.offset[0]) <= 1e-6,
                              abs(coordinate.offset[1]) <= 1e-6,
                              abs(coordinate.rotationRadians) <= 1e-6 else {
                            throw RangeBakedManifestError.invalidValue("shader-recipe-uv:\(material.id):\(key)")
                        }
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.woodGeneratedGradeV1 {
                    let required = [
                        "wood.mappingScaleX", "wood.mappingScaleY", "wood.normalStrength", "wood.warmFactor",
                        "wood.warmR", "wood.warmG", "wood.warmB", "wood.hue",
                        "wood.saturation", "wood.value", "wood.aoFactor", "wood.gradeFactor",
                        "wood.gradeR", "wood.gradeG", "wood.gradeB"
                    ]
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.woodGeneratedGradeContractV1,
                          material.mode == .pbr,
                          material.mapResourceIDs["baseColorResourceID"] != nil,
                          material.mapResourceIDs["roughnessResourceID"] != nil,
                          material.mapResourceIDs["normalResourceID"] != nil,
                          material.mapResourceIDs["ambientOcclusionResourceID"] != nil,
                          hasTypedTexture(material.mapResourceIDs["baseColorResourceID"], semantic: "baseColor", colorSpace: "sRGB"),
                          hasTypedTexture(material.mapResourceIDs["roughnessResourceID"], semantic: "roughness", colorSpace: "Non-Color"),
                          hasTypedTexture(material.mapResourceIDs["normalResourceID"], semantic: "normal", colorSpace: "Non-Color"),
                          hasTypedTexture(material.mapResourceIDs["ambientOcclusionResourceID"], semantic: "ambientOcclusion", colorSpace: "Non-Color"),
                          required.allSatisfy({ material.scalarParameters[$0]?.isFinite == true }),
                          material.scalarParameters["wood.mappingScaleX"]! > 0,
                          material.scalarParameters["wood.mappingScaleY"]! > 0,
                          (0...1).contains(material.scalarParameters["wood.warmFactor"]!),
                          (0...1).contains(material.scalarParameters["wood.aoFactor"]!),
                          (0...1).contains(material.scalarParameters["wood.gradeFactor"]!) else {
                        throw RangeBakedManifestError.invalidValue("wood-shader-recipe:\(material.id)")
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.coastalRockGradeV1 {
                    let connectedSourcePosition = material.shaderContractID == RangeBakedTreeLeafRecipe.coastalConnectedRockContractV1
                    let weatheredContact = material.shaderContractID == RangeBakedTreeLeafRecipe.coastalWeatheredRockContactContractV1
                    let required = ["rock.hueShift", "rock.saturation", "rock.value", "rock.normalStrength", "rock.neutralMix", "rock.wetMinZ", "rock.wetMaxZ", "rock.wetToMin", "rock.wetToMax"] +
                        (connectedSourcePosition ? ["rock.bumpDistance", "rock.bumpFilterWidth", "rock.bumpStrength"] : []) +
                        (weatheredContact ? ["rock.contactDistance", "rock.contactGamma", "rock.contactToMin", "rock.contactToMax"] : [])
                    let identityImageCoordinates: Bool = ["baseColorResourceID", "roughnessResourceID", "normalResourceID"].allSatisfy { key in
                        guard let coordinate = coordinates[key] else { return true }
                        return coordinate.uvIndex == 0 && coordinate.tangentUVIndex == 0 &&
                            coordinate.scale.count == 2 && coordinate.offset.count == 2 &&
                            abs(coordinate.scale[0] - 1) <= 1e-6 && abs(coordinate.scale[1] - 1) <= 1e-6 &&
                            abs(coordinate.offset[0]) <= 1e-6 && abs(coordinate.offset[1]) <= 1e-6 &&
                            abs(coordinate.rotationRadians) <= 1e-6
                    }
                    guard (material.shaderContractID == RangeBakedTreeLeafRecipe.coastalRockGradeContractV1 || connectedSourcePosition || weatheredContact),
                          material.mode == .pbr,
                          material.mapResourceIDs["baseColorResourceID"] != nil,
                          material.mapResourceIDs["roughnessResourceID"] != nil,
                          material.mapResourceIDs["normalResourceID"] != nil,
                          hasTypedTexture(material.mapResourceIDs["baseColorResourceID"], semantic: "baseColor", colorSpace: "sRGB"),
                          hasTypedTexture(material.mapResourceIDs["roughnessResourceID"], semantic: "roughness", colorSpace: "Non-Color"),
                          hasTypedTexture(material.mapResourceIDs["normalResourceID"], semantic: connectedSourcePosition ? "height" : "normal", colorSpace: "Non-Color"),
                          (!connectedSourcePosition || (material.mapResourceIDs["heightResourceID"] == material.mapResourceIDs["normalResourceID"] && hasTypedTexture(material.mapResourceIDs["heightResourceID"], semantic: "height", colorSpace: "Non-Color"))),
                          identityImageCoordinates,
                          required.allSatisfy({ material.scalarParameters[$0]?.isFinite == true }),
                          (0...1).contains(material.scalarParameters["rock.saturation"]!),
                          material.scalarParameters["rock.value"]! >= 0,
                          material.scalarParameters["rock.normalStrength"]! >= 0 && material.scalarParameters["rock.normalStrength"]! <= 8,
                          (0...1).contains(material.scalarParameters["rock.neutralMix"]!),
                          (!weatheredContact || (material.scalarParameters["rock.contactDistance"]! > 0 &&
                            material.scalarParameters["rock.contactGamma"]! > 0 &&
                            material.scalarParameters["rock.contactToMin"]! >= 0 &&
                            material.scalarParameters["rock.contactToMax"]! >= material.scalarParameters["rock.contactToMin"]!)),
                          (!connectedSourcePosition || (material.scalarParameters["rock.bumpDistance"]! > 0 &&
                            material.scalarParameters["rock.bumpFilterWidth"]! > 0 && material.scalarParameters["rock.bumpFilterWidth"]! <= 1 &&
                            material.scalarParameters["rock.bumpStrength"]! >= 0)),
                          ((material.scalarParameters["rock.wetMinZ"]! < material.scalarParameters["rock.wetMaxZ"]! &&
                            material.scalarParameters["rock.wetToMin"]! >= 0 && material.scalarParameters["rock.wetToMax"]! >= 0) ||
                           (material.scalarParameters["rock.wetMinZ"]! > material.scalarParameters["rock.wetMaxZ"]! &&
                           material.scalarParameters["rock.wetToMin"]! == 1 && material.scalarParameters["rock.wetToMax"]! == 1)) else {
                        throw RangeBakedManifestError.invalidValue("coastal-rock-shader-recipe:\(material.id)")
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.coastalSeabedV1 {
                    let required = [
                        "seabed.baseR", "seabed.baseG", "seabed.baseB", "seabed.roughness",
                        "seabed.noiseScale", "seabed.noiseDetail", "seabed.noiseRoughness", "seabed.noiseLacunarity",
                        "seabed.bumpDistance", "seabed.bumpFilterWidth", "seabed.bumpStrength"
                    ]
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.coastalSeabedContractV1,
                          material.mode == .pbr,
                          material.mapResourceIDs.isEmpty,
                          material.textureCoordinates == nil,
                          material.opacityMode == "opaque",
                          required.allSatisfy({ material.scalarParameters[$0]?.isFinite == true }),
                          ["seabed.baseR", "seabed.baseG", "seabed.baseB"].allSatisfy({ (0...1).contains(material.scalarParameters[$0]!) }),
                          (0...1).contains(material.scalarParameters["seabed.roughness"]!),
                          material.scalarParameters["seabed.noiseScale"]! >= 0,
                          material.scalarParameters["seabed.noiseDetail"]! >= 0,
                          material.scalarParameters["seabed.noiseRoughness"]! >= 0,
                          material.scalarParameters["seabed.noiseLacunarity"]! > 0,
                          material.scalarParameters["seabed.bumpDistance"]! >= 0,
                          material.scalarParameters["seabed.bumpFilterWidth"]! > 0,
                          material.scalarParameters["seabed.bumpStrength"]! >= 0 else {
                        throw RangeBakedManifestError.invalidValue("coastal-seabed-shader-recipe:\(material.id)")
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.coastalSurfV1 {
                    let required = [
                        "surf.baseR", "surf.baseG", "surf.baseB", "surf.roughness",
                        "surf.noiseScale", "surf.noiseDetail", "surf.noiseRoughness", "surf.noiseLacunarity",
                        "surf.distortion", "surf.rampLow", "surf.rampHigh"
                    ]
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.coastalSurfContractV1,
                          material.mode == .pbr,
                          material.mapResourceIDs.isEmpty,
                          material.opacityMode == "masked",
                          material.textureCoordinates != nil,
                          required.allSatisfy({ material.scalarParameters[$0]?.isFinite == true }),
                          ["surf.baseR", "surf.baseG", "surf.baseB", "surf.roughness"].allSatisfy({ (0...1).contains(material.scalarParameters[$0]!) }),
                          material.scalarParameters["surf.noiseScale"]! >= 0,
                          material.scalarParameters["surf.noiseDetail"]! >= 0,
                          material.scalarParameters["surf.noiseRoughness"]! >= 0,
                          material.scalarParameters["surf.noiseLacunarity"]! > 0,
                          material.scalarParameters["surf.distortion"]! >= 0,
                          material.scalarParameters["surf.rampLow"]! >= 0,
                          material.scalarParameters["surf.rampHigh"]! > material.scalarParameters["surf.rampLow"]! else {
                        throw RangeBakedManifestError.invalidValue("coastal-surf-shader-recipe:\(material.id)")
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.coastalWaterV1 {
                    let required = [
                        "water.depth0R", "water.depth0G", "water.depth0B",
                        "water.depth1R", "water.depth1G", "water.depth1B",
                        "water.depth2R", "water.depth2G", "water.depth2B",
                        "water.noiseScale", "water.noiseDetail", "water.noiseRoughness", "water.noiseLacunarity",
                        "water.bumpDistance", "water.bumpFilterWidth", "water.bumpStrength", "water.bumpDistortion",
                        "water.roughness", "water.ior", "water.transmission", "water.depthUVIndex"
                    ]
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.coastalWaterContractV1,
                          material.mode == .pbr,
                          material.mapResourceIDs.isEmpty,
                          material.textureCoordinates == nil,
                          material.opacityMode == "opaque",
                          required.allSatisfy({ material.scalarParameters[$0]?.isFinite == true }),
                          material.scalarParameters["water.depthUVIndex"]! == 1,
                          material.scalarParameters["water.noiseScale"]! > 0,
                          material.scalarParameters["water.noiseDetail"]! >= 0,
                          material.scalarParameters["water.noiseRoughness"]! >= 0,
                          material.scalarParameters["water.noiseLacunarity"]! > 0,
                          material.scalarParameters["water.bumpDistance"]! >= 0,
                          material.scalarParameters["water.bumpFilterWidth"]! > 0,
                          material.scalarParameters["water.bumpStrength"]! >= 0,
                          material.scalarParameters["water.bumpDistortion"]! >= 0,
                          material.scalarParameters["water.roughness"]! >= 0,
                          material.scalarParameters["water.roughness"]! <= 1,
                          material.scalarParameters["water.ior"]! > 0,
                          material.scalarParameters["water.transmission"]! >= 0,
                          material.scalarParameters["water.transmission"]! <= 1 else {
                        throw RangeBakedManifestError.invalidValue("coastal-water-shader-recipe:\(material.id)")
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.nestedFoliageV1 {
                    let required = [
                        "foliage.hueShift", "foliage.saturation", "foliage.value",
                        "foliage.translucency", "foliage.opacityChannel",
                        "foliage.opacityScale", "foliage.opacityThreshold",
                        "foliage.opacityUsesSRGB", "foliage.variantMode",
                        "foliage.randomGain", "foliage.randomBias",
                        "foliage.backfaceGrade", "foliage.backfaceTarget",
                        "foliage.translucencyHue", "foliage.translucencySaturation"
                    ]
                    let opacityUsesSRGB = material.scalarParameters["foliage.opacityUsesSRGB"] == 1
                    let opacitySemantic = opacityUsesSRGB ? "color" : "opacity"
                    let opacityColorSpace = opacityUsesSRGB ? "sRGB" : "Non-Color"
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.nestedFoliageContractV1,
                          material.mode == .pbr,
                          material.opacityMode?.lowercased() == "blend",
                          material.doubleSided == true,
                          material.mapResourceIDs["baseColorResourceID"] != nil,
                          material.mapResourceIDs["roughnessResourceID"] != nil,
                          material.mapResourceIDs["normalResourceID"] != nil,
                          material.mapResourceIDs["opacityResourceID"] != nil,
                          hasTypedTexture(material.mapResourceIDs["baseColorResourceID"], semantic: "baseColor", colorSpace: "sRGB"),
                          hasTypedTexture(material.mapResourceIDs["roughnessResourceID"], semantic: "roughness", colorSpace: "Non-Color"),
                          hasTypedTexture(material.mapResourceIDs["normalResourceID"], semantic: "normal", colorSpace: "Non-Color"),
                          hasTypedTexture(material.mapResourceIDs["opacityResourceID"], semantic: opacitySemantic, colorSpace: opacityColorSpace),
                          material.mapResourceIDs["emissionResourceID"].map({ id in
                              resources.first(where: { $0.id == id })?.semantic?.lowercased() == "emission"
                          }) ?? true,
                          required.allSatisfy({ material.scalarParameters[$0]?.isFinite == true }),
                          // Blender's HSV group permits authored saturation
                          // above one (for example shrub04/Jacaranda=1.1).
                          // Preserve that source grade; only reject negative
                          // or non-finite values rather than clamping it.
                          material.scalarParameters["foliage.saturation"]! >= 0,
                          material.scalarParameters["foliage.value"]! >= 0,
                          (0...1).contains(material.scalarParameters["foliage.translucency"]!),
                          material.scalarParameters["foliage.opacityChannel"]! == 0 || material.scalarParameters["foliage.opacityChannel"]! == 1,
                          material.scalarParameters["foliage.opacityScale"]! >= 0,
                          (0...1).contains(material.scalarParameters["foliage.opacityThreshold"]!),
                          ["foliage.variantMode", "foliage.randomGain", "foliage.randomBias",
                           "foliage.backfaceGrade", "foliage.backfaceTarget",
                           "foliage.translucencyHue", "foliage.translucencySaturation"]
                            .allSatisfy({ material.scalarParameters[$0]!.isFinite }),
                          [0.0, 1.0, 2.0, 3.0, 4.0].contains(material.scalarParameters["foliage.variantMode"]!),
                          material.scalarParameters["foliage.randomGain"]! >= 0,
                          material.scalarParameters["foliage.randomBias"]! >= 0,
                          material.scalarParameters["foliage.backfaceGrade"]! >= 0,
                          (0...1).contains(material.scalarParameters["foliage.backfaceTarget"]!),
                          material.scalarParameters["foliage.translucencySaturation"]! >= 0 else {
                        throw RangeBakedManifestError.invalidValue("nested-foliage-shader-recipe:\(material.id)")
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.sourceGeneratedPBRV1 {
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.sourceGeneratedPBRContractV1,
                          material.mode == .pbr,
                          material.opacityMode?.lowercased() == "opaque",
                          material.sourceCoordinateContract == "source-generated-object-local-v1",
                          material.textureCoordinates == nil,
                          let baseID = material.mapResourceIDs["baseColorResourceID"],
                          hasTypedTexture(baseID, semantic: "baseColor", colorSpace: "sRGB"),
                          material.scalarParameters["Metallic"]?.isFinite == true,
                          material.scalarParameters["Roughness"]?.isFinite == true,
                          material.scalarParameters["Alpha"]?.isFinite == true,
                          (0...1).contains(material.scalarParameters["Metallic"]!),
                          (0...1).contains(material.scalarParameters["Roughness"]!),
                          (0...1).contains(material.scalarParameters["Alpha"]!) else {
                        throw RangeBakedManifestError.invalidValue("source-generated-pbr-shader-recipe:\(material.id)")
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.roofGeneratedBumpV1 {
                    let required = [
                        "roof.baseR", "roof.baseG", "roof.baseB", "roof.roughness",
                        "roof.noiseScale", "roof.noiseDetail", "roof.noiseRoughness",
                        "roof.noiseLacunarity", "roof.bumpDistance", "roof.bumpFilterWidth",
                        "roof.bumpStrength"
                    ]
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.roofGeneratedBumpContractV1,
                          material.mode == .pbr,
                          material.opacityMode?.lowercased() == "opaque",
                          required.allSatisfy({ material.scalarParameters[$0]?.isFinite == true }),
                          ["roof.baseR", "roof.baseG", "roof.baseB", "roof.roughness"].allSatisfy({ (0...1).contains(material.scalarParameters[$0]!) }),
                          material.scalarParameters["roof.noiseScale"]! >= 0,
                          material.scalarParameters["roof.noiseDetail"]! >= 0,
                          material.scalarParameters["roof.noiseRoughness"]! >= 0,
                          material.scalarParameters["roof.noiseLacunarity"]! > 0,
                          material.scalarParameters["roof.bumpDistance"]! >= 0,
                          material.scalarParameters["roof.bumpFilterWidth"]! > 0,
                          material.scalarParameters["roof.bumpStrength"]! >= 0 else {
                        throw RangeBakedManifestError.invalidValue("roof-generated-shader-recipe:\(material.id)")
                    }
                } else if recipe == RangeBakedTreeLeafRecipe.fixedFanRadianceV1 {
                    let required = ["fixedFan.rectMinX", "fixedFan.rectMinY", "fixedFan.rectMaxX", "fixedFan.rectMaxY", "fixedFan.decodeScale", "fixedFan.physicalWidth", "fixedFan.physicalHeight"]
                    guard material.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1,
                          material.mode == .pbr,
                          material.doubleSided == true,
                          material.opacityMode?.lowercased() == "blend",
                          let atlasID = material.mapResourceIDs["fixedFanAtlasResourceID"],
                          let metadataID = material.mapResourceIDs["fixedFanMetadataResourceID"],
                          resources.first(where: { $0.id == atlasID })?.kind == .texture,
                          resources.first(where: { $0.id == atlasID })?.semantic?.lowercased() == "fixedfanradiance",
                          resources.first(where: { $0.id == atlasID })?.colorSpace?.lowercased() == "non-color",
                          resources.first(where: { $0.id == metadataID })?.kind == .texture,
                          resources.first(where: { $0.id == metadataID })?.semantic?.lowercased() == "fixedfanmetadata",
                          resources.first(where: { $0.id == metadataID })?.colorSpace?.lowercased() == "non-color",
                          resources.first(where: { $0.id == metadataID })?.channels == 4,
                          resources.first(where: { $0.id == metadataID })?.mipLevels == 1,
                          required.allSatisfy({ material.scalarParameters[$0]?.isFinite == true }),
                          material.scalarParameters["fixedFan.rectMinX"]! >= 0,
                          material.scalarParameters["fixedFan.rectMinY"]! >= 0,
                          material.scalarParameters["fixedFan.rectMinX"]! <= 1,
                          material.scalarParameters["fixedFan.rectMinY"]! <= 1,
                          material.scalarParameters["fixedFan.rectMaxX"]! > material.scalarParameters["fixedFan.rectMinX"]!,
                          material.scalarParameters["fixedFan.rectMaxY"]! > material.scalarParameters["fixedFan.rectMinY"]!,
                          material.scalarParameters["fixedFan.rectMaxX"]! <= 1,
                          material.scalarParameters["fixedFan.rectMaxY"]! <= 1,
                          material.scalarParameters["fixedFan.decodeScale"]! > 0,
                          material.scalarParameters["fixedFan.physicalWidth"]! > 0,
                          material.scalarParameters["fixedFan.physicalHeight"]! > 0 else {
                        throw RangeBakedManifestError.invalidValue("fixed-fan-shader-recipe:\(material.id)")
                    }
                } else {
                    throw RangeBakedManifestError.invalidValue("shader-recipe:\(material.id)")
                }
            } else {
                guard material.shaderContractID == nil else { throw RangeBakedManifestError.invalidValue("shader-contract:\(material.id)") }
            }
            if let grassField = material.grassField {
                guard material.mode == .pbr,
                      fieldIDs.contains(grassField.fieldResourceID), !grassField.sourceMaterialName.isEmpty,
                      grassField.baseColorLinear.isFinite, grassField.daylightReflectanceLinear.isFinite,
                      grassField.sourceRootNormal.isFinite, grassField.sourceRootNormal.magnitude > 0,
                      grassField.sourceNormalSpace == "source-world-space",
                      grassField.sourceAttributeEncoding == "uv1-height-tone-float2-v1",
                      grassField.leafNormalWeight >= 0, grassField.rootNormalWeight >= 0,
                      grassField.roughness.isFinite && grassField.roughness >= 0,
                      grassField.specularIORLevel.isFinite && grassField.specularIORLevel >= 0,
                      grassField.translucentMix.isFinite && (0...1).contains(grassField.translucentMix),
                      RangeBakedGrassMaterialBinding.isValidRamp(grassField.broadTone),
                      RangeBakedGrassMaterialBinding.isValidRamp(grassField.rootToCut) else {
                    throw RangeBakedManifestError.unresolvedReference("grass-field:\(material.id)")
                }
            }
            if let floorField = material.floorField {
                let compatibilityValid: Bool = {
                    guard let id = floorField.compatibilityTextureResourceID else { return true }
                    guard let resource = resources.first(where: { $0.id == id }) else { return false }
                    return floorField.compatibilityTextureEncoding == "macro-field-standard-micro-nativexy-v1" &&
                        resource.kind == .texture && resource.width == 2048 &&
                        (resource.height ?? 0) >= 10 && resource.semantic == "raw" &&
                        resource.colorSpace == "scene-linear-HDR"
                }()
                let forestShadowValid: Bool = {
                    guard floorField.isValidForestShadowBinding else { return false }
                    if let packedID = floorField.forestShadowPackedResourceID {
                        guard let packed = resources.first(where: { $0.id == packedID }) else { return false }
                        let packedWidth = Int64(packed.width ?? 0)
                        let packedHeight = Int64(packed.height ?? 0)
                        let packedMinimumBytes: Int64 = {
                            guard packedWidth > 0, packedHeight > 0 else { return 0 }
                            let (pixels, pixelOverflow) = packedWidth.multipliedReportingOverflow(by: packedHeight)
                            let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 8)
                            return pixelOverflow || byteOverflow ? Int64.max : bytes
                        }()
                        return material.mapResourceIDs["forestShadowPacked"] == packedID &&
                            packed.kind == .texture &&
                            packed.format == "RGBA16Float" && (packed.width ?? 0) > 0 && (packed.height ?? 0) > 0 &&
                            packed.channels == 4 && packed.mipLevels == 1 &&
                            packedMinimumBytes > 0 && packed.estimatedDecodedBytes >= packedMinimumBytes &&
                            packed.semantic?.lowercased() == "forest-shadow-packed-rgba16float" &&
                            packed.colorSpace?.lowercased().contains("scene-linear") == true &&
                            floorField.forestShadowFieldResourceID == nil &&
                            floorField.forestShadowMaskResourceID == nil
                    }
                    guard let fieldID = floorField.forestShadowFieldResourceID,
                          let maskID = floorField.forestShadowMaskResourceID else {
                        return floorField.forestShadowFieldResourceID == nil &&
                            floorField.forestShadowMaskResourceID == nil
                    }
                    guard let field = resources.first(where: { $0.id == fieldID }),
                          let mask = resources.first(where: { $0.id == maskID }) else { return false }
                    return field.kind == .texture && mask.kind == .texture &&
                        material.mapResourceIDs["forestShadowField"] == fieldID &&
                        material.mapResourceIDs["forestShadowMask"] == maskID &&
                        field.semantic?.lowercased() == "forest-shadow-ratio-field" &&
                        mask.semantic?.lowercased() == "forest-shadow-validity-mask" &&
                        field.colorSpace?.lowercased().contains("scene-linear") == true &&
                        mask.colorSpace?.lowercased() == "non-color"
                }()
                guard material.mode == .pbr,
                      floorField.isValid,
                      compatibilityValid,
                      forestShadowValid,
                      resourceIDs.contains(floorField.microColorResourceID),
                      resourceIDs.contains(floorField.microAOResourceID),
                      resourceIDs.contains(floorField.heightResourceID),
                      resourceIDs.contains(floorField.macroWorldPaletteResourceID),
                      resourceIDs.contains(floorField.macroMowingToneResourceID),
                      resources.first(where: { $0.id == floorField.microColorResourceID })?.kind == .texture,
                      resources.first(where: { $0.id == floorField.microAOResourceID })?.kind == .texture,
                      resources.first(where: { $0.id == floorField.heightResourceID })?.kind == .texture,
                      resources.first(where: { $0.id == floorField.macroWorldPaletteResourceID })?.kind == .texture,
                      resources.first(where: { $0.id == floorField.macroMowingToneResourceID })?.kind == .texture,
                      material.mapResourceIDs["floorMicroColor"] == floorField.microColorResourceID,
                      material.mapResourceIDs["floorMicroAO"] == floorField.microAOResourceID,
                      material.mapResourceIDs["floorHeight"] == floorField.heightResourceID,
                      material.mapResourceIDs["floorWorldPalette"] == floorField.macroWorldPaletteResourceID,
                      material.mapResourceIDs["floorMowingTone"] == floorField.macroMowingToneResourceID,
                      hasTypedTexture(floorField.microColorResourceID, semantic: "color", colorSpace: "sRGB"),
                      hasTypedTexture(floorField.microAOResourceID, semantic: "scalar", colorSpace: "Non-Color"),
                      hasTypedTexture(floorField.heightResourceID, semantic: "height", colorSpace: "Non-Color"),
                      hasTypedTexture(floorField.macroWorldPaletteResourceID, semantic: "raw", colorSpace: "scene-linear-HDR"),
                      hasTypedTexture(floorField.macroMowingToneResourceID, semantic: "raw", colorSpace: "scene-linear-HDR") else {
                    throw RangeBakedManifestError.unresolvedReference("floor-field:\(material.id)")
                }
            }
            if let floorLive = material.floorLive {
                let imageKeys = ["baseColor", "normal", "roughness", "height", "ambientOcclusion"]
                let forestShadowValid: Bool = {
                    if let packedID = floorLive.forestShadowPackedResourceID {
                        guard floorLive.isValid, let packed = resources.first(where: { $0.id == packedID }) else { return false }
                        let packedWidth = Int64(packed.width ?? 0)
                        let packedHeight = Int64(packed.height ?? 0)
                        let packedMinimumBytes: Int64 = {
                            guard packedWidth > 0, packedHeight > 0 else { return 0 }
                            let (pixels, pixelOverflow) = packedWidth.multipliedReportingOverflow(by: packedHeight)
                            let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 8)
                            return pixelOverflow || byteOverflow ? Int64.max : bytes
                        }()
                        return floorLive.program["familyKind"] == "turf" &&
                            packed.kind == .texture &&
                            packed.format == "RGBA16Float" && (packed.width ?? 0) > 0 && (packed.height ?? 0) > 0 &&
                            packed.channels == 4 && packed.mipLevels == 1 &&
                            packedMinimumBytes > 0 && packed.estimatedDecodedBytes >= packedMinimumBytes &&
                            material.mapResourceIDs["forestShadowPacked"] == packedID &&
                            packed.semantic?.lowercased() == "forest-shadow-packed-rgba16float" &&
                            packed.colorSpace?.lowercased().contains("scene-linear") == true &&
                            floorLive.forestShadowFieldResourceID == nil &&
                            floorLive.forestShadowMaskResourceID == nil
                    }
                    guard let fieldID = floorLive.forestShadowFieldResourceID,
                          let maskID = floorLive.forestShadowMaskResourceID else {
                        return floorLive.forestShadowFieldResourceID == nil &&
                            floorLive.forestShadowMaskResourceID == nil &&
                            floorLive.forestShadowBoundsNativeXY == nil &&
                            floorLive.forestShadowEncoding == nil
                    }
                    guard floorLive.isValid,
                          let field = resources.first(where: { $0.id == fieldID }),
                          let mask = resources.first(where: { $0.id == maskID }) else { return false }
                    return floorLive.program["familyKind"] == "turf" &&
                        field.kind == .texture && mask.kind == .texture &&
                        material.mapResourceIDs["forestShadowField"] == fieldID &&
                        material.mapResourceIDs["forestShadowMask"] == maskID &&
                        field.semantic?.lowercased() == "forest-shadow-ratio-field" &&
                        mask.semantic?.lowercased() == "forest-shadow-validity-mask" &&
                        field.colorSpace?.lowercased().contains("scene-linear") == true &&
                        mask.colorSpace?.lowercased() == "non-color"
                }()
                guard material.mode == .pbr,
                      floorLive.isValid,
                      forestShadowValid,
                      floorLive.sourceHash == source.blendSHA256.lowercased(),
                      imageKeys.allSatisfy({ key in
                          guard let id = floorLive.imageResourceIDs[key],
                                let resource = resources.first(where: { $0.id == id }) else { return false }
                          let mapKey = "floorLive\(key.prefix(1).uppercased())\(key.dropFirst())"
                          let expectedSemantic: String
                          let expectedColorSpace: String
                          switch key {
                          case "baseColor": expectedSemantic = "baseColor"; expectedColorSpace = "sRGB"
                          case "normal": expectedSemantic = "normal"; expectedColorSpace = "Non-Color"
                          case "roughness": expectedSemantic = "roughness"; expectedColorSpace = "Non-Color"
                          case "height": expectedSemantic = "height"; expectedColorSpace = "Non-Color"
                          default: expectedSemantic = "ambientOcclusion"; expectedColorSpace = "Non-Color"
                          }
                          return resource.kind == .texture && material.mapResourceIDs[mapKey] == id &&
                              resource.semantic?.lowercased() == expectedSemantic.lowercased() &&
                              resource.colorSpace?.lowercased() == expectedColorSpace.lowercased()
                      }) else {
                    throw RangeBakedManifestError.unresolvedReference("floor-live:\(material.id)")
                }
            }
        }

    }

    @inline(never)
    private func validatePrototypes(_ context: ValidationContext) throws {
        let modelIDs = context.modelIDs
        let materialIDs = context.materialIDs
        let resourcesByID = context.resourcesByID
        for prototype in prototypes {
            guard !prototype.category.isEmpty, prototype.boundsMinimum.isFinite, prototype.boundsMaximum.isFinite, prototype.boundsMaximum.x >= prototype.boundsMinimum.x, prototype.boundsMaximum.y >= prototype.boundsMinimum.y, prototype.boundsMaximum.z >= prototype.boundsMinimum.z else { throw RangeBakedManifestError.invalidBounds(prototype.id) }
            guard !prototype.lods.isEmpty else { throw RangeBakedManifestError.invalidValue(prototype.id) }
            guard prototype.materialBindings.values.allSatisfy(materialIDs.contains), prototype.lodMaterialBindings.keys.allSatisfy({ lodID in prototype.lods.contains(where: { $0.id == lodID }) }) else { throw RangeBakedManifestError.unresolvedReference("prototype material \(prototype.id)") }
            try unique(prototype.lods.map(\.id), kind: "lod \(prototype.id)")
            for lod in prototype.lods { guard modelIDs.contains(lod.resourceID), lod.minProjectedPixels.isFinite && lod.minProjectedPixels >= 0, lod.maxProjectedPixels.map({ $0.isFinite && $0 >= lod.minProjectedPixels }) ?? true, lod.triangleCount >= 0 else { throw RangeBakedManifestError.unresolvedReference("lod \(lod.id)") }; if let bindings = prototype.lodMaterialBindings[lod.id] { guard bindings.values.allSatisfy(materialIDs.contains) else { throw RangeBakedManifestError.unresolvedReference("lod material \(lod.id)") } } }
            if let partitionedChildren = prototype.partitionedChildren {
                guard !partitionedChildren.isEmpty,
                      Set(partitionedChildren.map(\.resourceID)).count == partitionedChildren.count,
                      partitionedChildren.allSatisfy({ child in
                          child.isValid && modelIDs.contains(child.resourceID) &&
                              child.materialIDs.allSatisfy(materialIDs.contains)
                      }) else {
                    // A source mesh can be partitioned entirely into
                    // unbaked caster children when none of its authored
                    // slots is field-ground. Child roles remain explicit and
                    // validated above; requiring both roles here rejected
                    // the three v59r2 mixed-source landforms before the
                    // renderer could inspect their source evidence.
                    throw RangeBakedManifestError.invalidValue("partitioned-children:\(prototype.id)")
                }
                let expectedTriangleCount = prototype.lods.first.map { $0.triangleCount } ?? 0
                guard expectedTriangleCount <= 0 || partitionedChildren.reduce(0) { $0 + $1.triangleCount } == expectedTriangleCount else {
                    throw RangeBakedManifestError.invalidValue("partitioned-triangle-accounting:\(prototype.id)")
                }
            }
            if let fixedFan = prototype.fixedFan {
                let heroResourceID = prototype.lods.first(where: { $0.id == "native" })?.resourceID ?? prototype.lods.first?.resourceID
                guard let heroResourceID else { throw RangeBakedManifestError.unresolvedReference("fixed-fan-hero:\(prototype.id)") }
                try fixedFan.validate(prototypeID: prototype.id, sourceHash: source.blendSHA256, heroResourceID: heroResourceID, resourcesByID: resourcesByID)
                let cardLods = prototype.lods.filter { $0.resourceID == fixedFan.cardModelResourceID }
                guard !cardLods.isEmpty else {
                    throw RangeBakedManifestError.unresolvedReference("fixed-fan-card-lod:\(prototype.id)")
                }
                // A shared physical shelf is a typed contract between the
                // selected card material and the fixed-fan descriptor.  The
                // descriptor's resource validation alone is insufficient:
                // a material could otherwise enable the ABI while pointing
                // at a same-sized, unrelated texture.  Keep this check on
                // card bindings only; SourceHero materials use their own
                // closure and must never be required to carry card fields.
                func sharedPhysicalShelfMaterialValid(
                    _ material: RangeBakedMaterial,
                    expectedAtlasID: String,
                    expectedMetadataID: String
                ) -> Bool {
                    let p = material.scalarParameters
                    let enabledKey = "fixedFan.sharedPhysicalShelfEnabled"
                    let widthKey = "fixedFan.sharedPhysicalShelfWidth"
                    let heightKey = "fixedFan.sharedPhysicalShelfHeight"
                    let mipKey = "fixedFan.sharedPhysicalShelfMipLevels"
                    let physicalIDKey = "fixedFanSharedPhysicalShelfResourceID"
                    let hasMaterialFields = p[enabledKey] != nil ||
                        p[widthKey] != nil || p[heightKey] != nil ||
                        p[mipKey] != nil || material.mapResourceIDs[physicalIDKey] != nil
                    guard let shared = fixedFan.sharedPhysicalStorage else {
                        // Legacy fixed-fan records have no shared shelf
                        // fields.  A partial or enabled new record without a
                        // typed descriptor is malformed rather than a
                        // legacy fallback.
                        return !hasMaterialFields
                    }
                    guard p[enabledKey].map({ $0.isFinite && abs($0 - 1.0) <= 1.0e-9 }) == true,
                          p[widthKey].map({ $0.isFinite && abs($0 - Double(shared.physicalWidth)) <= 1.0e-9 }) == true,
                          p[heightKey].map({ $0.isFinite && abs($0 - Double(shared.physicalHeight)) <= 1.0e-9 }) == true,
                          p[mipKey].map({ $0.isFinite && abs($0 - Double(shared.mipLevels)) <= 1.0e-9 }) == true,
                          material.mapResourceIDs[physicalIDKey] == shared.physicalResourceID,
                          material.mapResourceIDs["fixedFanAtlasResourceID"] == expectedAtlasID,
                          material.mapResourceIDs["fixedFanMetadataResourceID"] == expectedMetadataID,
                          let physical = resourcesByID[shared.physicalResourceID],
                          physical.kind == .texture,
                          physical.width == shared.physicalWidth,
                          physical.height == shared.physicalHeight,
                          physical.mipLevels == shared.mipLevels,
                          physical.sha256.caseInsensitiveCompare(shared.physicalResourceSHA256) == .orderedSame else {
                        return false
                    }
                    return true
                }
                // The card resource, profile-specific atlas, combined
                // metadata and their bytes are one consumed bank.  Resource
                // existence alone is insufficient: a crossed Shrub02/
                // Shrub04 card must decline admission even when both files
                // are present in the package.
                let independentAuthority = RangeBakedSourceMaterialRandomAuthority.records.values.first { $0.prototypeID == prototype.id }
                if let authority = independentAuthority {
                    guard let expectedCardSHA = authority.bankResourceSHA256ByID[fixedFan.cardModelResourceID],
                          let cardResource = resourcesByID[fixedFan.cardModelResourceID],
                          cardResource.kind == .model,
                          cardResource.sha256.caseInsensitiveCompare(expectedCardSHA) == .orderedSame,
                          let metadataID = fixedFan.metadataResourceID,
                          let expectedMetadataSHA = authority.bankResourceSHA256ByID[metadataID],
                          let metadataResource = resourcesByID[metadataID],
                          metadataResource.sha256.caseInsensitiveCompare(expectedMetadataSHA) == .orderedSame else {
                        throw RangeBakedManifestError.invalidHash("fixed-fan-bank:\(prototype.id)")
                    }
                    for cardLOD in cardLods {
                        guard let profileIDs = cardLOD.profileIDs, !profileIDs.isEmpty else {
                            throw RangeBakedManifestError.invalidValue("fixed-fan-card-profile:\(prototype.id):\(cardLOD.id)")
                        }
                        let bindings = prototype.lodMaterialBindings[cardLOD.id] ?? prototype.materialBindings
                        for profileID in profileIDs {
                            let authorityProfile = profileID == "balanced" ? "quality" : profileID
                            guard let profileBank = authority.profileBanks[profileID] ?? authority.profileBanks[authorityProfile],
                                  let atlasID = fixedFan.profileAtlasResourceIDs?[profileID] ?? fixedFan.profileAtlasResourceIDs?[authorityProfile],
                                  atlasID == profileBank.atlasResourceID,
                                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(profileBank.atlasSHA256),
                                  let atlasResource = resourcesByID[atlasID],
                                  atlasResource.kind == .texture,
                                  atlasResource.sha256.caseInsensitiveCompare(profileBank.atlasSHA256) == .orderedSame,
                                  let metadataID = fixedFan.metadataResourceID,
                                  metadataID == profileBank.metadataResourceID,
                                  let metadataResource = resourcesByID[metadataID],
                                  metadataResource.kind == .texture,
                                  metadataResource.width == profileBank.metadataWidth,
                                  metadataResource.height == profileBank.metadataHeight,
                                  RangeBakedTurfSpatialStreamDescriptor.isSHA256(profileBank.metadataSHA256),
                                  metadataResource.sha256.caseInsensitiveCompare(profileBank.metadataSHA256) == .orderedSame,
                                  fixedFan.metadataRowsByProfile?[profileID] == profileBank.metadataRow,
                                  abs(Double(profileBank.metadataRow) / Double(max(1, profileBank.metadataHeight - 1)) - profileBank.metadataRowNormalized) <= 1.0e-12,
                                  bindings.values.allSatisfy({ materialID in
                                      guard let material = materials.first(where: { $0.id == materialID }) else { return false }
                                      let p = material.scalarParameters
                                      let row = p["fixedFan.metadataRow"]
                                      let rowNormalized = p["fixedFan.metadataRowNormalized"]
                                      return material.mapResourceIDs["fixedFanAtlasResourceID"] == atlasID &&
                                          material.mapResourceIDs["fixedFanMetadataResourceID"] == metadataID &&
                                          sharedPhysicalShelfMaterialValid(material, expectedAtlasID: atlasID, expectedMetadataID: metadataID) &&
                                          p["fixedFan.metadataEnabled"] == 1 &&
                                          p["fixedFan.metadataTexelsPerCard"] == Double(profileBank.metadataTexelsPerCard) &&
                                          row.map({ $0.isFinite && abs($0 - Double(profileBank.metadataRow)) <= 1.0e-6 }) == true &&
                                          rowNormalized.map({ $0.isFinite && abs($0 - profileBank.metadataRowNormalized) <= 1.0e-9 }) == true
                                  }) else {
                                throw RangeBakedManifestError.invalidHash("fixed-fan-profile-bank:\(prototype.id):\(profileID)")
                            }
                        }
                    }
                }
                let expectedFanBoundsCenter = Vector3D(
                    (prototype.boundsMinimum.x + prototype.boundsMaximum.x) * 0.5,
                    (prototype.boundsMinimum.y + prototype.boundsMaximum.y) * 0.5,
                    (prototype.boundsMinimum.z + prototype.boundsMaximum.z) * 0.5)
                func fixedFanBoundsCenterMatches(_ material: RangeBakedMaterial) -> Bool {
                    guard let x = material.scalarParameters["fixedFan.boundsCenter.x"],
                          let y = material.scalarParameters["fixedFan.boundsCenter.y"],
                          let z = material.scalarParameters["fixedFan.boundsCenter.z"],
                          x.isFinite, y.isFinite, z.isFinite else { return false }
                    return abs(x - expectedFanBoundsCenter.x) <= 1.0e-6 &&
                        abs(y - expectedFanBoundsCenter.y) <= 1.0e-6 &&
                        abs(z - expectedFanBoundsCenter.z) <= 1.0e-6
                }
                // The contract's view rectangles and atlas IDs are the source
                // of truth for the material consumed by the card LOD.  A
                // different material alias on the same raw card geometry is
                // allowed, but it must still point at the fixed-fan atlas and
                // use normalized rectangles; otherwise the renderer could
                // silently bind a native/first-material fallback.
                for cardLOD in cardLods {
                    let bindings = prototype.lodMaterialBindings[cardLOD.id] ?? prototype.materialBindings
                    guard !bindings.isEmpty else { throw RangeBakedManifestError.unresolvedReference("fixed-fan-card-material:\(prototype.id):\(cardLOD.id)") }
                    for materialID in bindings.values {
                        guard let material = materials.first(where: { $0.id == materialID }) else {
                            throw RangeBakedManifestError.unresolvedReference("fixed-fan-card-material:\(prototype.id):\(materialID)")
                        }
                        let fixedFanGridParametersValid: Bool = {
                            guard let grid = fixedFan.grid else { return true }
                            let p = material.scalarParameters
                            guard p["fixedFan.gridEnabled"] == 1,
                                  p["fixedFan.gridAzimuthCount"] == Double(grid.azimuthCount),
                                  p["fixedFan.gridElevationCount"] == Double(grid.elevationCount),
                                  p["fixedFan.gridViewCount"] == Double(grid.viewCount),
                                  p["fixedFan.gridLightBucketCount"] == Double(grid.lightBucketIDs.count),
                                  p["fixedFan.lightBucketMode"].map({ value in
                                      let expected = fixedFan.lightBucketMode == "absolute-instance-yaw" ? 1.0 : 0.0
                                      return value.isFinite && abs(value - expected) <= 1.0e-6
                                  }) ?? (fixedFan.lightBucketMode == nil),
                                  fixedFan.poleCoveragePolicy.map({ policy in
                                      guard let value = p["fixedFan.poleCoverageMaxAngularErrorDegrees"], value.isFinite else { return false }
                                      return abs(value - policy.maxAngularErrorDegrees) <= 1.0e-6
                                  }) ?? true,
                                  let bucket = p["fixedFan.gridLightBucketIndex"], bucket.isFinite, bucket >= 0, bucket < Double(grid.lightBucketIDs.count),
                                  p["fixedFan.boundsCenter.x"]?.isFinite == true,
                                  p["fixedFan.boundsCenter.y"]?.isFinite == true,
                                  p["fixedFan.boundsCenter.z"]?.isFinite == true else { return false }
                            // The Metal ABI carries two SIMD4 quartets, so
                            // publication may use up to eight elevation rows
                            // (including a shallow negative ring and an
                            // explicit pole).  Validate every declared row;
                            // silently checking only the historical first
                            // four would admit a manifest the shader cannot
                            // consume deterministically.
                            guard grid.elevationCount <= 8 else { return false }
                            for index in 0..<grid.elevationCount {
                                guard p["fixedFan.grid.elevation\(index)"]?.isFinite == true,
                                      p["fixedFan.grid.rowOffset\(index)"]?.isFinite == true,
                                      p["fixedFan.grid.rowCount\(index)"] == Double(grid.rowAzimuthCounts[index]),
                                      p["fixedFan.grid.rowAzimuth\(index)"]?.isFinite == true else { return false }
                            }
                            return true
                        }()
                        let fixedFanMetadataParametersValid: Bool = {
                            guard fixedFan.metadataEncoding != nil else { return true }
                            let p = material.scalarParameters
                            guard p["fixedFan.metadataEnabled"] == 1,
                                  let texels = p["fixedFan.metadataTexelsPerCard"], texels.isFinite,
                                  let expectedTexels = fixedFan.metadataTexelsPerCard,
                                  abs(texels - Double(expectedTexels)) <= 1.0e-6,
                                  let scale = p["fixedFan.metadataScale"], scale.isFinite,
                                  let expectedScale = fixedFan.metadataScale,
                                  abs(scale - expectedScale) <= 1.0e-9,
                                  let row = p["fixedFan.metadataRow"], row.isFinite,
                                  let rowNormalized = p["fixedFan.metadataRowNormalized"], rowNormalized.isFinite else { return false }
                            if let legacyRow = fixedFan.metadataRow,
                               let legacyNormalized = fixedFan.metadataRowNormalized {
                                return abs(row - Double(legacyRow)) <= 1.0e-6 && abs(rowNormalized - legacyNormalized) <= 1.0e-9
                            }
                            guard let rowsByProfile = fixedFan.metadataRowsByProfile,
                                  let metadataID = fixedFan.metadataResourceID,
                                  let metadataHeight = resourcesByID[metadataID]?.height,
                                  metadataHeight >= 1 else { return false }
                            let profileIDs = cardLOD.profileIDs ?? []
                            let allowedRows = profileIDs.compactMap { profileID in
                                rowsByProfile[profileID] ?? (profileID == "balanced" ? rowsByProfile["quality"] : nil)
                            }
                            guard !allowedRows.isEmpty else { return false }
                            return allowedRows.contains { candidateRow in
                                abs(row - Double(candidateRow)) <= 1.0e-6 &&
                                abs(rowNormalized - (metadataHeight <= 1 ? 0.0 : Double(candidateRow) / Double(metadataHeight - 1))) <= 1.0e-9
                            }
                        }()
                        guard
                              material.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1,
                              material.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1,
                              let atlasID = material.mapResourceIDs["fixedFanAtlasResourceID"],
                              let metadataID = material.mapResourceIDs["fixedFanMetadataResourceID"],
                              (fixedFan.atlasResourceIDs.contains(atlasID) || fixedFan.profileAtlasResourceIDs?.values.contains(atlasID) == true),
                              fixedFan.metadataResourceID == metadataID,
                              sharedPhysicalShelfMaterialValid(material, expectedAtlasID: atlasID, expectedMetadataID: metadataID),
                              let minX = material.scalarParameters["fixedFan.rectMinX"],
                              let minY = material.scalarParameters["fixedFan.rectMinY"],
                              let maxX = material.scalarParameters["fixedFan.rectMaxX"],
                              let maxY = material.scalarParameters["fixedFan.rectMaxY"],
                              (0...1).contains(minX), (0...1).contains(minY),
                              (0...1).contains(maxX), (0...1).contains(maxY),
                              maxX > minX, maxY > minY,
                              let physicalWidth = material.scalarParameters["fixedFan.physicalWidth"],
                              let physicalHeight = material.scalarParameters["fixedFan.physicalHeight"],
                              physicalWidth.isFinite, physicalWidth > 0,
                              physicalHeight.isFinite, physicalHeight > 0,
                              fixedFanBoundsCenterMatches(material),
                              fixedFanGridParametersValid,
                              abs((material.scalarParameters["fixedFan.decodeScale"] ?? .nan) - fixedFan.decodeScale) <= 1.0e-9,
                              fixedFanMetadataParametersValid else {
                            throw RangeBakedManifestError.unresolvedReference("fixed-fan-card-material:\(prototype.id):\(materialID)")
                        }
                    }
                }

                // Endpoint source-random aliases are logical material
                // identities, even though they intentionally share one raw
                // card mesh and one endpoint shelf.  Validate the complete
                // alias closure here so a planner cannot admit bucket N with
                // bucket M's maps (or silently fall back to the base
                // material after an alias is evicted).  The loader may keep
                // one imported surface template, but its cache/lease key
                // must still carry this per-bucket identity.
                if let coverage = fixedFan.sourceRandomCoverage,
                   coverage.mode == "endpoint-radiance-affine-v1",
                   let combinedID = coverage.combinedAtlasResourceID,
                   let endpointIDs = coverage.endpointAtlasResourceIDs,
                   endpointIDs.count == 2 {
                    // Profile card materials are the source of truth for Q/P
                    // atlas IDs. Older manifests list only the legacy
                    // combined atlas in `fixedFan.atlasResourceIDs`; the
                    // typed profile bank may legitimately add the active P
                    // atlas without changing captured view rectangles.
                    let cardProfileAtlasIDs = Set(cardLods.flatMap { cardLOD in
                        let bindings = prototype.lodMaterialBindings[cardLOD.id] ?? prototype.materialBindings
                        return bindings.values.compactMap { materialID in
                            materials.first(where: { $0.id == materialID })?.mapResourceIDs["fixedFanAtlasResourceID"]
                        }
                    })
                    let aliasBanks: [(String, [String])] = {
                        if let byProfile = coverage.variantMaterialIDsByProfile {
                            return RangeCanonicalWire.utf8Sorted(Array(byProfile.keys)).compactMap { profileID in
                                byProfile[profileID].map { (profileID, $0) }
                            }
                        }
                        if let legacy = coverage.variantMaterialIDs {
                            return [("legacy", legacy)]
                        }
                        return []
                    }()
                    guard !aliasBanks.isEmpty,
                          aliasBanks.allSatisfy({ _, variantIDs in
                              variantIDs.count == coverage.bucketCount && Set(variantIDs).count == variantIDs.count
                          }) else {
                        throw RangeBakedManifestError.unresolvedReference("fixed-fan-source-random-aliases:\(prototype.id)")
                    }
                    for (_, variantIDs) in aliasBanks {
                      for (bucket, aliasID) in variantIDs.enumerated() {
                        guard let alias = materials.first(where: { $0.id == aliasID }),
                              alias.shaderRecipeID == RangeBakedTreeLeafRecipe.fixedFanRadianceV1,
                              alias.shaderContractID == RangeBakedTreeLeafRecipe.fixedFanRadianceContractV1,
                              let aliasAtlasID = alias.mapResourceIDs["fixedFanAtlasResourceID"],
                              let aliasAtlas = resourcesByID[aliasAtlasID],
                              aliasAtlas.kind == .texture,
                              aliasAtlas.semantic?.lowercased() == "fixedfanradiance",
                              aliasAtlas.colorSpace?.lowercased() == "non-color",
                              aliasAtlas.channels == 4,
                              // Legacy aliases point at the single combined
                              // atlas. Profile-scoped banks may point at the
                              // admitted profile's Q/P atlas; scene staging
                              // performs the stronger exact active-closure
                              // check before publishing a card batch.
                              (aliasAtlasID == combinedID || fixedFan.atlasResourceIDs.contains(aliasAtlasID) || cardProfileAtlasIDs.contains(aliasAtlasID)),
                              // The runtime samples the combined associated
                              // atlas. Endpoint PNGs remain hash-bound
                              // provenance, not consumed residency maps.
                              alias.mapResourceIDs["fixedFanRandomEndpointLowResourceID"] == nil,
                              alias.mapResourceIDs["fixedFanRandomEndpointHighResourceID"] == nil,
                              alias.mapResourceIDs["fixedFanMetadataResourceID"] == fixedFan.metadataResourceID,
                              fixedFanBoundsCenterMatches(alias),
                              alias.scalarParameters["fixedFan.sourceRandomBucket"].map({ value in
                                  value.isFinite && abs(value - Double(bucket)) <= 1.0e-6
                              }) == true,
                              alias.scalarParameters["fixedFan.sourceRandom"].map({ value in
                                  value.isFinite && value >= 0 && value <= 1
                              }) == true,
                              alias.scalarParameters["fixedFan.sourceRandomEndpoint"] == 1 else {
                            throw RangeBakedManifestError.unresolvedReference("fixed-fan-source-random-alias:\(prototype.id):\(bucket)")
                        }
                      }
                    }
                }
            }
        }

    }

    @inline(never)
    private func validateCellsAndFinalContracts(_ context: ValidationContext) throws {
        let resourceIDs = context.resourceIDs
        let prototypeIDs = context.prototypeIDs
        let cellIDs = context.cellIDs
        for resource in resources where resource.kind == .turfSpatialStream {
            guard let stream = resource.turfSpatial,
                  stream.variantPrototypeIDs.values.allSatisfy(prototypeIDs.contains) else {
                throw RangeBakedManifestError.unresolvedReference("turf stream prototype \(resource.id)")
            }
            if let sparse = stream.sparseLODResources {
                guard sparse.allSatisfy({ prototypeIDs.contains($0.prototypeID) }),
                      sparse.allSatisfy({ resource.dependencies.contains($0.resourceID) }) else {
                    throw RangeBakedManifestError.unresolvedReference("turf sparse prototype \(resource.id)")
                }
            }
            // Model/material dependencies are selected per view by the
            // planner.  They must remain discoverable from the stream's
            // variant prototypes, while scalar fields are pinned above as a
            // strict field closure.
            for prototypeID in Set(stream.variantPrototypeIDs.values) {
                guard let prototype = prototypes.first(where: { $0.id == prototypeID }) else { throw RangeBakedManifestError.unresolvedReference("turf stream prototype \(resource.id)") }
                let lodResources = Set(prototype.lods.map(\.resourceID))
                guard lodResources.allSatisfy(resourceIDs.contains) else { throw RangeBakedManifestError.unresolvedReference("turf stream LOD \(resource.id)") }
                let materialIDs = Set((prototype.lods.flatMap { prototype.lodMaterialBindings[$0.id] ?? prototype.materialBindings }).map(\.value))
                for materialID in materialIDs {
                    guard materials.contains(where: { $0.id == materialID }) else { throw RangeBakedManifestError.unresolvedReference("turf stream material \(resource.id)") }
                }
            }
            if let operationID = stream.operation?.operationResourceID {
                guard let operationResource = resources.first(where: { $0.id == operationID }),
                      operationResource.kind == .turfOperationFields,
                      let operationDescriptor = operationResource.turfOperationFields,
                      operationDescriptor.sourceHash.caseInsensitiveCompare(stream.sourceHash) == .orderedSame,
                      operationDescriptor.pointCount == stream.pointCount,
                      operationDescriptor.recordBytes == stream.recordBytes,
                      operationDescriptor.blockRecords == stream.blockRecords,
                      resource.dependencies.contains(operationID) else {
                    throw RangeBakedManifestError.unresolvedReference("turf operation fields \(resource.id)")
                }
                if let admission = stream.operation {
                    guard admission.sourceOperationReceiptSHA256 == operationDescriptor.sourceOperationReceiptSHA256,
                          admission.prototypeBindingSHA256 == operationDescriptor.prototypeBindingSHA256,
                          admission.materialBindingSHA256 == operationDescriptor.materialBindingSHA256,
                          admission.lodBindingSHA256 == operationDescriptor.lodBindingSHA256 else {
                        throw RangeBakedManifestError.invalidValue("turf operation evidence \(resource.id)")
                    }
                }
            }
        }
        for cell in cells {
            guard cell.boundsMinimum.isFinite, cell.boundsMaximum.isFinite, cell.boundsMaximum.x >= cell.boundsMinimum.x, cell.boundsMaximum.y >= cell.boundsMinimum.y, cell.boundsMaximum.z >= cell.boundsMinimum.z else { throw RangeBakedManifestError.invalidBounds(cell.id) }
            guard cell.staticResourceIDs.allSatisfy(resourceIDs.contains), cell.lightingDependencies.allSatisfy(resourceIDs.contains), cell.fallbackResourceIDs.allSatisfy(resourceIDs.contains), cell.neighbors.allSatisfy(cellIDs.contains), cell.shadowInfluenceCellIDs.allSatisfy(cellIDs.contains) else { throw RangeBakedManifestError.unresolvedReference("cell \(cell.id)") }
            for instance in cell.instances {
                guard !instance.id.isEmpty, prototypeIDs.contains(instance.prototypeID), isValidRuntimeAffineTransform(instance.transformColumnMajor) else { throw RangeBakedManifestError.invalidTransform(instance.id) }
                if let overrides = instance.lodTransformColumnMajorOverrides {
                    guard overrides.keys.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                          overrides.keys.allSatisfy({ lodID in
                              prototypes.first(where: { $0.id == instance.prototypeID })?.lods.contains(where: { $0.id == lodID }) == true
                          }),
                          overrides.values.allSatisfy(isValidRuntimeAffineTransform) else {
                        throw RangeBakedManifestError.invalidTransform("\(instance.id):lod-transform")
                    }
                }
                if let sourceRandom = instance.sourceRandom {
                    guard sourceRandom.isFinite, (0...1).contains(sourceRandom) else { throw RangeBakedManifestError.invalidValue("source-random:\(instance.id)") }
                }
                if let visibilityCellIDs = instance.visibilityCellIDs {
                    guard !visibilityCellIDs.isEmpty,
                          Set(visibilityCellIDs).count == visibilityCellIDs.count,
                          visibilityCellIDs.allSatisfy(cellIDs.contains) else {
                        throw RangeBakedManifestError.unresolvedReference("instance visibility cells:\(instance.id)")
                    }
                }
                if let lodID = instance.lodID {
                    guard prototypes.first(where: { $0.id == instance.prototypeID })?.lods.contains(where: { $0.id == lodID }) == true else { throw RangeBakedManifestError.invalidTransform(instance.id) }
                }
            }
        }
        var ownership: [String: RangeBakedInstance] = [:]
        for cell in cells { for instance in cell.instances { if let old = ownership[instance.id], old != instance { throw RangeBakedManifestError.duplicateInstance(instance.id) }; ownership[instance.id] = instance } }
        guard globalCellIDs.allSatisfy({ id in cellIDs.contains(id) && cells.first(where: { cell in cell.id == id })?.isGlobal == true }) else { throw RangeBakedManifestError.unresolvedReference("globalCellIDs") }
        try validateResourceCycles(resources)
        let requiredProfiles = Set(["quality", "balanced", "performance"])
        guard requiredProfiles.isSubset(of: Set(profiles.map(\.id))) else { throw RangeBakedManifestError.missingQualityProfile(RangeCanonicalWire.utf8Sorted(Array(requiredProfiles.subtracting(Set(profiles.map(\.id))))).first!) }
        for profile in profiles {
            guard profile.preloadHorizonSeconds.isFinite && profile.preloadHorizonSeconds >= 1.5,
                  profile.evictionGraceSeconds.isFinite && profile.evictionGraceSeconds >= 1.5,
                  profile.warmCacheLimitBytes > 0, profile.maxConcurrentHeavyLoads > 0,
                  profile.maxTurfInstances > 0, profile.maxTurfTriangles > 0,
                  profile.maxTurfDrawGroups > 0, profile.turfReadBudgetBytes > 0 else {
                throw RangeBakedManifestError.invalidValue(profile.id)
            }
        }
        for camera in cameraPresets { let forward = camera.lookAtRealityKit - camera.positionRealityKit; guard !camera.id.isEmpty, !camera.family.isEmpty, camera.positionRealityKit.isFinite, camera.lookAtRealityKit.isFinite, camera.upRealityKit.isFinite, camera.verticalFOVDegrees.isFinite && (1...179).contains(camera.verticalFOVDegrees), camera.nearMeters.isFinite && camera.nearMeters > 0, camera.farMeters.isFinite && camera.farMeters > camera.nearMeters, camera.cellIDs.allSatisfy(cellIDs.contains), camera.lightingDependencies.allSatisfy(resourceIDs.contains), forward.magnitude > 1e-9, camera.upRealityKit.magnitude > 1e-9, abs((forward.normalized()?.dot(camera.upRealityKit.normalized() ?? .zero)) ?? 1) < 0.999 else { throw RangeBakedManifestError.invalidValue(camera.id) } }
        guard anchorsOPS.allSatisfy({ !$0.id.isEmpty && $0.positionOPS.isFinite }) else { throw RangeBakedManifestError.invalidValue("anchors") }

    }

    @inline(never)
    private func validated(rampMaterialIDs: Set<String>, floorModels: [String:RangeSourceFloorModelBinding] = [:]) throws -> Self {
        let context = try makeValidationContext()
        try validateResources(context, floorModels: floorModels)
        try validateLighting(context)
        try validateMaterials(context, rampMaterialIDs: rampMaterialIDs, floorModels: floorModels)
        try validatePrototypes(context)
        try validateCellsAndFinalContracts(context)
        return self
    }

    /// Returns the explicit admission decision for a turf stream after this
    /// manifest has passed `validated()`.  Candidate QA is intentionally a
    /// separate opt-in surface; callers must never use it as a fallback when
    /// production admission fails.
    public func turfStreamAdmits(resourceID: String,
                                 mode: RangeBakedTurfAdmissionMode) -> Bool {
        guard let resource = resources.first(where: { $0.id == resourceID }),
              resource.kind == .turfSpatialStream,
              let descriptor = resource.turfSpatial else { return false }
        return descriptor.admits(mode)
    }

    private func unique(_ ids: [String], kind: String) throws { guard ids.allSatisfy({ !$0.isEmpty }) else { throw RangeBakedManifestError.emptyID }; guard Set(ids).count == ids.count else { throw RangeBakedManifestError.duplicateID(kind) } }
    private func validateScalarFieldDescriptor(_ field: RangeBakedScalarFieldDescriptor, resourceID: String) throws {
        guard field.sourceHash.count == 64, field.sourceHash.allSatisfy(\.isHexDigit), field.kernelHash.count == 64, field.kernelHash.allSatisfy(\.isHexDigit), field.minimumRK.isFinite, field.maximumRK.isFinite, field.maximumRK.x > field.minimumRK.x, field.maximumRK.y > field.minimumRK.y, field.maximumRK.z > field.minimumRK.z, field.dimensions.count == 3, field.dimensions.allSatisfy({ $0 >= 2 && $0 <= 4096 }), field.spacingRK.isFinite, field.spacingRK.x > 0, field.spacingRK.y > 0, field.spacingRK.z > 0, field.halo.count == 3, field.halo.allSatisfy({ $0 >= 1 }), field.encoding == "float32-linear-data", !field.crossSliceMip, !field.materials.isEmpty, !field.runtimeSampling.isEmpty else { throw RangeBakedManifestError.invalidValue("scalar-field-descriptor:\(resourceID)") }
        let expected = Vector3D(
            (field.maximumRK.x - field.minimumRK.x) / Double(field.dimensions[0] - 1),
            (field.maximumRK.y - field.minimumRK.y) / Double(field.dimensions[1] - 1),
            (field.maximumRK.z - field.minimumRK.z) / Double(field.dimensions[2] - 1)
        )
        guard abs(expected.x - field.spacingRK.x) <= max(1e-9, abs(expected.x) * 1e-7),
              abs(expected.y - field.spacingRK.y) <= max(1e-9, abs(expected.y) * 1e-7),
              abs(expected.z - field.spacingRK.z) <= max(1e-9, abs(expected.z) * 1e-7) else {
            throw RangeBakedManifestError.invalidValue("scalar-field-spacing:\(resourceID)")
        }
    }
    private func validatePath(_ path: String) throws { let value = path.replacingOccurrences(of: "\\", with: "/"); guard !value.isEmpty, !value.hasPrefix("/"), !value.contains(":"), !value.split(separator: "/").contains("..") else { throw RangeBakedManifestError.invalidPath(path) } }
    private func validateResourceCycles(_ resources: [RangeBakedResource]) throws { let graph = Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0.dependencies) }); var visiting = Set<String>(), visited = Set<String>(); func visit(_ id: String) throws { if visiting.contains(id) { throw RangeBakedManifestError.dependencyCycle(id) }; if visited.contains(id) { return }; visiting.insert(id); for dep in graph[id] ?? [] { try visit(dep) }; visiting.remove(id); visited.insert(id) }; for id in graph.keys { try visit(id) } }
}
