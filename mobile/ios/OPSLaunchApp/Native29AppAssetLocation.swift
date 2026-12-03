// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchRangeRenderSupport

/// Shared app-side selection for every Native29 diagnostic reader.  The
/// support policy validates the explicit tree; this wrapper controls the
/// platform/build boundary so a simulator-only launch variable can never
/// become a phone or Release asset override.
func resolveNative29DiagnosticAssetLocation(
    bundle: Bundle = .main,
    environment: [String: String] = ProcessInfo.processInfo.environment
) throws -> Native29DiagnosticAssetLocation {
#if DEBUG && targetEnvironment(simulator)
    let simulatorOverrideEnabled = true
#else
    let simulatorOverrideEnabled = false
#endif
    return try Native29DiagnosticAssetLocation.resolve(
        bundledAssetsRoot: bundle.url(forResource: "RangeAssets", withExtension: nil),
        environment: environment,
        simulatorOverrideEnabled: simulatorOverrideEnabled)
}
