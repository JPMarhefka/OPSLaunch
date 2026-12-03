// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchCore

struct ShotDetailView: View {
    @ObservedObject var environment: AppEnvironment
    let shotID: UUID
    @State private var correcting = false

    private var shot: ShotRecord? { environment.shots.first(where: { $0.id == shotID }) }
    private var club: ClubProfile? { shot.flatMap { value in environment.clubs.first(where: { $0.id == value.clubID }) } }
    private var analytics: ClubAnalyticsResult? {
        guard let clubID = shot?.clubID else { return nil }
        return environment.historyAnalytics(for: clubID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let shot, shot.transport != .simulated || environment.developerMode {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(club?.displayName ?? "Unassigned club").font(.title2.bold())
                        Text(shot.capturedAt.formatted(date: .complete, time: .shortened))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if shot.transport == .simulated && environment.developerMode {
                            Label("Simulation", systemImage: "play.circle").font(.caption).foregroundStyle(OPSTheme.accent)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(OPSTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                    SectionCard("Shot metrics", systemImage: "speedometer") {
                        SavedShotMetricsView(shot: shot, developerMode: environment.developerMode)
                    }

                    SectionCard("Club carry", systemImage: "chart.line.uptrend.xyaxis") {
                        if let analytics, let mean = analytics.summary.mean {
                            Text(analytics.summary.sampleSpread.map { String(format: "%.1f ± %.1f yd", mean, $0) } ?? String(format: "%.1f yd", mean))
                                .font(.title3.weight(.semibold)).monospacedDigit()
                            Text(String(analytics.summary.sampleCount) + " usable carry sample" + (analytics.summary.sampleCount == 1 ? "" : "s"))
                                .font(.caption).foregroundStyle(.secondary)
                            if analytics.carrySamples.count > 1 {
                                Text("Carry consistency uses sample standard deviation.").font(.caption).foregroundStyle(.secondary)
                            }
                            CarryConsistencyView(samples: analytics.carrySamples,
                                                 sampleShotIDs: analytics.carrySampleShotIDs,
                                                 selectedShotID: shot.id)
                        } else {
                            Text(shot.clubID == nil ? "Assign a club to compare this shot with club averages." : "Not enough usable carry data yet.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }

                    if let analytics {
                        SectionCard("Club summary", systemImage: "chart.bar.xaxis") {
                            ClubSummaryMetric(title: "Ball speed", summary: analytics.summary(forMetric: "ballSpeed"), unit: "mph", developerMode: environment.developerMode)
                            ClubSummaryMetric(title: "Club speed", summary: analytics.summary(forMetric: "clubSpeed"), unit: "mph", developerMode: environment.developerMode)
                            ClubSummaryMetric(title: "Smash factor", summary: analytics.summary(forMetric: "smashFactor"), unit: "×", developerMode: environment.developerMode)
                            ClubSummaryMetric(title: "Spin", summary: analytics.summary(forMetric: "spin"), unit: "rpm", developerMode: environment.developerMode)
                        }
                    }

                    Button("Change Club") { correcting = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityHint("Changes the club association for this saved shot")
                } else if shot != nil {
                    ContentUnavailableView("Simulation hidden", systemImage: "eye.slash",
                                           description: Text("Enable Developer Mode to inspect simulated shot details."))
                } else {
                    ContentUnavailableView("Shot unavailable", systemImage: "questionmark.circle", description: Text("This shot may have been cleared."))
                }
            }
            .padding()
        }
        .background(OPSTheme.background)
        .navigationTitle("Shot detail")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $correcting) {
            if let shot { ClubCorrectionView(shot: shot, clubs: environment.clubs) { id in environment.correctClub(shot: shot, to: id); correcting = false } }
        }
    }

}

private struct ClubSummaryMetric: View {
    let title: String
    let summary: ClubMetricSummary
    let unit: String
    let developerMode: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            if let mean = summary.mean {
                Text(String(format: "%.1f %@", mean, unit))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                if let spread = summary.sampleSpread {
                    Text(String(format: "± %.1f", spread))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Unavailable")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
        .overlay(alignment: .bottom) {
            if developerMode {
                Text("n=\(summary.sampleCount)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .offset(y: 13)
            }
        }
        .padding(.vertical, developerMode ? 7 : 4)
    }

    private var accessibilityValue: String {
        guard let mean = summary.mean else { return "Unavailable" }
        let spread = summary.sampleSpread.map { String(format: " ± %.1f", $0) } ?? ""
        return String(format: "%.1f %@%@, %d samples", mean, unit, spread, summary.sampleCount)
    }
}

private struct CarryConsistencyView: View {
    let samples: [Double]
    let sampleShotIDs: [UUID]
    let selectedShotID: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CARRY CONSISTENCY").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            GeometryReader { proxy in
                let bounds = valueBounds
                let usableWidth = max(1, proxy.size.width - 12)
                ZStack(alignment: .leading) {
                    Capsule().fill(OPSTheme.divider).frame(height: 3)
                    ForEach(Array(samples.enumerated()), id: \.offset) { index, value in
                        Circle()
                            .fill(index == selectedIndex ? OPSTheme.accent : OPSTheme.ready)
                            .frame(width: index == selectedIndex ? 12 : 8,
                                   height: index == selectedIndex ? 12 : 8)
                            .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: index == selectedIndex ? 1 : 0))
                            .offset(x: xPosition(value, bounds: bounds, width: usableWidth), y: 0)
                            .accessibilityLabel(index == selectedIndex ? "Selected carry sample" : "Carry sample")
                            .accessibilityValue(String(format: "%.1f yards", value))
                    }
                    if let mean = samples.mean {
                        Rectangle().fill(.primary.opacity(0.7)).frame(width: 2, height: 20)
                            .offset(x: xPosition(mean, bounds: bounds, width: usableWidth), y: 0)
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(height: 26)
            HStack {
                Text(String(format: "%.1f yd", valueBounds.lowerBound))
                Spacer()
                Text(String(format: "%.1f yd", valueBounds.upperBound))
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var valueBounds: ClosedRange<Double> {
        guard let minimum = samples.min(), let maximum = samples.max() else { return 0...1 }
        let padding = max(1, (maximum - minimum) * 0.12)
        return (minimum - padding)...(maximum + padding)
    }

    private var selectedIndex: Int? {
        sampleShotIDs.firstIndex(of: selectedShotID)
    }

    private func xPosition(_ value: Double, bounds: ClosedRange<Double>, width: CGFloat) -> CGFloat {
        guard bounds.upperBound > bounds.lowerBound else { return width / 2 }
        let fraction = (value - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound)
        return CGFloat(min(1, max(0, fraction))) * width
    }
}

private extension Array where Element == Double {
    var mean: Double? {
        guard !isEmpty else { return nil }
        return reduce(0, +) / Double(count)
    }
}
