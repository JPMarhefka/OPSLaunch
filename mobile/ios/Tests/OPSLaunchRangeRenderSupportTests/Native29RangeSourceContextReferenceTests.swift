// SPDX-License-Identifier: AGPL-3.0-or-later

import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class Native29RangeSourceContextReferenceTests: XCTestCase {
    func testReplacementUsesAuthenticatedIdentityAndKeepsPayloadBehindReference() {
        let context = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange)
        let changed = Native29RangeSourceContext(
            rootPath: context.rootPath,
            visualManifest: context.visualManifest,
            sceneManifest: context.sceneManifest,
            visualManifestSHA256: "fixture-visual-replacement",
            physicsSHA256: context.physicsSHA256,
            geometrySourceSHA256: context.identity.geometrySourceSHA256,
            cameraSourceSHA256: context.identity.cameraSourceSHA256)
        let reference = Native29RangeSourceContextReference()

        XCTAssertFalse(reference.replace(nil))
        XCTAssertTrue(reference.replace(context))
        XCTAssertEqual(reference.identity, context.identity)
        XCTAssertEqual(reference.value?.visualManifestSHA256, context.visualManifestSHA256)
        XCTAssertEqual(reference.revision, 1)

        // Re-publishing an authenticated identity replaces the reference
        // payload without asking SwiftUI to compare the decoded manifest.
        XCTAssertFalse(reference.replace(context))
        XCTAssertEqual(reference.revision, 1)

        XCTAssertTrue(reference.replace(changed))
        XCTAssertEqual(reference.identity, changed.identity)
        XCTAssertEqual(reference.revision, 2)
        XCTAssertTrue(reference.replace(nil))
        XCTAssertNil(reference.value)
        XCTAssertNil(reference.identity)
        XCTAssertEqual(reference.revision, 3)
    }
}
