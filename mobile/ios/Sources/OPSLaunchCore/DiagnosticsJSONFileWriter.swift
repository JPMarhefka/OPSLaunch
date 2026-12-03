// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Writes an immutable diagnostics payload to a file that can be handed to a
/// system share provider. Each export gets its own directory so a later
/// export cannot replace bytes that an earlier share is still reading.
public enum DiagnosticsJSONFileWriter {
    public static func write(
        _ data: Data,
        temporaryDirectory: URL = FileManager.default.temporaryDirectory,
        date: Date = Date(),
        uniqueID: UUID = UUID(),
        fileManager: FileManager = .default
    ) throws -> URL {
        let directory = temporaryDirectory.appendingPathComponent(
            "OPSLaunch-Diagnostics-\(uniqueID.uuidString)", isDirectory: true)
        try fileManager.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: nil)

        let filename = fileName(for: date)
        let fileURL = directory.appendingPathComponent(filename, isDirectory: false)
        try data.write(to: fileURL, options: [.atomic])
        return fileURL
    }

    public static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmssSSS"
        return "OPSLaunch-Diagnostics-\(formatter.string(from: date)).json"
    }
}
