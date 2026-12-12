import Cocoa
import PhotoSignalCore
import SwiftUI

final class PreferenceFields: ObservableObject {
    @Published var key = ""
    @Published var message = ""
    @Published var preview = ""

}

struct PreferencesView: View {
    @ObservedObject var fields = PreferenceFields()

    var body: some View {
        Form {
            Section("Fireworks") {
                SecureField("API key", text: $fields.key)
                    .accessibilityHint("Stored only in your login Keychain")
                Text("Saving a key does not start indexing. Watch and Backfill are controlled by Photo Signal Indexer.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Save to Keychain") {
                    defer { fields.key = "" }
                    do {
                        try FireworksCredential.store(fields.key)
                        fields.message = "Saved to your login Keychain."
                    } catch {
                        fields.message = "Could not save the key. Check its format and Keychain access."
                    }
                }.disabled(fields.key.isEmpty)
            }
            Section("Catalog recovery") {
                Button("Check a backup copy…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    guard panel.runModal() == .OK, let root = panel.url else { return }
                    fields.message = "Checking the copied catalog…"
                    Task {
                        do {
                            let check = try await Task.detached(priority: .utility) {
                                try CatalogInspection(copy: root)
                            }.value
                            fields.message = "Checked \(check.months) months and \(check.assets) assets. \(check.unresolved) reservations need review."
                        } catch {
                            fields.message = "Choose a complete backup folder with a readable catalog and monthly ledgers."
                        }
                    }
                }
            }
            Section("Diagnostics") {
                Text("This report includes the app version and whether local components are present.")
                if !fields.preview.isEmpty {
                    Text(fields.preview).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Button("Save Report…") {
                        let panel = NSSavePanel()
                        panel.nameFieldStringValue = "Photo-Signal-Diagnostics.json"
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        do {
                            try Data(fields.preview.utf8).write(to: url, options: .atomic)
                            fields.message = "Report saved."
                        } catch { fields.message = "Could not save the report." }
                    }
                }
            }
            if !fields.message.isEmpty { Text(fields.message).accessibilityLabel(fields.message) }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 620)
        .onAppear {
            if let data = try? Diagnostics(base: CatalogScan.base).report() {
                fields.preview = String(decoding: data, as: UTF8.self)
            }
        }
        .onDisappear { fields.key = "" }
    }
}
