import Combine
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
    @Published var deletionError: String?
    private var deletedClipIDs = Set<UUID>()
    @Published var permissionDenied = false
    @Published var waypoint: LatLon?
    @Published var playsLike: PlaysLikeAdjustment?
    @Published var recommendedClub: ClubRecommendation?
    @Published var holeHazards: [HazardCallout] = []
    @Published var layupOptions: [LayupOption] = []
    @Published var courseHazards: [CourseHazard] = []
    @Published var weatherConditions: WeatherConditions?
    @Published var activeTrackedShot: TrackedShot?
    @Published var waypointMoved = false
    @Published var glassesMode: GlassesHUDMode {
        didSet {
            if defaults === UserDefaults.standard {
                DiagnosticsUploader.shared.currentGlassesMode = glassesMode
            }
        }
    }
    @Published var voiceAnnouncementsEnabled: Bool
    @Published var hudPreviewVisible = true
    @Published var showPairingConfirmation = false
    @Published var previewSnapshot = HUDSnapshot(
        hole: 7, par: 4, center: "152", back: "▲ 168", front: "▼ 141",
        toPar: "E", recording: false, sleeping: false, gpsWarning: false
    )
    @Published var previewHole = 7
    @Published var hudPreviewMode: HUDPreviewMode = .default
    @Published var voiceScoringEnabled = false
    @Published var autoCapturePOVEnabled = false
    @Published var hudToast: String? = nil
    /// Small note on the phone when the glasses are in display-only mode.
    @Published var glassesControlsNote: String? = nil
    @Published var activeClub: String? = nil

    let voiceController = VoiceScoringController()
    var povAutoCapture = POVAutoCaptureMonitor()
    var voiceUndoStack: [VoiceUndoEntry] = []
    var hudToastTask: Task<Void, Never>?

    let store: RoundStore
    let location = LocationService()
    let speaker = YardageSpeaker()
    private let conditionsAPI = SmartConditionsAPI()
    private var loadedHazardsCourseId: String?
    private var lastConditionsHole: Int?
    private var lastConditionsFetchAt: Date?
    let glasses: GlassesBridging
    private let router: RoutedGlassesBridge?
    private var advance: HoleAdvanceEngine
    private var hudSleepTask: Task<Void, Never>?
    private var locationTask: Task<Void, Never>?
    private let defaults: UserDefaults
    private var speakerSubscription: AnyCancellable?

    init(
        store: RoundStore = .applicationSupport(),
        glasses: GlassesBridging? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.store = store
        self.defaults = defaults
        let storedMode = GlassesHUDMode(rawValue: defaults.string(forKey: Self.glassesModeKey) ?? "") ?? .simulated
        self.glassesMode = storedMode
        self.voiceAnnouncementsEnabled = defaults.object(forKey: Self.voiceKey) as? Bool ?? true
        if let glasses {
            self.glasses = glasses
            self.router = nil
        } else {
            #if targetEnvironment(simulator)
            let live: GlassesBridging = MockGlassesBridge()
            #else
            let live: GlassesBridging = DATGlassesBridge()
            #endif
            let routed = RoutedGlassesBridge(mode: storedMode, live: live)
            self.router = routed
            self.glasses = routed
        }
        self.advance = HoleAdvanceEngine()
        self.history = store.loadRounds()
        self.round = store.loadActiveRound()
        if let round {
            advance = HoleAdvanceEngine(currentHole: round.currentHole, holeCount: round.course.holes.count, holeOrder: round.playedHoles)
            advance.manualOverride(to: round.currentHole)
            applyIdleTimer()
            resetWaypoint()
            glassesMode = round.resolvedSettings.glassesHUDMode
            voiceAnnouncementsEnabled = round.resolvedSettings.voiceYardageAnnouncements
            router?.setMode(glassesMode)
        }
        self.glasses.configure()
        bindGlassesCallbacks()
        if !self.glasses.glassesControlsEnabled {
            glassesControlsNote = "Glasses controls are off. The glasses show distance only; use the phone to score."
        }
        bindVoiceController()
        if defaults === UserDefaults.standard {
            DiagnosticsUploader.shared.currentGlassesMode = glassesMode
        }
        speakerSubscription = speaker.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        if glassesMode == .simulated {
            Task { await self.glasses.connect() }
        }
        startLocationPump()
        refreshPreviewSnapshot()
        bindWatchCallbacks()
        syncExtensions(force: true)
    }

    private static let glassesModeKey = "parbuddy.glassesHUDMode"
    private static let voiceKey = "parbuddy.voiceYardageAnnouncements"

    var glassesConnectionState: GlassesConnectionState {
        switch glassesMode {
        case .off:
            return .offline
        case .simulated:
            return .simulated
        case .live:
            return glasses.isConnected ? .connected : .offline
        }
    }

    var canRecordWithGlassesCamera: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return ShotCapturePolicy.showsMetaGlassesCamera(mode: glassesMode, glassesConnected: glasses.isConnected)
        #endif
    }

    var showsSimulatorDemoClip: Bool {
        #if targetEnvironment(simulator)
        return ShotCapturePolicy.showsSimulatorDemoClip(isSimulator: true)
        #else
        return ShotCapturePolicy.showsSimulatorDemoClip(isSimulator: false)
        #endif
    }

    var defaultRoundSettings: RoundSettings {
        RoundSettings(
            glassesHUDMode: glassesMode,
            voiceYardageAnnouncements: voiceAnnouncementsEnabled
        )
    }

    func bindGlassesCallbacks() {
        glasses.onWake = { [weak self] in self?.wakeHUD() }
        glasses.onCaptureGesture = { [weak self] in
            Task { await self?.recordGlassesShotClip() }
        }
        glasses.onScoreNudge = { [weak self] delta in
            self?.handleGlassesScoreNudge(delta)
        }
        glasses.onScoreConfirm = { [weak self] in
            self?.handleGlassesScoreConfirm()
        }
        glasses.onScorePrompt = { [weak self] in
            self?.beginScorePromptForCurrentHole()
        }
        glasses.onVoiceTrigger = { [weak self] in
            self?.triggerPushToTalk()
        }
        glasses.onHoleStep = { [weak self] delta in
            self?.handleGlassesHoleStep(delta)
        }
        glasses.onSendLogs = { [weak self] in
            self?.sendLogsFromHUD()
        }
        glasses.onControlsModeChange = { [weak self] enabled, automatic in
            self?.glassesControlsModeChanged(enabled: enabled, automatic: automatic)
        }
    }

    /// "Glasses controls (beta)". Off means the glasses only show yardage.
    var glassesControlsEnabled: Bool { glasses.glassesControlsEnabled }

    func setGlassesControlsEnabled(_ enabled: Bool) {
        guard enabled != glasses.glassesControlsEnabled else { return }
        glasses.setGlassesControls(enabled: enabled, reason: "changed in Settings", automatic: false)
        objectWillChange.send()
    }

    private func glassesControlsModeChanged(enabled: Bool, automatic: Bool) {
        objectWillChange.send()
        if automatic, !enabled {
            glassesControlsNote = "Glasses switched to display-only after repeated disconnects. Distance stays on the glasses; use the phone to score."
        } else if enabled {
            glassesControlsNote = nil
        } else {
            glassesControlsNote = "Glasses controls are off. The glasses show distance only; use the phone to score."
        }
    }

    private var lastLoggedGPSDecision: String?
    private var lastGPSLogTime: Date = .distantPast

    func discardActiveRoundForUITests() {
        round = nil
        store.saveActiveRound(nil)
    }

    func sendLogsFromHUD() {
        showHUDToast("Sending logs…")
        Task {
            let result = await DiagnosticsUploader.shared.sendNow(note: "glasses HUD button")
            switch result {
            case .success(let id):
                showHUDToast("Logs sent · \(id)")
            case .failure:
                showHUDToast("Logs queued (offline)")
            }
        }
    }

    private func logGPSDecisionIfNeeded(hole: HoleGeometry, onCourse: Bool, sample: GPSSample?) {
        let now = Date()
        let decision: String
        if let sample {
            let ageSec = max(0, Int(now.timeIntervalSince(sample.timestamp).rounded()))
            let accM = Int(sample.horizontalAccuracyMeters.rounded())
            decision = onCourse
                ? "on-course (hole \(hole.number), fixAge=\(ageSec)s, acc=\(accM)m)"
                : "tee-preview (hole \(hole.number), off-course, fixAge=\(ageSec)s, acc=\(accM)m)"
        } else {
            decision = "tee-preview (hole \(hole.number), no GPS fix)"
        }
        let changed = (lastLoggedGPSDecision?.split(separator: "(").first != decision.split(separator: "(").first)
        if changed || now.timeIntervalSince(lastGPSLogTime) >= 60 {
            lastLoggedGPSDecision = decision
            lastGPSLogTime = now
            PairingDiagnostics.shared.log("GPS decision: \(decision)")
        }
    }

    var currentHole: HoleGeometry? {
        guard let round else { return nil }
        return round.course.holes.first(where: { $0.number == round.currentHole })
    }

    var distanceUnit: DistanceUnit {
        round?.resolvedSettings.distanceUnit ?? .yards
    }

    var usesLiveGPS: Bool {
        guard let hole = currentHole else { return location.sample != nil }
        return !GeoMath.shouldUseTeePreview(sample: location.sample, hole: hole)
    }

    var isTeePreview: Bool {
        currentHole != nil && !usesLiveGPS
    }

    var playerCoordinate: LatLon? {
        guard let hole = currentHole else { return location.sample?.coordinate }
        if usesLiveGPS, let sample = location.sample {
            return sample.coordinate
        }
        return hole.tee
    }

    var targetSplit: TargetSplit? {
        guard let hole = currentHole, let player = playerCoordinate, let waypoint else { return nil }
        return GeoMath.targetSplit(player: player, waypoint: waypoint, pin: hole.green.center, unit: distanceUnit)
    }

    var toParText: String {
        guard let round else { return "E" }
        let holes = round.course.holes.filter { round.playedHoles.contains($0.number) }
        return GeoMath.formatToPar(ScoreMath.toPar(scores: round.scores, holes: holes))
    }

    func startRound(course: CourseDetail, teeId: String) {
        startRound(course: course, setup: RoundSetup(teeId: teeId, settings: defaultRoundSettings))
    }

    func startRound(course: CourseDetail, setup: RoundSetup) {
        let teed = course.applying(teeId: setup.teeId)
        let order = RoundSetup.holeOrder(course: teed, length: setup.length, startingHole: setup.startingHole)
        let startHole = order.first ?? 1
        let scores = teed.holes.map { HoleScore(hole: $0.number, strokes: nil, putts: nil, fairway: nil, gir: nil, penalties: nil) }
        let round = GolfRound(
            id: UUID(),
            course: teed,
            teeId: setup.teeId,
            startedAt: Date(),
            endedAt: nil,
            currentHole: startHole,
            scores: scores,
            clips: [],
            holeOrder: order,
            settings: setup.settings
        )
        self.round = round
        scorePrompt.clear()
        syncPromptPublished()
        advance = HoleAdvanceEngine(currentHole: startHole, holeCount: teed.holes.count, holeOrder: order)
        OfflineCourseManager.shared.cacheCourse(course)
        persist()
        location.start()
        applyIdleTimer()
        resetWaypoint()
        glassesMode = setup.settings.glassesHUDMode
        voiceAnnouncementsEnabled = setup.settings.voiceYardageAnnouncements
        persistGlassesPreferences()
        router?.setMode(glassesMode)
        if glassesMode == .simulated {
            Task { await glasses.connect() }
        } else if glassesMode == .live, !glasses.requiresPairingConfirmation {
            Task { await glasses.connect() }
        }
        activeTrackedShot = nil
        loadedHazardsCourseId = nil
        lastConditionsHole = nil
        refreshYardage()
        refreshPreviewSnapshot()
        wakeHUD()
        Task { await loadSmartCourseData(forceConditions: true) }
        SocialStore.shared.syncRoundStarted(round)
        if glassesMode == .live || (glassesMode == .simulated && ChaosGlassesSetting.isEnabled()) {
            GlassesHealthRecorder.shared.startRound(
                id: round.id.uuidString,
                mode: glassesMode.rawValue,
                chaos: glassesMode == .simulated && ChaosGlassesSetting.isEnabled()
            )
            DiagnosticsUploader.shared.startHealthUploads()
            Task { await GlassesHealthConfig.refresh() }
            if ChaosGlassesSetting.isEnabled(), glassesMode == .simulated {
                ChaosGlassesController.shared.start()
            }
        }
    }

    func finishRound() {
        guard var round else { return }
        if GlassesHealthRecorder.shared.isActive {
            ChaosGlassesController.shared.stop()
            GlassesHealthRecorder.shared.finishRound()
            DiagnosticsUploader.shared.stopHealthUploads()
            Task { await DiagnosticsUploader.shared.uploadHealth(note: "round ended") }
        }
        speaker.stop()
        GroupPlayController.shared.roundFinished(roundId: round.id)
        round.endedAt = Date()
        SocialStore.shared.syncRoundFinished(round)
        store.upsertHistory(round)
        store.saveActiveRound(nil)
        history = store.loadRounds()
        self.round = nil
        waypoint = nil
        waypointMoved = false
        activeTrackedShot = nil
        playsLike = nil
        recommendedClub = nil
        holeHazards = []
        layupOptions = []
        location.stop()
        applyIdleTimer()
        syncExtensions(force: true)
    }

    @discardableResult
    func deleteHistory(ids: Set<UUID>) -> Bool {
        guard !ids.isEmpty else { return true }
        return performHistoryDeletion(ids: ids)
    }

    @discardableResult
    func deleteAllHistory() -> Bool {
        performHistoryDeletion(ids: nil)
    }

    private func performHistoryDeletion(ids: Set<UUID>?) -> Bool {
        let before = store.loadRounds()
        let deleting = before.filter { ids?.contains($0.id) ?? true }
        defer {
            history = store.loadRounds()
            syncExtensions(force: true)
        }
        store.retryPendingDeletionCleanup()
        do {
            let remaining = try store.deleteHistory(ids: ids, activeRound: round)
            let remainingIDs = Set(remaining.map { $0.id })
            for saved in deleting where !remainingIDs.contains(saved.id) {
                deletedClipIDs.formUnion(saved.clips.map { $0.id })
            }
            deletionError = nil
            return true
        } catch {
            let remainingIDs = Set(store.loadRounds().map { $0.id })
            for saved in deleting where !remainingIDs.contains(saved.id) {
                deletedClipIDs.formUnion(saved.clips.map { $0.id })
            }
            deletionError = error.localizedDescription
            return false
        }
    }

    func setHole(_ number: Int) {
        guard var round else { return }
        let order = round.playedHoles
        let clamped: Int
        if order.contains(number) {
            clamped = number
        } else if number < (order.first ?? 1) {
            clamped = order.first ?? 1
        } else {
            clamped = order.last ?? number
        }
        let leaving = round.currentHole
        round.currentHole = clamped
        advance.manualOverride(to: clamped)
        self.round = round
        persist()
        activeTrackedShot = nil
        resetWaypoint()
        if clamped != leaving, let completed = hole(number: leaving) {
            scorePrompt.beginIfUnscored(hole: completed, existingScore: score(for: leaving))
            syncPromptPublished()
        }
        refreshSmartYardages()
        Task { await loadSmartCourseData(forceConditions: true) }
        wakeHUD()
        syncExtensions(force: true)
    }

    /// Glasses swipe right (+1) / left (−1). Works in tee preview, off the course.
    /// Unlike the phone's hole stepper, it doesn't open the score prompt for the hole
    /// just left, so the HUD can confirm the new hole.
    func handleGlassesHoleStep(_ delta: Int) {
        guard let round else {
            showHUDToast("Start a round first")
            return
        }
        let order = round.playedHoles
        guard let idx = order.firstIndex(of: round.currentHole) else { return }
        let next = min(max(idx + delta, 0), order.count - 1)
        if next == idx {
            let edge = delta > 0 ? "Last hole" : "First hole"
            if let hole = currentHole {
                showHUDToast("\(edge) · Hole \(hole.number) · Par \(hole.par)")
            }
            return
        }
        if scorePrompt.isActive {
            scorePrompt.clear()
            syncPromptPublished()
        }
        setHole(order[next])
        // setHole opens the previous hole's score prompt when it is unscored; keep the hole confirmation visible.
        if scorePrompt.isActive {
            scorePrompt.clear()
            syncPromptPublished()
        }
        if let hole = currentHole {
            showHUDToast("Hole \(hole.number) · Par \(hole.par)")
        }
    }

    func stepHole(_ delta: Int) {
        guard let round else { return }
        let order = round.playedHoles
        guard let idx = order.firstIndex(of: round.currentHole) else { return }
        let next = min(max(idx + delta, 0), order.count - 1)
        setHole(order[next])
    }

    /// GPS auto-advance entry point. The Par-default prompt binds to hole N, never N+1.
    func applyAutoAdvance(to nextHole: Int) {
        guard var round else { return }
        let completedNumber = round.currentHole
        let order = round.playedHoles
        let clamped = order.contains(nextHole) ? nextHole : min(max(nextHole, 1), round.course.holes.count)
        guard clamped != completedNumber else { return }
        round.currentHole = clamped
        advance.manualOverride(to: clamped)
        self.round = round
        persist()
        resetWaypoint()
        if let completed = hole(number: completedNumber) {
            scorePrompt.beginIfUnscored(hole: completed, existingScore: score(for: completedNumber))
            syncPromptPublished()
        }
        showHUDToast("Auto-advanced · Hole \(clamped)", speakText: "Hole \(clamped).")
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
            if let round {
                SocialStore.shared.syncHoleScore(round: round, hole: hole.number, par: hole.par, strokes: strokes)
            }
            return
        }
        updateScore(hole: confirmed.hole) { $0.strokes = confirmed.strokes }
        syncPromptPublished()
        persist()
        wakeHUD()
        if let round, let h = hole(number: confirmed.hole) {
            SocialStore.shared.syncHoleScore(round: round, hole: confirmed.hole, par: h.par, strokes: confirmed.strokes)
        }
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

    func setPenalties(_ penalties: Int) {
        guard let hole = currentHole else { return }
        updateScore(hole: hole.number) { $0.penalties = penalties }
        persist()
    }

    func moveWaypoint(to coordinate: LatLon) {
        waypoint = coordinate
        waypointMoved = true
        refreshSmartYardages()
    }

    func resetWaypoint() {
        guard let hole = currentHole, let player = playerCoordinate else {
            waypoint = currentHole?.green.center
            waypointMoved = false
            return
        }
        waypoint = GeoMath.defaultWaypoint(player: player, pin: hole.green.center)
        waypointMoved = false
    }

    func recenterWaypointIfNeeded() {
        if !waypointMoved {
            resetWaypoint()
        }
    }

    func score(for hole: Int) -> Int? {
        round?.scores.first(where: { $0.hole == hole })?.strokes
    }

    func speakYardage(force: Bool = false) {
        guard force || voiceAnnouncementsEnabled else { return }
        guard let hole = currentHole else {
            let p = previewSnapshot
            let digits: (String) -> Int? = { Int($0.filter { $0.isNumber }) }
            speaker.speakNow("Demo preview. " + YardagePhrase(
                hole: p.hole, par: p.par, center: digits(p.center),
                front: digits(p.front), back: digits(p.back)
            ).text())
            return
        }

        // Use the newest GPS reading rather than waiting for the next refresh.
        let unit = distanceUnit
        var fix: YardageFix
        var position: YardagePhrase.Position = .live
        if !GeoMath.shouldUseTeePreview(sample: location.sample, hole: hole), let sample = location.sample {
            fix = GeoMath.yardages(
                player: sample.coordinate, hole: hole,
                horizontalAccuracyMeters: sample.horizontalAccuracyMeters,
                timestamp: sample.timestamp, unit: unit
            )
        } else {
            fix = GeoMath.teePreviewYardages(hole: hole, unit: unit)
            if let sample = location.sample, sample.horizontalAccuracyMeters >= 0,
               GeoMath.isOffCourse(player: sample.coordinate, hole: hole) {
                position = .offCourse
            } else {
                position = .gpsUnavailable
            }
        }

        var phrase = YardagePhrase(
            hole: hole.number, par: hole.par, center: fix.center,
            front: fix.front, back: fix.back,
            toPar: (round?.scores.contains(where: { $0.strokes != nil }) ?? false) ? toParText : nil,
            unit: unit, position: position, isStale: fix.isStale
        )
        if !waypointMoved, let playsLike, playsLike.actualDistance == fix.center, playsLike.unit == unit {
            phrase.playsLike = playsLike.playsLikeDistance
        }
        if let h = holeHazards.first, h.unit == unit {
            let side = h.sideLabel == "L" ? "left" : (h.sideLabel == "R" ? "right" : nil)
            phrase.hazard = YardagePhrase.Hazard(
                kind: h.hazard.kind == .water ? "water" : "a bunker",
                side: side, distance: h.frontDistance
            )
        }
        speaker.speakNow(phrase.text())
    }

    func toggleSpokenYardage() {
        if speaker.isSpeaking {
            speaker.stop()
        } else {
            speakYardage(force: true)
        }
    }

    func setGlassesMode(_ mode: GlassesHUDMode) {
        glassesMode = mode
        persistGlassesPreferences()
        router?.setMode(mode)
        hudPreviewVisible = mode == .simulated
        if var round {
            var settings = round.resolvedSettings
            settings.glassesHUDMode = mode
            round.settings = settings
            self.round = round
            persist()
        }
        if mode == .simulated {
            Task { await glasses.connect() }
        }
        refreshPreviewSnapshot()
        glassesStatus = glasses.statusText
        wakeHUD()
    }

    func setVoiceAnnouncementsEnabled(_ enabled: Bool) {
        voiceAnnouncementsEnabled = enabled
        persistGlassesPreferences()
        if var round {
            var settings = round.resolvedSettings
            settings.voiceYardageAnnouncements = enabled
            round.settings = settings
            self.round = round
            persist()
        }
    }

    func requestPairing() {
        PairingDiagnostics.shared.beginAttempt()
        PairingDiagnostics.shared.log("Register tapped; glasses mode=\(glassesMode)")
        if glasses.requiresPairingConfirmation || glassesMode != .live {
            showPairingConfirmation = true
            return
        }
        Task { await glasses.connect(); glassesStatus = glasses.statusText }
    }

    func confirmPairing() async {
        PairingDiagnostics.shared.log("User confirmed pairing; switching to live glasses")
        showPairingConfirmation = false
        setGlassesMode(.live)
        await glasses.beginRegistration()
        glassesStatus = glasses.statusText
    }

    func useSimulatedGlassesInstead() {
        PairingDiagnostics.shared.log("User chose simulated glasses instead of pairing")
        showPairingConfirmation = false
        setGlassesMode(.simulated)
    }

    func toggleSimulatedGlasses() {
        setGlassesMode(glassesMode == .simulated ? .off : .simulated)
    }

    func cyclePreviewHole() {
        previewHole = previewHole >= 18 ? 1 : previewHole + 1
        previewSnapshot.scorePromptHole = nil
        previewSnapshot.scorePromptPar = nil
        previewSnapshot.scorePromptStrokes = nil
        previewSnapshot.sleeping = false
        refreshPreviewSnapshot()
        wakeHUD()
    }

    func previewScorePrompt() {
        previewSnapshot.sleeping = false
        previewSnapshot.scorePromptHole = currentHole?.number ?? previewHole
        previewSnapshot.scorePromptPar = currentHole?.par ?? 4
        previewSnapshot.scorePromptStrokes = pendingScore ?? currentHole?.par ?? 4
        Task { await glasses.sendScorePrompt(hole: previewSnapshot.scorePromptHole ?? 7, par: previewSnapshot.scorePromptPar ?? 4, strokes: previewSnapshot.scorePromptStrokes ?? 4) }
    }

    func togglePreviewSleep() {
        if hudSleeping || previewSnapshot.sleeping {
            previewSnapshot.sleeping = false
            wakeHUD()
        } else {
            hudSleeping = true
            previewSnapshot.sleeping = true
            Task { await glasses.sleepHUD() }
        }
    }

    func refreshPreviewSnapshot() {
        if let hole = currentHole {
            previewSnapshot = HUDSnapshot(
                hole: hole.number,
                par: hole.par,
                center: (yardage.isStale && !yardage.isTeePreview) ? "—" : "\(yardage.center ?? 0)",
                back: (yardage.isStale && !yardage.isTeePreview) ? "Back —" : "▲ \(yardage.back ?? 0)",
                front: (yardage.isStale && !yardage.isTeePreview) ? "Front —" : "▼ \(yardage.front ?? 0)",
                toPar: toParText,
                recording: isRecording,
                sleeping: hudSleeping,
                gpsWarning: yardage.isStale && !yardage.isTeePreview,
                scorePromptHole: pendingScoreHole,
                scorePromptPar: pendingScoreHole.flatMap { number in self.hole(number: number)?.par },
                scorePromptStrokes: pendingScore,
                unit: distanceUnit,
                toast: hudToast,
                playsLike: playsLike?.hudCompactText,
                recommendedClub: recommendedClub?.primary.club.shortName,
                nextHazard: holeHazards.first?.hudLine
            )
            previewHole = hole.number
            return
        }
        let center = 152 - ((previewHole - 7) * 3)
        previewSnapshot.hole = previewHole
        previewSnapshot.par = previewHole.isMultiple(of: 3) ? 5 : (previewHole.isMultiple(of: 5) ? 3 : 4)
        previewSnapshot.center = "\(max(center, 92))"
        previewSnapshot.back = "▲ \(max(center + 16, 108))"
        previewSnapshot.front = "▼ \(max(center - 11, 81))"
        previewSnapshot.toPar = "E"
        previewSnapshot.recording = false
        previewSnapshot.gpsWarning = false
        previewSnapshot.unit = .yards
    }

    private func persistGlassesPreferences() {
        defaults.set(glassesMode.rawValue, forKey: Self.glassesModeKey)
        defaults.set(voiceAnnouncementsEnabled, forKey: Self.voiceKey)
    }

    /// Records from connected Meta Ray-Ban glasses. Never writes a synthetic placeholder clip.
    func recordGlassesShotClip() async -> ShotClip? {
        guard canRecordWithGlassesCamera else {
            lastError = "Connect Meta Ray-Ban glasses to record from the glasses camera, or film the swing with this iPhone."
            return nil
        }
        guard var round, let hole = currentHole, !isRecording else { return nil }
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
        var recorded = false
        do {
            try await glasses.recordShotClip(to: url, seconds: 8, onFrame: nil)
            recorded = FileManager.default.fileExists(atPath: url.path)
        } catch GlassesBridgeError.permissionDenied {
            permissionDenied = true
            lastError = GlassesBridgeError.permissionDenied.localizedDescription
        } catch {
            lastError = error.localizedDescription
        }
        countdown.cancel()
        isRecording = false
        recordingRemaining = 0
        glassesStatus = glasses.statusText
        guard recorded else {
            try? FileManager.default.removeItem(at: url)
            if lastError == nil {
                lastError = "The glasses camera did not save a swing clip."
            }
            return nil
        }
        let clip = ShotClip(id: UUID(), hole: hole.number, createdAt: Date(), fileName: fileName, tracerFileName: nil)
        round.clips.insert(clip, at: 0)
        self.round = round
        persist()
        return clip
    }

    @discardableResult
    func ingestShotVideo(from source: URL, sourceKind: ShotCaptureSource) throws -> ShotClip {
        guard var round else { throw ShotClipImportError.missingRound }
        let holeNumber = currentHole?.number ?? round.currentHole
        let fileName = ShotClipImport.destinationFileName(hole: holeNumber, source: source)
        let destination = store.clipURL(fileName: fileName)
        try ShotClipImport.copyVideo(from: source, to: destination)
        let clip = ShotClip(id: UUID(), hole: holeNumber, createdAt: Date(), fileName: fileName, tracerFileName: nil)
        round.clips.insert(clip, at: 0)
        self.round = round
        persist()
        lastError = nil
        _ = sourceKind
        return clip
    }

    func loadSimulatorDemoClip() async -> ShotClip? {
        guard showsSimulatorDemoClip else { return nil }
        guard round != nil else {
            lastError = ShotClipImportError.missingRound.localizedDescription
            return nil
        }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("parbuddy-demo-\(UUID().uuidString).mp4")
        do {
            try await SyntheticClipFactory.writeDemoClip(to: temp, seconds: 1.4)
            let clip = try ingestShotVideo(from: temp, sourceKind: .simulatorDemo)
            try? FileManager.default.removeItem(at: temp)
            return clip
        } catch {
            lastError = error.localizedDescription
            return nil
        }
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
        if deletedClipIDs.contains(clip.id) {
            cleanupDeletedClipExport(clip: clip, fileName: fileName)
            return
        }
        guard var round else { return }
        if let idx = round.clips.firstIndex(where: { $0.id == clip.id }) {
            round.clips[idx].tracerFileName = fileName
            self.round = round
            persist()
        }
    }

    func cleanupDeletedClipExport(clip: ShotClip, fileName: String) {
        guard deletedClipIDs.contains(clip.id) else { return }
        store.removeUnreferencedMedia(fileName, activeRound: round)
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
        let unit = distanceUnit
        if usesLiveGPS, let sample = location.sample {
            logGPSDecisionIfNeeded(hole: hole, onCourse: true, sample: sample)
            yardage = GeoMath.yardages(
                player: sample.coordinate,
                hole: hole,
                horizontalAccuracyMeters: sample.horizontalAccuracyMeters,
                timestamp: sample.timestamp,
                unit: unit
            )
            if let next = advance.ingest(sample, holes: round?.course.holes ?? []) {
                applyAutoAdvance(to: next)
            }
            handlePOVAutoCaptureSample(sample)
        } else {
            logGPSDecisionIfNeeded(hole: hole, onCourse: false, sample: location.sample)
            yardage = GeoMath.teePreviewYardages(hole: hole, unit: unit)
        }
        recenterWaypointIfNeeded()
        refreshSmartYardages()
        glassesStatus = glasses.statusText
        refreshPreviewSnapshot()
        if !hudSleeping {
            Task { await pushHUD() }
        }
        if round != nil {
            syncExtensions(force: false)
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
            center: (yardage.isStale && !yardage.isTeePreview) ? "—" : "\(yardage.center ?? 0)",
            back: (yardage.isStale && !yardage.isTeePreview) ? "Back —" : "▲ \(yardage.back ?? 0)",
            front: (yardage.isStale && !yardage.isTeePreview) ? "Front —" : "▼ \(yardage.front ?? 0)",
            toPar: toParText,
            recording: isRecording,
            sleeping: hudSleeping,
            gpsWarning: yardage.isStale && !yardage.isTeePreview,
            unit: distanceUnit,
            toast: hudToast,
            playsLike: playsLike?.hudCompactText,
            recommendedClub: recommendedClub?.primary.club.shortName,
            nextHazard: holeHazards.first?.hudLine
        )
        await glasses.sendHUD(snapshot)
        previewSnapshot = snapshot
    }

    func updateScore(hole: Int, mutate: (inout HoleScore) -> Void) {
        guard var round else { return }
        if let idx = round.scores.firstIndex(where: { $0.hole == hole }) {
            mutate(&round.scores[idx])
        }
        self.round = round
    }

    func persist() {
        store.saveActiveRound(round)
        syncExtensions(force: false)
    }

    private func syncExtensions(force: Bool) {
        LiveActivityManager.shared.sync(round: round, yardage: yardage, history: history, force: force)
        PhoneWatchBridge.shared.pushRound(round, yardage: yardage, force: force)
    }

    private func bindWatchCallbacks() {
        let bridge = PhoneWatchBridge.shared
        bridge.onSaveScore = { [weak self] roundId, holeNumber, strokes, putts in
            self?.applyWatchScore(roundId: roundId, hole: holeNumber, strokes: strokes, putts: putts)
        }
        bridge.onChangeHole = { [weak self] roundId, holeNumber in
            self?.applyWatchHoleChange(roundId: roundId, hole: holeNumber)
        }
        bridge.onRequestSync = { [weak self] in
            self?.syncExtensions(force: true)
        }
    }

    func applyWatchScore(roundId: String, hole: Int, strokes: Int, putts: Int?) {
        guard let round, round.id.uuidString == roundId else { return }
        updateScore(hole: hole) { entry in
            entry.strokes = strokes
            if let putts { entry.putts = putts }
        }
        if let updated = self.round, updated.resolvedSettings.shareLiveWithFriends,
           let h = self.hole(number: hole) {
            SocialStore.shared.syncHoleScore(round: updated, hole: hole, par: h.par, strokes: strokes)
        }
        syncExtensions(force: true)
    }

    func applyWatchHoleChange(roundId: String, hole: Int) {
        guard let round, round.id.uuidString == roundId else { return }
        guard round.currentHole != hole else { return }
        setHole(hole)
    }

    func applyIdleTimer() {
        let keepOn = round?.resolvedSettings.keepScreenOn == true && round != nil
        UIApplication.shared.isIdleTimerDisabled = keepOn
    }

    // MARK: - Smart Yardages, Hazards & Shot Tracking

    var liveTrackedShotDistance: Int? {
        guard let shot = activeTrackedShot, let player = playerCoordinate else { return nil }
        return GeoMath.distance(from: shot.start, to: player, unit: distanceUnit)
    }

    func refreshSmartYardages() {
        guard let hole = currentHole, let player = playerCoordinate else {
            playsLike = nil
            recommendedClub = nil
            holeHazards = []
            layupOptions = []
            return
        }

        let unit = distanceUnit
        let target = waypointMoved ? (waypoint ?? hole.green.center) : hole.green.center
        let conditions = weatherConditions ?? .neutral
        let playerAlt = usesLiveGPS ? location.sample?.altitudeMeters : conditions.playerElevationMeters

        let adj = PlaysLikeMath.calculate(
            origin: player,
            target: target,
            playerAltitudeMeters: playerAlt,
            conditions: conditions,
            unit: unit
        )
        playsLike = adj
        recommendedClub = BagStore.shared.recommendation(for: adj.playsLikeDistance, unit: unit)
        holeHazards = HazardMath.callouts(hazards: courseHazards, player: player, pin: hole.green.center, unit: unit)
        layupOptions = HazardMath.layups(player: player, pin: hole.green.center, unit: unit)
    }

    func loadSmartCourseData(forceConditions: Bool = false) async {
        guard let round, let hole = currentHole, let player = playerCoordinate else { return }

        if loadedHazardsCourseId != round.course.id {
            loadedHazardsCourseId = round.course.id
            let fetched = await conditionsAPI.fetchHazards(near: round.course.location, radiusMeters: 1200)
            if !fetched.isEmpty {
                courseHazards = fetched
                OfflineCourseStore.shared.saveHazards(fetched, courseId: round.course.id)
            } else if let cached = OfflineCourseStore.shared.loadHazards(courseId: round.course.id) {
                // No signal: use the hazards saved with the offline course.
                courseHazards = cached
            } else {
                courseHazards = HazardMath.demoHazards(for: round.course)
            }
            refreshSmartYardages()
        }

        let shouldFetchConditions = forceConditions
            || lastConditionsHole != hole.number
            || lastConditionsFetchAt.map { Date().timeIntervalSince($0) > 300 } ?? true

        if shouldFetchConditions {
            lastConditionsHole = hole.number
            lastConditionsFetchAt = Date()
            if let fetched = await conditionsAPI.fetchConditions(player: player, green: hole.green.center) {
                weatherConditions = fetched
                refreshSmartYardages()
                refreshPreviewSnapshot()
                if !hudSleeping {
                    await pushHUD()
                }
            }
        }
    }

    func markShot(club: GolfClub) {
        guard let round, let hole = currentHole, let player = playerCoordinate else { return }
        if var previous = activeTrackedShot, previous.hole == hole.number {
            let distYards = GeoMath.yards(from: previous.start, to: player)
            if distYards >= 10 {
                previous.end = player
                previous.distanceYards = distYards
                BagStore.shared.recordShot(previous)
            }
        }
        let shot = TrackedShot(
            id: UUID(),
            roundId: round.id,
            hole: hole.number,
            clubId: club.id,
            clubName: club.name,
            clubShortName: club.shortName,
            start: player,
            end: nil,
            distanceYards: nil,
            timestamp: Date()
        )
        activeTrackedShot = shot
    }

    func completeTrackedShot() {
        guard var shot = activeTrackedShot, let player = playerCoordinate else { return }
        let distYards = GeoMath.yards(from: shot.start, to: player)
        shot.end = player
        shot.distanceYards = max(1, distYards)
        BagStore.shared.recordShot(shot)
        activeTrackedShot = nil
        refreshSmartYardages()
    }

    func cancelTrackedShot() {
        activeTrackedShot = nil
    }
}
