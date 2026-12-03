// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

public enum ValidationStoreError: Error, Equatable, LocalizedError {
    case corrupt(URL), unsupportedSchema(found: Int, supported: Int), missingSession, missingAttempt, invalidPath, storageUnavailable, sessionActive
    public var errorDescription: String {
        switch self { case .corrupt(let url): return "Validation archive is unreadable at \(url.lastPathComponent). Existing files were left unchanged."; case .unsupportedSchema(let found, let supported): return "Validation archive schema \(found) is newer than this app (supports \(supported))."; case .missingSession: return "Validation session not found."; case .missingAttempt: return "Validation attempt not found."; case .invalidPath: return "Validation archive path is invalid."; case .storageUnavailable: return "Validation storage is unavailable."; case .sessionActive: return "Another validation session is recording. Pause or end it before starting a new session." }
    }
}

/// A durable archive independent of the rolling practice/history and raw
/// stores. All mutations are serialized and each session metadata write is
/// atomic. The store deliberately does not perform automatic eviction.
public final class ValidationSessionStore: @unchecked Sendable {
    public static let supportedSchema = 1
    private struct Index: Codable { var schemaVersion: Int = ValidationSessionStore.supportedSchema; var sessions: [ValidationSessionSummary] = [] }
    private let root: URL
    private let fileManager: FileManager
    private let queue: DispatchQueue
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    private struct PendingAsset: Codable {
        enum Kind: String, Codable { case photo, raw }
        let id: UUID
        let kind: Kind
        let sessionID: UUID
        let attemptID: UUID?
        let relativePath: String?
        let identity: RawCaptureIdentity?
        let filename: String?
        let mimeType: String?
        let byteCount: Int
        let crc32: UInt32?
        let complete: Bool
        let reason: String?
        let receivedAt: Date
    }

    public init(root: URL, fileManager: FileManager = .default) throws {
        self.root = root; self.fileManager = fileManager; self.queue = DispatchQueue(label: "com.opslaunch.validation-store", qos: .utility)
        self.encoder = JSONEncoder(); self.encoder.dateEncodingStrategy = .iso8601; self.encoder.outputFormatting = [.sortedKeys]
        self.decoder = JSONDecoder(); self.decoder.dateDecodingStrategy = .iso8601
        try queue.sync { try self.ensureRoot() }
    }

    public static func applicationSupportStore(fileManager: FileManager = .default) throws -> Self {
        guard let support = try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { throw ValidationStoreError.storageUnavailable }
        return try Self(root: support.appendingPathComponent("OPSLaunch", isDirectory: true).appendingPathComponent("validation", isDirectory: true), fileManager: fileManager)
    }

    public func list() throws -> [ValidationSessionSummary] {
        try queue.sync {
            try repairAllSessionsLocked(now: Date())
            return try readIndex().sessions.sorted { $0.updatedAt > $1.updatedAt }
        }
    }
    public func sessions() throws -> [ValidationSession] {
        try queue.sync {
            try repairAllSessionsLocked(now: Date())
            // Bulk reads should remain useful when one indexed payload is
            // corrupt, from a newer schema, or missing. Keep those summaries
            // addressable through session(id:) so callers still receive the
            // precise error for the individual archive.
            return try readIndex().sessions.sorted { $0.updatedAt > $1.updatedAt }.compactMap { try? readSession(id: $0.id) }
        }
    }
    public func session(id: UUID) throws -> ValidationSession {
        try queue.sync {
            var value = try readSession(id: id)
            if repairDuplicateSourcesLocked(&value, now: Date()) {
                try writeSession(value); try refreshIndex()
            }
            return value
        }
    }

    @discardableResult public func start(settings: ValidationSessionSettings, id: UUID = UUID(), now: Date = Date()) throws -> ValidationSession {
        try queue.sync {
            let value = ValidationSession(id: id, createdAt: now, updatedAt: now, status: .active, settings: settings)
            try writeSession(value); try refreshIndex(); return value
        }
    }
    @discardableResult public func pause(sessionID: UUID, now: Date = Date()) throws -> ValidationSession { try transition(sessionID, status: .paused, now: now) }
    @discardableResult public func resume(sessionID: UUID, now: Date = Date()) throws -> ValidationSession { try transition(sessionID, status: .active, now: now) }
    @discardableResult public func end(sessionID: UUID, now: Date = Date()) throws -> ValidationSession { try transition(sessionID, status: .ended, now: now) }

    @discardableResult public func addAttempt(sessionID: UUID, attempt: ValidationAttempt? = nil, now: Date = Date()) throws -> ValidationAttempt {
        try queue.sync {
            var value = try readSession(id: sessionID)
            if repairDuplicateSourcesLocked(&value, now: now) { try writeSession(value); try refreshIndex() }
            var next = attempt ?? ValidationAttempt(createdAt: now, updatedAt: now, sourceProfile: value.settings.sourceLabel)
            if value.attempts.contains(where: { $0.id == next.id }) { return value.attempts.first(where: { $0.id == next.id })! }
            if let shotID = next.shotID, value.detachedShotIDs.contains(shotID) { throw ValidationModelError.conflictingLink }
            next = ValidationAttempt(id: next.id, ordinal: value.attempts.count + 1, createdAt: next.createdAt, updatedAt: now, status: next.status, clubID: next.clubID, clubName: next.clubName, sourceProfile: next.sourceProfile.isEmpty ? value.settings.sourceLabel : next.sourceProfile, sourceCaptureIdentity: next.sourceCaptureIdentity, shotID: next.shotID, referenceValues: next.referenceValues, referenceConflicts: next.referenceConflicts, shot: next.shot, sourceShotID: next.sourceShotID, sourceShot: next.sourceShot, historicalComparisonShots: next.historicalComparisonShots, sourceProvenance: next.sourceProvenance, photos: next.photos, rawArchives: next.rawArchives, evidence: next.evidence, notes: next.notes)
            // Raw can arrive before the corresponding shot/attempt.  Reconcile
            // only on the complete identity (device, connection, sequence,
            // completion time, and token when the attempt knows it); never
            // attach by sequence or latest-shot heuristics.
            if let source = next.sourceCaptureIdentity, !source.deviceID.isEmpty,
               !source.connectionID.isEmpty {
                let candidates = value.rawArchives.filter { archive in
                    archive.identity.deviceID == source.deviceID &&
                    archive.identity.connectionID == source.connectionID &&
                    archive.identity.sequence == source.sequence &&
                    archive.identity.completedAtUS == source.completedAtUS &&
                    (source.token == nil || source.token == archive.identity.token)
                }
                let tokens = Set(candidates.map { $0.identity.token })
                let matching = tokens.count == 1 ? candidates : []
                if !matching.isEmpty {
                    next.rawArchives.append(contentsOf: matching)
                    value.rawArchives.removeAll { archive in matching.contains(where: { $0.id == archive.id }) }
                }
            }
            value.attempts.append(next); value.updatedAt = now; try writeSession(value); try refreshIndex(); return next
        }
    }

    /// Creates or enriches one automatic source attempt while holding the
    /// serialized store owner.  The UI projection is intentionally not
    /// consulted for this decision: two callbacks racing before a published
    /// refresh both observe the same durable outcome.
    public func upsertSourceAttempt(sessionID: UUID,
                                    sourceShot: ValidationShotSnapshot,
                                    sourceCaptureIdentity: ValidationSourceCaptureIdentity,
                                    sourceProfile: String,
                                    clubID: UUID? = nil,
                                    clubName: String? = nil,
                                    allowCreate: Bool,
                                    now: Date = Date()) throws -> ValidationSourceUpsertResult {
        try queue.sync {
            // A live shot may not have an experimental-IQ connection.  The
            // device/sequence/completion tuple remains the source identity;
            // an empty connection is an unknown value, not a conflict.
            guard !sourceCaptureIdentity.deviceID.isEmpty else { throw ValidationModelError.invalidIdentity }
            var value = try readSession(id: sessionID)
            if repairDuplicateSourcesLocked(&value, now: now) { try writeSession(value); try refreshIndex() }
            let candidates = value.attempts.indices.filter { index in
                let attempt = value.attempts[index]
                return attempt.sourceShotID == sourceShot.shotID ||
                    (attempt.sourceShotID == nil && attempt.shotID == sourceShot.shotID)
            }
            if let index = candidates.first {
                guard candidates.allSatisfy({ sourceIdentityCompatible(value.attempts[$0].sourceCaptureIdentity, sourceCaptureIdentity) }) else {
                    throw ValidationModelError.conflictingSourceIdentity
                }
                var current = value.attempts[index]
                guard sourceIdentityCompatible(current.sourceCaptureIdentity, sourceCaptureIdentity) else {
                    throw ValidationModelError.conflictingSourceIdentity
                }
                current.sourceCaptureIdentity = current.sourceCaptureIdentity ?? sourceCaptureIdentity
                current.sourceShotID = current.sourceShotID ?? sourceShot.shotID
                current.sourceShot = mergeSnapshot(current: current.sourceShot ?? current.shot, update: sourceShot)
                if current.shotID == sourceShot.shotID {
                    current.shot = mergeSnapshot(current: current.shot, update: sourceShot)
                }
                if current.clubID == nil { current.clubID = clubID }
                if current.clubName == nil { current.clubName = clubName }
                current.updatedAt = now
                value.attempts[index] = current; value.updatedAt = now
                try writeSession(value); try refreshIndex()
                return .existing(current.id)
            }
            guard allowCreate, !value.detachedShotIDs.contains(sourceShot.shotID) else { return .notFound }
            let attempt = ValidationAttempt(createdAt: now, updatedAt: now, status: .draft,
                                            clubID: clubID, clubName: clubName,
                                            sourceProfile: sourceProfile,
                                            sourceCaptureIdentity: sourceCaptureIdentity,
                                            shotID: sourceShot.shotID, shot: sourceShot,
                                            sourceShotID: sourceShot.shotID, sourceShot: sourceShot)
            let added = try addAttemptLocked(session: value, attempt: attempt, now: now)
            return .created(added.id)
        }
    }

    /// Coalesces only attempts that share the same immutable source UUID and
    /// a compatible full capture identity.  The complete pre-repair records
    /// are written into the same atomic session snapshot as repair history.
    @discardableResult public func repairDuplicateSources(sessionID: UUID, now: Date = Date()) throws -> ValidationSession {
        try queue.sync {
            var value = try readSession(id: sessionID)
            if repairDuplicateSourcesLocked(&value, now: now) {
                try writeSession(value); try refreshIndex()
            }
            return value
        }
    }

    @discardableResult public func updateAttempt(sessionID: UUID, attempt: ValidationAttempt, now: Date = Date()) throws -> ValidationAttempt {
        try queue.sync {
            var value = try readSession(id: sessionID); guard let index = value.attempts.firstIndex(where: { $0.id == attempt.id }) else { throw ValidationStoreError.missingAttempt }
            var updated = attempt; updated.updatedAt = now; value.attempts[index] = updated; value.updatedAt = now; try writeSession(value); try refreshIndex(); return updated
        }
    }

    public func photoFileURL(sessionID: UUID, attemptID: UUID, photoID: UUID) throws -> URL {
        try queue.sync {
            let value = try readSession(id: sessionID)
            guard let attempt = value.attempts.first(where: { $0.id == attemptID }),
                  let photo = attempt.photos.first(where: { $0.id == photoID }) else { throw ValidationStoreError.missingAttempt }
            return try safeURL(photo.relativePath, under: sessionDirectory(sessionID))
        }
    }

    /// Persists only fields owned by the reference editor.  Captures and
    /// diagnostics can arrive while the editor is open, so replacing the
    /// whole stale value would silently erase them.
    @discardableResult public func saveEditableAttempt(sessionID: UUID, attemptID: UUID,
                                                       referenceValues: [ValidationMetricValue],
                                                       status: ValidationAttemptStatus,
                                                       notes: String?, clubID: UUID? = nil,
                                                       clubName: String? = nil, now: Date = Date()) throws -> ValidationAttempt {
        try queue.sync {
            var value = try readSession(id: sessionID)
            guard let index = value.attempts.firstIndex(where: { $0.id == attemptID }) else { throw ValidationStoreError.missingAttempt }
            var current = value.attempts[index]
            current.referenceValues = referenceValues
            current.referenceConflicts = []
            current.status = status
            current.notes = notes
            if clubID != nil { current.clubID = clubID }
            if clubName != nil { current.clubName = clubName }
            current.updatedAt = now
            value.attempts[index] = current; value.updatedAt = now
            try writeSession(value); try refreshIndex(); return current
        }
    }

    @discardableResult public func unlinkAttempt(sessionID: UUID, attemptID: UUID, now: Date = Date()) throws -> ValidationAttempt {
        try queue.sync {
            var value = try readSession(id: sessionID)
            guard let index = value.attempts.firstIndex(where: { $0.id == attemptID }) else { throw ValidationStoreError.missingAttempt }
            var current = value.attempts[index]
            preserveLegacySourceIfSafe(&current)
            if let shotID = current.shotID, !value.detachedShotIDs.contains(shotID) { value.detachedShotIDs.append(shotID) }
            current.shotID = nil; current.shot = nil
            if current.status == .saved { current.status = current.referenceValues.isEmpty && current.photos.isEmpty ? .draft : .incomplete }
            current.updatedAt = now; value.attempts[index] = current; value.updatedAt = now
            try writeSession(value); try refreshIndex(); return current
        }
    }

    /// Late normal/IQ analysis updates only the immutable shot snapshot on
    /// the current durable attempt, retaining refs/photos/raw/evidence.
    @discardableResult public func updateShotSnapshot(sessionID: UUID, attemptID: UUID,
                                                      snapshot: ValidationShotSnapshot, now: Date = Date()) throws -> ValidationAttempt {
        try queue.sync {
            var value = try readSession(id: sessionID)
            guard let index = value.attempts.firstIndex(where: { $0.id == attemptID }) else { throw ValidationStoreError.missingAttempt }
            var current = value.attempts[index]
            guard current.shotID == snapshot.shotID else { throw ValidationModelError.conflictingLink }
            current.shot = mergeSnapshot(current: current.shot, update: snapshot); current.updatedAt = now
            value.attempts[index] = current; value.updatedAt = now
            try writeSession(value); try refreshIndex(); return current
        }
    }

    /// Refreshes every immutable source/link context for this shot ID. An
    /// automatic source attempt and a separate comparison attempt can both
    /// legitimately reference the same shot after explicit relinking.
    @discardableResult public func updateSourceSnapshot(sessionID: UUID, snapshot: ValidationShotSnapshot,
                                                        now: Date = Date()) throws -> [ValidationAttempt] {
        try queue.sync {
            var value = try readSession(id: sessionID)
            var changed: [ValidationAttempt] = []
            for index in value.attempts.indices {
                var current = value.attempts[index]
                var didChange = false
                if current.sourceShotID == snapshot.shotID {
                    current.sourceShot = mergeSnapshot(current: current.sourceShot, update: snapshot); didChange = true
                }
                if current.shotID == snapshot.shotID {
                    current.shot = mergeSnapshot(current: current.shot, update: snapshot); didChange = true
                }
                guard didChange else { continue }
                current.updatedAt = now; value.attempts[index] = current; changed.append(current)
            }
            guard !changed.isEmpty else { throw ValidationStoreError.missingAttempt }
            value.updatedAt = now; try writeSession(value); try refreshIndex(); return changed
        }
    }

    /// Late analysis snapshots commonly contain only newly-derived values.
    /// Keep the original immutable capture/profile context when those updates
    /// omit it, so a correction cannot erase club or source identity metadata.
    private func mergeSnapshot(current: ValidationShotSnapshot?, update: ValidationShotSnapshot) -> ValidationShotSnapshot {
        guard let current else { return update }
        let protocolVersion = update.protocolVersion == "OP/1.0" && current.protocolVersion != "OP/1.0" ? current.protocolVersion : update.protocolVersion
        let currentFull = current.fullShotJSON ?? Data()
        let updateFull = update.fullShotJSON ?? Data()
        let fullShotJSON = updateFull.count >= currentFull.count ? update.fullShotJSON : current.fullShotJSON
        return ValidationShotSnapshot(shotID: update.shotID,
                                      deviceID: update.deviceID.isEmpty ? current.deviceID : update.deviceID,
                                      connectionID: update.connectionID ?? current.connectionID,
                                      sequence: update.sequence == 0 ? current.sequence : update.sequence,
                                      capturedAt: update.capturedAt,
                                      completedAtUS: update.completedAtUS ?? current.completedAtUS,
                                      clubID: update.clubID ?? current.clubID,
                                      clubName: update.clubName ?? current.clubName,
                                      firmwareVersion: update.firmwareVersion ?? current.firmwareVersion,
                                      protocolVersion: protocolVersion,
                                      sensorValues: mergeMetricValues(current.sensorValues, update.sensorValues, preserveSources: false),
                                      experimentalValues: mergeMetricValues(current.experimentalValues, update.experimentalValues, preserveSources: true),
                                      fullShotJSON: fullShotJSON)
    }

    private func mergeMetricValues(_ current: [ValidationMetricValue], _ update: [ValidationMetricValue], preserveSources: Bool) -> [ValidationMetricValue] {
        var result = current
        for value in update {
            if let index = result.firstIndex(where: { $0.metric == value.metric && (!preserveSources || $0.source == value.source) }) { result[index] = value }
            else { result.append(value) }
        }
        return result
    }

    /// Explicit linkage is the only way a reference-only attempt acquires a
    /// sensor shot. A shot may not silently move between attempts.
    @discardableResult public func relinkAttempt(sessionID: UUID, attemptID: UUID, shot: ValidationShotSnapshot, now: Date = Date()) throws -> ValidationAttempt {
        try queue.sync {
            var value = try readSession(id: sessionID); guard let index = value.attempts.firstIndex(where: { $0.id == attemptID }) else { throw ValidationStoreError.missingAttempt }
            if value.attempts.contains(where: { $0.id != attemptID && $0.shotID == shot.shotID }) { throw ValidationModelError.conflictingLink }
            var attempt = value.attempts[index]
            preserveLegacySourceIfSafe(&attempt)
            attempt.shotID = shot.shotID; attempt.shot = shot; attempt.updatedAt = now
            value.detachedShotIDs.removeAll { $0 == shot.shotID }
            if attempt.status == .draft || attempt.status == .awaitingImageInterpretation { attempt.status = attempt.referenceValues.isEmpty && attempt.photos.isEmpty ? .incomplete : .saved }
            value.attempts[index] = attempt; value.updatedAt = now; try writeSession(value); try refreshIndex(); return attempt
        }
    }

    /// Backfills source context for pre-sourceShot archives only when the
    /// existing full snapshot agrees with every known immutable identity.
    /// If raw/source identity conflicts, preserve the full comparison in
    /// history and mark provenance unknown instead of inventing an origin.
    private func preserveLegacySourceIfSafe(_ attempt: inout ValidationAttempt) {
        guard attempt.sourceShot == nil, let comparison = attempt.shot else { return }
        let identityMatches: (ValidationSourceCaptureIdentity) -> Bool = { source in
            source.deviceID == comparison.deviceID && source.connectionID == (comparison.connectionID ?? "") && source.sequence == comparison.sequence && source.completedAtUS == comparison.completedAtUS
        }
        let sourceOK = attempt.sourceCaptureIdentity.map(identityMatches) ?? true
        let rawOK = attempt.rawArchives.allSatisfy {
            $0.identity.deviceID == comparison.deviceID && $0.identity.connectionID == (comparison.connectionID ?? "") && $0.identity.sequence == comparison.sequence && $0.identity.completedAtUS == comparison.completedAtUS
        }
        if sourceOK && rawOK {
            attempt.sourceShotID = comparison.shotID
            attempt.sourceShot = comparison
            attempt.sourceProvenance = "legacy_inferred"
        } else {
            if !attempt.historicalComparisonShots.contains(where: { $0.shotID == comparison.shotID }) { attempt.historicalComparisonShots.append(comparison) }
            attempt.sourceProvenance = "unknown_legacy_conflict"
        }
    }

    @discardableResult public func saveReference(sessionID: UUID, attemptID: UUID, values: [ValidationMetricValue], status: ValidationAttemptStatus = .saved, now: Date = Date()) throws -> ValidationAttempt {
        try queue.sync {
            var value = try readSession(id: sessionID); guard let index = value.attempts.firstIndex(where: { $0.id == attemptID }) else { throw ValidationStoreError.missingAttempt }
            var attempt = value.attempts[index]; attempt.referenceValues = values; attempt.referenceConflicts = []; attempt.status = status; attempt.updatedAt = now; value.attempts[index] = attempt; value.updatedAt = now; try writeSession(value); try refreshIndex(); return attempt
        }
    }

    @discardableResult public func skipAttempt(sessionID: UUID, attemptID: UUID, reason: String? = nil, now: Date = Date()) throws -> ValidationAttempt {
        try queue.sync {
            var value = try readSession(id: sessionID); guard let index = value.attempts.firstIndex(where: { $0.id == attemptID }) else { throw ValidationStoreError.missingAttempt }
            var attempt = value.attempts[index]; attempt.status = .skipped; attempt.notes = reason ?? attempt.notes; attempt.updatedAt = now; value.attempts[index] = attempt; value.updatedAt = now; try writeSession(value); try refreshIndex(); return attempt
        }
    }

    @discardableResult public func importPhoto(sessionID: UUID, attemptID: UUID, data: Data, filename: String? = nil, mimeType: String = "image/jpeg", now: Date = Date()) throws -> ValidationPhoto {
        try queue.sync {
            var value = try readSession(id: sessionID); guard let index = value.attempts.firstIndex(where: { $0.id == attemptID }) else { throw ValidationStoreError.missingAttempt }
            let id = UUID(); let extensionName = Self.safeExtension(filename: filename, mimeType: mimeType); let relative = "photos/\(id.uuidString).\(extensionName)"; let destination = try safeURL(relative, under: sessionDirectory(value.id)); let pending = PendingAsset(id: id, kind: .photo, sessionID: sessionID, attemptID: attemptID, relativePath: relative, identity: nil, filename: filename, mimeType: mimeType, byteCount: data.count, crc32: nil, complete: true, reason: nil, receivedAt: now); try writePending(pending); do { try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true); try data.write(to: destination, options: .atomic) } catch { throw error }
            let photo = ValidationPhoto(id: id, relativePath: relative, originalFilename: filename, mimeType: mimeType, byteCount: data.count, importedAt: now)
            var attempt = value.attempts[index]; attempt.photos.append(photo); attempt.status = attempt.referenceValues.isEmpty ? .awaitingImageInterpretation : .saved; attempt.updatedAt = now; value.attempts[index] = attempt; value.updatedAt = now; do { try writeSession(value); try refreshIndex(); try removePending(id: id) } catch { throw error }; return photo
        }
    }

    @discardableResult public func appendEvidence(sessionID: UUID, attemptID: UUID? = nil, evidence: ValidationDiagnosticEvidence, now: Date = Date()) throws -> ValidationDiagnosticEvidence {
        try queue.sync {
            var value = try readSession(id: sessionID)
            if let attemptID {
                guard let index = value.attempts.firstIndex(where: { $0.id == attemptID }) else { throw ValidationStoreError.missingAttempt }
                guard !value.attempts[index].evidence.contains(where: { $0.id == evidence.id }) else { return evidence }
                value.attempts[index].evidence.append(evidence); value.attempts[index].updatedAt = now
            } else if !value.diagnostics.contains(where: { $0.id == evidence.id }) { value.diagnostics.append(evidence) }
            value.updatedAt = now; try writeSession(value); try refreshIndex(); return evidence
        }
    }

    /// Archives complete or incomplete raw captures before normal rolling-store
    /// eviction. Replaying the same five-field identity is idempotent.
    @discardableResult public func archiveRaw(sessionID: UUID, attemptID: UUID? = nil, identity: RawCaptureIdentity, data: Data? = nil, complete: Bool = true, reason: String? = nil, now: Date = Date()) throws -> ValidationRawArchive {
        try queue.sync {
            var value = try readSession(id: sessionID)
            if let existing = allRawArchives(in: value).first(where: { $0.identity == identity }) { return existing }
            var relative: String?; var crc: UInt32?
            let archiveID = UUID()
            if let data, complete { crc = RawCaptureCodec.crc32(data); relative = "raw/\(archiveID.uuidString).oprc" }
            let pending = PendingAsset(id: archiveID, kind: .raw, sessionID: sessionID, attemptID: attemptID, relativePath: relative,
                                       identity: identity, filename: nil, mimeType: nil, byteCount: data?.count ?? 0,
                                       crc32: crc, complete: complete, reason: reason, receivedAt: now)
            try writePending(pending)
            if let data, complete, let relative { let destination = try safeURL(relative, under: sessionDirectory(value.id)); try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true); try data.write(to: destination, options: .atomic) }
            let archive = ValidationRawArchive(id: archiveID, identity: identity, relativePath: relative, byteCount: data?.count ?? 0, crc32: crc, complete: complete, reason: reason, receivedAt: now)
            if let attemptID, let index = value.attempts.firstIndex(where: { $0.id == attemptID }) { value.attempts[index].rawArchives.append(archive); value.attempts[index].updatedAt = now }
            else {
                let matchingIndices = value.attempts.indices.filter { index in
                    guard let source = value.attempts[index].sourceCaptureIdentity,
                          !source.deviceID.isEmpty, !source.connectionID.isEmpty,
                          source.deviceID == identity.deviceID,
                          source.connectionID == identity.connectionID,
                          source.sequence == identity.sequence,
                          source.completedAtUS == identity.completedAtUS else { return false }
                    return source.token == nil || source.token == identity.token
                }
                let knownTokens = allRawArchives(in: value).filter {
                    $0.identity.deviceID == identity.deviceID && $0.identity.connectionID == identity.connectionID &&
                    $0.identity.sequence == identity.sequence && $0.identity.completedAtUS == identity.completedAtUS
                }.map { $0.identity.token }
                let tokenConflict = knownTokens.contains(where: { $0 != identity.token })
                if matchingIndices.count == 1 && !tokenConflict {
                    let index = matchingIndices[0]
                    value.attempts[index].rawArchives.append(archive); value.attempts[index].updatedAt = now
                } else {
                    // A nil shot token may use the shared immutable fields,
                    // but an ambiguous candidate or a different known token
                    // stays session-level for explicit later relinking.
                    value.rawArchives.append(archive)
                }
            }
            value.updatedAt = now; try writeSession(value); try refreshIndex(); try removePending(id: archiveID); return archive
        }
    }

    public func delete(sessionID: UUID) throws {
        try queue.sync {
            let directory = sessionDirectory(sessionID)
            if fileManager.fileExists(atPath: directory.path) {
                try fileManager.removeItem(at: directory)
            }
            try removePendingAssetsLocked(sessionID: sessionID)
            // refreshIndex preserves unreadable summaries for diagnostics, but
            // an explicit delete is authoritative for this one identity. The
            // directory is removed before the index is atomically rewritten;
            // if the rewrite fails, a retry can safely remove the ghost.
            try refreshIndex(excluding: Set([sessionID]))
        }
    }

    public func packageInput(sessionID: UUID) throws -> ValidationPackageInput {
        try queue.sync {
            var session = try readSession(id: sessionID)
            if repairDuplicateSourcesLocked(&session, now: Date()) { try writeSession(session); try refreshIndex() }
            var photos: [ValidationPackagePhoto] = []; var raw: [ValidationPackageRaw] = []; var photoIDs = Set<UUID>(); var rawIDs = Set<UUID>(); var rawIdentities: [RawCaptureIdentity] = []
            for attempt in session.attempts {
                for photo in attempt.photos where photoIDs.insert(photo.id).inserted { photos.append(ValidationPackagePhoto(photo: photo, fileURL: try? safeURL(photo.relativePath, under: sessionDirectory(session.id)))) }
                for archive in attempt.rawArchives where rawIDs.insert(archive.id).inserted && !rawIdentities.contains(archive.identity) { rawIdentities.append(archive.identity); let fileURL = archive.relativePath.flatMap { try? safeURL($0, under: sessionDirectory(session.id)) }; raw.append(ValidationPackageRaw(archive: archive, fileURL: fileURL)) }
            }
            for archive in session.rawArchives where rawIDs.insert(archive.id).inserted && !rawIdentities.contains(archive.identity) { rawIdentities.append(archive.identity); let fileURL = archive.relativePath.flatMap { try? safeURL($0, under: sessionDirectory(session.id)) }; raw.append(ValidationPackageRaw(archive: archive, fileURL: fileURL)) }
            return ValidationPackageInput(session: session, photos: photos, raw: raw)
        }
    }

    /// Finds the one already-owned attempt for a late raw result.  This is
    /// deliberately stricter than the rolling raw store: the four shared
    /// immutable fields must match, and a token (when the shot knows one)
    /// must match exactly.  Multiple candidate attempts are ambiguous and
    /// therefore remain session-level for explicit correction.
    public func sessionIDForOwnedRaw(identity: RawCaptureIdentity) throws -> UUID? {
        try queue.sync {
            let values = try readIndex().sessions.sorted { $0.updatedAt > $1.updatedAt }.map { try readSession(id: $0.id) }
            var directSessionIDs = Set<UUID>()
            var attemptOwners = Set<String>()
            for session in values {
                if session.rawArchives.contains(where: { $0.identity == identity }) {
                    directSessionIDs.insert(session.id)
                }
                for attempt in session.attempts {
                    if attempt.rawArchives.contains(where: { $0.identity == identity }) {
                        directSessionIDs.insert(session.id)
                    }
                    guard let source = attempt.sourceCaptureIdentity,
                          source.deviceID == identity.deviceID,
                          source.connectionID == identity.connectionID,
                          source.sequence == identity.sequence,
                          source.completedAtUS == identity.completedAtUS,
                          (source.token == nil || source.token == identity.token) else { continue }
                    attemptOwners.insert("\(session.id.uuidString)|\(attempt.id.uuidString)")
                }
            }
            if directSessionIDs.count == 1 { return directSessionIDs.first }
            guard attemptOwners.count == 1, let owner = attemptOwners.first,
                  let sessionText = owner.split(separator: "|", maxSplits: 1).first,
                  let sessionID = UUID(uuidString: String(sessionText)) else { return nil }
            return sessionID
        }
    }

    private func addAttemptLocked(session: ValidationSession, attempt: ValidationAttempt, now: Date) throws -> ValidationAttempt {
        var value = session
        var next = attempt
        if value.attempts.contains(where: { $0.id == next.id }) { return value.attempts.first(where: { $0.id == next.id })! }
        if let shotID = next.shotID, value.detachedShotIDs.contains(shotID) { throw ValidationModelError.conflictingLink }
        next.ordinal = value.attempts.count + 1
        next.updatedAt = now
        if next.sourceProfile.isEmpty { next.sourceProfile = value.settings.sourceLabel }
        if let source = next.sourceCaptureIdentity, !source.deviceID.isEmpty, !source.connectionID.isEmpty {
            let candidates = value.rawArchives.filter { archive in
                archive.identity.deviceID == source.deviceID && archive.identity.connectionID == source.connectionID &&
                archive.identity.sequence == source.sequence && archive.identity.completedAtUS == source.completedAtUS &&
                (source.token == nil || source.token == archive.identity.token)
            }
            let tokens = Set(candidates.map { $0.identity.token })
            if tokens.count == 1, !candidates.isEmpty {
                next.rawArchives.append(contentsOf: candidates)
                value.rawArchives.removeAll { archive in candidates.contains(where: { $0.id == archive.id }) }
            }
        }
        value.attempts.append(next); value.updatedAt = now
        try writeSession(value); try refreshIndex(); return next
    }

    private func sourceIdentityCompatible(_ lhs: ValidationSourceCaptureIdentity?, _ rhs: ValidationSourceCaptureIdentity?) -> Bool {
        guard let lhs, let rhs else { return true }
        guard lhs.deviceID == rhs.deviceID,
              lhs.sequence == rhs.sequence else { return false }
        if !lhs.connectionID.isEmpty, !rhs.connectionID.isEmpty,
           lhs.connectionID != rhs.connectionID { return false }
        if let left = lhs.completedAtUS, let right = rhs.completedAtUS, left != right { return false }
        if let left = lhs.token, let right = rhs.token, left != right { return false }
        return true
    }

    private func mergeAttempts(_ attempts: [ValidationAttempt], canonical: ValidationAttempt, sourceID: UUID, now: Date) -> ValidationAttempt {
        var merged = canonical
        for other in attempts.dropFirst() {
            if merged.sourceCaptureIdentity == nil { merged.sourceCaptureIdentity = other.sourceCaptureIdentity }
            if merged.sourceShot == nil { merged.sourceShot = other.sourceShot }
            if let sourceShot = other.sourceShot { merged.sourceShot = mergeSnapshot(current: merged.sourceShot, update: sourceShot) }
            if let shot = other.shot {
                if merged.shotID == shot.shotID { merged.shot = mergeSnapshot(current: merged.shot, update: shot) }
                else if !merged.historicalComparisonShots.contains(where: { $0.shotID == shot.shotID }) { merged.historicalComparisonShots.append(shot) }
            }
            if merged.shotID == nil, let shotID = other.shotID, !otherIsDetached(merged, shotID: shotID) { merged.shotID = shotID; merged.shot = other.shot }
            if merged.clubID == nil { merged.clubID = other.clubID }
            if merged.clubName == nil { merged.clubName = other.clubName }
            if merged.sourceProvenance == nil { merged.sourceProvenance = other.sourceProvenance }
            for photo in other.photos where !merged.photos.contains(where: { $0.id == photo.id }) { merged.photos.append(photo) }
            for raw in other.rawArchives where !merged.rawArchives.contains(where: { $0.identity == raw.identity }) { merged.rawArchives.append(raw) }
            for item in other.evidence where !merged.evidence.contains(where: { $0.id == item.id }) { merged.evidence.append(item) }
            for item in other.historicalComparisonShots where !merged.historicalComparisonShots.contains(where: { $0.shotID == item.shotID }) { merged.historicalComparisonShots.append(item) }
            if statusRank(other.status) > statusRank(merged.status) { merged.status = other.status }
            if let notes = other.notes, !notes.isEmpty, merged.notes?.contains(notes) != true { merged.notes = [merged.notes, notes].compactMap { $0 }.joined(separator: "\n") }
        }
        let referenceInputs = attempts.flatMap { attempt in attempt.referenceValues.map { (attempt.id, $0) } }
        var values: [ValidationMetricValue] = []
        var conflicts = merged.referenceConflicts
        for metric in Set(referenceInputs.map { $0.1.metric }).sorted(by: { $0.rawValue < $1.rawValue }) {
            let entries = referenceInputs.filter { $0.1.metric == metric }
            var unique: [(UUID, ValidationMetricValue)] = []
            for entry in entries {
                let same = unique.contains { lhs in
                    lhs.1.unit == entry.1.unit && lhs.1.value == entry.1.value && lhs.1.source == entry.1.source
                }
                if !same { unique.append(entry) }
            }
            if unique.count == 1 { values.append(unique[0].1) }
            else if !unique.isEmpty {
                let conflict = ValidationReferenceConflict(metric: metric, values: unique.map(\.1), sourceAttemptIDs: unique.map(\.0))
                if !conflicts.contains(where: { $0.metric == metric }) { conflicts.append(conflict) }
            }
        }
        merged.referenceValues = values.filter { value in !conflicts.contains(where: { $0.metric == value.metric }) }
        merged.referenceConflicts = conflicts
        merged.updatedAt = now
        _ = sourceID
        return merged
    }

    /// Runs only while the caller owns `queue`.  Keeping this helper free of
    /// `queue.sync`/index refresh avoids a dispatch deadlock when repair is
    /// triggered by open, upsert, or export.
    @discardableResult
    private func repairDuplicateSourcesLocked(_ value: inout ValidationSession,
                                              now: Date) -> Bool {
        var consumed = Set<UUID>()
        var repairedHistory = value.repairHistory
        let groupedIDs = Dictionary(grouping: value.attempts.compactMap { attempt -> (UUID, ValidationAttempt)? in
            guard let sourceID = attempt.sourceShotID else { return nil }
            return (sourceID, attempt)
        }, by: { $0.0 })
        for (sourceID, pairs) in groupedIDs {
            let candidates = pairs.map(\.1).filter { attempt in
                pairs.map(\.1).allSatisfy { other in
                    other.id == attempt.id || sourceIdentityCompatible(attempt.sourceCaptureIdentity, other.sourceCaptureIdentity)
                }
            }.sorted { lhs, rhs in
                if lhs.ordinal != rhs.ordinal { return lhs.ordinal < rhs.ordinal }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                return lhs.id.uuidString < rhs.id.uuidString
            }
            guard candidates.count > 1 else { continue }
            let canonical = candidates[0]
            let merged = mergeAttempts(candidates, canonical: canonical, sourceID: sourceID, now: now)
            let originalIDs = candidates.map(\.id)
            repairedHistory.append(ValidationRepairRecord(createdAt: now,
                                                          canonicalAttemptID: canonical.id,
                                                          removedAttemptIDs: Array(originalIDs.dropFirst()),
                                                          originalAttempts: candidates))
            consumed.formUnion(originalIDs.dropFirst())
            if let index = value.attempts.firstIndex(where: { $0.id == canonical.id }) {
                value.attempts[index] = merged
            }
        }
        guard !consumed.isEmpty else { return false }
        value.attempts.removeAll { consumed.contains($0.id) }
        value.repairHistory = repairedHistory
        for index in value.attempts.indices { value.attempts[index].ordinal = index + 1 }
        value.updatedAt = now
        return true
    }

    private func otherIsDetached(_ attempt: ValidationAttempt, shotID: UUID) -> Bool {
        attempt.sourceShotID != nil && attempt.sourceShotID != shotID
    }

    private func statusRank(_ status: ValidationAttemptStatus) -> Int {
        switch status { case .saved: return 5; case .awaitingImageInterpretation: return 4; case .incomplete: return 3; case .draft: return 2; case .skipped: return 1 }
    }

    private func transition(_ id: UUID, status: ValidationSessionStatus, now: Date) throws -> ValidationSession { try queue.sync { var value = try readSession(id: id); _ = repairDuplicateSourcesLocked(&value, now: now); value.status = status; value.updatedAt = now; try writeSession(value); try refreshIndex(); return value } }
    private func ensureRoot() throws {
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: pendingDirectory, withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: indexURL.path) { _ = try readIndex() } else { try writeIndex(Index()) }
        try recoverPendingAssets()
        try repairAllSessionsLocked(now: Date())
    }

    /// Repairs legacy duplicate source rows during store open and refreshes the
    /// index once, so list counts and summaries are canonical before the app
    /// presents or exports a session.
    @discardableResult
    private func repairAllSessionsLocked(now: Date) throws -> Bool {
        var ids = Set(try readIndex().sessions.map(\.id))
        let sessionsRoot = root.appendingPathComponent("sessions", isDirectory: true)
        if let directories = try? fileManager.contentsOfDirectory(at: sessionsRoot, includingPropertiesForKeys: nil) {
            for directory in directories {
                if let id = UUID(uuidString: directory.lastPathComponent) { ids.insert(id) }
            }
        }
        var changed = false
        for id in ids {
            // Keep corrupt/unsupported/missing payloads addressable without
            // allowing one bad archive to block healthy sessions.
            guard var value = try? readSession(id: id) else { continue }
            if repairDuplicateSourcesLocked(&value, now: now) {
                try writeSession(value)
                changed = true
            }
        }
        if changed { try refreshIndex() }
        return changed
    }
    private var indexURL: URL { root.appendingPathComponent("index.json") }
    private var pendingDirectory: URL { root.appendingPathComponent("pending", isDirectory: true) }
    private func sessionDirectory(_ id: UUID) -> URL { root.appendingPathComponent("sessions", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true) }
    private func sessionURL(_ id: UUID) -> URL { sessionDirectory(id).appendingPathComponent("session.json") }
    private func readIndex() throws -> Index { do { let data = try Data(contentsOf: indexURL); let value = try decoder.decode(Index.self, from: data); guard value.schemaVersion <= Self.supportedSchema else { throw ValidationStoreError.unsupportedSchema(found: value.schemaVersion, supported: Self.supportedSchema) }; return value } catch let error as ValidationStoreError { throw error } catch { throw ValidationStoreError.corrupt(indexURL) } }
    private func writeIndex(_ value: Index) throws { try fileManager.createDirectory(at: root, withIntermediateDirectories: true); try encoder.encode(value).write(to: indexURL, options: .atomic) }
    private func readSession(id: UUID) throws -> ValidationSession { let url = sessionURL(id); guard fileManager.fileExists(atPath: url.path) else { throw ValidationStoreError.missingSession }; do { let value = try decoder.decode(ValidationSession.self, from: Data(contentsOf: url)); guard value.schemaVersion <= Self.supportedSchema else { throw ValidationStoreError.unsupportedSchema(found: value.schemaVersion, supported: Self.supportedSchema) }; return value } catch let error as ValidationStoreError { throw error } catch { throw ValidationStoreError.corrupt(url) } }
    private func writeSession(_ value: ValidationSession) throws { let directory = sessionDirectory(value.id); try fileManager.createDirectory(at: directory, withIntermediateDirectories: true); let temporary = directory.appendingPathComponent("session.json.tmp-\(UUID().uuidString)"); do { try encoder.encode(value).write(to: temporary, options: .atomic); if fileManager.fileExists(atPath: sessionURL(value.id).path) { _ = try fileManager.replaceItemAt(sessionURL(value.id), withItemAt: temporary) } else { try fileManager.moveItem(at: temporary, to: sessionURL(value.id)) } } catch { try? fileManager.removeItem(at: temporary); throw error } }
    private func refreshIndex(excluding removedIDs: Set<UUID> = []) throws {
        var index = try readIndex()
        // Preserve stale summaries for unreadable payloads. This keeps list()
        // usable and lets session(id:) surface the precise error later.
        var summaries: [ValidationSessionSummary] = []
        var known = Set<UUID>()
        for summary in index.sessions {
            guard !removedIDs.contains(summary.id) else { continue }
            if let session = try? readSession(id: summary.id) {
                summaries.append(ValidationSessionSummary(session: session))
            } else {
                summaries.append(summary)
            }
            known.insert(summary.id)
        }
        let sessionsRoot = root.appendingPathComponent("sessions", isDirectory: true)
        let dirs: [URL]
        do {
            dirs = try fileManager.contentsOfDirectory(at: sessionsRoot, includingPropertiesForKeys: nil)
        } catch {
            // An explicit delete must not report success when it could not
            // inspect the session tree while rebuilding the durable index.
            if !removedIDs.isEmpty { throw error }
            dirs = []
        }
        for dir in dirs {
            guard let id = UUID(uuidString: dir.lastPathComponent), !removedIDs.contains(id), !known.contains(id),
                  let session = try? readSession(id: id) else { continue }
            summaries.append(ValidationSessionSummary(session: session))
            known.insert(id)
        }
        index.sessions = summaries
        try writeIndex(index)
    }
    private func removePendingAssetsLocked(sessionID: UUID) throws {
        guard fileManager.fileExists(atPath: pendingDirectory.path) else { return }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        for file in try fileManager.contentsOfDirectory(at: pendingDirectory, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            guard let pending = try? decoder.decode(PendingAsset.self, from: Data(contentsOf: file)), pending.sessionID == sessionID else { continue }
            try fileManager.removeItem(at: file)
        }
    }
    private func safeURL(_ relative: String, under directory: URL) throws -> URL { guard !relative.hasPrefix("/"), !relative.contains(".."), !relative.contains("\\") else { throw ValidationStoreError.invalidPath }; let url = directory.appendingPathComponent(relative); guard url.standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path + "/") else { throw ValidationStoreError.invalidPath }; return url }
    private func writePending(_ pending: PendingAsset) throws { let url = pendingDirectory.appendingPathComponent("\(pending.id.uuidString).json"); let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; try encoder.encode(pending).write(to: url, options: .atomic) }
    private func removePending(id: UUID) throws { let url = pendingDirectory.appendingPathComponent("\(id.uuidString).json"); if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) } }
    private func recoverPendingAssets() throws {
        guard let files = try? fileManager.contentsOfDirectory(at: pendingDirectory, includingPropertiesForKeys: nil) else { return }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        for file in files where file.pathExtension == "json" {
            guard let pending = try? decoder.decode(PendingAsset.self, from: Data(contentsOf: file)), var session = try? readSession(id: pending.sessionID) else { continue }
            if let attemptID = pending.attemptID, let index = session.attempts.firstIndex(where: { $0.id == attemptID }) {
                var attempt = session.attempts[index]
                if pending.kind == .photo, let relative = pending.relativePath, let mime = pending.mimeType, !attempt.photos.contains(where: { $0.id == pending.id }) {
                    let url = try safeURL(relative, under: sessionDirectory(session.id)); guard fileManager.fileExists(atPath: url.path) else { continue }
                    attempt.photos.append(ValidationPhoto(id: pending.id, relativePath: relative, originalFilename: pending.filename, mimeType: mime, byteCount: pending.byteCount, importedAt: pending.receivedAt)); session.attempts[index] = attempt
                } else if pending.kind == .raw, let identity = pending.identity, !attempt.rawArchives.contains(where: { $0.identity == identity }) {
                    attempt.rawArchives.append(ValidationRawArchive(id: pending.id, identity: identity, relativePath: pending.relativePath, byteCount: pending.byteCount, crc32: pending.crc32, complete: pending.complete, reason: pending.reason, receivedAt: pending.receivedAt)); session.attempts[index] = attempt
                } else { try? removePending(id: pending.id); continue }
                session.updatedAt = pending.receivedAt; try writeSession(session); try removePending(id: pending.id)
            } else if pending.kind == .raw, let identity = pending.identity,
                      !session.rawArchives.contains(where: { $0.identity == identity }) {
                let archive = ValidationRawArchive(id: pending.id, identity: identity, relativePath: pending.relativePath,
                                                   byteCount: pending.byteCount, crc32: pending.crc32, complete: pending.complete,
                                                   reason: pending.reason, receivedAt: pending.receivedAt)
                session.rawArchives.append(archive)
                // A crash can occur after the asset is written but before
                // metadata is committed. Recompute the exact attempt owner
                // instead of permanently falling back to session-level raw.
                let candidates = session.attempts.indices.filter { index in
                    guard let source = session.attempts[index].sourceCaptureIdentity,
                          source.deviceID == identity.deviceID,
                          source.connectionID == identity.connectionID,
                          source.sequence == identity.sequence,
                          source.completedAtUS == identity.completedAtUS,
                          (source.token == nil || source.token == identity.token) else { return false }
                    return true
                }
                let conflictingToken = session.rawArchives.dropLast().contains {
                    $0.identity.deviceID == identity.deviceID &&
                    $0.identity.connectionID == identity.connectionID &&
                    $0.identity.sequence == identity.sequence &&
                    $0.identity.completedAtUS == identity.completedAtUS &&
                    $0.identity.token != identity.token
                }
                if candidates.count == 1 && !conflictingToken {
                    let index = candidates[0]
                    session.attempts[index].rawArchives.append(archive)
                    session.rawArchives.removeLast()
                }
                session.updatedAt = pending.receivedAt; try writeSession(session); try removePending(id: pending.id)
            }
        }
    }
    private func allRawArchives(in session: ValidationSession) -> [ValidationRawArchive] { session.rawArchives + session.attempts.flatMap(\.rawArchives) }
    private static func safeExtension(filename: String?, mimeType: String) -> String { let ext = filename.flatMap { URL(fileURLWithPath: $0).pathExtension.lowercased() }; if let ext, ["jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "webp", "avif"].contains(ext) { return ext }; switch mimeType.lowercased() { case "image/png": return "png"; case "image/heic": return "heic"; case "image/heif": return "heif"; case "image/gif": return "gif"; case "image/tiff": return "tiff"; case "image/webp": return "webp"; default: return "jpg" } }
}

public struct ValidationPackagePhoto: Sendable { public let photo: ValidationPhoto; public let data: Data?; public let fileURL: URL?; public init(photo: ValidationPhoto, data: Data?) { self.photo = photo; self.data = data; self.fileURL = nil }; public init(photo: ValidationPhoto, fileURL: URL?) { self.photo = photo; self.data = nil; self.fileURL = fileURL } }
public struct ValidationPackageRaw: Sendable { public let archive: ValidationRawArchive; public let data: Data?; public let fileURL: URL?; public init(archive: ValidationRawArchive, data: Data?) { self.archive = archive; self.data = data; self.fileURL = nil }; public init(archive: ValidationRawArchive, fileURL: URL?) { self.archive = archive; self.data = nil; self.fileURL = fileURL } }
public struct ValidationPackageInput: Sendable { public let session: ValidationSession; public let photos: [ValidationPackagePhoto]; public let raw: [ValidationPackageRaw]; public init(session: ValidationSession, photos: [ValidationPackagePhoto] = [], raw: [ValidationPackageRaw] = []) { self.session = session; self.photos = photos; self.raw = raw } }
