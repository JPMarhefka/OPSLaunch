// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchCore

struct BagDistancesView: View {
    @ObservedObject var environment: AppEnvironment
    @State private var expandedClubID: UUID?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var rows: [ClubDistanceRow] { environment.historyAnalytics().bagRows }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SessionScopeControls(environment: environment)
                    .padding(.bottom, 18)
                if rows.isEmpty {
                    ContentUnavailableView("No clubs in the bag", systemImage: "figure.golf",
                                           description: Text("Add an active club to see its distance row."))
                } else {
                    ledgerHeader
                    ForEach(rows) { row in
                        ledgerRow(row)
                    }
                }
            }
            .padding()
        }
        .background(OPSTheme.background)
        .navigationTitle("Bag Distances")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: rows.map(\.id)) { _, ids in
            if let expandedClubID, !ids.contains(expandedClubID) { self.expandedClubID = nil }
        }
    }

    private var ledgerHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("CLUB")
            Spacer()
            Text("AVERAGE CARRY")
        }
        .font(.caption.weight(.bold))
        .tracking(0.8)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
        .padding(.bottom, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Club, average carry")
    }

    @ViewBuilder private func ledgerRow(_ row: ClubDistanceRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard row.carry.mean != nil else { return }
                withAnimation(.snappy) {
                    expandedClubID = expandedClubID == row.id ? nil : row.id
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            ClubIconView(category: row.club.category, size: 18)
                            Text(row.club.displayName)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(expandedClubID == row.id ? OPSTheme.accent : .primary)
                        }
                        Text(sampleCountText(row.carry))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .trailing, spacing: 2) {
                            meanTextView(row)
                            spreadTextView(row)
                        }
                    } else {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            meanTextView(row)
                            spreadTextView(row)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(row.carry.mean == nil)
            .accessibilityLabel(row.club.displayName)
            .accessibilityValue(accessibilityValue(row.carry))

            if expandedClubID == row.id, let mean = row.carry.mean {
                CarryIntervalGraphic(mean: mean, spread: row.carry.sampleSpread)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let gap = row.nextShorterGap, let nextClub = row.nextShorterClub {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down.right")
                        .font(.caption.weight(.bold))
                    Text(String(format: "%.1f yd to %@", gap, nextClub.displayName))
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 11)
                .padding(.leading, 2)
                .accessibilityLabel(String(format: "%.1f yards to %@", gap, nextClub.displayName))
            }
            Divider()
        }
    }

    private func meanText(_ summary: ClubMetricSummary) -> String {
        guard let mean = summary.mean else { return "Unavailable" }
        return String(format: "%.1f yd", mean)
    }

    @ViewBuilder
    private func meanTextView(_ row: ClubDistanceRow) -> some View {
        Text(meanText(row.carry))
            .font(.title3.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(row.carry.mean == nil ? .secondary : (expandedClubID == row.id ? OPSTheme.accent : .primary))
    }

    @ViewBuilder
    private func spreadTextView(_ row: ClubDistanceRow) -> some View {
        if let spread = row.carry.sampleSpread {
            Text(String(format: "± %.1f yd", spread))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        } else if row.carry.mean != nil {
            Text("spread unavailable")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func sampleCountText(_ summary: ClubMetricSummary) -> String {
        if summary.sampleCount == 0 { return "No usable carry" }
        return "\(summary.sampleCount) shot" + (summary.sampleCount == 1 ? "" : "s")
    }

    private func accessibilityValue(_ summary: ClubMetricSummary) -> String {
        guard let mean = summary.mean else { return "Carry unavailable" }
        if let spread = summary.sampleSpread {
            return String(format: "%.1f yards ± %.1f yards, %d samples", mean, spread, summary.sampleCount)
        }
        return String(format: "%.1f yards, spread unavailable, %d sample", mean, summary.sampleCount)
    }
}

private struct CarryIntervalGraphic: View {
    let mean: Double
    let spread: Double?

    var body: some View {
        if let spread, spread > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Text("Typical carry")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                GeometryReader { proxy in
                    let inset: CGFloat = 8
                    let width = max(1, proxy.size.width - inset * 2)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(OPSTheme.divider)
                            .frame(height: 4)
                            .padding(.horizontal, inset)
                        Capsule()
                            .fill(OPSTheme.accent.opacity(0.25))
                            .frame(width: intervalWidth(width), height: 8)
                            .offset(x: inset + intervalOffset(width))
                        endpoint(x: intervalOffset(width), height: 16)
                        endpoint(x: intervalOffset(width) + intervalWidth(width), height: 16)
                        Rectangle()
                            .fill(OPSTheme.accent)
                            .frame(width: 3, height: 22)
                            .offset(x: inset + meanOffset(width))
                    }
                }
                .frame(height: 24)
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "%.1f yd", mean - spread))
                    Spacer()
                    Text(String(format: "mean %.1f yd", mean))
                        .fontWeight(.bold)
                        .foregroundStyle(OPSTheme.accent)
                    Spacer()
                    Text(String(format: "%.1f yd", mean + spread))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(String(format: "Typical carry interval %.1f to %.1f yards, mean %.1f yards", mean - spread, mean + spread, mean))
        } else {
            if spread != nil {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Typical carry")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    GeometryReader { proxy in
                        let inset: CGFloat = 8
                        let width = max(1, proxy.size.width - inset * 2)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(OPSTheme.divider)
                                .frame(height: 4)
                                .padding(.horizontal, inset)
                            Rectangle()
                                .fill(OPSTheme.accent)
                                .frame(width: 3, height: 22)
                                .offset(x: inset + meanOffset(width))
                        }
                    }
                    .frame(height: 24)
                    Text(String(format: "%.1f yd", mean))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(OPSTheme.accent)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(.horizontal, 4)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(String(format: "Typical carry %.1f yards, spread zero", mean))
            } else {
                Text("One usable sample · spread unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 2)
                    .accessibilityLabel("One usable sample, spread unavailable")
            }
        }
    }

    private var bounds: ClosedRange<Double> {
        let padding = max(1, abs(spread ?? 1) * 0.2)
        return (mean - (spread ?? 0) - padding)...(mean + (spread ?? 0) + padding)
    }

    private func fraction(_ value: Double) -> CGFloat {
        CGFloat(min(1, max(0, (value - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound))))
    }

    private func intervalOffset(_ width: CGFloat) -> CGFloat { fraction(mean - (spread ?? 0)) * width }
    private func intervalWidth(_ width: CGFloat) -> CGFloat { max(3, fraction(mean + (spread ?? 0)) * width - intervalOffset(width)) }
    private func meanOffset(_ width: CGFloat) -> CGFloat { fraction(mean) * width }

    private func endpoint(x: CGFloat, height: CGFloat) -> some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.65))
            .frame(width: 1.5, height: height)
            .offset(x: 8 + x)
    }
}
