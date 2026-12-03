// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchCore
#if DEBUG && targetEnvironment(simulator)
import Foundation
#endif

#if DEBUG && targetEnvironment(simulator)
private let native29TabSelectionWitnessEnabled =
    ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_TAB_SELECTION_WITNESS"] == "1"

/// A deliberately narrow, opt-in journal for the pre-range TabView selection
/// route. It records only bounded scalar state and never participates in the
/// binding's selection decision.
@MainActor
private final class Native29TabSelectionWitnessStore {
    static let shared = Native29TabSelectionWitnessStore()

    private let maxRecords = 16
    private let maxRecordBytes = 1024
    private let maxFileBytes = 8192
    private let fileName = "native29-navigation-witness.jsonl"
    private var initialized = false
    private var recordCount = 0
    private var bytesWritten = 0
    private var fileURL: URL?

    private init() {}

    func record(rootID: UUID,
                phase: String,
                old: Int? = nil,
                requested: Int? = nil,
                actual: Int? = nil) {
        guard native29TabSelectionWitnessEnabled else { return }
        initializeIfNeeded()
        guard let fileURL,
              recordCount < maxRecords else { return }

        var object: [String: Any] = [
            "phase": phase,
            "timestamp": Date().timeIntervalSince1970,
            "rootID": rootID.uuidString
        ]
        if let old { object["old"] = old }
        if let requested { object["requested"] = requested }
        if let actual { object["actual"] = actual }

        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object,
                                                      options: [.sortedKeys, .withoutEscapingSlashes]),
              let newline = "\n".data(using: .utf8),
              data.count + newline.count <= maxRecordBytes,
              bytesWritten + data.count + newline.count <= maxFileBytes else { return }

        var line = Data()
        line.append(data)
        line.append(newline)
        do {
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            let endOffset = try handle.seekToEnd()
            guard endOffset <= UInt64(maxFileBytes),
                  UInt64(line.count) <= UInt64(maxFileBytes) - endOffset else { return }
            try handle.write(contentsOf: line)
            bytesWritten = Int(endOffset) + line.count
            recordCount += 1
        } catch {
            // Observability must never change TabView selection behavior.
        }
    }

    private func initializeIfNeeded() {
        guard !initialized else { return }
        initialized = true
        guard let caches = FileManager.default.urls(for: .cachesDirectory,
                                                    in: .userDomainMask).first else { return }
        let url = caches.appendingPathComponent(fileName, isDirectory: false)
        do {
            try Data().write(to: url, options: .atomic)
            fileURL = url
        } catch {
            fileURL = nil
        }
    }
}
#endif

struct ContentView: View {
    private enum SensorPickerDismissalReason: Equatable {
        case user
        case selection
        case model
    }

    @StateObject private var model = BLEViewModel()
    @ObservedObject var environment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = 0
    @State private var validationPromptID: UUID?
    @State private var validationPromptDismissalPending = false
    @State private var sensorPickerDismissalPending = false
    @State private var sensorPickerDismissalReason: SensorPickerDismissalReason?
    @State private var showingSensorPicker = false
    @State private var showingSensorNameEditor = false
    @State private var sensorNameDraft = ""
    @State private var sensorNameIsFirstUse = false
    @State private var sensorNameEditorIdentity: SensorNameEditorIdentity?
    @State private var sensorNameEditorDismissalPending = false
    #if DEBUG
    @State private var demoReplayStarted = false
    @State private var demoConnectingStarted = false
    #endif

    var body: some View {
        TabView(selection: selectedTabBinding) {
            LaunchView(model: model, environment: environment) { selectedTab = 2 }
                .tabItem { Label("Launch", systemImage: "figure.golf") }.tag(0)
            ShotsView(model: model, environment: environment)
                .tabItem { Label("Shots", systemImage: "list.bullet.rectangle") }.tag(1)
            DeviceView(model: model, environment: environment, isSelected: selectedTab == 2)
                .tabItem { Label("Device", systemImage: "antenna.radiowaves.left.and.right") }.tag(2)
            SettingsView(model: model, environment: environment) { selectedTab = 2 }
                .tabItem { Label("Settings", systemImage: "gearshape") }.tag(3)
        }
        .tint(OPSTheme.accent)
        .onAppear {
            model.onControllerState = { state in
                environment.apply(model.presentationState(for: state))
            }
            model.onAcceptedShotIdentity = { card, connectionID, simulationScenarioID in
                environment.ingest(card, deviceID: model.deviceIdentifier,
                                    transport: model.mockMode ? .simulated : .live,
                                    firmwareVersion: model.firmwareVersion,
                                    protocolVersion: model.protocolVersion,
                                    processorProvenance: model.processorProvenance,
                                    connectionID: connectionID,
                                    simulationScenarioID: model.mockMode ? simulationScenarioID : nil)
                environment.associateExperimentalShot(card, deviceID: model.deviceIdentifier,
                                                       connectionID: connectionID,
                                                       transport: model.mockMode ? .simulated : .live)
            }
            model.onRawCaptureSaved = { identity, data in
                environment.ingestExperimentalRawCapture(identity: identity, data: data)
            }
            model.onRawCaptureReadyForValidation = { identity, data in
                DispatchQueue.main.async {
                    environment.archiveValidationRawCapture(identity: identity, data: data, complete: true)
                }
            }
            model.onRawCaptureIncompleteForValidation = { identity, reason, receivedBytes in
                DispatchQueue.main.async {
                    environment.archiveValidationRawCapture(identity: identity, data: nil, complete: false,
                                                            reason: "\(reason) (\(receivedBytes) bytes)", receivedBytes: receivedBytes)
                }
            }
            model.onRawCaptureCleared = {
                environment.clearExperimentalRawDiagnostics()
            }
            model.experimentalIQAnalysisProvider = {
                environment.experimentalIQDiagnostics()
            }
            evaluateSensorNamePrompt()
            environment.apply(model.presentationState(for: model.controllerState))
            environment.haptics.setActive(scenePhase == .active)
            #if DEBUG
            if CommandLine.arguments.contains("--opslaunch-demo-shot"), !demoReplayStarted {
                demoReplayStarted = true
                model.setMockMode(true)
                for index in 0..<4 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 + Double(index) * 0.20) {
                        model.replayNextEvent()
                    }
                }
            }
            if CommandLine.arguments.contains("--opslaunch-demo-connecting"), !demoConnectingStarted {
                demoConnectingStarted = true
                model.setMockMode(true)
                model.selectSimulationScenario(.connecting)
                // The existing simulated ready event is mapped to the app's
                // Connecting presentation. It leaves selection safe and has
                // no pending shot, which makes it suitable for Menu QA.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    model.replayNextEvent()
                }
            }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            environment.haptics.setActive(phase == .active)
            if phase == .active {
                presentDeferredValidationPrompt()
                presentSensorPickerIfEligible()
                evaluateSensorNamePrompt()
            }
        }
        .onChange(of: model.sensorPickerPresented) { _, presented in
            if presented {
                presentSensorPickerIfEligible()
            } else {
                dismissSensorPickerForModelChange()
            }
        }
        .onChange(of: model.connected) { _, _ in
            closeStaleNameEditorIfNeeded()
            evaluateSensorNamePrompt()
        }
        .onChange(of: model.namingSupported) { _, _ in
            closeStaleNameEditorIfNeeded()
            evaluateSensorNamePrompt()
        }
        .onChange(of: model.hasCustomDeviceName) { _, _ in
            closeStaleNameEditorIfNeeded()
            evaluateSensorNamePrompt()
        }
        .onChange(of: model.controllerState) { _, _ in
            closeStaleNameEditorIfNeeded()
            evaluateSensorNamePrompt()
        }
        .onChange(of: model.nameEditorIdentity) { _, _ in
            closeStaleNameEditorIfNeeded()
        }
        .onChange(of: model.nameEditorRequested) { _, requested in
            guard requested else { return }
            evaluateSensorNamePrompt()
        }
        .onChange(of: model.nameSaveStatus) { _, status in
            guard status == "Name saved on sensor" else { return }
            completeSensorNameSave()
        }
        .onChange(of: environment.validationPromptQueue) { _, queue in
            guard !queue.isEmpty else {
                clearPresentedValidationPrompt()
                return
            }
            presentDeferredValidationPrompt()
        }
        .onChange(of: environment.developerMode) { _, enabled in
            if !enabled {
                clearPresentedValidationPrompt()
            } else { presentDeferredValidationPrompt() }
        }
        .onChange(of: environment.activeValidationSession) { _, _ in
            presentDeferredValidationPrompt()
        }
        .onChange(of: environment.rangePresentationActive) { _, active in
            guard !active else { return }
            // RangePresenterViewController publishes this edge only after
            // UIKit has restored portrait. Retry the queued linked prompt at
            // that safe boundary instead of depending on the next timer tick.
            DispatchQueue.main.async {
                presentDeferredValidationPrompt()
                presentSensorPickerIfEligible()
                evaluateSensorNamePrompt()
            }
        }
        .sheet(isPresented: Binding(get: { validationPromptID != nil }, set: {
            if !$0 {
                if let id = validationPromptID,
                   !environment.validationPromptSavingIDs.contains(id) {
                    environment.dismissValidationPrompt(id)
                    clearPresentedValidationPrompt()
                }
            }
        }), onDismiss: {
            // SwiftUI may keep the old sheet content alive during its
            // dismissal animation. Only advance to the next queued source
            // after the old presentation is fully gone, so a new queue ID
            // cannot reopen or replace the same sheet mid-transition.
            validationPromptDismissalPending = false
            DispatchQueue.main.async {
                presentDeferredValidationPrompt()
                presentSensorPickerIfEligible()
                evaluateSensorNamePrompt()
            }
        }) {
            if let id = validationPromptID { ValidationAttemptPrompt(environment: environment, attemptID: id) }
        }
        // Discovery keeps the picker request latched in the model.  Gate its
        // presentation at the root so a queued picker cannot race a dismissing
        // validation/name sheet or the full-screen range presentation.
        .sheet(isPresented: sensorPickerPresentationBinding,
               onDismiss: handleSensorPickerDismissed) {
            SensorSelectionView(candidates: model.sensorCandidates,
                                message: model.sensorPickerMessage,
                                developerMode: environment.developerMode,
                                onSelect: { id in
                                    guard model.chooseSensor(id: id) else { return }
                                    dismissSensorPicker(reason: .selection, cancelModel: false)
                                },
                                onCancel: {
                                    dismissSensorPicker(reason: .user, cancelModel: true)
                                })
        }
        .sheet(isPresented: sensorNameEditorPresentationBinding,
               onDismiss: handleSensorNameEditorDismissed) {
            SensorNameEditorView(
                draft: $sensorNameDraft,
                firstUse: sensorNameIsFirstUse,
                status: sensorNameEditorStatus,
                saving: sensorNameEditorSaving,
                canSave: sensorNameEditorCanSave,
                onSave: submitSensorNameEditor,
                onSkip: { dismissSensorNameEditor(markFirstUseSkipped: true) },
                onCancel: { dismissSensorNameEditor(markFirstUseSkipped: false) })
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { date in
            environment.checkPendingTimeout(at: date)
            environment.retainDiagnostics(model.logs)
            presentDeferredValidationPrompt()
            presentSensorPickerIfEligible()
            evaluateSensorNamePrompt()
        }
    }

    private var selectedTabBinding: Binding<Int> {
        return $selectedTab
    }

    private var sensorNameEditorPresentationBinding: Binding<Bool> {
        Binding(get: { showingSensorNameEditor },
                set: setSensorNameEditorPresented)
    }

    private var sensorPickerPresentationBinding: Binding<Bool> {
        Binding(get: { showingSensorPicker }, set: setSensorPickerPresented)
    }

    private func setSensorPickerPresented(_ presented: Bool) {
        guard !presented else {
            showingSensorPicker = true
            return
        }
        guard sensorPickerDismissalReason == nil else {
            showingSensorPicker = false
            return
        }
        dismissSensorPicker(reason: .user, cancelModel: true)
    }

    private func handleSensorPickerDismissed() {
        sensorPickerDismissalPending = false
        sensorPickerDismissalReason = nil
        DispatchQueue.main.async {
            presentDeferredValidationPrompt()
            presentSensorPickerIfEligible()
            evaluateSensorNamePrompt()
        }
    }

    private var sensorNameEditorStatus: String? {
        model.nameSaveStatus ?? model.renameSensorAvailabilityMessage
    }

    private var sensorNameEditorSaving: Bool {
        model.nameSaveStatus == "Saving name…" ||
            model.nameSaveStatus == "Confirming name on sensor…" ||
            model.nameSaveStatus == "Enabling command replies…"
    }

    private var sensorNameEditorCanSave: Bool {
        model.canRenameSensor && model.nameEditorIdentity == sensorNameEditorIdentity
    }

    private func setSensorNameEditorPresented(_ presented: Bool) {
        guard !presented else {
            showingSensorNameEditor = true
            return
        }
        guard !sensorNameEditorDismissalPending else {
            showingSensorNameEditor = false
            return
        }
        sensorNameEditorDismissalPending = true
        if let identity = sensorNameEditorIdentity,
           model.nameEditorIdentity == identity,
           sensorNameIsFirstUse {
            markFirstUseCompleted(for: identity)
        }
        showingSensorNameEditor = false
        model.dismissNameEditor(if: sensorNameEditorIdentity)
    }

    private func handleSensorNameEditorDismissed() {
        sensorNameEditorDismissalPending = false
        sensorNameEditorIdentity = nil
        sensorNameIsFirstUse = false
        DispatchQueue.main.async {
            presentDeferredValidationPrompt()
            presentSensorPickerIfEligible()
        }
    }

    private func submitSensorNameEditor() {
        guard let captured = sensorNameEditorIdentity,
              model.nameEditorIdentity == captured else {
            closeStaleNameEditorIfNeeded()
            return
        }
        model.saveDeviceName(sensorNameDraft)
    }

    private func presentDeferredValidationPrompt() {
        guard scenePhase == .active, environment.developerMode, !environment.rangePresentationActive,
              !model.rawHolding, !showingSensorNameEditor,
              !showingSensorPicker,
              !sensorNameEditorDismissalPending,
              !sensorPickerDismissalPending, !model.sensorPickerPresented,
              !validationPromptDismissalPending, validationPromptID == nil,
              let id = environment.validationPromptQueue.first,
              environment.nextValidationPrompt != nil else { return }
        validationPromptID = id
    }

    private func presentSensorPickerIfEligible() {
        guard model.sensorPickerPresented, sensorPresentationEligible else { return }
        showingSensorPicker = true
    }

    private func evaluateSensorNamePrompt() {
        guard scenePhase == .active, !showingSensorNameEditor,
              !sensorNameEditorDismissalPending,
              validationPromptID == nil, !environment.rangePresentationActive,
              !validationPromptDismissalPending, !sensorPickerDismissalPending,
              !showingSensorPicker, !model.sensorPickerPresented,
              model.canRenameSensor,
              let identity = model.nameEditorIdentity else { return }
        if model.nameEditorRequested {
            sensorNameIsFirstUse = false
            sensorNameDraft = model.deviceName ?? ""
            sensorNameEditorIdentity = identity
            sensorNameEditorDismissalPending = false
            showingSensorNameEditor = true
            model.consumeNameEditorRequest()
            return
        }
        guard model.hasCustomDeviceName == false,
              !UserDefaults.standard.bool(forKey: "OPSLaunch.skippedName.\(identity.stableID)") else { return }
        sensorNameDraft = ""
        sensorNameIsFirstUse = true
        sensorNameEditorIdentity = identity
        sensorNameEditorDismissalPending = false
        showingSensorNameEditor = true
    }

    private var sensorPresentationEligible: Bool {
        scenePhase == .active && !environment.rangePresentationActive &&
            validationPromptID == nil && !validationPromptDismissalPending &&
            !showingSensorNameEditor && !sensorNameEditorDismissalPending &&
            !sensorPickerDismissalPending
    }

    private func dismissSensorPicker(reason: SensorPickerDismissalReason,
                                     cancelModel: Bool) {
        sensorPickerDismissalPending = true
        sensorPickerDismissalReason = reason
        showingSensorPicker = false
        if cancelModel { model.cancelSensorSelection() }
    }

    private func dismissSensorPickerForModelChange() {
        guard showingSensorPicker else { return }
        sensorPickerDismissalPending = true
        if sensorPickerDismissalReason == nil {
            sensorPickerDismissalReason = .model
        }
        showingSensorPicker = false
    }

    private func markFirstUseCompleted(for identity: SensorNameEditorIdentity) {
        UserDefaults.standard.set(true, forKey: "OPSLaunch.skippedName.\(identity.stableID)")
    }

    private func dismissSensorNameEditor(markFirstUseSkipped: Bool) {
        guard let captured = sensorNameEditorIdentity,
              model.nameEditorIdentity == captured else {
            closeStaleNameEditorIfNeeded()
            return
        }
        sensorNameEditorDismissalPending = true
        if markFirstUseSkipped, sensorNameIsFirstUse {
            markFirstUseCompleted(for: captured)
        }
        showingSensorNameEditor = false
        model.dismissNameEditor(if: captured)
    }

    private func completeSensorNameSave() {
        guard sensorNameEditorDismissalPending == false,
              let captured = sensorNameEditorIdentity,
              model.nameEditorIdentity == captured else {
            closeStaleNameEditorIfNeeded()
            return
        }
        if sensorNameIsFirstUse {
            markFirstUseCompleted(for: captured)
        }
        sensorNameEditorDismissalPending = true
        showingSensorNameEditor = false
        model.dismissNameEditor(if: captured)
    }

    private func closeStaleNameEditorIfNeeded() {
        guard showingSensorNameEditor,
              let captured = sensorNameEditorIdentity,
              model.nameEditorIdentity != captured else { return }
        sensorNameEditorDismissalPending = true
        showingSensorNameEditor = false
        // The identity fence prevents this old dismissal from consuming a new
        // rename request belonging to a replacement sensor.
        model.dismissNameEditor(if: captured)
    }

    /// Sets the transition guard before clearing the sheet identity. SwiftUI
    /// can invoke queue/developer-mode observers before it invokes onDismiss;
    /// keeping the guard across that animation prevents the next queued ID
    /// from being presented over a still-dismissing sheet.
    private func clearPresentedValidationPrompt() {
        guard validationPromptID != nil else { return }
        guard let id = validationPromptID,
              !environment.validationPromptSavingIDs.contains(id) else { return }
        validationPromptDismissalPending = true
        validationPromptID = nil
    }
}

private struct SensorNameEditorView: View {
    @Binding var draft: String
    let firstUse: Bool
    let status: String?
    let saving: Bool
    let canSave: Bool
    let onSave: () -> Void
    let onSkip: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Sensor name", text: $draft)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                } footer: {
                    Text(firstUse
                         ? "This name is stored on the sensor and follows it to other phones."
                         : "Names are stored on the sensor and follow it to other phones.")
                }
                if let status {
                    Section { Text(status).foregroundStyle(.secondary) }
                }
                Section {
                    Button(saving ? "Saving…" : "Save", action: onSave)
                        .disabled(saving || !canSave)
                    if firstUse {
                        Button("Skip", role: .cancel, action: onSkip)
                    } else {
                        Button("Cancel", role: .cancel, action: onCancel)
                    }
                }
            }
            .navigationTitle(firstUse ? "Name this sensor" : "Rename sensor")
            .toolbar {
                if !firstUse {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                }
            }
        }
    }
}

private struct SensorSelectionView: View {
    let candidates: [BLEDiscoveryCandidate]
    let message: String?
    let developerMode: Bool
    let onSelect: (String) -> Void
    let onCancel: () -> Void

    private var duplicateDisplayNames: Set<String> {
        let grouped = Dictionary(grouping: candidates) { candidate in
            candidate.advertisedName.isEmpty ? "OPSLaunch sensor" : candidate.advertisedName
        }
        return Set(grouped.compactMap { key, values in
            values.count > 1 ? key : nil
        })
    }

    var body: some View {
        NavigationStack {
            List {
                if let message {
                    Text(message)
                        .foregroundStyle(.secondary)
                }
                if candidates.isEmpty {
                    if message == nil {
                        Text("No sensors are nearby. Rescan to try again.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(candidates) { candidate in
                    Button { onSelect(candidate.id) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                let displayName = candidate.advertisedName.isEmpty
                                    ? "OPSLaunch sensor" : candidate.advertisedName
                                Text(displayName)
                                    .font(.headline)
                                if !developerMode, duplicateDisplayNames.contains(displayName) {
                                    Text("ID …\(String(candidate.id.suffix(6)))")
                                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            SensorSignalStrengthView(id: candidate.id,
                                                     rssi: candidate.rssi,
                                                     developerMode: developerMode)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Choose sensor")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
        }
    }
}

private struct SensorSignalStrengthView: View {
    let id: String
    let rssi: Int
    let developerMode: Bool

    var body: some View {
        HStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(1...4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(index <= BLESignalStrength.bars(for: rssi)
                              ? OPSTheme.accent
                              : Color.secondary.opacity(0.22))
                        .frame(width: 4, height: CGFloat(index * 4))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Signal strength")
            .accessibilityValue(BLESignalStrength.accessibilityValue(for: rssi))

            if developerMode {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(rssi) dBm")
                        .font(.caption)
                    Text("ID …\(String(id.suffix(6)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview {
    ContentView(environment: AppEnvironment())
}
