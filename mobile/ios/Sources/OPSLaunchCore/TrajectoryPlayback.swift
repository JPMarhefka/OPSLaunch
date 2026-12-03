// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Renderer-neutral target-line coordinates: x is downrange, y is right of
/// the target line, z is up. Positions use metres and velocities use
/// metres/sec; renderer adapters own any coordinate remapping.
public enum TrajectoryCoordinateSystem: String, Codable, Equatable, Sendable {
    case targetLineSI = "xDownrangeYRightZUp"
}

public struct TrajectoryPlaybackFrame: Codable, Equatable, Sendable {
    public let timeSeconds: Double
    public let normalizedProgress: Double
    public let positionMeters: Vector3D
    public let velocityMetersPerSecond: Vector3D
    public let angularVelocityRadiansPerSecond: Vector3D?
    public let phase: TrajectoryPhase
    public let surfaceKind: GroundSurfaceKind?
    public let terrainRegionID: String?
    public let interaction: TrajectoryInteractionKind?
    public init(timeSeconds: Double, normalizedProgress: Double, positionMeters: Vector3D,
                velocityMetersPerSecond: Vector3D, angularVelocityRadiansPerSecond: Vector3D? = nil,
                phase: TrajectoryPhase, surfaceKind: GroundSurfaceKind? = nil,
                terrainRegionID: String? = nil, interaction: TrajectoryInteractionKind? = nil) {
        self.timeSeconds=timeSeconds; self.normalizedProgress=normalizedProgress; self.positionMeters=positionMeters
        self.velocityMetersPerSecond=velocityMetersPerSecond; self.angularVelocityRadiansPerSecond=angularVelocityRadiansPerSecond; self.phase=phase; self.surfaceKind=surfaceKind; self.terrainRegionID=terrainRegionID; self.interaction=interaction
    }
}

public enum TrajectoryPlaybackEventKind: String, Codable, Equatable, Sendable {
    case launch, landing, bounceContact, rollStarted, stopped, surfaceChanged
    case poleContact, clothContact, holeCapture
}

public struct TrajectoryPlaybackEvent: Codable, Equatable, Sendable {
    public let kind: TrajectoryPlaybackEventKind
    public let timeSeconds: Double
    public let positionMeters: Vector3D
    public let fromSurfaceKind: GroundSurfaceKind?
    public let toSurfaceKind: GroundSurfaceKind?
    public let terrainRegionID: String?
    public let interaction: TrajectoryInteractionKind?
    public init(kind: TrajectoryPlaybackEventKind, timeSeconds: Double, positionMeters: Vector3D,
                fromSurfaceKind: GroundSurfaceKind? = nil, toSurfaceKind: GroundSurfaceKind? = nil,
                terrainRegionID: String? = nil, interaction: TrajectoryInteractionKind? = nil) {
        self.kind=kind; self.timeSeconds=timeSeconds; self.positionMeters=positionMeters; self.fromSurfaceKind=fromSurfaceKind; self.toSurfaceKind=toSurfaceKind; self.terrainRegionID=terrainRegionID; self.interaction=interaction
    }
}

public struct TrajectoryPlayback: Codable, Equatable, Sendable {
    public let frames: [TrajectoryPlaybackFrame]
    public let events: [TrajectoryPlaybackEvent]
    public let durationSeconds: Double
    public let frameRateHz: Double
    public let coordinateSystem: TrajectoryCoordinateSystem
    public init(frames: [TrajectoryPlaybackFrame], events: [TrajectoryPlaybackEvent], durationSeconds: Double,
                frameRateHz: Double, coordinateSystem: TrajectoryCoordinateSystem = .targetLineSI) {
        self.frames=frames; self.events=events; self.durationSeconds=durationSeconds; self.frameRateHz=frameRateHz; self.coordinateSystem=coordinateSystem
    }
}

public enum TrajectoryPlaybackError: Error, Equatable, Sendable {
    case invalidFrameRate, invalidFrameLimit, invalidInput, frameLimitExceeded
}

public struct TrajectoryPlaybackBuilder: Sendable {
    public let frameRateHz: Double
    public let maxFrameCount: Int
    public init(frameRateHz: Double = 60, maxFrameCount: Int = 20_000) throws {
        guard frameRateHz.isFinite && (1...240).contains(frameRateHz) else { throw TrajectoryPlaybackError.invalidFrameRate }
        guard maxFrameCount > 0 && maxFrameCount <= 20_000 else { throw TrajectoryPlaybackError.invalidFrameLimit }
        self.frameRateHz=frameRateHz; self.maxFrameCount=maxFrameCount
    }

    private func finite(_ point: TrajectoryPoint) -> Bool {
        point.timeSeconds.isFinite && point.positionMeters.isFinite && point.velocityMetersPerSecond.isFinite && point.spinRPM.isFinite && point.spinRPM >= 0 && (point.angularVelocityRadiansPerSecond?.isFinite ?? true)
    }

    public func build(_ points: [TrajectoryPoint]) throws -> TrajectoryPlayback {
        guard points.count >= 2 && points.allSatisfy(finite) else { throw TrajectoryPlaybackError.invalidInput }
        guard zip(points, points.dropFirst()).allSatisfy({ $0.timeSeconds < $1.timeSeconds }) else { throw TrajectoryPlaybackError.invalidInput }
        let firstTime = points[0].timeSeconds
        let lastTime = points[points.count - 1].timeSeconds
        let duration = lastTime - firstTime
        guard duration.isFinite && duration > 0 else { throw TrajectoryPlaybackError.invalidInput }
        let epsilon = 1e-12
        var times = [firstTime]
        if duration > 0 {
            var index = 1
            while true {
                let time = firstTime + Double(index) / frameRateHz
                if time >= lastTime - epsilon { break }
                times.append(time); index += 1
                if times.count > maxFrameCount { throw TrajectoryPlaybackError.frameLimitExceeded }
            }
        }
        times.append(lastTime)
        let events = makeEvents(points)
        times.append(contentsOf: events.map(\.timeSeconds))
        times.sort()
        var uniqueTimes: [Double] = []
        for time in times where uniqueTimes.last.map({ abs($0 - time) > epsilon }) ?? true { uniqueTimes.append(time) }
        guard uniqueTimes.count <= maxFrameCount else { throw TrajectoryPlaybackError.frameLimitExceeded }

        let frames = uniqueTimes.map { sample(time: $0, points: points, firstTime: firstTime, duration: duration) }
        // Height-aware terrain can legitimately be below the tee (the
        // Northeast pond and lowered greens are negative OPS Z). Keep signed
        // floor heights all the way through playback; RealityKit's coordinate
        // adapter owns the final pose conversion.
        guard frames.allSatisfy({ $0.timeSeconds.isFinite && $0.normalizedProgress.isFinite && (0...1).contains($0.normalizedProgress) && $0.positionMeters.isFinite && $0.velocityMetersPerSecond.isFinite && ($0.angularVelocityRadiansPerSecond?.isFinite ?? true) }) else {
            throw TrajectoryPlaybackError.invalidInput
        }
        guard zip(frames, frames.dropFirst()).allSatisfy({ $0.timeSeconds < $1.timeSeconds }) else { throw TrajectoryPlaybackError.invalidInput }
        return TrajectoryPlayback(frames: frames, events: events, durationSeconds: duration, frameRateHz: frameRateHz)
    }

    public func build(points: [TrajectoryPoint]) throws -> TrajectoryPlayback { try build(points) }

    public func build(_ analysis: TrajectoryAnalysis) throws -> TrajectoryPlayback {
        try build(analysis.points)
    }

    private func makeEvents(_ points: [TrajectoryPoint]) -> [TrajectoryPlaybackEvent] {
        var result = [TrajectoryPlaybackEvent(kind: .launch, timeSeconds: points[0].timeSeconds, positionMeters: points[0].positionMeters)]
        if let landingIndex = points.indices.last(where: { points[$0].phase == .flight && $0 + 1 < points.count && points[$0 + 1].phase != .flight }) {
            result.append(TrajectoryPlaybackEvent(kind: .landing, timeSeconds: points[landingIndex].timeSeconds, positionMeters: points[landingIndex].positionMeters))
        }
        let bounceContact = points.first(where: { $0.interaction == .bounceContact }) ?? points.first(where: { $0.phase == .bounce && (($0.positionMeters.z <= 1e-9 && $0.velocityMetersPerSecond.z <= 1e-9) || $0.velocityMetersPerSecond.z <= 0) }) ?? points.first(where: { $0.phase == .bounce })
        if let bounce = bounceContact {
            result.append(TrajectoryPlaybackEvent(kind: .bounceContact, timeSeconds: bounce.timeSeconds, positionMeters: bounce.positionMeters, toSurfaceKind: bounce.surfaceKind, terrainRegionID: bounce.terrainRegionID, interaction: .bounceContact))
        }
        for point in points {
            guard let interaction = point.interaction else { continue }
            let kind: TrajectoryPlaybackEventKind
            switch interaction {
            case .bounceContact: continue
            case .poleContact: kind = .poleContact
            case .clothContact: kind = .clothContact
            case .holeCapture: kind = .holeCapture
            }
            result.append(TrajectoryPlaybackEvent(kind: kind, timeSeconds: point.timeSeconds,
                                                  positionMeters: point.positionMeters,
                                                  toSurfaceKind: point.surfaceKind,
                                                  terrainRegionID: point.terrainRegionID,
                                                  interaction: interaction))
        }
        if let roll = points.first(where: { $0.phase == .roll }) {
            result.append(TrajectoryPlaybackEvent(kind: .rollStarted, timeSeconds: roll.timeSeconds, positionMeters: roll.positionMeters))
        }
        if let stopped = points.last, stopped.phase == .stopped {
            result.append(TrajectoryPlaybackEvent(kind: .stopped, timeSeconds: stopped.timeSeconds, positionMeters: stopped.positionMeters))
        }
        if let landingIndex = points.indices.last(where: { points[$0].phase == .flight && $0 + 1 < points.count && points[$0 + 1].phase != .flight }),
           points[landingIndex].surfaceKind == nil, points[landingIndex + 1].surfaceKind != nil {
            let entered = points[landingIndex + 1]
            result.append(TrajectoryPlaybackEvent(kind: .surfaceChanged, timeSeconds: points[landingIndex].timeSeconds,
                positionMeters: points[landingIndex].positionMeters, fromSurfaceKind: nil,
                toSurfaceKind: entered.surfaceKind, terrainRegionID: entered.terrainRegionID))
        }
        for pair in zip(points, points.dropFirst()) {
            let lower = pair.0, upper = pair.1
            let isLandingBoundary = lower.phase == .flight && upper.phase != .flight
            guard !isLandingBoundary && (lower.surfaceKind != upper.surfaceKind || lower.terrainRegionID != upper.terrainRegionID) else { continue }
            result.append(TrajectoryPlaybackEvent(kind: .surfaceChanged, timeSeconds: upper.timeSeconds,
                positionMeters: upper.positionMeters, fromSurfaceKind: lower.surfaceKind,
                toSurfaceKind: upper.surfaceKind, terrainRegionID: upper.terrainRegionID))
        }
        return result.sorted {
            if $0.timeSeconds != $1.timeSeconds { return $0.timeSeconds < $1.timeSeconds }
            return eventOrder($0.kind) < eventOrder($1.kind)
        }
    }

    private func eventOrder(_ kind: TrajectoryPlaybackEventKind) -> Int {
        switch kind {
        case .launch: return 0
        case .landing: return 1
        case .surfaceChanged: return 2
        case .bounceContact: return 3
        case .rollStarted: return 4
        case .poleContact, .clothContact: return 4
        case .holeCapture, .stopped: return 5
        }
    }

    private func sample(time: Double, points: [TrajectoryPoint], firstTime: Double, duration: Double) -> TrajectoryPlaybackFrame {
        if let exact = points.first(where: { abs($0.timeSeconds - time) <= 1e-12 }) {
            return frame(from: exact, time: time, firstTime: firstTime, duration: duration)
        }
        let upperIndex = points.firstIndex(where: { $0.timeSeconds > time }) ?? points.count - 1
        let lower = points[upperIndex - 1]
        let upper = points[upperIndex]
        let dt = upper.timeSeconds - lower.timeSeconds
        let u = min(1, max(0, (time - lower.timeSeconds) / dt))
        let lowerIsBounceContact = lower.interaction == .bounceContact || (lower.phase == .bounce && abs(lower.positionMeters.z) <= 1e-9 && lower.velocityMetersPerSecond.z <= 1e-9)
        let sameContinuousPhase = lower.phase == upper.phase && (lower.phase == .flight || lower.phase == .bounce) && !lowerIsBounceContact
        let position: Vector3D
        let velocity: Vector3D
        if sameContinuousPhase {
            let u2=u*u, u3=u2*u
            let h00=2*u3-3*u2+1, h10=u3-2*u2+u, h01 = -2*u3+3*u2, h11=u3-u2
            position = lower.positionMeters * h00 + lower.velocityMetersPerSecond * (dt*h10) + upper.positionMeters * h01 + upper.velocityMetersPerSecond * (dt*h11)
            let d00=(6*u2-6*u)/dt, d10=3*u2-4*u+1, d01=(-6*u2+6*u)/dt, d11=3*u2-2*u
            velocity = lower.positionMeters * d00 + lower.velocityMetersPerSecond * d10 + upper.positionMeters * d01 + upper.velocityMetersPerSecond * d11
        } else {
            position = lower.positionMeters + (upper.positionMeters - lower.positionMeters) * u
            velocity = lower.velocityMetersPerSecond + (upper.velocityMetersPerSecond - lower.velocityMetersPerSecond) * u
        }
        let angular: Vector3D? = if let a = lower.angularVelocityRadiansPerSecond, let b = upper.angularVelocityRadiansPerSecond { a + (b-a) * u } else { nil }
        let phaseChanges = lower.phase != upper.phase
        let sameSurface = lower.surfaceKind == upper.surfaceKind && lower.terrainRegionID == upper.terrainRegionID
        return TrajectoryPlaybackFrame(timeSeconds: time, normalizedProgress: min(1, max(0, (time-firstTime)/duration)), positionMeters: position, velocityMetersPerSecond: velocity, angularVelocityRadiansPerSecond: angular, phase: phaseChanges ? upper.phase : lower.phase, surfaceKind: phaseChanges || sameSurface ? upper.surfaceKind : lower.surfaceKind, terrainRegionID: phaseChanges || sameSurface ? upper.terrainRegionID : lower.terrainRegionID, interaction: nil)
    }

    private func frame(from point: TrajectoryPoint, time: Double, firstTime: Double, duration: Double) -> TrajectoryPlaybackFrame {
        TrajectoryPlaybackFrame(timeSeconds: point.timeSeconds, normalizedProgress: min(1, max(0, (point.timeSeconds-firstTime)/duration)), positionMeters: point.positionMeters, velocityMetersPerSecond: point.velocityMetersPerSecond, angularVelocityRadiansPerSecond: point.angularVelocityRadiansPerSecond, phase: point.phase, surfaceKind: point.surfaceKind, terrainRegionID: point.terrainRegionID, interaction: point.interaction)
    }
}
