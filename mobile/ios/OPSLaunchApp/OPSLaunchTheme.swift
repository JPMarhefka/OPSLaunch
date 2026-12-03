// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit
import CoreImage
import OPSLaunchCore

enum OPSLaunchAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var uiUserInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum OPSTheme {
    /// Shared brand orange sampled from the approved OPSLaunch mark.
    static let accentUIColor = UIColor(named: "AccentColor") ??
        UIColor(red: 254.0 / 255.0, green: 101.0 / 255.0, blue: 4.0 / 255.0, alpha: 1)
    static let accent = Color("AccentColor")
    static let ready = Color(red: 0.10, green: 0.62, blue: 0.30)
    static let processing = Color.blue
    static let attention = Color.red
    /// Shared adaptive background used by the launch screen and app content.
    static let background = Color("OPSLaunchLaunchBackground")
    static let surface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.105, green: 0.12, blue: 0.135, alpha: 1)
            : UIColor.white
    })
    static let surfaceRaised = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.14, green: 0.155, blue: 0.17, alpha: 1)
            : UIColor(red: 0.985, green: 0.985, blue: 0.98, alpha: 1)
    })
    static let divider = Color.primary.opacity(0.14)
    static let muted = Color.secondary
}

extension View {
    /// Uses Liquid Glass where the SDK provides it and a material fallback on
    /// the app's iOS 17 deployment target. This is reserved for controls.
    @ViewBuilder
    func opsGlassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: .capsule)
        } else {
            background(.thinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }

    @ViewBuilder
    func opsGlassRounded(_ radius: CGFloat = 16) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: .rect(cornerRadius: radius))
        } else {
            background(.thinMaterial, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }

    /// Shared Range-only glass treatment. It follows the app appearance
    /// environment, keeps semantic tints limited to status controls, and
    /// falls back to an opaque tokenized surface when transparency is reduced.
    @ViewBuilder
    func opsRangeGlass(_ shape: OPSRangeGlassShape, tint: Color? = nil) -> some View {
        modifier(OPSRangeGlassModifier(shape: shape, tint: tint))
    }
}

enum OPSRangeGlassShape {
    case capsule
    case rounded(CGFloat)
}

private struct OPSRangeGlassModifier: ViewModifier {
    let shape: OPSRangeGlassShape
    let tint: Color?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var tintOpacity: Double { colorScheme == .dark ? 0.13 : 0.10 }
    private var outline: Color { colorScheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.16) }

    func body(content: Content) -> some View {
        switch shape {
        case .capsule:
            apply(Capsule(), to: content)
        case .rounded(let radius):
            apply(RoundedRectangle(cornerRadius: radius, style: .continuous), to: content)
        }
    }

    @ViewBuilder
    private func apply<S: InsettableShape>(_ shape: S, to content: Content) -> some View {
        content
            .background {
                ZStack {
                    if reduceTransparency {
                        shape.fill(OPSTheme.surfaceRaised)
                    } else {
                        shape.fill(.thinMaterial)
                    }
                    if let tint {
                        shape.fill(tint.opacity(tintOpacity))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(outline, lineWidth: 1)
            }
    }
}

/// Applies the app-only appearance choice to the UIKit scene window. SwiftUI's
/// preferredColorScheme controls view environments, while this bridge also
/// keeps UIKit-hosted sheets and the full-screen Range presenter consistent.
struct OPSAppearanceBridge: UIViewRepresentable {
    let appearance: OPSLaunchAppearance

    func makeUIView(context: Context) -> AppearanceProxyView {
        AppearanceProxyView(style: appearance.uiUserInterfaceStyle)
    }

    func updateUIView(_ view: AppearanceProxyView, context: Context) {
        view.style = appearance.uiUserInterfaceStyle
    }
}

final class AppearanceProxyView: UIView {
    var style: UIUserInterfaceStyle {
        didSet { window?.overrideUserInterfaceStyle = style }
    }

    init(style: UIUserInterfaceStyle) {
        self.style = style
        super.init(frame: .zero)
        isHidden = true
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window?.overrideUserInterfaceStyle = style
    }
}

struct OPSLaunchWordmarkView: View {
    var width: CGFloat = 160
    var height: CGFloat = 22
    var color: Color = .primary

    var body: some View {
        if let image = OPSMonochromeMask.image(named: "OPSLaunchWordmark") {
            Image(uiImage: image).renderingMode(.template).resizable().scaledToFill()
                .frame(width: width, height: height).clipped()
                .foregroundStyle(color)
                .accessibilityLabel("OPSLaunch")
                .accessibilityAddTraits(.isHeader)
        } else {
            EmptyView().accessibilityLabel("OPSLaunch")
        }
    }
}

private enum OPSMonochromeMask {
    private static let context = CIContext(options: nil)
    private static let cache = NSCache<NSString, UIImage>()

    static func image(named name: String) -> UIImage? {
        if let cached = cache.object(forKey: name as NSString) { return cached }
        guard let source = UIImage(named: name), let input = CIImage(image: source),
              let invert = CIFilter(name: "CIColorInvert"), let alphaMask = CIFilter(name: "CIMaskToAlpha") else { return nil }
        invert.setValue(input, forKey: kCIInputImageKey)
        guard let inverted = invert.outputImage else { return nil }
        alphaMask.setValue(inverted, forKey: kCIInputImageKey)
        guard let output = alphaMask.outputImage, let cgImage = context.createCGImage(output, from: output.extent) else { return nil }
        let masked = UIImage(cgImage: cgImage, scale: source.scale, orientation: source.imageOrientation)
        cache.setObject(masked, forKey: name as NSString)
        return masked
    }
}

enum ClubIconKind {
    case driver
    case iron
    case putter
    case neutral

    init(category: ClubCategory?) {
        switch category {
        case .wood: self = .driver
        case .iron, .wedge: self = .iron
        case .putter: self = .putter
        default: self = .neutral
        }
    }
}

struct ClubIconView: View {
    let category: ClubCategory?
    var size: CGFloat = 19

    private var kind: ClubIconKind { ClubIconKind(category: category) }
    private var assetName: String? {
        switch kind {
        case .driver: return "OPSLaunchClubDriver"
        case .iron: return "OPSLaunchClubIron"
        case .putter: return "OPSLaunchClubPutter"
        case .neutral: return nil
        }
    }

    var body: some View {
        Group {
            switch kind {
            case .driver, .iron, .putter:
                if let assetName, let image = OPSMonochromeMask.image(named: assetName) {
                    Image(uiImage: image).renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(Color.primary)
                }
            case .neutral:
                Image(systemName: "figure.golf")
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
