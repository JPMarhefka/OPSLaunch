// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// XCTest's Foundation temporaryDirectory can ignore TMPDIR on macOS.
/// Keep large Native29 fixture copies in the explicitly supplied task scratch.
enum Native29TestScratch {
    static func makeDirectory(prefix: String) throws -> URL {
        let configured = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_SCRATCH"]
        let base = configured.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory
        let child = base.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        let actual = child.resolvingSymlinksInPath().standardizedFileURL
        guard actual.deletingLastPathComponent() == base.resolvingSymlinksInPath().standardizedFileURL else {
            throw NSError(domain: "Native29TestScratch", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Actual scratch directory differs from the requested root"])
        }
        print("Native29TestScratch actual=\(actual.path) configured=\(configured ?? "Foundation default")")
        return child
    }
}
