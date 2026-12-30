import Foundation
import Photos
import UIKit

@MainActor
final class RoundSession: ObservableObject {
    @Published var round: GolfRound?
    @Published var history: [GolfRound] = []
    @Published var yardage = YardageFix(front: nil, center: nil, back: nil, accuracyYards: nil, isStale: true, warning: "Waiting for GPS")
    @Published var pendingScore: Int?
    @Published var pendingScoreHole: Int?
    private var scorePrompt = ScorePromptBinder()
    @Published var isRecording = false
    @Published var recordingRemaining: Int = 0
    @Published var glassesStatus = "Glasses idle"
    @Published var hudSleeping = false
    @Published var lastError: String?
    @Published var permissionDenied = false

    let store: RoundStore
    let location = LocationService()
    let speaker = YardageSpeaker()
    let glasses: GlassesBridging
    private var advance: HoleAdvanceEngine
    private var hudSleepTask: Task<Void, Never>?
    private var locationTask: Task<Void, Never>?

    init(store: RoundStore = .applicationSupport(), glasses: GlassesBridging? = nil) {
        self.store = store
        #if targetEnvironment(simulator)
        self.glasses = glasses ?? MockGlassesBridge()
        #else
        self.glasses = glasses ?? DATGlassesBridge()
        #endif
        self.advance = HoleAdvanceEngine()
        self.history = store.loadRounds()
        self.round = store.loadActiveRound()
        if let round {
            advance.manualOverride(to: round.currentHole)
        }
        self.glasses.configure()
        self.glasses.onWake = { [weak self] in self?.wakeHUD() }
        self.glasses.onCaptureGesture = { [weak self] in
            Task { await self?.recordShotClip() }
        }
        self.glasses.onScoreNudge = { [weak self] delta in
            self?.handleGlassesScoreNudge(delta)
        }
        self.glasses.onScoreConfirm = { [weak self] in
            self?.handleGlassesScoreConfirm()
        }
        self.glasses.onScorePrompt = { [weak self] in
            self?.beginScorePromptForCurrentHole()
        }
        startLocationPump()
    }

    var currentHole: HoleGeometry? {
        guard let round else { return nil }
        return round.course.holes.first(where: { $0.number == round.currentHole })
    }

    var toParText: String {
        guard let round else { return "E" }
        return GeoMath.formatToPar(ScoreMath.toPar(scores: round.scores, holes: round.course.holes))
    }

    func startRound(course: CourseDetail, teeId: String) {
        let scores = course.holes.map { HoleScore(hole: $0.number, strokes: nil, putts: nil, fairway: nil, gir: nil) }
        let round = GolfRound(
            id: UUID(),
            course: course,
            teeId: teeId,
            startedAt: Date(),
            endedAt: nil,
            currentHole: 1,
            scores: scores,
            clips: []
        )
        self.round = round
        scorePrompt.clear()
        syncPromptPublished()
        advance = HoleAdvanceEngine(currentHole: 1, holeCount: course.holes.count)
        persist()
        location.start()
        Task { await glasses.connect() }
        wakeHUD()
    }

    func finishRound() {
        guard var round else { return }
        round.endedAt = Date()
        store.upsertHistory(round)
        store.saveActiveRound(nil)
        history = store.loadRounds()
        self.round = nil
        location.stop()
    }

    func setHole(_ number: Int) {
        guard var round else { return }
        let clamped = min(max(number, 1), round.course.holes.count)
        let leaving = round.currentHole
        round.currentHole = clamped
        advance.manualOverride(to: clamped)
        self.round = round
        persist()
        if clamped != leaving, let completed = hole(number: leaving) {
            scorePrompt.beginIfUnscored(hole: completed, existingScore: score(for: leaving))
            syncPromptPublished()
        }
        wakeHUD()
    }

    /// GPS auto-advance entry point. The Par-default prompt binds to hole N, never N+1.
    func applyAutoAdvance(to nextHole: Int) {
        guard var round else { return }
        let completedNumber = round.currentHole
        let clamped = min(max(nextHole, 1), round.course.holes.count)
        guard clamped != completedNumber else { return }
        round.currentHole = clamped
        advance.manualOverride(to: clamped)
        self.round = round
        persist()
        if let completed = hole(number: completedNumber) {
            scorePrompt.beginIfUnscored(hole: completed, existingScore: score(for: completedNumber))
            syncPromptPublished()
        }
        wakeHUD()
    }

    func nudgeScore(_ delta: Int) {
        if !scorePrompt.isActive {
            beginScorePromptForCurrentHole()
        }
        guard let holeNumber = scorePrompt.pendingHole, let hole = hole(number: holeNumber) else { return }
        scorePrompt.nudge(delta, par: hole.par)
        syncPromptPublished()
        wakeHUD()
    }

    func confirmScore() {
        guard let confirmed = scorePrompt.confirm() else {
            guard let hole = currentHole else { return }
            let strokes = score(for: hole.number) ?? hole.par
            updateScore(hole: hole.number) { $0.strokes = strokes }
            persist()
            wakeHUD()
            return
        }
        updateScore(hole: confirmed.hole) { $0.strokes = confirmed.strokes }
        syncPromptPublished()
        persist()
        wakeHUD()
    }

    func beginScorePromptForCurrentHole() {
        guard let hole = currentHole else { return }
        scorePrompt.begin(hole: hole, existingScore: score(for: hole.number))
        syncPromptPublished()
        wakeHUD()
    }

    var stepperValue: Int {
        guard let hole = currentHole else { return 4 }
        return scorePrompt.stepperValue(currentHole: hole, currentScore: score(for: hole.number))
    }

    private func handleGlassesScoreNudge(_ delta: Int) {
        nudgeScore(delta)
    }

    private func handleGlassesScoreConfirm() {
        if scorePrompt.isActive {
            confirmScore()
        } else {
            beginScorePromptForCurrentHole()
        }
    }

    private func hole(number: Int) -> HoleGeometry? {
        round?.course.holes.first(where: { $0.number == number })
    }

    private func syncPromptPublished() {
        pendingScoreHole = scorePrompt.pendingHole
        pendingScore = scorePrompt.pendingStrokes
    }

    func setFairway(_ result: FairwayResult) {
        guard let hole = currentHole else { return }
        updateScore(hole: hole.number) { $0.fairway = result }
        persist()
    }

    func setGir(_ result: GirResult) {
        guard let hole = currentHole else { return }
        updateScore(hole: hole.number) { $0.gir = result }
        persist()
    }

    func setPutts(_ putts: Int) {
        guard let hole = currentHole else { return }
        updateScore(hole: hole.number) { $0.putts = putts }
        persist()
    }

    func score(for hole: Int) -> Int? {
        round?.scores.first(where: { $0.hole == hole })?.strokes
    }

    func speakYardage() {
        guard let hole = currentHole else { return }
        speaker.speakYardage(hole: hole.number, par: hole.par, center: yardage.center, toPar: toParText)
    }

    func recordShotClip() async {
        guard var round, let hole = currentHole, !isRecording else { return }
        isRecording = true
        recordingRemaining = 8
        lastError = nil
        wakeHUD()
        let fileName = "h\(hole.number)-\(UUID().uuidString).mp4"
        let url = store.clipURL(fileName: fileName)
        let countdown = Task {
            for remaining in stride(from: 8, through: 1, by: -1) {
                recordingRemaining = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        do {
            try await glasses.recordShotClip(to: url, seconds: 8, onFrame: nil)
        } catch GlassesBridgeError.permissionDenied {
            permissionDenied = true
            lastError = GlassesBridgeError.permissionDenied.localizedDescription
            try? await SyntheticClipFactory.writeDemoClip(to: url, seconds: 6)
        } catch {
            lastError = error.localizedDescription
            try? await SyntheticClipFactory.writeDemoClip(to: url, seconds: 6)
        }
        countdown.cancel()
        let clip = ShotClip(id: UUID(), hole: hole.number, createdAt: Date(), fileName: fileName, tracerFileName: nil)
        round.clips.insert(clip, at: 0)
        self.round = round
        persist()
        isRecording = false
        recordingRemaining = 0
        glassesStatus = glasses.statusText
    }

    func saveClipToPhotos(_ clip: ShotClip) async {
        let url = store.clipURL(fileName: clip.tracerFileName ?? clip.fileName)
        let isVideo = ["mp4", "mov"].contains(url.pathExtension.lowercased())
        do {
            try await PHPhotoLibrary.shared().performChanges {
                if isVideo {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                } else if let image = UIImage(contentsOfFile: url.path) {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
            }
        } catch {
            lastError = "Photos permission is needed to save this clip."
        }
    }

    func attachTracer(clip: ShotClip, fileName: String) {
        guard var round else { return }
        if let idx = round.clips.firstIndex(where: { $0.id == clip.id }) {
            round.clips[idx].tracerFileName = fileName
            self.round = round
            persist()
        }
    }

    func handleOpenURL(_ url: URL) async {
        await glasses.handleOpenURL(url)
        glassesStatus = glasses.statusText
    }

    func wakeHUD() {
        hudSleeping = false
        hudSleepTask?.cancel()
        Task { await pushHUD() }
        hudSleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.scorePrompt.isActive { return }
            self.hudSleeping = true
            await self.glasses.sleepHUD()
            if self.glasses.supportsDisplay == false {
                // Displayless glasses stay quiet until the golfer asks for a readout.
            }
        }
    }

    private func startLocationPump() {
        location.start()
        locationTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                self.refreshYardage()
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
    }

    private func refreshYardage() {
        guard let hole = currentHole else { return }
        if let sample = location.sample {
            yardage = GeoMath.yardages(
                player: sample.coordinate,
                hole: hole,
                horizontalAccuracyMeters: sample.horizontalAccuracyMeters,
                timestamp: sample.timestamp
            )
            if let next = advance.ingest(sample, holes: round?.course.holes ?? []) {
                applyAutoAdvance(to: next)
            }
        } else if let hole = currentHole {
            // Tee-box preview so the HUD is useful before the first GPS lock.
            yardage = GeoMath.yardages(
                player: hole.tee,
                hole: hole,
                horizontalAccuracyMeters: 4,
                timestamp: Date()
            )
        }
        glassesStatus = glasses.statusText
        if !hudSleeping {
            Task { await pushHUD() }
        }
    }

    private func pushHUD() async {
        if let holeNumber = scorePrompt.pendingHole,
           let strokes = scorePrompt.pendingStrokes,
           let hole = hole(number: holeNumber) {
            await glasses.sendScorePrompt(hole: hole.number, par: hole.par, strokes: strokes)
            return
        }
        guard let hole = currentHole else { return }
        let snapshot = HUDSnapshot(
            hole: hole.number,
            par: hole.par,
            center: yardage.isStale ? "—" : "\(yardage.center ?? 0)",
            back: yardage.isStale ? "Back —" : "Back \(yardage.back ?? 0)",
            front: yardage.isStale ? "Front —" : "Front \(yardage.front ?? 0)",
            toPar: toParText,
            recording: isRecording,
            sleeping: hudSleeping,
            gpsWarning: yardage.isStale
        )
        await glasses.sendHUD(snapshot)
        if glasses.supportsDisplay == false {
            glassesStatus = "Voice fallback · \(glasses.statusText)"
        }
    }

    private func updateScore(hole: Int, mutate: (inout HoleScore) -> Void) {
        guard var round else { return }
        if let idx = round.scores.firstIndex(where: { $0.hole == hole }) {
            mutate(&round.scores[idx])
        }
        self.round = round
    }

    private func persist() {
        store.saveActiveRound(round)
    }
}
