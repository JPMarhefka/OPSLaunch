// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum ExperimentalIQAssociationDecision: Equatable, Sendable {
    case matched
    case pendingShot
    case pendingCapture
    case duplicate
    case stale
    case mismatch
}

public struct ExperimentalIQAnalysisJob: Equatable, Sendable {
    public let identity: ExperimentalIQCaptureIdentity
    public let input: ExperimentalIQShotInput
    /// Verified bytes are part of the immutable job.  The app-side bounded
    /// cache may evict while a raw-first association is waiting.
    public let data: Data

    public init(identity: ExperimentalIQCaptureIdentity, input: ExperimentalIQShotInput,
                data: Data = Data()) {
        self.identity = identity
        self.input = input
        self.data = data
    }
}

/// Main-thread ownership for association is intentionally tiny and pure.  It
/// can be exercised without BLE/CoreBluetooth and makes late-completion rules
/// explicit for the app glue.
public struct ExperimentalIQCoordinator: Sendable {
    public static let maximumRetainedShots = 20
    public static let maximumRetainedCaptures = 20
    public static let maximumRetainedCompletions = 40
    public private(set) var generation: UInt64
    private var shots: [UUID: ExperimentalIQShotInput] = [:]
    private var shotOrder: [UUID] = []
    private var captures: [ExperimentalIQCaptureIdentity: Data] = [:]
    private var captureOrder: [ExperimentalIQCaptureIdentity] = []
    private var inFlight: Set<ExperimentalIQCaptureIdentity> = []
    private var completed: Set<ExperimentalIQCaptureIdentity> = []
    private var completedOrder: [ExperimentalIQCaptureIdentity] = []

    public init(generation: UInt64 = 1) { self.generation = generation }

    public mutating func reconnect() {
        generation &+= 1
        shots.removeAll()
        shotOrder.removeAll()
        captures.removeAll()
        captureOrder.removeAll()
        inFlight.removeAll()
        completed.removeAll()
        completedOrder.removeAll()
    }

    public mutating func clear() {
        generation &+= 1
        shots.removeAll()
        shotOrder.removeAll()
        captures.removeAll()
        captureOrder.removeAll()
        inFlight.removeAll()
        completed.removeAll()
        completedOrder.removeAll()
    }

    public mutating func invalidate(shotID: UUID) {
        if let input = shots[shotID] {
            completed = completed.filter { !Self.matches($0, input) }
            inFlight = inFlight.filter { !Self.matches($0, input) }
            captures = captures.filter { !Self.matches($0.key, input) }
            captureOrder.removeAll { !captures.keys.contains($0) }
        }
        shots.removeValue(forKey: shotID)
        shotOrder.removeAll { $0 == shotID }
    }

    public mutating func registerShot(_ input: ExperimentalIQShotInput) -> (ExperimentalIQAssociationDecision, ExperimentalIQAnalysisJob?) {
        guard input.generation == generation else { return (.stale, nil) }
        if shots[input.shotID] != nil { return (.duplicate, nil) }
        retainShot(input)
        shots[input.shotID] = input
        guard let identity = captureOrder.first(where: { matches($0, input) }) else {
            return (.pendingCapture, nil)
        }
        guard completed.contains(identity) == false, inFlight.insert(identity).inserted else { return (.duplicate, nil) }
        guard let data = captures.removeValue(forKey: identity) else {
            // Never leave an in-flight identity with no bytes it can process.
            inFlight.remove(identity)
            return (.pendingCapture, nil)
        }
        captureOrder.removeAll { $0 == identity }
        return (.matched, ExperimentalIQAnalysisJob(identity: identity, input: input, data: data))
    }

    public mutating func registerCapture(_ identity: ExperimentalIQCaptureIdentity, data: Data) -> (ExperimentalIQAssociationDecision, ExperimentalIQAnalysisJob?) {
        guard identity.generation == generation else { return (.stale, nil) }
        guard data.count > 0 else { return (.mismatch, nil) }
        guard completed.contains(identity) == false else { return (.duplicate, nil) }
        guard let input = shots.values.first(where: { matches(identity, $0) }) else {
            if captures[identity] != nil { return (.duplicate, nil) }
            captures[identity] = data
            captureOrder.append(identity)
            trimCaptures()
            return (.pendingShot, nil)
        }
        guard inFlight.insert(identity).inserted else { return (.duplicate, nil) }
        // In the normal shot-first order, the verified bytes arrive with this
        // callback. Do not require a second cache lookup: the app may have
        // retained the durable raw data only for this call, and dropping it
        // here leaves the shot permanently pending. A raw-first cache entry is
        // replaced by the just-verified payload for deterministic ownership.
        captures.removeValue(forKey: identity)
        captureOrder.removeAll { $0 == identity }
        return (.matched, ExperimentalIQAnalysisJob(identity: identity, input: input, data: data))
    }

    /// Reuses an already-computed raw analysis after a club correction.  No
    /// bytes are needed by this job; the caller supplies the cached immutable
    /// analysis and still receives the normal generation/identity gates.
    public mutating func registerCachedJob(identity: ExperimentalIQCaptureIdentity,
                                           input: ExperimentalIQShotInput) -> (ExperimentalIQAssociationDecision, ExperimentalIQAnalysisJob?) {
        guard identity.generation == generation,
              Self.matches(identity, input),
              shots[input.shotID] == input,
              completed.contains(identity) == false,
              inFlight.insert(identity).inserted else { return (.duplicate, nil) }
        return (.matched, ExperimentalIQAnalysisJob(identity: identity, input: input))
    }

    public mutating func acceptCompletion(_ job: ExperimentalIQAnalysisJob) -> Bool {
        guard job.identity.generation == generation,
              shots[job.input.shotID] == job.input,
              completed.insert(job.identity).inserted else { return false }
        inFlight.remove(job.identity)
        completedOrder.append(job.identity)
        trimCompletions()
        captures.removeValue(forKey: job.identity)
        return true
    }

    public mutating func abandon(_ job: ExperimentalIQAnalysisJob) {
        guard job.identity.generation == generation else { return }
        inFlight.remove(job.identity)
    }

    public func isCurrent(_ job: ExperimentalIQAnalysisJob) -> Bool {
        job.identity.generation == generation && shots[job.input.shotID] == job.input
    }

    public static func matches(_ identity: ExperimentalIQCaptureIdentity,
                               _ input: ExperimentalIQShotInput) -> Bool {
        identity.deviceID == input.deviceID && identity.connectionID == input.connectionID &&
        identity.generation == input.generation && identity.sequence == input.sequence &&
        identity.completedAtUS == input.completedAtUS &&
        (input.captureCRC32 == nil || input.captureCRC32 == identity.crc32)
    }

    private func matches(_ identity: ExperimentalIQCaptureIdentity,
                         _ input: ExperimentalIQShotInput) -> Bool {
        Self.matches(identity, input)
    }

    private mutating func retainShot(_ input: ExperimentalIQShotInput) {
        shotOrder.append(input.shotID)
        while shotOrder.count > Self.maximumRetainedShots {
            let evicted = shotOrder.removeFirst()
            guard let old = shots.removeValue(forKey: evicted) else { continue }
            captures = captures.filter { !Self.matches($0.key, old) }
            captureOrder.removeAll { !captures.keys.contains($0) }
            completed = completed.filter { !Self.matches($0, old) }
            completedOrder.removeAll { !completed.contains($0) }
        }
    }

    private mutating func trimCaptures() {
        while captureOrder.count > Self.maximumRetainedCaptures {
            let evicted = captureOrder.removeFirst()
            captures.removeValue(forKey: evicted)
        }
    }

    private mutating func trimCompletions() {
        while completedOrder.count > Self.maximumRetainedCompletions {
            let evicted = completedOrder.removeFirst()
            completed.remove(evicted)
        }
    }
}
