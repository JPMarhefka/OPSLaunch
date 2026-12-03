// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Selects the already-authenticated Native29 diagnostic input tree.  This is
/// only a location policy: package, raw-sky, manifest, physics, geometry,
/// permit, profile, and source checks remain owned by their existing loaders.
public struct Native29DiagnosticAssetLocation: Equatable, Sendable {
    public enum Mode: String, Equatable, Sendable {
        case bundled
        case simulatorOverride
    }

    public enum Error: Swift.Error, Equatable, Sendable {
        case bundledAssetsUnavailable
        case overrideNotAllowed
        case overridePathNotAbsolute
        case overrideRootUnavailable(String)
        case overridePackageUnavailable
        case overrideRawCameraSkyUnavailable
    }

    public static let overrideEnvironmentKey = "OPSLAUNCH_NATIVE29_SIMULATOR_RANGE_ASSETS_ROOT"
    private static let rawGeometryNamespace = "Native29RawGeometry"

    public let mode: Mode
    public let assetsRootPath: String
    public let packageRootPath: String
    public let rawCameraSkyRootPath: String
    /// Optional DEBUG geometry diagnostics live beside the authenticated
    /// package and raw-sky inputs.  The scene resolver does not require this
    /// reader-only directory to exist for normal Native29 selection.
    public let rawGeometryRootPath: String

    public var assetsRoot: URL { URL(fileURLWithPath: assetsRootPath, isDirectory: true) }
    public var packageRoot: URL { URL(fileURLWithPath: packageRootPath, isDirectory: true) }
    public var rawCameraSkyRoot: URL { URL(fileURLWithPath: rawCameraSkyRootPath, isDirectory: true) }
    public var rawGeometryRoot: URL { URL(fileURLWithPath: rawGeometryRootPath, isDirectory: true) }
    public var diagnosticContractURL: URL {
        packageRoot.appendingPathComponent("diagnostic_contract.json", isDirectory: false)
    }
    public var hasDiagnosticPackageContract: Bool {
        Self.isRegularFile(diagnosticContractURL)
    }

    public var identity: String {
        "mode=\(mode.rawValue);assets=\(assetsRootPath);package=\(packageRootPath);rawSky=\(rawCameraSkyRootPath);rawGeometry=\(rawGeometryRootPath)"
    }

    public static func resolve(
        bundledAssetsRoot: URL?,
        environment: [String: String],
        simulatorOverrideEnabled: Bool
    ) throws -> Self {
        if let override = environment[overrideEnvironmentKey] {
            guard simulatorOverrideEnabled else { throw Error.overrideNotAllowed }
            return try simulatorOverride(path: override)
        }
        guard let bundledAssetsRoot else { throw Error.bundledAssetsUnavailable }
        return bundled(assetsRoot: bundledAssetsRoot)
    }

    public static func bundled(assetsRoot: URL) -> Self {
        let root = assetsRoot.standardizedFileURL
        return Self(
            mode: .bundled,
            assetsRootPath: root.path,
            packageRootPath: root.appendingPathComponent("Native29Diagnostic/package", isDirectory: true).path,
            rawCameraSkyRootPath: root.appendingPathComponent(RangeSourceCameraSkyRawContext.namespace, isDirectory: true).path,
            rawGeometryRootPath: root.appendingPathComponent(rawGeometryNamespace, isDirectory: true).path)
    }

    public static func simulatorOverride(path: String) throws -> Self {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/") else {
            throw Error.overridePathNotAbsolute
        }
        let root = URL(fileURLWithPath: trimmed, isDirectory: true).standardizedFileURL
        guard isRegularDirectory(root), !isSymbolicLink(root) else {
            throw Error.overrideRootUnavailable(root.path)
        }
        let location = bundled(assetsRoot: root)
        guard isRegularDirectory(location.packageRoot), !isSymbolicLink(location.packageRoot) else {
            throw Error.overridePackageUnavailable
        }
        guard isRegularDirectory(location.rawCameraSkyRoot), !isSymbolicLink(location.rawCameraSkyRoot),
              isRegularFile(location.rawCameraSkyRoot.appendingPathComponent(RangeSourceCameraSkyRawContext.contextFilename)),
              isRegularFile(location.rawCameraSkyRoot.appendingPathComponent(RangeSourceCameraSkyRawContext.sourceFilename)) else {
            throw Error.overrideRawCameraSkyUnavailable
        }
        return Self(
            mode: .simulatorOverride,
            assetsRootPath: root.path,
            packageRootPath: location.packageRoot.path,
            rawCameraSkyRootPath: location.rawCameraSkyRoot.path,
            rawGeometryRootPath: location.rawGeometryRoot.path)
    }

    private static func isRegularDirectory(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey]),
              values.isDirectory == true,
              values.isRegularFile != true else { return false }
        return true
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey]),
              values.isRegularFile == true,
              values.isDirectory != true else { return false }
        return true
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }
}
