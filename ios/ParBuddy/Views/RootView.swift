import SwiftUI

enum AppTab: Hashable {
    case play
    case stats
    case friends
    case history
    case glasses
}

struct RootView: View {
    @StateObject private var session = RoundSession()
    @StateObject private var intro = OnboardingState()
    @State private var tab: AppTab = .play
    @ObservedObject private var diagnostics = PairingDiagnostics.shared
    @ObservedObject private var social = SocialStore.shared
    @ObservedObject private var groupPlay = GroupPlayController.shared

    var body: some View {
        Group {
            if session.round != nil {
                ActiveRoundView(session: session)
            } else {
                TabView(selection: $tab) {
                    CoursePickerView(session: session, selectedTab: $tab)
                        .tabItem { Label("Play", systemImage: "flag.fill") }
                        .tag(AppTab.play)
                    NavigationStack { StatsDashboardView(session: session) }
                        .tabItem { Label("Stats", systemImage: "chart.line.uptrend.xyaxis") }
                        .tag(AppTab.stats)
                    FriendsView()
                        .tabItem { Label("Friends", systemImage: "person.2.fill") }
                        .badge(social.incomingRequestCount)
                        .tag(AppTab.friends)
                    NavigationStack { HistoryView(session: session, selectedTab: $tab) }
                        .tabItem { Label("History", systemImage: "clock") }
                        .tag(AppTab.history)
                    GlassesHubView(session: session)
                        .tabItem { Label("Glasses", systemImage: "eyeglasses") }
                        .tag(AppTab.glasses)
                }
                .tint(PBTheme.emerald)
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
            }
        }
        .preferredColorScheme(.dark)
        .onOpenURL { url in
            if groupPlay.handleURL(url) {
                return
            }
            if social.handleInviteURL(url) {
                tab = .friends
                return
            }
            Task { await session.handleOpenURL(url) }
        }
        .sheet(isPresented: $groupPlay.showJoinSheet) {
            GroupJoinView()
        }
        .alert("Couldn't connect to your glasses", isPresented: $diagnostics.showFailureAlert, presenting: diagnostics.failure) { _ in
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failure.message + "\n\nOpen Glasses Diagnostics in the Glasses tab or Settings to copy or share a report.")
        }
        .sheet(isPresented: $session.showPairingConfirmation) {
            PairingConfirmationSheet(session: session)
                .presentationDetents([.medium])
        }
        .background {
            Color.clear
                .sheet(isPresented: Binding(
                    get: { intro.isPresented },
                    set: { presented in
                        if !presented { intro.dismiss() }
                    }
                )) {
                    IntroView(state: intro)
                }
        }
        .shakeToSendLogs()
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-UITestResetRound") {
                session.discardActiveRoundForUITests()
            }
            if args.contains("-UITestSimulatedGlasses") {
                session.setGlassesMode(.simulated)
            }
            if args.contains("-UITestSkipIntro") {
                intro.dismiss()
            }
            CrashBreadcrumbReporter.shared.installAndCheckPreviousCrash()
            DiagnosticsUploader.shared.start()
            DiagnosticsUploader.shared.setRoundActive(glassesModeOn: session.round != nil && session.glassesMode != .off)
        }
        .onChange(of: session.round?.id) { _, _ in
            DiagnosticsUploader.shared.setRoundActive(glassesModeOn: session.round != nil && session.glassesMode != .off)
        }
        .onChange(of: session.glassesMode) { _, _ in
            DiagnosticsUploader.shared.setRoundActive(glassesModeOn: session.round != nil && session.glassesMode != .off)
        }
        .task {
            // Give the root view time to appear before presenting the first-launch sheet.
            try? await Task.sleep(nanoseconds: 350_000_000)
            if !Task.isCancelled && !session.showPairingConfirmation {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-UITestShowIntro") {
                    intro.reopen()
                } else if !args.contains("-UITestSkipIntro") {
                    intro.presentIfNeeded()
                }
            }
        }
    }
}

struct PairingConfirmationSheet: View {
    @ObservedObject var session: RoundSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "eyeglasses")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(PBTheme.emerald)
                    .frame(width: 48, height: 48)
                    .background(PBTheme.emerald.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Pair Meta Ray-Ban Glasses")
                        .font(.system(size: 20, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    Text("Meta AI companion app")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                }
            }
            Text("Pairing opens the Meta AI companion app to link your Ray-Ban Display glasses. If Meta AI isn't installed yet, Safari/Chrome will open meta.ai.")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(PBTheme.ivory)
            PrimaryCTA(title: "Continue to Meta AI", icon: "arrow.up.right") {
                Task { await session.confirmPairing() }
                dismiss()
            }
            Button {
                PBHaptics.tap()
                session.useSimulatedGlassesInstead()
                dismiss()
            } label: {
                Text("Use Simulated Glasses Instead")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(PBTheme.interactive, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(PBTheme.hairline, lineWidth: 1)
                    )
            }
            .buttonStyle(PressableButtonStyle())
            Spacer()
        }
        .padding(22)
        .background(PBTheme.canvas.ignoresSafeArea())
    }
}
