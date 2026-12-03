// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchCore

struct ConfidenceDotsView: View {
    let confidence: Float?
    var compact = false
    var body: some View {
        let filled = ConfidenceDots.filled(for: confidence)
        HStack(spacing: compact ? 4 : 7) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .strokeBorder(filled == nil ? Color.red : (index < (filled ?? 0) ? OPSTheme.ready : Color.secondary.opacity(0.55)), lineWidth: 1.5)
                    .background(Circle().fill(filled != nil && index < (filled ?? 0) ? OPSTheme.ready : .clear))
                    .frame(width: compact ? 7 : 10, height: compact ? 7 : 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(filled.map { "Confidence \($0) of 3" } ?? "Confidence unavailable")
    }
}

/// The saved-shot projection deliberately reads only values retained on the
/// record. It never re-runs the launch pipeline, which keeps legacy shots and
/// fallback estimates honest about what was actually stored.
enum SavedShotMetricAdapter {
    static func flightMetrics(for shot: ShotRecord) -> [String: MetricValue] {
        var values: [String: MetricValue] = [:]
        let trajectory = shot.trajectoryAnalysis

        if let trajectory, finiteNonnegative(trajectory.carryYards) {
            values["carry"] = MetricValue(value: trajectory.carryYards,
                                          unit: "yd", source: "model",
                                          validity: .estimated,
                                          reason: trajectory.modelVersion,
                                          confidence: finiteConfidence(trajectory.confidence),
                                          kind: "ESTIMATED")
        } else if let fallback = shot.carryFallbackEstimate,
                  finiteNonnegative(fallback.carryYards) {
            values["carry"] = MetricValue(value: fallback.carryYards,
                                          unit: "yd", source: fallback.source,
                                          validity: .estimated,
                                          reason: fallback.modelVersion,
                                          confidence: finiteConfidence(fallback.confidence),
                                          kind: "ESTIMATED")
        } else {
            values["carry"] = .absent(unit: "yd", reason: "not_stored", kind: "ESTIMATED")
        }

        if let total = trajectory?.totalYards, finiteNonnegative(total) {
            values["total"] = MetricValue(value: total, unit: "yd", source: "model",
                                          validity: .estimated,
                                          reason: trajectory?.modelVersion,
                                          confidence: trajectory.flatMap { finiteConfidence($0.confidence) },
                                          kind: "ESTIMATED")
        } else {
            // Total has no fallback equivalent. A legacy shot must remain
            // visibly unavailable instead of implying a recalculation.
            values["total"] = .absent(unit: "yd", reason: "not_stored", kind: "ESTIMATED")
        }

        if let apex = trajectory?.apexYards, finiteNonnegative(apex), apex.isFinite {
            values["apex"] = MetricValue(value: apex * 3.0, unit: "ft", source: "model",
                                         validity: .estimated,
                                         reason: trajectory?.modelVersion,
                                         confidence: trajectory.flatMap { finiteConfidence($0.confidence) },
                                         kind: "ESTIMATED")
        } else {
            values["apex"] = .absent(unit: "ft", reason: "not_stored", kind: "ESTIMATED")
        }

        if let flightTime = trajectory?.flightTimeSeconds, finiteNonnegative(flightTime) {
            values["flightTime"] = MetricValue(value: flightTime, unit: "s", source: "model",
                                                validity: .estimated,
                                                reason: trajectory?.modelVersion,
                                                confidence: trajectory.flatMap { finiteConfidence($0.confidence) },
                                                kind: "ESTIMATED")
        }

        let storedAngle = shot.verticalLaunchEstimate ?? trajectory?.verticalLaunchEstimate
        if let storedAngle, storedAngle.degrees.isFinite {
            values["verticalLaunch"] = MetricValue(value: storedAngle.degrees, unit: "°",
                                                    source: storedAngle.source.rawValue,
                                                    validity: .estimated,
                                                    reason: storedAngle.modelVersion,
                                                    confidence: finiteConfidence(storedAngle.confidence),
                                                    kind: "ESTIMATED")
        } else {
            values["verticalLaunch"] = .absent(unit: "°", reason: "not_stored", kind: "ESTIMATED")
        }
        return values
    }

    private static func finiteNonnegative(_ value: Double) -> Bool {
        value.isFinite && value >= 0
    }

    private static func finiteConfidence(_ value: Double) -> Float? {
        guard value.isFinite else { return nil }
        return Float(value)
    }
}

private struct PortraitMetricCell: View {
    let title: String
    let metric: MetricValue
    let metricID: UInt16?
    var hero = false
    var compact = false
    var showConfidence = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var regularValueSize: CGFloat = 27
    @ScaledMetric(relativeTo: .largeTitle) private var heroValueSize: CGFloat = 56

    private var valueText: String {
        if let metricID { return MetricPresentation.primaryValue(for: metric, metricID: metricID) }
        guard metric.present, metric.validity != .absent, metric.validity != .invalid,
              let value = metric.value, value.isFinite else { return metric.validity == .invalid ? "Invalid" : "—" }
        if metric.unit == "s" { return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value) }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private var displayUnit: String { metric.unit == "ratio" ? "×" : metric.unit }

    private var stateText: String? {
        if metric.reason == "flight_processing" { return "Calculating…" }
        let state = MetricPresentation.stateText(for: metric)
        guard state != "Measured", state != "Derived",
              state != "Estimated" else { return nil }
        return state
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 7) {
            Text(title.uppercased())
                .font(labelFont)
                .tracking(compact ? 0.2 : 0.45)
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 1) { valueTextView; unitText }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: compact ? 3 : 5) { valueTextView; unitText }
                    VStack(alignment: .leading, spacing: 1) { valueTextView; unitText }
                }
            }
            if showConfidence { ConfidenceDotsView(confidence: metric.confidence, compact: compact || dynamicTypeSize.isAccessibilitySize) }
            if let stateText {
                Text(stateText)
                    .font(stateFont)
                    .foregroundStyle(metric.validity == .invalid ? .red : metric.validity == .estimated ? OPSTheme.accent : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, hero ? 16 : compact ? 6 : 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
    }

    private var valueTextView: some View {
        Text(valueText)
            .font(.system(size: hero ? heroValueSize : compact ? regularValueSize * 0.78 : regularValueSize,
                          weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .allowsTightening(true)
            .minimumScaleFactor(hero ? 0.45 : 0.55)
    }

    private var labelFont: Font {
        if hero { return .subheadline.weight(.semibold) }
        return (compact ? Font.caption2 : Font.caption).weight(.semibold)
    }

    private var stateFont: Font {
        (compact ? Font.caption2 : Font.caption).weight(.semibold)
    }

    private var unitText: some View {
        Text(displayUnit)
            .font((compact ? Font.caption2 : Font.caption).weight(.semibold))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var accessibilityValue: String {
        var result = [valueText, displayUnit]
        if let stateText { result.append(stateText) }
        else {
            let underlyingState = metric.reason == "flight_processing" ? "Calculating…" : MetricPresentation.stateText(for: metric)
            if underlyingState != "Measured", underlyingState != "Derived" { result.append(underlyingState) }
        }
        if showConfidence {
            result.append(ConfidenceDots.filled(for: metric.confidence).map { "confidence \($0) of 3" } ?? "confidence unavailable")
        }
        return result.joined(separator: ", ")
    }
}

struct PortraitMetricGrid: View {
    let entries: [(title: String, metric: MetricValue, metricID: UInt16?)]
    var compact = false
    /// Compact grids normally omit dots to keep history cards small. Result
    /// presentations opt back in so estimated values retain their confidence
    /// signal even after the repeated state labels are removed.
    var showConfidence: Bool? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    PortraitMetricCell(title: entry.title, metric: entry.metric, metricID: entry.metricID,
                                       compact: compact,
                                       showConfidence: showConfidence ?? !compact)
                        .padding(.horizontal, compact ? 0 : 8)
                    if index < entries.count - 1 { Rectangle().fill(OPSTheme.divider).frame(height: 1) }
                }
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 92 : 106, maximum: compact ? 170 : 190), spacing: compact ? 8 : 10)], spacing: compact ? 2 : 4) {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    PortraitMetricCell(title: entry.title, metric: entry.metric, metricID: entry.metricID,
                                       compact: compact,
                                       showConfidence: showConfidence ?? !compact)
                }
            }
        }
    }
}

private struct PortraitDiagnosticsView: View {
    let entries: [(title: String, detail: String)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Developer diagnostics").font(.headline)
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(wrappable(entry.detail))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    }

    private func wrappable(_ text: String) -> String {
        text.replacingOccurrences(of: "_", with: "_\u{200B}")
            .replacingOccurrences(of: ":", with: ":\u{200B}")
            .replacingOccurrences(of: "-", with: "-\u{200B}")
    }
}

private struct PortraitResultMetricsView: View {
    let metrics: [String: MetricValue]
    let flightMetrics: [String: MetricValue]
    let developerMode: Bool
    var speedPairingWarning = false
    var heading: LocalizedStringKey = "Flight estimates"
    var showsImpactTimeInGrid = true
    var pendingStatus: String? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var supportingEntries: [(title: String, metric: MetricValue, metricID: UInt16?)] {
        var entries: [(title: String, metric: MetricValue, metricID: UInt16?)] = [
            rawEntry(id: 2), rawEntry(id: 1), rawEntry(id: 5), rawEntry(id: 3)
        ]
        entries.append(contentsOf: lowerFlightEntries)
        if developerMode && showsImpactTimeInGrid { entries.append(rawEntry(id: 4)) }
        return entries
    }

    private var totalEntry: (title: String, metric: MetricValue, metricID: UInt16?) {
        ("Total", flightMetrics["total"] ?? .absent(unit: "yd", reason: "not_available", kind: "ESTIMATED"), nil)
    }

    private var lowerFlightEntries: [(title: String, metric: MetricValue, metricID: UInt16?)] {
        var entries: [(title: String, metric: MetricValue, metricID: UInt16?)] = [
            ("Apex", flightMetrics["apex"] ?? .absent(unit: "ft", reason: "not_available", kind: "ESTIMATED"), nil),
            ("Vertical Launch", flightMetrics["verticalLaunch"] ?? .absent(unit: "°", reason: "not_available", kind: "ESTIMATED"), nil)
        ]
        if let flightTime = flightMetrics["flightTime"] { entries.append(("Flight Time", flightTime, nil)) }
        return entries
    }

    private var carryMetric: some View {
        PortraitMetricCell(title: "Carry",
                           metric: flightMetrics["carry"] ?? .absent(unit: "yd", reason: "not_available", kind: "ESTIMATED"),
                           metricID: nil, compact: true)
    }

    private var totalMetric: some View {
        PortraitMetricCell(title: "Total",
                           metric: totalEntry.metric,
                           metricID: totalEntry.metricID, hero: true)
            .layoutPriority(1)
    }

    @ViewBuilder private var distanceMetrics: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                totalMetric
                carryMetric
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                totalMetric
                Divider()
                    .frame(maxHeight: 72)
                carryMetric
                    .frame(width: 82, alignment: .leading)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if speedPairingWarning {
                Label("Ball and club speeds are outside the typical pairing range. Review both readings; this does not identify which is incorrect.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(heading).font(.headline)
            distanceMetrics
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(OPSTheme.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            flightProvenance
                .padding(.horizontal, 2)
            PortraitMetricGrid(entries: supportingEntries,
                               compact: true,
                               showConfidence: true)
            Text("More filled circles indicate greater confidence. Red circles mean confidence is unavailable.")
                .font(.footnote).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.top, 1)
            if developerMode {
                PortraitDiagnosticsView(entries: diagnosticEntries)
            }
        }
    }

    @ViewBuilder private var flightProvenance: some View {
        if let carry = flightMetrics["carry"], carry.source == "club_speed_prior" {
            Label("Fallback estimate", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
        } else if let source = flightMetrics["carry"]?.source,
                  source != "NONE", source != "experimental_iq" {
            Text(source == "model" ? "Trajectory model estimate" : "Source: \(source)")
                .font(.caption).foregroundStyle(.secondary)
        } else if let pendingStatus {
            Label(pendingStatus, systemImage: "bolt.horizontal.circle.fill")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func rawEntry(id: UInt16) -> (title: String, metric: MetricValue, metricID: UInt16?) {
        let definition = MetricPresentation.definition(for: id)!
        return (definition.title, metrics["metric_\(id)"] ?? .absent(unit: definition.unit, reason: "not_reported"), id)
    }

    private var diagnosticEntries: [(title: String, detail: String)] {
        let raw = MetricPresentation.definitions.map { definition in
            let metric = metrics["metric_\(definition.id)"] ?? .absent(unit: definition.unit, reason: "not_reported")
            let unit = definition.unit == "ratio" ? "×" : definition.unit
            return (definition.title,
                    "\(MetricPresentation.primaryValue(for: metric, metricID: definition.id)) \(unit) · \(MetricPresentation.detailText(for: metric))")
        }
        let flight = ["carry", "total", "apex", "verticalLaunch", "flightTime"].compactMap { id -> (String, String)? in
            guard let metric = flightMetrics[id] else { return nil }
            let title: String = switch id {
            case "carry": "Carry"
            case "total": "Total"
            case "apex": "Apex"
            case "verticalLaunch": "Vertical Launch"
            default: "Flight Time"
            }
            return (title, MetricPresentation.detailText(for: metric))
        }
        return raw + flight
    }
}

struct SavedShotMetricsView: View {
    let shot: ShotRecord
    let developerMode: Bool

    var body: some View {
        PortraitResultMetricsView(
            metrics: shot.measurements.metrics,
            flightMetrics: SavedShotMetricAdapter.flightMetrics(for: shot),
            developerMode: developerMode,
            speedPairingWarning: SpeedAssociationQuality.assess(shot.measurements.metrics) == .outsideTypicalRange)
    }
}

struct MetricTileView: View {
    let definition: MetricPresentation.Definition
    let metric: MetricValue
    var hero = false
    var developerMode = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var stateText: String? {
        let text = MetricPresentation.stateText(for: metric)
        // Staging keeps the persistent Estimated provenance visible on raw
        // readings while the portrait flight cells suppress only duplicate
        // generic state rows.
        return developerMode || !["Measured", "Derived"].contains(text) ? text : nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(definition.title.uppercased())
                .font(hero ? .subheadline.weight(.semibold) : .caption.weight(.semibold))
                .tracking(0.45)
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .frame(minHeight: hero || dynamicTypeSize.isAccessibilitySize ? nil : 34, alignment: .top)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(MetricPresentation.primaryValue(for: metric, metricID: definition.id))
                    .font(hero ? .system(size: 80, weight: .bold, design: .rounded) : .title2.weight(.bold))
                    .monospacedDigit()
                    .minimumScaleFactor(hero ? 0.62 : 0.75)
                Text(definition.unit == "ratio" ? "×" : definition.unit)
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            ConfidenceDotsView(confidence: metric.confidence)
            if let stateText { Text(stateText).font(.caption.weight(.semibold)).foregroundStyle(stateColor) }
            if developerMode { Text(MetricPresentation.detailText(for: metric)).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, hero ? 18 : 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(definition.title)
        .accessibilityValue(accessibilityValue)
    }
    private var accessibilityValue: String {
        var values = [MetricPresentation.primaryValue(for: metric, metricID: definition.id), definition.unit]
        if let stateText { values.append(stateText) }
        values.append(ConfidenceDots.filled(for: metric.confidence).map { "confidence \($0) of 3" } ?? "confidence unavailable")
        if developerMode { values.append(MetricPresentation.detailText(for: metric)) }
        return values.joined(separator: ", ")
    }
    private var stateColor: Color {
        switch metric.validity { case .invalid: return .red; case .absent: return .secondary; case .estimated: return OPSTheme.accent; case .valid: return OPSTheme.ready }
    }
}

struct CurrentShotMetricsView: View {
    let shot: ShotCard?
    var speedPreview: StatusSpeedPreview? = nil
    var derivedMetrics: [String: MetricValue] = [:]
    var pendingStatus: String? = nil
    var developerMode = false
    var isProcessing = false
    var emptyTitle = "Ready for your next shot"
    var emptyDescription = "Your accepted metrics will appear here after capture."

    var body: some View {
        Group {
            if let speedPreview {
                ProcessingSpeedPreviewView(preview: speedPreview,
                                           developerMode: developerMode)
            } else if let shot {
                PortraitResultMetricsView(metrics: shot.metrics,
                                          flightMetrics: derivedMetrics,
                                          developerMode: developerMode,
                                          speedPairingWarning: SpeedAssociationQuality.assess(shot.metrics) == .outsideTypicalRange,
                                          heading: "Flight Metrics",
                                          showsImpactTimeInGrid: false,
                                          pendingStatus: pendingStatus)
            } else {
                ContentUnavailableView {
                    Label(isProcessing ? "Processing shot" : emptyTitle, systemImage: isProcessing ? "hourglass" : "scope")
                } description: {
                    Text(isProcessing ? "Waiting for this shot’s result." : emptyDescription)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .background(OPSTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct ProcessingSpeedPreviewView: View {
    let preview: StatusSpeedPreview
    let developerMode: Bool

    var body: some View {
        // Reuse the completed Flight Metrics card in both modes so Total,
        // Carry, and supporting values never jump between layouts. Only
        // current-shot speed values are populated; flight values remain
        // explicitly pending and cannot inherit the prior shot.
        PortraitResultMetricsView(metrics: previewMetrics,
                                  flightMetrics: pendingFlightMetrics,
                                  developerMode: developerMode,
                                  heading: "Flight Metrics",
                                  showsImpactTimeInGrid: false,
                                  pendingStatus: "Speed ready · flight processing")
    }

    private var previewEntries: [(title: String, metric: MetricValue, metricID: UInt16?)] {
        [
            ("Club Speed", preview.clubSpeedMPH.map { speedMetric($0) } ?? .absent(unit: "mph", reason: "not_available"), 2),
            ("Ball Speed", speedMetric(preview.ballSpeedMPH), 1),
            ("Smash Factor", preview.smashFactor.map { ratioMetric($0) } ?? .absent(unit: "ratio", reason: "not_available"), 3)
        ]
    }

    private var previewMetrics: [String: MetricValue] {
        Dictionary(uniqueKeysWithValues: previewEntries.map { ("metric_\($0.metricID!)", $0.metric) })
    }

    private var pendingFlightMetrics: [String: MetricValue] {
        [
            "carry": pendingMetric(unit: "yd"),
            "total": pendingMetric(unit: "yd"),
            "apex": pendingMetric(unit: "ft"),
            "verticalLaunch": pendingMetric(unit: "°")
        ]
    }

    private func speedMetric(_ value: Double) -> MetricValue {
        MetricValue(value: value, unit: "mph", source: sourceName,
                    validity: .valid, reason: "speed_ready", kind: "DERIVED_MEASUREMENT")
    }

    private func ratioMetric(_ value: Double) -> MetricValue {
        MetricValue(value: value, unit: "ratio", source: smashSourceName,
                    validity: .valid, reason: "speed_ready", kind: "DERIVED_MEASUREMENT")
    }

    private func pendingMetric(unit: String) -> MetricValue {
        .absent(unit: unit, reason: "flight_processing", kind: "ESTIMATED")
    }

    private var sourceName: String {
        switch preview.source {
        case 1: return "ops243_sz"
        case 2: return "ops243_iq"
        default: return "unknown"
        }
    }

    private var smashSourceName: String {
        sourceName == "ops243_sz" ? "sz_derived" : sourceName
    }
}

struct MetricGridView: View {
    let metrics: [String: MetricValue]
    var developerMode = false
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) {
            ForEach(MetricPresentation.definitions.filter { developerMode || $0.id != 4 }) { definition in
                MetricTileView(definition: definition, metric: metrics["metric_\(definition.id)"] ?? .absent(unit: definition.unit, reason: "not_reported"), developerMode: developerMode)
            }
        }
    }
}

struct ShotMetricsCard: View {
    let shot: ShotCard
    var compact = false
    var developerMode = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text(compact ? "Shot \(shot.sequence)" : "Latest shot").font(compact ? .headline : .title2.bold()); Spacer(); Text("\(shot.timestampUS / 1_000_000, specifier: "%.0f")").font(.caption).foregroundStyle(.secondary) }
            MetricGridView(metrics: shot.metrics, developerMode: developerMode)
        }.padding(16).background(OPSTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct SectionCard<Content: View>: View {
    let title: String; let systemImage: String; @ViewBuilder let content: Content
    init(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) { self.title = title; self.systemImage = systemImage; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { Label(title, systemImage: systemImage).font(.headline); content }
            .padding(16).background(OPSTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(OPSTheme.divider, lineWidth: 1))
    }
}

struct RangeMetricRow: View {
    let definition: MetricPresentation.Definition
    let metric: MetricValue
    var developerMode = false
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 0 : 2) {
            Text(definition.title.uppercased())
                .font((compact ? Font.caption2 : Font.caption).weight(.semibold))
                .tracking(compact ? 0.2 : 0.35)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: compact ? 3 : 5) {
                Text(MetricPresentation.primaryValue(for: metric, metricID: definition.id))
                    .font((compact ? Font.headline : Font.title2).weight(.bold))
                    .monospacedDigit()
                Text(definition.unit == "ratio" ? "×" : definition.unit)
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(.secondary)
            }
            ConfidenceDotsView(confidence: metric.confidence, compact: compact)
            let state = MetricPresentation.stateText(for: metric)
            if developerMode || !["Measured", "Derived"].contains(state) {
                Text(state)
                    .font((compact ? Font.caption2 : Font.caption2).weight(.semibold))
                    .foregroundStyle(metric.validity == .invalid ? .red : .secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(definition.title)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        var values = [MetricPresentation.primaryValue(for: metric, metricID: definition.id), displayUnit]
        let state = MetricPresentation.stateText(for: metric)
        if developerMode || !["Measured", "Derived"].contains(state) { values.append(state) }
        values.append(ConfidenceDots.filled(for: metric.confidence).map { "confidence \($0) of 3" } ?? "confidence unavailable")
        return values.joined(separator: ", ")
    }

    private var displayUnit: String { definition.unit == "ratio" ? "×" : definition.unit }
}
