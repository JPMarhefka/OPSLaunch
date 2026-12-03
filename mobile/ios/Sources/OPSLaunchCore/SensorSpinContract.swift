// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// The wire contract for the current firmware's I/Q spin result. Firmware
/// uses `estimated` because the result is inferred from the I/Q signal; it is
/// still a sensor-derived value when its validity and confidence qualify.
public struct QualifiedSensorSpin: Equatable, Sendable {
    public let rpm: Double
    public let confidence: Double
    public let kind: String

    public init(rpm: Double, confidence: Double, kind: String) {
        self.rpm = rpm
        self.confidence = confidence
        self.kind = kind
    }
}

public enum SensorSpinContract {
    /// Confidence is encoded as an IEEE-754 Float by the C wire contract.
    /// Keep the threshold in that same domain so an exact wire 0.7 is not
    /// rejected after widening to Double.
    public static let minimumConfidence: Float = 0.7

    /// Re-encode downstream values into the C Float wire domain before the
    /// comparison. The trajectory APIs carry confidence as Double, but the
    /// firmware boundary is Float; comparing in the wire domain keeps an
    /// exact wire 0.7 accepted and rejects its immediate predecessor.
    public static func qualifiesConfidence(_ confidence: Double) -> Bool {
        guard confidence.isFinite else { return false }
        let wireConfidence = Float(confidence)
        return wireConfidence.isFinite && wireConfidence >= minimumConfidence
    }

    public static func qualify(_ metric: MetricValue?) -> QualifiedSensorSpin? {
        guard let metric,
              metric.present,
              metric.unit == "rpm",
              metric.source == "ops243_iq",
              metric.kind.lowercased() == "estimated" ||
                  metric.kind.lowercased() == "measured",
              metric.validity == .valid || metric.validity == .estimated,
              let rpm = metric.value, rpm.isFinite, rpm > 0,
              let confidence = metric.confidence,
              qualifiesConfidence(Double(confidence)) else {
            return nil
        }
        return QualifiedSensorSpin(rpm: rpm, confidence: Double(confidence),
                                   kind: metric.kind.lowercased())
    }
}
