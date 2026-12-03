// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public struct ShotResultEvidencePoint: Codable, Equatable, Sendable {
    public let timeOffsetUS: UInt32
    public let radialSpeedMPH: Float
    public let normalizedWeight: Float
    public let recordIndex: UInt16
    public let peakIndex: UInt8

    public init(timeOffsetUS: UInt32, radialSpeedMPH: Float,
                normalizedWeight: Float, recordIndex: UInt16,
                peakIndex: UInt8) {
        self.timeOffsetUS = timeOffsetUS
        self.radialSpeedMPH = radialSpeedMPH
        self.normalizedWeight = normalizedWeight
        self.recordIndex = recordIndex
        self.peakIndex = peakIndex
    }
}

public enum ShotResultEvidenceIssue: String, Codable, Equatable, Error, Sendable {
    case missing
    case unsupportedVersion
    case invalidLength
    case invalidHeader
    case invalidReservedBits
    case invalidValue
    case duplicateTimestamp
    case unsortedTimestamp
}

public struct ShotResultEvidence: Codable, Equatable, Sendable {
    public static let version: UInt8 = 1
    public static let policyVersion: UInt8 = 1
    public let versionValue: UInt8
    public let associationPolicy: UInt8
    public let clippingFlags: UInt8
    public let impactOffsetUS: UInt32
    public let selectedRecordIndex: UInt16
    public let selectedPeakIndex: UInt8
    public let impactSource: UInt8
    public let impactReason: UInt8
    public let selectedSpeedMPH: Float
    public let points: [ShotResultEvidencePoint]

    public init(version: UInt8 = Self.version, associationPolicy: UInt8 = Self.policyVersion,
                clippingFlags: UInt8, impactOffsetUS: UInt32,
                selectedRecordIndex: UInt16, selectedPeakIndex: UInt8,
                impactSource: UInt8, impactReason: UInt8, selectedSpeedMPH: Float,
                points: [ShotResultEvidencePoint]) {
        self.versionValue = version
        self.associationPolicy = associationPolicy
        self.clippingFlags = clippingFlags
        self.impactOffsetUS = impactOffsetUS
        self.selectedRecordIndex = selectedRecordIndex
        self.selectedPeakIndex = selectedPeakIndex
        self.impactSource = impactSource
        self.impactReason = impactReason
        self.selectedSpeedMPH = selectedSpeedMPH
        self.points = points
    }
}

public enum ShotResultEvidenceDecoder {
    public static func decode(_ field: BLEField?) -> Result<ShotResultEvidence?, ShotResultEvidenceIssue> {
        guard let field else { return .success(nil) }
        guard field.wireType == .bytes else { return .failure(.invalidLength) }
        let bytes = field.value
        guard bytes.count >= 20, bytes.count <= 148,
              (bytes.count - 20) % 16 == 0 else { return .failure(.invalidLength) }
        let version = bytes[0]
        guard version == ShotResultEvidence.version else { return .failure(.unsupportedVersion) }
        let count = Int(bytes[1])
        guard (6...8).contains(count), bytes.count == 20 + count * 16,
              bytes[2] == ShotResultEvidence.policyVersion else { return .failure(.invalidHeader) }
        guard bytes[3] & 0xfc == 0,
              bytes[3] & 0x03 != 0x03,
              bytes[13] == 0, bytes[14] == 0, bytes[15] == 0 else {
            return .failure(.invalidReservedBits)
        }
        guard bytes[11] == 1, bytes[12] == 8,
              BLECodec.readLE16(bytes, 8) < 320, bytes[10] < 5 else {
            return .failure(.invalidHeader)
        }
        let selectedSpeed = Float(bitPattern: BLECodec.readLE32(bytes, 16))
        guard selectedSpeed.isFinite, selectedSpeed > 0 else { return .failure(.invalidValue) }
        var points: [ShotResultEvidencePoint] = []
        points.reserveCapacity(count)
        var previousTime: UInt32 = 0
        var previousRecord: UInt16 = 0
        var anchorFound = false
        let selectedRecord = BLECodec.readLE16(bytes, 8)
        let selectedPeak = bytes[10]
        for index in 0..<count {
            let offset = 20 + index * 16
            let time = BLECodec.readLE32(bytes, offset)
            if index > 0, time == previousTime { return .failure(.duplicateTimestamp) }
            if index > 0, time < previousTime { return .failure(.unsortedTimestamp) }
            let speed = Float(bitPattern: BLECodec.readLE32(bytes, offset + 4))
            let weight = Float(bitPattern: BLECodec.readLE32(bytes, offset + 8))
            let recordIndex = BLECodec.readLE16(bytes, offset + 12)
            let peakIndex = bytes[offset + 14]
            guard time > 0, time <= 150_000,
                  speed.isFinite, speed > 0, speed <= 150,
                  speed >= selectedSpeed * 0.70, speed <= selectedSpeed * 1.02,
                  weight.isFinite, weight > 0, weight <= 1,
                  recordIndex < 320, peakIndex < 5,
                  bytes[offset + 15] == 0 else { return .failure(.invalidValue) }
            if index > 0, recordIndex <= previousRecord {
                return .failure(.unsortedTimestamp)
            }
            if recordIndex == selectedRecord && peakIndex == selectedPeak &&
                    abs(speed - selectedSpeed) <= 0.05 {
                anchorFound = true
            }
            points.append(ShotResultEvidencePoint(
                timeOffsetUS: time, radialSpeedMPH: speed,
                normalizedWeight: weight,
                recordIndex: recordIndex, peakIndex: peakIndex))
            previousTime = time
            previousRecord = recordIndex
        }
        guard anchorFound else { return .failure(.invalidHeader) }
        return .success(ShotResultEvidence(
            clippingFlags: bytes[3], impactOffsetUS: BLECodec.readLE32(bytes, 4),
            selectedRecordIndex: BLECodec.readLE16(bytes, 8), selectedPeakIndex: bytes[10],
            impactSource: bytes[11], impactReason: bytes[12],
            selectedSpeedMPH: selectedSpeed, points: points))
    }
}
