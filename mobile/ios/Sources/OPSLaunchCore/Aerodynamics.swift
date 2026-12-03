// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

enum Aerodynamics {
    static let ballMassKilograms = 0.04593
    static let ballRadiusMeters = 0.02135
    static let ballAreaSquareMeters = Double.pi * ballRadiusMeters * ballRadiusMeters
    static let dragBase = 0.205
    static let dragSpinCoefficient = 0.18
    static let liftSaturation = 0.32
    static let liftHalfSpinParameter = 0.15
    static let spinDecayRate = 0.04
    static let metersPerSecondPerMPH = 0.44704
    static let mphPerMetersPerSecond = 1 / metersPerSecondPerMPH

    static func derivatives(state: [Double], omega: Double, axis: Vector3D,
                            environment: EnvironmentProfile) -> [Double] {
        let velocity = Vector3D(x: state[3], y: state[4], z: state[5])
        let relative = velocity - environment.windVelocityMetersPerSecond
        let speed = relative.magnitude
        guard speed >= 1e-6 else { return [velocity.x, velocity.y, velocity.z, 0, 0, -environment.gravityMetersPerSecondSquared] }
        let spinParameter = ballRadiusMeters * omega / speed
        let cd = dragBase + dragSpinCoefficient * spinParameter
        let cl = spinParameter > 0 ? liftSaturation * spinParameter / (liftHalfSpinParameter + spinParameter) : 0
        let q = 0.5 * environment.airDensityKilogramsPerCubicMeter * speed * speed * ballAreaSquareMeters / ballMassKilograms
        let drag = relative * (-cd * q / speed)
        let cross = axis.cross(relative)
        let lift = cross.magnitude > 1e-6 ? cross * (cl * q / cross.magnitude) : .zero
        let acceleration = drag + lift + Vector3D(x: 0, y: 0, z: -environment.gravityMetersPerSecondSquared)
        return [velocity.x, velocity.y, velocity.z, acceleration.x, acceleration.y, acceleration.z]
    }

    static func rk4(state: [Double], omega: Double, axis: Vector3D,
                    environment: EnvironmentProfile, dt: Double) -> [Double] {
        let k1 = derivatives(state: state, omega: omega, axis: axis, environment: environment)
        let s2 = zip(state, k1).map { $0 + 0.5 * dt * $1 }
        let k2 = derivatives(state: s2, omega: omega, axis: axis, environment: environment)
        let s3 = zip(state, k2).map { $0 + 0.5 * dt * $1 }
        let k3 = derivatives(state: s3, omega: omega, axis: axis, environment: environment)
        let s4 = zip(state, k3).map { $0 + dt * $1 }
        let k4 = derivatives(state: s4, omega: omega, axis: axis, environment: environment)
        return (0..<6).map { state[$0] + dt / 6 * (k1[$0] + 2*k2[$0] + 2*k3[$0] + k4[$0]) }
    }
}
