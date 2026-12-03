// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct GroundInteractionResult: Equatable, Sendable {
    public let points: [TrajectoryPoint]
    public let rolloutMeters: Double
    public let downrangeRolloutMeters: Double
    public let durationSeconds: Double
    public init(points: [TrajectoryPoint], rolloutMeters: Double, downrangeRolloutMeters: Double? = nil, durationSeconds: Double) { self.points=points; self.rolloutMeters=rolloutMeters; self.downrangeRolloutMeters=downrangeRolloutMeters ?? rolloutMeters; self.durationSeconds=durationSeconds }
}

public struct GroundInteractionEngine {
    public let timeStepSeconds: Double
    public let sampleIntervalSeconds: Double
    public let maximumGroundTimeSeconds: Double
    public let maximumPointCount: Int

    private let ballRadiusMeters = 0.02135
    private let ballMassKilograms = 0.04593
    private let metersPerYard = 1.0 / 1.09361

    public init(timeStepSeconds: Double = 0.005, sampleIntervalSeconds: Double = 0.05, maximumGroundTimeSeconds: Double = 100, maximumPointCount: Int = 5000) { self.timeStepSeconds=timeStepSeconds; self.sampleIntervalSeconds=sampleIntervalSeconds; self.maximumGroundTimeSeconds=maximumGroundTimeSeconds; self.maximumPointCount=maximumPointCount }

    // Endpoint budgets are measured/empirical models. Bounce shape and impulse
    // are animation heuristics because rigid turf contact does not predict turf
    // distance by itself. Fairway: USGA/R&A proposed bounce model (2021),
    // https://assets-us-01.kc-usercontent.com/c42c7bf4-dca7-00ea-4f2e-373223f80f76/250b3e34-9172-4ad1-991f-9d5560cbf832/Proposed%20Bounce%20Model%20for%20Use%20in%20Evaluating%20Optimum%20Overall%20Distance.pdf
    private func measuredDistanceMeters(surface: GroundSurfaceProfile, landingAngleDegrees: Double, spinRPM: Double) -> Double {
        let fairwayYards = max(0, 79.1 - 1.6 * landingAngleDegrees)
        switch surface.kind {
        case .fairway:
            return fairwayYards * metersPerYard
        case .fringe:
            // Fringe uses the fairway empirical endpoint while retaining its
            // own contact and rolling coefficients. This is provisional.
            return fairwayYards * metersPerYard
        case .green:
            // Appendix D of the JGA groove report gives this regression for
            // championship greens at Stimp 10--11 and 68--85 ft/s. Clamping
            // angle and spin is an inference outside that measured domain.
            // https://www.jga.or.jp/jga/html/rules/image/info_groove_second_report_spin_generation_en.pdf
            let angle = min(52, max(36, landingAngleDegrees))
            let backspin = min(9600, max(2800, spinRPM))
            let feet = max(0, 246 - 3.54 * angle - 0.0065 * backspin)
            return feet * 0.3048
        case .rough:
            return max(0, fairwayYards - 8.5) * metersPerYard
        case .sand:
            return min(3, 0.15 * fairwayYards) * metersPerYard
        case .water:
            return 0
        }
    }

    private func isTerminalWater(_ sample: TerrainSurfaceSample) -> Bool {
        sample.profile.kind == .water
    }

    private func spinAxis(_ degrees: Double) -> Vector3D {
        let radians = degrees * .pi / 180
        return Vector3D(x: 0, y: -cos(radians), z: sin(radians))
    }

    private func applyContactImpulse(velocity: Vector3D, omega: Vector3D, surface: GroundSurfaceProfile) -> (velocity: Vector3D, omega: Vector3D) {
        let radius = Vector3D(x: 0, y: 0, z: -ballRadiusMeters)
        let contactVelocity = velocity + omega.cross(radius)
        let tangent = Vector3D(x: contactVelocity.x, y: contactVelocity.y, z: 0)
        let noSlipDelta = tangent * (-2.0 / 7.0)
        let normalSpeed = abs(velocity.z)
        let frictionLimit = surface.impactFriction * (1 + surface.normalRestitution) * normalSpeed
        let tangentMagnitude = noSlipDelta.horizontalMagnitude
        let tangentDelta = tangentMagnitude > frictionLimit && tangentMagnitude > 0
            ? noSlipDelta * (frictionLimit / tangentMagnitude)
            : noSlipDelta
        let deltaVelocity = Vector3D(x: tangentDelta.x, y: tangentDelta.y, z: surface.normalRestitution * normalSpeed - velocity.z)
        let impulse = deltaVelocity * ballMassKilograms
        let inertia = (2.0 / 5.0) * ballMassKilograms * ballRadiusMeters * ballRadiusMeters
        let updatedOmega = omega + radius.cross(impulse) / inertia
        return (velocity + deltaVelocity, updatedOmega)
    }

    private func append(_ phase: TrajectoryPhase, time: Double, position: Vector3D, velocity: Vector3D, omega: Vector3D,
                        surfaceKind: GroundSurfaceKind? = nil, terrainRegionID: String? = nil,
                        interaction: TrajectoryInteractionKind? = nil,
                        points: inout [TrajectoryPoint]) throws {
        guard points.count < maximumPointCount else { throw TrajectoryCalculationError.trajectoryPointLimitExceeded }
        let spin = omega.magnitude * 60 / (2 * .pi)
        let point = TrajectoryPoint(timeSeconds: time, positionMeters: position, velocityMetersPerSecond: velocity,
                                    spinRPM: max(0, spin), phase: phase,
                                    angularVelocityRadiansPerSecond: omega, surfaceKind: surfaceKind,
                                    terrainRegionID: terrainRegionID, interaction: interaction)
        guard point.timeSeconds.isFinite && point.positionMeters.isFinite && point.velocityMetersPerSecond.isFinite && point.spinRPM.isFinite else {
            throw TrajectoryCalculationError.groundDidNotTerminate
        }
        if let previous = points.last, point.timeSeconds <= previous.timeSeconds { throw TrajectoryCalculationError.groundDidNotTerminate }
        points.append(point)
    }

    public func simulate(landingPoint: TrajectoryPoint, surface: GroundSurfaceProfile,
                         spinAxisDegrees: Double = 0, gravityMetersPerSecondSquared: Double = 9.81) throws -> GroundInteractionResult {
        guard landingPoint.positionMeters.isFinite && abs(landingPoint.positionMeters.z) <= 1e-5 && landingPoint.velocityMetersPerSecond.isFinite && landingPoint.velocityMetersPerSecond.z <= 1e-9 else { throw TrajectoryCalculationError.invalidLandingPoint }
        guard landingPoint.timeSeconds.isFinite && landingPoint.timeSeconds >= 0 && landingPoint.spinRPM.isFinite && landingPoint.spinRPM >= 0 else { throw TrajectoryCalculationError.invalidLandingPoint }
        guard spinAxisDegrees.isFinite else { throw TrajectoryCalculationError.invalidSpinAxis }
        guard surface.isValid else { throw TrajectoryCalculationError.invalidSurface }
        guard gravityMetersPerSecondSquared.isFinite && gravityMetersPerSecondSquared > 0 && timeStepSeconds.isFinite && timeStepSeconds >= 0.00001 && timeStepSeconds <= 0.1 && maximumGroundTimeSeconds.isFinite && maximumGroundTimeSeconds > 0 else { throw TrajectoryCalculationError.invalidTimeStep }
        guard sampleIntervalSeconds.isFinite && sampleIntervalSeconds >= 0.0001 && sampleIntervalSeconds <= 5 else { throw TrajectoryCalculationError.invalidSampleInterval }
        guard maximumGroundTimeSeconds / timeStepSeconds <= 2_000_000 else { throw TrajectoryCalculationError.invalidTimeStep }
        guard maximumGroundTimeSeconds / sampleIntervalSeconds <= 5_000 else { throw TrajectoryCalculationError.invalidSampleInterval }
        guard maximumPointCount >= 1 && maximumPointCount <= 5_000 else { throw TrajectoryCalculationError.trajectoryPointLimitExceeded }
        let minimumAdvance = min(timeStepSeconds, sampleIntervalSeconds)
        guard landingPoint.timeSeconds + minimumAdvance > landingPoint.timeSeconds else { throw TrajectoryCalculationError.invalidLandingPoint }

        let incomingHorizontal = landingPoint.velocityMetersPerSecond.horizontalMagnitude
        let landingAngle = atan2(abs(landingPoint.velocityMetersPerSecond.z), incomingHorizontal) * 180 / .pi
        guard landingAngle.isFinite else { throw TrajectoryCalculationError.groundDidNotTerminate }
        var remainingDistance = measuredDistanceMeters(surface: surface, landingAngleDegrees: landingAngle, spinRPM: landingPoint.spinRPM)
        let initialPosition = landingPoint.positionMeters
        var position = initialPosition
        var velocity = landingPoint.velocityMetersPerSecond
        var omega = spinAxis(spinAxisDegrees) * (landingPoint.spinRPM * 2 * .pi / 60)
        var time = landingPoint.timeSeconds
        var points: [TrajectoryPoint] = []
        var bounceContacts = 0
        let maximumBounceContacts = surface.kind == .sand ? 1 : 2
        let epsilon = 1e-10

        while bounceContacts < maximumBounceContacts {
            let contact = applyContactImpulse(velocity: velocity, omega: omega, surface: surface)
            velocity = contact.velocity
            omega = contact.omega
            let normalSpeed = max(0, velocity.z)
            guard normalSpeed.isFinite else { throw TrajectoryCalculationError.groundDidNotTerminate }
            guard normalSpeed >= surface.minimumBounceSpeedMetersPerSecond && remainingDistance > epsilon else { break }
            let bounceDuration = 2 * normalSpeed / gravityMetersPerSecondSquared
            guard bounceDuration.isFinite && bounceDuration > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
            guard time - landingPoint.timeSeconds + bounceDuration < maximumGroundTimeSeconds else { throw TrajectoryCalculationError.groundDidNotTerminate }
            let horizontal = Vector3D(x: velocity.x, y: velocity.y, z: 0)
            let direction = horizontal.normalized() ?? Vector3D(x: 1, y: 0, z: 0)
            let naturalDistance = horizontal.horizontalMagnitude * bounceDuration
            let allocation = bounceContacts == 0 ? 0.70 : 0.50
            let bounceDistance = min(remainingDistance * allocation, naturalDistance)
            guard bounceDistance.isFinite && bounceDistance > epsilon else { break }
            let bounceVelocity = direction * (bounceDistance / bounceDuration)
            let start = position
            let startTime = time
            var offset = sampleIntervalSeconds
            while offset < bounceDuration - epsilon {
                time = startTime + offset
                position = Vector3D(x: start.x + bounceVelocity.x * offset,
                                    y: start.y + bounceVelocity.y * offset,
                                    z: max(0, velocity.z * offset - 0.5 * gravityMetersPerSecondSquared * offset * offset))
                let arcVelocity = Vector3D(x: bounceVelocity.x, y: bounceVelocity.y, z: velocity.z - gravityMetersPerSecondSquared * offset)
                try append(.bounce, time: time, position: position, velocity: arcVelocity, omega: omega, surfaceKind: surface.kind, points: &points)
                offset += sampleIntervalSeconds
            }
            time = startTime + bounceDuration
            position = Vector3D(x: start.x + bounceVelocity.x * bounceDuration, y: start.y + bounceVelocity.y * bounceDuration, z: 0)
            velocity = Vector3D(x: bounceVelocity.x, y: bounceVelocity.y, z: -normalSpeed)
            try append(.bounce, time: time, position: position, velocity: velocity, omega: omega, surfaceKind: surface.kind, points: &points)
            remainingDistance -= bounceDistance
            bounceContacts += 1
        }

        // The remaining measured endpoint distance is rendered as a monotonic
        // roll. Its acceleration follows Penner's (5/7)μg relation and its
        // start speed is derived from the remaining measured/empirical
        // endpoint distance. The rigid-contact limitation is discussed at
        // https://link.springer.com/article/10.1007/s12283-023-00442-4.
        let rollHorizontal = Vector3D(x: velocity.x, y: velocity.y, z: 0)
        let direction = rollHorizontal.normalized() ?? Vector3D(x: 1, y: 0, z: 0)
        let rollDistance = max(0, remainingDistance)
        if rollDistance <= epsilon {
            time += minimumAdvance
            position = Vector3D(x: position.x, y: position.y, z: 0)
            velocity = .zero
            omega = .zero
            try append(.stopped, time: time, position: position, velocity: velocity, omega: omega, surfaceKind: surface.kind, points: &points)
        } else {
            // Penner's rolling relation supplies the animation acceleration;
            // the measured endpoint distance supplies the remaining distance.
            let deceleration = (5.0 / 7.0) * surface.rollingResistance * gravityMetersPerSecondSquared
            guard deceleration.isFinite && deceleration > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
            let rollSpeed = (2 * deceleration * rollDistance).squareRoot()
            let rollDuration = rollSpeed / deceleration
            guard rollSpeed.isFinite && rollSpeed > 0 && rollDuration.isFinite && rollDuration > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
            guard time - landingPoint.timeSeconds + rollDuration < maximumGroundTimeSeconds else { throw TrajectoryCalculationError.groundDidNotTerminate }
            let verticalNormal = Vector3D(x: 0, y: 0, z: 1)
            omega = verticalNormal.cross(direction) * (rollSpeed / ballRadiusMeters)
            let start = position
            let startTime = time
            var offset = sampleIntervalSeconds
            while offset < rollDuration - epsilon {
                let distance = rollSpeed * offset - 0.5 * deceleration * offset * offset
                time = startTime + offset
                position = start + direction * distance
                let sampleSpeed = max(0, rollSpeed - deceleration * offset)
                velocity = direction * sampleSpeed
                omega = verticalNormal.cross(direction) * (sampleSpeed / ballRadiusMeters)
                try append(.roll, time: time, position: position, velocity: velocity, omega: omega, surfaceKind: surface.kind, points: &points)
                offset += sampleIntervalSeconds
            }
            time = startTime + rollDuration
            position = start + direction * rollDistance
            velocity = .zero
            omega = .zero
            try append(.stopped, time: time, position: Vector3D(x: position.x, y: position.y, z: 0), velocity: velocity, omega: omega, surfaceKind: surface.kind, points: &points)
        }

        let endpoint = points.last!.positionMeters
        let rollout = hypot(endpoint.x - initialPosition.x, endpoint.y - initialPosition.y)
        return GroundInteractionResult(points: points, rolloutMeters: rollout,
                                       downrangeRolloutMeters: endpoint.x - initialPosition.x,
                                       durationSeconds: points.last!.timeSeconds - landingPoint.timeSeconds)
    }

    /// Terrain-aware counterpart. The initial surface owns the one empirical
    /// distance budget; later regions only alter contact coefficients and roll
    /// deceleration.
    public func simulate(landingPoint: TrajectoryPoint, terrainMap: TerrainSurfaceMap,
                         spinAxisDegrees: Double = 0, gravityMetersPerSecondSquared: Double = 9.81) throws -> GroundInteractionResult {
        if terrainMap.regions.isEmpty {
            return try simulate(landingPoint: landingPoint, surface: terrainMap.defaultProfile,
                                spinAxisDegrees: spinAxisDegrees, gravityMetersPerSecondSquared: gravityMetersPerSecondSquared)
        }
        guard landingPoint.positionMeters.isFinite && abs(landingPoint.positionMeters.z) <= 1e-5 && landingPoint.velocityMetersPerSecond.isFinite && landingPoint.velocityMetersPerSecond.z <= 1e-9 else { throw TrajectoryCalculationError.invalidLandingPoint }
        guard landingPoint.timeSeconds.isFinite && landingPoint.timeSeconds >= 0 && landingPoint.spinRPM.isFinite && landingPoint.spinRPM >= 0 else { throw TrajectoryCalculationError.invalidLandingPoint }
        guard spinAxisDegrees.isFinite else { throw TrajectoryCalculationError.invalidSpinAxis }
        guard gravityMetersPerSecondSquared.isFinite && gravityMetersPerSecondSquared > 0 && timeStepSeconds.isFinite && timeStepSeconds >= 0.00001 && timeStepSeconds <= 0.1 && maximumGroundTimeSeconds.isFinite && maximumGroundTimeSeconds > 0 else { throw TrajectoryCalculationError.invalidTimeStep }
        guard sampleIntervalSeconds.isFinite && sampleIntervalSeconds >= 0.0001 && sampleIntervalSeconds <= 5 else { throw TrajectoryCalculationError.invalidSampleInterval }
        guard maximumGroundTimeSeconds / timeStepSeconds <= 2_000_000 else { throw TrajectoryCalculationError.invalidTimeStep }
        guard maximumGroundTimeSeconds / sampleIntervalSeconds <= 5_000 else { throw TrajectoryCalculationError.invalidSampleInterval }
        guard maximumPointCount >= 1 && maximumPointCount <= 5_000 else { throw TrajectoryCalculationError.trajectoryPointLimitExceeded }
        let minimumAdvance = min(timeStepSeconds, sampleIntervalSeconds)
        guard landingPoint.timeSeconds + minimumAdvance > landingPoint.timeSeconds else { throw TrajectoryCalculationError.invalidLandingPoint }

        let landingSample = terrainMap.sample(at: landingPoint.positionMeters)
        // A wet landing is terminal.  Keep one finite point after the
        // immutable airborne landing so playback has a monotonic stopped
        // event and the HUD can report Water without inventing rollout.
        if isTerminalWater(landingSample) {
            let stopTime = landingPoint.timeSeconds + minimumAdvance
            var points: [TrajectoryPoint] = []
            try append(.stopped, time: stopTime,
                        position: landingPoint.positionMeters,
                        velocity: .zero,
                        omega: .zero,
                        surfaceKind: .water,
                        terrainRegionID: landingSample.regionID,
                        points: &points)
            return GroundInteractionResult(points: points, rolloutMeters: 0,
                                           downrangeRolloutMeters: 0,
                                           durationSeconds: minimumAdvance)
        }
        let incomingHorizontal = landingPoint.velocityMetersPerSecond.horizontalMagnitude
        let landingAngle = atan2(abs(landingPoint.velocityMetersPerSecond.z), incomingHorizontal) * 180 / .pi
        guard landingAngle.isFinite else { throw TrajectoryCalculationError.groundDidNotTerminate }
        var remainingDistance = measuredDistanceMeters(surface: landingSample.profile, landingAngleDegrees: landingAngle, spinRPM: landingPoint.spinRPM)
        let initialPosition = landingPoint.positionMeters
        var position = initialPosition
        var velocity = landingPoint.velocityMetersPerSecond
        var omega = spinAxis(spinAxisDegrees) * (landingPoint.spinRPM * 2 * .pi / 60)
        var time = landingPoint.timeSeconds
        var points: [TrajectoryPoint] = []
        var bounceContacts = 0
        let maximumBounceContacts = landingSample.profile.kind == .sand ? 1 : 2
        let epsilon = 1e-10
        var active = landingSample

        while bounceContacts < maximumBounceContacts {
            active = terrainMap.sample(at: position)
            if isTerminalWater(active) {
                time += minimumAdvance
                try append(.stopped, time: time, position: position,
                           velocity: .zero, omega: .zero,
                           surfaceKind: .water,
                           terrainRegionID: active.regionID,
                           points: &points)
                break
            }
            let contact = applyContactImpulse(velocity: velocity, omega: omega, surface: active.profile)
            velocity = contact.velocity; omega = contact.omega
            let normalSpeed = max(0, velocity.z)
            guard normalSpeed.isFinite else { throw TrajectoryCalculationError.groundDidNotTerminate }
            guard normalSpeed >= active.profile.minimumBounceSpeedMetersPerSecond && remainingDistance > epsilon else { break }
            let bounceDuration = 2 * normalSpeed / gravityMetersPerSecondSquared
            guard bounceDuration.isFinite && bounceDuration > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
            guard time - landingPoint.timeSeconds + bounceDuration < maximumGroundTimeSeconds else { throw TrajectoryCalculationError.groundDidNotTerminate }
            let horizontal = Vector3D(x: velocity.x, y: velocity.y, z: 0)
            let direction = horizontal.normalized() ?? Vector3D(x: 1, y: 0, z: 0)
            let naturalDistance = horizontal.horizontalMagnitude * bounceDuration
            let allocation = bounceContacts == 0 ? 0.70 : 0.50
            let bounceDistance = min(remainingDistance * allocation, naturalDistance)
            guard bounceDistance.isFinite && bounceDistance > epsilon else { break }
            let bounceVelocity = direction * (bounceDistance / bounceDuration)
            let start = position; let startTime = time
            var offset = sampleIntervalSeconds
            while offset < bounceDuration - epsilon {
                let candidateXY = TerrainPoint2D(start.x + bounceVelocity.x * offset,
                                                  start.y + bounceVelocity.y * offset)
                let candidateHeight = max(0, velocity.z * offset - 0.5 * gravityMetersPerSecondSquared * offset * offset)
                if let transition = try terrainMap.firstSurfaceTransition(
                    from: TerrainPoint2D(start.x, start.y), to: candidateXY,
                    destinationKind: .water),
                   candidateHeight <= 1e-7,
                   isTerminalWater(transition.to) {
                    let transitionDistance = hypot(transition.position.x - start.x,
                                                   transition.position.y - start.y)
                    let fraction = bounceDistance > epsilon ? min(1, max(0, transitionDistance / bounceDistance)) : 0
                    let stopTime = startTime + max(minimumAdvance, bounceDuration * fraction)
                    time = max(startTime + minimumAdvance, stopTime)
                    position = Vector3D(transition.position.x, transition.position.y, 0)
                    velocity = .zero
                    try append(.stopped, time: time, position: position,
                               velocity: .zero, omega: .zero,
                               surfaceKind: .water,
                               terrainRegionID: transition.to.regionID,
                               points: &points)
                    return GroundInteractionResult(points: points,
                                                   rolloutMeters: hypot(position.x - initialPosition.x, position.y - initialPosition.y),
                                                   downrangeRolloutMeters: position.x - initialPosition.x,
                                                   durationSeconds: time - landingPoint.timeSeconds)
                }
                time = startTime + offset
                position = Vector3D(x: start.x + bounceVelocity.x * offset, y: start.y + bounceVelocity.y * offset, z: candidateHeight)
                let arcVelocity = Vector3D(x: bounceVelocity.x, y: bounceVelocity.y, z: velocity.z - gravityMetersPerSecondSquared * offset)
                try append(.bounce, time: time, position: position, velocity: arcVelocity, omega: omega, surfaceKind: active.kind, terrainRegionID: active.regionID, points: &points)
                offset += sampleIntervalSeconds
            }
            time = startTime + bounceDuration
            position = Vector3D(x: start.x + bounceVelocity.x * bounceDuration, y: start.y + bounceVelocity.y * bounceDuration, z: 0)
            velocity = Vector3D(x: bounceVelocity.x, y: bounceVelocity.y, z: -normalSpeed)
            active = terrainMap.sample(at: position)
            if isTerminalWater(active) {
                velocity = .zero
                try append(.stopped, time: time, position: position,
                           velocity: .zero, omega: .zero,
                           surfaceKind: .water,
                           terrainRegionID: active.regionID,
                           points: &points)
                return GroundInteractionResult(points: points,
                                               rolloutMeters: hypot(position.x - initialPosition.x, position.y - initialPosition.y),
                                               downrangeRolloutMeters: position.x - initialPosition.x,
                                               durationSeconds: time - landingPoint.timeSeconds)
            }
            try append(.bounce, time: time, position: position, velocity: velocity, omega: omega, surfaceKind: active.kind, terrainRegionID: active.regionID, points: &points)
            remainingDistance -= bounceDistance
            bounceContacts += 1
        }

        let rollHorizontal = Vector3D(x: velocity.x, y: velocity.y, z: 0)
        let direction = rollHorizontal.normalized() ?? Vector3D(x: 1, y: 0, z: 0)
        let rollDistance = max(0, remainingDistance)
        if rollDistance <= epsilon {
            time += minimumAdvance; position = Vector3D(x: position.x, y: position.y, z: 0); velocity = .zero; omega = .zero
            try append(.stopped, time: time, position: position, velocity: velocity, omega: omega, surfaceKind: active.kind, terrainRegionID: active.regionID, points: &points)
        } else {
            var currentSpeed: Double
            var currentTime = time
            var currentPosition = position
            active = terrainMap.sample(at: currentPosition)
            let initialAcceleration = (5.0 / 7.0) * active.profile.rollingResistance * gravityMetersPerSecondSquared
            guard initialAcceleration.isFinite && initialAcceleration > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
            currentSpeed = (2 * initialAcceleration * rollDistance).squareRoot()
            guard currentSpeed.isFinite && currentSpeed > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
            while true {
                let acceleration = (5.0 / 7.0) * active.profile.rollingResistance * gravityMetersPerSecondSquared
                guard acceleration.isFinite && acceleration > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
                let localStoppingDistance = currentSpeed * currentSpeed / (2 * acceleration)
                guard localStoppingDistance.isFinite && localStoppingDistance > epsilon else {
                    time = currentTime + minimumAdvance
                    position = currentPosition; velocity = .zero; omega = .zero
                    try append(.stopped, time: time, position: Vector3D(x: position.x, y: position.y, z: 0), velocity: velocity, omega: omega, surfaceKind: active.kind, terrainRegionID: active.regionID, points: &points)
                    break
                }
                let target = currentPosition + direction * localStoppingDistance
                let transition = try terrainMap.firstTransition(from: TerrainPoint2D(currentPosition.x, currentPosition.y), to: TerrainPoint2D(target.x, target.y))
                let boundaryDistance: Double
                let nextSample: TerrainSurfaceSample?
                if let transition, transition.fraction > 1e-9 {
                    boundaryDistance = hypot(transition.position.x - currentPosition.x, transition.position.y - currentPosition.y)
                    nextSample = transition.to
                } else { boundaryDistance = localStoppingDistance; nextSample = nil }
                guard acceleration.isFinite && acceleration > 0 && boundaryDistance.isFinite && boundaryDistance > epsilon else {
                    time = currentTime + minimumAdvance
                    position = currentPosition; velocity = .zero; omega = .zero
                    try append(.stopped, time: time, position: Vector3D(x: position.x, y: position.y, z: 0), velocity: velocity, omega: omega, surfaceKind: active.kind, terrainRegionID: active.regionID, points: &points)
                    break
                }
                let stoppingDistance = currentSpeed * currentSpeed / (2 * acceleration)
                let reachesStop = stoppingDistance <= boundaryDistance + epsilon
                let segmentDistance = reachesStop ? stoppingDistance : boundaryDistance
                let segmentEndSpeed = reachesStop ? 0 : max(0, currentSpeed * currentSpeed - 2 * acceleration * segmentDistance).squareRoot()
                let segmentDuration = reachesStop ? currentSpeed / acceleration : (currentSpeed - segmentEndSpeed) / acceleration
                guard segmentDuration.isFinite && segmentDuration > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
                guard currentTime + segmentDuration - landingPoint.timeSeconds < maximumGroundTimeSeconds else { throw TrajectoryCalculationError.groundDidNotTerminate }
                let segmentStart = currentPosition; let segmentStartTime = currentTime
                var offset = sampleIntervalSeconds
                while offset < segmentDuration - epsilon {
                    let distance = currentSpeed * offset - 0.5 * acceleration * offset * offset
                    currentTime = segmentStartTime + offset; currentPosition = segmentStart + direction * distance
                    let sampleSpeed = max(0, currentSpeed - acceleration * offset)
                    velocity = direction * sampleSpeed; omega = Vector3D(0, 0, 1).cross(direction) * (sampleSpeed / ballRadiusMeters)
                    try append(.roll, time: currentTime, position: currentPosition, velocity: velocity, omega: omega, surfaceKind: active.kind, terrainRegionID: active.regionID, points: &points)
                    offset += sampleIntervalSeconds
                }
                currentTime = segmentStartTime + segmentDuration; currentPosition = segmentStart + direction * segmentDistance; currentSpeed = segmentEndSpeed
                time = currentTime; position = Vector3D(x: currentPosition.x, y: currentPosition.y, z: 0); velocity = direction * currentSpeed; omega = Vector3D(0, 0, 1).cross(direction) * (currentSpeed / ballRadiusMeters)
                if reachesStop {
                    velocity = .zero; omega = .zero
                    try append(.stopped, time: time, position: Vector3D(x: currentPosition.x, y: currentPosition.y, z: 0), velocity: velocity, omega: omega, surfaceKind: active.kind, terrainRegionID: active.regionID, points: &points)
                    break
                }
                if let nextSample {
                    if isTerminalWater(nextSample) {
                        velocity = .zero; omega = .zero
                        try append(.stopped, time: time,
                                   position: Vector3D(currentPosition.x, currentPosition.y, 0),
                                   velocity: .zero, omega: .zero,
                                   surfaceKind: .water,
                                   terrainRegionID: nextSample.regionID,
                                   points: &points)
                        break
                    }
                    active = nextSample
                    currentPosition = Vector3D(x: currentPosition.x, y: currentPosition.y, z: 0)
                    try append(.roll, time: currentTime, position: currentPosition, velocity: direction * currentSpeed, omega: Vector3D(0, 0, 1).cross(direction) * (currentSpeed / ballRadiusMeters), surfaceKind: active.kind, terrainRegionID: active.regionID, points: &points)
                }
            }
        }
        let endpoint = points.last!.positionMeters
        return GroundInteractionResult(points: points, rolloutMeters: hypot(endpoint.x - initialPosition.x, endpoint.y - initialPosition.y), downrangeRolloutMeters: endpoint.x - initialPosition.x, durationSeconds: points.last!.timeSeconds - landingPoint.timeSeconds)
    }

    public func calculate(landingPoint: TrajectoryPoint, terrainMap: TerrainSurfaceMap,
                          spinAxisDegrees: Double = 0, gravityMetersPerSecondSquared: Double = 9.81) throws -> GroundInteractionResult {
        try simulate(landingPoint: landingPoint, terrainMap: terrainMap, spinAxisDegrees: spinAxisDegrees, gravityMetersPerSecondSquared: gravityMetersPerSecondSquared)
    }

    public func interact(landingPoint: TrajectoryPoint, terrainMap: TerrainSurfaceMap,
                         spinAxisDegrees: Double = 0, gravityMetersPerSecondSquared: Double = 9.81) throws -> GroundInteractionResult {
        try simulate(landingPoint: landingPoint, terrainMap: terrainMap, spinAxisDegrees: spinAxisDegrees, gravityMetersPerSecondSquared: gravityMetersPerSecondSquared)
    }

    /// Terrain contract path for an imported low-poly floor. Contact and roll
    /// are resolved in the local tangent plane of the sampled triangle. The
    /// existing empirical endpoint distance remains the budget; slope gravity
    /// determines how quickly that budget is consumed and whether sidehill
    /// motion develops.
    public func simulate(landingPoint: TrajectoryPoint, terrain: TerrainContract,
                         holes: [NortheastRangeHole] = [],
                         spinAxisDegrees: Double = 0, gravityMetersPerSecondSquared: Double = 9.81) throws -> GroundInteractionResult {
        guard landingPoint.positionMeters.isFinite && landingPoint.velocityMetersPerSecond.isFinite else { throw TrajectoryCalculationError.invalidLandingPoint }
        guard landingPoint.timeSeconds.isFinite && landingPoint.timeSeconds >= 0 && landingPoint.spinRPM.isFinite && landingPoint.spinRPM >= 0 else { throw TrajectoryCalculationError.invalidLandingPoint }
        guard spinAxisDegrees.isFinite else { throw TrajectoryCalculationError.invalidSpinAxis }
        guard gravityMetersPerSecondSquared.isFinite && gravityMetersPerSecondSquared > 0 && timeStepSeconds.isFinite && timeStepSeconds >= 0.00001 && timeStepSeconds <= 0.1 && sampleIntervalSeconds.isFinite && sampleIntervalSeconds >= 0.0001 && sampleIntervalSeconds <= 5 && maximumGroundTimeSeconds.isFinite && maximumGroundTimeSeconds > 0 else { throw TrajectoryCalculationError.invalidTimeStep }
        guard maximumGroundTimeSeconds / timeStepSeconds <= 2_000_000, maximumGroundTimeSeconds / sampleIntervalSeconds <= 5_000 else { throw TrajectoryCalculationError.invalidTimeStep }
        guard maximumPointCount >= 1 && maximumPointCount <= 5_000 else { throw TrajectoryCalculationError.trajectoryPointLimitExceeded }
        let minimumAdvance = min(timeStepSeconds, sampleIntervalSeconds)
        let point2D = TerrainPoint2D(landingPoint.positionMeters.x, landingPoint.positionMeters.y)
        guard let initial = terrain.sample(at: point2D), abs(landingPoint.positionMeters.z - initial.height) <= 1e-4, landingPoint.velocityMetersPerSecond.dot(initial.normal) <= 1e-8 else { throw TrajectoryCalculationError.invalidLandingPoint }
        if isTerminalWater(initial.surface) {
            let stopTime = landingPoint.timeSeconds + minimumAdvance
            var points: [TrajectoryPoint] = []
            try append(.stopped, time: stopTime,
                       position: Vector3D(landingPoint.positionMeters.x, landingPoint.positionMeters.y, initial.height),
                       velocity: .zero, omega: .zero,
                       surfaceKind: .water,
                       terrainRegionID: initial.surface.regionID,
                       points: &points)
            return GroundInteractionResult(points: points, rolloutMeters: 0,
                                           downrangeRolloutMeters: 0,
                                           durationSeconds: minimumAdvance)
        }
        let incomingHorizontal = landingPoint.velocityMetersPerSecond.horizontalMagnitude
        let landingAngle = atan2(abs(landingPoint.velocityMetersPerSecond.dot(initial.normal)), incomingHorizontal) * 180 / .pi
        guard landingAngle.isFinite else { throw TrajectoryCalculationError.groundDidNotTerminate }
        // The empirical distance budget belongs to the original landing
        // surface. A later recontact can be rough, sand, or green, but its
        // rolling resistance must not manufacture launch energy.
        let landingProfile = initial.surface.profile
        var remainingDistance = measuredDistanceMeters(surface: landingProfile, landingAngleDegrees: landingAngle, spinRPM: landingPoint.spinRPM)
        var position = landingPoint.positionMeters
        var velocity = landingPoint.velocityMetersPerSecond
        var omega: Vector3D
        if let suppliedAngularVelocity = landingPoint.angularVelocityRadiansPerSecond {
            guard suppliedAngularVelocity.isFinite else { throw TrajectoryCalculationError.invalidLandingPoint }
            // Terrain-aware trajectories are already expressed in world
            // coordinates, including their angular velocity. Preserve that
            // frame for the contact impulse instead of rebuilding a local
            // axis from spinAxisDegrees.
            omega = suppliedAngularVelocity
        } else {
            omega = spinAxis(spinAxisDegrees) * (landingPoint.spinRPM * 2 * .pi / 60)
        }
        var time = landingPoint.timeSeconds
        var points: [TrajectoryPoint] = []
        let epsilon = 1e-10
        // A sub-two-centimetre-per-second tangent velocity is physically and
        // visually at rest for this terrain model.  On a steep triangle,
        // retaining a smaller rotating vector can otherwise prevent the
        // terrain roll from terminating before its safety timeout.
        let minimumRollSpeedMetersPerSecond = 0.02

        func projectTangent(_ value: Vector3D, normal: Vector3D) -> Vector3D { value - normal * value.dot(normal) }
        func tangentAcceleration(normal: Vector3D, surface: GroundSurfaceProfile,
                                 velocity: Vector3D, rollPolicy: TerrainRollPolicy) -> Vector3D {
            let gravity = Vector3D(0, 0, -gravityMetersPerSecondSquared)
            let downhill = projectTangent(gravity, normal: normal)
            let speed = velocity.magnitude
            guard speed > 1e-9, let direction = velocity.normalized() else { return downhill }
            let baseResistance = (5.0 / 7.0) * surface.rollingResistance * gravityMetersPerSecondSquared
            let downhillAlongMotion = max(0, downhill.dot(direction))
            let resistanceMagnitude: Double
            // Challenge's default outside-region surface is rough. Its
            // authored landing path can cross fairway/green polygons before
            // entering that rough, so the scene policy—not a global surface
            // coefficient—owns this grade stabilization. Augment only the
            // component parallel to current motion by the downhill grade, so
            // Challenge rough-grade motion retains the authored surface's
            // baseline dissipation instead of accelerating indefinitely. The
            // direction remains signed and is never clamped to downrange;
            // Target Range and all flat/ordinary terrain retain the existing
            // model.
            // Do not treat every Challenge incline as pathological. The blue
            // authored shot crosses ordinary green/fairway grades and relies
            // on their natural signed gravity to roll back toward the green.
            // Engage the Challenge stabilization only when the projected
            // grade exceeds the level-ground rough deceleration. This keeps
            // modest authored slopes identical to the standard model while
            // dissipating the steep red downslope that otherwise dominates
            // the finite empirical roll budget.
            let challengeGradeThreshold = (5.0 / 7.0) * GroundSurfaceProfile.rough.rollingResistance * gravityMetersPerSecondSquared
            if rollPolicy == .challengeGradeAware && downhill.magnitude > challengeGradeThreshold {
                resistanceMagnitude = baseResistance + downhillAlongMotion
            } else {
                resistanceMagnitude = baseResistance
            }
            let resistance = direction * (-resistanceMagnitude)
            return downhill + resistance
        }
        func contact(velocity: Vector3D, omega: Vector3D, normal: Vector3D, surface: GroundSurfaceProfile) -> (Vector3D, Vector3D) {
            let radius = -normal * ballRadiusMeters
            let contactVelocity = velocity + omega.cross(radius)
            let normalSpeed = min(0, contactVelocity.dot(normal))
            let tangentVelocity = contactVelocity - normal * contactVelocity.dot(normal)
            let desired = tangentVelocity * (-2.0 / 7.0)
            let limit = surface.impactFriction * (1 + surface.normalRestitution) * abs(normalSpeed)
            let tangentDelta = desired.magnitude > limit && desired.magnitude > 0 ? desired * (limit / desired.magnitude) : desired
            let delta = tangentDelta + normal * (surface.normalRestitution * abs(normalSpeed) - normalSpeed)
            let impulse = delta * ballMassKilograms
            let inertia = (2.0 / 5.0) * ballMassKilograms * ballRadiusMeters * ballRadiusMeters
            return (velocity + delta, omega + radius.cross(impulse) / inertia)
        }

        func ballisticPosition(start: Vector3D, tangentVelocity: Vector3D,
                               normal: Vector3D, normalSpeed: Double,
                               offset: Double) -> Vector3D {
            start + tangentVelocity * offset + normal * (normalSpeed * offset) +
                Vector3D(0, 0, -0.5 * gravityMetersPerSecondSquared * offset * offset)
        }

        /// Finds the first actual water-floor contact on a bounce path. A
        /// surface transition is only an XY interval boundary; it is not a
        /// contact until the ballistic height reaches that interval's floor.
        /// Evaluate both exact interval endpoints, then refine the first
        /// descending crossing inside the interval. Equality at the end of a
        /// wet interval counts as contact, which prevents a level endpoint
        /// from falling through to an invalid non-terminating bounce.
        func waterContactOffset(start: Vector3D, tangentVelocity: Vector3D,
                                normal: Vector3D, normalSpeed: Double,
                                duration: Double) throws -> Double? {
            let pathStart = TerrainPoint2D(start.x, start.y)
            let pathEndPosition = ballisticPosition(start: start,
                                                    tangentVelocity: tangentVelocity,
                                                    normal: normal,
                                                    normalSpeed: normalSpeed,
                                                    offset: duration)
            let pathEnd = TerrainPoint2D(pathEndPosition.x, pathEndPosition.y)
            let intervals = try terrain.surfaceMap.surfaceIntervals(from: pathStart, to: pathEnd)
            let tolerance = 1e-7
            var firstContact: Double?
            for interval in intervals where interval.to.kind == .water {
                let lower = max(0, min(duration, duration * interval.startFraction))
                let upper = max(lower, min(duration, duration * interval.endFraction))
                guard upper >= lower else { continue }

                func gap(at offset: Double) throws -> Double {
                    let candidate = ballisticPosition(start: start,
                                                       tangentVelocity: tangentVelocity,
                                                       normal: normal,
                                                       normalSpeed: normalSpeed,
                                                       offset: offset)
                    guard let floor = terrain.floorMesh.sample(at: TerrainPoint2D(candidate.x, candidate.y)) else {
                        throw TrajectoryCalculationError.terrainOutsideCoverage
                    }
                    return candidate.z - floor.heightMeters
                }

                let lowerGap = try gap(at: lower)
                let upperGap = try gap(at: upper)
                let contact: Double?
                if lowerGap <= tolerance {
                    contact = lower
                } else if upperGap <= tolerance {
                    // The gap is above zero at the interval start and at or
                    // below zero at its end. Bisection gives an interval-local
                    // contact without ever recording the shoreline early.
                    var left = lower
                    var right = upper
                    for _ in 0..<48 {
                        let middle = (left + right) * 0.5
                        if try gap(at: middle) > tolerance {
                            left = middle
                        } else {
                            right = middle
                        }
                    }
                    contact = right
                } else {
                    contact = nil
                }
                if let contact, firstContact.map({ contact < $0 }) ?? true {
                    firstContact = contact
                }
            }
            return firstContact
        }

        enum BounceContinuationResult {
            case ground(position: Vector3D, time: Double, velocity: Vector3D,
                        omega: Vector3D, distanceMeters: Double)
            case water(position: Vector3D, time: Double,
                       surfaceKind: GroundSurfaceKind, terrainRegionID: String?,
                       distanceMeters: Double)
        }

        /// Continue an airborne bounce after a prop reflection. The normal
        /// bounce arc below is optimized for the common no-prop case; this
        /// bounded helper keeps the exceptional reflected arc physically
        /// continuous and returns to that same ground/roll integrator.
        func continueBounceAfterProp(start: Vector3D, startTime: Double,
                                     velocity: Vector3D, omega: Vector3D) throws -> BounceContinuationResult {
            let gravity = Vector3D(0, 0, -gravityMetersPerSecondSquared)
            let step = min(timeStepSeconds, sampleIntervalSeconds)
            var current = start
            var currentTime = startTime
            var currentVelocity = velocity
            var currentOmega = omega
            var distanceMeters = 0.0
            while currentTime - landingPoint.timeSeconds < maximumGroundTimeSeconds - epsilon {
                let remaining = maximumGroundTimeSeconds - (currentTime - landingPoint.timeSeconds)
                let dt = min(step, remaining)
                guard dt > 1e-9 else { throw TrajectoryCalculationError.groundDidNotTerminate }
                guard let currentSample = terrain.sample(at: TerrainPoint2D(current.x, current.y)) else {
                    throw TrajectoryCalculationError.terrainOutsideCoverage
                }
                let next = current + currentVelocity * dt + gravity * (0.5 * dt * dt)
                let nextVelocity = currentVelocity + gravity * dt
                guard let nextSample = terrain.sample(at: TerrainPoint2D(next.x, next.y)) else {
                    throw TrajectoryCalculationError.terrainOutsideCoverage
                }
                let segment = next - current
                let startGap = current.z - currentSample.height
                let endGap = next.z - nextSample.height
                let floorFraction: Double?
                if startGap <= 1e-9, endGap <= 1e-9 {
                    floorFraction = 0
                } else if startGap > 1e-9, endGap <= 1e-9 {
                    floorFraction = min(1, max(0, startGap / max(1e-12, startGap - endGap)))
                } else {
                    floorFraction = nil
                }
                if let hit = NortheastRangeInteractionResolver.firstFlightHit(
                    from: current, to: next, holes: holes),
                   hit.fraction < (floorFraction ?? .infinity),
                   (currentVelocity + gravity * (dt * hit.fraction)).dot(hit.normal) < 0 {
                    let fraction = min(1, max(0, hit.fraction))
                    let impactBase = current + segment * fraction
                    let impactVelocity = currentVelocity + gravity * (dt * fraction)
                    let reflected = impactVelocity - hit.normal * (1.65 * impactVelocity.dot(hit.normal))
                    guard let impactSample = terrain.sample(at: TerrainPoint2D(impactBase.x, impactBase.y)) else {
                        throw TrajectoryCalculationError.terrainOutsideCoverage
                    }
                    let impact = impactBase + hit.normal * 0.006
                    let impactTime = currentTime + dt * fraction
                    distanceMeters += segment.magnitude * fraction
                    current = impact
                    currentTime = impactTime
                    currentVelocity = reflected
                    currentOmega = impactSample.normal.cross(reflected) / ballRadiusMeters
                    try append(.bounce, time: impactTime, position: impact,
                               velocity: reflected, omega: currentOmega,
                               surfaceKind: impactSample.surface.kind,
                               terrainRegionID: impactSample.surface.regionID,
                               interaction: hit.kind, points: &points)
                    continue
                }
                if let floorFraction {
                    var left = 0.0
                    // The linear fraction only identifies the interval. Use
                    // the known segment endpoint as the bisection upper
                    // bound so terrain slope cannot leave the upper sample
                    // above the floor after a reflected arc.
                    var right = floorFraction == 0 ? 0 : 1.0
                    for _ in 0..<48 {
                        let middle = (left + right) * 0.5
                        let candidate = current + currentVelocity * (dt * middle) + gravity * (0.5 * dt * dt * middle * middle)
                        guard let floor = terrain.floorMesh.sample(at: TerrainPoint2D(candidate.x, candidate.y)) else {
                            throw TrajectoryCalculationError.terrainOutsideCoverage
                        }
                        if candidate.z - floor.heightMeters > 1e-7 {
                            left = middle
                        } else {
                            right = middle
                        }
                    }
                    let contactOffset = dt * right
                    let contactPosition = current + currentVelocity * contactOffset + gravity * (0.5 * contactOffset * contactOffset)
                    guard let contactSample = terrain.sample(at: TerrainPoint2D(contactPosition.x, contactPosition.y)) else {
                        throw TrajectoryCalculationError.terrainOutsideCoverage
                    }
                    distanceMeters += (contactPosition - current).magnitude
                    let contactTime = currentTime + contactOffset
                    if isTerminalWater(contactSample.surface) {
                        let waterPosition = Vector3D(contactPosition.x, contactPosition.y, contactSample.height)
                        return .water(position: waterPosition, time: max(contactTime, currentTime + minimumAdvance),
                                      surfaceKind: .water, terrainRegionID: contactSample.surface.regionID,
                                      distanceMeters: distanceMeters)
                    }
                    let incoming = currentVelocity + gravity * contactOffset
                    let contactNormalSpeed = max(0, -incoming.dot(contactSample.normal))
                    let contactVelocity = projectTangent(incoming, normal: contactSample.normal) - contactSample.normal * contactNormalSpeed
                    let contactOmega = contactSample.normal.cross(contactVelocity) / ballRadiusMeters
                    let contactPositionOnFloor = Vector3D(contactPosition.x, contactPosition.y, contactSample.height)
                    try append(.bounce, time: contactTime, position: contactPositionOnFloor,
                               velocity: contactVelocity, omega: contactOmega,
                               surfaceKind: contactSample.surface.kind,
                               terrainRegionID: contactSample.surface.regionID,
                               interaction: .bounceContact, points: &points)
                    return .ground(position: contactPositionOnFloor, time: contactTime,
                                   velocity: contactVelocity, omega: contactOmega,
                                   distanceMeters: distanceMeters)
                }
                distanceMeters += segment.magnitude
                current = next
                currentTime += dt
                currentVelocity = nextVelocity
                currentOmega = currentSample.normal.cross(currentVelocity) / ballRadiusMeters
                try append(.bounce, time: currentTime, position: current,
                           velocity: currentVelocity, omega: currentOmega,
                           surfaceKind: nextSample.surface.kind,
                           terrainRegionID: nextSample.surface.regionID, points: &points)
            }
            throw TrajectoryCalculationError.groundDidNotTerminate
        }

        let bounced = contact(velocity: velocity, omega: omega, normal: initial.normal, surface: initial.surface.profile)
        velocity = bounced.0; omega = bounced.1
        let normalSpeed = max(0, velocity.dot(initial.normal))
        if normalSpeed >= initial.surface.profile.minimumBounceSpeedMetersPerSecond && remainingDistance > epsilon {
            // Follow the complete world-gravity arc.  The old 0.45 s cap was
            // an animation shortcut: on a high bounce it left the ball above
            // the sampled floor and then snapped it down at the nominal end.
            // That discontinuity is especially visible on the real range's
            // raised triangles.  The return-to-contact time is the physical
            // 2*v/g duration, subject only to the configured step floor.
            let bounceDuration = max(timeStepSeconds, 2 * normalSpeed / gravityMetersPerSecondSquared)
            let start = position, startTime = time
            let rawTangentVelocity = projectTangent(velocity, normal: initial.normal)
            let bounceDirection = rawTangentVelocity.normalized() ?? projectTangent(Vector3D(1, 0, 0), normal: initial.normal).normalized() ?? Vector3D(1, 0, 0)
            let bounceDistance = min(remainingDistance * 0.70, rawTangentVelocity.magnitude * bounceDuration)
            let tangentVelocity = bounceDirection * (bounceDistance / bounceDuration)
            let maximumArcDuration = min(bounceDuration + 1.0,
                                         maximumGroundTimeSeconds - (startTime - landingPoint.timeSeconds))
            let wetContactOffset = try waterContactOffset(start: start,
                                                           tangentVelocity: tangentVelocity,
                                                           normal: initial.normal,
                                                           normalSpeed: normalSpeed,
                                                           duration: maximumArcDuration)
            var terrainContactOffset: Double?
            var propContinuationResolved = false
            var arcTravelDistance = 0.0
            let arcEnd = min(maximumArcDuration, wetContactOffset ?? maximumArcDuration)
            // Include the arc endpoint: on a level triangle the analytic
            // return-to-floor time can land exactly at `arcEnd`, and leaving
            // that endpoint out would incorrectly report a non-terminating
            // dry bounce instead of recording the refined contact.
            var offset = min(sampleIntervalSeconds, arcEnd)
            while offset <= arcEnd + epsilon {
                let scanOffset = min(offset, arcEnd)
                let candidate = ballisticPosition(start: start,
                                                  tangentVelocity: tangentVelocity,
                                                  normal: initial.normal,
                                                  normalSpeed: normalSpeed,
                                                  offset: scanOffset)
                let candidateXY = TerrainPoint2D(candidate.x, candidate.y)
                guard let sample = terrain.sample(at: candidateXY) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
                let segmentStart = position
                let segmentStartTime = time
                let segmentOffset = max(0, segmentStartTime - startTime)
                let segment = candidate - segmentStart
                let startSample = try terrain.validatedSample(at: TerrainPoint2D(segmentStart.x, segmentStart.y))
                let startGap = segmentStart.z - startSample.height
                let endGap = candidate.z - sample.height
                let floorFraction: Double?
                if startGap <= 1e-9, endGap <= 1e-9 {
                    floorFraction = 0
                } else if startGap > 1e-9, endGap <= 1e-9 {
                    floorFraction = min(1, max(0, startGap / max(1e-12, startGap - endGap)))
                } else {
                    floorFraction = nil
                }
                if !holes.isEmpty,
                   let hit = NortheastRangeInteractionResolver.firstFlightHit(
                    from: segmentStart, to: candidate, holes: holes),
                   hit.fraction < (floorFraction ?? .infinity) {
                        let hitFraction = min(1, max(0, hit.fraction))
                        let impactBase = segmentStart + segment * hitFraction
                        let impactTime = segmentStartTime + (scanOffset - segmentOffset) * hitFraction
                        let impactVelocity = tangentVelocity + initial.normal * normalSpeed +
                            Vector3D(0, 0, -gravityMetersPerSecondSquared * (segmentOffset + (scanOffset - segmentOffset) * hitFraction))
                        if impactVelocity.dot(hit.normal) < 0 {
                            let reflected = impactVelocity - hit.normal * (1.65 * impactVelocity.dot(hit.normal))
                            guard let impactSample = terrain.sample(at: TerrainPoint2D(impactBase.x, impactBase.y)) else {
                                throw TrajectoryCalculationError.terrainOutsideCoverage
                            }
                            let impact = impactBase + hit.normal * 0.006
                            let impactOmega = impactSample.normal.cross(reflected) / ballRadiusMeters
                            arcTravelDistance += segment.magnitude * hitFraction
                            try append(.bounce, time: impactTime, position: impact,
                                       velocity: reflected, omega: impactOmega,
                                       surfaceKind: impactSample.surface.kind,
                                       terrainRegionID: impactSample.surface.regionID,
                                       interaction: hit.kind, points: &points)
                            switch try continueBounceAfterProp(start: impact,
                                                               startTime: impactTime,
                                                               velocity: reflected,
                                                               omega: impactOmega) {
                        case let .water(waterPosition, waterTime, surfaceKind, terrainRegionID, _):
                            let stopTime = max(waterTime, impactTime + minimumAdvance)
                            try append(.stopped, time: stopTime,
                                       position: waterPosition, velocity: .zero,
                                       omega: .zero, surfaceKind: surfaceKind,
                                       terrainRegionID: terrainRegionID, points: &points)
                            return GroundInteractionResult(points: points,
                                                           rolloutMeters: hypot(waterPosition.x - landingPoint.positionMeters.x,
                                                                                waterPosition.y - landingPoint.positionMeters.y),
                                                           downrangeRolloutMeters: waterPosition.x - landingPoint.positionMeters.x,
                                                           durationSeconds: stopTime - landingPoint.timeSeconds)
                        case let .ground(contactPosition, contactTime, contactVelocity, contactOmega, continuationDistance):
                            position = contactPosition
                            time = contactTime
                            velocity = contactVelocity
                            omega = contactOmega
                            terrainContactOffset = contactTime - startTime
                            remainingDistance = max(0, remainingDistance - arcTravelDistance - continuationDistance)
                            propContinuationResolved = true
                            break
                            }
                            if propContinuationResolved { break }
                        }
                    }
                if !isTerminalWater(sample.surface), candidate.z <= sample.height {
                    // Refine the first descending crossing rather than using
                    // the sample cadence as a contact time.  This keeps the
                    // recorded position on the actual triangle and avoids a
                    // visible vertical snap when the cadence is 50 ms.
                    var left = max(0, scanOffset - sampleIntervalSeconds)
                    var right = scanOffset
                    for _ in 0..<48 {
                        let middle = (left + right) * 0.5
                        let middlePosition = ballisticPosition(start: start,
                                                               tangentVelocity: tangentVelocity,
                                                               normal: initial.normal,
                                                               normalSpeed: normalSpeed,
                                                               offset: middle)
                        guard let middleSample = terrain.sample(at: TerrainPoint2D(middlePosition.x, middlePosition.y)) else {
                            throw TrajectoryCalculationError.terrainOutsideCoverage
                        }
                        if middlePosition.z > middleSample.height {
                            left = middle
                        } else {
                            right = middle
                        }
                    }
                    terrainContactOffset = right
                    let contactPosition = ballisticPosition(start: start,
                                                             tangentVelocity: tangentVelocity,
                                                             normal: initial.normal,
                                                             normalSpeed: normalSpeed,
                                                             offset: right)
                    guard let contactSample = terrain.sample(at: TerrainPoint2D(contactPosition.x, contactPosition.y)) else {
                        throw TrajectoryCalculationError.terrainOutsideCoverage
                    }
                    position = Vector3D(contactPosition.x, contactPosition.y, contactSample.height)
                    time = startTime + right
                    let incoming = tangentVelocity + initial.normal * normalSpeed +
                        Vector3D(0, 0, -gravityMetersPerSecondSquared * right)
                    let contactNormalSpeed = max(0, -incoming.dot(contactSample.normal))
                    velocity = projectTangent(incoming, normal: contactSample.normal) - contactSample.normal * contactNormalSpeed
                    try append(.bounce, time: time, position: position, velocity: velocity, omega: omega, surfaceKind: contactSample.surface.kind, terrainRegionID: contactSample.surface.regionID, interaction: .bounceContact, points: &points)
                    break
                }
                arcTravelDistance += segment.magnitude
                position = candidate
                time = startTime + scanOffset
                let sampleVelocity = tangentVelocity + initial.normal * normalSpeed +
                    Vector3D(0, 0, -gravityMetersPerSecondSquared * scanOffset)
                try append(.bounce, time: time, position: position, velocity: sampleVelocity, omega: omega, surfaceKind: sample.surface.kind, terrainRegionID: sample.surface.regionID, points: &points)
                offset += sampleIntervalSeconds
            }
            if let wetContactOffset, terrainContactOffset == nil {
                let contactPosition = ballisticPosition(start: start,
                                                         tangentVelocity: tangentVelocity,
                                                         normal: initial.normal,
                                                         normalSpeed: normalSpeed,
                                                         offset: wetContactOffset)
                let waterPoint = TerrainPoint2D(contactPosition.x, contactPosition.y)
                guard let waterSample = terrain.sample(at: waterPoint), isTerminalWater(waterSample.surface) else {
                    throw TrajectoryCalculationError.terrainOutsideCoverage
                }
                guard let waterFloor = terrain.floorMesh.sample(at: waterPoint) else {
                    throw TrajectoryCalculationError.terrainOutsideCoverage
                }
                let stopTime = max(startTime + minimumAdvance, startTime + wetContactOffset)
                let stopPosition = Vector3D(contactPosition.x, contactPosition.y, waterFloor.heightMeters)
                var waterPoints = points
                try append(.stopped, time: stopTime,
                           position: stopPosition,
                           velocity: .zero, omega: .zero,
                           surfaceKind: .water,
                           terrainRegionID: waterSample.surface.regionID,
                           points: &waterPoints)
                return GroundInteractionResult(points: waterPoints,
                                               rolloutMeters: hypot(stopPosition.x - landingPoint.positionMeters.x,
                                                                    stopPosition.y - landingPoint.positionMeters.y),
                                               downrangeRolloutMeters: stopPosition.x - landingPoint.positionMeters.x,
                                               durationSeconds: stopTime - landingPoint.timeSeconds)
            }
            if terrainContactOffset == nil {
                let endpoint = ballisticPosition(start: start,
                                                 tangentVelocity: tangentVelocity,
                                                 normal: initial.normal,
                                                 normalSpeed: normalSpeed,
                                                 offset: bounceDuration)
                guard let sample = terrain.sample(at: TerrainPoint2D(endpoint.x, endpoint.y)) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
                if isTerminalWater(sample.surface) {
                    // A depressed pond can remain below the nominal bounce
                    // endpoint. Continue the same ballistic arc while the
                    // path remains in coverage, using the exact wet interval
                    // scan again so contact is still floor-based rather than
                    // tied to a shoreline sample.
                    let extendedDuration = bounceDuration + 5
                    let extendedWetContact = try waterContactOffset(start: start,
                                                                      tangentVelocity: tangentVelocity,
                                                                      normal: initial.normal,
                                                                      normalSpeed: normalSpeed,
                                                                      duration: extendedDuration)
                    var continuedOffset = bounceDuration + sampleIntervalSeconds
                    while continuedOffset <= extendedDuration + epsilon {
                        let continuedPosition = ballisticPosition(start: start,
                                                                   tangentVelocity: tangentVelocity,
                                                                   normal: initial.normal,
                                                                   normalSpeed: normalSpeed,
                                                                   offset: continuedOffset)
                        if let wetContact = extendedWetContact, wetContact <= continuedOffset + epsilon {
                            // The loop offset is only a sampling cadence. Use
                            // the interval-local root itself for both time and
                            // XY so a depressed pond cannot stop at the next
                            // sample tick (or outside a thin wet polygon).
                            let contactPosition = ballisticPosition(start: start,
                                                                     tangentVelocity: tangentVelocity,
                                                                     normal: initial.normal,
                                                                     normalSpeed: normalSpeed,
                                                                     offset: wetContact)
                            let waterPoint = TerrainPoint2D(contactPosition.x, contactPosition.y)
                            guard let waterSample = terrain.sample(at: waterPoint), isTerminalWater(waterSample.surface),
                                  let waterFloor = terrain.floorMesh.sample(at: waterPoint) else {
                                throw TrajectoryCalculationError.terrainOutsideCoverage
                            }
                            let stopPosition = Vector3D(contactPosition.x, contactPosition.y, waterFloor.heightMeters)
                            let stopTime = startTime + max(bounceDuration, wetContact)
                            try append(.stopped, time: stopTime,
                                       position: stopPosition,
                                       velocity: .zero, omega: .zero,
                                       surfaceKind: .water,
                                       terrainRegionID: waterSample.surface.regionID,
                                       points: &points)
                            return GroundInteractionResult(points: points,
                                                           rolloutMeters: hypot(stopPosition.x - landingPoint.positionMeters.x,
                                                                                stopPosition.y - landingPoint.positionMeters.y),
                                                           downrangeRolloutMeters: stopPosition.x - landingPoint.positionMeters.x,
                                                           durationSeconds: stopTime - landingPoint.timeSeconds)
                        }
                        guard let continued = terrain.sample(at: TerrainPoint2D(continuedPosition.x, continuedPosition.y)) else {
                            throw TrajectoryCalculationError.terrainOutsideCoverage
                        }
                        if !isTerminalWater(continued.surface), continuedPosition.z <= continued.height {
                            terrainContactOffset = continuedOffset
                            position = Vector3D(continuedPosition.x, continuedPosition.y, continued.height)
                            time = startTime + continuedOffset
                            let incoming = tangentVelocity + initial.normal * normalSpeed +
                                Vector3D(0, 0, -gravityMetersPerSecondSquared * continuedOffset)
                            let contactNormalSpeed = max(0, -incoming.dot(continued.normal))
                            velocity = projectTangent(incoming, normal: continued.normal) - continued.normal * contactNormalSpeed
                            try append(.bounce, time: time, position: position, velocity: velocity, omega: omega,
                                       surfaceKind: continued.surface.kind, terrainRegionID: continued.surface.regionID,
                                       interaction: .bounceContact,
                                       points: &points)
                            break
                        }
                        if continuedOffset < extendedDuration {
                            try append(.bounce, time: startTime + continuedOffset,
                                       position: continuedPosition,
                                       velocity: tangentVelocity + initial.normal * normalSpeed +
                                           Vector3D(0, 0, -gravityMetersPerSecondSquared * continuedOffset),
                                       omega: omega,
                                       surfaceKind: continued.surface.kind,
                                       terrainRegionID: continued.surface.regionID,
                                       points: &points)
                        }
                        continuedOffset += sampleIntervalSeconds
                    }
                    if terrainContactOffset == nil {
                        throw TrajectoryCalculationError.groundDidNotTerminate
                    }
                }
                if terrainContactOffset == nil {
                    // A dry arc that has not crossed its sampled floor is not
                    // allowed to teleport to the nominal endpoint.  The scan
                    // above covers the complete return arc plus a bounded
                    // downhill extension; failure means the floor contract
                    // cannot terminate this bounce.
                    throw TrajectoryCalculationError.groundDidNotTerminate
                }
            }
            if !propContinuationResolved {
                remainingDistance = max(0, remainingDistance - tangentVelocity.magnitude * (terrainContactOffset ?? bounceDuration))
            }
        } else {
            velocity = projectTangent(velocity, normal: initial.normal)
        }

        // Preserve the flat empirical distance as an initial rolling-speed
        // budget. Terrain gravity then decides whether the ball stops early
        // uphill or carries farther downhill; distance is never an artificial
        // hard stop.
        guard let rollStart = terrain.sample(at: TerrainPoint2D(position.x, position.y)) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
        // Preserve the incoming bounce-contact sample/event for diagnostics,
        // then apply the actual recontact Coulomb impulse before rolling. A
        // rough recontact therefore removes energy instead of increasing it.
        if points.last?.interaction == .bounceContact {
            let recontact = contact(velocity: velocity,
                                    omega: omega,
                                    normal: rollStart.normal,
                                    surface: rollStart.surface.profile)
            velocity = recontact.0
            omega = recontact.1
        }
        let tangentVelocity = projectTangent(velocity, normal: rollStart.normal)
        let tangentSpeed = tangentVelocity.magnitude
        let flatAcceleration = (5.0 / 7.0) * landingProfile.rollingResistance * gravityMetersPerSecondSquared
        guard flatAcceleration.isFinite && flatAcceleration > 0 else { throw TrajectoryCalculationError.groundDidNotTerminate }
        let budgetSpeed = remainingDistance > epsilon
            ? (2 * flatAcceleration * remainingDistance).squareRoot()
            : 0
        // Never speed up a slow no-rebound hop just to satisfy the empirical
        // endpoint budget. Preserve the actual post-impact tangent direction
        // (including a backspin-induced reversal) instead of inventing +X or
        // clamping against a stale forward axis.
        let initialRollSpeed = min(budgetSpeed, tangentSpeed)
        guard initialRollSpeed.isFinite else { throw TrajectoryCalculationError.groundDidNotTerminate }
        velocity = tangentSpeed > epsilon
            ? tangentVelocity * (initialRollSpeed / tangentSpeed)
            : .zero
        var lastSampleTime = time
        var stoppedByPhysics = false
        while velocity.magnitude > minimumRollSpeedMetersPerSecond {
            guard time - landingPoint.timeSeconds < maximumGroundTimeSeconds else { throw TrajectoryCalculationError.groundDidNotTerminate }
            guard let sample = terrain.sample(at: TerrainPoint2D(position.x, position.y)) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
            if isTerminalWater(sample.surface) {
                time += minimumAdvance
                try append(.stopped, time: time,
                           position: Vector3D(position.x, position.y, sample.height),
                           velocity: .zero, omega: .zero,
                           surfaceKind: .water,
                           terrainRegionID: sample.surface.regionID,
                           points: &points)
                stoppedByPhysics = true
                break
            }
            let tangentVelocity = projectTangent(velocity, normal: sample.normal)
            let acceleration = tangentAcceleration(normal: sample.normal,
                                                   surface: sample.surface.profile,
                                                   velocity: tangentVelocity,
                                                   rollPolicy: terrain.rollPolicy)
            let step = min(timeStepSeconds, sampleIntervalSeconds)
            guard time + step - landingPoint.timeSeconds <= maximumGroundTimeSeconds else { throw TrajectoryCalculationError.groundDidNotTerminate }
            let speed = tangentVelocity.magnitude
            let alongAcceleration = speed > 1e-9 ? acceleration.dot(tangentVelocity / speed) : 0
            let fraction: Double = alongAcceleration < 0 ? min(1, speed / max(1e-12, -alongAcceleration * step)) : 1
            let actualStep = step * fraction
            let nextVelocity = projectTangent(tangentVelocity + acceleration * actualStep, normal: sample.normal)
            let averageVelocity = (tangentVelocity + nextVelocity) * 0.5
            let nextXY = TerrainPoint2D(position.x + averageVelocity.x * actualStep, position.y + averageVelocity.y * actualStep)
            guard let nextSample = terrain.sample(at: nextXY) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
            let cupCandidate = NortheastRangeInteractionResolver.cupCapture(
                from: position,
                to: Vector3D(nextXY.x, nextXY.y, nextSample.height),
                velocity: tangentVelocity,
                holes: holes)
            // A ground-contact point is converted to the ball centre by the
            // shared sweep helper, so a shaft or hem crossing between two
            // roll samples cannot tunnel through the authored prop. The cup
            // candidate is already available above so a slow opening entry
            // can win when it occurs earlier in this same step; otherwise
            // the reflected remainder continues through the terrain loop.
            if !holes.isEmpty,
               let hit = NortheastRangeInteractionResolver.firstFlightHit(
                from: position,
                to: Vector3D(nextXY.x, nextXY.y, nextSample.height),
                holes: holes),
               tangentVelocity.dot(hit.normal) < 0,
               cupCandidate == nil || hit.fraction < cupCandidate!.fraction {
                let fraction = min(1, max(0, hit.fraction))
                let impactXY = TerrainPoint2D(position.x + (nextXY.x - position.x) * fraction,
                                               position.y + (nextXY.y - position.y) * fraction)
                guard let impactSample = terrain.sample(at: impactXY) else {
                    throw TrajectoryCalculationError.terrainOutsideCoverage
                }
                let impactPosition = Vector3D(impactXY.x, impactXY.y, impactSample.height)
                let reflected = tangentVelocity - hit.normal * (1.65 * tangentVelocity.dot(hit.normal))
                let impactVelocity = projectTangent(reflected, normal: impactSample.normal)
                let impactTime = time + max(1e-9, actualStep * fraction)
                position = impactPosition
                time = impactTime
                velocity = impactVelocity
                omega = impactSample.normal.cross(impactVelocity) / ballRadiusMeters
                try append(.roll, time: time, position: position,
                           velocity: velocity, omega: omega,
                           surfaceKind: impactSample.surface.kind,
                           terrainRegionID: impactSample.surface.regionID,
                           interaction: hit.kind, points: &points)
                lastSampleTime = time
                continue
            }
            if let capture = cupCandidate {
                let crossedFraction = capture.fraction
                let cup = capture.hole
                let entryTime = max(time + minimumAdvance, time + actualStep * crossedFraction)
                let entryXY = TerrainPoint2D(position.x + (nextXY.x - position.x) * crossedFraction,
                                              position.y + (nextXY.y - position.y) * crossedFraction)
                guard let entryFloor = terrain.floorMesh.sample(at: entryXY) else {
                    throw TrajectoryCalculationError.terrainOutsideCoverage
                }
                let entryPosition = Vector3D(entryXY.x, entryXY.y, entryFloor.heightMeters)
                // A cup is a short physical drop, not a one-frame teleport.
                // Start at the rim, move the centre through the opening under
                // gravity, and only then publish the terminal capture event.
                let dropDuration = max(0.14, (2 * cup.depthMeters / gravityMetersPerSecondSquared).squareRoot())
                let dropVelocity = Vector3D((cup.centerMeters.x - entryPosition.x) / dropDuration,
                                            (cup.centerMeters.y - entryPosition.y) / dropDuration, 0)
                let middleOffset = dropDuration * 0.5
                let middlePosition = entryPosition + dropVelocity * middleOffset +
                    Vector3D(0, 0, -0.5 * gravityMetersPerSecondSquared * middleOffset * middleOffset)
                let middleVelocity = dropVelocity + Vector3D(0, 0, -gravityMetersPerSecondSquared * middleOffset)
                time = entryTime
                position = entryPosition
                velocity = tangentVelocity
                try append(.roll, time: time, position: position,
                           velocity: velocity, omega: omega,
                           surfaceKind: .green,
                           terrainRegionID: nextSample.surface.regionID,
                           points: &points)
                try append(.roll, time: entryTime + middleOffset,
                           position: middlePosition,
                           velocity: middleVelocity,
                           omega: omega,
                           surfaceKind: .green,
                           terrainRegionID: nextSample.surface.regionID,
                           points: &points)
                let captureTime = entryTime + dropDuration
                position = Vector3D(cup.centerMeters.x, cup.centerMeters.y,
                                    cup.centerMeters.z - cup.depthMeters)
                time = captureTime
                velocity = .zero; omega = .zero
                try append(.stopped, time: time, position: position,
                           velocity: .zero, omega: .zero,
                           surfaceKind: .green,
                           terrainRegionID: nextSample.surface.regionID,
                           interaction: .holeCapture,
                           points: &points)
                stoppedByPhysics = true
                break
            }
            let transitionWater = try terrain.surfaceMap.firstSurfaceTransition(
                from: TerrainPoint2D(position.x, position.y), to: nextXY,
                destinationKind: .water)
            if let transitionWater,
               isTerminalWater(transitionWater.to),
               let waterFloor = terrain.floorMesh.sample(at: transitionWater.position) {
                let fraction = hypot(transitionWater.position.x - position.x,
                                     transitionWater.position.y - position.y) /
                    max(1e-12, hypot(nextXY.x - position.x, nextXY.y - position.y))
                let crossedTime = time + actualStep * min(1, max(0, fraction))
                time = max(time + minimumAdvance, crossedTime)
                position = Vector3D(transitionWater.position.x, transitionWater.position.y, waterFloor.heightMeters)
                velocity = .zero; omega = .zero
                try append(.stopped, time: time, position: position,
                           velocity: .zero, omega: .zero,
                           surfaceKind: .water,
                           terrainRegionID: transitionWater.to.regionID,
                           points: &points)
                stoppedByPhysics = true
                break
            }
            time += actualStep
            position = Vector3D(nextXY.x, nextXY.y, nextSample.height)
            velocity = projectTangent(nextVelocity, normal: nextSample.normal)
            // ω = n × v / r for rolling contact.  Multiplying by speed
            // again scales angular velocity quadratically and caused the
            // post-bounce witness to over-rotate.
            omega = nextSample.normal.cross(velocity) / ballRadiusMeters
            if fraction < 1 || velocity.magnitude <= minimumRollSpeedMetersPerSecond {
                stoppedByPhysics = true
                velocity = .zero; omega = .zero
            }
            if time - lastSampleTime >= sampleIntervalSeconds - 1e-12 || stoppedByPhysics {
                try append(stoppedByPhysics ? .stopped : .roll, time: time, position: position, velocity: stoppedByPhysics ? .zero : velocity, omega: stoppedByPhysics ? .zero : omega, surfaceKind: nextSample.surface.kind, terrainRegionID: nextSample.surface.regionID, points: &points)
                lastSampleTime = time
            }
            if stoppedByPhysics { break }
        }
        if points.isEmpty || points.last?.phase != .stopped {
            guard time + minimumAdvance > time else { throw TrajectoryCalculationError.groundDidNotTerminate }
            guard time + minimumAdvance - landingPoint.timeSeconds <= maximumGroundTimeSeconds else { throw TrajectoryCalculationError.groundDidNotTerminate }
            time += minimumAdvance; velocity = .zero; omega = .zero
            guard let sample = terrain.sample(at: TerrainPoint2D(position.x, position.y)) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
            position = Vector3D(position.x, position.y, sample.height)
            try append(.stopped, time: time, position: position, velocity: .zero, omega: .zero, surfaceKind: sample.surface.kind, terrainRegionID: sample.surface.regionID, points: &points)
        }
        guard let endpoint = points.last?.positionMeters else { throw TrajectoryCalculationError.groundDidNotTerminate }
        return GroundInteractionResult(points: points, rolloutMeters: hypot(endpoint.x - landingPoint.positionMeters.x, endpoint.y - landingPoint.positionMeters.y), downrangeRolloutMeters: endpoint.x - landingPoint.positionMeters.x, durationSeconds: points.last!.timeSeconds - landingPoint.timeSeconds)
    }

    public func calculate(landingPoint: TrajectoryPoint, terrain: TerrainContract,
                          spinAxisDegrees: Double = 0, gravityMetersPerSecondSquared: Double = 9.81) throws -> GroundInteractionResult {
        try simulate(landingPoint: landingPoint, terrain: terrain, spinAxisDegrees: spinAxisDegrees, gravityMetersPerSecondSquared: gravityMetersPerSecondSquared)
    }

    public func calculate(landingPoint: TrajectoryPoint, surface: GroundSurfaceProfile,
                          spinAxisDegrees: Double = 0, gravityMetersPerSecondSquared: Double = 9.81) throws -> GroundInteractionResult {
        try simulate(landingPoint: landingPoint, surface: surface, spinAxisDegrees: spinAxisDegrees, gravityMetersPerSecondSquared: gravityMetersPerSecondSquared)
    }

    public func interact(landingPoint: TrajectoryPoint, surface: GroundSurfaceProfile,
                         spinAxisDegrees: Double = 0, gravityMetersPerSecondSquared: Double = 9.81) throws -> GroundInteractionResult {
        try simulate(landingPoint: landingPoint, surface: surface, spinAxisDegrees: spinAxisDegrees, gravityMetersPerSecondSquared: gravityMetersPerSecondSquared)
    }
}
