// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29DiagnosticAssetLocationTests: XCTestCase {
    func testBundledSelectionUsesTheExistingRangeAssetsLayout() throws {
        let bundledRoot = URL(fileURLWithPath: "/bundle/RangeAssets", isDirectory: true)
        let location = try Native29DiagnosticAssetLocation.resolve(
            bundledAssetsRoot: bundledRoot,
            environment: [:],
            simulatorOverrideEnabled: true)

        XCTAssertEqual(location.mode, .bundled)
        XCTAssertEqual(location.assetsRoot.path, "/bundle/RangeAssets")
        XCTAssertEqual(location.packageRoot.path, "/bundle/RangeAssets/Native29Diagnostic/package")
        XCTAssertEqual(location.rawCameraSkyRoot.path, "/bundle/RangeAssets/Native29SourceCameraSky")
        XCTAssertEqual(location.rawGeometryRoot.path, "/bundle/RangeAssets/Native29RawGeometry")
    }

    func testExplicitOverrideIsRejectedOutsideTheSimulatorDebugBoundary() {
        XCTAssertThrowsError(try Native29DiagnosticAssetLocation.resolve(
            bundledAssetsRoot: URL(fileURLWithPath: "/bundle/RangeAssets", isDirectory: true),
            environment: [Native29DiagnosticAssetLocation.overrideEnvironmentKey: "/tmp/external"],
            simulatorOverrideEnabled: false)) { error in
            XCTAssertEqual(error as? Native29DiagnosticAssetLocation.Error, .overrideNotAllowed)
        }
    }

    func testInvalidExplicitOverrideFailsClosedInsteadOfFallingBackToBundle() {
        XCTAssertThrowsError(try Native29DiagnosticAssetLocation.resolve(
            bundledAssetsRoot: URL(fileURLWithPath: "/bundle/RangeAssets", isDirectory: true),
            environment: [Native29DiagnosticAssetLocation.overrideEnvironmentKey: "relative/path"],
            simulatorOverrideEnabled: true)) { error in
            XCTAssertEqual(error as? Native29DiagnosticAssetLocation.Error, .overridePathNotAbsolute)
        }
    }

    func testValidOverrideRequiresRegularPackageAndRawSkySiblings() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("native29-location-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("Native29Diagnostic/package", isDirectory: true)
        let rawSky = root.appendingPathComponent("Native29SourceCameraSky", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rawSky, withIntermediateDirectories: true)
        try Data("{\"contract\":\"external\"}".utf8)
            .write(to: package.appendingPathComponent("diagnostic_contract.json"))
        try Data("{}".utf8).write(to: rawSky.appendingPathComponent(RangeSourceCameraSkyRawContext.contextFilename))
        try Data("EXR".utf8).write(to: rawSky.appendingPathComponent(RangeSourceCameraSkyRawContext.sourceFilename))

        let location = try Native29DiagnosticAssetLocation.resolve(
            bundledAssetsRoot: nil,
            environment: [Native29DiagnosticAssetLocation.overrideEnvironmentKey: root.path],
            simulatorOverrideEnabled: true)

        XCTAssertEqual(location.mode, .simulatorOverride)
        XCTAssertEqual(location.assetsRoot.standardizedFileURL, root.standardizedFileURL)
        XCTAssertEqual(location.packageRoot.standardizedFileURL, package.standardizedFileURL)
        XCTAssertEqual(location.rawCameraSkyRoot.standardizedFileURL, rawSky.standardizedFileURL)
        XCTAssertEqual(location.rawGeometryRoot.standardizedFileURL,
                       root.appendingPathComponent("Native29RawGeometry", isDirectory: true).standardizedFileURL)
        XCTAssertTrue(location.hasDiagnosticPackageContract)
        let entryPolicy = Native29RangeEntryPolicy.resolve(
            developerMode: true,
            osMajorVersion: 26,
            diagnosticAssetsAvailable: location.hasDiagnosticPackageContract,
            isDebugBuild: true)
        XCTAssertEqual(entryPolicy.availability, .available)
        XCTAssertTrue(entryPolicy.canOpenDiagnostic)
        XCTAssertNotEqual(location.packageRoot, location.rawCameraSkyRoot)
        XCTAssertNotEqual(location.rawCameraSkyRoot, location.rawGeometryRoot)
        XCTAssertTrue(location.identity.contains("mode=simulatorOverride"))
    }

    func testMissingOverrideDoesNotUseBundledAssets() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("native29-missing-\(UUID().uuidString)", isDirectory: true)
        XCTAssertThrowsError(try Native29DiagnosticAssetLocation.resolve(
            bundledAssetsRoot: URL(fileURLWithPath: "/bundle/RangeAssets", isDirectory: true),
            environment: [Native29DiagnosticAssetLocation.overrideEnvironmentKey: missing.path],
            simulatorOverrideEnabled: true)) { error in
            XCTAssertEqual(error as? Native29DiagnosticAssetLocation.Error,
                           .overrideRootUnavailable(missing.standardizedFileURL.path))
        }
    }

    func testSymlinkedOverrideRootIsRejectedBeforePackageDiscovery() throws {
        let target = FileManager.default.temporaryDirectory
            .appendingPathComponent("native29-target-\(UUID().uuidString)", isDirectory: true)
        let link = FileManager.default.temporaryDirectory
            .appendingPathComponent("native29-link-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: target)
        }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(try Native29DiagnosticAssetLocation.resolve(
            bundledAssetsRoot: nil,
            environment: [Native29DiagnosticAssetLocation.overrideEnvironmentKey: link.path],
            simulatorOverrideEnabled: true)) { error in
            XCTAssertEqual(error as? Native29DiagnosticAssetLocation.Error,
                           .overrideRootUnavailable(link.standardizedFileURL.path))
        }
    }
}
