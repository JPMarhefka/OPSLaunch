// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum TrajectoryCalculationError: Error, Equatable, Sendable {
    case invalidBallSpeed, invalidVerticalAngle, invalidHorizontalAngle, invalidSpin, invalidSpinAxis
    case invalidEnvironment, invalidTimeStep, invalidSampleInterval, invalidVerticalLaunchEstimate, trajectoryPointLimitExceeded
    case flightDidNotTerminate, invalidLandingPoint, invalidSurface, groundDidNotTerminate, terrainOutsideCoverage
}

public struct AirborneTrajectory: Equatable, Sendable {
    public let points: [TrajectoryPoint]
    public let carryMeters: Double
    public let apexMeters: Double
    public let lateralMeters: Double
    public let flightTimeSeconds: Double
    public let landingSpeedMetersPerSecond: Double
    public let landingAngleDegrees: Double
    public let landingVelocityMetersPerSecond: Vector3D
    public init(points: [TrajectoryPoint], carryMeters: Double, apexMeters: Double, lateralMeters: Double,
                flightTimeSeconds: Double, landingSpeedMetersPerSecond: Double,
                landingAngleDegrees: Double, landingVelocityMetersPerSecond: Vector3D) {
        self.points=points; self.carryMeters=carryMeters; self.apexMeters=apexMeters; self.lateralMeters=lateralMeters; self.flightTimeSeconds=flightTimeSeconds; self.landingSpeedMetersPerSecond=landingSpeedMetersPerSecond; self.landingAngleDegrees=landingAngleDegrees; self.landingVelocityMetersPerSecond=landingVelocityMetersPerSecond
    }
}

public struct TrajectoryIntegrator {
    public let timeStepSeconds: Double
    public let sampleIntervalSeconds: Double
    public let maximumFlightTimeSeconds: Double
    public init(timeStepSeconds: Double = 0.002, sampleIntervalSeconds: Double = 0.05, maximumFlightTimeSeconds: Double = 15) {
        self.timeStepSeconds=timeStepSeconds; self.sampleIntervalSeconds=sampleIntervalSeconds; self.maximumFlightTimeSeconds=maximumFlightTimeSeconds
    }

    public func integrate(ballSpeedMPH: Double, verticalLaunchDegrees: Double,
                          horizontalLaunchDegrees: Double = 0, spinRPM: Double,
                          spinAxisDegrees: Double = 0, environment: EnvironmentProfile = .standard) throws -> AirborneTrajectory {
        guard ballSpeedMPH.isFinite && ballSpeedMPH > 0 else { throw TrajectoryCalculationError.invalidBallSpeed }
        guard verticalLaunchDegrees.isFinite && (0...89).contains(verticalLaunchDegrees) else { throw TrajectoryCalculationError.invalidVerticalAngle }
        guard horizontalLaunchDegrees.isFinite && abs(horizontalLaunchDegrees) <= 89 else { throw TrajectoryCalculationError.invalidHorizontalAngle }
        guard spinRPM.isFinite && spinRPM >= 0 else { throw TrajectoryCalculationError.invalidSpin }
        guard spinAxisDegrees.isFinite else { throw TrajectoryCalculationError.invalidSpinAxis }
        guard environment.airDensityKilogramsPerCubicMeter.isFinite && environment.airDensityKilogramsPerCubicMeter > 0 && environment.gravityMetersPerSecondSquared.isFinite && environment.gravityMetersPerSecondSquared > 0 && environment.windVelocityMetersPerSecond.isFinite else { throw TrajectoryCalculationError.invalidEnvironment }
        guard timeStepSeconds.isFinite && timeStepSeconds >= 0.00001 && timeStepSeconds <= 0.1 else { throw TrajectoryCalculationError.invalidTimeStep }
        guard sampleIntervalSeconds.isFinite && sampleIntervalSeconds >= 0.0001 && sampleIntervalSeconds <= 5 else { throw TrajectoryCalculationError.invalidSampleInterval }
        guard maximumFlightTimeSeconds.isFinite && maximumFlightTimeSeconds > timeStepSeconds else { throw TrajectoryCalculationError.flightDidNotTerminate }
        guard maximumFlightTimeSeconds / timeStepSeconds <= 1_000_000 else { throw TrajectoryCalculationError.invalidTimeStep }

        let speed = ballSpeedMPH * Aerodynamics.metersPerSecondPerMPH
        let v = verticalLaunchDegrees * .pi / 180, h = horizontalLaunchDegrees * .pi / 180
        let velocity = Vector3D(x: speed*cos(v)*cos(h), y: speed*cos(v)*sin(h), z: speed*sin(v))
        let axisAngle = spinAxisDegrees * .pi / 180
        let axis = Vector3D(x: 0, y: -cos(axisAngle), z: sin(axisAngle))
        var omega = spinRPM * 2 * .pi / 60
        var state = [0.0, 0.0, 0.0, velocity.x, velocity.y, velocity.z]
        var points = [TrajectoryPoint(timeSeconds: 0, positionMeters: .zero, velocityMetersPerSecond: velocity, spinRPM: spinRPM, phase: .flight, angularVelocityRadiansPerSecond: axis * omega)]
        var time = 0.0, maxHeight = 0.0, lastSample = 0.0
        // A zero-angle launch starts on the ground, so it is already the
        // contact point. Do not manufacture a negative interpolation fraction.
        if velocity.z <= 0 {
            let landingSpeed = velocity.magnitude
            let landingAngle = atan2(-velocity.z, velocity.horizontalMagnitude) * 180 / .pi
            return AirborneTrajectory(points: points, carryMeters: 0, apexMeters: 0, lateralMeters: 0, flightTimeSeconds: 0, landingSpeedMetersPerSecond: landingSpeed, landingAngleDegrees: landingAngle, landingVelocityMetersPerSecond: velocity)
        }
        while time < maximumFlightTimeSeconds {
            let previous = state
            let next = Aerodynamics.rk4(state: state, omega: omega, axis: axis, environment: environment, dt: timeStepSeconds)
            time += timeStepSeconds
            omega *= exp(-Aerodynamics.spinDecayRate * timeStepSeconds)
            maxHeight = max(maxHeight, next[2])
            if previous[2] > 0 && next[2] <= 0 {
                let denominator = previous[2] - next[2]
                let fraction = abs(denominator) > 1e-12 ? previous[2] / denominator : 0
                let hitTime = (time - timeStepSeconds) + fraction * timeStepSeconds
                var final = [Double](repeating: 0, count: 6)
                for i in 0..<6 { final[i] = previous[i] + fraction * (next[i] - previous[i]) }
                let landingPosition = Vector3D(x: final[0], y: final[1], z: 0)
                let landingVelocity = Vector3D(x: final[3], y: final[4], z: final[5])
                let landingSpeed = landingVelocity.magnitude
                let landingAngle = atan2(-landingVelocity.z, landingVelocity.horizontalMagnitude) * 180 / .pi
                guard landingPosition.isFinite && landingVelocity.isFinite && landingSpeed.isFinite else { throw TrajectoryCalculationError.flightDidNotTerminate }
                points.append(TrajectoryPoint(timeSeconds: hitTime, positionMeters: landingPosition, velocityMetersPerSecond: landingVelocity, spinRPM: omega * 60 / (2 * .pi), phase: .flight, angularVelocityRadiansPerSecond: axis * omega))
                return AirborneTrajectory(points: points, carryMeters: final[0], apexMeters: maxHeight, lateralMeters: final[1], flightTimeSeconds: hitTime, landingSpeedMetersPerSecond: landingSpeed, landingAngleDegrees: landingAngle, landingVelocityMetersPerSecond: landingVelocity)
            }
            state = next
            if time - lastSample >= sampleIntervalSeconds - 1e-12 {
                let p = Vector3D(x: state[0], y: state[1], z: max(0, state[2]))
                let vel = Vector3D(x: state[3], y: state[4], z: state[5])
                points.append(TrajectoryPoint(timeSeconds: time, positionMeters: p, velocityMetersPerSecond: vel, spinRPM: omega * 60 / (2 * .pi), phase: .flight, angularVelocityRadiansPerSecond: axis * omega))
                lastSample = time
            }
        }
        throw TrajectoryCalculationError.flightDidNotTerminate
    }

    public func calculate(ballSpeedMPH: Double, verticalLaunchDegrees: Double, horizontalLaunchDegrees: Double = 0, spinRPM: Double, spinAxisDegrees: Double = 0, environment: EnvironmentProfile = .standard) throws -> AirborneTrajectory {
        try integrate(ballSpeedMPH: ballSpeedMPH, verticalLaunchDegrees: verticalLaunchDegrees, horizontalLaunchDegrees: horizontalLaunchDegrees, spinRPM: spinRPM, spinAxisDegrees: spinAxisDegrees, environment: environment)
    }

    public func integrate(launch: TrajectoryLaunchConditions, spinRPM: Double, spinAxisDegrees: Double = 0, environment: EnvironmentProfile = .standard) throws -> AirborneTrajectory {
        try integrate(ballSpeedMPH: launch.ballSpeedMPH, verticalLaunchDegrees: launch.verticalLaunchDegrees, horizontalLaunchDegrees: launch.horizontalLaunchDegrees ?? 0, spinRPM: spinRPM, spinAxisDegrees: spinAxisDegrees, environment: environment)
    }

    /// Integrates against an imported world-coordinate floor. `launchPosition`
    /// is in metres; when its z is zero the floor height at its XY point is
    /// used as the launch height. With an aim solution, local trajectory
    /// points are transformed into world coordinates before every floor query.
    public func integrate(ballSpeedMPH: Double, verticalLaunchDegrees: Double,
                          horizontalLaunchDegrees: Double = 0, spinRPM: Double,
                          spinAxisDegrees: Double = 0, environment: EnvironmentProfile = .standard,
                          terrain: TerrainTriangleMesh, launchPositionMeters: Vector3D = .zero,
                          aim: RangeAimSolution? = nil,
                          flightHoles: [NortheastRangeHole] = []) throws -> AirborneTrajectory {
        guard ballSpeedMPH.isFinite && ballSpeedMPH > 0 else { throw TrajectoryCalculationError.invalidBallSpeed }
        guard verticalLaunchDegrees.isFinite && (0...89).contains(verticalLaunchDegrees) else { throw TrajectoryCalculationError.invalidVerticalAngle }
        guard horizontalLaunchDegrees.isFinite && abs(horizontalLaunchDegrees) <= 89 else { throw TrajectoryCalculationError.invalidHorizontalAngle }
        guard spinRPM.isFinite && spinRPM >= 0 else { throw TrajectoryCalculationError.invalidSpin }
        guard spinAxisDegrees.isFinite else { throw TrajectoryCalculationError.invalidSpinAxis }
        guard environment.airDensityKilogramsPerCubicMeter.isFinite && environment.airDensityKilogramsPerCubicMeter > 0 && environment.gravityMetersPerSecondSquared.isFinite && environment.gravityMetersPerSecondSquared > 0 && environment.windVelocityMetersPerSecond.isFinite else { throw TrajectoryCalculationError.invalidEnvironment }
        guard launchPositionMeters.isFinite else { throw TrajectoryCalculationError.invalidLandingPoint }
        guard timeStepSeconds.isFinite && timeStepSeconds >= 0.00001 && timeStepSeconds <= 0.1 else { throw TrajectoryCalculationError.invalidTimeStep }
        guard sampleIntervalSeconds.isFinite && sampleIntervalSeconds >= 0.0001 && sampleIntervalSeconds <= 5 else { throw TrajectoryCalculationError.invalidSampleInterval }
        guard maximumFlightTimeSeconds.isFinite && maximumFlightTimeSeconds > timeStepSeconds && maximumFlightTimeSeconds / timeStepSeconds <= 1_000_000 else { throw TrajectoryCalculationError.flightDidNotTerminate }

        func world(_ local: Vector3D) -> Vector3D {
            if let aim { return aim.worldPosition(for: local) }
            return local
        }
        let initialWorldXY = world(Vector3D(launchPositionMeters.x, launchPositionMeters.y, 0))
        guard let initialTerrain = terrain.sample(at: TerrainPoint2D(initialWorldXY.x, initialWorldXY.y)) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
        let initialZ = launchPositionMeters.z == 0 ? initialTerrain.heightMeters : launchPositionMeters.z
        guard initialZ >= initialTerrain.heightMeters - 1e-9 else { throw TrajectoryCalculationError.invalidLandingPoint }
        let speed = ballSpeedMPH * Aerodynamics.metersPerSecondPerMPH
        let v = verticalLaunchDegrees * .pi / 180, h = horizontalLaunchDegrees * .pi / 180
        let velocity = Vector3D(x: speed*cos(v)*cos(h), y: speed*cos(v)*sin(h), z: speed*sin(v))
        let axisAngle = spinAxisDegrees * .pi / 180
        let axis = Vector3D(x: 0, y: -cos(axisAngle), z: sin(axisAngle))
        var omega = spinRPM * 2 * .pi / 60
        var state = [launchPositionMeters.x, launchPositionMeters.y, initialZ, velocity.x, velocity.y, velocity.z]
        var points = [TrajectoryPoint(timeSeconds: 0, positionMeters: world(Vector3D(state[0], state[1], state[2])), velocityMetersPerSecond: aim?.worldVector(for: velocity) ?? velocity, spinRPM: spinRPM, phase: .flight, angularVelocityRadiansPerSecond: aim?.worldVector(for: axis * omega) ?? axis * omega)]
        var time = 0.0, maxHeight = initialZ, lastSample = 0.0
        if velocity.z <= 0 {
            let landing = world(Vector3D(state[0], state[1], initialTerrain.heightMeters))
            return AirborneTrajectory(points: [TrajectoryPoint(timeSeconds: 0, positionMeters: landing, velocityMetersPerSecond: aim?.worldVector(for: velocity) ?? velocity, spinRPM: spinRPM, phase: .flight, angularVelocityRadiansPerSecond: aim?.worldVector(for: axis * omega) ?? axis * omega)], carryMeters: 0, apexMeters: initialZ, lateralMeters: 0, flightTimeSeconds: 0, landingSpeedMetersPerSecond: velocity.magnitude, landingAngleDegrees: atan2(-velocity.z, velocity.horizontalMagnitude) * 180 / .pi, landingVelocityMetersPerSecond: aim?.worldVector(for: velocity) ?? velocity)
        }
        while time < maximumFlightTimeSeconds {
            let previous = state
            let next = Aerodynamics.rk4(state: state, omega: omega, axis: axis, environment: environment, dt: timeStepSeconds)
            time += timeStepSeconds
            omega *= exp(-Aerodynamics.spinDecayRate * timeStepSeconds)
            maxHeight = max(maxHeight, next[2])
            let previousWorld = world(Vector3D(previous[0], previous[1], previous[2]))
            let nextWorld = world(Vector3D(next[0], next[1], next[2]))
            // Props are swept before querying the floor.  A target flag can
            // therefore deflect a descending shot instead of letting the
            // terrain candidate win first and turning the hit into a cosmetic
            // post-process.
            if !flightHoles.isEmpty,
               let hit = NortheastRangeInteractionResolver.firstFlightHit(from: previousWorld, to: nextWorld, holes: flightHoles) {
                let incomingLocal = Vector3D(previous[3], previous[4], previous[5])
                let incomingWorld = aim?.worldVector(for: incomingLocal) ?? incomingLocal
                // A segment can start inside a prop after a previous hit. An
                // outgoing candidate is therefore not a new collision; let
                // the same segment continue to floor arbitration below so a
                // descending ball cannot tunnel through the terrain.
                if incomingWorld.dot(hit.normal) < 0 {
                    let fraction = min(1, max(0, hit.fraction))
                    let hitTime = time - timeStepSeconds + fraction * timeStepSeconds
                    let hitWorld = previousWorld + (nextWorld - previousWorld) * fraction + hit.normal * 0.006
                    let reflectedWorld = incomingWorld - hit.normal * (1.65 * incomingWorld.dot(hit.normal))
                    func localVector(_ worldVector: Vector3D) -> Vector3D {
                        guard let aim else { return worldVector }
                        let c = cos(aim.yawRadians), s = sin(aim.yawRadians)
                        return Vector3D(worldVector.x * c + worldVector.y * s,
                                        -worldVector.x * s + worldVector.y * c,
                                        worldVector.z)
                    }
                    let dx = hitWorld.x - (aim?.teeOriginMeters.x ?? 0)
                    let dy = hitWorld.y - (aim?.teeOriginMeters.y ?? 0)
                    let hitLocalPosition: Vector3D
                    if let aim {
                        let c = cos(aim.yawRadians), s = sin(aim.yawRadians)
                        hitLocalPosition = Vector3D(dx * c + dy * s, -dx * s + dy * c, hitWorld.z)
                    } else {
                        hitLocalPosition = hitWorld
                    }
                    state = [hitLocalPosition.x, hitLocalPosition.y, hitLocalPosition.z,
                             localVector(reflectedWorld).x, localVector(reflectedWorld).y,
                             localVector(reflectedWorld).z]
                    points.append(TrajectoryPoint(timeSeconds: hitTime,
                                                  positionMeters: hitWorld,
                                                  velocityMetersPerSecond: reflectedWorld,
                                                  spinRPM: omega * 60 / (2 * .pi),
                                                  phase: .flight,
                                                  angularVelocityRadiansPerSecond: aim?.worldVector(for: axis * omega) ?? axis * omega,
                                                  interaction: hit.kind))
                    time = hitTime
                    lastSample = hitTime
                    continue
                }
            }
            guard let previousTerrain = terrain.sample(at: TerrainPoint2D(previousWorld.x, previousWorld.y)), let nextTerrain = terrain.sample(at: TerrainPoint2D(nextWorld.x, nextWorld.y)) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
            let previousClearance = previousWorld.z - previousTerrain.heightMeters
            let nextClearance = nextWorld.z - nextTerrain.heightMeters
            if previousClearance > 0 && nextClearance <= 0 {
                let denominator = previousClearance - nextClearance
                let fraction = abs(denominator) > 1e-12 ? previousClearance / denominator : 0
                let hitTime = time - timeStepSeconds + fraction * timeStepSeconds
                var final = [Double](repeating: 0, count: 6)
                for i in 0..<6 { final[i] = previous[i] + fraction * (next[i] - previous[i]) }
                let hitWorldXY = world(Vector3D(final[0], final[1], 0))
                guard let hitTerrain = terrain.sample(at: TerrainPoint2D(hitWorldXY.x, hitWorldXY.y)) else { throw TrajectoryCalculationError.terrainOutsideCoverage }
                let landing = world(Vector3D(final[0], final[1], hitTerrain.heightMeters))
                let localVelocity = Vector3D(final[3], final[4], final[5]), landingVelocity = aim?.worldVector(for: localVelocity) ?? localVelocity
                let finalPoint = TrajectoryPoint(timeSeconds: hitTime, positionMeters: landing, velocityMetersPerSecond: landingVelocity, spinRPM: omega * 60 / (2 * .pi), phase: .flight, angularVelocityRadiansPerSecond: aim?.worldVector(for: axis * omega) ?? axis * omega)
                return AirborneTrajectory(points: points + [finalPoint], carryMeters: final[0] - launchPositionMeters.x, apexMeters: maxHeight, lateralMeters: final[1] - launchPositionMeters.y, flightTimeSeconds: hitTime, landingSpeedMetersPerSecond: landingVelocity.magnitude, landingAngleDegrees: atan2(-landingVelocity.z, landingVelocity.horizontalMagnitude) * 180 / .pi, landingVelocityMetersPerSecond: landingVelocity)
            }
            state = next
            if time - lastSample >= sampleIntervalSeconds - 1e-12 {
                let pLocal = Vector3D(state[0], state[1], state[2]), pWorld = world(pLocal), vLocal = Vector3D(state[3], state[4], state[5])
                let p = TrajectoryPoint(timeSeconds: time, positionMeters: pWorld, velocityMetersPerSecond: aim?.worldVector(for: vLocal) ?? vLocal, spinRPM: omega * 60 / (2 * .pi), phase: .flight, angularVelocityRadiansPerSecond: aim?.worldVector(for: axis * omega) ?? axis * omega)
                points.append(p); lastSample = time
            }
        }
        throw TrajectoryCalculationError.flightDidNotTerminate
    }
}
