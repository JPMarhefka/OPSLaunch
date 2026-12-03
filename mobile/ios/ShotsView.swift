// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchCore

struct ShotsView: View {
    @ObservedObject var model: BLEViewModel
    @ObservedObject var environment: AppEnvironment
    @State private var confirmClear = false
    @State private var showExport = false
    @State private var clearFailure: String?

    private var filtered: [ShotRecord] { environment.scopedHistoryShots }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if !environment.unsavedShots.isEmpty {
                        SectionCard("Shot not saved yet", systemImage: "externaldrive.badge.exclamationmark") {
                            Text("Accepted measurements are retained for retry and keep their original session and club.")
                                .font(.subheadline)
                            Button("Retry save") { environment.retryUnsavedShots() }.buttonStyle(.borderedProminent)
                        }
                    }
                    SessionScopeControls(environment: environment)
                    historyControls

                    if filtered.isEmpty {
                        ContentUnavailableView("No shots in this scope", systemImage: "list.bullet.rectangle",
                                               description: Text("Accepted results will appear here after your next shot."))
                    } else {
                        ForEach(filtered) { shot in
                            NavigationLink {
                                ShotDetailView(environment: environment, shotID: shot.id)
                            } label: {
                                ShotCardView(shot: shot,
                                             club: environment.clubs.first(where: { $0.id == shot.clubID }),
                                             developerMode: environment.developerMode,
                                             allTime: environment.historyScope == .allTime)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding()
            }
            .background(OPSTheme.background)
            .navigationTitle("Shots")
            .confirmationDialog("Clear shots and diagnostics?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear Shots & Diagnostics", role: .destructive) {
                    guard environment.clearShotsAndDiagnostics() else {
                        clearFailure = environment.persistenceError ?? "Existing records were left untouched."
                        return
                    }
                    model.clearShotSessionData()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Saved shots and diagnostic logs cannot be recovered.")
            }
            .alert("Unable to clear session data", isPresented: Binding(get: { clearFailure != nil }, set: { if !$0 { clearFailure = nil } })) {
                Button("OK", role: .cancel) { clearFailure = nil }
            } message: { Text(clearFailure ?? "Existing records were left untouched.") }
            .sheet(isPresented: $showExport) { CSVShareView.shot(contents: environment.historyCSV()) }
        }
    }

    private var historyControls: some View {
        HStack(spacing: 10) {
            Menu {
                Button("All clubs") { environment.historyClubFilter = nil }
                ForEach(environment.activeClubs) { club in
                    Button {
                        environment.historyClubFilter = club.id
                    } label: {
                        HStack {
                            Text(club.displayName)
                            if environment.historyClubFilter == club.id { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                    Text(environment.historyClubFilter.flatMap { id in environment.clubs.first(where: { $0.id == id })?.displayName } ?? "All clubs")
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .opsGlassCapsule()
            }
            .accessibilityLabel("Filter saved shots by club")

            Spacer(minLength: 0)

            Menu {
                NavigationLink { BagDistancesView(environment: environment) } label: { Label("Bag Distances", systemImage: "chart.bar.xaxis") }
                Button { showExport = true } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                Button { environment.requestNewPracticeSession() } label: { Label("New Session", systemImage: "plus.circle") }
                Divider()
                Button("Clear Shots & Diagnostics", role: .destructive) { confirmClear = true }
            } label: {
                Label("More", systemImage: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .opsGlassCapsule()
            }
            .accessibilityLabel("More shot history actions")
        }
    }
}

private struct ShotCardView: View {
    let shot: ShotRecord
    let club: ClubProfile?
    let developerMode: Bool
    let allTime: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        cardContent
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OPSTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(OPSTheme.divider, lineWidth: 1))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Shot, " + clubName + ", " + capturedAtText)
            .accessibilityValue(accessibilityValueText)
            .accessibilityHint("Opens shot details")
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            metrics
            developerBadge
        }
    }

    @ViewBuilder private var developerBadge: some View {
        if developerMode, shot.transport == .simulated {
            Text("Simulation")
                .font(.caption.weight(.semibold)).foregroundStyle(OPSTheme.accent)
        }
    }

    private var accessibilityValueText: String {
        let ballSpeed = metricText(shot.measurements.metrics["metric_1"], metricID: 1)
        let clubSpeed = metricText(shot.measurements.metrics["metric_2"], metricID: 2)
        let flight = SavedShotMetricAdapter.flightMetrics(for: shot)
        let carry = metricSpokenDistance(flight["carry"])
        let total = metricSpokenDistance(flight["total"])
        let spin = metricSpokenText(shot.measurements.metrics["metric_5"], metricID: 5)
        let smash = metricSpokenText(shot.measurements.metrics["metric_3"], metricID: 3)
        return "Carry " + carry + ", total " + total + ", ball speed " + ballSpeed +
            " miles per hour, club speed " + clubSpeed + " miles per hour, spin " + spin +
            " rpm, smash factor " + smash
    }

    private var clubName: String {
        club?.displayName ?? shot.analysisClubSnapshot?.displayName ?? "Unassigned club"
    }

    private var capturedAtText: String {
        shot.capturedAt.formatted(date: allTime ? .abbreviated : .omitted, time: .shortened)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(clubName).font(.title3.weight(.bold))
                Text(capturedAtText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(totalValue)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                Text("yd total")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var metrics: some View {
        PortraitMetricGrid(entries: quickScanEntries, compact: true)
    }

    private var quickScanEntries: [(title: String, metric: MetricValue, metricID: UInt16?)] {
        let flight = SavedShotMetricAdapter.flightMetrics(for: shot)
        let carry = flight["carry"] ?? .absent(unit: "yd", reason: "not_stored", kind: "ESTIMATED")
        return [
            ("Carry", carry, nil),
            metricEntry(id: 2), metricEntry(id: 1), metricEntry(id: 5), metricEntry(id: 3)
        ]
    }

    private var totalValue: String {
        let metric = SavedShotMetricAdapter.flightMetrics(for: shot)["total"]
        guard let metric, metric.present, let value = metric.value, value.isFinite,
              metric.validity != .invalid, metric.validity != .absent else { return "—" }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private func metricEntry(id: UInt16) -> (title: String, metric: MetricValue, metricID: UInt16?) {
        let definition = MetricPresentation.definition(for: id)!
        return (definition.title, shot.measurements.metrics["metric_\(id)"] ?? .absent(unit: definition.unit, reason: "not_reported"), id)
    }

    private func metricSpokenText(_ metric: MetricValue?, metricID: UInt16?) -> String {
        guard let metric else { return "unavailable" }
        let value = metricID.map { MetricPresentation.primaryValue(for: metric, metricID: $0) } ??
            (metric.value.map { String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "—")
        guard metric.present, metric.validity != .invalid, metric.validity != .absent else { return "unavailable" }
        return value
    }

    private func metricSpokenDistance(_ metric: MetricValue?) -> String {
        guard let metric, metric.present, metric.validity != .invalid, metric.validity != .absent else {
            return "unavailable"
        }
        let state = MetricPresentation.stateText(for: metric)
        let provenance = ["Measured", "Derived"].contains(state) ? "" : ", \(state)"
        return "\(metricSpokenText(metric, metricID: nil)) yards\(provenance)"
    }

    private func metricText(_ metric: MetricValue?, metricID: UInt16) -> String {
        guard let metric else { return "—" }
        return MetricPresentation.primaryValue(for: metric, metricID: metricID)
    }
}

struct ClubCorrectionView: View {
    let shot: ShotRecord
    let clubs: [ClubProfile]
    let save: (UUID?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?

    init(shot: ShotRecord, clubs: [ClubProfile], save: @escaping (UUID?) -> Void) {
        self.shot = shot; self.clubs = clubs; self.save = save
        _selected = State(initialValue: shot.clubID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Club", selection: $selected) {
                    Text("Unassigned").tag(UUID?.none)
                    ForEach(clubs.filter(\.isActive)) { Text($0.displayName).tag(Optional($0.id)) }
                }
                Section { Text("Measured values remain unchanged. Only the club association is updated.").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle("Change Club")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(selected) } }
            }
        }
    }
}
