// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// A bounded, descriptive statistic for one inclusive unsigned-12-bit edge
/// band.  The bands intentionally overlap (0...8 is contained by 0...16),
/// so consumers must treat them as independently observed windows.
public struct RawCaptureObservationBand: Codable, Equatable, Sendable {
    public let lowerBound: Int
    public let upperBound: Int
    public let count: Int
    public let occupancy: Double
    public let longestRun: Int

    public init(lowerBound: Int, upperBound: Int, count: Int,
                occupancy: Double, longestRun: Int) {
        self.lowerBound = lowerBound
        self.upperBound = upperBound
        self.count = count
        self.occupancy = occupancy
        self.longestRun = longestRun
    }

    private enum CodingKeys: String, CodingKey {
        case lowerBound = "lower_bound"
        case upperBound = "upper_bound"
        case count, occupancy
        case longestRun = "longest_run"
    }
}

public struct RawCaptureIQObservations: Codable, Equatable, Sendable {
    public let available: Bool
    public let sourceValid: Bool
    public let sampleCount: Int
    public let minimum: Int?
    public let maximum: Int?
    public let exactZeroCount: Int
    public let exactFullScaleCount: Int
    public let outOfRangeCount: Int
    public let bands: [RawCaptureObservationBand]

    public init(available: Bool, sourceValid: Bool, sampleCount: Int,
                minimum: Int?, maximum: Int?, exactZeroCount: Int,
                exactFullScaleCount: Int, outOfRangeCount: Int,
                bands: [RawCaptureObservationBand]) {
        self.available = available
        self.sourceValid = sourceValid
        self.sampleCount = sampleCount
        self.minimum = minimum
        self.maximum = maximum
        self.exactZeroCount = exactZeroCount
        self.exactFullScaleCount = exactFullScaleCount
        self.outOfRangeCount = outOfRangeCount
        self.bands = bands
    }

    private enum CodingKeys: String, CodingKey {
        case available
        case sourceValid = "source_valid"
        case sampleCount = "sample_count"
        case minimum, maximum
        case exactZeroCount = "exact_zero_count"
        case exactFullScaleCount = "exact_full_scale_count"
        case outOfRangeCount = "out_of_range_count"
        case bands
    }
}

public struct RawCaptureSpeedNeighborhood: Codable, Equatable, Sendable {
    public let selectedRecord: Int
    public let selectedPeak: Int
    public let selectedSpeedMPH: Double
    public let toleranceMPH: Double
    public let candidateCount: Int
    public let distinctRecordCount: Int
    public let distinctTimestampCount: Int
    public let timeSpanUS: UInt32?
    public let selectedPeakMagnitude: Double?
    public let sameRecordStrongestMagnitude: Double?
    public let captureStrongestMagnitude: Double?

    public init(selectedRecord: Int, selectedPeak: Int,
                selectedSpeedMPH: Double, toleranceMPH: Double,
                candidateCount: Int, distinctRecordCount: Int,
                distinctTimestampCount: Int, timeSpanUS: UInt32?,
                selectedPeakMagnitude: Double?,
                sameRecordStrongestMagnitude: Double?,
                captureStrongestMagnitude: Double?) {
        self.selectedRecord = selectedRecord
        self.selectedPeak = selectedPeak
        self.selectedSpeedMPH = selectedSpeedMPH
        self.toleranceMPH = toleranceMPH
        self.candidateCount = candidateCount
        self.distinctRecordCount = distinctRecordCount
        self.distinctTimestampCount = distinctTimestampCount
        self.timeSpanUS = timeSpanUS
        self.selectedPeakMagnitude = selectedPeakMagnitude
        self.sameRecordStrongestMagnitude = sameRecordStrongestMagnitude
        self.captureStrongestMagnitude = captureStrongestMagnitude
    }

    private enum CodingKeys: String, CodingKey {
        case selectedRecord = "selected_record"
        case selectedPeak = "selected_peak"
        case selectedSpeedMPH = "selected_speed_mph"
        case toleranceMPH = "tolerance_mph"
        case candidateCount = "candidate_count"
        case distinctRecordCount = "distinct_record_count"
        case distinctTimestampCount = "distinct_timestamp_count"
        case timeSpanUS = "time_span_us"
        case selectedPeakMagnitude = "selected_peak_magnitude"
        case sameRecordStrongestMagnitude = "same_record_strongest_magnitude"
        case captureStrongestMagnitude = "capture_strongest_magnitude"
    }
}

/// Advisory-only observations computed from a verified canonical OPRC byte
/// stream.  These values describe what was exported; they are not a clipping
/// classifier and never mutate source flags, metrics, or metric reasons.
public struct RawCaptureObservations: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let semantics: String
    public let i: RawCaptureIQObservations
    public let q: RawCaptureIQObservations
    public let selectedBall: RawCaptureSpeedNeighborhood?

    public init(schemaVersion: Int = 1,
                semantics: String = "unsigned_12bit_interpretation_advisory",
                i: RawCaptureIQObservations, q: RawCaptureIQObservations,
                selectedBall: RawCaptureSpeedNeighborhood?) {
        self.schemaVersion = schemaVersion
        self.semantics = semantics
        self.i = i
        self.q = q
        self.selectedBall = selectedBall
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case semantics, i, q
        case selectedBall = "selected_ball"
    }

    /// The caller must have already authenticated the canonical bytes with
    /// `RawCaptureCodec.decode`.  Returning nil is only a defensive guard for
    /// malformed internal inputs and keeps export best-effort.
    public static func fromVerifiedData(_ data: Data,
                                        metadata: RawCaptureMetadata) -> RawCaptureObservations? {
        let bytes = [UInt8](data)
        let iCount = metadata.iCount
        let qCount = metadata.qCount
        guard iCount >= 0, iCount <= 4_096,
              qCount >= 0, qCount <= 4_096,
              metadata.szCount >= 0, metadata.szCount <= 320,
              bytes.count >= 128 + 2 * (iCount + qCount),
              bytes.count >= 128 + 2 * (iCount + qCount) + 48 * metadata.szCount
        else { return nil }

        func u16(_ index: Int) -> UInt16 {
            UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
        }
        func u32(_ index: Int) -> UInt32 {
            UInt32(u16(index)) | UInt32(u16(index + 2)) << 16
        }
        func f32(_ index: Int) -> Float {
            Float(bitPattern: u32(index))
        }
        func f64(_ index: Int) -> Double {
            let low = UInt64(u32(index))
            let high = UInt64(u32(index + 4))
            return Double(bitPattern: low | high << 32)
        }

        func iq(_ start: Int, count: Int, sourceValid: Bool) -> RawCaptureIQObservations {
            let bands = [(0, 8), (4_087, 4_095), (0, 16), (4_079, 4_095)]
            var values: [Int] = []
            values.reserveCapacity(count)
            for offset in 0..<count {
                values.append(Int(u16(start + offset * 2)))
            }
            let minimum = values.min()
            let maximum = values.max()
            let exactZero = values.reduce(into: 0) { $0 += $1 == 0 ? 1 : 0 }
            let exactFullScale = values.reduce(into: 0) { $0 += $1 == 4_095 ? 1 : 0 }
            let outOfRange = values.reduce(into: 0) {
                $0 += ($1 < 0 || $1 > 4_095) ? 1 : 0
            }
            let observations = bands.map { lower, upper in
                var bandCount = 0
                var run = 0
                var longest = 0
                for value in values {
                    if (lower...upper).contains(value) {
                        bandCount += 1
                        run += 1
                        longest = max(longest, run)
                    } else {
                        run = 0
                    }
                }
                return RawCaptureObservationBand(
                    lowerBound: lower, upperBound: upper, count: bandCount,
                    occupancy: count == 0 ? 0 : Double(bandCount) / Double(count),
                    longestRun: longest)
            }
            return RawCaptureIQObservations(
                available: count > 0, sourceValid: sourceValid,
                sampleCount: count, minimum: minimum, maximum: maximum,
                exactZeroCount: exactZero, exactFullScaleCount: exactFullScale,
                outOfRangeCount: outOfRange, bands: observations)
        }

        let flags = metadata.flags
        let iStart = 128
        let qStart = iStart + iCount * 2
        let recordStart = qStart + qCount * 2
        let iObservations = iq(iStart, count: iCount, sourceValid: flags & 8 != 0)
        let qObservations = iq(qStart, count: qCount, sourceValid: flags & 16 != 0)

        var selectedBall: RawCaptureSpeedNeighborhood?
        if flags & 256 != 0 {
            let selectedRecord = Int(u16(80))
            let selectedPeak = Int(bytes[82])
            let selectedSpeed = f64(88)
            if selectedRecord < metadata.szCount,
               selectedPeak >= 0,
               selectedSpeed.isFinite {
                let selectedBase = recordStart + selectedRecord * 48
                let selectedSpeedCount = Int(bytes[selectedBase + 4])
                /* A selected ball from an unsupported source unit is not a
                   comparable MPH neighborhood.  Keep the advisory export
                   explicit and unavailable rather than silently reporting a
                   neighborhood assembled from other records. */
                if bytes[selectedBase + 6] == 1,
                   selectedSpeedCount <= 5,
                   selectedPeak < selectedSpeedCount {
                    var candidates = 0
                    var records = Set<Int>()
                    var timestamps = Set<UInt32>()
                    var minTime: UInt32?
                    var maxTime: UInt32?
                    var selectedMagnitude: Double?
                    var sameRecordStrongest: Double?
                    var captureStrongest: Double?
                    for recordIndex in 0..<metadata.szCount {
                        let base = recordStart + recordIndex * 48
                        let time = u32(base)
                        let speedCount = Int(bytes[base + 4])
                        let magnitudeCount = Int(bytes[base + 5])
                        let unit = bytes[base + 6]
                        guard unit == 1, speedCount <= 5, magnitudeCount <= 5 else { continue }
                        for peak in 0..<speedCount {
                            let speed = f32(base + 8 + peak * 4)
                            guard speed.isFinite, speed < 0 else { continue }
                            let outbound = Double(-speed)
                            let magnitude: Double? = peak < magnitudeCount
                                ? Double(f32(base + 28 + peak * 4)) : nil
                            if let magnitude, magnitude.isFinite {
                                if recordIndex == selectedRecord {
                                    sameRecordStrongest = max(sameRecordStrongest ?? magnitude,
                                                              magnitude)
                                }
                                captureStrongest = max(captureStrongest ?? magnitude,
                                                       magnitude)
                            }
                            guard outbound.isFinite,
                                  abs(outbound - selectedSpeed) <= 2 else { continue }
                            candidates += 1
                            records.insert(recordIndex)
                            timestamps.insert(time)
                            minTime = min(minTime ?? time, time)
                            maxTime = max(maxTime ?? time, time)
                            if let magnitude, magnitude.isFinite,
                               recordIndex == selectedRecord && peak == selectedPeak {
                                selectedMagnitude = magnitude
                            }
                        }
                    }
                    let span: UInt32?
                    if let minTime, let maxTime { span = maxTime - minTime } else { span = nil }
                    selectedBall = RawCaptureSpeedNeighborhood(
                        selectedRecord: selectedRecord, selectedPeak: selectedPeak,
                        selectedSpeedMPH: selectedSpeed, toleranceMPH: 2,
                        candidateCount: candidates, distinctRecordCount: records.count,
                        distinctTimestampCount: timestamps.count, timeSpanUS: span,
                        selectedPeakMagnitude: selectedMagnitude,
                        sameRecordStrongestMagnitude: sameRecordStrongest,
                        captureStrongestMagnitude: captureStrongest)
                }
            }
        }
        return RawCaptureObservations(i: iObservations, q: qObservations,
                                      selectedBall: selectedBall)
    }
}
