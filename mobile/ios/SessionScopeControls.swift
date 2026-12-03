// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import OPSLaunchCore

struct SessionScopeControls: View {
    @ObservedObject var environment: AppEnvironment
    @State private var showingSessionSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("History scope", selection: Binding<PracticeHistoryScope>(
                get: { environment.historyScope },
                set: { environment.setHistoryScope($0) })) {
                Text("Session").tag(PracticeHistoryScope.session(environment.lastHistorySessionID))
                Text("All Time").tag(PracticeHistoryScope.allTime)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("History scope")

            if case .session = environment.historyScope {
                Button {
                    showingSessionSheet = true
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(environment.selectedHistorySession.map(mainSessionTitle) ?? "Select a saved session")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if let session = environment.selectedHistorySession {
                                Text(sessionSubtitle(session))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .opsGlassCapsule()
                }
                .accessibilityLabel("Saved practice session")
                .accessibilityValue(environment.selectedHistorySession.map(sessionAccessibilityValue) ?? "No saved session")
                .sheet(isPresented: $showingSessionSheet) {
                    SessionPickerSheet(environment: environment) {
                        showingSessionSheet = false
                    }
                }
            } else {
                Text("All saved sessions")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Showing all saved sessions")
            }
        }
    }

    private func sessionTitle(_ session: PracticeSession) -> String {
        if session.id == environment.activeSessionID { return "Current recording" }
        return sessionDateText(session)
    }

    /// The compact control shows the selected recording's date/start. The
    /// picker itself retains the explicit "Current recording" section label.
    private func mainSessionTitle(_ session: PracticeSession) -> String {
        sessionDisplayTitle(session, includeCurrentLabel: false)
    }

    private func sessionSubtitle(_ session: PracticeSession) -> String {
        shotCount(session)
    }

    private func sessionAccessibilityValue(_ session: PracticeSession) -> String {
        var labels: [String] = []
        if session.id == environment.activeSessionID { labels.append("Current recording") }
        if let name = normalizedName(session) { labels.append(name) }
        labels.append(sessionDateText(session))
        labels.append(shotCount(session))
        return labels.joined(separator: ", ")
    }

    private func normalizedName(_ session: PracticeSession) -> String? {
        guard let name = session.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    private func sessionDisplayTitle(_ session: PracticeSession, includeCurrentLabel: Bool) -> String {
        if let name = normalizedName(session) { return name }
        if includeCurrentLabel && session.id == environment.activeSessionID { return "Current recording" }
        return sessionDateText(session)
    }

    private func sessionDateText(_ session: PracticeSession) -> String {
        let date = session.startedAt.formatted(date: .abbreviated, time: .omitted)
        let time = session.startedAt.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(session.startedAt) {
            return "Today · \(date) · \(time)"
        }
        return "\(date) · \(time)"
    }

    private func shotCount(_ session: PracticeSession) -> String {
        let count = environment.shots.filter { $0.sessionID == session.id }.count
        return "\(count) shot" + (count == 1 ? "" : "s")
    }
}

private struct SessionPickerSheet: View {
    @ObservedObject var environment: AppEnvironment
    let dismiss: () -> Void
    @State private var renameSessionID: UUID?
    @State private var renameText = ""
    @State private var deleteSessionID: UUID?

    private var activeSession: PracticeSession? {
        guard let id = environment.activeSessionID else { return nil }
        return environment.historySessions.first(where: { $0.id == id })
    }

    private var savedSessions: [PracticeSession] {
        environment.historySessions.filter { $0.id != environment.activeSessionID }
    }

    var body: some View {
        NavigationStack {
            List {
                if let persistenceError = environment.persistenceError {
                    Section("Storage") {
                        Label(persistenceError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                if let activeSession {
                    Section("Current recording") {
                        sessionButton(activeSession)
                    }
                }
                Section("Saved sessions") {
                    if savedSessions.isEmpty {
                        Text("No other saved sessions")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(savedSessions) { session in
                            sessionButton(session)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Select Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: dismiss)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .alert("Rename Session", isPresented: Binding(
            get: { renameSessionID != nil },
            set: { if !$0 { renameSessionID = nil } })) {
                TextField("Session name", text: $renameText)
                Button("Cancel", role: .cancel) { renameSessionID = nil }
                Button("Save") {
                    if let id = renameSessionID { environment.renamePracticeSession(id, name: renameText) }
                    renameSessionID = nil
                }
            } message: {
                Text("Leave blank to use the session date.")
            }
        .alert("Delete Session?", isPresented: Binding(
            get: { deleteSessionID != nil },
            set: { if !$0 { deleteSessionID = nil } })) {
                Button("Cancel", role: .cancel) { deleteSessionID = nil }
                Button("Delete", role: .destructive) {
                    if let id = deleteSessionID { _ = environment.deletePracticeSession(id) }
                    deleteSessionID = nil
                }
            } message: {
                Text(deleteConfirmationMessage)
            }
    }

    private func sessionButton(_ session: PracticeSession) -> some View {
        HStack(spacing: 12) {
            Button {
                environment.setHistorySession(session.id)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayTitle(session))
                            .font(.body.weight(.semibold))
                        Text(sessionDateText(session) + " · " + countLabel(session))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if environment.selectedHistorySession?.id == session.id {
                        Image(systemName: "checkmark")
                            .font(.body.weight(.bold))
                            .foregroundStyle(OPSTheme.accent)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityTitle(session))
            .accessibilityValue(countLabel(session) + (environment.selectedHistorySession?.id == session.id ? ", selected" : ""))

            Menu {
                Button("Rename Session") {
                    renameText = session.name ?? ""
                    renameSessionID = session.id
                }
                Button("Delete Session", role: .destructive) {
                    deleteSessionID = session.id
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Session actions for \(displayTitle(session))")
        }
    }

    private func countLabel(_ session: PracticeSession) -> String {
        let count = environment.shots.filter { $0.sessionID == session.id }.count
        return "\(count) shot" + (count == 1 ? "" : "s")
    }

    private func sessionDateText(_ session: PracticeSession) -> String {
        let date = session.startedAt.formatted(date: .abbreviated, time: .omitted)
        let time = session.startedAt.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(session.startedAt) { return "Today · \(date) · \(time)" }
        return "\(date) · \(time)"
    }

    private func displayTitle(_ session: PracticeSession) -> String {
        if let name = session.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return session.id == environment.activeSessionID ? "Current recording" : sessionDateText(session)
    }

    private func accessibilityTitle(_ session: PracticeSession) -> String {
        let current = session.id == environment.activeSessionID ? "Current recording, " : ""
        return current + displayTitle(session) + ", " + sessionDateText(session)
    }

    private var deleteConfirmationMessage: String {
        guard let id = deleteSessionID,
              let session = environment.historySessions.first(where: { $0.id == id }) else {
            return "This removes the session and its shots from history and analytics."
        }
        let count = Set(environment.shots.filter { $0.sessionID == id }.map(\.id))
            .union(environment.unsavedShots.filter { $0.sessionID == id }.map(\.id)).count
        return "Delete \(displayTitle(session)) and its \(count) shot\(count == 1 ? "" : "s") from history and analytics?"
    }
}
