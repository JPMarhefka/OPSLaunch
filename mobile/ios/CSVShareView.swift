// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI

struct CSVShareView: View {
    let contents: String
    let fileName: String
    let detail: String
    @Environment(\.dismiss) private var dismiss
    @State private var fileURL: URL?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "tablecells")
                    .font(.system(size: 38)).foregroundStyle(OPSTheme.accent)
                Text("Your CSV snapshot is ready to share.").font(.headline)
                Text(detail)
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let fileURL {
                    ShareLink(item: fileURL, preview: SharePreview(fileName)) {
                        Label("Share CSV", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent)
                } else if let error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                } else {
                    ProgressView("Preparing export…")
                }
            }
            .padding(24)
            .navigationTitle("Export CSV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .task { prepareFile() }
        }
    }

    private func prepareFile() {
        guard fileURL == nil else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent(fileName)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard let data = contents.data(using: .utf8) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: [.atomic])
            fileURL = url
        } catch { self.error = "Could not prepare the CSV file for sharing." }
    }

    static func shot(contents: String) -> Self { Self(contents: contents, fileName: "OPSLaunch-Shots.csv", detail: "The export contains the saved scope currently shown in Shots.") }
    static func diagnostics(contents: String) -> Self { Self(contents: contents, fileName: "OPSLaunch-Diagnostics.csv", detail: "The CSV summarizes captures. Export complete diagnostics JSON for full raw samples.") }
}
