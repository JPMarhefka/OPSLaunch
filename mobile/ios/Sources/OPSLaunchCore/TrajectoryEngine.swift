// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct TrajectoryEngine {
    public let integrator: TrajectoryIntegrator
    public let groundEngine: GroundInteractionEngine
    public init(integrator: TrajectoryIntegrator = .init(), groundEngine: GroundInteractionEngine = .init()) { self.integrator=integrator; self.groundEngine=groundEngine }

    private func interpolate(_ loft: Double, _ table: [(Double, Double)]) -> Double {
        guard let first = table.first, let last = table.last else { return 5000 }
        if loft <= first.0 { return first.1 }; if loft >= last.0 { return last.1 }
        for pair in zip(table, table.dropFirst()) where loft <= pair.1.0 {
            let (a, b) = pair; return a.1 + (b.1-a.1) * (loft-a.0) / (b.0-a.0)
        }
        return last.1
    }

    private func typicalSpin(for club: ClubProfile) -> Double {
        let name = club.displayName.lowercased()
        if name == "driver" || (club.category == .wood && club.number == nil && club.loftDegrees?.isFinite == true && club.loftDegrees! < 13) { return 2700 }
        if club.category == .wood, let n = club.number, [3, 5, 7].contains(n) { return [3:3500, 5:4200, 7:4800][n]! }
        if club.category == .hybrid, let n = club.number, [3, 5, 7, 9].contains(n) { return [3:4400, 5:4900, 7:5300, 9:5800][n]! }
        if club.category == .iron, let n = club.number, (2...9).contains(n) { return [2:4000,3:4500,4:5000,5:5400,6:6000,7:6500,8:7500,9:8500][n]! }
        if name.contains("pitching") || name == "pw" { return 9000 }; if name.contains("gap") || name == "gw" { return 9500 }; if name.contains("sand") || name == "sw" { return 10000 }; if name.contains("lob") || name == "lw" { return 10500 }
        if club.category == .wedge, let loft = club.loftDegrees, loft.isFinite { return interpolate(loft, [(46,9000),(50,9500),(56,10000),(60,10500)]) }
        if club.category == .wood, let loft = club.loftDegrees, loft.isFinite { return interpolate(loft, [(10.5,2700),(15,3500),(19,4200),(21,4800)]) }
        if club.category == .hybrid, let loft = club.loftDegrees, loft.isFinite { return interpolate(loft, [(19,4400),(24,4900),(28,5300),(32,5800)]) }
        return 5000
    }

    public func calculate(launch: TrajectoryLaunchConditions, environment: EnvironmentProfile = .standard,
                          landingSurface: GroundSurfaceProfile = .fairway, calculatedAt: Date = Date()) throws -> TrajectoryAnalysis {
        let verticalEstimate = launch.verticalLaunchEstimate
        if let estimate = verticalEstimate {
            guard estimate.degrees.isFinite && estimate.confidence.isFinite && (0...1).contains(estimate.confidence) && !estimate.modelVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && estimate.geometryRevision > 0 && abs(estimate.degrees - launch.verticalLaunchDegrees) <= 0.25 else { throw TrajectoryCalculationError.invalidVerticalLaunchEstimate }
        }
        var assumptions: [TrajectoryAssumption] = []
        let measured = launch.spinRPM.flatMap { rpm -> Double? in
            guard rpm.isFinite && rpm > 0, let confidence = launch.spinConfidence,
                  SensorSpinContract.qualifiesConfidence(confidence) else { return nil }; return rpm
        }
        let spin: Double
        if let measured { spin = measured } else { spin = typicalSpin(for: launch.club); assumptions.append(.clubTypicalSpin) }
        let horizontal = launch.horizontalLaunchDegrees ?? 0
        if launch.horizontalLaunchDegrees == nil { assumptions.append(.centeredHorizontalLaunch) }
        let axis = launch.spinAxisDegrees ?? 0
        if launch.spinAxisDegrees == nil { assumptions.append(.zeroSpinAxis) }
        if environment == .standard { assumptions.append(.standardAtmosphere) }
        if landingSurface.kind == .fairway || landingSurface.kind == .green {
            assumptions.append(.empiricalTurfModel)
        } else {
            assumptions.append(.provisionalSurfaceModel)
        }
        let airborne = try integrator.integrate(ballSpeedMPH: launch.ballSpeedMPH, verticalLaunchDegrees: launch.verticalLaunchDegrees, horizontalLaunchDegrees: horizontal, spinRPM: spin, spinAxisDegrees: axis, environment: environment)
        let landing = airborne.points.last!
        let ground = try groundEngine.simulate(landingPoint: landing, surface: landingSurface, spinAxisDegrees: axis, gravityMetersPerSecondSquared: environment.gravityMetersPerSecondSquared)
        let points = airborne.points + ground.points
        let metersToYards = 1.09361
        let lateral: Double? = (launch.horizontalLaunchDegrees != nil || launch.spinAxisDegrees != nil) ? airborne.lateralMeters * metersToYards : nil
        // Vertical launch is experimental and is not calibrated unless its
        // provenance is supplied by a future accepted estimator. Never let a
        // high spin-confidence value imply high overall trajectory confidence.
        let verticalConfidence = verticalEstimate?.confidence
        let spinConfidence = launch.spinConfidence.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } ?? 0.5
        let confidence = min(0.75, min(verticalConfidence ?? 0.5, spinConfidence))
        return TrajectoryAnalysis(modelVersion: "ops-trajectory-v2", calculatedAt: calculatedAt,
                                  carryYards: airborne.carryMeters * metersToYards,
                                  rolloutYards: ground.rolloutMeters * metersToYards,
                                  totalYards: (airborne.carryMeters + ground.downrangeRolloutMeters) * metersToYards,
                                  apexYards: airborne.apexMeters * metersToYards,
                                  flightTimeSeconds: airborne.flightTimeSeconds,
                                  landingSpeedMPH: airborne.landingSpeedMetersPerSecond * Aerodynamics.mphPerMetersPerSecond,
                                  landingAngleDegrees: airborne.landingAngleDegrees,
                                  confidence: confidence, assumptions: assumptions, points: points,
                                  lateralYards: lateral, surface: landingSurface.kind, environment: environment,
                                  verticalLaunchEstimate: verticalEstimate)
    }

    /// Calculates airborne motion once, then applies a terrain-aware ground
    /// interaction. The legacy uniform-surface overload above remains the
    /// compatibility path and retains its exact airborne and endpoint values.
    public func calculate(launch: TrajectoryLaunchConditions, environment: EnvironmentProfile = .standard,
                          terrainMap: TerrainSurfaceMap, calculatedAt: Date = Date()) throws -> TrajectoryAnalysis {
        if let estimate = launch.verticalLaunchEstimate {
            guard estimate.degrees.isFinite && estimate.confidence.isFinite && (0...1).contains(estimate.confidence) && !estimate.modelVersion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && estimate.geometryRevision > 0 && abs(estimate.degrees - launch.verticalLaunchDegrees) <= 0.25 else { throw TrajectoryCalculationError.invalidVerticalLaunchEstimate }
        }
        var assumptions: [TrajectoryAssumption] = []
        let measured = launch.spinRPM.flatMap { rpm -> Double? in
            guard rpm.isFinite && rpm > 0, let confidence = launch.spinConfidence,
                  SensorSpinContract.qualifiesConfidence(confidence) else { return nil }
            return rpm
        }
        let spin = measured ?? typicalSpin(for: launch.club)
        if measured == nil { assumptions.append(.clubTypicalSpin) }
        let horizontal = launch.horizontalLaunchDegrees ?? 0
        if launch.horizontalLaunchDegrees == nil { assumptions.append(.centeredHorizontalLaunch) }
        let axis = launch.spinAxisDegrees ?? 0
        if launch.spinAxisDegrees == nil { assumptions.append(.zeroSpinAxis) }
        if environment == .standard { assumptions.append(.standardAtmosphere) }
        let airborne = try integrator.integrate(ballSpeedMPH: launch.ballSpeedMPH, verticalLaunchDegrees: launch.verticalLaunchDegrees,
                                                 horizontalLaunchDegrees: horizontal, spinRPM: spin, spinAxisDegrees: axis, environment: environment)
        let landing = airborne.points.last!
        let ground = try groundEngine.simulate(landingPoint: landing, terrainMap: terrainMap,
                                               spinAxisDegrees: axis,
                                               gravityMetersPerSecondSquared: environment.gravityMetersPerSecondSquared)
        let initialSurface = terrainMap.sample(at: landing.positionMeters).kind
        assumptions.append(initialSurface == .fairway || initialSurface == .green ? .empiricalTurfModel : .provisionalSurfaceModel)
        let lateral: Double? = (launch.horizontalLaunchDegrees != nil || launch.spinAxisDegrees != nil) ? airborne.lateralMeters * 1.09361 : nil
        let verticalConfidence = launch.verticalLaunchEstimate?.confidence
        let spinConfidence = launch.spinConfidence.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } ?? 0.5
        let confidence = min(0.75, min(verticalConfidence ?? 0.5, spinConfidence))
        return TrajectoryAnalysis(modelVersion: "ops-trajectory-v2", calculatedAt: calculatedAt,
                                  carryYards: airborne.carryMeters * 1.09361, rolloutYards: ground.rolloutMeters * 1.09361,
                                  totalYards: (airborne.carryMeters + ground.downrangeRolloutMeters) * 1.09361,
                                  apexYards: airborne.apexMeters * 1.09361, flightTimeSeconds: airborne.flightTimeSeconds,
                                  landingSpeedMPH: airborne.landingSpeedMetersPerSecond * Aerodynamics.mphPerMetersPerSecond,
                                  landingAngleDegrees: airborne.landingAngleDegrees, confidence: confidence, assumptions: assumptions,
                                  points: airborne.points + ground.points, lateralYards: lateral,
                                  surface: initialSurface, environment: environment,
                                  verticalLaunchEstimate: launch.verticalLaunchEstimate)
    }

    /// Height-aware range calculation. The aim transform is applied before
    /// every floor query, so imported Blender geometry remains authoritative
    /// in world coordinates while launch inputs stay target-line local.
    public func calculate(launch: TrajectoryLaunchConditions, environment: EnvironmentProfile = .standard,
                          terrain: TerrainContract, aim: RangeAimSolution,
                          launchPositionMeters: Vector3D = .zero,
                          holes: [NortheastRangeHole] = [],
                          calculatedAt: Date = Date()) throws -> TrajectoryAnalysis {
        let measured = launch.spinRPM.flatMap { rpm -> Double? in
            guard rpm.isFinite && rpm > 0, let confidence = launch.spinConfidence,
                  SensorSpinContract.qualifiesConfidence(confidence) else { return nil }
            return rpm
        }
        let spin = measured ?? typicalSpin(for: launch.club)
        let axis = launch.spinAxisDegrees ?? 0
        let airborne = try integrator.integrate(ballSpeedMPH: launch.ballSpeedMPH, verticalLaunchDegrees: launch.verticalLaunchDegrees,
                                                 horizontalLaunchDegrees: launch.horizontalLaunchDegrees ?? 0, spinRPM: spin,
                                                 spinAxisDegrees: axis, environment: environment, terrain: terrain.floorMesh,
                                                 launchPositionMeters: launchPositionMeters, aim: aim,
                                                 flightHoles: holes)
        let path = airborne.points
        let landing = path.last!
        let ground = try groundEngine.simulate(landingPoint: landing, terrain: terrain, holes: holes,
                                               spinAxisDegrees: axis, gravityMetersPerSecondSquared: environment.gravityMetersPerSecondSquared)
        let initialSurface = terrain.surfaceMap.sample(at: TerrainPoint2D(landing.positionMeters.x, landing.positionMeters.y)).kind
        let targetAxis = aim.worldVector(for: Vector3D(1, 0, 0)).normalized() ?? Vector3D(1, 0, 0)
        let groundEndpoint = ground.points.last?.positionMeters ?? landing.positionMeters
        let targetLineRollout = (groundEndpoint - landing.positionMeters).dot(targetAxis)
        var assumptions: [TrajectoryAssumption] = [.rangePrior]
        if measured == nil { assumptions.append(.clubTypicalSpin) }
        else { assumptions.append(.sensorDerivedSpin) }
        if launch.horizontalLaunchDegrees == nil { assumptions.append(.centeredHorizontalLaunch) }
        if launch.spinAxisDegrees == nil { assumptions.append(.zeroSpinAxis) }
        if environment == .standard { assumptions.append(.standardAtmosphere) }
        assumptions.append(initialSurface == .fairway || initialSurface == .green ? .empiricalTurfModel : .provisionalSurfaceModel)
        let verticalConfidence = launch.verticalLaunchEstimate?.confidence
        let spinConfidence = launch.spinConfidence.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } ?? 0.5
        let pathLanding = path.last ?? landing
        let worldLaunch = aim.worldPosition(for: launchPositionMeters)
        let lateralAxis = aim.worldVector(for: Vector3D(0, 1, 0)).normalized() ?? Vector3D(0, 1, 0)
        // Carry/lateral are target-line quantities, not world X/Y.  This is
        // important for the Northeast targets whose flags are intentionally
        // offset to either side of the tee line.
        let pathCarry = (pathLanding.positionMeters - worldLaunch).dot(targetAxis)
        let pathLateral = (pathLanding.positionMeters - worldLaunch).dot(lateralAxis)
        let pathApex = path.map { $0.positionMeters.z }.max() ?? airborne.apexMeters
        let pathFlightTime = pathLanding.timeSeconds
        return TrajectoryAnalysis(modelVersion: "ops-trajectory-v2-height-aware", calculatedAt: calculatedAt,
                                  carryYards: pathCarry * 1.09361, rolloutYards: ground.rolloutMeters * 1.09361,
                                  totalYards: (pathCarry + targetLineRollout) * 1.09361,
                                  apexYards: pathApex * 1.09361, flightTimeSeconds: pathFlightTime,
                                  landingSpeedMPH: pathLanding.velocityMetersPerSecond.magnitude * Aerodynamics.mphPerMetersPerSecond,
                                  landingAngleDegrees: airborne.landingAngleDegrees,
                                  confidence: min(0.75, min(verticalConfidence ?? 0.5, spinConfidence)), assumptions: assumptions,
                                  points: path + ground.points,
                                  lateralYards: (launch.horizontalLaunchDegrees != nil || launch.spinAxisDegrees != nil) ? pathLateral * 1.09361 : nil,
                                  surface: initialSurface, environment: environment, verticalLaunchEstimate: launch.verticalLaunchEstimate)
    }
}
