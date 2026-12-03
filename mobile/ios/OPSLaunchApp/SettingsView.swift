// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchCore
import OPSLaunchRangeRenderSupport

struct SettingsView: View {
    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    let showDevice: () -> Void
    @State private var confirmDeveloper = false
    init(model: BLEViewModel, environment: AppEnvironment, showDevice: @escaping () -> Void = {}) {
        self.model = model
        self.environment = environment
        self.showDevice = showDevice
    }
    var body: some View {
        NavigationStack {
            List {
                Section("My Bag") {
                    NavigationLink { MyBagView(environment: environment) } label: { Label("My Bag (\(environment.activeClubs.count) active)", systemImage: "figure.golf") }
                    NavigationLink { UnderstandingNumbersView() } label: { Label("Understanding Your Numbers", systemImage: "book.closed") }
                }
                Section("App") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Appearance").font(.headline)
                        Picker("Appearance", selection: Binding(get: { environment.appearance }, set: { environment.setAppearance($0) })) {
                            ForEach(OPSLaunchAppearance.allCases) { appearance in
                                Text(appearance.title).tag(appearance)
                            }
                        }
                        .pickerStyle(.segmented)
                        Text(environment.appearance == .system ? "Matches your iPhone appearance." : "Applies to OPSLaunch only.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    OPSLaunchToggle(title: "Developer Mode",
                                    isOn: Binding(get: { environment.developerMode }, set: { value in
                                        if value {
                                            confirmDeveloper = true
                                        } else {
                                            environment.setDeveloperMode(false)
                                            if model.rawDesired || model.rawEnabled || model.rawHolding || model.rawModeUnconfirmed {
                                                model.setRawLogging(false)
                                            }
                                            model.setMockMode(false)
                                        }
                                    }),
                                    haptics: environment.haptics)
                    Text(environment.developerMode ? "Engineering controls are visible in Device and Launch." : "User Mode keeps radar controls and diagnostics hidden.").font(.footnote).foregroundStyle(.secondary)
                    OPSLaunchToggle(title: "Haptic Feedback",
                                    isOn: Binding(get: { environment.hapticFeedbackEnabled }, set: environment.setHapticFeedbackEnabled),
                                    haptics: environment.haptics)
                    Text("Applies to OPSLaunch controls, including these switches. iOS system controls may still provide their own feedback.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Measurement") {
                    NavigationLink { MeasurementSetupView(environment: environment) } label: {
                        Label("Measurement Setup", systemImage: "ruler")
                    }
                }
                if environment.developerMode {
                    Section("Developer validation") {
                        NavigationLink { ValidationSessionsView(environment: environment) } label: { Label("Validation Sessions", systemImage: "checkmark.seal") }
                        Text("Capture local monitor references, preserve photos/raw evidence, and export a comparison package. This does not alter sensor or analysis values.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Section("Developer estimates") {
                        OPSLaunchToggle(title: "Fallback carry estimates", isOn: Binding(get: { environment.analysisProfile.fallbackEnabled }, set: environment.setFallbackEnabled), haptics: environment.haptics)
                        Text("For new shots without accepted angle evidence, estimate carry using a club and speed prior.").font(.footnote).foregroundStyle(.secondary)
                        OPSLaunchToggle(title: "Experimental I/Q flight",
                                        isOn: Binding(get: { environment.experimentalIQSettings.enabled },
                                                      set: environment.setExperimentalIQEnabled),
                                        haptics: environment.haptics)
                        Picker("Experimental variant", selection: Binding(
                            get: { environment.experimentalIQSettings.selectedVariant },
                            set: environment.setExperimentalIQVariant)) {
                            ForEach(ExperimentalIQVariantID.allCases) { variant in
                                Text(variant.title).tag(variant)
                            }
                        }
                        Text("Requires retained Raw SZ/IQ capture. Carry and Total stay labelled experimental; the primary sensor ball/club readings are unchanged. Missing or rejected I/Q evidence remains unavailable.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Range Setup") {
                    NavigationLink {
                        RangeSetupView(environment: environment)
                    } label: {
                        Label("Range Setup", systemImage: "flag.fill")
                    }
                }
                if environment.developerMode {
                    Section("Developer") {
                        Text("Deterministic Northeast test shots are available from Range Controls.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("About OPSLaunch") {
                    LabeledContent("Version", value: "v\(AppEnvironment.appVersion) (\(AppEnvironment.appBuild))")
                    LabeledContent("Created by", value: "JP Marhefka")
                    Text("GitHub: @JPMarhefka").font(.footnote).foregroundStyle(.secondary)
                    Text("OPSLaunch connects locally to a launch monitor over Bluetooth. Raw speeds are measured by the device. When the accepted evidence supports it, carry and trajectory are calculated on the phone and retain their assumptions and confidence.").font(.footnote).foregroundStyle(.secondary)
                    Text("Licensed under AGPL-3.0-or-later. Open source notices are provided with the project distribution.").font(.footnote).foregroundStyle(.secondary)
                }
                if let error = environment.persistenceError { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) } }
            }
            .scrollContentBackground(.hidden)
            .background(OPSTheme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .confirmationDialog("Developer controls can change radar behavior and may prevent shot detection.", isPresented: $confirmDeveloper, titleVisibility: .visible) { Button("Enable Developer Mode") { environment.setDeveloperMode(true) }; Button("Cancel", role: .cancel) {} }
        }
        .background(OPSTheme.background.ignoresSafeArea())
    }
}

struct MeasurementSetupView: View {
    @ObservedObject var environment: AppEnvironment
    @State private var distanceFeet: String
    @State private var radarHeightCM: String
    @State private var ballHeightCM: String
    @State private var toleranceFeet: String
    @State private var message: String?

    init(environment: AppEnvironment) {
        self.environment = environment
        let geometry = environment.analysisProfile.geometry
        _distanceFeet = State(initialValue: Self.text(geometry.nominalRangeMeters / 0.3048))
        _radarHeightCM = State(initialValue: Self.text(geometry.radarHeightMeters * 100))
        _ballHeightCM = State(initialValue: Self.text(geometry.launchHeightMeters * 100))
        _toleranceFeet = State(initialValue: Self.text((geometry.nominalRangeMeters - geometry.minimumRangeMeters) / 0.3048))
    }
    private static func text(_ value: Double) -> String {
        String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    var body: some View {
        Form {
            Section("Radar and ball") {
                field("Radar to ball (ft)", value: $distanceFeet)
                field("Radar center height (cm)", value: $radarHeightCM)
                field("Ball center height (cm)", value: $ballHeightCM)
                field("Distance tolerance (ft)", value: $toleranceFeet)
                Text("Measure radar height at its center above the hitting surface. Ball center height includes any tee height. The distance tolerance sets the range the estimator searches; it is not a calibrated uncertainty.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button("Current test setup: 6 ft / 20 cm") {
                    distanceFeet = "6"; radarHeightCM = "20"
                    message = "Preset filled in. Save to apply it to new shots."
                }
                Button("Save Measurement Setup") {
                    guard let distance = Double(distanceFeet), let height = Double(radarHeightCM),
                          let ball = Double(ballHeightCM), let tolerance = Double(toleranceFeet),
                          environment.setMeasurementSetup(distanceFeet: distance, radarHeightCM: height,
                                                          ballHeightCM: ball, toleranceFeet: tolerance) else {
                        message = "Enter a distance of 1–20 ft, radar height of 0–200 cm, ball height of 0–50 cm, and tolerance of 0–3 ft smaller than the distance."
                        return
                    }
                    message = "Saved for new shots."
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                Text("Changing setup affects new shots. Existing shots keep the setup used at acceptance.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Measurement Setup")
    }
    private func field(_ title: String, value: Binding<String>) -> some View {
        HStack { Text(title); Spacer(); TextField(title, text: value).keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing).frame(width: 90) }
    }
}

struct UnderstandingNumbersView: View {
    var body: some View {
        List {
            Section("Measured") {
                Text("Ball speed, club speed, impact time and spin are measurements received from OPSLaunch. Missing or invalid readings stay unavailable and are excluded from summaries.")
            }
            Section("Calculated") {
                Text("Carry, apex and flight details are calculated on the phone from validated launch evidence, measured speed and the selected club assumptions. The model version and confidence are retained with each result.")
            }
            Section("Consistency") {
                Text("Carry consistency uses the sample standard deviation. It needs at least two usable carry values; one value can show a mean but has no spread. Counts show exactly how many values contributed to each metric.")
            }
            Section("Unavailable values") {
                Text("A dash means the source did not provide a usable value. Invalid and nonfinite samples are kept with the shot for review but never silently turned into a number.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(OPSTheme.background.ignoresSafeArea())
        .navigationTitle("Understanding Your Numbers")
    }
}

struct RangeSetupView: View {
    @ObservedObject var environment: AppEnvironment

    init(environment: AppEnvironment) {
        self.environment = environment
    }

    var body: some View {
        Form {
            Section {
                Picker("Render Quality", selection: Binding(get: { environment.rangeQualityPreference }, set: environment.setRangeQualityPreference)) {
                    ForEach(RangeRenderQuality.allCases) { quality in
                        Text(quality.title).tag(quality)
                    }
                }
                Text(qualityDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Render Quality")
            } footer: {
                Text("All presets use the same range models and textures.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(OPSTheme.background.ignoresSafeArea())
        .navigationTitle("Range Setup")
    }

    private var qualityDescription: String {
        switch environment.rangeQualityPreference {
        case .auto: return "Uses Balanced normally and Performance under Low Power Mode or serious or critical thermal pressure."
        case .performance: return "Requests 30 Hz playback and fewer trees in the procedural fallback."
        case .balanced: return "Requests 60 Hz playback with the standard procedural fallback vegetation."
        case .quality: return "Requests 60 Hz playback and adds vegetation in the procedural fallback."
        }
    }
}

struct MyBagView: View {
    @ObservedObject var environment: AppEnvironment
    @State private var showingCatalog = false
    @State private var editingClub: ClubProfile?
    var body: some View {
        List {
            Section { Text("Active clubs: \(environment.activeClubs.count)").font(.subheadline).foregroundStyle(.secondary) }
            Section("Active") {
                ForEach(environment.activeClubs) { club in
                    Button { editingClub = club } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(club.displayName)
                                if let loft = club.loftDegrees {
                                    Text("\(loft, specifier: "%.0f")° · \(club.category.rawValue.capitalized)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit \(club.displayName)")
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button("Delete", role: .destructive) { environment.archiveClub(club) }
                    }
                }
                .onMove { offsets, destination in
                    environment.moveClubs(fromOffsets: offsets, toOffset: destination)
                }
            }
            Section("Quick Add") {
                if let wood = environment.activeClubs.first(where: { $0.displayName == "5-Wood" }), let hybrid = ClubCatalog.allPresets.first(where: { $0.displayName == "3-Hybrid" }) { Button("Replace 5-Wood with 3-Hybrid") { environment.replaceActiveClub(wood, with: hybrid) } }
                if let iron = environment.activeClubs.first(where: { $0.displayName == "4-Iron" }), let hybrid = ClubCatalog.allPresets.first(where: { $0.displayName == "4-Hybrid" }) { Button("Replace 4-Iron with 4-Hybrid") { environment.replaceActiveClub(iron, with: hybrid) } }
                if environment.developerMode {
                    if let putter = environment.clubs.first(where: { $0.category == .putter }) {
                        if putter.isActive {
                            Button("Putter already added") {}.disabled(true)
                        } else {
                            Button("Add Putter") { environment.addDeveloperPutter() }
                        }
                    } else {
                        Button("Add Putter") { environment.addDeveloperPutter() }
                    }
                }
            }
            let archived = environment.clubs.filter { !$0.isActive && (environment.developerMode || $0.category != .putter) }
            if !archived.isEmpty {
                Section("Archived") { ForEach(archived.sorted { $0.sortOrder < $1.sortOrder }) { club in HStack { Text(club.displayName); Spacer(); Button("Reactivate") { environment.reactivateClub(club) }.font(.caption) } } }
            }
            Section { Button { showingCatalog = true } label: { Label("Add Club", systemImage: "plus") } }
        }
        .scrollContentBackground(.hidden)
        .background(OPSTheme.background.ignoresSafeArea())
        .navigationTitle("My Bag")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
        .sheet(isPresented: $showingCatalog) { ClubCatalogView(environment: environment) }
        .sheet(item: $editingClub) { club in ClubEditorView(club: club, developerMode: environment.developerMode) { if environment.upsertClub($0) { editingClub = nil } } }
    }
}

struct ClubCatalogView: View {
    @ObservedObject var environment: AppEnvironment
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(ClubCategory.allCases) { category in
                    let presets = ClubCatalog.allPresets.filter { $0.category == category && (environment.developerMode || $0.category != .putter) }
                    if !presets.isEmpty {
                        Section(category.rawValue.capitalized) {
                            ForEach(presets) { preset in
                                Button {
                                    environment.addClub(preset)
                                    dismiss()
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(preset.displayName)
                                        if let loft = preset.loftDegrees { Text("\(loft, specifier: "%.0f")°").font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(OPSTheme.background.ignoresSafeArea())
            .navigationTitle("Add Club")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ClubEditorView: View {
    let club: ClubProfile; let save: (ClubProfile) -> Void; let developerMode: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var loft: String
    @State private var category: ClubCategory
    @State private var number: String
    @State private var validationError: String?
    init(club: ClubProfile, developerMode: Bool = false, save: @escaping (ClubProfile) -> Void) {
        self.club = club; self.developerMode = developerMode; self.save = save
        _name = State(initialValue: club.displayName)
        _loft = State(initialValue: club.loftDegrees.map { String(format: "%.1f", $0) } ?? "")
        _category = State(initialValue: club.category)
        _number = State(initialValue: club.number.map(String.init) ?? "")
    }
    var body: some View {
        NavigationStack {
            Form {
                TextField("Display name", text: $name)
                Picker("Category", selection: $category) {
                    ForEach(ClubCategory.allCases.filter { developerMode || $0 != .putter }) { Text($0.rawValue.capitalized).tag($0) }
                }
                TextField("Number (optional)", text: $number).keyboardType(.numberPad)
                TextField("Loft (degrees, optional)", text: $loft).keyboardType(.decimalPad)
                if let validationError { Text(validationError).font(.footnote).foregroundStyle(.red) }
            }
            .scrollContentBackground(.hidden)
            .background(OPSTheme.background.ignoresSafeArea())
            .navigationTitle("Edit Club")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let trimmedLoft = loft.trimmingCharacters(in: .whitespacesAndNewlines)
                        let parsedLoft = trimmedLoft.isEmpty ? nil : Double(trimmedLoft)
                        let parsedNumber = number.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : Int(number)
                        guard (trimmedLoft.isEmpty || (parsedLoft?.isFinite == true && (0...90).contains(parsedLoft!))),
                              (number.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parsedNumber != nil) else {
                            validationError = "Enter a finite loft from 0 to 90 degrees and a whole club number."
                            return
                        }
                        var updated = club
                        updated.displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? club.displayName : name.trimmingCharacters(in: .whitespacesAndNewlines)
                        updated.category = category; updated.number = parsedNumber; updated.loftDegrees = parsedLoft
                        save(updated)
                    }
                }
            }
        }
    }
}
