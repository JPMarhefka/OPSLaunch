// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct VerticalLaunchEstimator {
    public init() {}

    public func estimate(points: [AngleEvidencePoint], ballSpeedMPH: Double,
                         geometry: RadarGeometryPrior = .standard) -> VerticalLaunchEstimationResult {
        guard ballSpeedMPH.isFinite && ballSpeedMPH > 0 else { return .rejected(.invalidBallSpeed) }
        guard geometry.isValid else { return .rejected(.invalidGeometry) }
        guard points.allSatisfy({ $0.timeOffsetSeconds.isFinite && $0.radialSpeedMPH.isFinite && $0.weight.isFinite }) else { return .rejected(.invalidEvidence) }
        let timestamps = points.map(\.timeOffsetSeconds)
        if Set(timestamps).count != timestamps.count { return .rejected(.duplicateTimestamp) }
        guard points.allSatisfy({ $0.timeOffsetSeconds > 0 && $0.timeOffsetSeconds <= 0.150 && $0.radialSpeedMPH > 0 && $0.weight > 0 && $0.weight <= 1 }) else { return .rejected(.invalidEvidence) }
        guard points.allSatisfy({ $0.radialSpeedMPH <= ballSpeedMPH * 1.02 }) else { return .rejected(.radialSpeedExceedsBallSpeed) }
        let usable = points.sorted { $0.timeOffsetSeconds < $1.timeOffsetSeconds }.prefix(8)
        guard usable.count >= 6 else { return .rejected(.insufficientEvidence) }
        let values = Array(usable)

        struct Candidate { let angle: Double; let range: Double; let loss: Double; let residuals: [Double] }
        func candidate(angle: Double, range: Double) -> Candidate {
            let radians = angle * .pi / 180
            let vx = ballSpeedMPH * 0.44704 * cos(radians)
            let vz = ballSpeedMPH * 0.44704 * sin(radians)
            let dz = geometry.launchHeightMeters - geometry.radarHeightMeters
            var residuals: [Double] = []
            var loss = 0.0
            for p in values {
                let x = range + vx * p.timeOffsetSeconds
                let z = dz + vz * p.timeOffsetSeconds
                let radial = (vx*x + vz*z) / max(1e-12, hypot(x, z)) / 0.44704
                let e = p.radialSpeedMPH - radial
                let ae = abs(e); let huber = ae <= 0.75 ? 0.5*e*e : 0.75*(ae - 0.375)
                loss += p.weight * huber; residuals.append(e)
            }
            return Candidate(angle: angle, range: range, loss: loss, residuals: residuals)
        }
        func better(_ a: Candidate, than b: Candidate?) -> Bool {
            guard let b else { return true }
            if abs(a.loss - b.loss) > 1e-12 { return a.loss < b.loss }
            let ad = abs(a.range - geometry.nominalRangeMeters), bd = abs(b.range - geometry.nominalRangeMeters)
            if abs(ad-bd) > 1e-12 { return ad < bd }
            return a.angle < b.angle
        }
        var best: Candidate?
        var angle = 0.0
        while angle <= 45.0001 {
            var range = geometry.minimumRangeMeters
            while range <= geometry.maximumRangeMeters + 1e-9 {
                let c = candidate(angle: angle, range: range); if better(c, than: best) { best = c }; range += 0.02
            }
            let upper = candidate(angle: angle, range: geometry.maximumRangeMeters)
            if better(upper, than: best) { best = upper }
            angle += 0.1
        }
        guard let coarse = best else { return .rejected(.weakFit) }
        best = nil
        let amin = max(0, coarse.angle - 0.1), amax = min(45, coarse.angle + 0.1)
        let rmin = max(geometry.minimumRangeMeters, coarse.range - 0.02), rmax = min(geometry.maximumRangeMeters, coarse.range + 0.02)
        angle = amin
        while angle <= amax + 1e-9 {
            var range = rmin
            while range <= rmax + 1e-9 { let c=candidate(angle: angle, range: range); if better(c, than: best) { best=c }; range += 0.002 }
            let upper = candidate(angle: angle, range: rmax)
            if better(upper, than: best) { best = upper }
            angle += 0.01
        }
        guard let fit = best else { return .rejected(.weakFit) }
        let weightSum = values.reduce(0) { $0 + $1.weight }
        let rmse = sqrt(fit.residuals.enumerated().reduce(0) { $0 + values[$1.offset].weight * $1.element * $1.element } / weightSum)
        guard rmse.isFinite && rmse < 8 else { return .rejected(.weakFit) }
        let maxResidual = fit.residuals.map(abs).max() ?? .infinity
        let span = values.last!.timeOffsetSeconds - values.first!.timeOffsetSeconds
        var confidence = min(1, Double(values.count) / 8) * min(1, span / 0.028) * max(0, 1 - rmse / 3)
        if fit.range <= geometry.minimumRangeMeters + 0.002 || fit.range >= geometry.maximumRangeMeters - 0.002 { confidence *= 0.65 }
        confidence = min(0.75, max(0, confidence))
        let diagnostics = VerticalLaunchDiagnostics(fittedRangeMeters: fit.range, weightedRMSEMilesPerHour: rmse, maximumResidualMilesPerHour: maxResidual, usedPointCount: values.count, timeSpanSeconds: span)
        return .accepted(VerticalLaunchEstimate(degrees: fit.angle, confidence: confidence, source: .opsRadialSpeedGeometry, modelVersion: "ops-radial-geometry-v1", geometryRevision: geometry.geometryRevision, diagnostics: diagnostics))
    }
}
