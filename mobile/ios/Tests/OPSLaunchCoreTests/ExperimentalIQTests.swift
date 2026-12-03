import Foundation
import XCTest
@testable import OPSLaunchCore

private struct GoldenIQValidity: Decodable {
    let clipping: String
}

private struct GoldenIQInput: Decodable {
    let i_samples: [UInt16]
    let q_samples: [UInt16]
    let sample_time: Double
    let trigger_time: Double
    let validity: GoldenIQValidity
}

final class ExperimentalIQTests: XCTestCase {
    private func tone(speedMPH: Double, samples: Int = 4096, outbound: Bool = true) -> ExperimentalIQCapture {
        let frequency = speedMPH / (0.01243 / 2 * 2.23694)
        let sign = outbound ? 1.0 : -1.0
        let i = (0..<samples).map { index in
            2048.0 + 700.0 * cos(2 * .pi * frequency * Double(index) / 30_000)
        }
        let q = (0..<samples).map { index in
            2048.0 + sign * 700.0 * sin(2 * .pi * frequency * Double(index) / 30_000)
        }
        return ExperimentalIQCapture(iSamples: i, qSamples: q, sampleRateHz: 30_000,
                                    sequence: 7, completedAtUS: 99)
    }

    private func oprcHeader(configuredRate: UInt32, flags: UInt16 = 0) -> Data {
        var bytes = Data(repeating: 0, count: 128)
        bytes.replaceSubrange(0..<4, with: Data("OPRC".utf8))
        func put16(_ value: UInt16, _ offset: Int) {
            bytes[offset] = UInt8(value & 0xff); bytes[offset + 1] = UInt8(value >> 8)
        }
        func put32(_ value: UInt32, _ offset: Int) {
            put16(UInt16(value & 0xffff), offset); put16(UInt16(value >> 16), offset + 2)
        }
        func put64(_ value: UInt64, _ offset: Int) {
            put32(UInt32(value & 0xffff_ffff), offset); put32(UInt32(value >> 32), offset + 4)
        }
        put16(1, 4); put16(128, 6); put32(128, 8)
        put32(11, 12); put64(22, 16); put32(configuredRate, 28)
        put16(0, 32); put16(0, 34); put16(0, 36); put16(flags, 38)
        bytes[125] = 1
        return bytes
    }

    private func goldenInput(_ number: Int) throws -> GoldenIQInput {
        // Keep this regression tied to the checked-in product fixtures rather
        // than to the external oracle/evidence directory. Five path components
        // above this test file is the product root in both Xcode and SwiftPM.
        var productRoot = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { productRoot.deleteLastPathComponent() }
        let url = productRoot
            .appendingPathComponent("testdata/golden/shot-\(String(format: "%02d", number))/input.json")
        return try JSONDecoder().decode(GoldenIQInput.self, from: Data(contentsOf: url))
    }

    private func assertClose(_ actual: Double?, _ expected: Double?, accuracy: Double = 1e-6,
                             file: StaticString = #filePath, line: UInt = #line) {
        switch (actual, expected) {
        case (nil, nil): break
        case let (.some(actual), .some(expected)):
            XCTAssertEqual(actual, expected, accuracy: accuracy, file: file, line: line)
        default:
            XCTFail("expected \(String(describing: expected)), got \(String(describing: actual))",
                    file: file, line: line)
        }
    }

    func testPositiveIQToneIsOutboundAndRetainsAllVariants() throws {
        let result = ExperimentalIQProcessor.analyze(tone(speedMPH: 80))
        XCTAssertEqual(result.variants.map(\.id), ExperimentalIQVariantID.allCases)
        let native = try XCTUnwrap(result.variant(.native))
        XCTAssertEqual(native.decision, .accepted)
        XCTAssertEqual(native.nativeBallMPH ?? 0, 80, accuracy: 0.2)
        XCTAssertEqual(native.acceptedBallMPH ?? 0, native.nativeBallMPH ?? 0, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(result.variant(.support3)).decision, .accepted)
        XCTAssertEqual(try XCTUnwrap(result.variant(.qualityGuard)).decision, .accepted)
        XCTAssertEqual(try XCTUnwrap(result.variant(.multiresGuard)).decision, .accepted)
    }

    func testNegativeIQToneDoesNotBecomeAnOutboundBall() {
        let result = ExperimentalIQProcessor.analyze(tone(speedMPH: 80, outbound: false))
        XCTAssertEqual(result.variant(.native)?.decision, .unavailable)
        XCTAssertTrue(result.variant(.native)?.reasons.contains("native_ball_unavailable") == true)
        XCTAssertNil(result.variant(.support3)?.acceptedBallMPH)
    }

    func testQualityGuardRejectsOnlySourceSevereClippingAndKeepsNativeEvidence() throws {
        let capture = tone(speedMPH: 80)
        let context = ExperimentalIQAnalysisContext(source: .init(clipping: .severe))
        let result = ExperimentalIQProcessor.analyze(capture, context: context)
        XCTAssertEqual(result.variant(.native)?.decision, .accepted)
        XCTAssertEqual(result.variant(.support3)?.decision, .accepted)
        XCTAssertEqual(result.variant(.qualityGuard)?.decision, .rejected)
        XCTAssertEqual(result.variant(.multiresGuard)?.decision, .rejected)
        XCTAssertTrue(try XCTUnwrap(result.variant(.qualityGuard)).reasons.contains("source_severely_clipped"))
        XCTAssertEqual(result.variant(.qualityGuard)?.nativeBallMPH,
                       result.variant(.native)?.nativeBallMPH)
        XCTAssertNil(result.variant(.qualityGuard)?.acceptedBallMPH)
    }

    func testSupportRequiresThreeDistinctStandardWindowsWithGapAndSpan() {
        let capture = tone(speedMPH: 80, samples: 256)
        let result = ExperimentalIQProcessor.analyze(capture)
        XCTAssertEqual(result.variant(.native)?.decision, .accepted)
        XCTAssertEqual(result.variant(.support3)?.decision, .rejected)
        XCTAssertTrue(result.variant(.support3)?.reasons.contains("insufficient_independent_ball_support") == true)
    }

    func testNearNyquistQualityRejectsUsingConfiguredNominalRate() {
        let capture = tone(speedMPH: 190)
        let result = ExperimentalIQProcessor.analyze(capture)
        XCTAssertEqual(result.variant(.qualityGuard)?.decision, .rejected)
        XCTAssertTrue(result.variant(.qualityGuard)?.reasons.contains("near_nyquist_unresolved") == true)
        XCTAssertEqual(result.nominalSampleRateProvenance, .configuredUnverified)
    }

    func testTiesToEvenRoundingMatchesPinnedReference() {
        XCTAssertEqual(ExperimentalIQRounding.roundToEven(2.5), 2)
        XCTAssertEqual(ExperimentalIQRounding.roundToEven(3.5), 4)
        XCTAssertEqual(ExperimentalIQRounding.roundToEven(-2.5), -2)
        XCTAssertEqual(ExperimentalIQRounding.roundToEven(-3.5), -4)
    }

    func testRawDecoderPreservesConfiguredSampleRateAndLegacyTimingAbsence() throws {
        let data = oprcHeader(configuredRate: 28_000, flags: 8 | 16 | 32)
        let decoded = try ExperimentalIQRawDecoder.decode(data, expectedCRC: RawCaptureCodec.crc32(data))
        XCTAssertEqual(decoded.capture.sampleRateHz, 28_000)
        XCTAssertEqual(decoded.context.acquisition.nominalSampleRateHz, 28_000)
        XCTAssertEqual(decoded.context.acquisition.sampleRateProvenance, .configuredUnverified)
        XCTAssertNil(decoded.capture.sampleTimeSeconds)
        XCTAssertNil(decoded.capture.triggerTimeSeconds)
        XCTAssertTrue(decoded.context.source.iValid)
        XCTAssertTrue(decoded.context.source.qValid)
        XCTAssertTrue(decoded.context.source.complete)
    }

    func testRawDecoderPreservesKnownClippingWithoutInventingSeverity() throws {
        let clean = try ExperimentalIQRawDecoder.decode(
            oprcHeader(configuredRate: 30_000, flags: 8 | 16 | 32 | 64),
            expectedCRC: RawCaptureCodec.crc32(oprcHeader(configuredRate: 30_000, flags: 8 | 16 | 32 | 64)))
        XCTAssertEqual(clean.context.source.clipping, .clean)
        let clippedData = oprcHeader(configuredRate: 30_000, flags: 8 | 16 | 32 | 64 | 128)
        let clipped = try ExperimentalIQRawDecoder.decode(clippedData,
                                                          expectedCRC: RawCaptureCodec.crc32(clippedData))
        XCTAssertEqual(clipped.context.source.clipping, .clippedUnknownSeverity)
        XCTAssertNotEqual(clipped.context.source.clipping, .partial)
        XCTAssertNotEqual(clipped.context.source.clipping, .severe)

        let quality = ExperimentalIQProcessor.analyze(
            tone(speedMPH: 80),
            context: ExperimentalIQAnalysisContext(source: .init(clipping: .clippedUnknownSeverity)))
        XCTAssertEqual(quality.variant(.qualityGuard)?.decision, .accepted)
        XCTAssertTrue(quality.variant(.qualityGuard)?.reasons.contains("source_clipped_severity_unknown") == true)
    }

    func testQualityGuardRejectsSourceValidityFaultsButNativeEvidenceRemains() throws {
        let result = ExperimentalIQProcessor.analyze(
            tone(speedMPH: 80),
            context: ExperimentalIQAnalysisContext(source: .init(complete: false,
                                                                  finite: false,
                                                                  iValid: false,
                                                                  qValid: true)))
        let native = try XCTUnwrap(result.variant(.native))
        XCTAssertEqual(native.decision, .accepted)
        let quality = try XCTUnwrap(result.variant(.qualityGuard))
        XCTAssertEqual(quality.decision, .rejected)
        XCTAssertTrue(quality.reasons.contains("source_incomplete"))
        XCTAssertTrue(quality.reasons.contains("source_nonfinite"))
        XCTAssertTrue(quality.reasons.contains("source_i_invalid"))
        XCTAssertNil(quality.acceptedBallMPH)
    }

    func testCoordinatorMatchedJobOwnsVerifiedBytes() throws {
        let input = ExperimentalIQShotInput(shotID: UUID(), deviceID: "dev",
                                            connectionID: "connection-a", generation: 1,
                                            sequence: 4, completedAtUS: 8,
                                            club: nil, profile: .legacy, settings: .default)
        let identity = ExperimentalIQCaptureIdentity(deviceID: "dev", connectionID: "connection-a",
                                                      generation: 1, token: 9, sequence: 4,
                                                      completedAtUS: 8, crc32: 77)
        let bytes = Data([1, 2, 3, 4])
        var coordinator = ExperimentalIQCoordinator()
        XCTAssertEqual(coordinator.registerCapture(identity, data: bytes).0, .pendingShot)
        let job = try XCTUnwrap(coordinator.registerShot(input).1)
        XCTAssertEqual(job.data, bytes)
    }

    func testShotRecordLegacyDecodeLeavesFrozenExperimentalSettingsAbsent() throws {
        let record = ShotRecord(deviceID: "dev", deviceSequence: 1,
                                measurements: ShotMeasurements(metrics: [:]))
        let encoded = try JSONEncoder().encode(record)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "experimentalIQSettingsSnapshot")
        object.removeValue(forKey: "experimentalIQAnalysis")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ShotRecord.self, from: legacy)
        XCTAssertNil(decoded.experimentalIQSettingsSnapshot)
        let frozen = ExperimentalIQSettings(enabled: true, selectedVariant: .qualityGuard)
        let current = ShotRecord(deviceID: "dev", deviceSequence: 2,
                                 measurements: ShotMeasurements(metrics: [:]),
                                 experimentalIQSettingsSnapshot: frozen)
        let restored = try JSONDecoder().decode(ShotRecord.self, from: JSONEncoder().encode(current))
        XCTAssertEqual(restored.experimentalIQSettingsSnapshot, frozen)
    }

    func testExperimentalAnalysisLegacyDecodeDefaultsSharedClubTimeline() throws {
        let analysis = ExperimentalIQProcessor.analyze(tone(speedMPH: 80))
        let encoded = try JSONEncoder().encode(analysis)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "clubTimeline")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(ExperimentalIQAnalysis.self, from: legacy)
        XCTAssertTrue(decoded.clubTimeline.isEmpty)
        XCTAssertEqual(decoded.variants.map(\.id), analysis.variants.map(\.id))
    }

    func testExperimentalFlightUsesClubPriorAndComputesGroundTotal() throws {
        let club = ClubProfile(displayName: "7-Iron", category: .iron, number: 7)
        let capture = tone(speedMPH: 80)
        let analysis = ExperimentalIQProcessor.analyze(capture)
        let flight = try XCTUnwrap(ExperimentalIQFlight.calculate(analysis: analysis,
                                                                    variant: .support3,
                                                                    club: club,
                                                                    environment: .standard,
                                                                    calculatedAt: Date(timeIntervalSince1970: 99)))
        XCTAssertEqual(flight.sourceSpeedMPH, try XCTUnwrap(analysis.variant(.support3)).acceptedBallMPH)
        XCTAssertEqual(flight.spinSource, "club_prior")
        XCTAssertNotNil(flight.trajectory.totalYards)
        XCTAssertTrue(flight.trajectory.carryYards.isFinite)
        XCTAssertTrue(flight.trajectory.totalYards!.isFinite)
    }

    func testCheckedInGoldenIQFixturesMatchFrozenBallClubAndVariantSupport() throws {
        struct Expected {
            let ball: Double
            let club: Double?
            let support: [Int]
            let multires: [Int]
            let qualityReasons: [String]
            let qualityDecision: ExperimentalIQDecision
        }
        let expected: [Expected] = [
            .init(ball: 78.71115207495119, club: nil, support: [0, 1, 2, 3, 4], multires: [0, 1],
                  qualityReasons: [], qualityDecision: .accepted),
            .init(ball: 23.62352817773438, club: nil, support: [3, 4, 5, 6, 7], multires: [],
                  qualityReasons: ["source_severely_clipped", "severely_clipped"], qualityDecision: .rejected),
            .init(ball: 91.94847389868166, club: 69.54685235083008,
                  support: [10, 11, 12, 13, 14, 16, 17, 18, 19],
                  multires: [5, 6, 7, 8, 9],
                  qualityReasons: ["partial_clipping_warning"], qualityDecision: .accepted),
            .init(ball: 95.91967044580079, club: 70.56510787573242,
                  support: Array(7...16), multires: Array(3...7),
                  qualityReasons: ["partial_clipping_warning"], qualityDecision: .accepted),
            .init(ball: 97.85435594311525, club: 72.60161892553712,
                  support: Array(9...18), multires: Array(5...8),
                  qualityReasons: ["partial_clipping_warning"], qualityDecision: .accepted),
            .init(ball: 93.47585718603517, club: 71.88884005810549,
                  support: Array(8...17), multires: Array(4...8),
                  qualityReasons: ["partial_clipping_warning"], qualityDecision: .accepted),
        ]
        let club = ClubProfile(displayName: "7-Iron", category: .iron, number: 7)
        for number in 1...6 {
            let input = try goldenInput(number)
            let clipping: ExperimentalIQClippingState
            switch input.validity.clipping {
            case "clean": clipping = .clean
            case "partially_clipped": clipping = .partial
            case "severely_clipped": clipping = .severe
            default: clipping = .unknown
            }
            let capture = ExperimentalIQCapture(
                iSamples: input.i_samples.map(Double.init), qSamples: input.q_samples.map(Double.init),
                sampleRateHz: 30_000, sampleTimeSeconds: input.sample_time,
                triggerTimeSeconds: input.trigger_time, sequence: UInt32(number))
            let context = ExperimentalIQAnalysisContext(
                acquisition: .init(nominalSampleRateHz: 30_000,
                                   sampleRateProvenance: .configuredUnverified),
                source: .init(clipping: clipping, clippingProvenance: "golden_fixture_annotation"),
                club: club)
            let analysis = ExperimentalIQProcessor.analyze(capture, context: context)
            let row = expected[number - 1]
            for id in ExperimentalIQVariantID.allCases {
                let variant = try XCTUnwrap(analysis.variant(id), "golden shot \(number) missing \(id.rawValue)")
                let expectedDecision: ExperimentalIQDecision = {
                    switch id {
                    case .native, .support3: return .accepted
                    case .qualityGuard: return row.qualityDecision
                    case .multiresGuard: return row.qualityDecision == .accepted ? .accepted : .rejected
                    }
                }()
                XCTAssertEqual(variant.decision, expectedDecision,
                               "golden shot \(number) \(id.rawValue) decision")
                assertClose(variant.nativeBallMPH, row.ball)
                assertClose(variant.nativeClubMPH, row.club)
                let accepted = expectedDecision == .accepted ? row.ball : nil
                let acceptedClub = expectedDecision == .accepted ? row.club : nil
                assertClose(variant.acceptedBallMPH, accepted)
                assertClose(variant.acceptedClubMPH, acceptedClub)
                if id != .native {
                    XCTAssertEqual(variant.support?.retainedRun, row.support,
                                   "golden shot \(number) \(id.rawValue) support run")
                }
            }
            XCTAssertEqual(analysis.variant(.support3)?.reasons, ["independent_ball_support"],
                           "golden shot \(number)")
            XCTAssertEqual(analysis.variant(.qualityGuard)?.decision, row.qualityDecision,
                           "golden shot \(number) quality decision")
            XCTAssertEqual(analysis.variant(.qualityGuard)?.reasons, row.qualityReasons,
                           "golden shot \(number) quality reasons")
            let multires = try XCTUnwrap(analysis.variant(.multiresGuard))
            XCTAssertEqual(multires.reasons,
                           row.qualityDecision == .accepted ? ["n256_consecutive_confirmation"] : row.qualityReasons,
                           "golden shot \(number) multires reasons")
            XCTAssertEqual(multires.multiResolutionWindowIndices, row.multires,
                           "golden shot \(number) multires evidence")
        }
    }

    func testCoordinatorSupportsBothArrivalOrdersAndRejectsDuplicateOrWrongConnection() {
        let shotID = UUID()
        let input = ExperimentalIQShotInput(shotID: shotID, deviceID: "dev",
                                            connectionID: "connection-a", generation: 1,
                                            sequence: 4, completedAtUS: 8,
                                            captureCRC32: 77, club: nil,
                                            profile: .legacy, settings: .default)
        let raw = RawCaptureIdentity(deviceID: "dev", connectionID: "connection-a",
                                     token: 9, sequence: 4, completedAtUS: 8)
        let identity = ExperimentalIQCaptureIdentity(raw: raw, generation: 1, crc32: 77)
        var coordinator = ExperimentalIQCoordinator()
        XCTAssertEqual(coordinator.registerCapture(identity, data: Data([1])).0, .pendingShot)
        let matched = coordinator.registerShot(input)
        XCTAssertEqual(matched.0, .matched)
        XCTAssertEqual(coordinator.registerCapture(identity, data: Data([1])).0, .duplicate)
        XCTAssertTrue(coordinator.acceptCompletion(try! XCTUnwrap(matched.1)))
        XCTAssertFalse(coordinator.acceptCompletion(try! XCTUnwrap(matched.1)))
        let wrongConnection = ExperimentalIQCaptureIdentity(
            raw: RawCaptureIdentity(deviceID: "dev", connectionID: "connection-b",
                                    token: 9, sequence: 4, completedAtUS: 8),
            generation: 1, crc32: 77)
        XCTAssertEqual(coordinator.registerCapture(wrongConnection, data: Data([1])).0, .pendingShot)
    }

    func testCoordinatorShotFirstRawArrivalOwnsBytesAndCompletesOnce() throws {
        let input = ExperimentalIQShotInput(shotID: UUID(), deviceID: "dev",
                                            connectionID: "connection-a", generation: 1,
                                            sequence: 4, completedAtUS: 8,
                                            captureCRC32: 77, club: nil,
                                            profile: .legacy, settings: .default)
        let identity = ExperimentalIQCaptureIdentity(deviceID: "dev", connectionID: "connection-a",
                                                      generation: 1, token: 9, sequence: 4,
                                                      completedAtUS: 8, crc32: 77)
        let bytes = Data([5, 6, 7, 8])
        var coordinator = ExperimentalIQCoordinator()
        XCTAssertEqual(coordinator.registerShot(input).0, .pendingCapture)
        let matched = coordinator.registerCapture(identity, data: bytes)
        XCTAssertEqual(matched.0, .matched)
        let job = try XCTUnwrap(matched.1)
        XCTAssertEqual(job.data, bytes)
        XCTAssertTrue(coordinator.acceptCompletion(job))
        XCTAssertFalse(coordinator.acceptCompletion(job))
        XCTAssertEqual(coordinator.registerCapture(identity, data: bytes).0, .duplicate)
    }

    func testCoordinatorCorrectionRetainsBytesAndRejectsOldInFlightAndCompletedJobs() throws {
        let shotID = UUID()
        let oldInput = ExperimentalIQShotInput(shotID: shotID, deviceID: "dev",
                                               connectionID: "connection-a", generation: 1,
                                               sequence: 4, completedAtUS: 8,
                                               captureCRC32: 77, club: nil,
                                               profile: .legacy, settings: .default)
        let correctedInput = ExperimentalIQShotInput(shotID: shotID, deviceID: "dev",
                                                     connectionID: "connection-a", generation: 1,
                                                     sequence: 4, completedAtUS: 8,
                                                     captureCRC32: 77,
                                                     club: ClubProfile(displayName: "7-Iron", category: .iron, number: 7),
                                                     profile: .legacy, settings: .default)
        let identity = ExperimentalIQCaptureIdentity(deviceID: "dev", connectionID: "connection-a",
                                                      generation: 1, token: 9, sequence: 4,
                                                      completedAtUS: 8, crc32: 77)
        let retained = Data([9, 8, 7, 6])
        var coordinator = ExperimentalIQCoordinator()
        XCTAssertEqual(coordinator.registerShot(oldInput).0, .pendingCapture)
        let oldJob = try XCTUnwrap(coordinator.registerCapture(identity, data: retained).1)
        coordinator.invalidate(shotID: shotID)
        XCTAssertFalse(coordinator.acceptCompletion(oldJob), "in-flight old club must not attach")
        XCTAssertEqual(coordinator.registerShot(correctedInput).0, .pendingCapture)
        let correctedJob = try XCTUnwrap(coordinator.registerCapture(identity, data: retained).1)
        XCTAssertEqual(correctedJob.data, retained)
        XCTAssertTrue(coordinator.acceptCompletion(correctedJob))
        XCTAssertFalse(coordinator.acceptCompletion(correctedJob))

        coordinator.invalidate(shotID: shotID)
        XCTAssertEqual(coordinator.registerShot(oldInput).0, .pendingCapture)
        let replayedJob = try XCTUnwrap(coordinator.registerCapture(identity, data: retained).1)
        XCTAssertEqual(replayedJob.data, retained, "post-completion correction may reuse durable bytes")
        XCTAssertTrue(coordinator.acceptCompletion(replayedJob))
    }

    func testProductionAssociationPathUsesMatchedRawForExperimentalFlight() throws {
        let input = ExperimentalIQShotInput(
            shotID: UUID(), deviceID: "dev", connectionID: "connection-a", generation: 1,
            sequence: 4, completedAtUS: 8, captureCRC32: 77,
            club: ClubProfile(displayName: "7-Iron", category: .iron, number: 7),
            profile: .legacy,
            settings: ExperimentalIQSettings(enabled: true, selectedVariant: .support3))
        let identity = ExperimentalIQCaptureIdentity(deviceID: "dev", connectionID: "connection-a",
                                                      generation: 1, token: 9, sequence: 4,
                                                      completedAtUS: 8, crc32: 77)
        var coordinator = ExperimentalIQCoordinator()
        XCTAssertEqual(coordinator.registerShot(input).0, .pendingCapture)
        let job = try XCTUnwrap(coordinator.registerCapture(identity, data: Data([1, 2, 3])).1)
        let capture = tone(speedMPH: 80)
        let analysis = ExperimentalIQProcessor.analyze(
            capture,
            context: ExperimentalIQAnalysisContext(club: input.club))
        let clubAware = ExperimentalIQProcessor.applyingClub(input.club, to: analysis)
        let flight = try XCTUnwrap(ExperimentalIQFlight.calculate(
            analysis: clubAware, variant: input.settings.selectedVariant,
            club: try XCTUnwrap(input.club), environment: input.profile.environment,
            calculatedAt: Date(timeIntervalSince1970: 8)))
        XCTAssertTrue(job.data.isEmpty == false)
        XCTAssertEqual(flight.spinSource, "club_prior")
        XCTAssertTrue(flight.trajectory.carryYards.isFinite)
        XCTAssertTrue(flight.trajectory.totalYards?.isFinite == true)
        XCTAssertTrue(coordinator.acceptCompletion(job))
        XCTAssertFalse(coordinator.acceptCompletion(job), "one shot must attach once")
    }

    func testCoordinatorGenerationAndRetentionBoundLateWork() {
        var coordinator = ExperimentalIQCoordinator()
        for sequence in 0..<(ExperimentalIQCoordinator.maximumRetainedShots + 5) {
            let input = ExperimentalIQShotInput(shotID: UUID(), deviceID: "dev",
                                                connectionID: "connection-a", generation: 1,
                                                sequence: UInt32(sequence), completedAtUS: UInt64(sequence),
                                                club: nil, profile: .legacy, settings: .default)
            XCTAssertNotEqual(coordinator.registerShot(input).0, .stale)
        }
        coordinator.reconnect()
        let late = ExperimentalIQShotInput(shotID: UUID(), deviceID: "dev",
                                           connectionID: "connection-a", generation: 1,
                                           sequence: 99, completedAtUS: 99,
                                           club: nil, profile: .legacy, settings: .default)
        XCTAssertEqual(coordinator.registerShot(late).0, .stale)
    }
}
