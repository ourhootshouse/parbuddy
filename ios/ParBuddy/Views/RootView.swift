import SwiftUI

struct RootView: View {
    @StateObject private var session = RoundSession()

    var body: some View {
        Group {
            if session.round != nil {
                ActiveRoundView(session: session)
            } else {
                TabView {
                    CoursePickerView(session: session)
                        .tabItem { Label("Play", systemImage: "flag.fill") }
                    NavigationStack { HistoryView(session: session) }
                        .tabItem { Label("History", systemImage: "clock") }
                    SettingsView(session: session)
                        .tabItem { Label("Glasses", systemImage: "eyeglasses") }
                }
                .tint(PBTheme.emerald)
            }
        }
        .preferredColorScheme(.dark)
        .onOpenURL { url in
            Task { await session.handleOpenURL(url) }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var session: RoundSession

    var body: some View {
        ZStack {
            FairwayBackground()
            VStack(alignment: .leading, spacing: 16) {
                Text("Glasses")
                    .font(.system(size: 32, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                Text(session.glassesStatus)
                    .foregroundStyle(PBTheme.mute)
                Text("The HUD shows hole, par, back/center/front with the same green/yellow/red coding as the iPhone, then sleeps so it stays out of your sightline at address. Wake it with a Neural Band or temple gesture.")
                    .foregroundStyle(PBTheme.ivory)
                Button("Connect glasses") {
                    Task { await session.glasses.connect() }
                }
                .buttonStyle(.borderedProminent)
                .tint(PBTheme.emerald)
                Button("Speak yardage") { session.speakYardage() }
                    .buttonStyle(.bordered)
                if session.permissionDenied {
                    Text("Camera permission was denied. Recording stays off until you allow it. A demo clip can still be traced on this phone.")
                        .foregroundStyle(PBTheme.amber)
                }
                Spacer()
            }
            .padding(18)
        }
    }
}
