// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import OPSLaunchCore

struct DeviceView: View {
    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    let isSelected: Bool
    @Environment(\.scenePhase) private var scenePhase

    @State private var configDraft: ConfigFormDraft
#if OPSLAUNCH_PRIVATE_OTA
    @State private var maintenanceDraft: MaintenanceFormDraft
#endif
    @State private var triggerSpeed: Double
    @State private var triggerSensitivity: Double
    @State private var radarPowerSliderIndex: Double
    @State private var confirmCommand: GuardedCommand?
    @State private var diagnosticsLevel = "All"
    @State private var showDiagnosticCSV = false
    @State private var diagnosticsShareFile: DiagnosticsShareFile?
    @State private var diagnosticsExportError: String?
    @State private var preparingDiagnostics = false
    @State private var preparingSupportDiagnostics = false
    @State private var supportDiagnosticsError: String?
    @State private var selectedValidationSessionID: UUID?
    @State private var preparingValidationExport = false
    @State private var lastValidationExportURL: URL?

    init(model: BLEViewModel, environment: AppEnvironment, isSelected: Bool = true) {
        self.model = model; self.environment = environment
        self.isSelected = isSelected
        _configDraft = State(initialValue: ConfigFormDraft(values: model.config.applied))
#if OPSLAUNCH_PRIVATE_OTA
        _maintenanceDraft = State(initialValue: MaintenanceFormDraft())
#endif
        _triggerSpeed = State(initialValue: Double(model.config.applied.thresholdTenthsMPH) / 10)
        _triggerSensitivity = State(initialValue: Double(model.config.applied.magnitude))
        _radarPowerSliderIndex = State(initialValue: Double(RadarConfigurationPresentation
            .sliderIndex(forPowerReduction: model.config.applied.powerReduction)))
    }

    private var exportData: Data {
        DiagnosticsExportPayload.select(
            completeSnapshot: model.redactedExport(persistence: environment.persistenceEvidence,
                                               historyRepair: environment.historyRepairEvidence,
                                               analysisProfile: environment.analysisProfile,
                                               acceptedRecords: environment.shots + environment.unsavedShots),
            retainedLogFallback: environment.diagnosticsExport())
    }

    private var deviceInfoIncomplete: Bool {
        model.deviceModel == nil || model.firmwareVersion == nil ||
            model.xmcFirmwareVersion == nil || model.protocolVersion == nil ||
            model.advertisedDeviceIdentifier == nil
    }

    var body: some View {
        NavigationStack {
            ZStack {
                OPSTheme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        userOverview
                        if environment.developerMode {
                            NavigationLink { themedScroll { configuration } } label: { Label("Radar Configuration", systemImage: "slider.horizontal.3") }
                            NavigationLink { themedScroll { advancedControls } } label: { Label("Advanced Commands", systemImage: "wrench.and.screwdriver") }
                            NavigationLink { themedScroll { diagnostics } } label: { Label("Diagnostics", systemImage: "stethoscope") }
#if OPSLAUNCH_PRIVATE_OTA
                            NavigationLink { themedScroll { maintenance } } label: { Label("Software Update", systemImage: "arrow.down.app") }
#endif
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Device")
            .onAppear { configDraft.synchronize(to: model.config.applied); model.refreshRawRecords() }
            .onDisappear { clearMaintenanceSensitive() }
            .onChange(of: model.config.applied) { oldValues, values in
                guard draftMatches(oldValues) else { return }
                configDraft.synchronize(to: values)
                triggerSpeed = Double(values.thresholdTenthsMPH) / 10
                triggerSensitivity = Double(values.magnitude)
                radarPowerSliderIndex = Double(RadarConfigurationPresentation
                    .sliderIndex(forPowerReduction: values.powerReduction))
            }
            .onChange(of: isSelected) { _, selected in
                if !selected { clearMaintenanceSensitive() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { clearMaintenanceSensitive() }
            }
            .confirmationDialog("This command may interrupt the current range session.", isPresented: Binding(get: { confirmCommand != nil }, set: { if !$0 { confirmCommand = nil } }), titleVisibility: .visible) {
                if let command = confirmCommand { Button("Continue", role: .destructive) { model.issue(command); confirmCommand = nil } }
                Button("Cancel", role: .cancel) { confirmCommand = nil }
            }
            .sheet(isPresented: $showDiagnosticCSV) {
                CSVShareView.diagnostics(contents: environment.diagnosticsCSV(completeSnapshot: model.redactedExport(persistence: environment.persistenceEvidence,
                                               historyRepair: environment.historyRepairEvidence,
                                               analysisProfile: environment.analysisProfile,
                                               acceptedRecords: environment.shots + environment.unsavedShots), rawRecords: model.rawRecords))
            }
            .sheet(item: $diagnosticsShareFile) { shareFile in
                DiagnosticsActivityView(fileURL: shareFile.fileURL)
            }
        }
    }

    private func themedScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            OPSTheme.background.ignoresSafeArea()
            ScrollView { content().padding() }
        }
    }

    private var userOverview: some View {
        SectionCard("OPSLaunch device", systemImage: model.connected ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right") {
            statusLine("Connection", model.mockMode ? "Simulation" : model.connected ? "Connected" : "Disconnected")
            statusLine("Readiness", model.rawHolding ? "Saving diagnostics" : model.isConfirmingNotifications ? model.notificationConfirmationDetail : environment.presentation.title)
            statusLine("Connection UUID", model.deviceIdentifier)
            statusLine("Sensor name", model.deviceName ?? "Not reported by device")
            if model.connected && model.namingSupported {
                Button("Rename") { model.requestNameEditor() }
                .disabled(!model.canRenameSensor)
                .buttonStyle(.bordered)
                if !model.canRenameSensor,
                   let message = model.renameSensorAvailabilityMessage {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
            statusLine("Model / Product", model.deviceModel ?? "Not reported by device")
            statusLine("ESP Firmware", model.firmwareVersion ?? "Not reported by device")
            statusLine("XMC Firmware", model.xmcFirmwareVersion ?? "Not reported by device")
            statusLine("Protocol", model.protocolVersion ?? "Not reported by device")
            statusLine("Advertised stable ID", model.advertisedDeviceIdentifier ?? "Not reported by device")
            if let nameSaveStatus = model.nameSaveStatus {
                Text(nameSaveStatus).font(.caption).foregroundStyle(.secondary)
            }
            if let rssi = model.rssi { statusLine("Signal", rssi.intValue > -70 ? "Good" : "Weak") }
            if !model.connected && !model.mockMode && model.controllerState != .connecting {
                Button {
                    if model.handshakeRetryAvailable {
                        model.retryHandshake()
                    } else {
                        model.toggleScan()
                    }
                } label: {
                    Label(
                        model.handshakeRetryAvailable ? "Retry connection" :
                            model.scanning ? "Stop scan" : model.scanPending ? "Cancel scan" : "Scan for OPSLaunch",
                        systemImage: model.handshakeRetryAvailable ? "arrow.clockwise" :
                            model.scanning || model.scanPending ? "stop.circle" : "antenna.radiowaves.left.and.right")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint(model.handshakeRetryAvailable ? "Retries the bounded connection handshake" :
                    model.scanPending ? "Waiting for Bluetooth to become ready" : "Searches for a nearby OPSLaunch device")
                if model.handshakeRetryAvailable {
                    Button("Choose another sensor") { model.chooseAnotherSensor() }
                        .buttonStyle(.bordered)
                }
            }
            if !model.connected && !model.mockMode {
                Label(model.status, systemImage: model.scanning ? "dot.radiowaves.left.and.right" : "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                prepareSupportDiagnostics()
            } label: {
                Label("Share Support Diagnostics", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(preparingSupportDiagnostics)
            .accessibilityHint("Shares a bounded privacy-safe support timeline without raw packets or shot history")
            if preparingSupportDiagnostics {
                ProgressView("Preparing support file…").controlSize(.small)
            }
            if let supportDiagnosticsError {
                Label(supportDiagnosticsError, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.connected { Button("Disconnect") { model.disconnect() }.buttonStyle(.bordered) }
            if model.connected && !model.mockMode && (!model.bonded || deviceInfoIncomplete) {
                Button("Retry device sync") { model.retryDeviceSync() }.buttonStyle(.bordered)
                if !model.bonded {
                    Text("Protected status access will establish bonding when the device permits it.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Device information has not arrived yet.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if model.controllerState == .failed { Text("The device needs attention. Check the connection and try again.").font(.footnote).foregroundStyle(.red) }
        }
    }

    private var accessStatus: some View {
        SectionCard("Device access", systemImage: model.mockMode ? "play.circle" : "lock.shield") {
            HStack {
                Label(model.protectedAccessAvailable ? "Protected access available" : "Protected access guarded",
                      systemImage: model.protectedAccessAvailable ? "checkmark.shield.fill" : "lock.fill")
                    .foregroundStyle(model.protectedAccessAvailable ? .green : .secondary)
                Spacer()
                Text(model.transport == .simulated ? "SIMULATED" : "LIVE")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(model.transport == .simulated ? OPSTheme.accent.opacity(0.18) : .blue.opacity(0.15),
                                in: Capsule())
            }

            VStack(alignment: .leading, spacing: 7) {
                statusLine("Transport", model.transport == .simulated ? "Deterministic replay" : "CoreBluetooth")
                statusLine("Bond", model.transport == .simulated ? "Not claimed (replay)" : model.bonded ? "Bonded" : "Not established")
                statusLine("Discovery", "\(model.discoveryHealth.discovered.count)/6 characteristics")
                let requiredSubscriptions = model.discoveryHealth.subscribed
                    .intersection(BLEDiscoveryHealth.requiredNotificationChannels).count
                statusLine("Subscriptions", "\(requiredSubscriptions)/\(BLEDiscoveryHealth.requiredNotificationChannels.count) channels")
                statusLine("Controller", model.controllerState.rawValue.capitalized)
            }

            Text(model.transport == .simulated
                 ? "Simulation is intentionally bond-free and uses guarded replay access."
                 : "Live protected access needs bonding plus complete discovery and notification health.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var configuration: some View {
        SectionCard("Configuration", systemImage: "slider.horizontal.3") {
            if model.mockMode || model.configurationReadbackConfirmed {
                Text("Applied revision \(model.config.appliedRevision)")
                    .font(.subheadline.weight(.semibold))
            } else {
                let readbackPending = model.connected && model.configurationError == nil
                Label(!model.connected ? "Connect to read settings" : readbackPending ? "Reading settings…" : "Settings readback required",
                      systemImage: !model.connected ? "antenna.radiowaves.left.and.right" : readbackPending ? "arrow.triangle.2.circlepath" : "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(readbackPending ? Color.secondary : model.connected ? Color.red : Color.secondary)
                if model.connected && !model.mockMode {
                    Button("Retry device sync") { model.retryDeviceSync() }
                        .buttonStyle(.bordered)
                    if model.protectedAccessAvailable {
                        Button("Refresh settings") { model.refreshConfig() }
                            .buttonStyle(.bordered)
                    }
                }
            }
            sliderCard("Trigger Speed", value: $triggerSpeed,
                       range: RadarConfigurationPresentation.minimumTriggerSpeedMPH ...
                              RadarConfigurationPresentation.maximumTriggerSpeedMPH,
                       step: 1, unit: "mph", explanation: "Sets the minimum speed that begins a shot capture. Lower values detect slower motion but may capture more unwanted movement.")
            sliderCard("Trigger Sensitivity", value: $triggerSensitivity,
                       range: RadarConfigurationPresentation.minimumTriggerSensitivity ...
                              RadarConfigurationPresentation.maximumTriggerSensitivity,
                       step: 1, unit: "", explanation: "Sets how strong the radar reflection must be before capture begins. Lower values accept weaker signals.")
            sliderCard("Radar Power", value: $radarPowerSliderIndex,
                       range: Double(RadarConfigurationPresentation.minimumPowerSliderIndex) ...
                              Double(RadarConfigurationPresentation.maximumPowerSliderIndex),
                       step: 1, unit: "",
                       valueFormatter: RadarConfigurationPresentation.powerLabel(forSliderIndex:),
                       explanation: "P0 is the reference power. Moving right increases transmit power.")
            HStack {
                Button("Apply Settings") {
                    let values = draftedConfigurationValues
                    model.stageConfig(thresholdTenthsMPH: values.thresholdTenthsMPH,
                                      magnitude: values.magnitude,
                                      powerReduction: values.powerReduction)
                }.buttonStyle(.borderedProminent).disabled(!model.protectedAccessAvailable || (!model.mockMode && !model.configurationReadbackConfirmed) || !configurationDirty || model.config.pending != nil)
                Button("Restore Defaults") {
                    let values = ConfigEditor.Values.default
                    triggerSpeed = Double(values.thresholdTenthsMPH) / 10
                    triggerSensitivity = Double(values.magnitude)
                    radarPowerSliderIndex = RadarConfigurationPresentation.defaultPowerSliderIndex
                }.buttonStyle(.bordered)
            }
            if model.config.pending != nil { Label("Applying settings…", systemImage: "clock").font(.caption).foregroundStyle(OPSTheme.accent) }
            else if configurationDirty { Label("Unsaved changes", systemImage: "pencil.circle").font(.caption).foregroundStyle(OPSTheme.accent) }
            else if model.mockMode || model.configurationReadbackConfirmed {
                Label("Settings applied", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
            } else {
                Label("Waiting for current firmware settings", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
            }

            if model.mockMode, model.config.pending != nil {
                Button("Apply simulated pending") {
                    model.applyPendingConfigForMock()
                }
                .buttonStyle(.bordered)
            }

            if let pending = model.config.pending {
                Label("Pending revision \(pending.revision) · firmware readback required",
                      systemImage: "clock.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(OPSTheme.accent)
            }
            if let error = model.configurationError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sliderCard(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, unit: String, valueFormatter: ((Double) -> String)? = nil, explanation: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                let number = step < 1
                    ? String(format: "%.1f", value.wrappedValue)
                    : String(format: "%.0f", value.wrappedValue)
                let fallbackValue = unit.isEmpty ? number : "\(number) \(unit)"
                let displayValue = valueFormatter?(value.wrappedValue) ?? fallbackValue
                Text(verbatim: displayValue)
                    .font(.subheadline.monospacedDigit())
            }
            OPSLaunchSteppedSlider(value: value, title: title, range: range, step: step, unit: unit, valueFormatter: valueFormatter, haptics: environment.haptics)
            Text(explanation).font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var configurationDirty: Bool {
        draftedConfigurationValues != model.config.applied
    }

    private func draftMatches(_ values: ConfigEditor.Values) -> Bool {
        draftedConfigurationValues == values
    }

    private var draftedConfigurationValues: ConfigEditor.Values {
        RadarConfigurationPresentation.values(
            triggerSpeedMPH: triggerSpeed,
            triggerSensitivity: triggerSensitivity,
            powerSliderIndex: radarPowerSliderIndex)
    }

    private var advancedControls: some View {
        SectionCard("Advanced commands", systemImage: "wrench.and.screwdriver") {
            Text("These controls remain disabled until the existing command and access gates allow them.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let commandReplyStatus = model.commandReplyStatus {
                Text(commandReplyStatus)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(commandReplyStatus.contains("failed") ||
                                     commandReplyStatus.contains("unavailable") ||
                                     commandReplyStatus.contains("cancelled")
                                     ? .red : OPSTheme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(advancedCommands, id: \.self) { command in
                Button {
                    confirmCommand = command
                } label: {
                    Label(commandTitle(command), systemImage: commandIcon(command))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
                .disabled(!model.canIssue(command) || (command == .exitMaintenance && (!model.maintenanceReady && !model.maintenanceStaged || model.otaStatus.state == .downloading || model.otaStatus.state == .verifying)))
            }
        }
    }

#if OPSLAUNCH_PRIVATE_OTA
    private var maintenance: some View {
        SectionCard("Maintenance & OTA", systemImage: "arrow.triangle.2.circlepath") {
            Text("Destructive actions are separated from range controls. Credentials are staged ephemerally and the passphrase is cleared after submission.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Wi‑Fi SSID", text: $maintenanceDraft.ssid)
                .textContentType(.username)
            SecureField("Passphrase (ephemeral)", text: $maintenanceDraft.passphrase)
            TextField("HTTPS firmware URL", text: $maintenanceDraft.httpsURL)
            TextField("Expected SHA‑256", text: $maintenanceDraft.expectedSHA256)
                .autocorrectionDisabled()
            TextField("Target semantic version", text: $maintenanceDraft.version)

            Button {
                model.maintenance(ssid: maintenanceDraft.ssid,
                                  passphrase: maintenanceDraft.passphrase,
                                  url: maintenanceDraft.httpsURL,
                                  sha256: maintenanceDraft.expectedSHA256,
                                  version: maintenanceDraft.version)
                maintenanceDraft.clearSensitive()
            } label: {
                Label("Stage maintenance access", systemImage: "lock.open")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .disabled(!model.protectedAccessAvailable || !model.canIssue(.enterMaintenance))

            if model.maintenanceReady {
                Label("Maintenance entered; Start OTA is available", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(OPSTheme.accent)
                    .font(.subheadline.weight(.semibold))
            } else if model.maintenanceStaged {
                Label("Waiting for maintenance Ack", systemImage: "hourglass")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }

            HStack {
                Label("OTA status", systemImage: "arrow.down.circle")
                Spacer()
                Text(model.otaStatus.state.rawValue.capitalized)
                    .font(.subheadline.weight(.semibold))
            }
            if let reason = model.otaStatus.reason {
                Text(environment.developerMode ? reason : "Software update could not be completed. Check the device connection and try again.")
                    .font(.caption)
                    .foregroundStyle(model.otaStatus.state == .failed ? .red : .secondary)
            }

            Button {
                model.issue(.startOTA)
            } label: {
                Label("Start OTA", systemImage: "arrow.down.app")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(!model.canIssue(.startOTA))
        }
    }
#endif

    private var advancedCommands: [GuardedCommand] {
#if OPSLAUNCH_PRIVATE_OTA
        [.reinitialize, .reboot, .exitMaintenance]
#else
        [.reinitialize, .reboot]
#endif
    }

    private func clearMaintenanceSensitive() {
#if OPSLAUNCH_PRIVATE_OTA
        maintenanceDraft.clearSensitive()
#endif
    }

    private var diagnostics: some View {
        SectionCard("Diagnostics", systemImage: "stethoscope") {
            reliabilitySummary
            Toggle("Raw SZ/IQ logging", isOn: Binding(get: { model.rawDesired }, set: { model.setRawLogging($0) }))
                .disabled(!model.connected || !model.rawCapability)
            if model.isConfirmingNotifications { Text("Raw logging is unavailable while the connection is confirming notifications.").font(.caption).foregroundStyle(.secondary) }
            Text("Off by default. Full captures use storage and delay readiness for the next shot while transferring.")
                .font(.caption).foregroundStyle(.secondary)
            if model.connected && !model.rawCapability {
                Text("Firmware update required for raw logging.").font(.caption).foregroundStyle(.secondary)
            }
            if model.rawModeUnconfirmed {
                Text("Raw mode state is unconfirmed. Reconnect before retrying raw logging; the incomplete event is retained for diagnostics.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            statusLine("Raw diagnostics", model.rawStatus)
            statusLine("Retained captures", "\(model.rawRecords.count) / \(RawCaptureRetention.limit)")
            if model.rawHolding { ProgressView(value: model.rawProgress) }
            if let error = model.rawError { Text(error).font(.caption).foregroundStyle(.red) }
            if !model.history.shots.isEmpty {
                DisclosureGroup("Recent shot results (\(min(model.history.shots.count, 3)))") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(model.history.shots.suffix(3).reversed().enumerated()), id: \.offset) { _, shot in
                            ShotMetricsCard(shot: shot, compact: true, developerMode: environment.developerMode)
                        }
                    }
                }
            }
            DisclosureGroup("Protocol messages (\(model.rawMessages.count))") {
                diagnosticList(model.rawMessages)
            }
            DisclosureGroup("Decoded envelopes (\(model.decodedMessages.count))") {
                ForEach(Array(model.decodedMessages.enumerated()), id: \.offset) { index, message in
                    let semantic = ProtocolSemantic.forType(message.type)
                    Text("#\(index) · \(semantic.name) · \(semantic.purpose) · seq \(message.sequence) · tags \(message.fields.map { String($0.tag) }.joined(separator: ", "))")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
            DisclosureGroup("Timestamped transport log (\(model.logs.count))") {
                ForEach(Array(model.logs.suffix(30).enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.timestampUS) · \(entry.direction) · \(entry.byteCount) bytes · \(entry.purpose)")
                            .font(.caption.monospaced())
                        Text(entry.redacted ? "<redacted bytes>" : hexPreview(entry.bytes))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack {
                Label("TX frames \(model.txCount) · RX messages \(model.rxCount)", systemImage: "arrow.left.arrow.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Clear") {
                    guard environment.clearDiagnostics() else { return }
                    model.clearDiagnostics()
                    model.clearRawDiagnostics()
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Clear diagnostics")
            }
            DisclosureGroup("Retained redacted session log (\(environment.diagnosticsLogs.count))") {
                Picker("Filter", selection: $diagnosticsLevel) {
                    Text("All").tag("All")
                    Text("Info").tag("info")
                    Text("Errors").tag("error")
                }.pickerStyle(.segmented)
                ForEach(environment.diagnosticsLogs.filter { diagnosticsLevel == "All" || $0.level == diagnosticsLevel }) { entry in
                    DisclosureGroup {
                        Text("Purpose: \(entry.purpose) · \(entry.direction) · \(entry.byteCount) bytes")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(entry.redacted ? "Payload redacted" : "No payload retained")
                            .font(.caption2).foregroundStyle(.secondary)
                        if let payloadHex = entry.payloadHex {
                            Text(payloadHex).font(.caption2.monospaced()).textSelection(.enabled)
                        }
                    } label: {
                        Text("\(entry.timestampUS) · \(entry.level) · \(entry.summary)").font(.caption.monospaced())
                    }
                }
                Text("The on-device log is bounded to the most recent 500 redacted records.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Button {
                prepareDiagnosticsExport()
            } label: {
                Label("Export complete diagnostics", systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(preparingDiagnostics)
            if let diagnosticsExportError {
                Label(diagnosticsExportError, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                showDiagnosticCSV = true
            } label: {
                Label("Export diagnostic CSV", systemImage: "tablecells")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Shares the retained developer diagnostics as a CSV file")
            if environment.developerMode {
                Divider()
                Text("Developer validation package").font(.subheadline.weight(.semibold))
                if environment.validationSessions.isEmpty {
                    Text("Start a validation session in Settings to retain per-shot references, photos and raw evidence.").font(.caption).foregroundStyle(.secondary)
                } else {
                    Picker("Session", selection: Binding<UUID?>(get: { selectedValidationSessionID ?? environment.validationSessions.first?.id }, set: { selectedValidationSessionID = $0 })) {
                        ForEach(environment.validationSessions) { summary in Text("\(summary.sourceLabel) · \(summary.attemptCount) attempts").tag(summary.id as UUID?) }
                    }
                    Button { prepareValidationPackage() } label: { Label("Export Validation Package", systemImage: "archivebox") .frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).disabled(preparingValidationExport)
                    if preparingValidationExport { ProgressView("Building package…").controlSize(.small) }
                    if let lastValidationExportURL {
                        Button {
                            if FileManager.default.fileExists(atPath: lastValidationExportURL.path) {
                                diagnosticsShareFile = DiagnosticsShareFile(fileURL: lastValidationExportURL)
                                diagnosticsExportError = nil
                            } else {
                                self.lastValidationExportURL = nil
                                diagnosticsExportError = "The previous validation package is no longer available. Export it again to create a fresh share file."
                            }
                        } label: { Label("Share Last Validation Package", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.bordered)
                        Text(lastValidationExportURL.lastPathComponent).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text("Includes complete-session evidence beyond the rolling diagnostic/raw limits. Clear diagnostics does not delete this archive.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func prepareValidationPackage() {
        guard let id = selectedValidationSessionID ?? environment.validationSessions.first?.id else { return }
        preparingValidationExport = true; diagnosticsExportError = nil
        environment.exportValidationPackageAsync(sessionID: id) { result in
            preparingValidationExport = false
            switch result {
            case .success(let url):
                lastValidationExportURL = url
                diagnosticsShareFile = DiagnosticsShareFile(fileURL: url)
            case .failure(let error):
                diagnosticsShareFile = nil
                diagnosticsExportError = error.localizedDescription
            }
        }
    }

    private func prepareDiagnosticsExport() {
        diagnosticsExportError = nil
        preparingDiagnostics = true
        model.prepareCompleteDiagnostics(base: exportData) { result in
            preparingDiagnostics = false
            switch result {
            case .success(let url): diagnosticsShareFile = DiagnosticsShareFile(fileURL: url)
            case .failure:
                diagnosticsShareFile = nil
                diagnosticsExportError = "Could not prepare the diagnostics JSON file for sharing."
            }
        }
    }

    private func prepareSupportDiagnostics() {
        supportDiagnosticsError = nil
        preparingSupportDiagnostics = true
        environment.prepareSupportDiagnostics(firmwareVersion: model.firmwareVersion) { result in
            preparingSupportDiagnostics = false
            switch result {
            case .success(let url): diagnosticsShareFile = DiagnosticsShareFile(fileURL: url)
            case .failure:
                diagnosticsShareFile = nil
                supportDiagnosticsError = "Could not prepare the support diagnostics file for sharing."
            }
        }
    }

    private var reliabilitySummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Reliability summary")
                .font(.subheadline.weight(.semibold))
            statusLine("Controller", model.controllerState.rawValue.capitalized)
                statusLine("BLE health", "\(model.discoveryHealth.discovered.count)/\(BLEDiscoveryHealth.requiredCharacteristicCount) characteristics · \(model.discoveryHealth.subscribed.intersection(BLEDiscoveryHealth.requiredNotificationChannels).count)/\(BLEDiscoveryHealth.requiredNotificationChannels.count) subscriptions")
            statusLine("Transport", "\(model.txCount) TX frames · \(model.rxCount) RX messages")
            statusLine("Decoded / accepted shots", "\(model.decodedMessageCount) / \(model.acceptedShotCount)")
            if let error = model.lastProtocolError ?? model.configurationError {
                statusLine("Last error", error)
                    .foregroundStyle(.red)
            } else {
                statusLine("Last error", "None recorded")
            }
        }
        .font(.caption)
    }

    @ViewBuilder
    private func diagnosticList(_ values: [Data]) -> some View {
        if values.isEmpty {
            Text("No protocol messages captured yet.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(Array(values.enumerated()), id: \.offset) { index, data in
                Text("#\(index) · \(data.map { String(format: "%02x", $0) }.joined())")
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
        }
    }

    private func hexPreview(_ data: Data, maxBytes: Int = 24) -> String {
        data.prefix(maxBytes).map { String(format: "%02x", $0) }.joined()
    }

    private func statusLine(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private func commandTitle(_ command: GuardedCommand) -> String {
        switch command {
        case .reinitialize: return "Reinitialize"
        case .reboot: return "Reboot controller"
        case .exitMaintenance: return "Exit maintenance"
        default: return command.rawValue.capitalized
        }
    }

    private func commandIcon(_ command: GuardedCommand) -> String {
        switch command {
        case .reinitialize: return "arrow.trianglehead.2.clockwise.rotate.90"
        case .reboot: return "power"
        case .exitMaintenance: return "lock"
        default: return "command"
        }
    }
}

struct DiagnosticsShareFile: Identifiable {
    let id = UUID()
    let fileURL: URL
}

struct DiagnosticsActivityView: UIViewControllerRepresentable {
    let fileURL: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(
            activityItems: [DiagnosticsActivityItem(fileURL: fileURL)],
            applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

final class DiagnosticsActivityItem: NSObject, UIActivityItemSource {
    let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        fileURL
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        itemForActivityType activityType: UIActivity.ActivityType?
    ) -> Any? {
        fileURL
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        subjectForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        fileURL.lastPathComponent
    }

    func activityViewController(
        _ activityViewController: UIActivityViewController,
        dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?
    ) -> String {
        // Validation packages are ZIPs while the complete diagnostics export
        // is JSON. Returning JSON for every item makes share extensions try
        // to decode a ZIP as text and can look like a failed export/offload.
        UTType(filenameExtension: fileURL.pathExtension)?.identifier ?? UTType.data.identifier
    }
}
