// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import PhotosUI
import UIKit
import AVFoundation
import OPSLaunchCore

struct ValidationSessionsView: View {
    @ObservedObject var environment: AppEnvironment
    @State private var showSetup = false
    @State private var showActiveSessionAlert = false
    @State private var pendingActiveSessionAlert = false
    @State private var selectedSessionID: UUID?
    @State private var pendingStartedSessionID: UUID?
    var body: some View {
        Group {
            if !environment.developerMode {
                ContentUnavailableView("Developer Mode is off", systemImage: "lock.fill", description: Text("Enable Developer Mode to use validation sessions."))
            } else {
                List {
                    Section {
                        Button {
                            if environment.activeValidationSession?.status == .active {
                                showActiveSessionAlert = true
                            } else {
                                showSetup = true
                            }
                        } label: { Label("Start validation session", systemImage: "plus.circle.fill") }
                    }
                    Section("Saved sessions") {
                        if environment.validationSessions.isEmpty { Text("No validation sessions yet.").foregroundStyle(.secondary) }
                        ForEach(environment.validationSessions) { summary in
                            NavigationLink {
                                ValidationSessionReviewView(environment: environment, sessionID: summary.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) { Text(summary.sourceLabel).font(.headline); Text("\(summary.savedCount) saved · \(summary.attemptCount) attempts · \(summary.status.rawValue.capitalized)").font(.caption).foregroundStyle(.secondary) }
                            }
                            .swipeActions { Button("Delete", role: .destructive) { environment.deleteValidationSession(summary.id) } }
                        }
                    }
                    if let error = environment.validationStorageError {
                        Section {
                            Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                            Button("Retry loading sessions") { environment.refreshValidationSessions() }
                        }
                    }
                }
                .navigationDestination(item: $selectedSessionID) { id in
                    ValidationSessionReviewView(environment: environment, sessionID: id)
                }
                .sheet(isPresented: $showSetup, onDismiss: {
                    if let id = pendingStartedSessionID {
                        pendingStartedSessionID = nil
                        selectedSessionID = id
                    }
                    if pendingActiveSessionAlert {
                        pendingActiveSessionAlert = false
                        showActiveSessionAlert = true
                    }
                }) {
                    ValidationSetupView(environment: environment,
                                        onActiveSessionBlocked: { pendingActiveSessionAlert = true }) { id in
                        pendingStartedSessionID = id
                    }
                }
            }
        }
        .navigationTitle("Validation Sessions")
        .onAppear { environment.refreshValidationSessions() }
        .alert("Validation session already active", isPresented: $showActiveSessionAlert) {
            if let id = environment.activeValidationSession?.id {
                Button("Open Current Session") {
                    showSetup = false
                    selectedSessionID = id
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Finish or pause the current validation session before starting another. The current session keeps its saved shots and references.")
        }
    }
}

struct ValidationSetupView: View {
    @ObservedObject var environment: AppEnvironment
    var onActiveSessionBlocked: (() -> Void)? = nil
    var onStarted: ((UUID) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var monitor: ValidationMonitorProfile = .toptracerRange
    @State private var sourceLabel = "Toptracer Range"
    @State private var model = ""
    @State private var speed: ValidationSpeedUnit = .mph
    @State private var distance: ValidationDistanceUnit = .yards
    @State private var basis: ValidationDistanceBasis = .flatCarry
    @State private var compensation: ValidationCompensation = .unknown
    @State private var capture: ValidationCaptureMethod = .photo
    @State private var starting = false
    @State private var errorMessage: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("Monitor") {
                    Picker("Profile", selection: $monitor) { ForEach(ValidationMonitorProfile.allCases) { Text($0.title).tag($0) } }
                    TextField("Source label", text: $sourceLabel)
                    TextField("Model (optional)", text: $model)
                }
                Section("Definitions") {
                    Picker("Speed", selection: $speed) { ForEach(ValidationSpeedUnit.allCases) { Text($0.title).tag($0) } }
                    Picker("Distance", selection: $distance) { ForEach(ValidationDistanceUnit.allCases) { Text($0.title).tag($0) } }
                    Picker("Distance basis", selection: $basis) { ForEach(ValidationDistanceBasis.allCases) { Text($0.title).tag($0) } }
                    Picker("Compensation", selection: $compensation) { ForEach(ValidationCompensation.allCases) { Text($0.title).tag($0) } }
                }
                Section("Capture") { Picker("Default input", selection: $capture) { ForEach(ValidationCaptureMethod.allCases) { Text($0.title).tag($0) } }; Text("Photos are kept at full available resolution for later interpretation. Values are optional and never replace sensor analysis.").font(.footnote).foregroundStyle(.secondary) }
                if starting { Section { ProgressView("Saving validation session…") } }
                if let errorMessage { Section { Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red) } }
            }
            .navigationTitle("New Validation Session")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(starting) }; ToolbarItem(placement: .confirmationAction) { Button("Start") { start() }.disabled(starting) } }
            .interactiveDismissDisabled(starting)
        }
    }

    private func start() {
        let settings = ValidationSessionSettings(monitor: monitor,
                                                 sourceLabel: sourceLabel.isEmpty ? monitor.title : sourceLabel,
                                                 model: model.isEmpty ? nil : model,
                                                 units: ValidationUnitSettings(speed: speed, distance: distance),
                                                 distanceBasis: basis,
                                                 compensation: compensation,
                                                 captureMethod: capture)
        starting = true
        errorMessage = nil
        _ = environment.startValidationSessionAsync(settings: settings) { result in
            starting = false
            switch result {
            case .success(let session):
                onStarted?(session.id)
                dismiss()
            case .failure(let error):
                if case ValidationStoreError.sessionActive = error {
                    onActiveSessionBlocked?()
                    dismiss()
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

struct ValidationSessionReviewView: View {
    @ObservedObject var environment: AppEnvironment
    let sessionID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var showEditor = false
    @State private var exportFile: DiagnosticsShareFile?
    @State private var lastExportURL: URL?
    @State private var exportError: String?
    @State private var exporting = false
    @State private var didRequestSession = false
    var body: some View {
        Group {
            if let session = environment.validationSessionForReview(sessionID) {
                let canMutate = environment.canMutateValidationSession(session.id)
                List {
                    Section { LabeledContent("Source", value: session.settings.sourceLabel); LabeledContent("Basis", value: session.settings.distanceBasis.title); LabeledContent("Progress", value: "\(session.attempts.filter { $0.status == .saved }.count)/\(session.attempts.count) saved") }
                    Section("Attempts") {
                        ForEach(session.attempts) { attempt in
                            if canMutate {
                                NavigationLink { ValidationAttemptEditor(environment: environment, attemptID: attempt.id) } label: {
                                    attemptRow(attempt)
                                }
                            } else {
                                attemptRow(attempt)
                            }
                        }
                        if canMutate {
                            Button { _ = environment.addValidationAttempt() } label: { Label("Add missed shot", systemImage: "plus") }
                        }
                    }
                    Section {
                        if canMutate {
                            if session.status == .active { Button("Pause prompts") { environment.pauseValidationSession() } }
                            else if session.status == .paused { Button("Resume prompts") { environment.resumeActiveValidationSession() } }
                            if session.status != .ended { Button("End session", role: .destructive) { environment.endValidationSession() } }
                        }
                        Button("Delete session", role: .destructive) { environment.deleteValidationSession(session.id) { result in if case .success = result { dismiss() } } }
                    }
                    Section("Export") {
                        if exporting { ProgressView("Building package…").controlSize(.small) }
                        if let lastExportURL { Text("Last package: \(lastExportURL.lastPathComponent)").font(.caption2).foregroundStyle(.secondary).textSelection(.enabled) }
                        if let exportError { Text(exportError).font(.footnote).foregroundStyle(.red) }
                        Text("Exports include raw identity, photos, diagnostics, comparison.csv and a valid comparison.xlsx. Missing or offloaded files stay visible in the manifest and photo index.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle(session.settings.sourceLabel)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 12) {
                            if exporting {
                                ProgressView()
                                    .controlSize(.small)
                                    .accessibilityLabel("Building validation package")
                            } else {
                                Button { prepareExport(session.id) } label: { Label("Export", systemImage: "square.and.arrow.up") }
                                    .accessibilityHint("Builds and shares this validation session package")
                            }
                            if let lastExportURL {
                                Button { shareExport(lastExportURL) } label: { Label("Share Last Package", systemImage: "square.and.arrow.up.on.square") }
                                    .accessibilityHint("Shares the most recently generated validation package")
                            }
                            if let exportError {
                                Label("Export failed", systemImage: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.red)
                                    .accessibilityLabel(exportError)
                            }
                        }
                    }
                }
                .sheet(item: $exportFile) { DiagnosticsActivityView(fileURL: $0.fileURL) }
            } else if environment.validationReviewLoadingID == sessionID {
                ProgressView("Loading validation session…")
            } else {
                ContentUnavailableView {
                    Label("Session not loaded", systemImage: "archivebox")
                } description: {
                    if let error = environment.validationStorageError { Text(error) }
                    else { Text("The saved session could not be opened.") }
                } actions: {
                    Button("Retry loading session") { loadSession(force: true) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .onAppear {
            loadSession()
        }
    }

    private func loadSession(force: Bool = false) {
        if force { didRequestSession = false }
        guard !didRequestSession else { return }
        didRequestSession = true
        environment.resumeValidationSession(sessionID)
    }

    private func prepareExport(_ id: UUID) {
        exporting = true; exportError = nil
        environment.exportValidationPackageAsync(sessionID: id) { result in
            exporting = false
            switch result {
            case .success(let url):
                lastExportURL = url
                exportFile = DiagnosticsShareFile(fileURL: url)
            case .failure(let error):
                exportFile = nil
                exportError = error.localizedDescription
            }
        }
    }

    private func shareExport(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            exportError = "The previous package is no longer available. Export it again to create a fresh share file."
            lastExportURL = nil
            return
        }
        exportError = nil
        exportFile = DiagnosticsShareFile(fileURL: url)
    }

    @ViewBuilder private func attemptRow(_ attempt: ValidationAttempt) -> some View {
        HStack { VStack(alignment: .leading) { Text(attempt.clubName ?? "Unassigned attempt"); Text(attempt.status.title).font(.caption).foregroundStyle(.secondary) }; Spacer(); if attempt.photos.count > 0 { Label("\(attempt.photos.count)", systemImage: "photo") } }
    }
}

enum ValidationCameraPresentation {
    case portrait
    case landscape
}

enum ValidationCameraResult {
    case photo(Data)
    case cancelled
    case importFallback
    case unavailable(String)
}

struct ValidationAttemptPrompt: View {
    @ObservedObject var environment: AppEnvironment
    let attemptID: UUID
    var cameraPresentation: ValidationCameraPresentation = .portrait
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ValidationAttemptEditor(environment: environment, attemptID: attemptID, isPrompt: true,
                                    cameraPresentation: cameraPresentation)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Add Later") {
                            guard !environment.validationPromptSavingIDs.contains(attemptID) else { return }
                            environment.dismissValidationPrompt(attemptID); dismiss()
                        }
                            .disabled(environment.validationPromptSavingIDs.contains(attemptID))
                    }
                }
        }
        .interactiveDismissDisabled(environment.validationPromptSavingIDs.contains(attemptID))
        .presentationDetents([.medium, .large])
    }
}

struct ValidationAttemptEditor: View {
    @ObservedObject var environment: AppEnvironment
    let attemptID: UUID
    var isPrompt = false
    var cameraPresentation: ValidationCameraPresentation = .portrait
    @Environment(\.dismiss) private var dismiss
    @State private var ballSpeed = ""; @State private var carry = ""; @State private var total = ""; @State private var clubSpeed = ""; @State private var vertical = ""; @State private var spin = ""; @State private var showCamera = false; @State private var pickerItem: PhotosPickerItem?; @State private var photoSessionID: UUID?; @State private var photoOperationToken: UUID?; @State private var cameraOperationID: UUID?; @State private var photoImportTask: Task<Void, Never>?; @State private var photoImporting = false; @State private var cameraResultReturned = false; @State private var message: String?; @State private var relinkShotID: UUID?; @State private var saving = false
    @FocusState private var focusedField: EditorField?
    private enum EditorField: Hashable { case ballSpeed, carry, total, clubSpeed, vertical, spin }
    var attempt: ValidationAttempt? { environment.activeValidationSession?.attempts.first(where: { $0.id == attemptID }) }
    var body: some View {
        Form {
            if let attempt {
                Section("Attempt") {
                    LabeledContent("Status", value: attempt.status.title)
                    LabeledContent("Shot", value: attempt.shotID == nil ? "Reference only" : "OPSLaunch shot linked")
                    if !attempt.photos.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(attempt.photos) { photo in
                                    ValidationPhotoThumbnail(environment: environment,
                                                              sessionID: environment.activeValidationSession?.id ?? UUID(),
                                                              attemptID: attempt.id, photo: photo)
                                }
                            }
                        }
                        Text("\(attempt.photos.count) photo(s) attached")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let attempt {
                Section("Explicit shot link") {
                    if attempt.shotID == nil {
                        if environment.shots.isEmpty { Text("No saved OPSLaunch shots are available to link.").foregroundStyle(.secondary) }
                        else {
                            Picker("Choose shot", selection: $relinkShotID) {
                                Text("Select a shot").tag(nil as UUID?)
                                ForEach(environment.shots) { shot in
                                    Text("\(shot.deviceSequence) · \(shot.capturedAt.formatted(date: .abbreviated, time: .shortened))").tag(shot.id as UUID?)
                                }
                            }
                            Button("Relink selected shot") { if let relinkShotID, environment.relinkValidationAttempt(attempt.id, toShotID: relinkShotID) { message = "Shot linked explicitly." } }
                                .disabled(relinkShotID == nil)
                        }
                    } else {
                        Button("Unlink shot for correction", role: .destructive) { if environment.unlinkValidationAttempt(attempt.id) { message = "Shot unlinked; references and photos were preserved." } }
                    }
                    Text("Linking is explicit and never steals a shot from another attempt.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Quick values") { valueField("Ball speed", text: $ballSpeed, field: .ballSpeed); valueField("Carry", text: $carry, field: .carry); valueField("Total (optional)", text: $total, field: .total); DisclosureGroup("More values") { valueField("Club speed", text: $clubSpeed, field: .clubSpeed); valueField("Vertical launch", text: $vertical, field: .vertical); valueField("Spin", text: $spin, field: .spin) } }
            Section("Photo") { Button {
                guard !photoImporting else { return }
                let authorization = AVCaptureDevice.authorizationStatus(for: .video)
                guard authorization == .authorized || authorization == .notDetermined else { message = authorization == .restricted ? "Camera access is restricted. Import a photo instead." : "Camera access is denied. Enable it in Settings, or import a photo instead."; return }
                guard let sessionID = environment.beginValidationPhotoOperation(attemptID: attemptID) else { message = "Start a validation session before capturing a photo."; return }
                let token = UUID()
                photoSessionID = sessionID; photoOperationToken = token; cameraOperationID = token; photoImporting = true
                cameraResultReturned = false
                showCamera = true
            } label: { Label("Take photo", systemImage: "camera") }
                .disabled(photoImporting)
            PhotosPicker(selection: $pickerItem, matching: .images, preferredItemEncoding: .current) {
                Label("Import photo", systemImage: "photo.on.rectangle")
            }
            .disabled(photoImporting)
            if photoImporting {
                Label("Importing the original photo…", systemImage: "icloud.and.arrow.down")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
                Button("Cancel import") {
                    photoImportTask?.cancel()
                    if let token = photoOperationToken {
                        finishPhotoImport(token: token, message: "Photo import cancelled. The draft is unchanged.")
                    }
                }
                .disabled(photoOperationToken == nil)
            } else {
                Text("Cancel leaves this draft intact. Photos stay at the available original resolution.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            }
            Section {
                Button("Save reference") { save(status: .saved) }
                    .disabled(saving || photoImporting || environment.validationPromptSavingIDs.contains(attemptID))
                Button("Skip", role: .destructive) { skip() }
                    .disabled(saving || photoImporting || environment.validationPromptSavingIDs.contains(attemptID))
                if saving { ProgressView().controlSize(.small) }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(isPrompt ? "Pending Reference #\(attempt?.ordinal ?? 0)" : "Validation Attempt")
        .navigationBarBackButtonHidden(saving || photoImporting || environment.validationPromptSavingIDs.contains(attemptID))
        .scrollDismissesKeyboard(.interactively)
        .background(ValidationKeyboardDismissalView())
        .onAppear { load() }
        .onDisappear {
            // Presenting the nested camera sheet can temporarily make this
            // editor disappear during compact adaptation. The camera owns
            // cancellation while it is visible; only cancel an operation
            // when the editor itself is actually leaving.
            guard !showCamera else { return }
            guard photoImporting, let token = photoOperationToken else { return }
            photoImportTask?.cancel()
            finishPhotoImport(token: token, message: "Photo capture cancelled. The draft is unchanged.")
        }
        .onChange(of: pickerItem) { _, item in
            guard let item, !photoImporting else { return }
            let token = UUID()
            photoOperationToken = token
            photoImporting = true
            guard let sessionID = environment.beginValidationPhotoOperation(attemptID: attemptID) else {
                finishPhotoImport(token: token, message: "Photo capture is unavailable while this session is paused.")
                return
            }
            photoSessionID = sessionID
            photoImportTask = Task {
                do {
                    let type = item.supportedContentTypes.first ?? .jpeg
                    let data = try await Self.loadOriginalPhotoData(from: item)
                    guard !Task.isCancelled else {
                        finishPhotoImport(token: token, message: "Photo import cancelled. The draft is unchanged.")
                        return
                    }
                    let mime = type.preferredMIMEType ?? "image/jpeg"
                    let ext = type.preferredFilenameExtension ?? (mime == "image/png" ? "png" : "jpg")
                    environment.importValidationPhotoAsync(data, filename: "imported.\(ext)", mimeType: mime, sessionID: sessionID, attemptID: attemptID) { result in
                        guard photoOperationToken == token else { return }
                        switch result {
                        case .success: finishPhotoImport(token: token, message: nil)
                        case .failure(let error): finishPhotoImport(token: token, message: "The selected photo could not be saved: \(error.localizedDescription)")
                        }
                    }
                } catch is CancellationError {
                    guard photoOperationToken == token else { return }
                    finishPhotoImport(token: token, message: "Photo import cancelled. The draft is unchanged.")
                } catch {
                    guard photoOperationToken == token else { return }
                    finishPhotoImport(token: token, message: "The selected photo could not be imported. Check iCloud access and try again.")
                }
            }
        }
        .sheet(isPresented: $showCamera, onDismiss: {
            if cameraResultReturned { return }
            guard let token = photoOperationToken else { return }
            finishPhotoImport(token: token, message: "Camera dismissed before a photo was returned. The draft is unchanged.")
        }) {
            ValidationCameraPicker(presentation: cameraPresentation, operationID: cameraOperationID ?? UUID()) { returnedOperationID, result in
                guard let token = photoOperationToken, returnedOperationID == token else { return }
                switch result {
                case .photo(let imageData):
                    guard let sessionID = photoSessionID else {
                        finishPhotoImport(token: token, message: "Photo capture is no longer attached to this attempt.")
                        return
                    }
                    environment.importValidationPhotoAsync(imageData, filename: "camera.jpg", mimeType: "image/jpeg", sessionID: sessionID, attemptID: attemptID) { result in
                        guard photoOperationToken == token else { return }
                        switch result {
                        case .success: finishPhotoImport(token: token, message: nil)
                        case .failure(let error): finishPhotoImport(token: token, message: "The camera photo could not be saved: \(error.localizedDescription)")
                        }
                    }
                case .cancelled:
                    finishPhotoImport(token: token, message: "Camera cancelled. The draft is unchanged.")
                case .importFallback:
                    finishPhotoImport(token: token, message: "Camera closed. Choose Import photo to attach an existing image.")
                case .unavailable(let unavailableMessage):
                    finishPhotoImport(token: token, message: unavailableMessage)
                }
                cameraResultReturned = true
                showCamera = false
            }
        }
    }
    private func finishPhotoImport(token: UUID, message: String?) {
        guard photoOperationToken == token else { return }
        photoImporting = false
        photoSessionID = nil
        photoOperationToken = nil
        photoImportTask = nil
        pickerItem = nil
        self.message = message
    }

    private static func loadOriginalPhotoData(from item: PhotosPickerItem) async throws -> Data {
        // `.current` asks the Photos provider for the best available original
        // and will fetch an offloaded iCloud item when the provider permits it.
        // Keep this path scoped to PhotosPicker so no broad PhotoKit library
        // authorization is required by the validation workflow.
        guard let data = try await item.loadTransferable(type: Data.self) else {
            throw NSError(domain: "OPSLaunch.PhotoImport", code: 2, userInfo: [NSLocalizedDescriptionKey: "The selected photo is unavailable."])
        }
        return data
    }
    private func valueField(_ label: String, text: Binding<String>, field: EditorField) -> some View { HStack { Text(label); Spacer(); TextField("—", text: text).keyboardType(.decimalPad).focused($focusedField, equals: field).multilineTextAlignment(.trailing).frame(width: 100) } }
    private func load() { guard let values = attempt?.referenceValues else { return }; for value in values { switch value.metric { case .ballSpeed: ballSpeed = String(value.value); case .carry: carry = String(value.value); case .total: total = String(value.value); case .clubSpeed: clubSpeed = String(value.value); case .verticalLaunch: vertical = String(value.value); case .spin: spin = String(value.value); default: break } } }
    private func save(status: ValidationAttemptStatus) {
        guard var value = attempt, let settings = environment.activeValidationSession?.settings else { return }
        do {
            var values: [ValidationMetricValue] = []
            let fields: [(String, String, ValidationMetric)] = [
                (ballSpeed, settings.units.speed.rawValue, .ballSpeed),
                (carry, settings.units.distance.rawValue, .carry),
                (total, settings.units.distance.rawValue, .total),
                (clubSpeed, settings.units.speed.rawValue, .clubSpeed),
                (vertical, "°", .verticalLaunch), (spin, "rpm", .spin)
            ]
            for (text, unit, metric) in fields where !text.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let number = Double(text) else { throw ValidationModelError.invalidValue(metric.rawValue) }
                values.append(try ValidationMetricValue(metric: metric, value: number, unit: unit))
            }
            value.referenceValues = values; value.status = status
            saving = true
            environment.saveValidationAttemptAsync(value) { result in
                saving = false
                switch result {
                case .success:
                    message = nil
                    if isPrompt { dismiss() }
                case .failure(let error): message = error.localizedDescription
                }
            }
        } catch { message = error.localizedDescription }
    }

    private func skip() {
        saving = true
        environment.skipValidationAttemptAsync(attemptID) { result in
            saving = false
            switch result {
            case .success:
                message = nil
                if isPrompt { dismiss() }
            case .failure(let error): message = error.localizedDescription
            }
        }
    }
}

struct ValidationCameraPicker: UIViewControllerRepresentable {
    let presentation: ValidationCameraPresentation
    let operationID: UUID
    let completion: (UUID, ValidationCameraResult) -> Void

    init(presentation: ValidationCameraPresentation = .portrait,
         operationID: UUID,
         completion: @escaping (UUID, ValidationCameraResult) -> Void) {
        self.presentation = presentation
        self.operationID = operationID
        self.completion = completion
    }

    func makeUIViewController(context: Context) -> UIViewController {
        ValidationCameraViewController(presentation: presentation,
                                        operationID: operationID,
                                        completion: completion)
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
private struct ValidationPhotoThumbnail: View {
    @ObservedObject var environment: AppEnvironment
    let sessionID: UUID
    let attemptID: UUID
    let photo: ValidationPhoto
    @State private var data: Data?

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.12))
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 88, height: 88)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .task(id: photo.id) {
            data = await environment.validationPhotoThumbnailData(
                sessionID: sessionID, attemptID: attemptID, photoID: photo.id)
        }
    }
}

/// Installs one window-level tap recognizer.  Controls and text views are
/// excluded so a tap on a field/button keeps its normal focus/action behavior.
private struct ValidationKeyboardDismissalView: UIViewRepresentable {
    func makeUIView(context: Context) -> ValidationKeyboardDismissalController { ValidationKeyboardDismissalController() }
    func updateUIView(_ uiView: ValidationKeyboardDismissalController, context: Context) {}
}

private final class ValidationKeyboardDismissalController: UIView, UIGestureRecognizerDelegate {
    private lazy var recognizer: UITapGestureRecognizer = {
        let value = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        value.cancelsTouchesInView = false
        value.delegate = self
        return value
    }()

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let window { window.addGestureRecognizer(recognizer) }
        else { recognizer.view?.removeGestureRecognizer(recognizer) }
    }

    @objc private func dismissKeyboard() { window?.endEditing(true) }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view {
            if current is UIControl || current is UITextView { return false }
            view = current.superview
        }
        return true
    }
}
