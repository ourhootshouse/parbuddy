import Combine
import Foundation
import SwiftUI
import UIKit

struct AppVersionConfig: Codable, Equatable {
    let min_build: Int
    let testflight_url: String?
    let testflight_app_url: String?
}

enum AppVersionPolicy {
    static let defaultAppURL = URL(string: "itms-beta://")!
    static let defaultWebURL = URL(string: "https://testflight.apple.com")!

    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    static func requiresUpdate(currentBuild: String, minBuild: Int) -> Bool {
        guard minBuild > 0, let current = Int(currentBuild.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return current < minBuild
    }

    /// Invalid or unsuccessful responses never require an update.
    static func blockingConfig(data: Data, statusCode: Int, currentBuild: String) -> AppVersionConfig? {
        guard (200..<300).contains(statusCode),
              let config = try? JSONDecoder().decode(AppVersionConfig.self, from: data),
              requiresUpdate(currentBuild: currentBuild, minBuild: config.min_build) else {
            return nil
        }
        return config
    }

    static func appURL(for config: AppVersionConfig?) -> URL {
        if let raw = config?.testflight_app_url, let url = URL(string: raw),
           url.scheme?.lowercased() == "itms-beta" {
            return url
        }
        return defaultAppURL
    }

    static func webURL(for config: AppVersionConfig?) -> URL {
        if let raw = config?.testflight_url, let url = URL(string: raw),
           url.scheme?.lowercased() == "https", url.host?.lowercased() == "testflight.apple.com" {
            return url
        }
        return defaultWebURL
    }

    @MainActor
    static func openTestFlight(_ config: AppVersionConfig?, open: @escaping (URL, @escaping (Bool) -> Void) -> Void) {
        let fallback = webURL(for: config)
        open(appURL(for: config)) { success in
            if !success {
                open(fallback) { _ in }
            }
        }
    }
}

@MainActor
final class AppVersionGate: ObservableObject {
    static let shared = AppVersionGate()

    @Published private(set) var requiredConfig: AppVersionConfig?
    private let currentBuild: String
    private let fetch: () async throws -> (Data, Int)
    private let presentsWindow: Bool
    private var generation = 0
    private var window: UIWindow?
    private weak var previousWindow: UIWindow?

    init(
        currentBuild: String = AppVersionPolicy.currentBuild,
        presentsWindow: Bool = true,
        fetch: (() async throws -> (Data, Int))? = nil
    ) {
        self.currentBuild = currentBuild
        self.presentsWindow = presentsWindow
        self.fetch = fetch ?? {
            var request = URLRequest(url: CourseAPI.defaultBaseURL.appendingPathComponent("v1/config"))
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.timeoutInterval = 8
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (data, http.statusCode)
        }
    }

    func check() async {
        // UI tests launch a debug build whose build number is below the production minimum.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-UITest") }) {
            requiredConfig = nil
            return
        }
        generation += 1
        let current = generation
        let result: AppVersionConfig?
        do {
            let (data, status) = try await fetch()
            result = AppVersionPolicy.blockingConfig(data: data, statusCode: status, currentBuild: currentBuild)
        } catch {
            // Offline or failed checks never block the app.
            result = nil
        }
        guard current == generation else { return }
        requiredConfig = result
        if presentsWindow { updateWindow() }
    }

    /// A separate window also covers any sheet or full-screen view that is already open.
    func updateWindow() {
        guard presentsWindow else { return }
        guard requiredConfig != nil else {
            if let window {
                window.isHidden = true
                window.rootViewController = nil
                self.window = nil
                previousWindow?.makeKeyAndVisible()
            }
            return
        }
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
                ?? scenes.first(where: { $0.activationState == .foregroundInactive }) else { return }
        previousWindow = scene.windows.first(where: { $0.isKeyWindow })
        scene.windows.forEach { $0.endEditing(true) }
        let gateWindow = UIWindow(windowScene: scene)
        gateWindow.windowLevel = .alert + 1
        gateWindow.overrideUserInterfaceStyle = .dark
        let controller = UIHostingController(rootView: UpdateRequiredView(gate: self))
        controller.view.accessibilityViewIsModal = true
        gateWindow.rootViewController = controller
        window = gateWindow
        gateWindow.makeKeyAndVisible()
    }
}

struct UpdateGateContainer<Content: View>: View {
    @ObservedObject private var gate = AppVersionGate.shared
    @Environment(\.scenePhase) private var scenePhase
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ZStack {
            content
                .accessibilityHidden(gate.requiredConfig != nil)
                .allowsHitTesting(gate.requiredConfig == nil)
            if gate.requiredConfig != nil {
                UpdateRequiredView(gate: gate)
                    .zIndex(1)
            }
        }
        .task { await gate.check() }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if newPhase == .active && oldPhase != .active {
                gate.updateWindow()
                Task { await gate.check() }
            }
        }
    }
}

struct UpdateRequiredView: View {
    @ObservedObject var gate: AppVersionGate

    var body: some View {
        ZStack {
            FairwayBackground()
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "arrow.down.app.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(PBTheme.sage)
                        .accessibilityHidden(true)
                    Text("Update required")
                        .font(.system(size: 30, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                        .accessibilityIdentifier("updateRequired.title")
                    Text("This version of ParBuddy is no longer supported. Open TestFlight and update to the latest version to continue.")
                        .font(.body)
                        .foregroundStyle(PBTheme.ivory)
                        .multilineTextAlignment(.center)
                    if let config = gate.requiredConfig {
                        Text("Installed build \(AppVersionPolicy.currentBuild) · Required build \(config.min_build)")
                            .font(.footnote)
                            .foregroundStyle(PBTheme.mute)
                            .multilineTextAlignment(.center)
                    }
                    Button {
                        AppVersionPolicy.openTestFlight(gate.requiredConfig) { url, completion in
                            UIApplication.shared.open(url, options: [:], completionHandler: completion)
                        }
                    } label: {
                        Text("Open TestFlight")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PBTheme.sage)
                    .accessibilityIdentifier("updateRequired.openTestFlight")

                    SendLogsNowButton(source: "update required")
                        .padding(16)
                        .pbCard()
                }
                .padding(28)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(.top, 100)
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(true)
        .accessibilityAction(.escape) {}
    }
}
