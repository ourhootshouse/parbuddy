import SwiftUI
import UIKit

struct GlassesDiagnosticsLink: View {
    @State private var showing = false

    var body: some View {
        Button {
            PBHaptics.tap()
            showing = true
        } label: {
            SettingsRow(icon: "stethoscope", title: "Glasses Diagnostics") {
                Image(systemName: "chevron.right")
                    .foregroundStyle(PBTheme.mute)
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showing) {
            GlassesDiagnosticsView()
        }
    }
}

struct GlassesDiagnosticsView: View {
    @ObservedObject private var diagnostics = PairingDiagnostics.shared
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        UIPasteboard.general.string = diagnostics.report
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy diagnostics", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    ShareLink(item: diagnostics.report, subject: Text("ParBuddy Glasses Diagnostics")) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                } footer: {
                    Text("The report hides the client token and redacts callback tokens.")
                }

                if let failure = diagnostics.failure {
                    Section("Last pairing failure") {
                        Text(failure.message).foregroundStyle(PBTheme.coral)
                        Text(failure.details).font(.caption).textSelection(.enabled)
                    }
                }

                Section("App and connection") {
                    ForEach(Array(diagnostics.summary.enumerated()), id: \.offset) { _, row in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.0).font(.caption).foregroundStyle(.secondary)
                            Text(row.1).textSelection(.enabled)
                        }
                    }
                }

                Section("Devices discovered") {
                    if diagnostics.devices.isEmpty {
                        Text("No devices discovered").foregroundStyle(.secondary)
                    } else {
                        ForEach(diagnostics.devices, id: \.self) { Text($0) }
                    }
                }

                Section("Permissions") {
                    ForEach(diagnostics.permissions.keys.sorted(), id: \.self) { key in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(key).font(.caption).foregroundStyle(.secondary)
                            Text(diagnostics.permissions[key] ?? "")
                        }
                    }
                }

                Section("Pairing log") {
                    if diagnostics.entries.isEmpty {
                        Text("No pairing events recorded").foregroundStyle(.secondary)
                    }
                    ForEach(diagnostics.entries.reversed()) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(PairingDiagnosticsFormat.timestamp(entry.date))
                                .font(.caption2).foregroundStyle(.secondary)
                            Text(entry.message).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                    if !diagnostics.entries.isEmpty {
                        Button("Clear log", role: .destructive) { diagnostics.clearLog() }
                    }
                }
            }
            .navigationTitle("Glasses Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                diagnostics.refreshPhonePermissions()
                NotificationCenter.default.post(name: .parbuddyRefreshGlassesDiagnostics, object: nil)
            }
        }
        .preferredColorScheme(.dark)
    }
}

extension Notification.Name {
    static let parbuddyRefreshGlassesDiagnostics = Notification.Name("parbuddyRefreshGlassesDiagnostics")
}
