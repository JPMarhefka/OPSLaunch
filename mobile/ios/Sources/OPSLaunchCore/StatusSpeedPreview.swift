// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Optional Status tag 6. It is independent from ShotCard and is never
/// accepted history or a persistence event.
public struct StatusSpeedPreview: Codable, Equatable, Sendable {
    public static let tag: UInt8 = 6
    public static let version: UInt8 = 1
    public static let wireSize = 40
    public static let ballFlag: UInt8 = 1 << 0
    public static let clubFlag: UInt8 = 1 << 1
    public static let smashFlag: UInt8 = 1 << 2

    public let sequence: UInt32
    public let captureUptimeUS: UInt64
    public let presentFlags: UInt8
    public let source: UInt8
    public let ballSpeedMPH: Double
    public let clubSpeedMPH: Double?
    public let smashFactor: Double?
    /// Monotonic phone receipt time, retained only for bounded diagnostics.
    public let receivedAtUS: UInt64?

    public init(sequence: UInt32, captureUptimeUS: UInt64, presentFlags: UInt8,
                source: UInt8, ballSpeedMPH: Double, clubSpeedMPH: Double? = nil,
                smashFactor: Double? = nil, receivedAtUS: UInt64? = nil) {
        self.sequence = sequence; self.captureUptimeUS = captureUptimeUS
        self.presentFlags = presentFlags; self.source = source
        self.ballSpeedMPH = ballSpeedMPH; self.clubSpeedMPH = clubSpeedMPH
        self.smashFactor = smashFactor; self.receivedAtUS = receivedAtUS
    }

    public func withReceipt(at uptimeUS: UInt64) -> Self {
        Self(sequence: sequence, captureUptimeUS: captureUptimeUS,
             presentFlags: presentFlags, source: source,
             ballSpeedMPH: ballSpeedMPH, clubSpeedMPH: clubSpeedMPH,
             smashFactor: smashFactor, receivedAtUS: uptimeUS)
    }

    public var hasClubSpeed: Bool { presentFlags & Self.clubFlag != 0 }
    public var hasSmashFactor: Bool { presentFlags & Self.smashFlag != 0 }

    private enum CodingKeys: String, CodingKey {
        case sequence, captureUptimeUS = "capture_uptime_us"
        case presentFlags = "present_flags", source
        case ballSpeedMPH = "ball_speed_mph", clubSpeedMPH = "club_speed_mph"
        case smashFactor = "smash_factor", receivedAtUS = "received_at_us"
    }
}

public enum StatusSpeedPreviewDecoder {
    public static func decode(_ field: BLEField?, expectedSequence: UInt32) -> StatusSpeedPreview? {
        guard let field, field.tag == StatusSpeedPreview.tag,
              field.wireType == .bytes, field.value.count == StatusSpeedPreview.wireSize else { return nil }
        let bytes = field.value
        guard bytes[0] == StatusSpeedPreview.version, bytes[3] == 0,
              BLECodec.readLE32(bytes, 4) == expectedSequence else { return nil }
        let flags = bytes[1], source = bytes[2]
        guard expectedSequence != 0, flags & 0xf8 == 0,
              flags & StatusSpeedPreview.ballFlag != 0,
              (1...2).contains(source) else { return nil }
        let ball = f64(bytes, 16), club = f64(bytes, 24), smash = f64(bytes, 32)
        guard ball.isFinite, ball > 0, ball <= 300 else { return nil }
        let clubValue: Double?
        if flags & StatusSpeedPreview.clubFlag != 0 {
            guard club.isFinite, club > 0, club <= 300 else { return nil }
            clubValue = club
        } else { clubValue = nil }
        let smashValue: Double?
        if flags & StatusSpeedPreview.smashFlag != 0 {
            guard clubValue != nil, smash.isFinite, smash > 0, smash <= 5 else { return nil }
            smashValue = smash
        } else { smashValue = nil }
        return StatusSpeedPreview(sequence: expectedSequence,
                                  captureUptimeUS: f64u(bytes, 8),
                                  presentFlags: flags, source: source,
                                  ballSpeedMPH: ball, clubSpeedMPH: clubValue,
                                  smashFactor: smashValue)
    }

    private static func f64u(_ data: Data, _ offset: Int) -> UInt64 {
        UInt64(BLECodec.readLE32(data, offset)) |
            UInt64(BLECodec.readLE32(data, offset + 4)) << 32
    }

    private static func f64(_ data: Data, _ offset: Int) -> Double {
        Double(bitPattern: f64u(data, offset))
    }
}

/// Pure reducer for live preview identity. READY is intentionally not a clear
/// boundary because final ShotResult can race rearm status on another channel.
public struct StatusSpeedPreviewReducer: Equatable, Sendable {
    public private(set) var current: StatusSpeedPreview?
    public private(set) var connectionGeneration: UInt32?
    public private(set) var lastCaptureUptimeUS: UInt64?
    public private(set) var finalizedSequence: UInt32?
    /// Sequence watermark from an actual Processing/Receiving status. READY
    /// is deliberately excluded because its sequence can already name the
    /// next rearm while the current final ShotResult is still in flight.
    public private(set) var activeCaptureSequence: UInt32?

    public init() {}

    public mutating func reset() {
        current = nil; connectionGeneration = nil
        lastCaptureUptimeUS = nil; finalizedSequence = nil
        activeCaptureSequence = nil
    }

    @discardableResult
    public mutating func beginConnection(generation: UInt32) -> Bool {
        if let connectionGeneration {
            guard connectionGeneration != generation else { return true }
            // Connection generations are monotonic. An old callback must not
            // roll the reducer back to an earlier epoch and revive stale data.
            guard generation > connectionGeneration else { return false }
        }
        current = nil; lastCaptureUptimeUS = nil; finalizedSequence = nil
        connectionGeneration = generation
        activeCaptureSequence = nil
        return true
    }

    public mutating func observeStatus(sequence: UInt32, state: ControllerState,
                                       generation: UInt32? = nil) {
        if let generation, !beginConnection(generation: generation) { return }
        switch state {
        case .receiving, .processing:
            guard sequence != 0 else { return }
            if activeCaptureSequence == nil || sequence > activeCaptureSequence! {
                activeCaptureSequence = sequence
                current = nil
            } else if current?.sequence != sequence {
                current = nil
            }
        case .failed:
            if let activeCaptureSequence, sequence != 0,
               sequence < activeCaptureSequence { return }
            current = nil
            if sequence != 0 {
                if activeCaptureSequence == nil || sequence > activeCaptureSequence! {
                    activeCaptureSequence = sequence
                }
                // A failed capture has no valid preview. Treat its sequence as
                // terminal so a delayed notification cannot recreate it.
                if finalizedSequence == nil || sequence > finalizedSequence! {
                    finalizedSequence = sequence
                }
            }
        default:
            break
        }
    }

    @discardableResult
    public mutating func observePreview(_ preview: StatusSpeedPreview,
                                        generation: UInt32) -> Bool {
        guard beginConnection(generation: generation) else { return false }
        if let activeCaptureSequence, preview.sequence < activeCaptureSequence { return false }
        if let finalizedSequence, preview.sequence <= finalizedSequence { return false }
        if let current, preview.sequence < current.sequence { return false }
        if let current, preview.sequence == current.sequence { return false }
        // A lower uptime is only meaningful after a trusted connection reset;
        // accepting it here would let a delayed old-epoch preview revive.
        if let lastCaptureUptimeUS, preview.captureUptimeUS < lastCaptureUptimeUS { return false }
        current = preview; lastCaptureUptimeUS = preview.captureUptimeUS
        if activeCaptureSequence == nil || preview.sequence > activeCaptureSequence! {
            activeCaptureSequence = preview.sequence
        }
        return true
    }

    public mutating func observeFinal(sequence: UInt32, generation: UInt32) {
        guard beginConnection(generation: generation), sequence != 0 else { return }
        if let current, current.sequence <= sequence { self.current = nil }
        if finalizedSequence == nil || sequence > finalizedSequence! { finalizedSequence = sequence }
        if activeCaptureSequence == nil || sequence > activeCaptureSequence! {
            activeCaptureSequence = sequence
        }
    }
}
