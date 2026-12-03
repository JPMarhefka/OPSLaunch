// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import SwiftUI
import ImageIO
import OPSLaunchCore
import OPSLaunchRangeRenderSupport

@MainActor
final class AppEnvironment: ObservableObject {
    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
    }
    static var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    @Published var clubs: [ClubProfile]
    @Published var shots: [ShotRecord]
    @Published private(set) var sessions: [PracticeSession] = []
    @Published private(set) var activeSessionID: UUID?
    @Published var historyScope: PracticeHistoryScope
    @Published private(set) var historyRevision: UInt64 = 0
    @Published var historyClubFilter: UUID?
    @Published private(set) var lastHistorySessionID: UUID?
    @Published var selectedClubID: UUID?
    @Published private(set) var developerMode: Bool = false
    @Published var appearance: OPSLaunchAppearance
    @Published private(set) var hapticFeedbackEnabled: Bool
    @Published private(set) var persistenceError: String? = nil
    @Published private(set) var unsavedShots: [ShotRecord] = []
    @Published private(set) var analysisProfile: LaunchAnalysisProfile = LaunchAnalysisProfileStore().load()
    @Published private(set) var experimentalIQSettings: ExperimentalIQSettings = ExperimentalIQSettingsStore().load()
    @Published private(set) var presentation: RangePresentationState = .disconnected
    @Published private(set) var diagnosticsLogs: [DiagnosticLogRecord] = []
    @Published private(set) var validationSessions: [ValidationSessionSummary] = []
    @Published private(set) var activeValidationSession: ValidationSession?
    /// A historical session loaded for read-only review while another session
    /// owns live capture. Keeping this projection separate prevents a saved
    /// row tap from replacing the recorder's active session/editor context.
    @Published private(set) var validationReviewSession: ValidationSession?
    @Published private(set) var validationReviewLoadingID: UUID?
    @Published private(set) var validationPromptQueue: [UUID] = []
    @Published private(set) var validationPromptSavingIDs: Set<UUID> = []
    @Published private(set) var validationStorageError: String?
    @Published private(set) var rangePresentationActive = false
    @Published private(set) var rangePreferences = RangePreferences()
    @Published private(set) var activeRangeQuality: RangeQualityProfile = .balanced
    private var coordinator = ShotSessionCoordinator()
    // The worker may already be queued on a global queue, but the shared
    // scheduler prevents an old generation from attaching after correction,
    // retry, or clear and retains failed derived writes for retry.
    private var derivedAnalysisCoordinator = LaunchAnalysisCoordinator()
    private var experimentalIQCoordinator = ExperimentalIQCoordinator()
    private var experimentalConnectionGenerations: [String: UInt64] = [:]
    private var activeExperimentalConnectionID: String?
    private var experimentalRawData: [ExperimentalIQCaptureIdentity: Data] = [:]
    private var experimentalRawOrder: [ExperimentalIQCaptureIdentity] = []
    private var experimentalUnmatchedAnalyses: [ExperimentalIQCaptureIdentity: ExperimentalIQShotAnalysis] = [:]
    private var experimentalUnmatchedOrder: [ExperimentalIQCaptureIdentity] = []
    /// One worker per verified capture. A shot may arrive before or after the
    /// worker, so the immutable raw analysis is retained until its job can be
    /// attached. All access is main-actor isolated.
    private var experimentalPendingJobs: [ExperimentalIQCaptureIdentity: ExperimentalIQAnalysisJob] = [:]
    private var experimentalCaptureIdentityByShot: [UUID: ExperimentalIQCaptureIdentity] = [:]
    private var experimentalCaptureIdentityOrder: [UUID] = []
    private struct PendingExperimentalWrite {
        let analysis: ExperimentalIQShotAnalysis
        let club: ClubProfile?
        let profile: LaunchAnalysisProfile
    }
    private var pendingExperimentalWrites: [UUID: PendingExperimentalWrite] = [:]
    private var clubRevision: UInt64 = 0
    /// In-memory derived values can be visible while their durable projection
    /// waits for a retry. Keep aggregate display caches distinct from the
    /// repository revision so a failed derived write still refreshes views.
    private var displayAnalysisRevision: UInt64 = 0
    private var cachedAnalytics: (historyRevision: UInt64,
                                  clubRevision: UInt64,
                                  displayAnalysisRevision: UInt64,
                                  scope: PracticeHistoryScope,
                                  clubID: UUID?,
                                  result: ClubAnalyticsResult)?

    private var clubRepository: ClubRepository?
    private var shotRepository: ShotRepository?
    private var shotStoreURL: URL?
    private var persistenceFailureStage: String?
    private var persistenceFailureReason: String?
    private var diagnosticsStore: DiagnosticsLogStore?
    private var validationStore: ValidationSessionStore?
    private var validationRoot: URL?
    /// Live accepted shots can arrive while the validation JSON store is being
    /// opened. Hold exact identities briefly so a unique persisted active
    /// owner can claim them after startup without time-based relinking.
    private var validationStoreInitializationPending = false
    private var bufferedValidationRecords: [ShotRecord] = []
    private struct PendingValidationRaw {
        let identity: RawCaptureIdentity?
        let data: Data?
        let complete: Bool
        let reason: String?
        let receivedBytes: Int?
    }
    private var bufferedValidationRaw: [PendingValidationRaw] = []
    private static let validationRawBufferLimit = 8
    private let validationEvidenceQueue = DispatchQueue(label: "com.opslaunch.validation-evidence", qos: .utility)
    private var validationEvidenceKeys = Set<String>()
    private var validationEvidenceInFlight = Set<String>()
    private struct PendingValidationEvidence {
        let sessionID: UUID
        let attemptID: UUID?
        let evidence: ValidationDiagnosticEvidence
        let key: String
    }
    private var validationEvidenceRetryQueue: [String: PendingValidationEvidence] = [:]
    private var validationDeletionGenerations: [UUID: UInt64] = [:]
    private var validationDeletedSessionIDs = Set<UUID>()
    /// The selected session may be paused/ended for review. This separate
    /// owner identifies the only session allowed to accept new capture events.
    private var validationRecordingSessionID: UUID?
    private var validationPendingRecordingSessionID: UUID?
    private var validationStartGeneration: UInt64 = 0
    /// Owns the list/detail projection. A completed read from an earlier
    /// selection or delete must not overwrite a newer user intent.
    private var validationViewGeneration: UInt64 = 0
    private var validationReviewGeneration: UInt64 = 0
    private var validationPendingStartSettings: ValidationSessionSettings?
    private var lastLoggedTimestampUS: UInt64 = 0
    let haptics = OPSLaunchHaptics()

    var rangeQualityPreference: RangeRenderQuality { rangePreferences.quality }
    var rangeSceneID: NortheastRangeSceneID { rangePreferences.sceneID }
    var rangeTargetID: String? { rangePreferences.targetID }
    var rangeCameraID: String { rangePreferences.cameraID }
    var currentRangeThermalState: RangeThermalState { Self.rangeThermalState(ProcessInfo.processInfo.thermalState) }
    /// Accepted records are maintained newest first by ShotRepository and by
    /// the in-memory projection. The Range renderer consumes this immutable
    /// record as the launch-analysis input for Northeast replay.
    var latestAcceptedShot: ShotRecord? { shots.first }

    /// A Processing snapshot remains authoritative until the matching result
    /// is accepted, including the brief READY-before-result boundary.
    var hasPendingShotResult: Bool { coordinator.pending != nil }

    private var effectiveExperimentalIQSettings: ExperimentalIQSettings {
        developerMode ? experimentalIQSettings : .default
    }

    init() {
        developerMode = UserDefaults.standard.bool(forKey: "OPSLaunch.developerMode")
        let loadedAnalysisProfile = LaunchAnalysisProfileStore().load()
        // Preserve the saved developer choices across User Mode. They are
        // applied only through the effective settings above while the runtime
        // gate is on, so existing history and preferences are never rewritten.
        analysisProfile = loadedAnalysisProfile
        let appearanceRaw = UserDefaults.standard.string(forKey: "OPSLaunch.appearance") ?? OPSLaunchAppearance.system.rawValue
        appearance = OPSLaunchAppearance(rawValue: appearanceRaw) ?? .system
        let storedHapticFeedback = UserDefaults.standard.object(forKey: "OPSLaunch.hapticFeedback") as? Bool ?? true
        hapticFeedbackEnabled = storedHapticFeedback
        let storedRangePreferences = RangePreferenceStore().load()
        // All three admitted Northeast manifests intentionally share the same
        // quality profile list. Keep preference rehydration cheap; geometry
        // validation belongs to the scene store after presentation starts.
        let storedProfiles = RangeSceneManifest.northeastFlatPractice.qualityProfiles
        let storedActiveRangeQuality = RangeQualityPolicy.profile(preference: storedRangePreferences.quality,
                                                        lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                        thermalState: Self.rangeThermalState(ProcessInfo.processInfo.thermalState),
                                                        profiles: storedProfiles)
        rangePreferences = storedRangePreferences
        activeRangeQuality = storedActiveRangeQuality
        clubRepository = nil
        shotRepository = nil
        diagnosticsStore = nil
        let support = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                    in: .userDomainMask, appropriateFor: nil,
                                                    create: true)
        let supportRoot = support?.appendingPathComponent("OPSLaunch", isDirectory: true)
#if DEBUG
        // Simulator-only fixture injection keeps visual/accessibility checks
        // isolated from a user's real saved history. Release builds always use
        // the app's normal Application Support directory.
        let root = ProcessInfo.processInfo.environment["OPSLAUNCH_FIXTURE_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? supportRoot
#else
        let root = supportRoot
#endif
        shotStoreURL = root?.appendingPathComponent("shots.json")
        var clubsValue = ClubCatalog.defaults
        var shotsValue: [ShotRecord] = []
        var diagnosticsValue: [DiagnosticLogRecord] = []
        var sessionsValue: [PracticeSession] = []
        var loadErrors: [String] = []
        var shotInitializationError: Error?
        if let root {
            do { clubRepository = try ClubRepository(url: root.appendingPathComponent("clubs.json")); clubsValue = clubRepository?.clubs ?? clubsValue }
            catch { loadErrors.append(Self.describe(error)) }
            do {
                shotRepository = try ShotRepository(url: root.appendingPathComponent("shots.json"))
                shotsValue = shotRepository?.shots ?? []
                sessionsValue = shotRepository?.sessions ?? []
            }
            catch { loadErrors.append(Self.describe(error)); shotInitializationError = error }
            do { diagnosticsStore = try DiagnosticsLogStore(url: root.appendingPathComponent("diagnostics.json")); diagnosticsValue = diagnosticsStore?.records ?? [] }
            catch { loadErrors.append(Self.describe(error)) }
            validationRoot = root.appendingPathComponent("validation", isDirectory: true)
        } else {
            loadErrors.append("OPSLaunch local storage is unavailable; accepted data will remain in memory until storage returns.")
            shotInitializationError = LocalStoreError.storageUnavailable
        }
        clubs = clubsValue
        shots = shotsValue
        sessions = sessionsValue
        activeSessionID = shotRepository?.activeSessionID
        historyRevision = shotRepository?.historyRevision ?? 0
        historyClubFilter = nil
        historyScope = Self.loadHistoryScope()
        var selection = Self.loadHistorySelection()
        _ = selection.resolve(sessions: sessionsValue.filter { $0.transport == .live })
        historyScope = selection.scope
        lastHistorySessionID = selection.lastSessionID
        Self.saveHistorySelection(selection)
        diagnosticsLogs = diagnosticsValue
        lastLoggedTimestampUS = diagnosticsValue.map(\.timestampUS).max() ?? 0
        persistenceError = loadErrors.first
        if let stored = UserDefaults.standard.string(forKey: "OPSLaunch.selectedClubID") {
            selectedClubID = UUID(uuidString: stored)
        } else { selectedClubID = clubs.first(where: { $0.isActive })?.id }
        coordinator = ShotSessionCoordinator(selectedClubID: selectedClubID)
        if let persistedID = selectedClubID, !clubs.contains(where: { $0.id == persistedID && $0.isActive }) {
            selectedClubID = clubs.first(where: { $0.isActive })?.id
            UserDefaults.standard.set(selectedClubID?.uuidString, forKey: "OPSLaunch.selectedClubID")
            coordinator = ShotSessionCoordinator(selectedClubID: selectedClubID)
        }
        if let error = shotInitializationError { recordPersistenceFailure(error, initializing: true) }
        haptics.setEnabled(storedHapticFeedback)
        // Rehydrate raw evidence first, then repair any durable records whose
        // derived projection was interrupted by a prior storage failure.
        for record in shotsValue where record.transport == .live &&
                (record.launchEvidence != nil || (record.analysisProfile?.fallbackEnabled == true && (record.launchEvidenceIssue == nil || record.launchEvidenceIssue == .missing))) &&
                record.carryFallbackEstimate == nil && (record.verticalLaunchEstimate == nil || record.trajectoryAnalysis == nil) {
            scheduleDerivedAnalysis(for: record)
        }
        // Validation archive enumeration is intentionally deferred to the
        // serialized owner queue; app launch must not block MainActor on a
        // full-session JSON decode.
        if let validationRoot { initializeValidationStore(root: validationRoot) }
    }

    private func initializeValidationStore(root: URL) {
        validationStoreInitializationPending = true
        validationEvidenceQueue.async { [weak self] in
            do {
                let store = try ValidationSessionStore(root: root)
                let summaries = try store.list()
                let active = summaries.filter { $0.status == .active }
                var restorable: ValidationSession?
                var restoreError: Error?
                if active.count == 1 {
                    do {
                        restorable = try store.session(id: active[0].id)
                    } catch {
                        restorable = nil
                        restoreError = error
                    }
                } else {
                    restorable = nil
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.validationStore = store
                    self.validationSessions = summaries
                    self.validationStorageError = restoreError.map(Self.describe)
                    self.validationStoreInitializationPending = false
                    if restoreError == nil, self.developerMode,
                       let restorable, restorable.status == .active {
                        self.restoreValidationOwner(restorable)
                    } else {
                        self.bufferedValidationRecords.removeAll()
                        self.bufferedValidationRaw.removeAll()
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.validationStoreInitializationPending = false
                    self?.bufferedValidationRecords.removeAll()
                    self?.bufferedValidationRaw.removeAll()
                    self?.validationStorageError = Self.describe(error)
                }
            }
        }
    }

    private func restoreValidationOwner(_ session: ValidationSession) {
        guard developerMode, session.status == .active else { return }
        activeValidationSession = session
        validationReviewSession = nil
        validationRecordingSessionID = session.id
        // Restart recovery restores ownership and accepts new source shots,
        // but does not reopen prior Add Later drafts as fresh camera prompts.
        // Those attempts remain available through session review.
        validationPromptQueue = []
        let buffered = bufferedValidationRecords
        bufferedValidationRecords.removeAll()
        for record in buffered { queueValidationShot(record) }
        let bufferedRaw = bufferedValidationRaw
        bufferedValidationRaw.removeAll()
        // These calls enqueue after the buffered source-shot upserts on the
        // same serialized queue, so exact identity ownership is available
        // before a delayed raw archive is attached.
        for raw in bufferedRaw {
            archiveValidationRawCapture(identity: raw.identity, data: raw.data,
                                        complete: raw.complete, reason: raw.reason,
                                        receivedBytes: raw.receivedBytes)
        }
    }

    var activeClubs: [ClubProfile] {
        clubs.filter { $0.isActive && (developerMode || $0.category != .putter) }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    var historySessions: [PracticeSession] {
        sessions.filter { developerMode || $0.transport == .live }
            .sorted(by: PracticeHistoryOrdering.newestFirst)
    }

    var selectedHistorySession: PracticeSession? {
        guard case .session(let id) = historyScope, let id else { return nil }
        return historySessions.first(where: { $0.id == id })
    }

    var scopedHistoryShots: [ShotRecord] {
        let scoped = shots.filter { developerMode || $0.transport == .live }
        let scopeFiltered: [ShotRecord]
        switch historyScope {
        case .allTime: scopeFiltered = scoped
        case .session(let id): scopeFiltered = id.map { selected in scoped.filter { $0.sessionID == selected } } ?? []
        }
        guard let filter = historyClubFilter else { return scopeFiltered }
        return scopeFiltered.filter { $0.clubID == filter }
    }

    func setHistoryScope(_ scope: PracticeHistoryScope) {
        var selection = Self.loadHistorySelection()
        switch scope {
        case .allTime: selection.selectAllTime()
        case .session(let id): selection.selectSession(id)
        }
        _ = selection.resolve(sessions: historySessions)
        historyScope = selection.scope
        lastHistorySessionID = selection.lastSessionID
        Self.saveHistorySelection(selection)
    }

    func setHistorySession(_ id: UUID?) { setHistoryScope(.session(id)) }

    func requestNewPracticeSession() {
        guard let repository = shotRepository else { persistenceError = "OPSLaunch local storage is unavailable."; return }
        do {
            try repository.requestNewSession()
            syncHistoryProjection()
            persistenceError = nil
        } catch { persistenceError = Self.describe(error) }
    }

    func renamePracticeSession(_ id: UUID, name: String?) {
        guard let repository = shotRepository else {
            persistenceError = "OPSLaunch local storage is unavailable."
            return
        }
        do {
            try repository.renameSession(id: id, name: name)
            syncHistoryProjection()
            persistenceError = nil
        } catch {
            persistenceError = Self.describe(error)
        }
    }

    /// Deletes one practice session and its accepted shots. Matching pending
    /// derived/raw work is cancelled by identity so a delayed completion or
    /// save retry cannot resurrect the deleted session; unrelated work stays
    /// queued.
    @discardableResult
    func deletePracticeSession(_ sessionID: UUID) -> Bool {
        guard let repository = shotRepository else {
            persistenceError = "OPSLaunch local storage is unavailable."
            return false
        }
        var deletedShotIDs = Set(shots.filter { $0.sessionID == sessionID }.map(\.id))
        deletedShotIDs.formUnion(unsavedShots.filter { $0.sessionID == sessionID }.map(\.id))
        let captureIdentities = Set(deletedShotIDs.compactMap { experimentalCaptureIdentityByShot[$0] })
        do {
            _ = try repository.deleteSession(id: sessionID)
        } catch {
            persistenceError = Self.describe(error)
            return false
        }

        unsavedShots.removeAll { $0.sessionID == sessionID || deletedShotIDs.contains($0.id) }
        for shotID in deletedShotIDs {
            cancelDerivedAnalysis(for: shotID)
            pendingExperimentalWrites.removeValue(forKey: shotID)
            experimentalIQCoordinator.invalidate(shotID: shotID)
            experimentalCaptureIdentityByShot.removeValue(forKey: shotID)
            experimentalCaptureIdentityOrder.removeAll { $0 == shotID }
        }
        let pendingCaptureIdentities = experimentalPendingJobs.compactMap { identity, job in
            deletedShotIDs.contains(job.input.shotID) ? identity : nil
        }
        for identity in Set(pendingCaptureIdentities).union(captureIdentities) {
            experimentalPendingJobs.removeValue(forKey: identity)
            experimentalRawData.removeValue(forKey: identity)
            experimentalRawOrder.removeAll { $0 == identity }
            experimentalUnmatchedAnalyses.removeValue(forKey: identity)
            experimentalUnmatchedOrder.removeAll { $0 == identity }
        }
        shots = derivedAnalysisCoordinator.applyingStaged(to: repository.shots)
        cachedAnalytics = nil
        syncHistoryProjection()
        persistenceError = nil
        return true
    }

    func historyAnalytics(for clubID: UUID? = nil) -> ClubAnalyticsResult {
        let requestedClubID = clubID ?? historyClubFilter
        if let cachedAnalytics,
           cachedAnalytics.historyRevision == historyRevision,
           cachedAnalytics.clubRevision == clubRevision,
           cachedAnalytics.displayAnalysisRevision == displayAnalysisRevision,
           cachedAnalytics.scope == historyScope,
           cachedAnalytics.clubID == requestedClubID {
            return cachedAnalytics.result
        }
        let result = ClubAnalytics.calculate(shots: shots, clubs: clubs,
                                             scope: historyScope,
                                             clubID: requestedClubID)
        cachedAnalytics = (historyRevision, clubRevision, displayAnalysisRevision,
                           historyScope, requestedClubID, result)
        return result
    }

    func historyCSV() -> String {
        ShotCSVExporter.csv(shots: scopedHistoryShots, sessions: sessions, clubs: clubs)
    }

    func diagnosticsCSV(completeSnapshot: Data? = nil, rawRecords: [RawCaptureRecord] = []) -> String {
        DiagnosticCSVExporter.csv(logs: diagnosticsLogs, completeSnapshot: completeSnapshot, rawRecords: rawRecords)
    }

    func experimentalIQDiagnostics() -> [ExperimentalIQCaptureIdentity: ExperimentalIQShotAnalysis] {
        var result = experimentalUnmatchedAnalyses
        for shot in shots {
            if let analysis = shot.experimentalIQAnalysis {
                result[analysis.captureIdentity] = analysis
            }
        }
        return result
    }

    private static let historyScopeKey = "OPSLaunch.historySelection"

    private static func loadHistorySelection() -> PracticeHistorySelection {
        guard let data = UserDefaults.standard.data(forKey: historyScopeKey),
              let value = try? JSONDecoder().decode(PracticeHistorySelection.self, from: data) else {
            return PracticeHistorySelection()
        }
        return value
    }

    private static func saveHistorySelection(_ selection: PracticeHistorySelection) {
        if let data = try? JSONEncoder().encode(selection) {
            UserDefaults.standard.set(data, forKey: historyScopeKey)
        }
    }

    private static func loadHistoryScope() -> PracticeHistoryScope {
        loadHistorySelection().scope
    }

    var selectedClub: ClubProfile? {
        guard let selectedClubID else { return nil }
        return clubs.first(where: {
            $0.id == selectedClubID && $0.isActive && (developerMode || $0.category != .putter)
        })
    }

    var canSelectClub: Bool {
        guard coordinator.pending == nil else { return false }
        switch presentation {
        case .ready, .connecting, .simulation: return true
        case .disconnected, .processing, .attention: return false
        }
    }

    @discardableResult
    func selectClub(_ id: UUID?) -> Bool {
        guard selectedClubID != id else { return false }
        guard coordinator.selectClub(id) else { return false }
        selectedClubID = id
        UserDefaults.standard.set(id?.uuidString, forKey: "OPSLaunch.selectedClubID")
        return true
    }

    func apply(_ value: RangePresentationState, at date: Date = Date()) {
        coordinator.apply(value, at: date); presentation = coordinator.presentedState
        applyActiveFallbackIfAllowed()
    }

    func checkPendingTimeout(at date: Date = Date()) {
        if coordinator.pendingTimeout(at: date) { presentation = coordinator.presentedState }
    }

    private func applyActiveFallbackIfAllowed() {
        guard canSelectClub,
              let selected = selectedClubID,
              !activeClubs.contains(where: { $0.id == selected }),
              let fallback = activeClubs.first,
              coordinator.selectClub(fallback.id) else { return }
        selectedClubID = fallback.id
        UserDefaults.standard.set(fallback.id.uuidString, forKey: "OPSLaunch.selectedClubID")
    }

    func setDeveloperMode(_ enabled: Bool) {
        developerMode = enabled
        if !enabled {
            // Validation is explicitly developer-only.  Turning the gate off
            // pauses the durable session and leaves its attempts/archive
            // intact; any prompt remains deferred until the developer gate is
            // enabled and the session is resumed.
            validationPromptQueue = []
            validationReviewGeneration &+= 1
            validationReviewLoadingID = nil
            validationReviewSession = nil
            if let pendingID = validationPendingRecordingSessionID, let validationStore {
                validationStartGeneration &+= 1
                validationPendingRecordingSessionID = nil
                validationPendingStartSettings = nil
                validationEvidenceQueue.async { try? validationStore.pause(sessionID: pendingID) }
            }
            if activeValidationSession?.status == .active { pauseValidationSession() }
            validationRecordingSessionID = nil
            bufferedValidationRecords.removeAll()
            bufferedValidationRaw.removeAll()
            applyActiveFallbackIfAllowed()
        } else {
            refreshValidationSessions()
        }
        UserDefaults.standard.set(enabled, forKey: "OPSLaunch.developerMode")
        var selection = Self.loadHistorySelection()
        _ = selection.resolve(sessions: historySessions)
        historyScope = selection.scope
        lastHistorySessionID = selection.lastSessionID
        Self.saveHistorySelection(selection)
    }

    func setAppearance(_ value: OPSLaunchAppearance) {
        appearance = value
        UserDefaults.standard.set(value.rawValue, forKey: "OPSLaunch.appearance")
    }

    func setHapticFeedbackEnabled(_ enabled: Bool) {
        hapticFeedbackEnabled = enabled
        haptics.setEnabled(enabled)
        UserDefaults.standard.set(enabled, forKey: "OPSLaunch.hapticFeedback")
    }

    // MARK: - Developer validation sessions

    var validationEnabled: Bool { developerMode && validationStore != nil }
    func setRangePresentationActive(_ active: Bool) {
        guard rangePresentationActive != active else { return }
        rangePresentationActive = active
    }
    var nextValidationPrompt: ValidationAttempt? {
        guard let activeValidationSession else { return nil }
        guard let id = validationPromptQueue.first else { return nil }
        return activeValidationSession.attempts.first(where: { $0.id == id })
    }

    func validationSessionForReview(_ id: UUID) -> ValidationSession? {
        if let activeValidationSession, activeValidationSession.id == id {
            return activeValidationSession
        }
        guard validationReviewSession?.id == id else { return nil }
        return validationReviewSession
    }

    func canMutateValidationSession(_ id: UUID) -> Bool {
        activeValidationSession?.id == id &&
            (validationRecordingSessionID == nil || validationRecordingSessionID == id)
    }

    @discardableResult
    func startValidationSession(settings: ValidationSessionSettings = .init()) -> Bool {
        startValidationSessionAsync(settings: settings, completion: nil)
    }

    /// Starts a durable validation session and reports the stable ID only
    /// after the session and index writes have completed. The setup sheet uses
    /// this completion to navigate directly into the review without racing a
    /// dismissal or presenting a session that was never persisted.
    @discardableResult
    func startValidationSessionAsync(settings: ValidationSessionSettings = .init(),
                                     completion: ((Result<ValidationSession, Error>) -> Void)?) -> Bool {
        guard developerMode, let validationStore else {
            let error = ValidationStoreError.storageUnavailable
            validationStorageError = Self.describe(error)
            completion?(.failure(error))
            return false
        }
        guard validationPendingRecordingSessionID == nil,
              validationRecordingSessionID == nil else {
            let error = ValidationStoreError.sessionActive
            validationStorageError = Self.describe(error)
            completion?(.failure(error))
            return false
        }
        let sessionID = UUID()
        validationStartGeneration &+= 1
        let generation = validationStartGeneration
        validationPendingRecordingSessionID = sessionID
        validationPendingStartSettings = settings
        let baseline = diagnosticsLogs
        validationEvidenceQueue.async { [weak self] in
            do {
                let session = try validationStore.start(settings: settings, id: sessionID)
                let summaries = try validationStore.list()
                DispatchQueue.main.async { [weak self] in
                    guard let self,
                          self.validationStartGeneration == generation,
                          self.validationPendingRecordingSessionID == sessionID,
                          self.developerMode else {
                        // A stop/dev-off can win while creation is in flight.
                        // The transition is queued after this start on the
                        // same serial owner, so no orphan active run remains.
                        self?.validationEvidenceQueue.async { try? validationStore.pause(sessionID: sessionID) }
                        return
                    }
                    self.validationPendingRecordingSessionID = nil
                    self.validationPendingStartSettings = nil
                    self.activeValidationSession = session
                    self.validationReviewSession = nil
                    self.validationRecordingSessionID = session.id
                    self.validationSessions = summaries
                    self.validationPromptQueue = []
                    self.validationStorageError = nil
                    completion?(.success(session))
                    self.appendValidationEvidence(sessionID: session.id, kind: "validation_session_started", payload: [
                        "source": settings.sourceLabel, "monitor": settings.monitor.title,
                        "model": settings.model ?? "", "capture_method": settings.captureMethod.rawValue,
                        "distance_basis": settings.distanceBasis.rawValue, "compensation": settings.compensation.rawValue
                    ])
                    self.appendValidationEvidence(sessionID: session.id, kind: "diagnostic_baseline", payload: [
                        "recordCount": String(baseline.count),
                        "firstTimestampUS": baseline.first.map { String($0.timestampUS) } ?? "",
                        "lastTimestampUS": baseline.last.map { String($0.timestampUS) } ?? "",
                        "redacted": "true"
                    ])
                    for record in baseline {
                        self.appendValidationEvidence(sessionID: session.id, kind: "diagnostic_baseline_entry", payload: [
                            "timestampUS": String(record.timestampUS), "level": record.level,
                            "direction": record.direction, "purpose": record.purpose,
                            "channel": record.channel.map(String.init) ?? "",
                            "fragmentIndex": record.fragmentIndex.map(String.init) ?? "",
                            "fragmentCount": record.fragmentCount.map(String.init) ?? "",
                            "redacted": "true"
                        ])
                    }
                }
            } catch { DispatchQueue.main.async { [weak self] in
                guard let self, self.validationStartGeneration == generation,
                      self.validationPendingRecordingSessionID == sessionID else { return }
                self.validationPendingRecordingSessionID = nil; self.validationPendingStartSettings = nil
                self.validationStorageError = Self.describe(error)
                completion?(.failure(error))
            } }
        }
        return true
    }

    func refreshValidationSessions(clearStorageError: Bool = true) {
        guard let validationStore else { return }
        validationViewGeneration &+= 1
        let generation = validationViewGeneration
        let activeID = activeValidationSession?.id
        let shouldRestore = developerMode
        validationEvidenceQueue.async { [weak self] in
            do {
                let summaries = try validationStore.list()
                var selected: ValidationSession?
                var selectionError: Error?
                if let activeID {
                    do { selected = try validationStore.session(id: activeID) }
                    catch { selectionError = error }
                }
                var restorable: ValidationSession?
                var restoreError: Error?
                if activeID == nil, shouldRestore {
                    let active = summaries.filter { $0.status == .active }
                    if active.count == 1 {
                        do {
                            restorable = try validationStore.session(id: active[0].id)
                        } catch {
                            restorable = nil
                            restoreError = error
                        }
                    } else {
                        restorable = nil
                    }
                } else {
                    restorable = nil
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.validationViewGeneration == generation else { return }
                    self.validationSessions = summaries
                    if let activeID, self.activeValidationSession?.id == activeID {
                        if let selected { self.activeValidationSession = selected }
                        else if (selectionError as? ValidationStoreError) == .missingSession {
                            self.activeValidationSession = nil
                            self.validationRecordingSessionID = nil
                            self.validationPromptQueue = []
                        }
                    } else if restoreError == nil, let restorable, self.developerMode,
                              self.activeValidationSession == nil {
                        self.restoreValidationOwner(restorable)
                    }
                    if let error = selectionError ?? restoreError {
                        self.validationStorageError = Self.describe(error)
                    } else if clearStorageError { self.validationStorageError = nil }
                }
            } catch { DispatchQueue.main.async { [weak self] in guard let self, self.validationViewGeneration == generation else { return }; self.validationStorageError = Self.describe(error) } }
        }
    }

    func resumeValidationSession(_ id: UUID) {
        guard developerMode, let validationStore else { return }
        if activeValidationSession?.id == id || validationReviewSession?.id == id { return }
        validationReviewGeneration &+= 1
        let generation = validationReviewGeneration
        validationReviewLoadingID = id
        validationEvidenceQueue.async { [weak self] in
            do {
                let session = try validationStore.session(id: id)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.developerMode, self.validationReviewGeneration == generation else { return }
                    self.validationReviewLoadingID = nil
                    if let recordingID = self.validationRecordingSessionID, recordingID != id {
                        // Keep the live recorder projection untouched. The
                        // review can still render attempts and export this
                        // historical session from its read-only snapshot.
                        self.validationReviewSession = session
                    } else {
                        self.validationReviewSession = nil
                        self.activeValidationSession = session
                        if session.status == .active { self.validationRecordingSessionID = id }
                        self.validationPromptQueue = []
                    }
                    self.validationStorageError = nil
                }
            } catch { DispatchQueue.main.async { [weak self] in guard let self, self.validationReviewGeneration == generation else { return }; self.validationReviewLoadingID = nil; self.validationStorageError = Self.describe(error) } }
        }
    }

    func pauseValidationSession() {
        if let pendingID = validationPendingRecordingSessionID, let validationStore {
            validationStartGeneration &+= 1; validationPendingRecordingSessionID = nil; validationPendingStartSettings = nil
            validationEvidenceQueue.async { try? validationStore.pause(sessionID: pendingID) }
            return
        }
        guard let id = activeValidationSession?.id, let validationStore else { return }
        validationRecordingSessionID = nil
        validationEvidenceQueue.async { [weak self] in
            do { _ = try validationStore.pause(sessionID: id); DispatchQueue.main.async { [weak self] in self?.refreshValidationSessions() } }
            catch { DispatchQueue.main.async { [weak self] in self?.validationStorageError = Self.describe(error) } }
        }
    }
    func resumeActiveValidationSession() {
        guard let id = activeValidationSession?.id, let validationStore else { return }
        validationViewGeneration &+= 1
        let generation = validationViewGeneration
        validationEvidenceQueue.async { [weak self] in
            do {
                _ = try validationStore.resume(sessionID: id)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.developerMode,
                          self.validationViewGeneration == generation,
                          self.activeValidationSession?.id == id else { return }
                    self.validationRecordingSessionID = id
                    self.refreshValidationSessions()
                }
            }
            catch { DispatchQueue.main.async { [weak self] in guard let self, self.validationViewGeneration == generation, self.activeValidationSession?.id == id else { return }; self.validationStorageError = Self.describe(error) } }
        }
    }
    func endValidationSession() {
        if let pendingID = validationPendingRecordingSessionID, let validationStore {
            validationStartGeneration &+= 1; validationPendingRecordingSessionID = nil; validationPendingStartSettings = nil; validationPromptQueue = []
            validationEvidenceQueue.async { try? validationStore.end(sessionID: pendingID) }
            return
        }
        guard let id = activeValidationSession?.id, let validationStore else { return }
        validationRecordingSessionID = nil; validationPromptQueue = []
        validationEvidenceQueue.async { [weak self] in
            do { _ = try validationStore.end(sessionID: id); DispatchQueue.main.async { [weak self] in self?.refreshValidationSessions() } }
            catch { DispatchQueue.main.async { [weak self] in self?.validationStorageError = Self.describe(error) } }
        }
    }
    func deleteValidationSession(_ id: UUID, completion: ((Result<Void, Error>) -> Void)? = nil) {
        guard let validationStore else { return }
        validationViewGeneration &+= 1
        let generation = validationViewGeneration
        validationDeletionGenerations[id] = generation
        validationDeletedSessionIDs.remove(id)
        let previousActive = activeValidationSession?.id == id ? activeValidationSession : nil
        let previousPromptQueue = previousActive == nil ? [] : validationPromptQueue
        let previousWasRecording = validationRecordingSessionID == id
        // Optimistically remove only the projection. A failed durable delete
        // restores it below, while a successful delete cannot be reintroduced
        // by a refresh that was already in flight.
        validationSessions.removeAll { $0.id == id }
        if validationPendingRecordingSessionID == id {
            validationStartGeneration &+= 1; validationPendingRecordingSessionID = nil; validationPendingStartSettings = nil
        }
        if activeValidationSession?.id == id { activeValidationSession = nil; validationPromptQueue = [] }
        if validationReviewSession?.id == id { validationReviewSession = nil }
        if validationReviewLoadingID == id {
            validationReviewGeneration &+= 1
            validationReviewLoadingID = nil
        }
        if validationRecordingSessionID == id { validationRecordingSessionID = nil }
        validationEvidenceQueue.async { [weak self] in
            do {
                try validationStore.delete(sessionID: id)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.validationDeletionGenerations[id] == generation else { return }
                    self.validationDeletionGenerations.removeValue(forKey: id)
                    self.validationDeletedSessionIDs.insert(id)
                    self.validationSessions.removeAll { $0.id == id }
                    completion?(.success(()))
                    self.refreshValidationSessions()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if self.validationDeletionGenerations[id] == generation {
                        self.validationDeletionGenerations.removeValue(forKey: id)
                    }
                    if self.validationViewGeneration == generation, let previousActive, self.activeValidationSession == nil {
                        self.activeValidationSession = previousActive
                        self.validationPromptQueue = previousPromptQueue
                        if previousWasRecording { self.validationRecordingSessionID = id }
                    }
                    self.validationStorageError = Self.describe(error)
                    completion?(.failure(error))
                    self.refreshValidationSessions(clearStorageError: false)
                }
            }
        }
    }

    @discardableResult
    func addValidationAttempt(clubID: UUID? = nil, clubName: String? = nil) -> UUID? {
        guard developerMode, let activeValidationSession, activeValidationSession.status == .active,
              let validationStore else { return nil }
        let sessionID = activeValidationSession.id
        let attempt = ValidationAttempt(clubID: clubID, clubName: clubName, sourceProfile: activeValidationSession.settings.sourceLabel)
        validationEvidenceQueue.async { [weak self] in
            do {
                _ = try validationStore.addAttempt(sessionID: sessionID, attempt: attempt)
                DispatchQueue.main.async { [weak self] in guard let self else { return }; if self.activeValidationSession?.id == sessionID { self.refreshValidationSessions() } }
            } catch { DispatchQueue.main.async { [weak self] in self?.validationStorageError = Self.describe(error) } }
        }
        return attempt.id
    }

    func dismissValidationPrompt(_ id: UUID) {
        guard !validationPromptSavingIDs.contains(id) else { return }
        validationPromptQueue.removeAll { $0 == id }
    }

    @discardableResult
    func saveValidationAttempt(_ attempt: ValidationAttempt) -> Bool {
        guard developerMode, validationStore != nil else { return false }
        saveValidationAttemptAsync(attempt) { _ in }
        return true
    }

    /// Saves the editor-owned fields and removes the prompt only after the
    /// durable write has completed.  The completion is always delivered on
    /// the main actor so the prompt can remain open on failure.
    func saveValidationAttemptAsync(_ attempt: ValidationAttempt,
                                    completion: @escaping (Result<ValidationAttempt, Error>) -> Void) {
        guard developerMode, let sessionID = activeValidationSession?.id,
              let validationStore else {
            completion(.failure(ValidationStoreError.storageUnavailable)); return
        }
        guard !validationPromptSavingIDs.contains(attempt.id) else { return }
        validationPromptSavingIDs.insert(attempt.id)
        validationEvidenceQueue.async { [weak self] in
            do {
                let saved = try validationStore.saveEditableAttempt(
                    sessionID: sessionID, attemptID: attempt.id,
                    referenceValues: attempt.referenceValues, status: attempt.status,
                    notes: attempt.notes, clubID: attempt.clubID,
                    clubName: attempt.clubName)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.validationPromptSavingIDs.remove(attempt.id)
                    if self.activeValidationSession?.id == sessionID {
                        self.dismissValidationPrompt(attempt.id)
                        self.refreshValidationSessions()
                    }
                    completion(.success(saved))
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.validationPromptSavingIDs.remove(attempt.id)
                    self.validationStorageError = Self.describe(error)
                    completion(.failure(error))
                }
            }
        }
    }

    @discardableResult
    func relinkValidationAttempt(_ attemptID: UUID, toShotID shotID: UUID) -> Bool {
        guard developerMode, let sessionID = activeValidationSession?.id, let validationStore,
              let record = shots.first(where: { $0.id == shotID }) else { return false }
        let snapshot = ValidationShotSnapshot(shot: record)
        validationEvidenceQueue.async { [weak self] in
            do {
                _ = try validationStore.relinkAttempt(sessionID: sessionID, attemptID: attemptID, shot: snapshot)
                DispatchQueue.main.async { [weak self] in guard let self else { return }; if self.activeValidationSession?.id == sessionID { self.refreshValidationSessions() } }
            } catch { DispatchQueue.main.async { [weak self] in self?.validationStorageError = Self.describe(error) } }
        }
        return true
    }

    @discardableResult
    func unlinkValidationAttempt(_ attemptID: UUID) -> Bool {
        guard developerMode, let sessionID = activeValidationSession?.id, let validationStore,
              activeValidationSession?.attempts.contains(where: { $0.id == attemptID }) == true else { return false }
        validationEvidenceQueue.async { [weak self] in
            do {
                _ = try validationStore.unlinkAttempt(sessionID: sessionID, attemptID: attemptID)
                DispatchQueue.main.async { [weak self] in guard let self else { return }; if self.activeValidationSession?.id == sessionID { self.refreshValidationSessions() } }
            } catch { DispatchQueue.main.async { [weak self] in self?.validationStorageError = Self.describe(error) } }
        }
        return true
    }

    @discardableResult
    func skipValidationAttempt(_ id: UUID, reason: String? = nil) -> Bool {
        guard developerMode, validationStore != nil else { return false }
        skipValidationAttemptAsync(id, reason: reason) { _ in }
        return true
    }

    func skipValidationAttemptAsync(_ id: UUID, reason: String? = nil,
                                    completion: @escaping (Result<ValidationAttempt, Error>) -> Void) {
        guard developerMode, let sessionID = activeValidationSession?.id,
              let validationStore else {
            completion(.failure(ValidationStoreError.storageUnavailable)); return
        }
        guard !validationPromptSavingIDs.contains(id) else { return }
        validationPromptSavingIDs.insert(id)
        validationEvidenceQueue.async { [weak self] in
            do {
                let skipped = try validationStore.skipAttempt(
                    sessionID: sessionID, attemptID: id, reason: reason)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.validationPromptSavingIDs.remove(id)
                    if self.activeValidationSession?.id == sessionID {
                        self.dismissValidationPrompt(id)
                        self.refreshValidationSessions()
                    }
                    completion(.success(skipped))
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.validationPromptSavingIDs.remove(id)
                    self.validationStorageError = Self.describe(error)
                    completion(.failure(error))
                }
            }
        }
    }

    @discardableResult
    func importValidationPhoto(_ data: Data, filename: String? = nil, mimeType: String = "image/jpeg", attemptID: UUID) -> Bool {
        guard let sessionID = beginValidationPhotoOperation(attemptID: attemptID) else { return false }
        importValidationPhotoAsync(data, filename: filename, mimeType: mimeType, sessionID: sessionID, attemptID: attemptID)
        return true
    }

    /// Pins an in-flight picker/camera operation to the session and attempt
    /// that began it. Completion remains valid after pause/end or a developer
    /// mode toggle, but no new operation can begin in those states.
    func beginValidationPhotoOperation(attemptID: UUID) -> UUID? {
        guard developerMode, let session = activeValidationSession,
              session.status == .active,
              session.attempts.contains(where: { $0.id == attemptID }) else { return nil }
        return session.id
    }

    func importValidationPhotoAsync(_ data: Data, filename: String? = nil, mimeType: String = "image/jpeg", sessionID: UUID, attemptID: UUID, completion: ((Result<Void, Error>) -> Void)? = nil) {
        guard let validationStore else { completion?(.failure(ValidationStoreError.storageUnavailable)); return }
        validationEvidenceQueue.async { [weak self] in
            do {
                _ = try validationStore.importPhoto(sessionID: sessionID, attemptID: attemptID, data: data, filename: filename, mimeType: mimeType)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if self.activeValidationSession?.id == sessionID { self.refreshValidationSessions() }
                    completion?(.success(()))
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.validationStorageError = Self.describe(error); completion?(.failure(error)) }
            }
        }
    }

    func exportValidationPackageAsync(sessionID: UUID, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let validationStore, let root = validationRoot else {
            completion(.failure(ValidationExportError.invalidDestination)); return
        }
        validationEvidenceQueue.async { [weak self] in
            do {
                let url = try ValidationPackageExporter.export(sessionID: sessionID, store: validationStore, destinationDirectory: root.appendingPathComponent("exports", isDirectory: true))
                DispatchQueue.main.async { completion(.success(url)) }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.validationStorageError = Self.describe(error)
                    completion(.failure(error))
                }
            }
        }
    }

    var validationExportDirectory: URL? { validationRoot?.appendingPathComponent("exports", isDirectory: true) }

    /// Loads a bounded, orientation-correct thumbnail off the main actor.
    /// The persisted original remains untouched and is never decoded by the
    /// editor view itself.
    func validationPhotoThumbnailData(sessionID: UUID, attemptID: UUID,
                                      photoID: UUID) async -> Data? {
        guard let validationStore,
              let url = try? validationStore.photoFileURL(
                sessionID: sessionID, attemptID: attemptID, photoID: photoID) else { return nil }
        return await Task.detached(priority: .utility) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 320
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                output, "public.jpeg" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return output as Data
        }.value
    }

    func archiveValidationRawCapture(identity: RawCaptureIdentity?, data: Data? = nil,
                                     complete: Bool = true, reason: String? = nil,
                                     receivedBytes: Int? = nil) {
        guard let validationStore else {
            guard developerMode, validationStoreInitializationPending,
                  bufferedValidationRaw.count < Self.validationRawBufferLimit else { return }
            let duplicate = bufferedValidationRaw.contains {
                $0.identity == identity && $0.complete == complete && $0.reason == reason
            }
            if !duplicate {
                bufferedValidationRaw.append(PendingValidationRaw(identity: identity, data: data,
                                                                  complete: complete, reason: reason,
                                                                  receivedBytes: receivedBytes))
            }
            return
        }
        // New events are accepted only by the active recording owner. Once
        // paused/ended, an exact identity lookup may still finish known
        // in-flight work, but an unrelated future event cannot land in the
        // last selected review session.
        let recordingID = developerMode ? validationRecordingSessionID : nil
        validationEvidenceQueue.async { [weak self] in
            do {
                let sessionID: UUID?
                if let identity {
                    // Exact identity wins over the current owner. A delayed
                    // transfer can finish after the user starts session B;
                    // it must remain with session A or stay unassigned.
                    sessionID = try validationStore.sessionIDForOwnedRaw(identity: identity) ?? recordingID
                } else {
                    sessionID = recordingID
                }
                guard let sessionID else { return }
                if let identity {
                    _ = try validationStore.archiveRaw(sessionID: sessionID, identity: identity, data: data, complete: complete, reason: reason)
                } else if !complete {
                    let payload = [
                        "reason": reason ?? "incomplete",
                        "receivedBytes": String(receivedBytes ?? data?.count ?? 0),
                        "identity": "unavailable"
                    ]
                    DispatchQueue.main.async { [weak self] in
                        self?.appendValidationEvidence(sessionID: sessionID, kind: "raw_capture_incomplete", payload: payload)
                    }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.refreshValidationSessions()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in self?.validationStorageError = Self.describe(error) }
            }
        }
    }

    /// Diagnostics are retained in the validation archive as redacted scalar
    /// evidence, independent of the normal rolling JSON file.  The write is
    /// serialized off the main/BLE callback path and a failed write remains
    /// visible as a storage error without deleting the normal log.
    private func appendValidationEvidence(sessionID: UUID, attemptID: UUID? = nil, kind: String, payload: [String: String], timestamp: Date = Date()) {
        let key = "\(sessionID.uuidString)|\(attemptID?.uuidString ?? "session")|\(kind)|\(payload["timestampUS"] ?? payload["shotID"] ?? payload["sequence"] ?? "")"
        guard validationDeletionGenerations[sessionID] == nil,
              !validationDeletedSessionIDs.contains(sessionID) else { return }
        guard let store = validationStore,
              !validationEvidenceKeys.contains(key),
              validationEvidenceInFlight.insert(key).inserted else { return }
        let evidence = ValidationDiagnosticEvidence(timestamp: timestamp, kind: kind, payload: payload)
        validationEvidenceQueue.async { [weak self] in
            do {
                _ = try store.appendEvidence(sessionID: sessionID, attemptID: attemptID, evidence: evidence, now: timestamp)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.validationEvidenceInFlight.remove(key)
                    guard self.validationDeletionGenerations[sessionID] == nil,
                          !self.validationDeletedSessionIDs.contains(sessionID) else { return }
                    self.validationEvidenceKeys.insert(key)
                    guard self.activeValidationSession?.id == sessionID else { return }
                    self.refreshValidationSessions()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self,
                          self.validationDeletionGenerations[sessionID] == nil,
                          !self.validationDeletedSessionIDs.contains(sessionID) else { return }
                    self.validationEvidenceInFlight.remove(key)
                    self.validationEvidenceRetryQueue[key] = PendingValidationEvidence(sessionID: sessionID, attemptID: attemptID, evidence: evidence, key: key)
                    self.validationStorageError = Self.describe(error)
                }
            }
        }
    }

    /// Retries validation evidence independently of the normal rolling-log
    /// cursor. A failed archive write must not lose an event merely because
    /// retainDiagnostics already advanced lastLoggedTimestampUS.
    private func retryPendingValidationEvidence() {
        guard let store = validationStore else { return }
        let deletedKeys = validationEvidenceRetryQueue.values
            .filter { validationDeletionGenerations[$0.sessionID] != nil || validationDeletedSessionIDs.contains($0.sessionID) }
            .map { $0.key }
        for key in deletedKeys { validationEvidenceRetryQueue.removeValue(forKey: key) }
        for pending in validationEvidenceRetryQueue.values where !validationEvidenceKeys.contains(pending.key) {
            guard validationEvidenceInFlight.insert(pending.key).inserted else { continue }
            validationEvidenceQueue.async { [weak self] in
                do {
                    _ = try store.appendEvidence(sessionID: pending.sessionID, attemptID: pending.attemptID, evidence: pending.evidence)
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        self.validationEvidenceInFlight.remove(pending.key)
                        guard self.validationDeletionGenerations[pending.sessionID] == nil,
                              !self.validationDeletedSessionIDs.contains(pending.sessionID) else {
                            self.validationEvidenceRetryQueue.removeValue(forKey: pending.key)
                            return
                        }
                        self.validationEvidenceRetryQueue.removeValue(forKey: pending.key)
                        self.validationEvidenceKeys.insert(pending.key)
                    }
                } catch {
                    DispatchQueue.main.async { [weak self] in
                        guard let self,
                              self.validationDeletionGenerations[pending.sessionID] == nil,
                              !self.validationDeletedSessionIDs.contains(pending.sessionID) else { return }
                        self.validationEvidenceInFlight.remove(pending.key)
                        self.validationStorageError = Self.describe(error)
                    }
                }
            }
        }
    }

    private func queueValidationShot(_ record: ShotRecord, allowCreate: Bool = true) {
        guard let validationStore else {
            guard allowCreate, developerMode, validationStoreInitializationPending else { return }
            let duplicate = bufferedValidationRecords.contains {
                $0.deviceID == record.deviceID &&
                $0.deviceSequence == record.deviceSequence &&
                $0.deviceCompletedAtUS == record.deviceCompletedAtUS
            }
            if !duplicate { bufferedValidationRecords.append(record) }
            return
        }
        let sessionID: UUID
        let sourceProfile: String
        let pendingGeneration: UInt64?
        if let pendingID = validationPendingRecordingSessionID,
           let pendingSettings = validationPendingStartSettings,
           developerMode, allowCreate {
            sessionID = pendingID; sourceProfile = pendingSettings.sourceLabel
            pendingGeneration = validationStartGeneration
        } else if let selectedSession = activeValidationSession {
            sessionID = selectedSession.id; sourceProfile = selectedSession.settings.sourceLabel
            pendingGeneration = nil
        } else { return }
        let snapshot = ValidationShotSnapshot(shot: record)
        let isActiveOwner = validationRecordingSessionID == sessionID && activeValidationSession?.status == .active
        guard !allowCreate || (developerMode && (isActiveOwner || pendingGeneration != nil)) else { return }
        let identity = ValidationSourceCaptureIdentity(deviceID: record.deviceID,
                                                       connectionID: record.experimentalIQConnectionID ?? "",
                                                       sequence: record.deviceSequence,
                                                       completedAtUS: record.deviceCompletedAtUS)
        let evidencePayload: [String: String] = ["shotID": record.id.uuidString,
                                                  "deviceID": record.deviceID,
                                                  "sequence": String(record.deviceSequence),
                                                  "completedAtUS": record.deviceCompletedAtUS.map(String.init) ?? "",
                                                  "protocol": record.protocolVersion,
                                                  "firmware": record.firmwareVersion ?? "",
                                                  "sensorMetricCount": String(record.measurements.metrics.count),
                                                  "experimentalAttached": record.experimentalIQAnalysis == nil ? "false" : "true"]
        validationEvidenceQueue.async { [weak self] in
            do {
                let result = try validationStore.upsertSourceAttempt(sessionID: sessionID,
                                                                      sourceShot: snapshot,
                                                                      sourceCaptureIdentity: identity,
                                                                      sourceProfile: sourceProfile,
                                                                      clubID: record.clubID,
                                                                      clubName: record.analysisClubSnapshot?.displayName,
                                                                      allowCreate: allowCreate)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    guard let attemptID = result.attemptID else { return }
                    guard self.validationDeletionGenerations[sessionID] == nil,
                          !self.validationDeletedSessionIDs.contains(sessionID) else { return }
                    if self.activeValidationSession?.id == sessionID {
                        let pendingStillCurrent = pendingGeneration.map { self.validationStartGeneration == $0 && self.developerMode } ?? true
                        if result.isCreated && allowCreate && pendingStillCurrent && !self.validationPromptQueue.contains(attemptID) && !self.validationPromptSavingIDs.contains(attemptID) {
                            self.validationPromptQueue.append(attemptID)
                        }
                        self.refreshValidationSessions()
                    }
                    self.appendValidationEvidence(sessionID: sessionID, attemptID: attemptID,
                                                  kind: result.isCreated ? "shot_snapshot" : "shot_context_enriched",
                                                  payload: evidencePayload)
                }
            } catch { DispatchQueue.main.async { [weak self] in guard let self, self.validationDeletionGenerations[sessionID] == nil, !self.validationDeletedSessionIDs.contains(sessionID) else { return }; self.validationStorageError = Self.describe(error) } }
        }
    }

    func setRangeTargetID(_ id: String?) {
        rangePreferences.targetID = id
        RangePreferenceStore().save(rangePreferences)
    }

    func setRangeSceneID(_ id: NortheastRangeSceneID) {
        rangePreferences.sceneID = id
        // A scene change invalidates any target/camera pairing from the old
        // authored manifest. RangeView resolves valid IDs before admission;
        // retaining the existing preference here preserves the old key for
        // backward-compatible installs and lets the new scene choose its
        // default when the ID is absent.
        RangePreferenceStore().save(rangePreferences)
        refreshRangeQuality()
    }

    func setRangeCameraID(_ id: String) {
        rangePreferences.cameraID = id
        RangePreferenceStore().save(rangePreferences)
    }

    func setRangeQualityPreference(_ quality: RangeRenderQuality) {
        rangePreferences.quality = quality
        RangePreferenceStore().save(rangePreferences)
        refreshRangeQuality()
    }

    func refreshRangeQuality() {
        activeRangeQuality = RangeQualityPolicy.profile(preference: rangePreferences.quality,
                                                        lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                                                        thermalState: Self.rangeThermalState(ProcessInfo.processInfo.thermalState),
                                                        profiles: RangeSceneManifest.northeastFlatPractice.qualityProfiles)
    }

    @discardableResult func upsertClub(_ club: ClubProfile) -> Bool {
        guard let repository = clubRepository else { persistenceError = "OPSLaunch could not save local data; the existing store was left untouched."; return false }
        do {
            try repository.upsert(club)
            clubs = repository.clubs
            clubRevision &+= 1
            cachedAnalytics = nil
            persistenceError = nil
            return true
        }
        catch { persistenceError = Self.describe(error); return false }
    }

    func addClub(_ preset: ClubProfile) {
        if preset.category == .putter {
            addDeveloperPutter()
            return
        }
        let copy = ClubProfile(displayName: preset.displayName, category: preset.category,
                               number: preset.number, loftDegrees: preset.loftDegrees,
                               sortOrder: activeClubs.count)
        upsertClub(copy)
    }

    func addDeveloperPutter() {
        guard developerMode, let preset = ClubCatalog.developerPresets.first else { return }
        if let existing = clubs.first(where: { $0.category == .putter }) {
            if !existing.isActive { reactivateClub(existing) }
            return
        }
        upsertClub(preset)
    }

    func replaceActiveClub(_ source: ClubProfile, with preset: ClubProfile) {
        guard source.isActive, let repository = clubRepository else { persistenceError = "OPSLaunch could not replace this club; the existing bag was left untouched."; return }
        var updated = clubs
        guard let sourceIndex = updated.firstIndex(where: { $0.id == source.id }) else { return }
        updated[sourceIndex].isActive = false
        updated[sourceIndex].archivedAt = Date()
        let replacement = ClubProfile(displayName: preset.displayName, category: preset.category,
                                      number: preset.number, loftDegrees: preset.loftDegrees,
                                      sortOrder: source.sortOrder)
        updated.append(replacement)
        do {
            try repository.replaceAll(updated)
            clubs = repository.clubs
            clubRevision &+= 1
            cachedAnalytics = nil
            persistenceError = nil
        }
        catch { persistenceError = Self.describe(error) }
    }

    func moveClub(_ club: ClubProfile, offset: Int) {
        guard let repository = clubRepository else { persistenceError = "OPSLaunch could not save ordering; the existing store was left untouched."; return }
        var ordered = activeClubs
        guard let index = ordered.firstIndex(where: { $0.id == club.id }) else { return }
        let target = index + offset
        guard ordered.indices.contains(target) else { return }
        ordered.swapAt(index, target)
        var updated = clubs
        for (order, item) in ordered.enumerated() {
            guard let i = updated.firstIndex(where: { $0.id == item.id }) else { continue }
            updated[i].sortOrder = order
        }
        do {
            try repository.replaceAll(updated)
            clubs = repository.clubs
            clubRevision &+= 1
            cachedAnalytics = nil
            persistenceError = nil
        }
        catch { persistenceError = Self.describe(error) }
    }

    /// Persists a native List drag reorder in one repository transaction.
    /// Archived clubs retain their existing order and historical identity.
    func moveClubs(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard let repository = clubRepository else {
            persistenceError = "OPSLaunch could not save ordering; the existing store was left untouched."
            return
        }
        var ordered = activeClubs
        ordered.move(fromOffsets: offsets, toOffset: destination)

        var updated = clubs
        for (order, item) in ordered.enumerated() {
            guard let index = updated.firstIndex(where: { $0.id == item.id }) else { continue }
            updated[index].sortOrder = order
        }
        do {
            try repository.replaceAll(updated)
            clubs = repository.clubs
            clubRevision &+= 1
            cachedAnalytics = nil
            persistenceError = nil
        } catch {
            persistenceError = Self.describe(error)
        }
    }

    func archiveClub(_ club: ClubProfile) {
        var updated = club; updated.isActive = false; updated.archivedAt = Date()
        guard upsertClub(updated) else { return }
        // Leave a pending Processing snapshot untouched. Once a safe
        // selection boundary is observed, choose the first visible fallback.
        applyActiveFallbackIfAllowed()
    }

    func reactivateClub(_ club: ClubProfile) {
        var updated = club; updated.isActive = true; updated.archivedAt = nil; updated.sortOrder = activeClubs.count
        upsertClub(updated)
    }

    func ingest(_ card: ShotCard, deviceID: String, transport: ShotTransport,
                firmwareVersion: String? = nil, protocolVersion: String? = nil,
                processorProvenance: String? = nil,
                connectionID: String? = nil,
                simulationScenarioID: String? = nil) {
        let frozenSimulationScenarioID = transport == .simulated
            ? (simulationScenarioID ?? "alpha-replay") : nil
        // Check replay identity before consuming the current Processing
        // snapshot. A delayed resync for an older result must never steal the
        // club context of a newer shot.
        if unsavedShots.contains(where: {
            $0.deviceID == deviceID && $0.deviceSequence == card.sequence &&
            $0.transport == transport && $0.deviceCompletedAtUS == card.timestampUS
        }) { return }
        let acceptedAnalysisProfile = LaunchMetricsPipeline.profileForAcceptedShot(
            configured: analysisProfile,
            developerMode: developerMode,
            transport: transport,
            metrics: card.metrics,
            evidence: card.launchEvidence,
            evidenceIssue: card.launchEvidenceIssue)
        guard let repository = shotRepository else {
            let assignment = coordinator.resolveResult()
            let frozenProcessorProvenance = ShotProcessorProvenance.freeze(
                advertised: processorProvenance, metrics: card.metrics)
            let record = ShotRecord(deviceID: deviceID, deviceSequence: card.sequence,
                                    capturedAt: Date(), deviceCompletedAtUS: card.timestampUS,
                                    transport: transport, clubID: assignment.clubID,
                                    clubAssignmentSource: assignment.source,
                                    analysisClubSnapshot: assignment.clubID.flatMap { clubID in
                                        clubs.first(where: { $0.id == clubID })
                                    },
                                    analysisProfile: acceptedAnalysisProfile,
                                    measurements: ShotMeasurements(metrics: card.metrics),
                                    launchEvidence: card.launchEvidence,
                                    launchEvidenceIssue: card.launchEvidenceIssue,
                                    processingTiming: card.processingTiming,
                                    experimentalIQConnectionID: connectionID,
                                    experimentalIQSettingsSnapshot: effectiveExperimentalIQSettings,
                                    firmwareVersion: firmwareVersion,
                                    processorProvenance: frozenProcessorProvenance,
                                    protocolVersion: protocolVersion ?? "OP/1.0",
                                    simulationScenarioID: frozenSimulationScenarioID)
            unsavedShots.append(record)
            queueValidationShot(record)
            persistenceError = "This accepted shot is waiting to be saved. Check storage and retry."
            presentation = coordinator.state
            return
        }
        if repository.contains(deviceID: deviceID, deviceSequence: card.sequence,
                               transport: transport, deviceCompletedAtUS: card.timestampUS) {
            return
        }
        let assignment = coordinator.resolveResult()
        let frozenProcessorProvenance = ShotProcessorProvenance.freeze(
            advertised: processorProvenance, metrics: card.metrics)
        let record = ShotRecord(deviceID: deviceID, deviceSequence: card.sequence,
                                capturedAt: Date(),
                                deviceCompletedAtUS: card.timestampUS, transport: transport,
                                clubID: assignment.clubID, clubAssignmentSource: assignment.source,
                                analysisClubSnapshot: assignment.clubID.flatMap { clubID in
                                    clubs.first(where: { $0.id == clubID })
                                },
                                analysisProfile: acceptedAnalysisProfile,
                                measurements: ShotMeasurements(metrics: card.metrics),
                                launchEvidence: card.launchEvidence,
                                launchEvidenceIssue: card.launchEvidenceIssue,
                                processingTiming: card.processingTiming,
                                experimentalIQConnectionID: connectionID,
                                experimentalIQSettingsSnapshot: effectiveExperimentalIQSettings,
                                firmwareVersion: firmwareVersion,
                                processorProvenance: frozenProcessorProvenance,
                                protocolVersion: protocolVersion ?? "OP/1.0",
                                simulationScenarioID: frozenSimulationScenarioID)
        let prepared = repository.prepareForAcceptance(record)
        let previousActiveSessionID = repository.activeSessionID
        let existingSessionIDs = Set(repository.sessions.map(\.id))
        var deferredDerivedJob: LaunchAnalysisJob?
        do {
            let result = try repository.append(prepared)
            if result {
                // Register the immutable job before publishing the new shots
                // projection. SwiftUI can therefore render the accepted
                // record as pending immediately instead of briefly treating
                // its absent flight fields as terminal Not available values.
                deferredDerivedJob = derivedAnalysisCoordinator.schedule(prepared)
                syncHistoryProjection()
                shots = derivedAnalysisCoordinator.applyingStaged(to: repository.shots)
                followNewHistorySessionIfNeeded(previousActiveSessionID: previousActiveSessionID,
                                                existingSessionIDs: existingSessionIDs,
                                                acceptedShot: prepared)
            }
            if unsavedShots.isEmpty {
                persistenceError = nil; persistenceFailureStage = nil; persistenceFailureReason = nil
            }
            presentation = coordinator.state
            applyActiveFallbackIfAllowed()
            if result {
                if let deferredDerivedJob { startDerivedAnalysis(deferredDerivedJob) }
                if let connectionID { scheduleExperimentalAnalysis(for: prepared, connectionID: connectionID) }
                queueValidationShot(prepared)
            }
        } catch {
            // `prepared` carries the frozen session ID; retain it verbatim for
            // a later save retry even if a newer shot crosses a boundary.
            unsavedShots.append(prepared)
            recordPersistenceFailure(error, initializing: false)
            persistenceError = "This accepted shot is waiting to be saved. Check storage and retry."
            presentation = coordinator.state
        }
    }

    /// Associates the connection identity emitted by BLEViewModel after the
    /// ordinary shot callback has persisted its immutable sensor record.
    /// This callback is idempotent and supports raw-first delivery without
    /// changing the established ShotCard API.
    func associateExperimentalShot(_ card: ShotCard, deviceID: String,
                                   connectionID: String, transport: ShotTransport) {
        guard let record = shots.first(where: { $0.deviceID == deviceID &&
                                                $0.transport == transport &&
                                                $0.deviceSequence == card.sequence &&
                                                $0.deviceCompletedAtUS == card.timestampUS }) else { return }
        scheduleExperimentalAnalysis(for: record, connectionID: connectionID)
    }

    /// Entry point after `RawCaptureStore.save` succeeds. The durable bytes
    /// are retained in a bounded map for correction/retry; raw release is
    /// independent of this worker.
    func ingestExperimentalRawCapture(identity: RawCaptureIdentity, data: Data) {
        let crc = RawCaptureCodec.crc32(data)
        let generation = experimentalGeneration(for: identity.connectionID)
        let captureIdentity = ExperimentalIQCaptureIdentity(raw: identity,
                                                             generation: generation,
                                                             crc32: crc)
        experimentalRawData[captureIdentity] = data
        experimentalRawOrder.removeAll { $0 == captureIdentity }
        experimentalRawOrder.append(captureIdentity)
        trimExperimentalRawData()
        let (decision, job) = experimentalIQCoordinator.registerCapture(captureIdentity, data: data)
        guard decision != .duplicate, decision != .stale, decision != .mismatch else { return }
        if let job {
            experimentalPendingJobs[captureIdentity] = job
            experimentalCaptureIdentityByShot[job.input.shotID] = captureIdentity
        }
        // Raw analysis is intentionally shared by unmatched diagnostics and a
        // later shot association. This avoids two FFTs for the same capture
        // and gives every completion a generation boundary.
        startExperimentalRawAnalysis(identity: captureIdentity, data: data,
                                      settings: effectiveExperimentalIQSettings)
    }

    /// Raw diagnostics clear is a generation boundary for unmatched and
    /// in-flight experimental work. Durable shot-owned results remain intact;
    /// a later raw capture must establish a fresh identity before attachment.
    func clearExperimentalRawDiagnostics() {
        experimentalIQCoordinator.clear()
        experimentalConnectionGenerations.removeAll()
        activeExperimentalConnectionID = nil
        experimentalRawData.removeAll()
        experimentalRawOrder.removeAll()
        experimentalUnmatchedAnalyses.removeAll()
        experimentalUnmatchedOrder.removeAll()
        experimentalPendingJobs.removeAll()
        experimentalCaptureIdentityByShot.removeAll()
        experimentalCaptureIdentityOrder.removeAll()
    }

    func retryUnsavedShots() {
        let previousActiveSessionID = shotRepository?.activeSessionID
        let existingSessionIDs = Set(shotRepository?.sessions.map(\.id) ?? [])
        let result = ShotRepositoryRetry.retry(repository: shotRepository,
                                               url: shotStoreURL ?? Self.currentShotStoreURL(),
                                               records: unsavedShots)
        shotRepository = result.repository
        unsavedShots = result.remaining
        if let error = result.failure {
            recordPersistenceFailure(error, initializing: result.repository == nil)
        } else {
            persistenceFailureStage = nil; persistenceFailureReason = nil
        }
        syncHistoryProjection()
        if let repository = result.repository { shots = repository.shots }
        if let repository = result.repository,
           let activeID = repository.activeSessionID,
           let accepted = result.appended.first(where: { $0.sessionID == activeID }) {
            followNewHistorySessionIfNeeded(previousActiveSessionID: previousActiveSessionID,
                                            existingSessionIDs: existingSessionIDs,
                                            acceptedShot: accepted)
        }
        retryPendingExperimentalWrites()
        persistenceError = result.remaining.isEmpty && result.failure == nil ? nil :
            "An accepted shot is still waiting to be saved. Check storage and retry."
        for record in result.appended {
            scheduleDerivedAnalysis(for: record)
            queueValidationShot(record)
            if let connectionID = record.experimentalIQConnectionID {
                scheduleExperimentalAnalysis(for: record, connectionID: connectionID)
            }
        }
        retryPendingDerivedAnalysis()
    }

    @discardableResult
    func setMeasurementSetup(distanceFeet: Double, radarHeightCM: Double,
                             ballHeightCM: Double, toleranceFeet: Double) -> Bool {
        let revision = analysisProfile.geometry.geometryRevision
        guard revision < Int.max,
              let configured = LaunchAnalysisProfile.configured(distanceFeet: distanceFeet,
                    radarHeightCM: radarHeightCM, ballHeightCM: ballHeightCM,
                    toleranceFeet: toleranceFeet, revision: revision + 1) else { return false }
        let profile = LaunchAnalysisProfile(geometry: configured.geometry, environment: analysisProfile.environment,
                                           geometryProvenance: configured.geometryProvenance, fallbackEnabled: analysisProfile.fallbackEnabled)
        guard
              LaunchAnalysisProfileStore().save(profile) else { return false }
        analysisProfile = profile
        return true
    }

    func setFallbackEnabled(_ enabled: Bool) {
        guard developerMode else { return }
        let profile = analysisProfile.withFallbackEnabled(enabled)
        if LaunchAnalysisProfileStore().save(profile) { analysisProfile = profile }
        else { persistenceError = "Could not save fallback estimate setting." }
    }

    func setExperimentalIQEnabled(_ enabled: Bool) {
        guard developerMode else { return }
        let value = ExperimentalIQSettings(enabled: enabled,
                                            selectedVariant: experimentalIQSettings.selectedVariant)
        guard ExperimentalIQSettingsStore().save(value) else {
            persistenceError = "Could not save the experimental I/Q setting."
            return
        }
        experimentalIQSettings = value
        displayAnalysisRevision &+= 1
    }

    func setExperimentalIQVariant(_ variant: ExperimentalIQVariantID) {
        guard developerMode else { return }
        let value = ExperimentalIQSettings(enabled: experimentalIQSettings.enabled,
                                            selectedVariant: variant)
        guard ExperimentalIQSettingsStore().save(value) else {
            persistenceError = "Could not save the experimental I/Q variant."
            return
        }
        experimentalIQSettings = value
        displayAnalysisRevision &+= 1
    }

    var historyRepairEvidence: PracticeHistoryRepairReport? { shotRepository?.repairReport }

    var persistenceEvidence: DiagnosticPersistenceRecord {
        DiagnosticPersistenceRecord(stage: persistenceFailureStage, reason: persistenceFailureReason,
                                    pendingCount: unsavedShots.count)
    }

    private func experimentalGeneration(for connectionID: String) -> UInt64 {
        if let known = experimentalConnectionGenerations[connectionID] { return known }
        if activeExperimentalConnectionID != nil {
            experimentalIQCoordinator.reconnect()
            // A reconnect is a diagnostics boundary too. Do not expose
            // unmatched evidence from the previous connection while workers
            // from that generation are still unwinding.
            experimentalRawData.removeAll()
            experimentalRawOrder.removeAll()
            experimentalUnmatchedAnalyses.removeAll()
            experimentalUnmatchedOrder.removeAll()
            experimentalPendingJobs.removeAll()
            experimentalCaptureIdentityByShot.removeAll()
            experimentalCaptureIdentityOrder.removeAll()
            experimentalConnectionGenerations.removeAll()
        }
        activeExperimentalConnectionID = connectionID
        let generation = experimentalIQCoordinator.generation
        experimentalConnectionGenerations[connectionID] = generation
        return generation
    }

    private func startExperimentalRawAnalysis(identity: ExperimentalIQCaptureIdentity,
                                              data: Data,
                                              settings: ExperimentalIQSettings) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let decoded = try ExperimentalIQRawDecoder.decode(data,
                                                                  expectedCRC: identity.crc32)
                let analysis = ExperimentalIQProcessor.analyze(decoded.capture,
                                                                context: decoded.context)
                DispatchQueue.main.async { [weak self] in
                    self?.finishExperimentalRawAnalysis(analysis, identity: identity,
                                                        settings: settings)
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, identity.generation == self.experimentalIQCoordinator.generation else { return }
                    if let job = self.experimentalPendingJobs.removeValue(forKey: identity) {
                        self.experimentalIQCoordinator.abandon(job)
                    }
                }
            }
        }
    }

    private func finishExperimentalRawAnalysis(_ analysis: ExperimentalIQAnalysis,
                                               identity: ExperimentalIQCaptureIdentity,
                                               settings: ExperimentalIQSettings) {
        // Clear/reconnect invalidates every outstanding raw worker. The
        // generation check prevents stale unmatched diagnostics from coming
        // back after that boundary.
        guard identity.generation == experimentalIQCoordinator.generation else { return }
        if let job = experimentalPendingJobs.removeValue(forKey: identity) {
            let result = makeExperimentalShotAnalysis(analysis, for: job)
            attachExperimentalAnalysis(result, for: job)
        } else {
            let result = ExperimentalIQShotAnalysis(captureIdentity: identity,
                                                     settings: settings,
                                                     analysis: analysis,
                                                     selectedFlight: nil,
                                                     status: "unmatched_raw")
            experimentalUnmatchedAnalyses[identity] = result
            experimentalUnmatchedOrder.removeAll { $0 == identity }
            experimentalUnmatchedOrder.append(identity)
            trimExperimentalUnmatchedAnalyses()
        }
    }

    private func makeExperimentalShotAnalysis(_ analysis: ExperimentalIQAnalysis,
                                              for job: ExperimentalIQAnalysisJob) -> ExperimentalIQShotAnalysis {
        let clubAwareAnalysis = ExperimentalIQProcessor.applyingClub(job.input.club, to: analysis)
        let flight = job.input.club.flatMap {
            ExperimentalIQFlight.calculate(analysis: clubAwareAnalysis,
                                           variant: job.input.settings.selectedVariant,
                                           club: $0,
                                           environment: job.input.profile.environment)
        }
        return ExperimentalIQShotAnalysis(captureIdentity: job.identity,
                                          settings: job.input.settings,
                                          analysis: clubAwareAnalysis,
                                          selectedFlight: flight)
    }

    private func trimExperimentalUnmatchedAnalyses() {
        // Transient unmatched results are kept at the durable evidence depth
        // so a delayed raw/shot association can still span the full ring.
        while experimentalUnmatchedAnalyses.count > RawCaptureRetention.limit,
              let oldest = experimentalUnmatchedOrder.first {
            experimentalUnmatchedAnalyses.removeValue(forKey: oldest)
            experimentalUnmatchedOrder.removeFirst()
        }
    }

    private func trimExperimentalRawData() {
        // This is an in-memory working cache, not durable storage; its bound
        // mirrors the durable ring only to avoid limiting delayed matching.
        while experimentalRawData.count > RawCaptureRetention.limit,
              let oldest = experimentalRawOrder.first {
            experimentalRawData.removeValue(forKey: oldest)
            experimentalRawOrder.removeFirst()
        }
    }

    private func retainExperimentalCaptureIdentity(_ identity: ExperimentalIQCaptureIdentity,
                                                   for shotID: UUID) {
        experimentalCaptureIdentityByShot[shotID] = identity
        experimentalCaptureIdentityOrder.removeAll { $0 == shotID }
        experimentalCaptureIdentityOrder.append(shotID)
        // Shot-to-capture identity correlation is transient but must cover
        // every currently retained durable shot.
        while experimentalCaptureIdentityOrder.count > RawCaptureRetention.limit,
              let oldest = experimentalCaptureIdentityOrder.first {
            experimentalCaptureIdentityByShot.removeValue(forKey: oldest)
            experimentalCaptureIdentityOrder.removeFirst()
        }
    }

    private func attachExperimentalAnalysis(_ result: ExperimentalIQShotAnalysis,
                                             for job: ExperimentalIQAnalysisJob) {
        guard experimentalIQCoordinator.isCurrent(job),
              let index = shots.firstIndex(where: { $0.id == job.input.shotID }) else { return }
        let current = shots[index]
        guard current.id == job.input.shotID,
              current.deviceID == job.input.deviceID,
              current.deviceSequence == job.input.sequence,
              current.deviceCompletedAtUS == job.input.completedAtUS,
              current.analysisClubSnapshot == job.input.club,
              (current.analysisProfile ?? .legacy) == job.input.profile else {
            experimentalIQCoordinator.invalidate(shotID: job.input.shotID)
            return
        }
        guard experimentalIQCoordinator.acceptCompletion(job) else { return }
        experimentalPendingJobs.removeValue(forKey: job.identity)
        experimentalUnmatchedAnalyses.removeValue(forKey: job.identity)
        experimentalUnmatchedOrder.removeAll { $0 == job.identity }
        retainExperimentalCaptureIdentity(job.identity, for: job.input.shotID)
        var updated = current
        updated.experimentalIQAnalysis = result
        shots[index] = updated
        queueValidationShot(updated, allowCreate: false)
        displayAnalysisRevision &+= 1
        var durable = shotRepository?.shots ?? []
        if let durableIndex = durable.firstIndex(where: { $0.id == updated.id }) {
            durable[durableIndex] = updated
            do {
                if let repository = shotRepository {
                    try repository.replaceAll(durable)
                    pendingExperimentalWrites.removeValue(forKey: updated.id)
                    syncHistoryProjection()
                } else {
                    pendingExperimentalWrites[updated.id] = PendingExperimentalWrite(
                        analysis: result, club: job.input.club, profile: job.input.profile)
                }
            } catch {
                pendingExperimentalWrites[updated.id] = PendingExperimentalWrite(
                    analysis: result, club: job.input.club, profile: job.input.profile)
                persistenceError = "Experimental I/Q analysis is visible but waiting for storage."
            }
        } else {
            pendingExperimentalWrites[updated.id] = PendingExperimentalWrite(
                analysis: result, club: job.input.club, profile: job.input.profile)
        }
    }

    private func scheduleExperimentalAnalysis(for record: ShotRecord,
                                              connectionID: String,
                                              captureIdentity forcedIdentity: ExperimentalIQCaptureIdentity? = nil,
                                              retainedData: Data? = nil) {
        let generation = experimentalGeneration(for: connectionID)
        let input = ExperimentalIQShotInput(
            shotID: record.id, deviceID: record.deviceID, connectionID: connectionID,
            generation: generation, sequence: record.deviceSequence,
            completedAtUS: record.deviceCompletedAtUS ?? 0,
            club: record.analysisClubSnapshot,
            profile: record.analysisProfile ?? .legacy,
            settings: record.experimentalIQSettingsSnapshot ?? effectiveExperimentalIQSettings)
        let (_, shotJob) = experimentalIQCoordinator.registerShot(input)
        var job = shotJob
        if let forcedIdentity,
           forcedIdentity.generation == generation,
           shotJob == nil {
            // Correction invalidation removes the old coordinator capture;
            // put the durable/retained bytes back through the same identity
            // matcher before falling back to a cached raw analysis.
            if let data = retainedData ?? experimentalRawData[forcedIdentity] ?? experimentalPendingJobs[forcedIdentity]?.data {
                let (_, captureJob) = experimentalIQCoordinator.registerCapture(forcedIdentity, data: data)
                job = captureJob
            } else {
                let (_, cachedJob) = experimentalIQCoordinator.registerCachedJob(identity: forcedIdentity,
                                                                                   input: input)
                job = cachedJob
            }
        }
        if let job {
            experimentalPendingJobs[job.identity] = job
            retainExperimentalCaptureIdentity(job.identity, for: record.id)
            if let unmatched = experimentalUnmatchedAnalyses.removeValue(forKey: job.identity) {
                attachExperimentalAnalysis(makeExperimentalShotAnalysis(unmatched.analysis, for: job), for: job)
            }
        }
    }

    private func retryPendingExperimentalWrites() {
        guard let repository = shotRepository, !pendingExperimentalWrites.isEmpty else { return }
        var candidate = repository.shots
        var applied: [UUID] = []
        var validationRecords: [ShotRecord] = []
        for (id, pending) in pendingExperimentalWrites {
            guard let index = candidate.firstIndex(where: { $0.id == id }) else {
                applied.append(id)
                continue
            }
            let current = candidate[index]
            guard current.analysisClubSnapshot == pending.club,
                  (current.analysisProfile ?? .legacy) == pending.profile else {
                // A correction changed the immutable input while the write
                // was down; never restore the stale flight result.
                applied.append(id)
                continue
            }
            var merged = current
            merged.experimentalIQAnalysis = pending.analysis
            candidate[index] = merged
            validationRecords.append(merged)
            applied.append(id)
        }
        do {
            try repository.replaceAll(candidate)
            for id in applied { pendingExperimentalWrites.removeValue(forKey: id) }
            shots = repository.shots
            syncHistoryProjection()
            for record in validationRecords { queueValidationShot(record, allowCreate: false) }
            persistenceError = nil
        } catch {
            persistenceError = "Experimental I/Q analysis is still waiting for storage."
        }
    }

    private func recordPersistenceFailure(_ error: Error, initializing: Bool) {
        let stage: String
        let reason: String
        switch error {
        case LocalStoreError.encodingFailed: stage = "encoding"; reason = "encoding_failed"
        case LocalStoreError.filesystemFailed(let domain, let code): stage = "filesystem"; reason = "\(domain)_\(code)"
        case LocalStoreError.invalidStore: stage = initializing ? "initialization" : "validation"; reason = "invalid_store"
        case LocalStoreError.newerSchema: stage = "initialization"; reason = "newer_schema"
        case LocalStoreError.unsupportedSchema: stage = "initialization"; reason = "unsupported_schema"
        case LocalStoreError.unreadable: stage = "initialization"; reason = "unreadable_store"
        case LocalStoreError.storageUnavailable: stage = "initialization"; reason = "storage_unavailable"
        case LocalStoreError.writeFailed: stage = initializing ? "initialization" : "filesystem"; reason = "write_failed"
        default: stage = initializing ? "initialization" : "unknown"; reason = "unknown_error"
        }
        persistenceFailureStage = stage; persistenceFailureReason = reason
    }

    private static func currentShotStoreURL() -> URL? {
#if DEBUG
        if let root = ProcessInfo.processInfo.environment["OPSLAUNCH_FIXTURE_ROOT"] {
            return URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("shots.json")
        }
#endif
        return (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true))?
            .appendingPathComponent("OPSLaunch", isDirectory: true).appendingPathComponent("shots.json")
    }

    /// Derived cards use app-local identities and never alter the five raw
    /// wire metric records.
    func derivedMetrics(for card: ShotCard, deviceID: String,
                        transport: ShotTransport) -> [String: MetricValue] {
        guard let record = shots.first(where: { $0.deviceID == deviceID &&
                                                $0.transport == transport &&
                                                $0.deviceSequence == card.sequence &&
                                                $0.deviceCompletedAtUS == card.timestampUS }) else { return [:] }
        var values: [String: MetricValue] = [:]
        let recordExperimentalEnabled = record.experimentalIQSettingsSnapshot?.enabled == true
        let showExperimental = developerMode && recordExperimentalEnabled && experimentalIQSettings.enabled
        let compactDeviceIQ = record.measurements.metrics["metric_1"]?.source == "ops243_iq"
        if showExperimental {
            if let experimental = record.experimentalIQAnalysis {
                // The variant is frozen with the shot. A later Developer
                // picker change affects future jobs only.
                let selected = experimental.settings.selectedVariant
                let variant = experimental.analysis.variant(selected)
                if let flight = experimental.selectedFlight,
                   flight.sourceProvenance == ExperimentalIQFlight.compactDeviceProvenance,
                   flight.trajectory.carryYards.isFinite,
                   let total = flight.trajectory.totalYards, total.isFinite {
                    let reason = "device_compact_iq_v1:\(String(format: "%.1f", flight.sourceSpeedMPH))mph"
                    let confidence = Float(flight.trajectory.confidence)
                    values["carry"] = MetricValue(value: flight.trajectory.carryYards,
                                                   unit: "yd", source: "ops243_iq_compact",
                                                   validity: .estimated, reason: reason,
                                                   confidence: confidence, kind: "ESTIMATED")
                    values["total"] = MetricValue(value: total, unit: "yd",
                                                   source: "ops243_iq_compact",
                                                   validity: .estimated, reason: reason,
                                                   confidence: confidence, kind: "ESTIMATED")
                    values["verticalLaunch"] = MetricValue(
                        value: flight.clubPriorAngleDegrees, unit: "°", source: "model",
                        validity: .estimated,
                        reason: "device_compact_iq_v1:angle_prior",
                        confidence: 0.2, kind: "ESTIMATED")
                    if flight.trajectory.apexYards.isFinite {
                        values["apex"] = MetricValue(
                            value: flight.trajectory.apexYards * 3.0, unit: "ft",
                            source: "ops243_iq_compact", validity: .estimated,
                            reason: reason, confidence: confidence, kind: "ESTIMATED")
                    }
                } else if let flight = experimental.selectedFlight,
                   flight.variant == selected,
                   variant?.decision == .accepted,
                   let speed = variant?.acceptedBallMPH,
                   flight.trajectory.carryYards.isFinite,
                   let total = flight.trajectory.totalYards, total.isFinite {
                    let reason = "experimental_iq_\(selected.rawValue):\(String(format: "%.1f", speed))mph"
                    values["carry"] = MetricValue(value: flight.trajectory.carryYards,
                                                   unit: "yd", source: "experimental_iq",
                                                   validity: .estimated, reason: reason,
                                                   confidence: Float(flight.trajectory.confidence), kind: "ESTIMATED")
                    values["total"] = MetricValue(value: total, unit: "yd", source: "experimental_iq",
                                                   validity: .estimated, reason: reason,
                                                   confidence: Float(flight.trajectory.confidence), kind: "ESTIMATED")
                    if flight.trajectory.apexYards.isFinite {
                        values["apex"] = MetricValue(
                            value: flight.trajectory.apexYards * 3.0, unit: "ft",
                            source: "experimental_iq", validity: .estimated, reason: reason,
                            confidence: Float(flight.trajectory.confidence), kind: "ESTIMATED")
                    }
                } else {
                    let reason = variant?.decision.rawValue ?? "pending"
                    values["carry"] = .absent(unit: "yd", reason: "experimental_iq_\(reason)", kind: "ESTIMATED")
                    values["total"] = .absent(unit: "yd", reason: "experimental_iq_\(reason)", kind: "ESTIMATED")
                }
            } else if let compactValues = LaunchMetricsPipeline.compactDeviceIQDisplayMetrics(
                metrics: record.measurements.metrics, trajectory: record.trajectoryAnalysis) {
                // The ordinary immutable launch pipeline already ran the
                // frozen TrajectoryEngine inputs for this compact result.
                // Raw diagnostics remain optional and must not hide Carry or
                // Total while their separate phone worker is pending.
                values.merge(compactValues) { _, replacement in replacement }
                if let trajectory = record.trajectoryAnalysis,
                   trajectory.apexYards.isFinite {
                    values["apex"] = MetricValue(
                        value: trajectory.apexYards * 3.0, unit: "ft", source: "model",
                        validity: .estimated, reason: trajectory.modelVersion,
                        confidence: Float(trajectory.confidence), kind: "ESTIMATED")
                }
            } else {
                values["carry"] = .absent(unit: "yd", reason: "experimental_iq_pending", kind: "ESTIMATED")
                values["total"] = .absent(unit: "yd", reason: "experimental_iq_pending", kind: "ESTIMATED")
            }
        }
        if let estimate = record.verticalLaunchEstimate {
            let angleReason = compactDeviceIQ && record.trajectoryAnalysis != nil
                ? "device_compact_iq_v1:angle_prior" : estimate.modelVersion
            values["verticalLaunch"] = MetricValue(value: estimate.degrees, unit: "°", source: "model",
                                                    validity: .estimated, reason: angleReason,
                                                    confidence: Float(estimate.confidence), kind: "ESTIMATED")
        }
        if !showExperimental, let analysis = record.trajectoryAnalysis {
            values["carry"] = MetricValue(value: analysis.carryYards, unit: "yd", source: "model",
                                           validity: .estimated, reason: analysis.modelVersion,
                                           confidence: Float(analysis.confidence), kind: "ESTIMATED")
        }
        else if !showExperimental, let fallback = record.carryFallbackEstimate {
            values["carry"] = MetricValue(value: fallback.carryYards, unit: "yd", source: fallback.source,
                                          validity: .estimated, reason: fallback.modelVersion,
                                          confidence: Float(fallback.confidence), kind: "ESTIMATED")
        }
        if !showExperimental, let analysis = record.trajectoryAnalysis,
           let total = analysis.totalYards, total.isFinite {
            values["total"] = MetricValue(value: total, unit: "yd", source: "model",
                                          validity: .estimated, reason: analysis.modelVersion,
                                          confidence: Float(analysis.confidence), kind: "ESTIMATED")
        }
        if !showExperimental, let analysis = record.trajectoryAnalysis,
           analysis.apexYards.isFinite {
            values["apex"] = MetricValue(value: analysis.apexYards * 3.0, unit: "ft",
                                          source: "model", validity: .estimated,
                                          reason: analysis.modelVersion,
                                          confidence: Float(analysis.confidence), kind: "ESTIMATED")
        }
        if derivedAnalysisCoordinator.isAwaitingAnalysis(for: record) {
            // Keep one Flight Metrics card mounted across the accepted-shot
            // handoff. Only fields that are still absent become pending;
            // preview/experimental or already-computed values remain intact.
            let pending: [(String, String)] = [
                ("carry", "yd"), ("total", "yd"),
                ("apex", "ft"), ("verticalLaunch", "°")
            ]
            for (key, unit) in pending {
                // Keep any existing provisional/experimental entry and only
                // fill a genuinely absent field with the handoff state.
                if values[key] == nil {
                    values[key] = .absent(unit: unit, reason: "flight_processing", kind: "ESTIMATED")
                }
            }
        }
        return values
    }

    func isAwaitingAnalysis(for card: ShotCard, deviceID: String,
                            transport: ShotTransport) -> Bool {
        guard let record = shots.first(where: { $0.deviceID == deviceID &&
                                                $0.transport == transport &&
                                                $0.deviceSequence == card.sequence &&
                                                $0.deviceCompletedAtUS == card.timestampUS }) else { return false }
        return derivedAnalysisCoordinator.isAwaitingAnalysis(for: record)
    }

    /// Returns the HUD's raw card and derived analysis only when all four
    /// accepted-shot identity fields match. A delayed model result for an
    /// earlier sequence therefore cannot borrow distances or apex for the
    /// current card.
    func rangeHUDSnapshot(for card: ShotCard, deviceID: String,
                          transport: ShotTransport) -> RangeHUDSnapshot {
        let identity = RangeShotIdentity(deviceID: deviceID, transport: transport,
                                         sequence: card.sequence, completedAtUS: card.timestampUS)
        let record = shots.first(where: { $0.deviceID == deviceID &&
                                          $0.transport == transport &&
                                          $0.deviceSequence == card.sequence &&
                                          $0.deviceCompletedAtUS == card.timestampUS })
        return RangeHUDSnapshot(identity: identity, metrics: card.metrics,
                                analysis: record?.trajectoryAnalysis,
                                verticalLaunchEstimate: record?.verticalLaunchEstimate,
                                carryFallbackEstimate: record?.carryFallbackEstimate)
    }

    private func scheduleDerivedAnalysis(for record: ShotRecord) {
        guard let job = derivedAnalysisCoordinator.schedule(record) else { return }
        startDerivedAnalysis(job)
    }

    private func startDerivedAnalysis(_ job: LaunchAnalysisJob) {
        let identity = job.input.shotID
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let analysis = LaunchMetricsPipeline.analyze(metrics: job.input.metrics,
                                                         evidence: job.input.evidence,
                                                         evidenceIssue: job.input.evidenceIssue,
                                                         club: job.input.club, profile: job.input.profile)
            DispatchQueue.main.async {
                guard let self,
                      let index = self.shots.firstIndex(where: { $0.id == identity }) else { return }
                let current = self.shots[index]
                guard self.derivedAnalysisCoordinator.canAttach(job, to: current) else { return }
                var updated = self.shots[index]
                updated.verticalLaunchEstimate = analysis.verticalLaunchEstimate
                updated.trajectoryAnalysis = analysis.trajectoryAnalysis
                updated.carryFallbackEstimate = analysis.carryFallbackEstimate
                // Keep the accepted result visible even if the durable write
                // is temporarily unavailable.  The immutable input remains
                // queued for retry from raw evidence.
                self.shots[index] = updated
                // Enrich the UUID-owned validation attempt after normal
                // trajectory/vertical/fallback analysis finishes, including
                // paused or ended sessions. This preserves references,
                // photos, and raw archives while adding late model evidence.
                self.queueValidationShot(updated, allowCreate: false)
                self.displayAnalysisRevision &+= 1
                self.cachedAnalytics = nil
                guard self.derivedAnalysisCoordinator.stage(analysis, for: job, current: updated) else { return }
                guard let repository = self.shotRepository else {
                    self.persistenceError = "This accepted shot is waiting for storage before its estimate can be saved."
                    return
                }
                do {
                    _ = try self.derivedAnalysisCoordinator.persistStaged(records: repository.shots) { values in
                        try repository.replaceAll(values)
                    }
                    self.syncHistoryProjection()
                    self.shots = self.derivedAnalysisCoordinator.applyingStaged(to: repository.shots)
                    self.persistenceError = nil
                } catch {
                    self.persistenceError = Self.describe(error)
                }
            }
        }
    }

    /// Retries only the derived projection. Raw accepted evidence is already
    /// durable, so a later storage retry must not create a duplicate shot.
    private func retryPendingDerivedAnalysis() {
        if let repository = shotRepository, !derivedAnalysisCoordinator.stagedShotIDs.isEmpty {
            do {
                _ = try derivedAnalysisCoordinator.persistStaged(records: repository.shots) { values in
                    try repository.replaceAll(values)
                }
                syncHistoryProjection()
                shots = derivedAnalysisCoordinator.applyingStaged(to: repository.shots)
                persistenceError = nil
            } catch {
                persistenceError = Self.describe(error)
                return
            }
        }
        let jobs = derivedAnalysisCoordinator.retryPending(records: shots)
        for job in jobs { startDerivedAnalysis(job) }
    }

    private func cancelDerivedAnalysis(for identity: UUID) {
        derivedAnalysisCoordinator.cancel(shotID: identity)
    }

    func correctClub(shot: ShotRecord, to clubID: UUID?) {
        do {
            let priorExperimentalIdentity = shot.experimentalIQAnalysis?.captureIdentity ??
                experimentalCaptureIdentityByShot[shot.id]
            let priorExperimentalAnalysis = shot.experimentalIQAnalysis
            let priorExperimentalData = priorExperimentalIdentity.flatMap {
                experimentalRawData[$0] ?? experimentalPendingJobs[$0]?.data
            }
            guard let repository = shotRepository else { persistenceError = "OPSLaunch could not save this correction; the existing store was left untouched."; return }
            let snapshot = clubID.flatMap { targetID in
                clubs.first(where: { $0.id == targetID })
            }
            try repository.correctClub(shotID: shot.id, clubID: clubID,
                                       analysisClubSnapshot: snapshot)
            syncHistoryProjection()
            shots = derivedAnalysisCoordinator.applyingStaged(to: repository.shots)
            persistenceError = nil
            if let updated = shots.first(where: { $0.id == shot.id }) {
                // Club correction changes the model input. Invalidate any
                // in-flight result using the old prior and reschedule from
                // the corrected immutable record.
                cancelDerivedAnalysis(for: updated.id)
                scheduleDerivedAnalysis(for: updated)
                experimentalIQCoordinator.invalidate(shotID: updated.id)
                if let priorExperimentalIdentity {
                    experimentalPendingJobs.removeValue(forKey: priorExperimentalIdentity)
                    if let priorExperimentalAnalysis {
                        experimentalUnmatchedAnalyses[priorExperimentalIdentity] =
                            ExperimentalIQShotAnalysis(captureIdentity: priorExperimentalIdentity,
                                                       settings: priorExperimentalAnalysis.settings,
                                                       analysis: priorExperimentalAnalysis.analysis,
                                                       selectedFlight: nil,
                                                       status: "unmatched_raw")
                        experimentalUnmatchedOrder.removeAll { $0 == priorExperimentalIdentity }
                        experimentalUnmatchedOrder.append(priorExperimentalIdentity)
                        trimExperimentalUnmatchedAnalyses()
                    }
                    scheduleExperimentalAnalysis(for: updated,
                                                 connectionID: priorExperimentalIdentity.connectionID,
                                                 captureIdentity: priorExperimentalIdentity,
                                                 retainedData: priorExperimentalData)
                }
            }
            let allowedClubIDs = Set(activeClubs.map(\.id))
            switch RecentShotClubCorrectionPolicy.decision(
                correctedShotID: shot.id,
                latestShotID: shots.first?.id,
                targetClubID: clubID,
                allowedClubIDs: allowedClubIDs,
                canSelectClub: canSelectClub) {
            case .ignore:
                break
            case .synchronize(let synchronizedClubID):
                // Route through the coordinator gate so the published
                // selection and its persistence cannot diverge while a shot
                // is in flight or the club is inactive/developer-only.
                selectClub(synchronizedClubID)
            }
        } catch { persistenceError = Self.describe(error) }
    }

    /// Clears only the durable diagnostics projection. Published state and
    /// the append watermark change only after the atomic store write succeeds.
    @discardableResult
    func clearDiagnostics() -> Bool {
        guard let diagnosticsStore else {
            persistenceError = "OPSLaunch could not clear diagnostics; existing records were left untouched."
            return false
        }
        do {
            try DiagnosticsClearTransaction.clear(store: diagnosticsStore,
                                                   lastLoggedTimestampUS: &lastLoggedTimestampUS)
        } catch {
            persistenceError = Self.describe(error)
            return false
        }
        diagnosticsLogs = []
        persistenceError = nil
        return true
    }

    /// Clears the durable shot and diagnostic snapshots together. Published
    /// state is changed only after both atomic writes succeed; if the second
    /// write fails, restore both prior snapshots on a best-effort basis.
    @discardableResult
    func clearShotsAndDiagnostics() -> Bool {
        guard let shotRepository, let diagnosticsStore else {
            persistenceError = "OPSLaunch could not clear session data; existing records were left untouched."
            return false
        }
        let previousHistory = shotRepository.snapshot
        let previousDiagnostics = diagnosticsStore.records
        do {
            try shotRepository.clear()
            try diagnosticsStore.clear()
        } catch {
            try? shotRepository.restore(previousHistory)
            try? diagnosticsStore.replaceAll(previousDiagnostics)
            persistenceError = Self.describe(error)
            return false
        }
        shots = []
        sessions = []
        activeSessionID = nil
        historyRevision = shotRepository.historyRevision
        var selection = PracticeHistorySelection()
        selection.clear()
        historyScope = selection.scope
        lastHistorySessionID = nil
        Self.saveHistorySelection(selection)
        unsavedShots = []
        experimentalIQCoordinator.clear()
        experimentalConnectionGenerations.removeAll()
        activeExperimentalConnectionID = nil
        experimentalRawData.removeAll()
        experimentalRawOrder.removeAll()
        experimentalUnmatchedAnalyses.removeAll()
        experimentalUnmatchedOrder.removeAll()
        experimentalPendingJobs.removeAll()
        experimentalCaptureIdentityByShot.removeAll()
        experimentalCaptureIdentityOrder.removeAll()
        pendingExperimentalWrites.removeAll()
        for identity in derivedAnalysisCoordinator.pendingShotIDs {
            cancelDerivedAnalysis(for: identity)
        }
        diagnosticsLogs = []
        lastLoggedTimestampUS = 0
        persistenceError = nil
        return true
    }

    func retainDiagnostics(_ entries: [BLELogEntry]) {
        guard let store = diagnosticsStore else { return }
        retryPendingValidationEvidence()
        let newEntries = entries.filter { $0.timestampUS > lastLoggedTimestampUS }
        if !newEntries.isEmpty {
            let records = newEntries.map { entry in
                DiagnosticLogRecord(timestampUS: entry.timestampUS,
                                    level: entry.direction.contains("error") ? "error" : "info",
                                    direction: entry.direction, purpose: entry.purpose,
                                    byteCount: entry.byteCount, redacted: entry.redacted,
                                    summary: entry.redacted ? "\(entry.purpose) (redacted)" : entry.purpose,
                                    channel: entry.channel, fragmentIndex: entry.fragmentIndex,
                                    fragmentCount: entry.fragmentCount,
                                    payloadHex: entry.redacted ? nil : entry.bytes.map { String(format: "%02x", $0) }.joined())
            }
            do {
                try store.appendBatch(records)
                lastLoggedTimestampUS = newEntries.map(\.timestampUS).max() ?? lastLoggedTimestampUS
                if developerMode, let activeValidationSession, activeValidationSession.status == .active {
                    let sessionID = activeValidationSession.id
                    for entry in newEntries {
                        appendValidationEvidence(sessionID: sessionID, kind: "diagnostic_log", payload: [
                            "timestampUS": String(entry.timestampUS), "level": entry.direction.contains("error") ? "error" : "info",
                            "direction": entry.direction, "purpose": entry.purpose, "channel": entry.channel.map(String.init) ?? "",
                            "fragmentIndex": entry.fragmentIndex.map(String.init) ?? "", "fragmentCount": entry.fragmentCount.map(String.init) ?? "",
                            "redacted": entry.redacted ? "true" : "false"
                        ], timestamp: Date())
                    }
                }
            } catch {
                persistenceError = Self.describe(error)
                return
            }
        }
        // ContentView calls this on its diagnostics timer. Avoid publishing
        // an identical value on every tick: that redraws the launch header
        // while a native Menu is open and can reset its scroll position.
        let records = store.records
        if diagnosticsLogs != records {
            diagnosticsLogs = records
        }
    }

    func diagnosticsExport() -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(diagnosticsLogs)) ?? Data("[]".utf8)
    }

    /// Prepares the bounded User Mode support artifact from the durable log.
    /// The completion is delivered on the main actor after the small JSON
    /// projection has been written to a unique temporary URL; nothing is
    /// uploaded or shared automatically.
    func prepareSupportDiagnostics(firmwareVersion: String?,
                                   completion: @escaping (Result<URL, Error>) -> Void) {
        let document = SupportDiagnosticsDocument.make(
            logs: diagnosticsLogs,
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            appVersion: Self.appVersion,
            appBuild: Self.appBuild,
            firmwareVersion: firmwareVersion)
        DispatchQueue.global(qos: .utility).async {
            do {
                let data = try SupportDiagnosticsDocument.jsonData(document)
                let url = try DiagnosticsJSONFileWriter.write(data)
                DispatchQueue.main.async { completion(.success(url)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case LocalStoreError.newerSchema(let found, _):
            return "Saved data was created by a newer OPSLaunch version (schema \(found)); it was left untouched."
        case LocalStoreError.unreadable:
            return "Saved shots or clubs could not be read; no data was overwritten."
        case LocalStoreError.writeFailed:
            return "OPSLaunch could not save this change. Check available storage and try again."
        default: return "OPSLaunch could not save local data."
        }
    }

    private func syncHistoryProjection() {
        guard let repository = shotRepository else { return }
        sessions = repository.sessions
        activeSessionID = repository.activeSessionID
        historyRevision = repository.historyRevision
        var selection = Self.loadHistorySelection()
        _ = selection.resolve(sessions: historySessions)
        historyScope = selection.scope
        lastHistorySessionID = selection.lastSessionID
        Self.saveHistorySelection(selection)
    }

    /// A newly materialized live session is the one automatic browsing
    /// transition. Existing sessions, duplicate/replayed shots, delayed
    /// retries, and derived-analysis writes must never override a manual
    /// history selection. The selected club filter is cleared only when it
    /// would hide the first shot that made the new session visible.
    private func followNewHistorySessionIfNeeded(previousActiveSessionID: UUID?,
                                                  existingSessionIDs: Set<UUID>,
                                                  acceptedShot: ShotRecord) {
        guard acceptedShot.transport == .live,
              let newActiveSessionID = activeSessionID else { return }
        var selection = Self.loadHistorySelection()
        guard selection.followingNewLiveSession(previousActiveSessionID: previousActiveSessionID,
                                                newActiveSessionID: newActiveSessionID,
                                                existingSessionIDs: existingSessionIDs,
                                                sessions: historySessions) else { return }
        historyScope = selection.scope
        lastHistorySessionID = selection.lastSessionID
        if let historyClubFilter, historyClubFilter != acceptedShot.clubID {
            self.historyClubFilter = nil
        }
        cachedAnalytics = nil
        Self.saveHistorySelection(selection)
    }

    private static func rangeThermalState(_ state: ProcessInfo.ThermalState) -> RangeThermalState {
        switch state {
        case .critical: return .critical
        case .serious: return .serious
        case .fair: return .fair
        default: return .nominal
        }
    }
}
