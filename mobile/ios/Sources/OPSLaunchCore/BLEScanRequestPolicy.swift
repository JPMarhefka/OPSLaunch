// SPDX-License-Identifier: AGPL-3.0-or-later

/// The subset of CoreBluetooth state relevant to a user-requested scan.
/// Keeping this policy independent from CoreBluetooth makes the request
/// lifecycle deterministic and straightforward to regression-test.
public enum BLEScanRadioState: Equatable, Sendable {
    case unknown
    case resetting
    case poweredOn
    case poweredOff
    case unauthorized
    case unsupported
}

public enum BLEScanRequestEffect: Equatable, Sendable {
    /// The caller may issue `scanForPeripherals` now.
    case start
    /// The caller should stop an active CoreBluetooth scan.
    case stop
    /// The request remains unchanged and no CoreBluetooth call is needed.
    case none
    /// The user requested a scan while CoreBluetooth was still initializing.
    case waitForReadiness
}

/// Tracks user intent separately from CoreBluetooth's active scan operation.
/// A request made while the manager is `.unknown` or `.resetting` is retained
/// and started once, on the first `.poweredOn` callback. Explicitly unavailable
/// states cancel that intent so a later readiness callback cannot resurrect an
/// old scan.
public struct BLEScanRequestPolicy: Sendable {
    public private(set) var isRequested = false
    public private(set) var isActive = false

    public init() {}

    public mutating func toggle(radioState: BLEScanRadioState) -> BLEScanRequestEffect {
        if isRequested {
            let shouldStop = isActive
            isRequested = false
            isActive = false
            return shouldStop ? .stop : .none
        }

        switch radioState {
        case .poweredOn:
            isRequested = true
            isActive = true
            return .start
        case .unknown, .resetting:
            isRequested = true
            return .waitForReadiness
        case .poweredOff, .unauthorized, .unsupported:
            return .none
        }
    }

    public mutating func radioStateChanged(to radioState: BLEScanRadioState) -> BLEScanRequestEffect {
        switch radioState {
        case .poweredOn:
            guard isRequested, !isActive else { return .none }
            isActive = true
            return .start
        case .unknown, .resetting:
            guard isRequested else { return .none }
            let shouldStop = isActive
            isActive = false
            return shouldStop ? .stop : .none
        case .poweredOff, .unauthorized, .unsupported:
            let shouldStop = isActive
            isRequested = false
            isActive = false
            return shouldStop ? .stop : .none
        }
    }

    public mutating func cancel() {
        isRequested = false
        isActive = false
    }
}
