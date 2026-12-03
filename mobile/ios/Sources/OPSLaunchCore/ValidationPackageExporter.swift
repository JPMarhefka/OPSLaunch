// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum ValidationExportError: Error, Equatable, LocalizedError {
    case invalidDestination, cannotCreateArchive, invalidEntryPath, duplicateEntry(String), noSession, archiveTooLarge, sourceUnavailable
    public var errorDescription: String { switch self { case .invalidDestination: return "The validation export destination is not writable."; case .cannotCreateArchive: return "The validation package could not be created."; case .invalidEntryPath: return "The validation package contained an unsafe relative path."; case .duplicateEntry(let name): return "The validation package attempted to write duplicate entry \(name)."; case .noSession: return "No validation session was selected."; case .archiveTooLarge: return "The validation package exceeds the ZIP32 safety limits; no partial package was kept."; case .sourceUnavailable: return "A validation attachment became unavailable while it was being exported." } }
}

/// A small stored ZIP writer. Validation exports are diagnostic artefacts, so
/// avoiding a compression dependency is preferable to shipping a new runtime
/// library; ZIP readers and Open XML require no compression.
public final class ValidationStoredZIPWriter {
    private struct Entry { let name: String; let offset: UInt32; let size: UInt32; let crc: UInt32 }
    private let handle: FileHandle
    private var entries: [Entry] = []
    private var entryNames = Set<String>()
    private static let fileChunkSize = 1024 * 1024
    public let url: URL
    public init(url: URL) throws {
        self.url = url
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
#if canImport(Darwin)
        // O_EXCL makes the unique suffix safe even if two exports race before
        // either one reaches the app's serial worker.
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw ValidationExportError.cannotCreateArchive }
        handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
#else
        guard !manager.fileExists(atPath: url.path), manager.createFile(atPath: url.path, contents: nil) else { throw ValidationExportError.cannotCreateArchive }
        handle = try FileHandle(forWritingTo: url)
#endif
    }
    /// Test-only sparse positioning lets the ZIP32 boundary be exercised
    /// without allocating a multi-gigabyte fixture.
    internal convenience init(url: URL, testingInitialOffset: UInt64) throws {
        try self.init(url: url)
        try handle.truncate(atOffset: testingInitialOffset)
        try handle.seek(toOffset: testingInitialOffset)
    }
    deinit { try? handle.close() }
    public func append(name: String, data: Data) throws {
        guard Self.safe(name) else { throw ValidationExportError.invalidEntryPath }
        guard entryNames.insert(name).inserted else { throw ValidationExportError.duplicateEntry(name) }
        let bytes = Data(name.utf8)
        let size = UInt64(data.count)
        let crc = Self.crc32(data)
        let offset = try beginEntry(nameBytes: bytes, size: size, crc: crc)
        try handle.write(contentsOf: data)
        entries.append(Entry(name: name, offset: offset, size: UInt32(size), crc: crc))
    }

    /// Appends a file without materialising the file in memory. A first pass
    /// computes the ZIP32 size/CRC required by a stored entry header; the
    /// second pass copies bounded chunks into the archive.
    public func append(name: String, fileURL: URL) throws {
        guard Self.safe(name) else { throw ValidationExportError.invalidEntryPath }
        guard !entryNames.contains(name) else { throw ValidationExportError.duplicateEntry(name) }
        let bytes = Data(name.utf8)
        // Reject an over-limit sparse/large source before walking it for CRC;
        // otherwise a deliberately huge file can make export appear hung.
        let initialSize = try Self.fileSize(fileURL)
        try preflight(nameBytes: bytes, size: initialSize)
        let (size, crc) = try Self.fileStats(fileURL)
        try preflight(nameBytes: bytes, size: size)
        let offset = try beginEntry(nameBytes: bytes, size: size, crc: crc)
        let source: FileHandle
        do {
            source = try FileHandle(forReadingFrom: fileURL)
        } catch {
            try rollbackEntry(to: UInt64(offset), name: name)
            throw ValidationExportError.sourceUnavailable
        }
        defer { try? source.close() }
        var copied: UInt64 = 0
        var copiedCRC: UInt32 = 0xffffffff
        while true {
            let chunk: Data
            do {
                guard let next = try source.read(upToCount: Self.fileChunkSize), !next.isEmpty else { break }
                chunk = next
            } catch {
                try rollbackEntry(to: UInt64(offset), name: name)
                throw ValidationExportError.sourceUnavailable
            }
            try handle.write(contentsOf: chunk)
            copied += UInt64(chunk.count)
            copiedCRC = Self.crc32Update(copiedCRC, chunk)
        }
        guard copied == size, (copiedCRC ^ 0xffffffff) == crc else {
            try rollbackEntry(to: UInt64(offset), name: name)
            throw ValidationExportError.sourceUnavailable
        }
        entryNames.insert(name)
        entries.append(Entry(name: name, offset: offset, size: UInt32(size), crc: crc))
    }
    public func finalize() throws {
        guard entries.count <= Int(UInt16.max) else { throw ValidationExportError.archiveTooLarge }
        let centralOffset64 = handle.offsetInFile
        guard centralOffset64 <= UInt64(UInt32.max) else { throw ValidationExportError.archiveTooLarge }
        var centralSize64: UInt64 = 0
        for entry in entries {
            let nameLength = Data(entry.name.utf8).count
            let next = centralSize64.addingReportingOverflow(UInt64(46) + UInt64(nameLength))
            guard !next.overflow else { throw ValidationExportError.archiveTooLarge }
            centralSize64 = next.partialValue
        }
        let centralEnd = centralOffset64.addingReportingOverflow(centralSize64)
        let finalEnd = centralEnd.partialValue.addingReportingOverflow(22)
        guard !centralEnd.overflow, !finalEnd.overflow,
              centralSize64 <= UInt64(UInt32.max),
              centralEnd.partialValue <= UInt64(UInt32.max),
              finalEnd.partialValue <= UInt64(UInt32.max) else { throw ValidationExportError.archiveTooLarge }
        let centralOffset = UInt32(centralOffset64)
        let centralSize = UInt32(centralSize64)
        for entry in entries {
            let bytes = Array(entry.name.utf8); var record = Data(); record.append(Self.u32(0x02014b50)); record.append(Self.u16(20)); record.append(Self.u16(20)); record.append(Self.u16(0)); record.append(Self.u16(0)); record.append(Self.u16(0)); record.append(Self.u16(0)); record.append(Self.u32(entry.crc)); record.append(Self.u32(entry.size)); record.append(Self.u32(entry.size)); record.append(Self.u16(UInt16(bytes.count))); record.append(Self.u16(0)); record.append(Self.u16(0)); record.append(Self.u16(0)); record.append(Self.u16(0)); record.append(Self.u32(0)); record.append(Self.u32(entry.offset)); record.append(contentsOf: bytes); try handle.write(contentsOf: record)
        }
        guard handle.offsetInFile == centralEnd.partialValue else { throw ValidationExportError.cannotCreateArchive }
        var end = Data(); end.append(Self.u32(0x06054b50)); end.append(Self.u16(0)); end.append(Self.u16(0)); end.append(Self.u16(UInt16(entries.count))); end.append(Self.u16(UInt16(entries.count))); end.append(Self.u32(centralSize)); end.append(Self.u32(centralOffset)); end.append(Self.u16(0)); try handle.write(contentsOf: end); try handle.synchronize(); try handle.close()
    }
    private func beginEntry(nameBytes: Data, size: UInt64, crc: UInt32) throws -> UInt32 {
        try preflight(nameBytes: nameBytes, size: size)
        let offset = UInt32(handle.offsetInFile)
        var header = Data(); header.append(Self.u32(0x04034b50)); header.append(Self.u16(20)); header.append(Self.u16(0)); header.append(Self.u16(0)); header.append(Self.u16(0)); header.append(Self.u16(0)); header.append(Self.u32(crc)); header.append(Self.u32(UInt32(size))); header.append(Self.u32(UInt32(size))); header.append(Self.u16(UInt16(nameBytes.count))); header.append(Self.u16(0)); header.append(nameBytes)
        try handle.write(contentsOf: header)
        return offset
    }
    private func rollbackEntry(to offset: UInt64, name: String) throws {
        try handle.truncate(atOffset: offset)
        try handle.seek(toOffset: offset)
        entryNames.remove(name)
    }
    private func preflight(nameBytes: Data, size: UInt64) throws {
        let headerEnd = handle.offsetInFile.addingReportingOverflow(UInt64(30) + UInt64(nameBytes.count))
        let projectedEnd = headerEnd.partialValue.addingReportingOverflow(size)
        let centralRecord = UInt64(46).addingReportingOverflow(UInt64(nameBytes.count))
        var projectedCentralSize: UInt64 = 0
        for entry in entries {
            let bytes = Data(entry.name.utf8)
            let next = projectedCentralSize.addingReportingOverflow(UInt64(46) + UInt64(bytes.count))
            guard !next.overflow else { throw ValidationExportError.archiveTooLarge }
            projectedCentralSize = next.partialValue
        }
        let centralWithNew = centralRecord.partialValue.addingReportingOverflow(projectedCentralSize)
        let archiveWithCentral = projectedEnd.partialValue.addingReportingOverflow(centralWithNew.partialValue)
        let archiveEnd = archiveWithCentral.partialValue.addingReportingOverflow(22)
        guard !headerEnd.overflow, !projectedEnd.overflow,
              !centralRecord.overflow, !centralWithNew.overflow,
              !archiveWithCentral.overflow, !archiveEnd.overflow,
              nameBytes.count <= Int(UInt16.max), size <= UInt64(UInt32.max),
              handle.offsetInFile <= UInt64(UInt32.max),
              projectedEnd.partialValue <= UInt64(UInt32.max),
              archiveEnd.partialValue <= UInt64(UInt32.max),
              entries.count < Int(UInt16.max) else { throw ValidationExportError.archiveTooLarge }
    }
    private static func fileSize(_ url: URL) throws -> UInt64 {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: url.path) }
        catch { throw ValidationExportError.sourceUnavailable }
        guard let number = attributes[.size] as? NSNumber else { throw ValidationExportError.sourceUnavailable }
        return number.uint64Value
    }
    private static func fileStats(_ url: URL) throws -> (UInt64, UInt32) {
        let source: FileHandle
        do { source = try FileHandle(forReadingFrom: url) }
        catch { throw ValidationExportError.sourceUnavailable }
        defer { try? source.close() }
        var size: UInt64 = 0; var crc: UInt32 = 0xffffffff
        while true {
            let chunk: Data
            do {
                guard let next = try source.read(upToCount: fileChunkSize), !next.isEmpty else { break }
                chunk = next
            } catch { throw ValidationExportError.sourceUnavailable }
            let nextSize = size.addingReportingOverflow(UInt64(chunk.count))
            guard !nextSize.overflow, nextSize.partialValue <= UInt64(UInt32.max) else { throw ValidationExportError.archiveTooLarge }
            size = nextSize.partialValue
            crc = crc32Update(crc, chunk)
        }
        return (size, crc ^ 0xffffffff)
    }
    private static func safe(_ name: String) -> Bool { !name.isEmpty && !name.hasPrefix("/") && !name.contains("..") && !name.contains("\\") }
    private static func u16(_ value: UInt16) -> Data { var v = value.littleEndian; return Data(bytes: &v, count: 2) }
    private static func u32(_ value: UInt32) -> Data { var v = value.littleEndian; return Data(bytes: &v, count: 4) }
    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 { value = value & 1 == 1 ? (value >> 1) ^ 0xedb88320 : value >> 1 }
        return value
    }
    private static func crc32Update(_ initial: UInt32, _ data: Data) -> UInt32 {
        data.withUnsafeBytes { rawBuffer in
            var crc = initial
            for byte in rawBuffer.bindMemory(to: UInt8.self) {
                crc = Self.crcTable[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
            }
            return crc
        }
    }
    public static func crc32(_ data: Data) -> UInt32 { crc32Update(0xffffffff, data) ^ 0xffffffff }
}

public enum ValidationPackageExporter {
    private static func uniqueArchiveURL(in directory: URL, stem: String) -> URL {
        let manager = FileManager.default
        var candidate = directory.appendingPathComponent(stem).appendingPathExtension("zip")
        var suffix = 2
        while manager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem)-\(suffix)").appendingPathExtension("zip")
            suffix += 1
        }
        return candidate
    }

    public static func export(input: ValidationPackageInput, destinationDirectory: URL, timestamp: Date = Date()) throws -> URL {
        guard FileManager.default.isWritableFile(atPath: destinationDirectory.path) || (try? FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)) != nil else { throw ValidationExportError.invalidDestination }
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        let stem = "OPSLaunch-Validation-\(input.session.id.uuidString)-\(formatter.string(from: timestamp).replacingOccurrences(of: ":", with: "-"))"
        let url = uniqueArchiveURL(in: destinationDirectory, stem: stem)
        let comparison = ValidationComparison.compare(session: input.session)
        let writer = try ValidationStoredZIPWriter(url: url)
        do {
            var names = Set<String>()
            func append(_ name: String, data: Data) throws {
                guard !names.contains(name) else { return }
                try writer.append(name: name, data: data)
                names.insert(name)
            }
            func append(_ name: String, fileURL: URL) throws {
                guard !names.contains(name) else { return }
                try writer.append(name: name, fileURL: fileURL)
                names.insert(name)
            }
            try append("session.json", data: json(input.session))
            if !input.session.repairHistory.isEmpty { try append("repair-history.json", data: json(input.session.repairHistory)) }
            var shotNames = Set<String>(); var sourceShotNames = Set<String>(); var historicalNames = Set<String>()
            for attempt in input.session.attempts {
                try append("attempts/\(attempt.id.uuidString).json", data: json(attempt))
                if let shot = attempt.shot, shotNames.insert(shot.shotID.uuidString).inserted { try append("shots/\(shot.shotID.uuidString).json", data: json(shot)) }
                if let sourceShot = attempt.sourceShot, sourceShotNames.insert(sourceShot.shotID.uuidString).inserted { try append("source-shots/\(sourceShot.shotID.uuidString).json", data: json(sourceShot)) }
                for historicalShot in attempt.historicalComparisonShots {
                    if historicalNames.insert(historicalShot.shotID.uuidString).inserted { try append("historical-shots/\(historicalShot.shotID.uuidString).json", data: json(historicalShot)) }
                }
            }
            try append("diagnostics/evidence.json", data: json(input.session.diagnostics))
            try append("source-map.json", data: json(sourceMap(session: input.session)))
            var photoIndex: [[String: String]] = []
            var photoStatuses: [UUID: String] = [:]
            for item in input.photos {
                let ext = URL(fileURLWithPath: item.photo.relativePath).pathExtension.isEmpty ? "jpg" : URL(fileURLWithPath: item.photo.relativePath).pathExtension
                let path = "photos/\(item.photo.id.uuidString).\(ext)"
                if let data = item.data {
                    try append(path, data: data)
                    photoStatuses[item.photo.id] = "available"
                    photoIndex.append(["id": item.photo.id.uuidString, "path": path, "sourcePath": item.photo.relativePath, "status": "available"])
                } else if let fileURL = item.fileURL, Self.isReadableRegularFile(fileURL) {
                    do {
                        try append(path, fileURL: fileURL)
                        photoStatuses[item.photo.id] = "available"
                        photoIndex.append(["id": item.photo.id.uuidString, "path": path, "sourcePath": item.photo.relativePath, "status": "available"])
                    } catch ValidationExportError.sourceUnavailable {
                        photoStatuses[item.photo.id] = "missing"
                        photoIndex.append(["id": item.photo.id.uuidString, "path": path, "sourcePath": item.photo.relativePath, "status": "missing"])
                    }
                } else {
                    photoStatuses[item.photo.id] = "missing"
                    photoIndex.append(["id": item.photo.id.uuidString, "path": path, "sourcePath": item.photo.relativePath, "status": "missing"])
                }
            }
            try append("photos/index.json", data: json(photoIndex))
            var rawStatuses: [UUID: String] = [:]
            for item in input.raw {
                let metadataPath = "raw/\(item.archive.id.uuidString).json"
                try append(metadataPath, data: json(item.archive))
                guard item.archive.complete else {
                    rawStatuses[item.archive.id] = "incomplete"
                    continue
                }
                let path = "raw/\(item.archive.id.uuidString).oprc"
                if let data = item.data {
                    try append(path, data: data)
                    rawStatuses[item.archive.id] = "available"
                } else if let fileURL = item.fileURL, Self.isReadableRegularFile(fileURL) {
                    do {
                        try append(path, fileURL: fileURL)
                        rawStatuses[item.archive.id] = "available"
                    } catch ValidationExportError.sourceUnavailable {
                        rawStatuses[item.archive.id] = "missing"
                    }
                } else {
                    rawStatuses[item.archive.id] = "missing"
                }
            }
            try append("comparison.csv", data: Data(csv(comparison: comparison).utf8)); try append("comparison.xlsx", data: try workbook(comparison: comparison, session: input.session)); try append("README.txt", data: Data(readme(session: input.session).utf8))
            let manifest = makeManifest(input: input, comparison: comparison, photoStatuses: photoStatuses, rawStatuses: rawStatuses)
            try append("manifest.json", data: json(manifest))
            try writer.finalize()
            return url
        } catch { try? FileManager.default.removeItem(at: url); throw error }
    }
    public static func export(session: ValidationSession, destinationDirectory: URL, timestamp: Date = Date()) throws -> URL { try export(input: ValidationPackageInput(session: session), destinationDirectory: destinationDirectory, timestamp: timestamp) }
    public static func export(sessionID: UUID, store: ValidationSessionStore, destinationDirectory: URL, timestamp: Date = Date()) throws -> URL { try export(input: store.packageInput(sessionID: sessionID), destinationDirectory: destinationDirectory, timestamp: timestamp) }

    private static func makeManifest(input: ValidationPackageInput,
                                     comparison: ValidationComparisonReport,
                                     photoStatuses: [UUID: String] = [:],
                                     rawStatuses: [UUID: String] = [:]) -> [[String: String]] {
        var values: [[String: String]] = []
        var paths = Set<String>()
        func add(_ path: String, _ status: String) { guard paths.insert(path).inserted else { return }; values.append(["path": path, "status": status]) }
        add("manifest.json", "available"); add("session.json", "available"); add("source-map.json", "available"); add("comparison.csv", "available"); add("comparison.xlsx", "available"); add("diagnostics/evidence.json", "available"); add("photos/index.json", "available")
        if !input.session.repairHistory.isEmpty { add("repair-history.json", "available") }
        for attempt in input.session.attempts {
            add("attempts/\(attempt.id.uuidString).json", "available")
            if let shot = attempt.shot { add("shots/\(shot.shotID.uuidString).json", "available") }
            if let sourceShot = attempt.sourceShot { add("source-shots/\(sourceShot.shotID.uuidString).json", "available") }
            for historicalShot in attempt.historicalComparisonShots { add("historical-shots/\(historicalShot.shotID.uuidString).json", "available") }
            for photo in attempt.photos {
                let item = input.photos.first(where: { $0.photo.id == photo.id })
                let status = photoStatuses[photo.id] ?? (item.flatMap { available($0) } == true ? "available" : "missing")
                add(photo.relativePath, status)
            }
            for raw in attempt.rawArchives {
                let item = input.raw.first(where: { $0.archive.id == raw.id })
                let status = rawStatuses[raw.id] ?? (item.flatMap { available($0) } == true ? "available" : (raw.complete ? "missing" : "incomplete"))
                add(raw.relativePath ?? "raw/\(raw.id.uuidString).oprc", status)
            }
        }
        for archive in input.session.rawArchives {
            let item = input.raw.first(where: { item in item.archive.id == archive.id })
            let status = rawStatuses[archive.id] ?? (item.flatMap { available($0) } == true ? "available" : (archive.complete ? "missing" : "incomplete"))
            add(archive.relativePath ?? "raw/\(archive.id.uuidString).oprc", status)
        }
        add("README.txt", "available"); values.append(["path": "comparison_rows", "status": "\(comparison.rows.count)"])
        return values
    }

    private static func sourceMap(session: ValidationSession) -> [[String: String]] {
        session.attempts.flatMap { attempt -> [[String: String]] in
            let raw = attempt.rawArchives.map { $0.id.uuidString }.joined(separator: ",")
            return [["attemptID": attempt.id.uuidString,
                     "sourceShotID": attempt.sourceShotID?.uuidString ?? "",
                     "comparisonShotID": attempt.shotID?.uuidString ?? "",
                     "historicalComparisonShotIDs": attempt.historicalComparisonShots.map { $0.shotID.uuidString }.joined(separator: ","),
                     "sourceProvenance": attempt.sourceProvenance ?? "",
                     "rawArchiveIDs": raw]]
        }
    }

    private static func csv(comparison: ValidationComparisonReport) -> String {
        var lines = ["attempt_id,shot_id,club,metric,source,status,photo_count,reference_value,reference_unit,sensor_value,sensor_unit,experimental_value,experimental_unit,comparison_unit,signed_error,absolute_error,experimental_signed_error,experimental_absolute_error,basis,reason"]
        for row in comparison.rows {
            let values = row.values.isEmpty ? [ValidationComparisonValue(metric: .ballSpeed, referenceOriginal: 0, referenceUnit: "", sensorValue: nil, sensorUnit: nil, signedError: nil, absoluteError: nil, basis: .flatCarry, comparable: false, reason: "no_reference_values")] : row.values
            for value in values {
                let reference = value.referenceUnit.isEmpty ? "" : number(value.referenceOriginal)
                let cells = [row.attemptID.uuidString, row.shotID?.uuidString ?? "", row.clubName ?? "", row.values.isEmpty ? "" : value.metric.rawValue, row.values.isEmpty ? "" : value.sourceLabel, row.status.rawValue, String(row.photoCount), reference, value.referenceUnit, value.sensorValue.map(number) ?? "", value.sensorUnit ?? "", value.experimentalValue.map(number) ?? "", value.experimentalUnit ?? "", row.values.isEmpty ? "" : value.comparisonUnit, value.signedError.map(number) ?? "", value.absoluteError.map(number) ?? "", value.experimentalSignedError.map(number) ?? "", value.experimentalAbsoluteError.map(number) ?? "", row.values.isEmpty ? "" : value.basis.rawValue, value.reason ?? ""]
                let numericIndices: Set<Int> = [6, 7, 9, 11, 14, 15, 16, 17]
                lines.append(cells.enumerated().map { csvField($0.element, protectFormula: !numericIndices.contains($0.offset)) }.joined(separator: ","))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func workbook(comparison: ValidationComparisonReport, session: ValidationSession) throws -> Data {
        let shotsHeader: [Cell] = [.text("Attempt ID"), .text("Shot ID"), .text("Club"), .text("Metric"), .text("Source"), .text("Status"), .text("Reference"), .text("Reference Unit"), .text("Sensor"), .text("Sensor Unit"), .text("Experimental"), .text("Experimental Unit"), .text("Comparison Unit"), .text("Signed Error"), .text("Absolute Error"), .text("Experimental Signed Error"), .text("Experimental Absolute Error"), .text("Basis"), .text("Photo Count")]
        let shotsRows: [[Cell]] = [shotsHeader] + comparison.rows.flatMap { row in let values = row.values.isEmpty ? [ValidationComparisonValue(metric: .ballSpeed, referenceOriginal: 0, referenceUnit: "", sensorValue: nil, sensorUnit: nil, signedError: nil, absoluteError: nil, basis: .flatCarry, comparable: false, reason: "no_reference_values")] : row.values; return values.map { value in [.text(row.attemptID.uuidString), .text(row.shotID?.uuidString ?? ""), .text(row.clubName ?? ""), .text(row.values.isEmpty ? "" : value.metric.rawValue), .text(row.values.isEmpty ? "" : value.sourceLabel), .text(row.status.rawValue), row.values.isEmpty ? .text("") : .number(value.referenceOriginal), .text(value.referenceUnit), value.sensorValue.map(Cell.numeric) ?? .text(""), .text(value.sensorUnit ?? ""), value.experimentalValue.map(Cell.numeric) ?? .text(""), .text(value.experimentalUnit ?? ""), .text(row.values.isEmpty ? "" : value.comparisonUnit), value.signedError.map(Cell.numeric) ?? .text(""), value.absoluteError.map(Cell.numeric) ?? .text(""), value.experimentalSignedError.map(Cell.numeric) ?? .text(""), value.experimentalAbsoluteError.map(Cell.numeric) ?? .text(""), .text(row.values.isEmpty ? "" : value.basis.rawValue), .number(Double(row.photoCount))] } }
        let summaryRows: [[Cell]] = [[.text("Club"), .text("Metric"), .text("Source"), .text("Error Unit"), .text("Basis"), .text("Count"), .text("Mean Signed Error"), .text("Mean Absolute Error")]] + comparison.summaries.map { [.text($0.clubName ?? ""), .text($0.metric.rawValue), .text($0.sourceLabel), .text($0.errorUnit), .text($0.basis.rawValue), .number(Double($0.count)), $0.meanSignedError.map(Cell.numeric) ?? .text(""), $0.meanAbsoluteError.map(Cell.numeric) ?? .text("")] }
        let sessionRows: [[Cell]] = [[.text("Field"), .text("Value")], [.text("Source"), .text(session.settings.sourceLabel)], [.text("Monitor"), .text(session.settings.monitor.title)], [.text("Model"), .text(session.settings.model ?? "")], [.text("Speed Unit"), .text(session.settings.units.speed.rawValue)], [.text("Distance Unit"), .text(session.settings.units.distance.rawValue)], [.text("Distance Basis"), .text(session.settings.distanceBasis.rawValue)], [.text("Compensation"), .text(session.settings.compensation.rawValue)], [.text("Capture Method"), .text(session.settings.captureMethod.rawValue)], [.text("Attempt Count"), .number(Double(session.attempts.count))]]
        let files: [(String, String)] = [("[Content_Types].xml", contentTypes()), ("_rels/.rels", rootRels()), ("xl/workbook.xml", workbookXML()), ("xl/_rels/workbook.xml.rels", workbookRels()), ("xl/worksheets/sheet1.xml", sheetXML(shotsRows)), ("xl/worksheets/sheet2.xml", sheetXML(summaryRows)), ("xl/worksheets/sheet3.xml", sheetXML(sessionRows))]
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("validation-xlsx-\(UUID().uuidString).zip"); let writer = try ValidationStoredZIPWriter(url: temp); for (path, text) in files { try writer.append(name: path, data: Data(text.utf8)) }; try writer.finalize(); defer { try? FileManager.default.removeItem(at: temp) }; return try Data(contentsOf: temp)
    }
    private enum Cell { case text(String), number(Double); static func numeric(_ value: Double) -> Cell { .number(value) } }
    private static func sheetXML(_ rows: [[Cell]]) -> String { var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"; for (r, row) in rows.enumerated() { xml += "<row r=\"\(r + 1)\">"; for (c, cell) in row.enumerated() { let ref = column(c + 1) + String(r + 1); switch cell { case .number(let value) where value.isFinite: xml += "<c r=\"\(ref)\"><v>\(number(value))</v></c>"; default: let text: String = { if case .text(let value) = cell { return value }; return "" }(); xml += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escapeXML(text))</t></is></c>" } }; xml += "</row>" }; return xml + "</sheetData></worksheet>" }
    private static func column(_ value: Int) -> String { var n = value; var result = ""; while n > 0 { let index = (n - 1) % 26; result = String(UnicodeScalar(65 + index)!) + result; n = (n - 1) / 26 }; return result }
    private static func contentTypes() -> String { "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet2.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/><Override PartName=\"/xl/worksheets/sheet3.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>" }
    private static func rootRels() -> String { "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>" }
    private static func workbookXML() -> String { "<?xml version=\"1.0\" encoding=\"UTF-8\"?><workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Shots\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"Summary\" sheetId=\"2\" r:id=\"rId2\"/><sheet name=\"Session\" sheetId=\"3\" r:id=\"rId3\"/></sheets></workbook>" }
    private static func workbookRels() -> String { "<?xml version=\"1.0\" encoding=\"UTF-8\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/><Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet2.xml\"/><Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet3.xml\"/></Relationships>" }
    private static func escapeXML(_ value: String) -> String { value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;") }
    private static func csvField(_ value: String, protectFormula: Bool = true) -> String { var value = value; if protectFormula, let first = value.first, "=+-@".contains(first) { value = "'" + value }; if value.contains(",") || value.contains("\"") || value.contains("\n") { return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }; return value }
    private static func number(_ value: Double) -> String { guard value.isFinite else { return "" }; return String(format: "%.12g", locale: Locale(identifier: "en_US_POSIX"), value) }
    private static func available(_ item: ValidationPackagePhoto) -> Bool { if item.data != nil { return true }; return item.fileURL.map(isReadableRegularFile) ?? false }
    private static func available(_ item: ValidationPackageRaw) -> Bool { if item.data != nil { return true }; return item.fileURL.map(isReadableRegularFile) ?? false }
    /// iCloud placeholders and interrupted writes can leave a registered path
    /// present but unusable (for example, a directory at the old file URL).
    /// Treat those assets as missing so metadata and comparison files still
    /// export. Destination write errors and ZIP32 overflows still fail the
    /// archive; source read races are rolled back and recorded as missing.
    private static func isReadableRegularFile(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path),
              FileManager.default.isReadableFile(atPath: url.path) else { return false }
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .ubiquitousItemDownloadingStatusKey]),
              values.isRegularFile == true else { return false }
        return values.ubiquitousItemDownloadingStatus != .notDownloaded
    }
    private static func json<T: Encodable>(_ value: T) -> Data { let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return (try? encoder.encode(value)) ?? Data("null".utf8) }
    private static func readme(session: ValidationSession) -> String { "OPSLaunch Developer Validation Package\n\nThis archive preserves source readings, sensor readings and available experimental values independently.\nSigned error is sensor minus reference after unit conversion. Missing and incompatible values stay empty; no outlier filtering or arrival-order matching was performed.\nDistance basis: \(session.settings.distanceBasis.rawValue). Compensation: \(session.settings.compensation.rawValue). Source: \(session.settings.sourceLabel).\nPhotos are original bytes where status is available. Photo-only attempts remain awaiting interpretation until a later external review writes evidence. Raw captures include the full device/connection/token/sequence/completion identity and explicit incomplete records.\n" }
}
