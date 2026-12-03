// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum ExperimentalIQRawDecodeError: Error, Equatable {
    case malformed
    case invalidSampleRate
}

public struct ExperimentalIQDecodedCapture: Codable, Equatable, Sendable {
    public let capture: ExperimentalIQCapture
    public let context: ExperimentalIQAnalysisContext
    public let metadata: RawCaptureMetadata

    public init(capture: ExperimentalIQCapture, context: ExperimentalIQAnalysisContext,
                metadata: RawCaptureMetadata) {
        self.capture = capture
        self.context = context
        self.metadata = metadata
    }
}

/// Lossless decoder for the verified OPRC payload.  It intentionally reads
/// the extra timing/sample-rate header fields here instead of widening
/// RawCaptureMetadata: old raw-store indexes compare that type by equality.
public enum ExperimentalIQRawDecoder {
    public static func decode(_ data: Data, expectedCRC: UInt32) throws -> ExperimentalIQDecodedCapture {
        let metadata = try RawCaptureCodec.decode(data, expectedCRC: expectedCRC)
        let bytes = [UInt8](data)
        guard bytes.count >= 128 + 2 * (metadata.iCount + metadata.qCount) + 48 * metadata.szCount else {
            throw ExperimentalIQRawDecodeError.malformed
        }
        func u16(_ index: Int) -> UInt16 {
            UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8
        }
        func u32(_ index: Int) -> UInt32 {
            UInt32(u16(index)) | UInt32(u16(index + 2)) << 16
        }
        func u64(_ index: Int) -> UInt64 {
            UInt64(u32(index)) | UInt64(u32(index + 4)) << 32
        }
        func f64(_ index: Int) -> Double {
            Double(bitPattern: u64(index))
        }
        let configuredRate = Double(u32(28))
        guard configuredRate.isFinite, configuredRate >= 0 else {
            throw ExperimentalIQRawDecodeError.invalidSampleRate
        }
        let iStart = 128
        let qStart = iStart + metadata.iCount * 2
        let i = (0..<metadata.iCount).map { Double(u16(iStart + $0 * 2)) }
        let q = (0..<metadata.qCount).map { Double(u16(qStart + $0 * 2)) }
        let flags = metadata.flags
        let sampleTime = flags & 1 != 0 ? f64(40) : nil
        let triggerTime = flags & 2 != 0 ? f64(48) : nil
        let clippingKnown = flags & 64 != 0
        let clipping: ExperimentalIQClippingState = clippingKnown
            ? (flags & 128 != 0 ? .clippedUnknownSeverity : .clean)
            : .unknown
        let context = ExperimentalIQAnalysisContext(
            acquisition: ExperimentalIQAcquisition(
                nominalSampleRateHz: configuredRate,
                sampleRateProvenance: configuredRate > 0 ? .configuredUnverified : .unavailable),
            source: ExperimentalIQSourceContext(
                complete: flags & 32 != 0,
                finite: true,
                iValid: flags & 8 != 0,
                qValid: flags & 16 != 0,
                clipping: clipping,
                clippingProvenance: clippingKnown
                    ? "source_clipping_known_without_severity"
                    : "source_clipping_unknown",
                rawCRC32: expectedCRC))
        let capture = ExperimentalIQCapture(
            iSamples: i, qSamples: q, sampleRateHz: configuredRate,
            sampleTimeSeconds: sampleTime, triggerTimeSeconds: triggerTime,
            sequence: metadata.sequence, completedAtUS: metadata.completedAtUS,
            rawCRC32: expectedCRC)
        return ExperimentalIQDecodedCapture(capture: capture, context: context, metadata: metadata)
    }
}

public struct ExperimentalIQProcessor: Sendable {
    public init() {}

    public static func analyze(_ capture: ExperimentalIQCapture,
                               context: ExperimentalIQAnalysisContext = .init()) -> ExperimentalIQAnalysis {
        Self().analyze(capture, context: context)
    }

    public func analyze(_ capture: ExperimentalIQCapture,
                        context: ExperimentalIQAnalysisContext = .init()) -> ExperimentalIQAnalysis {
        let started = ProcessInfo.processInfo.systemUptime
        let nominalRate = context.acquisition.nominalSampleRateHz.isFinite &&
            context.acquisition.nominalSampleRateHz > 0
            ? context.acquisition.nominalSampleRateHz : nil
        let standard = processWindows(capture: capture, windowSamples: ExperimentalIQConstants.standardWindowSamples,
                                       stepSamples: ExperimentalIQConstants.standardStepSamples,
                                       wavelength: context.acquisition.wavelengthMeters)
        let overlap = processWindows(capture: capture, windowSamples: ExperimentalIQConstants.standardWindowSamples,
                                      stepSamples: ExperimentalIQConstants.overlapStepSamples,
                                      wavelength: context.acquisition.wavelengthMeters)
        let nativeBall = nativeBallSpeed(from: standard)
        let ballTimestamp: Double? = {
            guard let ball = nativeBall else { return nil }
            return overlap
                .filter { $0.direction == "outbound" && abs(ball - $0.speedMPH) <= ExperimentalIQConstants.speedToleranceMPH }
                .max { lhs, rhs in lhs.magnitude < rhs.magnitude }?.timestampMilliseconds
                ?? overlap.filter { $0.direction == "outbound" }
                    .min { lhs, rhs in abs(ball - lhs.speedMPH) < abs(ball - rhs.speedMPH) }?.timestampMilliseconds
        }()
        let nativeClub: Double?
        if let nativeBall, let ballTimestamp {
            nativeClub = findClubSpeed(overlap, ballSpeedMPH: nativeBall,
                                       ballTimestampMilliseconds: ballTimestamp,
                                       club: context.club)
        } else {
            nativeClub = nil
        }
        let nativeDecision: ExperimentalIQDecision = nativeBall.map { $0 > 0 ? .accepted : .unavailable } ?? .unavailable
        let nativeReasons = nativeBall == nil ? ["native_ball_unavailable"] : []
        let supportEvidence = supportEvidence(standard: standard, nativeBallMPH: nativeBall,
                                               nominalRate: nominalRate)
        let native = ExperimentalIQVariantResult(
            id: .native, decision: nativeDecision, reasons: nativeReasons,
            nativeBallMPH: nativeBall, nativeClubMPH: nativeClub,
            acceptedBallMPH: nativeDecision == .accepted ? nativeBall : nil,
            acceptedClubMPH: nativeDecision == .accepted ? nativeClub : nil,
            support: supportEvidence,
            configuration: baseConfiguration(windowSamples: 128, stepSamples: 128),
            sourceLineage: ["input": "verified raw I/Q", "processor": ExperimentalIQConstants.sourceVersion])

        let supportDecision: ExperimentalIQDecision
        let supportReasons: [String]
        if nativeBall == nil {
            supportDecision = .unavailable
            supportReasons = ["native_ball_unavailable"]
        } else if !supportEvidence.retainedRun.isEmpty {
            supportDecision = .accepted
            supportReasons = ["independent_ball_support"]
        } else {
            supportDecision = .rejected
            supportReasons = ["insufficient_independent_ball_support"]
        }
        let support = ExperimentalIQVariantResult(
            id: .support3, decision: supportDecision, reasons: supportReasons,
            nativeBallMPH: nativeBall, nativeClubMPH: nativeClub,
            acceptedBallMPH: supportDecision == .accepted ? nativeBall : nil,
            acceptedClubMPH: supportDecision == .accepted ? nativeClub : nil,
            support: supportEvidence,
            configuration: baseConfiguration(windowSamples: 128, stepSamples: 128),
            sourceLineage: ["input": "verified raw I/Q + standard windows", "gate": "pinned support3"])

        let qualityEvidence = qualityEvidence(capture: capture, context: context,
                                               nativeBallMPH: nativeBall)
        let qualityDecision: ExperimentalIQDecision
        let qualityReasons: [String]
        if supportDecision != .accepted {
            qualityDecision = supportDecision
            qualityReasons = supportReasons
        } else {
            var rejects = qualityEvidence.integrityFaults
            if qualityEvidence.sourceClipping == .severe { rejects.append("severely_clipped") }
            if qualityEvidence.nearNyquist { rejects.append("near_nyquist_unresolved") }
            qualityDecision = rejects.isEmpty ? .accepted : .rejected
            qualityReasons = qualityEvidence.warnings + rejects
        }
        let quality = ExperimentalIQVariantResult(
            id: .qualityGuard, decision: qualityDecision, reasons: qualityReasons,
            nativeBallMPH: nativeBall, nativeClubMPH: nativeClub,
            acceptedBallMPH: qualityDecision == .accepted ? nativeBall : nil,
            acceptedClubMPH: qualityDecision == .accepted ? nativeClub : nil,
            support: supportEvidence, quality: qualityEvidence,
            configuration: baseConfiguration(windowSamples: 128, stepSamples: 128),
            sourceLineage: ["upstream": "support3", "quality": "source integrity + nominal Nyquist"])

        let n256 = qualityDecision == .accepted
            ? processWindows(capture: capture,
                             windowSamples: ExperimentalIQConstants.multiResolutionWindowSamples,
                             stepSamples: ExperimentalIQConstants.multiResolutionWindowSamples,
                             wavelength: context.acquisition.wavelengthMeters)
            : []
        let n256Indices: [Int] = qualityDecision == .accepted
            ? nativeBall.map { ball in
                Array(Set(n256.filter {
                    $0.direction == "outbound" && abs($0.speedMPH - ball) <= ExperimentalIQConstants.speedToleranceMPH
                }.map(\ .windowIndex))).sorted()
            } ?? []
            : []
        let n256Consecutive = zip(n256Indices, n256Indices.dropFirst()).contains { $1 - $0 == 1 }
        let multiresDecision: ExperimentalIQDecision
        let multiresReasons: [String]
        if qualityDecision != .accepted {
            multiresDecision = qualityDecision
            multiresReasons = qualityReasons
        } else if n256Consecutive {
            multiresDecision = .accepted
            multiresReasons = ["n256_consecutive_confirmation"]
        } else {
            multiresDecision = .rejected
            multiresReasons = ["insufficient_n256_confirmation"]
        }
        let multires = ExperimentalIQVariantResult(
            id: .multiresGuard, decision: multiresDecision, reasons: multiresReasons,
            nativeBallMPH: nativeBall, nativeClubMPH: nativeClub,
            acceptedBallMPH: multiresDecision == .accepted ? nativeBall : nil,
            acceptedClubMPH: multiresDecision == .accepted ? nativeClub : nil,
            support: supportEvidence, quality: qualityEvidence,
            multiResolutionWindowIndices: n256Indices,
            configuration: baseConfiguration(windowSamples: 256, stepSamples: 256),
            sourceLineage: ["upstream": "quality_guard", "processor": "same native FFT"])

        let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1_000
        return ExperimentalIQAnalysis(
            variants: [native, support, quality, multires],
            clubTimeline: overlap,
            standardWindows: standard,
            multiResolutionWindows: n256,
            nominalSampleRateHz: nominalRate,
            nominalSampleRateProvenance: nominalRate == nil ? .unavailable : context.acquisition.sampleRateProvenance,
            wavelengthMeters: context.acquisition.wavelengthMeters,
            sourceVersion: context.source.sourceVersion,
            sourceHashes: ExperimentalIQConstants.pinnedSourceHashes,
            elapsedMilliseconds: elapsed.isFinite ? elapsed : 0,
            captureSequence: capture.sequence, captureCompletedAtUS: capture.completedAtUS,
            rawCRC32: capture.rawCRC32,
            sampleTimeSeconds: capture.sampleTimeSeconds,
            triggerTimeSeconds: capture.triggerTimeSeconds)
    }

    /// Applies the club-specific terminal/plateau helper without rerunning
    /// the raw FFT. Raw-first diagnostics may finish before the accepted shot
    /// arrives; the shared overlap timeline preserves native SW/LW semantics
    /// when the immutable shot input is eventually known.
    public static func applyingClub(_ club: ClubProfile?, to analysis: ExperimentalIQAnalysis) -> ExperimentalIQAnalysis {
        guard let club, !analysis.clubTimeline.isEmpty else { return analysis }
        let outbound = analysis.clubTimeline.filter { $0.direction == "outbound" }
        let nativeBall = analysis.variant(.native)?.nativeBallMPH
        guard let nativeBall else { return analysis }
        let ballTimestamp = outbound
            .filter { abs($0.speedMPH - nativeBall) <= ExperimentalIQConstants.speedToleranceMPH }
            .max { $0.magnitude < $1.magnitude }?.timestampMilliseconds
            ?? outbound.min { abs($0.speedMPH - nativeBall) < abs($1.speedMPH - nativeBall) }?.timestampMilliseconds
        guard let ballTimestamp else { return analysis }
        let clubSpeed = Self().findClubSpeed(analysis.clubTimeline,
                                              ballSpeedMPH: nativeBall,
                                              ballTimestampMilliseconds: ballTimestamp,
                                              club: club)
        let variants = analysis.variants.map { variant in
            ExperimentalIQVariantResult(
                id: variant.id,
                decision: variant.decision,
                reasons: variant.reasons,
                nativeBallMPH: variant.nativeBallMPH,
                nativeClubMPH: clubSpeed,
                acceptedBallMPH: variant.acceptedBallMPH,
                acceptedClubMPH: variant.decision == .accepted ? clubSpeed : nil,
                support: variant.support,
                quality: variant.quality,
                multiResolutionWindowIndices: variant.multiResolutionWindowIndices,
                configuration: variant.configuration,
                sourceLineage: variant.sourceLineage)
        }
        return ExperimentalIQAnalysis(
            variants: variants,
            clubTimeline: analysis.clubTimeline,
            standardWindows: analysis.standardWindows,
            multiResolutionWindows: analysis.multiResolutionWindows,
            nominalSampleRateHz: analysis.nominalSampleRateHz,
            nominalSampleRateProvenance: analysis.nominalSampleRateProvenance,
            wavelengthMeters: analysis.wavelengthMeters,
            sourceVersion: analysis.sourceVersion,
            sourceHashes: analysis.sourceHashes,
            elapsedMilliseconds: analysis.elapsedMilliseconds,
            captureSequence: analysis.captureSequence,
            captureCompletedAtUS: analysis.captureCompletedAtUS,
            rawCRC32: analysis.rawCRC32,
            sampleTimeSeconds: analysis.sampleTimeSeconds,
            triggerTimeSeconds: analysis.triggerTimeSeconds)
    }

    private func baseConfiguration(windowSamples: Int, stepSamples: Int) -> [String: String] {
        ["window_samples": String(windowSamples), "step_samples": String(stepSamples),
         "fft_samples": String(ExperimentalIQConstants.fftSamples),
         "dc_mask_bins": String(ExperimentalIQConstants.dcMaskBins),
         "magnitude_threshold": String(ExperimentalIQConstants.magnitudeThreshold),
         "peak_separation_bins": String(ExperimentalIQConstants.minimumPeakSeparationBins),
         "max_peaks_per_direction": String(ExperimentalIQConstants.maximumPeaksPerDirection)]
    }

    private func processWindows(capture: ExperimentalIQCapture, windowSamples: Int,
                                stepSamples: Int, wavelength: Double) -> [ExperimentalIQWindowEvidence] {
        let count = min(capture.iSamples.count, capture.qSamples.count)
        guard capture.iSamples.count == capture.qSamples.count,
              count >= windowSamples, capture.sampleRateHz.isFinite, capture.sampleRateHz > 0,
              wavelength.isFinite, wavelength > 0,
              capture.iSamples.allSatisfy(\.isFinite), capture.qSamples.allSatisfy(\.isFinite) else { return [] }
        var output: [ExperimentalIQWindowEvidence] = []
        var start = 0
        while start + windowSamples <= count {
            let iBlock = Array(capture.iSamples[start..<(start + windowSamples)])
            let qBlock = Array(capture.qSamples[start..<(start + windowSamples)])
            let iMean = iBlock.reduce(0, +) / Double(windowSamples)
            let qMean = qBlock.reduce(0, +) / Double(windowSamples)
            var real = Array(repeating: 0.0, count: ExperimentalIQConstants.fftSamples)
            var imag = Array(repeating: 0.0, count: ExperimentalIQConstants.fftSamples)
            for index in 0..<windowSamples {
                let hann = 0.5 * (1 - cos(2 * .pi * Double(index) / Double(windowSamples - 1)))
                real[index] = (iBlock[index] - iMean) * (3.3 / 4096) * hann
                imag[index] = (qBlock[index] - qMean) * (3.3 / 4096) * hann
            }
            let (fftReal, fftImag) = fft(real: real, imag: imag)
            let half = ExperimentalIQConstants.fftSamples / 2
            let positive = peaks(real: fftReal, imag: fftImag,
                                 range: ExperimentalIQConstants.dcMaskBins..<half)
            let negativeEnd = ExperimentalIQConstants.fftSamples - ExperimentalIQConstants.dcMaskBins
            let negative = peaks(real: fftReal, imag: fftImag,
                                 range: (half + 1)..<negativeEnd).map { bin, magnitude, _ in
                (ExperimentalIQConstants.fftSamples - bin, magnitude, "inbound")
            }
            let step = max(stepSamples, 1)
            let windowIndex = start / step
            let timestamp = Double(start) / capture.sampleRateHz * 1000
            for (bin, magnitude, direction) in positive + negative {
                let speed = Double(bin) * capture.sampleRateHz / Double(ExperimentalIQConstants.fftSamples)
                    * wavelength / 2 * ExperimentalIQConstants.mpsToMPH
                output.append(ExperimentalIQWindowEvidence(
                    windowIndex: windowIndex, startSample: start,
                    timestampMilliseconds: timestamp, speedMPH: speed,
                    magnitude: magnitude, direction: direction,
                    windowSamples: windowSamples, stepSamples: stepSamples))
            }
            start += stepSamples
        }
        return output
    }

    private func peaks(real: [Double], imag: [Double], range: Range<Int>) -> [(Int, Double, String)] {
        guard range.count >= 3 else { return [] }
        var candidates: [(Int, Double)] = []
        for bin in range.dropFirst().dropLast() {
            let left = hypot(real[bin - 1], imag[bin - 1])
            let current = hypot(real[bin], imag[bin])
            let right = hypot(real[bin + 1], imag[bin + 1])
            if current > left && current > right && current >= ExperimentalIQConstants.magnitudeThreshold {
                candidates.append((bin, current))
            }
        }
        candidates.sort {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return $0.0 < $1.0
        }
        var selected: [(Int, Double)] = []
        for candidate in candidates {
            guard selected.count < ExperimentalIQConstants.maximumPeaksPerDirection else { break }
            guard selected.allSatisfy({ abs($0.0 - candidate.0) >= ExperimentalIQConstants.minimumPeakSeparationBins }) else { continue }
            selected.append(candidate)
        }
        return selected.map { ($0.0, $0.1, range.lowerBound < ExperimentalIQConstants.fftSamples / 2 ? "outbound" : "inbound") }
    }

    private func fft(real inputReal: [Double], imag inputImag: [Double]) -> ([Double], [Double]) {
        var real = inputReal
        var imag = inputImag
        let n = real.count
        var j = 0
        for i in 1..<n {
            var bit = n >> 1
            while j & bit != 0 { j ^= bit; bit >>= 1 }
            j ^= bit
            if i < j { real.swapAt(i, j); imag.swapAt(i, j) }
        }
        var length = 2
        while length <= n {
            let angle = -2 * Double.pi / Double(length)
            let wReal = cos(angle), wImag = sin(angle)
            for base in stride(from: 0, to: n, by: length) {
                var currentReal = 1.0
                var currentImag = 0.0
                for offset in 0..<(length / 2) {
                    let even = base + offset
                    let odd = even + length / 2
                    let productReal = currentReal * real[odd] - currentImag * imag[odd]
                    let productImag = currentReal * imag[odd] + currentImag * real[odd]
                    let evenReal = real[even], evenImag = imag[even]
                    real[even] = evenReal + productReal
                    imag[even] = evenImag + productImag
                    real[odd] = evenReal - productReal
                    imag[odd] = evenImag - productImag
                    let nextReal = currentReal * wReal - currentImag * wImag
                    currentImag = currentReal * wImag + currentImag * wReal
                    currentReal = nextReal
                }
            }
            length <<= 1
        }
        return (real, imag)
    }

    private func nativeBallSpeed(from standard: [ExperimentalIQWindowEvidence]) -> Double? {
        let outbound = standard.filter { $0.direction == "outbound" }.map(\ .speedMPH)
        guard !outbound.isEmpty else { return nil }
        var buckets: [Int: [Double]] = [:]
        for speed in outbound { buckets[ExperimentalIQRounding.roundToEven(speed), default: []].append(speed) }
        let frequent = buckets.filter { $0.value.count >= 2 }
        let ballBucket = (frequent.isEmpty ? buckets : frequent).keys.max()
        guard let ballBucket else { return nil }
        let nearby = outbound.filter { abs($0 - Double(ballBucket)) <= 2 }
        return nearby.max()
    }

    private func supportEvidence(standard: [ExperimentalIQWindowEvidence], nativeBallMPH: Double?,
                                 nominalRate: Double?) -> ExperimentalIQSupportEvidence {
        guard let nativeBallMPH, nominalRate != nil else { return ExperimentalIQSupportEvidence() }
        let candidates = standard.filter { $0.direction == "outbound" && abs($0.speedMPH - nativeBallMPH) <= ExperimentalIQConstants.speedToleranceMPH }
        var byIndex: [Int: ExperimentalIQWindowEvidence] = [:]
        for item in candidates {
            if let prior = byIndex[item.windowIndex], abs(prior.speedMPH - nativeBallMPH) <= abs(item.speedMPH - nativeBallMPH) { continue }
            byIndex[item.windowIndex] = item
        }
        let observations = byIndex.keys.sorted().compactMap { byIndex[$0] }
        var runs: [[Int]] = []
        for index in observations.map(\ .windowIndex) {
            if runs.isEmpty || index - (runs.last?.last ?? index) > ExperimentalIQConstants.maxSupportIndexGap { runs.append([index]) }
            else { runs[runs.count - 1].append(index) }
        }
        let qualifying = runs.filter { $0.count >= ExperimentalIQConstants.minimumSupportWindows &&
            ($0.last! - $0.first!) >= ExperimentalIQConstants.minimumSupportSpanSteps }
        let retained = qualifying.max {
            if $0.count != $1.count { return $0.count < $1.count }
            let lhsSpan = $0.last! - $0.first!, rhsSpan = $1.last! - $1.first!
            if lhsSpan != rhsSpan { return lhsSpan < rhsSpan }
            return $0.first! > $1.first!
        } ?? []
        let stepMilliseconds = Double(ExperimentalIQConstants.standardStepSamples) / (nominalRate ?? 1) * 1000
        let span = retained.isEmpty ? nil : Double(retained.last! - retained.first!) * stepMilliseconds
        return ExperimentalIQSupportEvidence(candidates: observations, runs: runs, retainedRun: retained,
                                              retainedStartSpanMilliseconds: span,
                                              retainedWindowExtentMilliseconds: span.map { $0 + stepMilliseconds })
    }

    private func qualityEvidence(capture: ExperimentalIQCapture, context: ExperimentalIQAnalysisContext,
                                 nativeBallMPH: Double?) -> ExperimentalIQQualityEvidence {
        var faults: [String] = []
        if capture.iSamples.count != capture.qSamples.count { faults.append("iq_length_mismatch") }
        if capture.iSamples.count != ExperimentalIQConstants.fftSamples || capture.qSamples.count != ExperimentalIQConstants.fftSamples {
            faults.append("truncated_or_incomplete_iq")
        }
        let finite = capture.iSamples.allSatisfy(\.isFinite) && capture.qSamples.allSatisfy(\.isFinite)
        if !finite { faults.append("nonfinite_iq") }
        if !context.source.complete { faults.append("source_incomplete") }
        if !context.source.finite { faults.append("source_nonfinite") }
        if !context.source.iValid { faults.append("source_i_invalid") }
        if !context.source.qValid { faults.append("source_q_invalid") }
        let fs = context.acquisition.nominalSampleRateHz
        let wavelength = context.acquisition.wavelengthMeters
        let nyquist = fs.isFinite && fs > 0 && wavelength.isFinite && wavelength > 0
            ? fs * wavelength / 4 * ExperimentalIQConstants.qualityMPSToMPH : nil
        let near = nativeBallMPH.map { speed in nyquist.map { speed >= 0.9 * $0 } ?? false } ?? false
        var warnings: [String] = []
        if context.source.clipping == .partial { warnings.append("partial_clipping_warning") }
        if context.source.clipping == .clippedUnknownSeverity {
            warnings.append("source_clipped_severity_unknown")
        }
        if context.source.clipping == .severe { warnings.append("source_severely_clipped") }
        return ExperimentalIQQualityEvidence(
            complete: capture.iSamples.count == ExperimentalIQConstants.fftSamples &&
                capture.qSamples.count == ExperimentalIQConstants.fftSamples && context.source.complete,
            finite: finite && context.source.finite,
            sourceClipping: context.source.clipping,
            nominalNyquistSpeedMPH: nyquist, nearNyquist: near,
            integrityFaults: faults, warnings: warnings)
    }

    private func findClubSpeed(_ timeline: [ExperimentalIQWindowEvidence], ballSpeedMPH: Double,
                               ballTimestampMilliseconds: Double, club: ClubProfile?) -> Double? {
        let fallback = timeline.filter {
            $0.direction == "outbound" && $0.timestampMilliseconds <= ballTimestampMilliseconds &&
            $0.speedMPH >= ballSpeedMPH * 0.67 && $0.speedMPH <= ballSpeedMPH * 0.85 &&
            ballTimestampMilliseconds - $0.timestampMilliseconds <= 100 &&
            abs($0.speedMPH - ballSpeedMPH) > 1
        }.max { $0.magnitude < $1.magnitude }?.speedMPH
        let branch = Dictionary(grouping: timeline.filter {
            $0.direction == "outbound" &&
            $0.timestampMilliseconds - ballTimestampMilliseconds >= -30 &&
            $0.timestampMilliseconds - ballTimestampMilliseconds <= 1 &&
            $0.speedMPH > 0 && $0.speedMPH <= 150
        }, by: \ .timestampMilliseconds).compactMap { $0.value.max { $0.speedMPH < $1.speedMPH } }
            .sorted { $0.timestampMilliseconds < $1.timestampMilliseconds }
        guard branch.count >= 3 else { return fallback }
        let clubName = club?.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let isSmoothMergeWedge = club?.category == .wedge &&
            ["sand wedge", "sw", "lob wedge", "lw"].contains(clubName)
        if isSmoothMergeWedge {
            let terminal = branch.filter {
                let relative = $0.timestampMilliseconds - ballTimestampMilliseconds
                return relative >= -2.5 && relative <= 1
            }
            if let picked = quantile(terminal, 0.5) { return picked.speedMPH }
        }
        let tolerance = max(4, ballSpeedMPH * 0.06)
        var onset: Double?
        for pair in zip(branch, branch.dropFirst()) {
            if pair.0.timestampMilliseconds - ballTimestampMilliseconds < -10 { continue }
            if abs(pair.0.speedMPH - ballSpeedMPH) <= tolerance && abs(pair.1.speedMPH - ballSpeedMPH) <= tolerance {
                onset = pair.0.timestampMilliseconds; break
            }
        }
        let onsetTime = onset ?? ballTimestampMilliseconds - 3.2
        let plateau = branch.filter {
            $0.timestampMilliseconds >= onsetTime - 18 && $0.timestampMilliseconds <= onsetTime - 4
        }
        guard let picked = quantile(plateau, 0.70), picked.speedMPH <= ballSpeedMPH * 0.95 else { return fallback }
        return picked.speedMPH
    }

    private func quantile(_ values: [ExperimentalIQWindowEvidence], _ quantile: Double) -> ExperimentalIQWindowEvidence? {
        guard !values.isEmpty else { return nil }
        let sorted = values.map(\ .speedMPH).sorted()
        let position = (Double(sorted.count) - 1) * quantile
        let lower = Int(floor(position)), upper = Int(ceil(position))
        let target = sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
        return values.min {
            let delta = abs($0.speedMPH - target), other = abs($1.speedMPH - target)
            return delta == other ? $0.timestampMilliseconds > $1.timestampMilliseconds : delta < other
        }
    }
}

