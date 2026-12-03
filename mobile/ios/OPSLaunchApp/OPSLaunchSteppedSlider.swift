// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import SwiftUI
import UIKit
import OPSLaunchCore

/// A native platform slider with quantized values and app-specific selection
/// feedback for intermediate stepped values.
///
/// UISlider owns the visual appearance, touch arbitration, endpoint feedback,
/// and accessibility traits. The representable only quantizes values and
/// routes accepted user changes through the existing haptic tick policy.
struct OPSLaunchSteppedSlider: View {
    @Binding var value: Double
    let title: String
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let valueFormatter: ((Double) -> String)?
    let haptics: OPSLaunchHaptics

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        OPSLaunchNativeSlider(value: $value,
                              title: title,
                              range: range,
                              step: step,
                              unit: unit,
                              valueFormatter: valueFormatter,
                              haptics: haptics,
                              layoutDirection: layoutDirection,
                              isEnabled: isEnabled)
            .frame(minHeight: 44)
    }
}

private struct OPSLaunchNativeSlider: UIViewRepresentable {
    @Binding var value: Double
    let title: String
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let valueFormatter: ((Double) -> String)?
    let haptics: OPSLaunchHaptics
    let layoutDirection: LayoutDirection
    let isEnabled: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> OPSLaunchUISlider {
        let slider = OPSLaunchUISlider()
        context.coordinator.slider = slider
        slider.addTarget(context.coordinator,
                         action: #selector(Coordinator.valueChanged(_:)),
                         for: .valueChanged)
        slider.onTrackingBegan = { [weak coordinator = context.coordinator] in
            coordinator?.trackingBegan()
        }
        slider.onTrackingEnded = { [weak coordinator = context.coordinator] in
            coordinator?.trackingEnded()
        }
        slider.onAccessibilityAdjustment = { [weak coordinator = context.coordinator] direction in
            coordinator?.accessibilityAdjustment(direction)
        }
        context.coordinator.configure(slider)
        return slider
    }

    func updateUIView(_ slider: OPSLaunchUISlider, context: Context) {
        context.coordinator.parent = self
        context.coordinator.configure(slider)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: OPSLaunchNativeSlider
        weak var slider: OPSLaunchUISlider?
        private var tickPolicy: SteppedHapticTickPolicy
        private var isTracking = false

        init(parent: OPSLaunchNativeSlider) {
            self.parent = parent
            tickPolicy = SteppedHapticTickPolicy()
            super.init()
        }

        func configure(_ slider: OPSLaunchUISlider) {
            self.slider = slider
            let index = index(for: parent.value)
            let quantizedValue = value(for: index)

            slider.minimumValue = Float(parent.range.lowerBound)
            slider.maximumValue = Float(parent.range.upperBound)
            slider.tintColor = OPSTheme.accentUIColor
            slider.minimumTrackTintColor = OPSTheme.accentUIColor
            slider.maximumTrackTintColor = nil
            slider.semanticContentAttribute = parent.layoutDirection == .rightToLeft
                ? .forceRightToLeft
                : .forceLeftToRight
            slider.isEnabled = parent.isEnabled
            slider.accessibilityLabel = parent.title
            slider.accessibilityValue = formattedValue(quantizedValue)

            // A binding refresh is always silent. A user event updates the
            // policy before SwiftUI calls back through this method, so this
            // reset only handles external reads, resets, and persistence.
            if tickPolicy.currentValue == nil {
                tickPolicy.begin(value: index)
            } else if tickPolicy.currentValue != index {
                tickPolicy.reset(value: index)
            }

            if abs(slider.value - Float(quantizedValue)) > .ulpOfOne {
                slider.setValue(Float(quantizedValue), animated: false)
            }
        }

        func trackingBegan() {
            guard parent.isEnabled else { return }
            isTracking = true
            // Prepare before UISlider's superclass tracking begins. UIKit may
            // emit its first native value event as part of that transition.
            parent.haptics.prepareSelection()
        }

        func trackingEnded() {
            isTracking = false
        }

        @objc func valueChanged(_ slider: UISlider) {
            applyUserIndex(index(for: Double(slider.value)), source: .control)
        }

        func accessibilityAdjustment(_ direction: Int) {
            guard parent.isEnabled else { return }
            applyUserIndex(index(for: parent.value) + direction, source: .accessibility)
        }

        private enum UserAdjustmentSource {
            case control
            case accessibility
        }

        private func applyUserIndex(_ requestedIndex: Int, source: UserAdjustmentSource) {
            guard parent.isEnabled else { return }
            let currentIndex = index(for: parent.value)
            let nextIndex = min(stepCount, max(0, requestedIndex))
            let nextValue = value(for: nextIndex)
            slider?.setValue(Float(nextValue), animated: false)
            slider?.accessibilityValue = formattedValue(nextValue)
            guard currentIndex != nextIndex else { return }

            let shouldTick = tickPolicy.observe(value: nextIndex,
                                                at: ProcessInfo.processInfo.systemUptime)
            parent.value = nextValue

            switch source {
            case .control:
                // UISlider supplies the native endpoint response. The app
                // driver only fills in intermediate stepped values.
                if shouldTick && nextIndex > 0 && nextIndex < stepCount {
                    parent.haptics.selectionTick()
                }
            case .accessibility:
                // VoiceOver adjustments are explicit app step actions, so a
                // changed endpoint receives one app selection tick as well.
                if shouldTick {
                    parent.haptics.selectionTick()
                }
            }
        }

        private var stepCount: Int {
            guard parent.step > 0 else { return 0 }
            return max(0, Int(((parent.range.upperBound - parent.range.lowerBound) / parent.step).rounded()))
        }

        private func index(for value: Double) -> Int {
            guard parent.step > 0 else { return 0 }
            let raw = Int(((value - parent.range.lowerBound) / parent.step).rounded())
            return min(stepCount, max(0, raw))
        }

        private func value(for index: Int) -> Double {
            parent.range.lowerBound + Double(min(stepCount, max(0, index))) * parent.step
        }

        private func formattedValue(_ value: Double) -> String {
            if let valueFormatter = parent.valueFormatter {
                return valueFormatter(value)
            }
            let number = parent.step < 1
                ? String(format: "%.1f", value)
                : String(format: "%.0f", value)
            return parent.unit.isEmpty ? number : "\(number) \(parent.unit)"
        }
    }
}

/// UISlider's standard rendering automatically adopts the current system
/// control shape and material, including Liquid Glass on newer SDKs. These
/// callbacks are deliberately limited to interaction state and accessibility
/// step routing; no track or thumb geometry is customized.
private final class OPSLaunchUISlider: UISlider {
    var onTrackingBegan: (() -> Void)?
    var onTrackingEnded: (() -> Void)?
    var onAccessibilityAdjustment: ((Int) -> Void)?

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        onTrackingBegan?()
        let started = super.beginTracking(touch, with: event)
        if !started {
            onTrackingEnded?()
        }
        return started
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        defer { onTrackingEnded?() }
        super.endTracking(touch, with: event)
    }

    override func cancelTracking(with event: UIEvent?) {
        defer { onTrackingEnded?() }
        super.cancelTracking(with: event)
    }

    override func accessibilityIncrement() {
        onAccessibilityAdjustment?(1)
    }

    override func accessibilityDecrement() {
        onAccessibilityAdjustment?(-1)
    }
}
