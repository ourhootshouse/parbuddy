import SwiftUI

struct AppSettingsButton: View {
    @ObservedObject var session: RoundSession
    @State private var showing = false

    var body: some View {
        Button {
            PBHaptics.tap()
            showing = true
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(PBTheme.sage)
                .frame(width: 44, height: 44)
                .background(PBTheme.secondaryFill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .sheet(isPresented: $showing) {
            NavigationStack {
                ZStack {
                    FairwayBackground()
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            AppDataSettingsCard(session: session)
                            SendLogsNowButton(source: "settings")
                            GlassesDiagnosticsLink()
                                .padding(16)
                                .pbCard()
                            DiagnosticsSharingToggle()
                                .padding(16)
                                .pbCard()
                            GlassesControlsToggle(session: session)
                                .padding(16)
                                .pbCard()
                        }
                        .padding(18)
                    }
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showing = false }
                    }
                }
            }
            .preferredColorScheme(.dark)
            .tint(PBTheme.sage)
        }
    }
}

struct AppDataSettingsCard: View {
    @ObservedObject var session: RoundSession
    @ObservedObject private var offlineManager = OfflineCourseManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink {
                DownloadedCoursesView()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(PBTheme.sage)
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Downloaded Courses")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(PBTheme.ivory)
                        Text(offlineManager.records.isEmpty
                             ? "Save courses for no-signal play"
                             : "\(offlineManager.records.count) saved · \(offlineManager.formattedTotalSize)")
                            .font(.footnote)
                            .foregroundStyle(PBTheme.mute)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()
            ShowIntroAgainButton()
            Divider()
            DeleteAllHistoryButton(session: session)
        }
        .padding(16)
        .pbCard()
    }
}

struct DeleteAllHistoryButton: View {
    @ObservedObject var session: RoundSession
    @State private var confirming = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(role: .destructive) {
                PBHaptics.tap()
                confirming = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "trash")
                        .frame(width: 32, height: 32)
                    Text("Delete all history")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(PBTheme.coral)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(session.history.isEmpty)
            .opacity(session.history.isEmpty ? 0.45 : 1)

            Text("Removes saved rounds and their clips from this iPhone.")
                .font(.footnote)
                .foregroundStyle(PBTheme.mute)
        }
        .alert("Delete all history?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete all", role: .destructive) {
                if !session.deleteAllHistory() {
                    errorMessage = session.deletionError
                }
            }
        } message: {
            Text("All saved rounds and their clips will be permanently deleted from this iPhone. Your current round and copies saved to Photos will not be deleted.")
        }
        .historyDeletionErrorAlert(message: $errorMessage)
    }
}

private struct HistoryDeletionErrorAlert: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content.alert(
            "History deletion",
            isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )
        ) {
            Button("OK", role: .cancel) { message = nil }
        } message: {
            Text(message ?? "")
        }
    }
}

extension View {
    func historyDeletionErrorAlert(message: Binding<String?>) -> some View {
        modifier(HistoryDeletionErrorAlert(message: message))
    }
}


/// "Glasses controls (beta)": off keeps the glasses display-only (yardage HUD, phone controls).
struct GlassesControlsToggle: View {
    @ObservedObject var session: RoundSession

    var body: some View {
        Toggle(isOn: Binding(
            get: { session.glassesControlsEnabled },
            set: { session.setGlassesControlsEnabled($0) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Glasses controls (beta)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PBTheme.ivory)
                Text(session.glassesControlsEnabled
                     ? "Use the glasses and Neural Band to change holes and enter scores."
                     : "Off: the glasses only show distance. Score and change holes on the phone.")
                    .font(.footnote)
                    .foregroundStyle(PBTheme.mute)
            }
        }
        .accessibilityIdentifier("glassesControlsToggle")
    }
}
