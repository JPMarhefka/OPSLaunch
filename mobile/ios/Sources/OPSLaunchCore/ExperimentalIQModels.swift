// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

// Historical trajectory models predate Swift concurrency annotations. Their
// fields are immutable value types; this compatibility conformance lets the
// immutable experimental result cross the analysis queue without changing
// the legacy model's Codable shape.
extension TrajectoryAnalysis: @unchecked Sendable {}

/// The four pinned offline I/Q views.  The order is part of the diagnostic
/// contract so exports remain stable across app versions.
public enum ExperimentalIQVariantID: String, Codable, CaseIterable, Identifiable, Sendable {
    case native
    case support3
    case qualityGuard = "quality_guard"
    case multiresGuard = "multires_guard"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .native: return "Native"
        case .support3: return "Support 3"
        case .qualityGuard: return "Quality guard"
        case .multiresGuard: return "Multi-resolution guard"
        }
    }
}

public enum ExperimentalIQDecision: String, Codable, Equatable, Sendable {
    case accepted, rejected, unavailable
}

public enum ExperimentalIQSampleRateProvenance: String, Codable, Equatable, Sendable {
    case configuredUnverified
    case sensorReadback
    case unavailable
}

public enum ExperimentalIQClippingState: String, Codable, Equatable, Sendable {
    case unknown
    case clean
    /// OPRC reports that clipping occurred but does not provide a calibrated
    /// severity classifier. This is deliberately distinct from partial and
    /// severe annotations supplied by a validated source.
    case clippedUnknownSeverity = "clipped_unknown_severity"
    case partial
    case severe
}

public struct ExperimentalIQAcquisition: Codable, Equatable, Sendable {
    public let nominalSampleRateHz: Double
    public let sampleRateProvenance: ExperimentalIQSampleRateProvenance
    public let wavelengthMeters: Double
    public let wavelengthProvenance: String
    public let adcInterpretation: String

    public init(nominalSampleRateHz: Double = 30_000,
                sampleRateProvenance: ExperimentalIQSampleRateProvenance = .configuredUnverified,
                wavelengthMeters: Double = ExperimentalIQConstants.wavelengthMeters,
                wavelengthProvenance: String = "pinned_openflight_24_125ghz",
                adcInterpretation: String = "unsigned_12bit_assumption") {
        self.nominalSampleRateHz = nominalSampleRateHz
        self.sampleRateProvenance = sampleRateProvenance
        self.wavelengthMeters = wavelengthMeters
        self.wavelengthProvenance = wavelengthProvenance
        self.adcInterpretation = adcInterpretation
    }
}

public struct ExperimentalIQSourceContext: Codable, Equatable, Sendable {
    public let complete: Bool
    public let finite: Bool
    public let iValid: Bool
    public let qValid: Bool
    public let clipping: ExperimentalIQClippingState
    public let clippingProvenance: String
    public let rawCRC32: UInt32?
    public let sourceVersion: String

    public init(complete: Bool = true, finite: Bool = true,
                iValid: Bool = true, qValid: Bool = true,
                clipping: ExperimentalIQClippingState = .unknown,
                clippingProvenance: String = "source_provided_or_unknown",
                rawCRC32: UInt32? = nil,
                sourceVersion: String = ExperimentalIQConstants.sourceVersion) {
        self.complete = complete
        self.finite = finite
        self.iValid = iValid
        self.qValid = qValid
        self.clipping = clipping
        self.clippingProvenance = clippingProvenance
        self.rawCRC32 = rawCRC32
        self.sourceVersion = sourceVersion
    }

    private enum CodingKeys: String, CodingKey {
        case complete, finite, iValid, qValid, clipping, clippingProvenance,
             rawCRC32, sourceVersion
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        complete = try values.decodeIfPresent(Bool.self, forKey: .complete) ?? true
        finite = try values.decodeIfPresent(Bool.self, forKey: .finite) ?? true
        iValid = try values.decodeIfPresent(Bool.self, forKey: .iValid) ?? true
        qValid = try values.decodeIfPresent(Bool.self, forKey: .qValid) ?? true
        clipping = try values.decodeIfPresent(ExperimentalIQClippingState.self, forKey: .clipping) ?? .unknown
        clippingProvenance = try values.decodeIfPresent(String.self, forKey: .clippingProvenance) ?? "source_provided_or_unknown"
        rawCRC32 = try values.decodeIfPresent(UInt32.self, forKey: .rawCRC32)
        sourceVersion = try values.decodeIfPresent(String.self, forKey: .sourceVersion) ?? ExperimentalIQConstants.sourceVersion
    }
}

/// Decoded I/Q payload supplied to the pure processor.  Values are Double so
/// synthetic replay and malformed-input tests can exercise the finite guard;
/// the production OPRC decoder supplies the exact unsigned-12-bit values.
public struct ExperimentalIQCapture: Codable, Equatable, Sendable {
    public let iSamples: [Double]
    public let qSamples: [Double]
    public let sampleRateHz: Double
    public let sampleTimeSeconds: Double?
    public let triggerTimeSeconds: Double?
    public let sequence: UInt32?
    public let completedAtUS: UInt64?
    public let rawCRC32: UInt32?

    public init(iSamples: [Double], qSamples: [Double], sampleRateHz: Double = 30_000,
                sampleTimeSeconds: Double? = nil, triggerTimeSeconds: Double? = nil,
                sequence: UInt32? = nil, completedAtUS: UInt64? = nil,
                rawCRC32: UInt32? = nil) {
        self.iSamples = iSamples
        self.qSamples = qSamples
        self.sampleRateHz = sampleRateHz
        self.sampleTimeSeconds = sampleTimeSeconds
        self.triggerTimeSeconds = triggerTimeSeconds
        self.sequence = sequence
        self.completedAtUS = completedAtUS
        self.rawCRC32 = rawCRC32
    }
}

public struct ExperimentalIQAnalysisContext: Codable, Equatable, Sendable {
    public let acquisition: ExperimentalIQAcquisition
    public let source: ExperimentalIQSourceContext
    public let club: ClubProfile?

    public init(acquisition: ExperimentalIQAcquisition = .init(),
                source: ExperimentalIQSourceContext = .init(),
                club: ClubProfile? = nil) {
        self.acquisition = acquisition
        self.source = source
        self.club = club
    }
}

public struct ExperimentalIQWindowEvidence: Codable, Equatable, Sendable {
    public let windowIndex: Int
    public let startSample: Int
    public let timestampMilliseconds: Double
    public let speedMPH: Double
    public let magnitude: Double
    public let direction: String
    public let windowSamples: Int
    public let stepSamples: Int

    public init(windowIndex: Int, startSample: Int, timestampMilliseconds: Double,
                speedMPH: Double, magnitude: Double, direction: String,
                windowSamples: Int, stepSamples: Int) {
        self.windowIndex = windowIndex
        self.startSample = startSample
        self.timestampMilliseconds = timestampMilliseconds
        self.speedMPH = speedMPH
        self.magnitude = magnitude
        self.direction = direction
        self.windowSamples = windowSamples
        self.stepSamples = stepSamples
    }
}

public struct ExperimentalIQSupportEvidence: Codable, Equatable, Sendable {
    public let candidates: [ExperimentalIQWindowEvidence]
    public let runs: [[Int]]
    public let retainedRun: [Int]
    public let retainedStartSpanMilliseconds: Double?
    public let retainedWindowExtentMilliseconds: Double?
    public let toleranceMPH: Double
    public let maxIndexGap: Int
    public let minimumWindows: Int
    public let minimumSpanSteps: Int

    public init(candidates: [ExperimentalIQWindowEvidence] = [], runs: [[Int]] = [],
                retainedRun: [Int] = [], retainedStartSpanMilliseconds: Double? = nil,
                retainedWindowExtentMilliseconds: Double? = nil,
                toleranceMPH: Double = ExperimentalIQConstants.speedToleranceMPH,
                maxIndexGap: Int = ExperimentalIQConstants.maxSupportIndexGap,
                minimumWindows: Int = ExperimentalIQConstants.minimumSupportWindows,
                minimumSpanSteps: Int = ExperimentalIQConstants.minimumSupportSpanSteps) {
        self.candidates = candidates
        self.runs = runs
        self.retainedRun = retainedRun
        self.retainedStartSpanMilliseconds = retainedStartSpanMilliseconds
        self.retainedWindowExtentMilliseconds = retainedWindowExtentMilliseconds
        self.toleranceMPH = toleranceMPH
        self.maxIndexGap = maxIndexGap
        self.minimumWindows = minimumWindows
        self.minimumSpanSteps = minimumSpanSteps
    }
}

public struct ExperimentalIQQualityEvidence: Codable, Equatable, Sendable {
    public let complete: Bool
    public let finite: Bool
    public let sourceClipping: ExperimentalIQClippingState
    public let nominalNyquistSpeedMPH: Double?
    public let nearNyquist: Bool
    public let integrityFaults: [String]
    public let warnings: [String]

    public init(complete: Bool, finite: Bool,
                sourceClipping: ExperimentalIQClippingState,
                nominalNyquistSpeedMPH: Double?, nearNyquist: Bool,
                integrityFaults: [String] = [], warnings: [String] = []) {
        self.complete = complete
        self.finite = finite
        self.sourceClipping = sourceClipping
        self.nominalNyquistSpeedMPH = nominalNyquistSpeedMPH
        self.nearNyquist = nearNyquist
        self.integrityFaults = integrityFaults
        self.warnings = warnings
    }
}

public struct ExperimentalIQVariantResult: Codable, Equatable, Sendable {
    public let id: ExperimentalIQVariantID
    public let decision: ExperimentalIQDecision
    public let reasons: [String]
    public let nativeBallMPH: Double?
    public let nativeClubMPH: Double?
    public let acceptedBallMPH: Double?
    public let acceptedClubMPH: Double?
    public let support: ExperimentalIQSupportEvidence?
    public let quality: ExperimentalIQQualityEvidence?
    public let multiResolutionWindowIndices: [Int]
    public let configuration: [String: String]
    public let sourceLineage: [String: String]

    public init(id: ExperimentalIQVariantID, decision: ExperimentalIQDecision,
                reasons: [String] = [], nativeBallMPH: Double? = nil,
                nativeClubMPH: Double? = nil, acceptedBallMPH: Double? = nil,
                acceptedClubMPH: Double? = nil,
                support: ExperimentalIQSupportEvidence? = nil,
                quality: ExperimentalIQQualityEvidence? = nil,
                multiResolutionWindowIndices: [Int] = [],
                configuration: [String: String] = [:],
                sourceLineage: [String: String] = [:]) {
        self.id = id
        self.decision = decision
        var unique: [String] = []
        for reason in reasons where !unique.contains(reason) { unique.append(reason) }
        self.reasons = unique
        self.nativeBallMPH = nativeBallMPH
        self.nativeClubMPH = nativeClubMPH
        self.acceptedBallMPH = acceptedBallMPH
        self.acceptedClubMPH = acceptedClubMPH
        self.support = support
        self.quality = quality
        self.multiResolutionWindowIndices = multiResolutionWindowIndices
        self.configuration = configuration
        self.sourceLineage = sourceLineage
    }
}

public struct ExperimentalIQAnalysis: Codable, Equatable, Sendable {
    public let variants: [ExperimentalIQVariantResult]
    /// Shared step-32 timeline used to apply the exact club terminal/plateau
    /// helper after a raw-first unmatched analysis is later associated with a
    /// shot. It is stored once, outside the four variant records.
    public let clubTimeline: [ExperimentalIQWindowEvidence]
    /// Full standard and 256-window evidence is retained once per analysis so
    /// diagnostics/replay can compare selection order without duplicating it
    /// in each variant result.
    public let standardWindows: [ExperimentalIQWindowEvidence]
    public let multiResolutionWindows: [ExperimentalIQWindowEvidence]
    public let nominalSampleRateHz: Double?
    public let nominalSampleRateProvenance: ExperimentalIQSampleRateProvenance
    public let wavelengthMeters: Double
    public let sourceVersion: String
    public let sourceHashes: [String: String]
    public let elapsedMilliseconds: Double
    public let captureSequence: UInt32?
    public let captureCompletedAtUS: UInt64?
    public let rawCRC32: UInt32?
    public let sampleTimeSeconds: Double?
    public let triggerTimeSeconds: Double?

    public init(variants: [ExperimentalIQVariantResult],
                clubTimeline: [ExperimentalIQWindowEvidence] = [],
                standardWindows: [ExperimentalIQWindowEvidence] = [],
                multiResolutionWindows: [ExperimentalIQWindowEvidence] = [],
                nominalSampleRateHz: Double?,
                nominalSampleRateProvenance: ExperimentalIQSampleRateProvenance,
                wavelengthMeters: Double,
                sourceVersion: String,
                sourceHashes: [String: String] = [:],
                elapsedMilliseconds: Double = 0,
                captureSequence: UInt32? = nil,
                captureCompletedAtUS: UInt64? = nil,
                rawCRC32: UInt32? = nil,
                sampleTimeSeconds: Double? = nil,
                triggerTimeSeconds: Double? = nil) {
        self.variants = variants
        self.clubTimeline = clubTimeline
        self.standardWindows = standardWindows
        self.multiResolutionWindows = multiResolutionWindows
        self.nominalSampleRateHz = nominalSampleRateHz
        self.nominalSampleRateProvenance = nominalSampleRateProvenance
        self.wavelengthMeters = wavelengthMeters
        self.sourceVersion = sourceVersion
        self.sourceHashes = sourceHashes
        self.elapsedMilliseconds = elapsedMilliseconds
        self.captureSequence = captureSequence
        self.captureCompletedAtUS = captureCompletedAtUS
        self.rawCRC32 = rawCRC32
        self.sampleTimeSeconds = sampleTimeSeconds
        self.triggerTimeSeconds = triggerTimeSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case variants, clubTimeline, standardWindows, multiResolutionWindows,
             nominalSampleRateHz, nominalSampleRateProvenance,
             wavelengthMeters, sourceVersion, sourceHashes, elapsedMilliseconds,
             captureSequence, captureCompletedAtUS, rawCRC32, sampleTimeSeconds,
             triggerTimeSeconds
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        variants = try values.decode([ExperimentalIQVariantResult].self, forKey: .variants)
        clubTimeline = try values.decodeIfPresent([ExperimentalIQWindowEvidence].self,
                                                  forKey: .clubTimeline) ?? []
        standardWindows = try values.decodeIfPresent([ExperimentalIQWindowEvidence].self,
                                                     forKey: .standardWindows) ?? []
        multiResolutionWindows = try values.decodeIfPresent([ExperimentalIQWindowEvidence].self,
                                                            forKey: .multiResolutionWindows) ?? []
        nominalSampleRateHz = try values.decodeIfPresent(Double.self, forKey: .nominalSampleRateHz)
        nominalSampleRateProvenance = try values.decodeIfPresent(ExperimentalIQSampleRateProvenance.self,
                                                                 forKey: .nominalSampleRateProvenance) ?? .unavailable
        wavelengthMeters = try values.decodeIfPresent(Double.self, forKey: .wavelengthMeters) ?? ExperimentalIQConstants.wavelengthMeters
        sourceVersion = try values.decodeIfPresent(String.self, forKey: .sourceVersion) ?? ExperimentalIQConstants.sourceVersion
        sourceHashes = try values.decodeIfPresent([String: String].self, forKey: .sourceHashes) ?? [:]
        elapsedMilliseconds = try values.decodeIfPresent(Double.self, forKey: .elapsedMilliseconds) ?? 0
        captureSequence = try values.decodeIfPresent(UInt32.self, forKey: .captureSequence)
        captureCompletedAtUS = try values.decodeIfPresent(UInt64.self, forKey: .captureCompletedAtUS)
        rawCRC32 = try values.decodeIfPresent(UInt32.self, forKey: .rawCRC32)
        sampleTimeSeconds = try values.decodeIfPresent(Double.self, forKey: .sampleTimeSeconds)
        triggerTimeSeconds = try values.decodeIfPresent(Double.self, forKey: .triggerTimeSeconds)
    }

    public func variant(_ id: ExperimentalIQVariantID) -> ExperimentalIQVariantResult? {
        variants.first(where: { $0.id == id })
    }
}

/// User-owned opt-in controls.  This is deliberately separate from the
/// ordinary launch-analysis profile so changing the experimental picker never
/// rewrites an already accepted shot.
public struct ExperimentalIQSettings: Codable, Equatable, Sendable {
    public let enabled: Bool
    public let selectedVariant: ExperimentalIQVariantID

    public init(enabled: Bool = false,
                selectedVariant: ExperimentalIQVariantID = .support3) {
        self.enabled = enabled
        self.selectedVariant = selectedVariant
    }

    public static let `default` = Self()
}

public struct ExperimentalIQSettingsStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard,
                key: String = "OPSLaunch.experimentalIQSettings.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> ExperimentalIQSettings {
        guard let data = defaults.data(forKey: key), data.count <= 1024,
              let settings = try? JSONDecoder().decode(ExperimentalIQSettings.self, from: data),
              ExperimentalIQVariantID.allCases.contains(settings.selectedVariant) else {
            return .default
        }
        return settings
    }

    @discardableResult
    public func save(_ settings: ExperimentalIQSettings) -> Bool {
        guard let data = try? JSONEncoder().encode(settings), data.count <= 1024 else { return false }
        defaults.set(data, forKey: key)
        return defaults.data(forKey: key) == data
    }
}

/// Complete association identity.  A sequence number is useful for display,
/// but never sufficient for attachment: connection identity, generation,
/// completion time and verified CRC all participate in the fingerprint.
public struct ExperimentalIQCaptureIdentity: Codable, Equatable, Hashable, Sendable {
    public let deviceID: String
    public let connectionID: String
    public let generation: UInt64
    public let token: UInt64
    public let sequence: UInt32
    public let completedAtUS: UInt64
    public let crc32: UInt32

    public init(deviceID: String, connectionID: String, generation: UInt64,
                token: UInt64, sequence: UInt32, completedAtUS: UInt64,
                crc32: UInt32) {
        self.deviceID = deviceID
        self.connectionID = connectionID
        self.generation = generation
        self.token = token
        self.sequence = sequence
        self.completedAtUS = completedAtUS
        self.crc32 = crc32
    }

    public init(raw: RawCaptureIdentity, generation: UInt64, crc32: UInt32) {
        self.init(deviceID: raw.deviceID, connectionID: raw.connectionID,
                  generation: generation, token: raw.token, sequence: raw.sequence,
                  completedAtUS: raw.completedAtUS, crc32: crc32)
    }
}

public struct ExperimentalIQShotInput: Codable, Equatable, Sendable {
    public let shotID: UUID
    public let deviceID: String
    public let connectionID: String
    public let generation: UInt64
    public let sequence: UInt32
    public let completedAtUS: UInt64
    public let captureCRC32: UInt32?
    public let club: ClubProfile?
    public let profile: LaunchAnalysisProfile
    public let settings: ExperimentalIQSettings

    public init(shotID: UUID, deviceID: String, connectionID: String,
                generation: UInt64, sequence: UInt32, completedAtUS: UInt64,
                captureCRC32: UInt32? = nil,
                club: ClubProfile?, profile: LaunchAnalysisProfile,
                settings: ExperimentalIQSettings) {
        self.shotID = shotID
        self.deviceID = deviceID
        self.connectionID = connectionID
        self.generation = generation
        self.sequence = sequence
        self.completedAtUS = completedAtUS
        self.captureCRC32 = captureCRC32
        self.club = club
        self.profile = profile
        self.settings = settings
    }
}

public struct ExperimentalIQShotAnalysis: Codable, Equatable, Sendable {
    public let captureIdentity: ExperimentalIQCaptureIdentity
    public let settings: ExperimentalIQSettings
    public let analysis: ExperimentalIQAnalysis
    public let selectedFlight: ExperimentalIQFlightResult?
    public let status: String

    public init(captureIdentity: ExperimentalIQCaptureIdentity,
                settings: ExperimentalIQSettings,
                analysis: ExperimentalIQAnalysis,
                selectedFlight: ExperimentalIQFlightResult?,
                status: String = "complete") {
        self.captureIdentity = captureIdentity
        self.settings = settings
        self.analysis = analysis
        self.selectedFlight = selectedFlight
        self.status = status
    }
}

public enum ExperimentalIQConstants {
    public static let sourceVersion = "openflight-rolling-buffer-pinned-2026-10-27"
    public static let wavelengthMeters = 0.01243
    public static let mpsToMPH = 2.23694
    public static let qualityMPSToMPH = 2.2369362920544
    public static let standardWindowSamples = 128
    public static let multiResolutionWindowSamples = 256
    public static let fftSamples = 4096
    public static let standardStepSamples = 128
    public static let overlapStepSamples = 32
    public static let dcMaskBins = 150
    public static let magnitudeThreshold = 3.0
    public static let minimumPeakSeparationBins = 50
    public static let maximumPeaksPerDirection = 3
    public static let speedToleranceMPH = 3.0
    public static let maxSupportIndexGap = 2
    public static let minimumSupportWindows = 3
    public static let minimumSupportSpanSteps = 2
    public static let pinnedSourceHashes: [String: String] = [
        "openflight_processor": "69ccf713634c67f9207c34f737b00238a492465d01851d52d2dc7445a78065f0",
        "openflight_ballistics": "b7f9b5d92fa3d404b7bf7c1e8c30e88d62becfa7a21ea4e90af5b1a752c680dd",
        "openflight_variants": "392464a44d6f3442f1dc80a6469d9a869a6600ee54c3ce9659f1434ba7f0a356",
        "openflight_signal_quality": "3d3737645e42174798cbe66619eef559fe18489f7411155a0a473f6f6183b4df",
        "openflight_rejection_gate": "1fb1635f47c800466161f169191abd4ee23e3d96cf8e985a82fbd99cb4e6c2a9"
    ]
}

public enum ExperimentalIQRounding {
    /// Python's round(float) behavior for finite values: ties to the even
    /// integer, with no decimal conversion or away-from-zero tie handling.
    public static func roundToEven(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        let lower = floor(value)
        let fraction = value - lower
        if fraction < 0.5 { return Int(lower) }
        if fraction > 0.5 { return Int(lower + 1) }
        let candidate = Int(lower)
        return candidate.isMultiple(of: 2) ? candidate : candidate + 1
    }
}

public struct ExperimentalIQFlightResult: Codable, Equatable, Sendable {
    public let variant: ExperimentalIQVariantID
    /// Distinguishes a phone raw variant from a compact device-I/Q result.
    /// Older saved analyses decode with the historical phone provenance.
    public let sourceProvenance: String
    public let sourceSpeedMPH: Double
    public let clubPriorAngleDegrees: Double
    public let angleSource: String
    public let spinRPM: Double
    public let spinSource: String
    public let horizontalLaunchDegrees: Double?
    public let spinAxisDegrees: Double?
    public let environment: EnvironmentProfile
    public let landingSurface: GroundSurfaceKind
    public let assumptions: [String]
    public let modelVersion: String
    public let calculatedAt: Date
    public let trajectory: TrajectoryAnalysis

    public init(variant: ExperimentalIQVariantID, sourceSpeedMPH: Double,
                clubPriorAngleDegrees: Double, angleSource: String,
                spinRPM: Double, spinSource: String,
                horizontalLaunchDegrees: Double?, spinAxisDegrees: Double?,
                environment: EnvironmentProfile, landingSurface: GroundSurfaceKind,
                assumptions: [String], modelVersion: String,
                calculatedAt: Date, trajectory: TrajectoryAnalysis,
                sourceProvenance: String = "phone_raw_experimental") {
        self.variant = variant
        self.sourceProvenance = sourceProvenance
        self.sourceSpeedMPH = sourceSpeedMPH
        self.clubPriorAngleDegrees = clubPriorAngleDegrees
        self.angleSource = angleSource
        self.spinRPM = spinRPM
        self.spinSource = spinSource
        self.horizontalLaunchDegrees = horizontalLaunchDegrees
        self.spinAxisDegrees = spinAxisDegrees
        self.environment = environment
        self.landingSurface = landingSurface
        self.assumptions = assumptions
        self.modelVersion = modelVersion
        self.calculatedAt = calculatedAt
        self.trajectory = trajectory
    }

    private enum CodingKeys: String, CodingKey {
        case variant, sourceProvenance, sourceSpeedMPH, clubPriorAngleDegrees,
             angleSource, spinRPM, spinSource, horizontalLaunchDegrees,
             spinAxisDegrees, environment, landingSurface, assumptions,
             modelVersion, calculatedAt, trajectory
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        variant = try values.decode(ExperimentalIQVariantID.self, forKey: .variant)
        sourceProvenance = try values.decodeIfPresent(String.self, forKey: .sourceProvenance) ?? "phone_raw_experimental"
        sourceSpeedMPH = try values.decode(Double.self, forKey: .sourceSpeedMPH)
        clubPriorAngleDegrees = try values.decode(Double.self, forKey: .clubPriorAngleDegrees)
        angleSource = try values.decode(String.self, forKey: .angleSource)
        spinRPM = try values.decode(Double.self, forKey: .spinRPM)
        spinSource = try values.decode(String.self, forKey: .spinSource)
        horizontalLaunchDegrees = try values.decodeIfPresent(Double.self, forKey: .horizontalLaunchDegrees)
        spinAxisDegrees = try values.decodeIfPresent(Double.self, forKey: .spinAxisDegrees)
        environment = try values.decode(EnvironmentProfile.self, forKey: .environment)
        landingSurface = try values.decode(GroundSurfaceKind.self, forKey: .landingSurface)
        assumptions = try values.decode([String].self, forKey: .assumptions)
        modelVersion = try values.decode(String.self, forKey: .modelVersion)
        calculatedAt = try values.decode(Date.self, forKey: .calculatedAt)
        trajectory = try values.decode(TrajectoryAnalysis.self, forKey: .trajectory)
    }
}

