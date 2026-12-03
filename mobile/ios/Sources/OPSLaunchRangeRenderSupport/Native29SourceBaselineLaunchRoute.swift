// SPDX-License-Identifier: AGPL-3.0-or-later

/// The source-baseline launch route is selected only by a DEBUG app entry
/// point. Keeping its parser in the support module makes the argument
/// contract testable without constructing SwiftUI or RealityKit.
public enum Native29SourceBaselineLaunchRoute: Equatable, Sendable {
    case ordinary
    case baseline(autoCapture: Bool)
#if DEBUG
    case rawGeometry
    /// A DEBUG-only, source-free Water2 attribute association probe.  It is
    /// deliberately separate from the GN234 baseline and raw geometry routes.
    case waterUVProbe(autoCapture: Bool)
    /// A DEBUG-only generated ARView callback witness.  It never loads the
    /// Native29 source package or enters the ordinary Range route.
    case hdrBoundaryProbe(disableHDR: Bool, autoCapture: Bool)
#endif
    case malformedArguments

    public static func resolve(arguments: [String]) -> Self {
        let baselineFlag = "--opslaunch-source-baseline"
        let captureFlag = "--opslaunch-source-baseline-capture"
#if DEBUG
        let rawFlag = "--opslaunch-native29-raw-geometry"
        let waterFlag = "--opslaunch-water-uv-probe"
        let waterCaptureFlag = "--opslaunch-water-uv-probe-capture"
        let hdrFlag = "--opslaunch-hdr-boundary-probe"
        let hdrDisableFlag = "--opslaunch-hdr-boundary-probe-disable-hdr"
        let hdrCaptureFlag = "--opslaunch-hdr-boundary-probe-capture"
        let hdrArguments = arguments.filter { $0.hasPrefix(hdrFlag) }
        let hasOtherDiagnosticFamily = arguments.contains { argument in
            argument.hasPrefix("--opslaunch-source-baseline") ||
                argument.hasPrefix("--opslaunch-native29-raw-geometry") ||
                argument.hasPrefix(waterFlag)
        }
        let hdrCount = arguments.filter { $0 == hdrFlag }.count
        let hdrDisableCount = arguments.filter { $0 == hdrDisableFlag }.count
        let hdrCaptureCount = arguments.filter { $0 == hdrCaptureFlag }.count
        let hasMalformedHDRFlag = hdrArguments.contains { argument in
            argument != hdrFlag && argument != hdrDisableFlag && argument != hdrCaptureFlag
        }
        if !hdrArguments.isEmpty {
            guard !hasMalformedHDRFlag,
                  !hasOtherDiagnosticFamily,
                  hdrCount == 1,
                  hdrDisableCount <= 1,
                  hdrCaptureCount <= 1 else {
                return .malformedArguments
            }
            return .hdrBoundaryProbe(disableHDR: hdrDisableCount == 1,
                                     autoCapture: hdrCaptureCount == 1)
        }
        let rawArguments = arguments.filter { $0.hasPrefix(rawFlag) }
        if !rawArguments.isEmpty {
            guard rawArguments == [rawFlag],
                  !arguments.contains(where: { $0.hasPrefix("--opslaunch-source-baseline") }),
                  !arguments.contains(where: { $0.hasPrefix(waterFlag) }) else {
                return .malformedArguments
            }
            return .rawGeometry
        }
        let waterCount = arguments.filter { $0 == waterFlag }.count
        let waterCaptureCount = arguments.filter { $0 == waterCaptureFlag }.count
        let hasMalformedWaterFlag = arguments.contains { argument in
            argument.hasPrefix(waterFlag) && argument != waterFlag && argument != waterCaptureFlag
        }
        guard !hasMalformedWaterFlag,
              waterCount <= 1,
              waterCaptureCount <= 1,
              waterCaptureCount == 0 || waterCount == 1 else {
            return .malformedArguments
        }
        if waterCount == 1 {
            guard !arguments.contains(where: { $0.hasPrefix("--opslaunch-source-baseline") }) else {
                return .malformedArguments
            }
            return .waterUVProbe(autoCapture: waterCaptureCount == 1)
        }
#endif
        let baselineCount = arguments.filter { $0 == baselineFlag }.count
        let captureCount = arguments.filter { $0 == captureFlag }.count
        let hasMalformedBaselineFlag = arguments.contains { argument in
            argument.hasPrefix("--opslaunch-source-baseline") &&
                argument != baselineFlag && argument != captureFlag
        }

        guard !hasMalformedBaselineFlag,
              baselineCount <= 1,
              captureCount <= 1,
              captureCount == 0 || baselineCount == 1 else {
            return .malformedArguments
        }
        guard baselineCount == 1 else { return .ordinary }
        return .baseline(autoCapture: captureCount == 1)
    }
}
