// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// CoreBluetooth-independent identity and settling policy for a user-requested
/// sensor scan. UUID strings are the only identity key; advertised names are
/// display metadata and are intentionally allowed to collide.
public struct BLEDiscoveryCandidate: Equatable, Identifiable, Sendable {
    public let id: String
    public private(set) var advertisedName: String
    public private(set) var rssi: Int
    public let firstSeenOrder: Int
    public private(set) var lastSeen: TimeInterval

    public init(id: String, advertisedName: String, rssi: Int,
                firstSeenOrder: Int, lastSeen: TimeInterval) {
        self.id = id
        self.advertisedName = advertisedName
        self.rssi = rssi
        self.firstSeenOrder = firstSeenOrder
        self.lastSeen = lastSeen
    }

    fileprivate mutating func update(name: String, rssi: Int, now: TimeInterval) {
        advertisedName = name
        self.rssi = rssi
        lastSeen = now
    }
}

public enum BLEDiscoveryPolicyAction: Equatable, Sendable {
    case none
    case connect(BLEDiscoveryCandidate)
    case choose([BLEDiscoveryCandidate])
    case invalidSelection
}

public struct BLEDeviceDiscoveryPolicy: Sendable {
    public static let settleDuration: TimeInterval = 2
    public static let freshnessWindow: TimeInterval = 10
    public static let maximumCandidates = 32

    public private(set) var generation: UInt64 = 0
    public private(set) var isScanning = false
    public private(set) var candidates: [BLEDiscoveryCandidate] = []
    public private(set) var explicitChoiceRequired = false

    private var firstSeenAt: TimeInterval?
    private var nextOrder = 0

    public init() {}

    @discardableResult
    public mutating func start(generation: UInt64? = nil) -> BLEDiscoveryPolicyAction {
        self.generation = generation ?? self.generation &+ 1
        isScanning = true
        candidates.removeAll(keepingCapacity: true)
        explicitChoiceRequired = false
        firstSeenAt = nil
        nextOrder = 0
        return .none
    }

    @discardableResult
    public mutating func discover(id: String, name: String, rssi: Int,
                                  now: TimeInterval) -> BLEDiscoveryPolicyAction {
        guard isScanning, !id.isEmpty else { return .none }
        prune(now: now)
        if let index = candidates.firstIndex(where: { $0.id == id }) {
            candidates[index].update(name: name, rssi: rssi, now: now)
            return .none
        }
        guard candidates.count < Self.maximumCandidates else { return .none }
        candidates.append(BLEDiscoveryCandidate(id: id, advertisedName: name,
                                                rssi: rssi, firstSeenOrder: nextOrder,
                                                lastSeen: now))
        nextOrder += 1
        if firstSeenAt == nil { firstSeenAt = now }
        if candidates.count > 1 {
            explicitChoiceRequired = true
            return .choose(candidates)
        }
        return .none
    }

    @discardableResult
    public mutating func settle(now: TimeInterval) -> BLEDiscoveryPolicyAction {
        guard isScanning, let firstSeenAt,
              now - firstSeenAt >= Self.settleDuration else { return .none }
        prune(now: now)
        guard !explicitChoiceRequired else { return .none }
        guard candidates.count == 1, let candidate = candidates.first else { return .none }
        isScanning = false
        return .connect(candidate)
    }

    @discardableResult
    public mutating func select(id: String, now: TimeInterval) -> BLEDiscoveryPolicyAction {
        guard isScanning else { return .invalidSelection }
        prune(now: now)
        guard let candidate = candidates.first(where: { $0.id == id }) else {
            return .invalidSelection
        }
        isScanning = false
        return .connect(candidate)
    }

    public mutating func cancel() {
        isScanning = false
        candidates.removeAll(keepingCapacity: true)
        explicitChoiceRequired = false
        firstSeenAt = nil
    }

    private mutating func prune(now: TimeInterval) {
        candidates.removeAll { now - $0.lastSeen > Self.freshnessWindow }
        if candidates.isEmpty && !explicitChoiceRequired {
            firstSeenAt = nil
            nextOrder = 0
        }
    }
}

public enum DeviceNameValidation: Equatable, Sendable {
    case valid
    case empty
    case invalidUTF8
    case tooLong
    case controlCharacter
    case leadingOrTrailingWhitespace
}

/// Shared phone/firmware naming contract. Firmware repeats these checks; the
/// app uses the same bounded UTF-8 representation for command construction.
public enum DeviceNameContract {
    public static let maximumUTF8Bytes = 24
    public static let defaultPrefix = "OPSLaunch "

    public static func validate(_ name: String) -> DeviceNameValidation {
        let data = Data(name.utf8)
        guard let decoded = String(data: data, encoding: .utf8) else { return .invalidUTF8 }
        guard !decoded.isEmpty else { return .empty }
        guard data.count <= maximumUTF8Bytes else { return .tooLong }
        let scalars = Array(decoded.unicodeScalars)
        guard let first = scalars.first, let last = scalars.last else { return .empty }
        guard !isASCIIWhitespace(first) && !isASCIIWhitespace(last) else {
            return .leadingOrTrailingWhitespace
        }
        if scalars.contains(where: { $0.value <= 0x1f || $0.value == 0x7f }) {
            return .controlCharacter
        }
        return .valid
    }

    public static func normalized(_ name: String) -> String {
        var value = name
        while let first = value.unicodeScalars.first, isASCIIWhitespace(first) {
            value.removeFirst()
        }
        while let last = value.unicodeScalars.last, isASCIIWhitespace(last) {
            value.removeLast()
        }
        return value
    }

    public static func defaultName(factoryIDHex: String) -> String {
        let suffix = factoryIDHex.filter { $0.isHexDigit }.suffix(6)
        return defaultPrefix + suffix.uppercased()
    }

    public static func setMessage(sequence: UInt32, name: String) throws -> BLEMessage {
        guard validate(name) == .valid else { throw BLECodecError.range }
        return BLEMessage(type: 6, sequence: sequence, fields: [
            BLEField(tag: 1, wireType: .u8, value: Data([9])),
            BLEField(tag: 2, wireType: .utf8, value: Data(name.utf8))
        ])
    }

    private static func isASCIIWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0x09 || scalar.value == 0x0a || scalar.value == 0x0d || scalar.value == 0x20
    }
}

/// Portable app-side availability for the sensor-name editor. Firmware uses
/// its first non-empty UART boundary as the authoritative receiving guard;
/// the app therefore permits both READY and RECEIVING (armed/waiting) while
/// keeping known owner-held states visibly unavailable.
public enum DeviceNameAvailabilityPolicy {
    public static func allows(
        connected: Bool,
        namingSupported: Bool,
        sessionActive: Bool,
        state: ControllerState,
        rawHolding: Bool = false,
        rawEnabled: Bool = false,
        rawPending: Bool = false,
        rawModeUnconfirmed: Bool = false,
        maintenanceReady: Bool = false,
        maintenanceStaged: Bool = false,
        maintenanceEntered: Bool = false,
        firmwareVersion: String? = nil
    ) -> Bool {
        connected && namingSupported && sessionActive &&
            (state == .ready || state == .receiving) &&
            !(state == .receiving && firmwareVersion == "0.1.10") &&
            !rawHolding && !rawEnabled && !rawPending && !rawModeUnconfirmed &&
            !maintenanceReady && !maintenanceStaged && !maintenanceEntered
    }

    public static func unavailableReason(
        connected: Bool,
        namingSupported: Bool,
        sessionActive: Bool,
        state: ControllerState,
        rawHolding: Bool = false,
        rawEnabled: Bool = false,
        rawPending: Bool = false,
        rawModeUnconfirmed: Bool = false,
        maintenanceReady: Bool = false,
        maintenanceStaged: Bool = false,
        maintenanceEntered: Bool = false,
        firmwareVersion: String? = nil
    ) -> String? {
        guard connected else { return "Sensor disconnected" }
        guard namingSupported else { return nil }
        guard sessionActive else { return "Finish connecting before renaming" }
        if rawHolding { return "Rename unavailable while saving diagnostics" }
        if rawEnabled || rawPending || rawModeUnconfirmed {
            return "Turn off Raw SZ/IQ logging before renaming"
        }
        if maintenanceReady || maintenanceStaged || maintenanceEntered {
            return "Rename unavailable during maintenance"
        }
        switch state {
        case .ready:
            return nil
        case .receiving:
            return firmwareVersion == "0.1.10"
                ? "Update sensor firmware to 0.1.12 before renaming while armed"
                : nil
        case .processing:
            return "Rename unavailable while processing"
        case .failed:
            return "Rename unavailable after a failed capture"
        case .disconnected:
            return "Sensor disconnected"
        case .connecting, .scanning:
            return "Finish connecting before renaming"
        }
    }
}

/// Maps CoreBluetooth's RSSI reading to the compact four-bar gauge used by
/// the sensor picker. Values outside the normal signed RSSI range are treated
/// as unavailable rather than accidentally appearing as a strong signal.
public enum BLESignalStrength {
    public static func bars(for rssi: Int) -> Int {
        guard (-120...0).contains(rssi) else { return 0 }
        switch rssi {
        case -60...0: return 4
        case -70...(-61): return 3
        case -80...(-71): return 2
        default: return 1
        }
    }

    public static func accessibilityValue(for rssi: Int) -> String {
        let count = bars(for: rssi)
        return count == 0 ? "Unavailable" : "(count) of 4 bars"
    }
}
