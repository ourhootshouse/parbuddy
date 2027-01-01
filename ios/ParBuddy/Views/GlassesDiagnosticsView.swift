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
    @ObservedObject private var uploader = DiagnosticsUploader.shared
    @ObservedObject private var health = GlassesHealthRecorder.shared
    @State private var sending = false
    @State private var sendResultTitle = ""
    @State private var sendResultMessage = ""
    @State private var showSendResult = false

    var body: some View {
        NavigationStack {
            List {
                Section("Glasses health") {
                  TimelineView(.periodic(from: .now, by: 2)) { _ in
VStack(alignment: .leading, spacing: 8) {
                   if let report = health.currentReport() ?? GlassesHealthRecorder.loadHistory().first {
                        Text("Glasses health: \(report.passed ? "Pass" : "Fail")")
                            .font(.headline)
                            .foregroundStyle(report.passed ? Color.green : Color.red)
                            .accessibilityIdentifier("glassesHealthResult")
                        Text(report.plainEnglish)
                            .font(.footnote)
                            .accessibilityIdentifier("glassesHealthDetails")
                    } else {
                        Text("Glasses health: no round recorded yet")
                            .accessibilityIdentifier("glassesHealthResult")
                   }
}
                  }
                }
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
                    Button {
                        sending = true
                        Task {
                            let result = await uploader.sendNow()
                            sending = false
                            switch result {
                            case .success(let id):
                                sendResultTitle = "Sent to developer"
                                sendResultMessage = "Report ID: \(id)\nShare this ID if you want to point out a specific report."
                            case .failure(let error):
                                sendResultTitle = "Couldn't send"
                                sendResultMessage = "\(error.localizedDescription)\nCheck your internet connection and try again, or use Share to send the report yourself."
                            }
                            showSendResult = true
                        }
                    } label: {
                        if sending {
                            HStack { ProgressView(); Text("Sending…") }
                        } else {
                            Label("Send to developer", systemImage: "paperplane")
                        }
                    }
                    .disabled(sending)
                } footer: {
                    Text("The report hides the client token and redacts callback tokens. “Send to developer” uploads this report so it can be reviewed later. It never includes your location or any photos, videos, or audio.")
                }

                Section("Status checklist") {
                    GlassesStatusChecklistView()
                        .padding(.vertical, 4)
                }

                if let failure = diagnostics.failure {
                    Section("Last pairing failure") {
                        Text(failure.message).foregroundStyle(PBTheme.coral)
                        Text(failure.details).font(.caption).textSelection(.enabled)
                    }
                }

                if diagnostics.inputsPermissionDenied {
                    Section("Glasses controls") {
                        Text("Meta hasn't given ParBuddy permission to read glasses swipes and buttons directly. There is no Allow prompt for this on the iPhone or in Meta AI: the Inputs capability has to be turned on for ParBuddy in the Meta Wearables Developer Center. Until then, use the Prev hole, Score, Next hole, and Voice buttons on the glasses display.")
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
            .alert(sendResultTitle, isPresented: $showSendResult) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(sendResultMessage)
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

/// Settings toggle for automatic diagnostics uploads. On by default.
struct DiagnosticsSharingToggle: View {
    @AppStorage(DiagnosticsUploadPolicy.sharingKey) private var shareDiagnostics = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $shareDiagnostics) {
                HStack(spacing: 12) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(PBTheme.sage)
                        .frame(width: 32, height: 32)
                    Text("Share diagnostics with developer")
                        .font(.system(size: 16, weight: .semibold))
                }
            }
            Text("Automatically sends glasses connection logs (app version, iPhone model, iOS version, glasses status) when something goes wrong, so problems can be debugged later. Never includes your location or any media.")
                .font(.footnote)
                .foregroundStyle(PBTheme.mute)
        }
    }
}
