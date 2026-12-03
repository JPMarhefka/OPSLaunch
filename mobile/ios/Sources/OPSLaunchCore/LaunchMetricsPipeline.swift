// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct LaunchDerivedAnalysis: Equatable {
    public let verticalLaunchEstimate: VerticalLaunchEstimate?
    public let trajectoryAnalysis: TrajectoryAnalysis?
    public let carryFallbackEstimate: CarryFallbackEstimate?
    public let metrics: [String: MetricValue]

    public init(verticalLaunchEstimate: VerticalLaunchEstimate?,
                trajectoryAnalysis: TrajectoryAnalysis?,
                metrics: [String: MetricValue], carryFallbackEstimate: CarryFallbackEstimate? = nil) {
        self.verticalLaunchEstimate = verticalLaunchEstimate
        self.trajectoryAnalysis = trajectoryAnalysis
        self.carryFallbackEstimate = carryFallbackEstimate
        self.metrics = metrics
    }
}

/// Immutable input captured at the accepted-shot boundary.  The model work
/// may run after the BLE callback and after the user changes the active club,
/// so attachment must compare every input that can affect the result rather
/// than only a sequence number.
public struct LaunchAnalysisInput: Codable, Equatable, @unchecked Sendable {
    public let shotID: UUID
    public let deviceID: String
    public let deviceSequence: UInt32
    /// Capture time is part of the immutable accepted-shot input.  It does
    /// not change the evidence model directly, but it is required to reject
    /// a delayed result whose source record has been replaced under the same
    /// device sequence.
    public let capturedAt: Date
    public let deviceCompletedAtUS: UInt64?
    public let transport: ShotTransport
    public let clubID: UUID?
    public let metrics: [String: MetricValue]
    public let evidence: ShotResultEvidence?
    public let evidenceIssue: ShotResultEvidenceIssue?
    public let club: ClubProfile?
    public let profile: LaunchAnalysisProfile

    public init(record: ShotRecord) {
        shotID = record.id
        deviceID = record.deviceID
        deviceSequence = record.deviceSequence
        capturedAt = record.capturedAt
        deviceCompletedAtUS = record.deviceCompletedAtUS
        transport = record.transport
        clubID = record.clubID
        metrics = record.measurements.metrics
        evidence = record.launchEvidence
        evidenceIssue = record.launchEvidenceIssue
        // Never resolve this from the mutable club catalogue. The accepted
        // record owns the value used by this analysis generation.
        club = record.analysisClubSnapshot
        profile = record.analysisProfile ?? .legacy
    }

    public func matches(record: ShotRecord) -> Bool {
        self == LaunchAnalysisInput(record: record)
    }
}

/// The value captured when an analysis job is queued. The app uses this
/// predicate at the main actor attachment boundary, after the worker returns,
/// so cancellation, club correction, reconnect identity, and a newer shot
/// cannot attach an old result.
public struct LaunchAnalysisJob: Equatable, Sendable {
    public let input: LaunchAnalysisInput
    public let generation: UInt64

    public init(input: LaunchAnalysisInput, generation: UInt64) {
        self.input = input
        self.generation = generation
    }

    public func canAttach(currentGeneration: UInt64, record: ShotRecord) -> Bool {
        generation == currentGeneration && input.matches(record: record)
    }
}

/// Shared scheduling state used by the app's worker and its main-actor
/// attachment boundary. Keeping retries and cancellation here prevents a
/// storage failure or club correction from silently changing the model input.
public struct LaunchAnalysisScheduler: Equatable {
    private var generations: [UUID: UInt64] = [:]
    private var pending: [UUID: LaunchAnalysisInput] = [:]

    public init() {}

    public var pendingShotIDs: Set<UUID> { Set(pending.keys) }

    @discardableResult
    public mutating func enqueue(_ record: ShotRecord) -> LaunchAnalysisJob? {
        guard record.transport == .live,
              record.launchEvidence != nil || (record.analysisProfile?.fallbackEnabled == true && (record.launchEvidenceIssue == nil || record.launchEvidenceIssue == .missing)) else { return nil }
        let generation = (generations[record.id] ?? 0) &+ 1
        let input = LaunchAnalysisInput(record: record)
        generations[record.id] = generation
        pending[record.id] = input
        return LaunchAnalysisJob(input: input, generation: generation)
    }

    public func canAttach(_ job: LaunchAnalysisJob, to record: ShotRecord) -> Bool {
        guard let currentGeneration = generations[record.id] else { return false }
        return job.canAttach(currentGeneration: currentGeneration, record: record)
    }

    public mutating func markPersisted(_ job: LaunchAnalysisJob) {
        guard generations[job.input.shotID] == job.generation,
              pending[job.input.shotID] == job.input else { return }
        pending.removeValue(forKey: job.input.shotID)
    }

    public mutating func cancel(shotID: UUID) {
        generations[shotID] = (generations[shotID] ?? 0) &+ 1
        pending.removeValue(forKey: shotID)
    }

    func pendingInput(for shotID: UUID) -> LaunchAnalysisInput? {
        pending[shotID]
    }
}

/// Shared scheduling/attachment coordinator used by the app's accepted-shot
/// path.  Keeping retry selection beside generation invalidation makes a
/// failed derived write observable and retryable without re-resolving mutable
/// catalogue state.
public struct LaunchAnalysisCoordinator: Equatable {
    private var scheduler = LaunchAnalysisScheduler()

    private struct PendingDerivedAnalysis: Equatable {
        let job: LaunchAnalysisJob
        let analysis: LaunchDerivedAnalysis
    }

    private var staged: [UUID: PendingDerivedAnalysis] = [:]

    public init() {}

    public var pendingShotIDs: Set<UUID> { scheduler.pendingShotIDs }

    public var stagedShotIDs: Set<UUID> { Set(staged.keys) }

    /// True only while the model worker for this exact accepted shot is still
    /// outstanding. A completed result staged after a durable-write failure is
    /// intentionally excluded because the in-memory projection is finished
    /// and the retry path is storage-only.
    public func isAwaitingAnalysis(for record: ShotRecord) -> Bool {
        guard !staged.keys.contains(record.id),
              let input = scheduler.pendingInput(for: record.id),
              input == LaunchAnalysisInput(record: record) else { return false }
        return true
    }

    @discardableResult
    public mutating func schedule(_ record: ShotRecord) -> LaunchAnalysisJob? {
        scheduler.enqueue(record)
    }

    /// Requeues only records whose derived persistence is still pending. A
    /// missing record is cancelled so an erased shot cannot keep a job alive.
    public mutating func retryPending(records: [ShotRecord]) -> [LaunchAnalysisJob] {
        let byID = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        var jobs: [LaunchAnalysisJob] = []
        for identity in scheduler.pendingShotIDs {
            // A completed analysis with a failed durable write is staged for
            // the next transaction. Do not redo its model work while waiting
            // for another persistence opportunity.
            if staged[identity] != nil { continue }
            guard let record = byID[identity] else {
                scheduler.cancel(shotID: identity)
                continue
            }
            if let job = scheduler.enqueue(record) { jobs.append(job) }
        }
        return jobs
    }

    /// Holds a completed result until it is included in a successful durable
    /// replacement. The input is checked again at this boundary so a club
    /// correction or clear cannot persist an obsolete result.
    @discardableResult
    public mutating func stage(_ analysis: LaunchDerivedAnalysis,
                               for job: LaunchAnalysisJob,
                               current record: ShotRecord) -> Bool {
        guard scheduler.canAttach(job, to: record) else { return false }
        staged[job.input.shotID] = PendingDerivedAnalysis(job: job, analysis: analysis)
        return true
    }

    /// Applies staged values to a repository snapshot for display while a
    /// previous durable write is unavailable. This preserves a completed
    /// result when a later raw append refreshes the repository projection.
    public func applyingStaged(to records: [ShotRecord]) -> [ShotRecord] {
        var output = records
        for pending in staged.values {
            guard let index = output.firstIndex(where: { $0.id == pending.job.input.shotID }),
                  scheduler.canAttach(pending.job, to: output[index]) else { continue }
            output[index].verticalLaunchEstimate = pending.analysis.verticalLaunchEstimate
            output[index].trajectoryAnalysis = pending.analysis.trajectoryAnalysis
            output[index].carryFallbackEstimate = pending.analysis.carryFallbackEstimate
        }
        return output
    }

    /// Builds one candidate from the latest durable raw snapshot plus every
    /// still-valid staged derived result. The save closure is the only write
    /// boundary; on failure staged values and jobs remain pending unchanged.
    @discardableResult
    public mutating func persistStaged(records: [ShotRecord],
                                       save: ([ShotRecord]) throws -> Void) throws -> [ShotRecord] {
        var candidate = records
        var committed: [PendingDerivedAnalysis] = []
        var staleIdentities: [UUID] = []
        for (identity, pending) in staged {
            guard let index = candidate.firstIndex(where: { $0.id == identity }),
                  scheduler.canAttach(pending.job, to: candidate[index]) else {
                staleIdentities.append(identity)
                continue
            }
            candidate[index].verticalLaunchEstimate = pending.analysis.verticalLaunchEstimate
            candidate[index].trajectoryAnalysis = pending.analysis.trajectoryAnalysis
            candidate[index].carryFallbackEstimate = pending.analysis.carryFallbackEstimate
            committed.append(pending)
        }
        for identity in staleIdentities {
            staged.removeValue(forKey: identity)
            scheduler.cancel(shotID: identity)
        }
        guard !committed.isEmpty else { return candidate }
        try save(candidate)
        for pending in committed {
            scheduler.markPersisted(pending.job)
            staged.removeValue(forKey: pending.job.input.shotID)
        }
        return candidate
    }

    public func canAttach(_ job: LaunchAnalysisJob, to record: ShotRecord) -> Bool {
        scheduler.canAttach(job, to: record)
    }

    public mutating func markPersisted(_ job: LaunchAnalysisJob) {
        scheduler.markPersisted(job)
    }

    public mutating func cancel(shotID: UUID) {
        scheduler.cancel(shotID: shotID)
        staged.removeValue(forKey: shotID)
    }
}

/// Runs the phone side model from immutable accepted evidence. This type has
/// no BLE or SwiftUI dependency so callers can schedule it off the callback
/// and attach its result by the original ShotRecord identity.
public enum LaunchMetricsPipeline {
    /// Returns whether an accepted shot has the same structurally valid
    /// compact device-I/Q ball candidate used by the Support 3 flight path.
    ///
    /// This intentionally does not qualify transport or runtime mode. The
    /// accepted-shot profile policy applies those boundaries, while the
    /// analyzer reuses this predicate so profile selection and analysis cannot
    /// drift apart.
    static func isQualifyingCompactDeviceIQCandidate(
        metrics: [String: MetricValue],
        evidence: ShotResultEvidence?,
        evidenceIssue: ShotResultEvidenceIssue?) -> Bool {
        guard let ball = metrics["metric_1"], ball.present,
              ball.validity == .valid || ball.validity == .estimated,
              ball.unit == "mph", ball.source == "ops243_iq",
              ["measured", "derived_measurement"].contains(ball.kind.lowercased()),
              let speed = ball.value, speed.isFinite else { return false }
        return evidence == nil && (evidenceIssue == nil || evidenceIssue == .missing)
    }

    /// Freezes the analysis profile at the accepted-shot boundary.
    ///
    /// User Mode enables the existing fallback gate only for a live compact
    /// I/Q result with absent or explicitly missing launch evidence. Developer
    /// Mode preserves the stored profile exactly, including its opt-in
    /// controls. Other transports and metric/evidence shapes retain the
    /// historical User Mode behavior with fallback disabled.
    public static func profileForAcceptedShot(
        configured: LaunchAnalysisProfile,
        developerMode: Bool,
        transport: ShotTransport,
        metrics: [String: MetricValue],
        evidence: ShotResultEvidence?,
        evidenceIssue: ShotResultEvidenceIssue?) -> LaunchAnalysisProfile {
        guard !developerMode else { return configured }
        guard transport == .live,
              isQualifyingCompactDeviceIQCandidate(metrics: metrics,
                                                   evidence: evidence,
                                                   evidenceIssue: evidenceIssue) else {
            return configured.withFallbackEnabled(false)
        }
        return configured.withFallbackEnabled(true)
    }

    /// Display policy for a support-qualified compact device-I/Q result while
    /// optional phone raw diagnostics are absent or still pending. The
    /// trajectory is already frozen by the normal accepted-shot pipeline;
    /// this helper only preserves its device source/provenance for the UI.
    public static func compactDeviceIQDisplayMetrics(
        metrics: [String: MetricValue], trajectory: TrajectoryAnalysis?) -> [String: MetricValue]? {
        guard isQualifyingCompactDeviceIQCandidate(metrics: metrics,
                                                   evidence: nil,
                                                   evidenceIssue: nil),
              let ball = metrics["metric_1"],
              let speed = ball.value,
              let trajectory,
              trajectory.carryYards.isFinite,
              let total = trajectory.totalYards, total.isFinite else { return nil }
        let reason = "device_compact_iq_v1:\(String(format: "%.1f", speed))mph"
        let confidence = Float(trajectory.confidence)
        return [
            "carry": MetricValue(value: trajectory.carryYards, unit: "yd",
                                 source: "ops243_iq_compact", validity: .estimated,
                                 reason: reason, confidence: confidence, kind: "ESTIMATED"),
            "total": MetricValue(value: total, unit: "yd",
                                 source: "ops243_iq_compact", validity: .estimated,
                                 reason: reason, confidence: confidence, kind: "ESTIMATED")
        ]
    }

    public static func analyze(metrics: [String: MetricValue],
                               evidence: ShotResultEvidence?,
                               evidenceIssue: ShotResultEvidenceIssue?,
                               club: ClubProfile?,
                               profile: LaunchAnalysisProfile = .legacy) -> LaunchDerivedAnalysis {
        let absentAngle = MetricValue.absent(unit: "°", reason: evidenceIssue?.rawValue ?? "evidence_unavailable",
                                             kind: "ESTIMATED")
        let absentCarry = MetricValue.absent(unit: "yd", reason: evidenceIssue?.rawValue ?? "evidence_unavailable",
                                             kind: "ESTIMATED")
        guard profile.isValid else {
            return LaunchDerivedAnalysis(verticalLaunchEstimate: nil, trajectoryAnalysis: nil,
                metrics: ["verticalLaunch": .absent(unit: "°", reason: "invalid_profile", kind: "ESTIMATED"),
                          "carry": .absent(unit: "yd", reason: "invalid_profile", kind: "ESTIMATED")])
        }

        // A compact device-I/Q packet is already a support-qualified ball
        // result. It must not wait for, or silently fall back to, a phone raw
        // capture. The packet has no measured angle/axis/impact evidence, so
        // ExperimentalIQFlight applies the frozen club/speed priors and
        // returns both carry and total with explicit estimated provenance.
        if isQualifyingCompactDeviceIQCandidate(metrics: metrics,
                                                 evidence: evidence,
                                                 evidenceIssue: evidenceIssue),
           let ball = metrics["metric_1"],
           let speed = ball.value {
            let clubSpeed = metrics["metric_2"].flatMap { metric -> Double? in
                guard metric.present, metric.unit == "mph", metric.source == "ops243_iq",
                      let value = metric.value, value.isFinite else { return nil }
                return value
            }
            guard profile.fallbackEnabled, let club,
                  let flight = ExperimentalIQFlight.calculate(
                    compactBallSpeedMPH: speed, compactClubSpeedMPH: clubSpeed,
                    club: club, profile: profile) else {
                let reason = profile.fallbackEnabled ? "device_iq_flight_unavailable" : "fallback_disabled"
                return LaunchDerivedAnalysis(verticalLaunchEstimate: nil, trajectoryAnalysis: nil,
                    metrics: ["verticalLaunch": .absent(unit: "°", reason: "angle_evidence_unavailable", kind: "ESTIMATED"),
                              "carry": .absent(unit: "yd", reason: reason, kind: "ESTIMATED"),
                              "total": .absent(unit: "yd", reason: reason, kind: "ESTIMATED")])
            }
            let angleMetric = MetricValue(value: flight.clubPriorAngleDegrees, unit: "°",
                                          source: "model", validity: .estimated,
                                          reason: "device_compact_iq_v1:angle_prior",
                                          confidence: 0.2, kind: "ESTIMATED")
            let reason = "device_compact_iq_v1:\(String(format: "%.1f", speed))mph"
            let carryMetric = MetricValue(value: flight.trajectory.carryYards, unit: "yd",
                                          source: "ops243_iq_compact", validity: .estimated,
                                          reason: reason,
                                          confidence: Float(flight.trajectory.confidence), kind: "ESTIMATED")
            let totalMetric = flight.trajectory.totalYards.map {
                MetricValue(value: $0, unit: "yd", source: "ops243_iq_compact",
                            validity: .estimated, reason: reason,
                            confidence: Float(flight.trajectory.confidence), kind: "ESTIMATED")
            } ?? .absent(unit: "yd", reason: "device_iq_total_unavailable", kind: "ESTIMATED")
            return LaunchDerivedAnalysis(verticalLaunchEstimate: flight.trajectory.verticalLaunchEstimate,
                                         trajectoryAnalysis: flight.trajectory,
                                         metrics: ["verticalLaunch": angleMetric,
                                                   "carry": carryMetric,
                                                   "total": totalMetric])
        }

        func fallback(_ reason: String) -> LaunchDerivedAnalysis {
            guard profile.fallbackEnabled, let club, let ball = metrics["metric_1"], ball.present,
                  ball.validity == .valid || ball.validity == .estimated,
                  ball.unit == "mph", ball.source == "ops243_sz",
                  ["measured", "derived_measurement"].contains(ball.kind.lowercased()),
                  let speed = ball.value, speed.isFinite,
                  let value = CarryFallbackEstimator.estimate(ballSpeedMPH: speed, club: club,
                    environment: profile.environment, geometryRevision: profile.geometry.geometryRevision,
                    spinRPM: SensorSpinContract.qualify(metrics["metric_5"])?.rpm,
                    spinConfidence: SensorSpinContract.qualify(metrics["metric_5"])?.confidence,
                    triggerReason: reason) else {
                return LaunchDerivedAnalysis(verticalLaunchEstimate: nil, trajectoryAnalysis: nil,
                                             metrics: ["verticalLaunch": absentAngle, "carry": absentCarry])
            }
            return LaunchDerivedAnalysis(verticalLaunchEstimate: nil, trajectoryAnalysis: nil,
                metrics: ["verticalLaunch": absentAngle, "carry": MetricValue(value: value.carryYards, unit: "yd", source: value.source, validity: .estimated, reason: value.modelVersion, confidence: Float(value.confidence), kind: "ESTIMATED")], carryFallbackEstimate: value)
        }
        if evidence == nil && (evidenceIssue == nil || evidenceIssue == .missing) { return fallback("angle_evidence_missing") }
        guard let evidence,
              let ball = metrics["metric_1"], ball.present,
              ball.validity != .invalid, ball.validity != .absent,
              let ballSpeed = ball.value, ballSpeed.isFinite, ballSpeed > 0,
              evidence.versionValue == ShotResultEvidence.version,
              evidence.associationPolicy == ShotResultEvidence.policyVersion,
              evidence.points.count >= 6, evidence.points.count <= 8,
              evidence.clippingFlags & 0xfc == 0,
              evidence.clippingFlags & 0x03 != 0x03,
              evidence.impactSource == 1, evidence.impactReason == 8,
              evidence.selectedSpeedMPH.isFinite, evidence.selectedSpeedMPH > 0,
              abs(ballSpeed - Double(evidence.selectedSpeedMPH)) <= 0.05 else {
            return LaunchDerivedAnalysis(verticalLaunchEstimate: nil, trajectoryAnalysis: nil,
                                         metrics: ["verticalLaunch": absentAngle, "carry": absentCarry])
        }
        var previousTime: UInt32 = 0
        var previousRecord: UInt16 = 0
        var anchorFound = false
        for (index, point) in evidence.points.enumerated() {
            guard point.timeOffsetUS > 0, point.timeOffsetUS <= 150_000,
                  index == 0 || point.timeOffsetUS > previousTime,
                  point.radialSpeedMPH.isFinite, point.radialSpeedMPH > 0,
                  point.radialSpeedMPH <= 150,
                  point.radialSpeedMPH >= evidence.selectedSpeedMPH * 0.70,
                  point.radialSpeedMPH <= evidence.selectedSpeedMPH * 1.02,
                  point.recordIndex < 320, point.peakIndex < 5,
                  point.normalizedWeight.isFinite, point.normalizedWeight > 0,
                  point.normalizedWeight <= 1 else {
                return LaunchDerivedAnalysis(verticalLaunchEstimate: nil, trajectoryAnalysis: nil,
                                             metrics: ["verticalLaunch": absentAngle, "carry": absentCarry])
            }
            guard index == 0 || point.recordIndex > previousRecord else {
                return LaunchDerivedAnalysis(verticalLaunchEstimate: nil, trajectoryAnalysis: nil,
                                             metrics: ["verticalLaunch": absentAngle, "carry": absentCarry])
            }
            if point.recordIndex == evidence.selectedRecordIndex,
               point.peakIndex == evidence.selectedPeakIndex,
               abs(Double(point.radialSpeedMPH) - Double(evidence.selectedSpeedMPH)) <= 0.05 {
                anchorFound = true
            }
            previousTime = point.timeOffsetUS
            previousRecord = point.recordIndex
        }
        guard anchorFound else {
            return LaunchDerivedAnalysis(verticalLaunchEstimate: nil, trajectoryAnalysis: nil,
                                         metrics: ["verticalLaunch": absentAngle, "carry": absentCarry])
        }
        let points = evidence.points.map {
            AngleEvidencePoint(timeOffsetSeconds: Double($0.timeOffsetUS) / 1_000_000,
                               radialSpeedMPH: Double($0.radialSpeedMPH),
                               weight: Double($0.normalizedWeight))
        }
        let estimate: VerticalLaunchEstimate?
        switch VerticalLaunchEstimator().estimate(points: points, ballSpeedMPH: ballSpeed, geometry: profile.geometry) {
        case .accepted(let accepted) where accepted.confidence.isFinite && accepted.confidence >= 0.25:
            estimate = accepted
        default:
            estimate = nil
        }
        guard let estimate else {
            return fallback("angle_fit_unavailable")
        }
        let angleMetric = MetricValue(value: estimate.degrees, unit: "°", source: "model",
                                      validity: .estimated, reason: estimate.modelVersion,
                                      confidence: Float(estimate.confidence), kind: "ESTIMATED")
        guard let club else {
            return LaunchDerivedAnalysis(verticalLaunchEstimate: estimate, trajectoryAnalysis: nil,
                                         metrics: ["verticalLaunch": angleMetric, "carry": absentCarry])
        }
        let qualifiedSpin = SensorSpinContract.qualify(metrics["metric_5"])
        let spinRPM = qualifiedSpin?.rpm
        let spinConfidence = qualifiedSpin?.confidence
        let launch = TrajectoryLaunchConditions(
            ballSpeedMPH: ballSpeed, verticalLaunchDegrees: estimate.degrees,
            spinRPM: spinRPM, spinConfidence: spinConfidence,
            verticalLaunchEstimate: estimate, club: club)
        guard let calculatedTrajectory = try? TrajectoryEngine().calculate(launch: launch, environment: profile.environment),
              calculatedTrajectory.carryYards.isFinite, calculatedTrajectory.carryYards >= 0 else {
            return LaunchDerivedAnalysis(verticalLaunchEstimate: estimate, trajectoryAnalysis: nil,
                                         metrics: ["verticalLaunch": angleMetric, "carry": absentCarry])
        }
        var assumptions = calculatedTrajectory.assumptions + [.selectedRadialSpeedMagnitude]
        if qualifiedSpin != nil && !assumptions.contains(.clubTypicalSpin) {
            assumptions.append(.sensorDerivedSpin)
        }
        if evidence.clippingFlags & 0x01 == 0 { assumptions.append(.unknownClipping) }
        let trajectory = TrajectoryAnalysis(
            modelVersion: calculatedTrajectory.modelVersion,
            calculatedAt: calculatedTrajectory.calculatedAt,
            carryYards: calculatedTrajectory.carryYards,
            rolloutYards: calculatedTrajectory.rolloutYards,
            totalYards: calculatedTrajectory.totalYards,
            apexYards: calculatedTrajectory.apexYards,
            flightTimeSeconds: calculatedTrajectory.flightTimeSeconds,
            landingSpeedMPH: calculatedTrajectory.landingSpeedMPH,
            landingAngleDegrees: calculatedTrajectory.landingAngleDegrees,
            confidence: calculatedTrajectory.confidence,
            assumptions: assumptions,
            points: calculatedTrajectory.points,
            lateralYards: calculatedTrajectory.lateralYards,
            surface: calculatedTrajectory.surface,
            environment: calculatedTrajectory.environment,
            verticalLaunchEstimate: calculatedTrajectory.verticalLaunchEstimate)
        let carryMetric = MetricValue(value: trajectory.carryYards, unit: "yd", source: "model",
                                      validity: .estimated, reason: trajectory.modelVersion,
                                      confidence: Float(trajectory.confidence), kind: "ESTIMATED")
        return LaunchDerivedAnalysis(verticalLaunchEstimate: estimate,
                                     trajectoryAnalysis: trajectory,
                                     metrics: ["verticalLaunch": angleMetric, "carry": carryMetric])
    }
}
