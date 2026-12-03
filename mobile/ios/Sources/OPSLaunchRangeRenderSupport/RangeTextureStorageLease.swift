// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Shared manifest/runtime semantic vocabulary for image resources. The
/// authored semantic stays in the content key, while `decodeSemantic` is the
/// actual RealityKit sampling contract.
public enum RangeTextureDecodeContract {
    public static func canonicalSemantic(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "color": return "color"
        case "basecolor", "base_color": return "baseColor"
        case "normal": return "normal"
        case "scalar": return "scalar"
        case "roughness": return "roughness"
        case "metallic": return "metallic"
        case "opacity": return "opacity"
        case "ambientocclusion": return "ambientOcclusion"
        case "height": return "height"
        case "emission": return "emission"
        // Legacy/source provenance maps retain the loader's unspecified
        // RealityKit semantic. They remain eligible for hashing/lease
        // identity without silently changing their transfer behavior.
        case "source-image": return "source-image"
        case "raw": return "raw"
        case "fixedfanradiance": return "fixedfanradiance"
        case "fixedfanrandomendpointradiance": return "fixedfanrandomendpointradiance"
        case "fixedfanmetadata": return "fixedfanmetadata"
        case "forest-shadow-ratio-field": return "forest-shadow-ratio-field"
        case "forest-shadow-validity-mask": return "forest-shadow-validity-mask"
        case "forest-shadow-packed-rgba16float": return "forest-shadow-packed-rgba16float"
        default: return nil
        }
    }

    public static func isAccepted(_ raw: String) -> Bool {
        canonicalSemantic(raw) != nil
    }

    public static func runtimeDecodeSemantic(for canonicalSemantic: String,
                                             colorSpace: String?) -> String? {
        switch canonicalSemantic {
        case "color", "baseColor": return "color"
        case "normal": return "normal"
        case "scalar", "roughness", "metallic", "opacity", "ambientOcclusion", "height": return "scalar"
        case "emission": return colorSpace?.lowercased() == "non-color" ? "scalar" : "color"
        case "source-image": return "unspecified"
        case "forest-shadow-validity-mask": return "scalar"
        case "raw", "fixedfanradiance", "fixedfanrandomendpointradiance", "fixedfanmetadata",
             "forest-shadow-ratio-field", "forest-shadow-packed-rgba16float": return "raw"
        default: return nil
        }
    }
}

/// The complete identity of one decoded image storage allocation.
///
/// Logical manifest IDs deliberately do not participate in this key. They
/// remain stable at the material/scene boundary while equal keys can share
/// one decoded handle. Every field that can change the RealityKit/Metal
/// decode is explicit so equal file bytes alone can never alias two different
/// sampling contracts.
public struct RangeTextureContentKey: Codable, Equatable, Hashable, Sendable {
    public let imageSHA256: String
    public let semantic: String
    public let decodeSemantic: String
    public let pixelFormat: String
    public let width: Int
    public let height: Int
    public let mipLevels: Int
    public let channels: Int
    public let usage: String
    public let decodeOptions: String

    public init(imageSHA256: String,
                semantic: String,
                decodeSemantic: String,
                pixelFormat: String,
                width: Int,
                height: Int,
                mipLevels: Int,
                channels: Int,
                usage: String,
                decodeOptions: String) {
        self.imageSHA256 = imageSHA256.lowercased()
        self.semantic = semantic
        self.decodeSemantic = decodeSemantic
        self.pixelFormat = pixelFormat
        self.width = width
        self.height = height
        self.mipLevels = mipLevels
        self.channels = channels
        self.usage = usage
        self.decodeOptions = decodeOptions
    }
}

/// Key-generation/waiter state shared by the production loader and portable
/// lifecycle tests. The decoded Task itself lives beside this ledger in the
/// app target; this value type owns only the identities that decide whether a
/// completion may still publish or clear that Task.
public struct RangeTextureDecodeLifecycle<Key: Hashable & Sendable>: Sendable {
    public struct WaiterRetirement: Equatable, Sendable {
        public let key: Key
        public let lastWaiter: Bool

        fileprivate init(key: Key, lastWaiter: Bool) {
            self.key = key
            self.lastWaiter = lastWaiter
        }
    }

    private var nextGeneration: UInt64 = 0
    private var generations: [Key: UInt64] = [:]
    private var waiters: [Key: Set<UInt64>] = [:]
    private var keysByWaiter: [UInt64: Key] = [:]

    public init() {}

    public mutating func registerWaiter(_ token: UInt64, for key: Key) {
        waiters[key, default: []].insert(token)
        keysByWaiter[token] = key
    }

    public mutating func beginGeneration(for key: Key) -> UInt64 {
        if let generation = generations[key] {
            return generation
        }
        nextGeneration &+= 1
        generations[key] = nextGeneration
        return nextGeneration
    }

    public func generation(for key: Key) -> UInt64? {
        generations[key]
    }

    public func isCurrent(_ generation: UInt64, for key: Key) -> Bool {
        generations[key] == generation
    }

    @discardableResult
    public mutating func retireWaiter(_ token: UInt64) -> WaiterRetirement? {
        guard let key = keysByWaiter.removeValue(forKey: token) else { return nil }
        waiters[key]?.remove(token)
        let lastWaiter = waiters[key]?.isEmpty != false
        if lastWaiter {
            waiters[key] = nil
        }
        return WaiterRetirement(key: key, lastWaiter: lastWaiter)
    }

    /// A stale completion cannot retire a newer generation. The caller uses
    /// the returned Bool to clear only its own Task/cache entry.
    @discardableResult
    public mutating func retireGeneration(_ generation: UInt64,
                                          for key: Key) -> Bool {
        guard generations[key] == generation else { return false }
        generations[key] = nil
        return true
    }

    public func waiterCount(for key: Key) -> Int {
        waiters[key]?.count ?? 0
    }
}

public enum RangeTextureStorageLeaseError: Error, Equatable, Sendable {
    case emptyLogicalID
    case identityMismatch
    case unknownLogicalID
    case invalidRoleTransition
}

public enum RangeTextureStorageLeaseResult: Equatable, Sendable {
    case newLogicalLease
    case incrementedLogicalLease
    case logicalLeaseReleased
    case physicalStorageRetired
}

/// Runtime owner role used by an optional texture-closure reduction. The
/// default role is visible, so a missing or malformed role proof keeps the
/// full authored material closure.
public enum RangeTextureOwnerRole: String, Codable, Equatable, Sendable {
    case visible
    case shadowOnly
}

public enum RangeTextureRoleTransitionResult: Equatable, Sendable {
    case promoted
    case unchanged
}

/// Source-bound evidence required before a shadow-only owner may drop its
/// authored texture maps. Merely having an unlinked Alpha socket is not
/// enough: the proof must bind the owner/material/source identity and show a
/// recognized surface graph with constant opaque alpha, zero transmission,
/// and no displacement or alternate opacity route.
public struct RangeTextureOpaqueSourceProof: Codable, Equatable, Sendable {
    public let sourceHash: String
    public let ownerID: String
    public let prototypeID: String
    public let materialID: String
    public let graphFingerprint: String
    public let alphaInputLinked: Bool
    public let alphaDefault: Double
    public let transmissionInputLinked: Bool
    public let transmissionDefault: Double
    public let displacementInputLinked: Bool
    public let otherOpacityRoute: Bool
    public let recognizedSurfaceGraph: Bool
    public let materialOpacityMode: String

    public init(sourceHash: String,
                ownerID: String,
                prototypeID: String,
                materialID: String,
                graphFingerprint: String,
                alphaInputLinked: Bool,
                alphaDefault: Double,
                transmissionInputLinked: Bool,
                transmissionDefault: Double,
                displacementInputLinked: Bool,
                otherOpacityRoute: Bool,
                recognizedSurfaceGraph: Bool,
                materialOpacityMode: String) {
        self.sourceHash = sourceHash.lowercased()
        self.ownerID = ownerID
        self.prototypeID = prototypeID
        self.materialID = materialID
        self.graphFingerprint = graphFingerprint.lowercased()
        self.alphaInputLinked = alphaInputLinked
        self.alphaDefault = alphaDefault
        self.transmissionInputLinked = transmissionInputLinked
        self.transmissionDefault = transmissionDefault
        self.displacementInputLinked = displacementInputLinked
        self.otherOpacityRoute = otherOpacityRoute
        self.recognizedSurfaceGraph = recognizedSurfaceGraph
        self.materialOpacityMode = materialOpacityMode
    }

    public var isOpaqueClosureProved: Bool {
        let normalizedMode = materialOpacityMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return sourceHash.count == 64 &&
            sourceHash.allSatisfy({ $0.isHexDigit }) &&
            !ownerID.isEmpty && !prototypeID.isEmpty && !materialID.isEmpty &&
            graphFingerprint.count == 64 &&
            graphFingerprint.allSatisfy({ $0.isHexDigit }) &&
            recognizedSurfaceGraph &&
            !alphaInputLinked && alphaDefault.isFinite && abs(alphaDefault - 1) <= 1.0e-9 &&
            !transmissionInputLinked && transmissionDefault.isFinite && abs(transmissionDefault) <= 1.0e-9 &&
            !displacementInputLinked && !otherOpacityRoute &&
            normalizedMode == "opaque"
    }

    public func matchesIdentity(sourceHash: String,
                                ownerID: String,
                                prototypeID: String,
                                materialID: String,
                                graphFingerprint: String) -> Bool {
        self.sourceHash == sourceHash.lowercased() &&
            self.ownerID == ownerID &&
            self.prototypeID == prototypeID &&
            self.materialID == materialID &&
            self.graphFingerprint == graphFingerprint.lowercased()
    }
}

/// A small, actor-independent lease ledger used by the app loader and its
/// portable tests. Logical leases are counted per manifest ID; physical
/// references are counted per decoded storage key. A second logical ID can
/// share the handle only after its complete decode identity matches.
public struct RangeTextureStorageLeaseBook: Sendable {
    private struct LogicalLease: Sendable {
        var key: RangeTextureContentKey
        var count: Int
        var role: RangeTextureOwnerRole
    }

    private var logicalLeases: [String: LogicalLease] = [:]
    private var physicalReferenceCounts: [RangeTextureContentKey: Int] = [:]

    public init() {}

    @discardableResult
    public mutating func acquire(logicalID: String,
                                 key: RangeTextureContentKey) throws -> RangeTextureStorageLeaseResult {
        guard !logicalID.isEmpty else { throw RangeTextureStorageLeaseError.emptyLogicalID }
        if var lease = logicalLeases[logicalID] {
            guard lease.key == key else { throw RangeTextureStorageLeaseError.identityMismatch }
            lease.count += 1
            logicalLeases[logicalID] = lease
            physicalReferenceCounts[key, default: 0] += 1
            return .incrementedLogicalLease
        }
        logicalLeases[logicalID] = LogicalLease(key: key, count: 1, role: .visible)
        physicalReferenceCounts[key, default: 0] += 1
        return .newLogicalLease
    }

    @discardableResult
    public mutating func release(logicalID: String) -> RangeTextureStorageLeaseResult? {
        guard var lease = logicalLeases[logicalID] else { return nil }
        lease.count -= 1
        if lease.count > 0 {
            logicalLeases[logicalID] = lease
        } else {
            logicalLeases[logicalID] = nil
        }
        if let count = physicalReferenceCounts[lease.key], count > 1 {
            physicalReferenceCounts[lease.key] = count - 1
            return .logicalLeaseReleased
        }
        physicalReferenceCounts[lease.key] = nil
        return .physicalStorageRetired
    }

    public mutating func transitionRole(logicalID: String,
                                        from expected: RangeTextureOwnerRole,
                                        to next: RangeTextureOwnerRole) -> RangeTextureRoleTransitionResult {
        guard var lease = logicalLeases[logicalID], lease.role == expected else {
            return .unchanged
        }
        guard expected != next else { return .unchanged }
        lease.role = next
        logicalLeases[logicalID] = lease
        return .promoted
    }

    @discardableResult
    public mutating func setRole(_ role: RangeTextureOwnerRole,
                                 for logicalID: String) -> Bool {
        guard var lease = logicalLeases[logicalID] else { return false }
        lease.role = role
        logicalLeases[logicalID] = lease
        return true
    }

    public func physicalReferenceCount(for key: RangeTextureContentKey) -> Int {
        physicalReferenceCounts[key] ?? 0
    }

    public func logicalLeaseCount(for logicalID: String) -> Int {
        logicalLeases[logicalID]?.count ?? 0
    }

    public func key(for logicalID: String) -> RangeTextureContentKey? {
        logicalLeases[logicalID]?.key
    }

    public func role(for logicalID: String) -> RangeTextureOwnerRole? {
        logicalLeases[logicalID]?.role
    }
}

/// Role-scoped texture reduction is admitted only from an independent Source
/// closure proof. Unknown opacity/transmission/displacement state and every
/// visible owner retain the complete authored closure.
public enum RangeTextureRoleLeaseDecision: String, Equatable, Sendable {
    case fullClosure
    case minimalOpaqueCasterClosure

    public static func admit(role: RangeTextureOwnerRole,
                             sourceClosureProved: Bool,
                             opaque: Bool,
                             hasTransmission: Bool,
                             hasDisplacement: Bool,
                             fullClosure: Set<String>) -> RangeTextureRoleLeaseDecision {
        guard !fullClosure.isEmpty,
              role == .shadowOnly,
              sourceClosureProved,
              opaque,
              !hasTransmission,
              !hasDisplacement else {
            return .fullClosure
        }
        return .minimalOpaqueCasterClosure
    }

    public static func admit(proof: RangeTextureOpaqueSourceProof,
                             role: RangeTextureOwnerRole,
                             fullClosure: Set<String>) -> RangeTextureRoleLeaseDecision {
        guard role == .shadowOnly,
              !fullClosure.isEmpty,
              proof.isOpaqueClosureProved else {
            return .fullClosure
        }
        return .minimalOpaqueCasterClosure
    }

    public static func admit(proof: RangeTextureOpaqueSourceProof,
                             role: RangeTextureOwnerRole,
                             expectedSourceHash: String,
                             expectedOwnerID: String,
                             expectedPrototypeID: String,
                             expectedMaterialID: String,
                             expectedGraphFingerprint: String,
                             fullClosure: Set<String>) -> RangeTextureRoleLeaseDecision {
        guard proof.matchesIdentity(sourceHash: expectedSourceHash,
                                    ownerID: expectedOwnerID,
                                    prototypeID: expectedPrototypeID,
                                    materialID: expectedMaterialID,
                                    graphFingerprint: expectedGraphFingerprint) else {
            return .fullClosure
        }
        return admit(proof: proof, role: role, fullClosure: fullClosure)
    }
}
