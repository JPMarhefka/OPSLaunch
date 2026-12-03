// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public struct RawCaptureIdentity: Codable, Equatable, Sendable {
    public let deviceID: String
    public let connectionID: String
    public let token: UInt64
    public let sequence: UInt32
    public let completedAtUS: UInt64
    public init(deviceID: String, connectionID: String, token: UInt64, sequence: UInt32, completedAtUS: UInt64) {
        self.deviceID = deviceID; self.connectionID = connectionID; self.token = token
        self.sequence = sequence; self.completedAtUS = completedAtUS
    }
}
public struct RawCaptureRecord: Codable, Equatable, Sendable {
    public let id: UUID
    public let identity: RawCaptureIdentity
    public let metadata: RawCaptureMetadata
    public let receivedAt: Date
}
public struct RawCaptureIncomplete: Codable, Equatable, Sendable {
    public let identity: RawCaptureIdentity?
    public let reason: String
    public let receivedBytes: Int
    public init(identity: RawCaptureIdentity?, reason: String, receivedBytes: Int) {
        self.identity = identity; self.reason = reason; self.receivedBytes = receivedBytes
    }
}
public struct RawCaptureExportRecord: Codable, Equatable, Sendable {
    public let id: UUID
    public let identity: RawCaptureIdentity
    public let complete: Bool
    public let crc32: UInt32
    public let byteCount: Int
    public let iCount: Int
    public let qCount: Int
    public let szCount: Int
    public let dataBase64: String
    public let observations: RawCaptureObservations?
    private enum CodingKeys: String, CodingKey {
        case id, identity, complete, crc32
        case byteCount = "byte_count", iCount = "i_count", qCount = "q_count", szCount = "sz_count"
        case dataBase64 = "data_base64"
        case observations
    }
}
public struct RawCaptureExport: Codable, Equatable, Sendable {
    public let version: Int
    public let captures: [RawCaptureExportRecord]
    public let incomplete: [RawCaptureIncomplete]
}

/// Shared durable and shot-associated evidence retention bound. The index
/// remains version 1 so an existing 20-record store can reopen and grow.
public enum RawCaptureRetention {
    public static let limit = 100
    public static let maxIndexBytes = 512 * 1024
}

/// Synchronous file operations are deliberately isolated from the BLE/UI
/// callback. Callers schedule this store on a background queue.
public final class RawCaptureStore: @unchecked Sendable {
    private struct Index: Codable {
        var version = 1
        var generation: UInt64 = 0
        var captures: [RawCaptureRecord] = []
        var incomplete: [RawCaptureIncomplete] = []
    }
    private let root: URL
    private let removeFile: (URL) throws -> Void
    private let lock = NSLock()
    private let limit = RawCaptureRetention.limit
    public init(root: URL, removeFile: @escaping (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        self.root = root; self.removeFile = removeFile
    }
    private var indexURL: URL { root.appendingPathComponent("index.json") }
    private func fileURL(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString + ".oprc") }
    private func readIndex() throws -> Index {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return Index() }
        let data = try Data(contentsOf: indexURL)
        guard data.count <= RawCaptureRetention.maxIndexBytes else { throw RawCaptureError.invalidLength }
        let value = try JSONDecoder().decode(Index.self, from: data)
        guard value.version == 1, value.captures.count <= limit, value.incomplete.count <= limit,
              Set(value.captures.map(\.id)).count == value.captures.count else { throw RawCaptureError.malformed }
        return value
    }
    private func writeIndex(_ index: Index) throws {
        let data = try JSONEncoder().encode(index)
        guard index.captures.count <= limit, index.incomplete.count <= limit,
              Set(index.captures.map(\.id)).count == index.captures.count,
              data.count <= RawCaptureRetention.maxIndexBytes else { throw RawCaptureError.invalidLength }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try data.write(to: indexURL, options: .atomic)
    }
    private func removeOrphans(_ index: Index) {
        let owned = Set(index.captures.map { $0.id.uuidString + ".oprc" })
        guard let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "oprc" && !owned.contains(file.lastPathComponent) {
            guard UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
    public func records() throws -> [RawCaptureRecord] {
        lock.lock(); defer { lock.unlock() }
        let index = try readIndex(); removeOrphans(index); return index.captures
    }
    /// Reads one already-indexed capture after checking the same metadata and
    /// CRC invariants used by export. Experimental processing therefore sees
    /// the exact durable bytes, never a UI transfer buffer.
    public func data(for record: RawCaptureRecord) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        let index = try readIndex()
        guard index.captures.contains(where: { $0.id == record.id && $0.identity == record.identity }) else {
            throw RawCaptureError.identityMismatch
        }
        let data = try Data(contentsOf: fileURL(record.id))
        let metadata = try RawCaptureCodec.decode(data, expectedCRC: record.metadata.crc32)
        guard metadata == record.metadata else { throw RawCaptureError.identityMismatch }
        return data
    }
    public func generation() throws -> UInt64 {
        lock.lock(); defer { lock.unlock() }; return try readIndex().generation
    }
    public func save(_ data: Data, crc: UInt32, identity: RawCaptureIdentity,
                     expectedGeneration: UInt64? = nil) throws {
        let metadata = try RawCaptureCodec.decode(data, expectedCRC: crc)
        guard identity.token != 0, !identity.deviceID.isEmpty, identity.deviceID.utf8.count <= 128,
              !identity.connectionID.isEmpty, identity.connectionID.utf8.count <= 128,
              identity.sequence == metadata.sequence, identity.completedAtUS == metadata.completedAtUS else { throw RawCaptureError.identityMismatch }
        lock.lock(); defer { lock.unlock() }
        var index = try readIndex()
        if let expectedGeneration, index.generation != expectedGeneration { throw RawCaptureError.identityMismatch }
        if index.captures.contains(where: { $0.identity == identity }) { return }
        let record = RawCaptureRecord(id: UUID(), identity: identity, metadata: metadata, receivedAt: Date())
        let file = fileURL(record.id)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        guard !FileManager.default.fileExists(atPath: file.path) else { throw RawCaptureError.identityMismatch }
        var evicted: [RawCaptureRecord] = []
        do {
            try data.write(to: file, options: .atomic)
            guard try Data(contentsOf: file) == data else { throw RawCaptureError.malformed }
            index.captures.append(record)
            evicted = Array(index.captures.prefix(max(0, index.captures.count - limit)))
            index.captures = Array(index.captures.suffix(limit))
            try writeIndex(index)
        } catch { try? FileManager.default.removeItem(at: file); throw error }
        for old in evicted { try? FileManager.default.removeItem(at: fileURL(old.id)) }
    }
    public func recordIncomplete(_ value: RawCaptureIncomplete, expectedGeneration: UInt64? = nil) throws {
        guard value.reason.utf8.count <= 128, value.receivedBytes >= 0, value.receivedBytes <= RawCaptureCodec.maxBytes else { throw RawCaptureError.malformed }
        lock.lock(); defer { lock.unlock() }
        var index = try readIndex()
        if let expectedGeneration, index.generation != expectedGeneration { throw RawCaptureError.identityMismatch }
        index.incomplete.append(value); index.incomplete = Array(index.incomplete.suffix(limit)); try writeIndex(index)
    }
    public func export() throws -> RawCaptureExport {
        lock.lock(); defer { lock.unlock() }
        let index = try readIndex(); var captures: [RawCaptureExportRecord] = []; var incomplete = index.incomplete
        for record in index.captures {
            do {
                let data = try Data(contentsOf: fileURL(record.id))
                let metadata = try RawCaptureCodec.decode(data, expectedCRC: record.metadata.crc32)
                guard metadata == record.metadata, metadata.sequence == record.identity.sequence,
                      metadata.completedAtUS == record.identity.completedAtUS else { throw RawCaptureError.identityMismatch }
                captures.append(RawCaptureExportRecord(id: record.id, identity: record.identity, complete: true,
                    crc32: metadata.crc32, byteCount: data.count, iCount: metadata.iCount, qCount: metadata.qCount,
                    szCount: metadata.szCount, dataBase64: data.base64EncodedString(),
                    observations: RawCaptureObservations.fromVerifiedData(data, metadata: metadata)))
            } catch { incomplete.append(RawCaptureIncomplete(identity: record.identity, reason: "stored_capture_unreadable", receivedBytes: 0)) }
        }
        return RawCaptureExport(version: 1, captures: captures, incomplete: Array(incomplete.suffix(limit)))
    }
    public func clear() throws {
        lock.lock(); defer { lock.unlock() }
        let index = try readIndex()
        guard index.generation != UInt64.max else { throw RawCaptureError.malformed }
        var cleared = Index(); cleared.generation = index.generation + 1
        try writeIndex(cleared)
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var failure: Error?
        for file in files where file.pathExtension == "oprc" && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
            do { try removeFile(file) } catch { if failure == nil { failure = error } }
        }
        if let failure { throw failure }
    }
}
