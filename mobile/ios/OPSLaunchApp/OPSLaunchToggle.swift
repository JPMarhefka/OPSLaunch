// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit

/// A native UISwitch rendered inside an app-controlled interaction surface.
///
/// UISwitch remains the visual renderer, but is passive so UIKit's built-in
/// switch interaction cannot emit feedback after the user disables haptics.
/// The containing UIControl owns tap, horizontal-drag, and accessibility
/// activation and commits only genuine binding changes.
struct OPSLaunchToggle: View {
    let title: String
    @Binding var isOn: Bool
    let haptics: OPSLaunchHaptics

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        HStack(spacing: 12) {
            // The containing UIKit control exposes the full accessible label.
            // Keep the visual title out of VoiceOver's element tree so it is
            // not announced as a duplicate sibling.
            Text(title).accessibilityHidden(true)
            Spacer(minLength: 8)
            OPSLaunchToggleRepresentable(isOn: $isOn, title: title, haptics: haptics,
                                         isEnabled: isEnabled,
                                         layoutDirection: layoutDirection)
                .fixedSize()
        }
        .contentShape(Rectangle())
    }
}

private struct OPSLaunchToggleRepresentable: UIViewRepresentable {
    @Binding var isOn: Bool
    let title: String
    let haptics: OPSLaunchHaptics
    let isEnabled: Bool
    let layoutDirection: LayoutDirection

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> OPSLaunchToggleControl {
        let control = OPSLaunchToggleControl()
        context.coordinator.bind(to: $isOn, haptics: haptics)
        control.onCommit = { [weak coordinator = context.coordinator, weak control] desired in
            guard let coordinator else { return control?.isOn ?? false }
            return coordinator.commit(desired: desired)
        }
        update(control, context: context)
        return control
    }

    func updateUIView(_ uiView: OPSLaunchToggleControl, context: Context) {
        context.coordinator.bind(to: $isOn, haptics: haptics)
        update(uiView, context: context)
    }

    private func update(_ control: OPSLaunchToggleControl, context: Context) {
        control.update(isOn: isOn, title: title, isEnabled: isEnabled,
                       layoutDirection: layoutDirection)
    }

    @MainActor final class Coordinator {
        private var binding: Binding<Bool>?
        private var haptics: OPSLaunchHaptics?

        func bind(to binding: Binding<Bool>, haptics: OPSLaunchHaptics) {
            self.binding = binding
            self.haptics = haptics
        }

        func commit(desired: Bool) -> Bool {
            guard let binding, let haptics else { return desired }
            let previous = binding.wrappedValue
            guard previous != desired else { return previous }

            // Some bindings (Developer Mode) open confirmation UI and leave
            // their value unchanged until a later accepted action. Read back
            // after the setter so cancelled or denied requests stay silent.
            binding.wrappedValue = desired
            let accepted = binding.wrappedValue
            guard accepted != previous else { return accepted }
            haptics.selectionTick()
            return accepted
        }
    }
}

private final class OPSLaunchToggleControl: UIControl, UIGestureRecognizerDelegate {
    private let switchView = UISwitch()
    private let tapRecognizer = UITapGestureRecognizer()
    private let panRecognizer = UIPanGestureRecognizer()

    var onCommit: ((Bool) -> Bool)?
    private(set) var isOn = false
    private var layoutDirection: LayoutDirection = .leftToRight

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        addSubview(switchView)

        // Keep the native switch as a passive, adaptive Liquid Glass-aware
        // renderer. The containing control owns every interaction path.
        switchView.isUserInteractionEnabled = false
        switchView.isAccessibilityElement = false
        switchView.accessibilityElementsHidden = true
        switchView.onTintColor = OPSTheme.accentUIColor

        tapRecognizer.addTarget(self, action: #selector(handleTap))
        panRecognizer.addTarget(self, action: #selector(handlePan(_:)))
        panRecognizer.delegate = self
        addGestureRecognizer(tapRecognizer)
        addGestureRecognizer(panRecognizer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let native = switchView.intrinsicContentSize
        return CGSize(width: max(44, native.width), height: max(44, native.height))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        switchView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        switchView.bounds.size = switchView.intrinsicContentSize
    }

    func update(isOn: Bool, title: String, isEnabled: Bool,
                layoutDirection: LayoutDirection) {
        self.isOn = isOn
        self.layoutDirection = layoutDirection
        semanticContentAttribute = layoutDirection == .leftToRight ? .forceLeftToRight : .forceRightToLeft
        switchView.semanticContentAttribute = semanticContentAttribute
        self.isEnabled = isEnabled
        isUserInteractionEnabled = isEnabled
        switchView.isEnabled = isEnabled
        switchView.setOn(isOn, animated: true)

        accessibilityLabel = title
        updateAccessibilityState()
    }

    func setAcceptedValue(_ accepted: Bool) {
        isOn = accepted
        switchView.setOn(accepted, animated: true)
        updateAccessibilityState()
    }

    private func updateAccessibilityState() {
        accessibilityValue = isOn ? "On" : "Off"
        accessibilityTraits = [.button, .toggleButton]
        if !isEnabled { accessibilityTraits.insert(.notEnabled) }
        accessibilityHint = isEnabled ? "Double-tap to turn \(isOn ? "off" : "on")" : nil
    }

    @objc private func handleTap() {
        guard isUserInteractionEnabled else { return }
        let accepted = onCommit?(!isOn) ?? isOn
        setAcceptedValue(accepted)
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard isUserInteractionEnabled else { return }
        guard recognizer.state == .ended else { return }
        let translation = recognizer.translation(in: self)
        guard abs(translation.x) > abs(translation.y), abs(translation.x) >= 8 else { return }

        let movedRight = translation.x > 0
        let turnsOn = layoutDirection == .leftToRight ? movedRight : !movedRight
        let accepted = onCommit?(turnsOn) ?? isOn
        setAcceptedValue(accepted)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panRecognizer else { return true }
        let velocity = panRecognizer.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y)
    }

    override func accessibilityActivate() -> Bool {
        guard isUserInteractionEnabled else { return false }
        let accepted = onCommit?(!isOn) ?? isOn
        setAcceptedValue(accepted)
        return true
    }
}
