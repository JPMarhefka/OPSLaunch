// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit

final class OPSLaunchAppDelegate: NSObject, UIApplicationDelegate {
    static var supportedOrientations: UIInterfaceOrientationMask = .portrait
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask { Self.supportedOrientations }
}

@main
struct OPSLaunchApp: App {
    @UIApplicationDelegateAdaptor(OPSLaunchAppDelegate.self) private var appDelegate
    var body: some Scene {
        WindowGroup {
            OPSLaunchRootView()
        }
    }
}
