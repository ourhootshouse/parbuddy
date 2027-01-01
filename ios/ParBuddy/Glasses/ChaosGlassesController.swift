import Combine
import Foundation

/// Drives the chaos engine in compressed wall-clock time during a simulated round.
@MainActor
final class ChaosGlassesController: ObservableObject {
    static let shared = ChaosGlassesController()

    @Published private(set) var statusLine = "Chaos glasses idle"
    @Published private(set) var displayShowsYardage = true
    @Published private(set) var longestBlank: Double = 0
    @Published private(set) var scorePromptVisible = false
    @Published private(set) var result: ChaosRunResult?

    private var task: Task<Void, Never>?

    func start(seed: UInt64 = ChaosGlassesSetting.seed(), wallSeconds: Double = 24) {
        stop()
        result = nil
        statusLine = "Chaos glasses running"
        task = Task { [weak self] in
            let engine = ChaosGlassesEngine(seed: seed)
            engine.begin()
            let duration = 600.0
            let steps = 120
            for i in 1...steps {
                try? await Task.sleep(nanoseconds: UInt64(wallSeconds / Double(steps) * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                engine.advancePublic(to: duration * Double(i) / Double(steps))
                self.displayShowsYardage = engine.yardageVisible
                self.longestBlank = engine.longestBlankWhileSessionUp
                self.scorePromptVisible = engine.scorePromptVisible
                self.statusLine = String(format: "Chaos %.0f%%", Double(i) / Double(steps) * 100)
            }
            guard let self, !Task.isCancelled else { return }
            let result = engine.finish()
            self.result = result
            self.longestBlank = result.longestBlankWhileSessionUp
            self.displayShowsYardage = engine.yardageVisible
            self.statusLine = result.health.passed ? "Chaos glasses finished: Pass" : "Chaos glasses finished: Fail"
            GlassesHealthRecorder.shared.adopt(result.health)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
