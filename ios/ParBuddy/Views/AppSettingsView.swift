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
                            GlassesDiagnosticsLink()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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
