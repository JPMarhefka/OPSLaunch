// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchCore
import OPSLaunchRangeRenderSupport

/// Compact landscape shot readout. The primary widget remains in place while
/// the bottom tray reveals only the five secondary values. Snapshot data is
/// immutable, so a new shot updates values without changing drawer state.
struct RangeShotHUD: View {
    let snapshot: RangeHUDSnapshot?
    @Binding var trayPresented: Bool
    /// Production Range passes the shared toolbar geometry; the Scene Lab
    /// keeps the historical 14pt default.
    var topInset: CGFloat = 14
    /// The production header uses a small visual gutter inside the already
    /// safe-area-constrained canvas. Scene Lab keeps its historical 14pt edge.
    var leadingGutter: CGFloat = 14
    /// The expanded tray remains clear of a physical landscape cutout even
    /// when the compact carry card uses a full-bleed overlay.
    var trayLeadingGutter: CGFloat = 14
    var trayTrailingGutter: CGFloat = 14
    var celebrationVisible: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var handleDragInProgress = false

    private let secondaryMetrics: [RangeHUDMetric] = [
        RangeHUDMetric.ballSpeed,
        RangeHUDMetric.spin,
        RangeHUDMetric.apex,
        RangeHUDMetric.smashFactor,
        RangeHUDMetric.launchAngle
    ]

    var body: some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width < 560
            let width = min(196, max(168, narrow ? 184 : proxy.size.width * 0.28))
            // Range's root supplies the safe-area constrained canvas. Keep
            // only the shared visual gutter here; adding proxy.safeAreaInsets
            // again would visibly push the card inward on landscape devices.
            let leadingInset = leadingGutter
            ZStack(alignment: .topLeading) {
                compactWidget(width: width)
                    .padding(.top, max(leadingInset, topInset))
                    .padding(.leading, leadingInset)
                    .zIndex(3)
                // Keep the tray mounted as one composited group. Mounting the
                // glass and its text independently during a move transition
                // lets the text briefly render above the material. The stable
                // group below is clipped by the same frame and only changes
                // its opacity/offset, so the backing glass and labels travel
                // together.
                ZStack(alignment: .bottom) {
                    secondaryTray(narrow: narrow)
                        .padding(.bottom, trayPresented ? 30 : 0)
                        .offset(y: trayPresented ? 0 : 240)
                        .opacity(trayPresented ? 1 : 0)
                        .allowsHitTesting(trayPresented)
                        .accessibilityHidden(!trayPresented)
                    trayHandle
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .compositingGroup()
                .animation(reduceMotion ? nil : .smooth(duration: 0.30), value: trayPresented)
                .zIndex(2)
                if celebrationVisible {
                    Text("Hole in one!")
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 11)
                        .opsRangeGlass(.rounded(18))
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, proxy.safeAreaInsets.top + 74)
                        .accessibilityLabel("Hole in one!")
                        .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                        .zIndex(4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .allowsHitTesting(true)
        .accessibilityElement(children: .contain)
    }

    private func compactWidget(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            metricView(.total, hero: true)
            HStack(alignment: .top, spacing: 10) {
                metricView(.carry, hero: false)
                metricView(.clubSpeed, hero: false)
            }
            if snapshot?.terminalSurface == .water {
                Label("Water", systemImage: "drop.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(red: 0.35, green: 0.72, blue: 1.0))
                    .accessibilityLabel("Terminal result Water")
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(width: width, alignment: .leading)
        .opsRangeGlass(.rounded(15))
        .shadow(color: .black.opacity(0.26), radius: 12, y: 5)
        .accessibilityElement(children: .contain)
    }

    private func metricView(_ metric: RangeHUDMetric, hero: Bool) -> some View {
        let value = readout(metric)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(value.title)
                    .font(.system(size: hero ? 12 : 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if hero {
                    RangeConfidenceBubbles(confidence: value.confidence)
                }
            }
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(value.valueText)
                    .font(.system(size: hero ? 36 : 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Text(value.unit)
                    .font(.system(size: hero ? 13 : 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !hero {
                RangeConfidenceBubbles(confidence: value.confidence)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.title)
        .accessibilityValue(accessibilityValue(for: value))
    }

    private func secondaryTray(narrow: Bool) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12), count: narrow ? 2 : 5), spacing: narrow ? 12 : 8) {
            ForEach(secondaryMetrics, id: \.self) { metric in
                secondaryMetricView(metric)
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 17)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity)
        // Keep a stable opaque token behind the material while the system
        // blur is resolving. The surface and all readings then enter/leave as
        // one mounted composited panel instead of exposing text first.
        .background(RoundedRectangle(cornerRadius: 17, style: .continuous)
            .fill(Color.black.opacity(0.20)))
        .opsRangeGlass(.rounded(17))
        .padding(.leading, trayLeadingGutter)
        .padding(.trailing, trayTrailingGutter)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Additional readings")
    }

    private func secondaryMetricView(_ metric: RangeHUDMetric) -> some View {
        let value = readout(metric)
        return VStack(alignment: .leading, spacing: 3) {
            Text(value.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(value.valueText)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                Text(value.unit)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            RangeConfidenceBubbles(confidence: value.confidence)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.title)
        .accessibilityValue(accessibilityValue(for: value))
    }

    private var trayHandle: some View {
        Button(action: {
            guard !handleDragInProgress else { return }
            toggleTray()
        }) {
            Image(systemName: trayPresented ? "chevron.down" : "chevron.up")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 48, height: 24)
                .opsRangeGlass(.capsule)
                // Keep the full 44pt hit target, but let the collapsed pill
                // sit on the lower lip so it does not cover the projected ball.
                .frame(width: 56, height: 44, alignment: trayPresented ? .center : .bottom)
                .contentShape(Rectangle())
                .offset(y: trayPresented ? 0 : 4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(trayPresented ? "Collapse additional readings" : "Show additional readings")
        .accessibilityValue(trayPresented ? "Expanded" : "Collapsed")
        .accessibilityHint("Keeps the primary readings visible")
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .updating($handleDragInProgress) { _, state, _ in
                    state = true
                }
                .onEnded { value in
                    guard abs(value.translation.height) >= 24 else { return }
                    if value.translation.height < 0 {
                        setTrayPresented(true)
                    } else {
                        setTrayPresented(false)
                    }
                })
    }

    private func readout(_ metric: RangeHUDMetric) -> RangeHUDReadout {
        snapshot?.readout(for: metric) ?? RangeHUDReadout(metric: metric, valueText: "—", state: .absent, confidence: nil)
    }

    private func accessibilityValue(for readout: RangeHUDReadout) -> String {
        let value = readout.valueText == "—" ? "Unavailable" : "\(readout.valueText) \(readout.unit)"
        let state = readout.state == .measured ? "Measured" : readout.state == .estimated ? "Estimated" : readout.state == .invalid ? "Invalid" : "Unavailable"
        let confidence = ConfidenceDots.filled(for: readout.confidence).map { "Confidence \($0) of 3" } ?? "Confidence unavailable"
        return "\(value), \(state), \(confidence)"
    }

    private func toggleTray() {
        setTrayPresented(!trayPresented)
    }

    private func setTrayPresented(_ presented: Bool) {
        guard presented != trayPresented else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.30)) {
            trayPresented = presented
        }
    }
}

private struct RangeConfidenceBubbles: View {
    let confidence: Float?

    var body: some View {
        let filled = ConfidenceDots.filled(for: confidence)
        HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(dotColor(filled: filled, index: index))
                    .frame(width: 6, height: 6)
                    .overlay(Circle().stroke(dotStroke(filled: filled, index: index), lineWidth: 0.75))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityHidden(true)
    }

    private func dotColor(filled: Int?, index: Int) -> Color {
        guard let filled else { return .clear }
        if filled == 0 { return .clear }
        return index < filled ? OPSTheme.ready : .clear
    }

    private func dotStroke(filled: Int?, index: Int) -> Color {
        guard let filled else { return OPSTheme.attention }
        return index < filled ? OPSTheme.ready : Color.primary.opacity(0.38)
    }
}
