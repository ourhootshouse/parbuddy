import Foundation

struct VoiceUndoEntry: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case holeScore(hole: Int, previous: HoleScore?)
        case currentHole(previousHole: Int)
        case shotMarker(id: UUID)
    }

    var description: String
    var kind: Kind
}

extension RoundSession {
    func bindVoiceController() {
        voiceController.onCommand = { [weak self] cmd in
            self?.handleVoiceCommand(cmd)
        }
        speaker.willStart = { [weak self] in
            self?.voiceController.pauseForSpeech()
        }
        speaker.didEnd = { [weak self] in
            guard let self else { return }
            let resumedListening = self.voiceController.resumeAfterSpeech()
            if !resumedListening {
                self.speaker.releasePlaybackSession()
            }
        }
        speaker.audioUsedElsewhere = { [weak self] in
            self?.isRecording ?? false
        }
        voiceController.isSpeechOutputActive = { [weak self] in
            self?.speaker.isSpeaking ?? false
        }
        voiceController.onListenRequested = { [weak self] in
            self?.speaker.stop()
        }
    }

    func setVoiceScoringEnabled(_ enabled: Bool) {
        voiceScoringEnabled = enabled
        if enabled {
            Task { await voiceController.startWakeWordStandby() }
            showHUDToast("Voice ready · Say \"ParBuddy\"")
        } else {
            voiceController.stop()
            showHUDToast("Voice scoring off")
        }
    }

    func triggerPushToTalk() {
        if glassesMode == .simulated && !voiceScoringEnabled {
            voiceScoringEnabled = true
        }
        Task { await voiceController.armPushToTalk() }
        showHUDToast("Listening…")
    }

    func setAutoCapturePOVEnabled(_ enabled: Bool) {
        autoCapturePOVEnabled = enabled
        povAutoCapture.enabled = enabled
        povAutoCapture.reset()
        showHUDToast(enabled ? "Auto POV capture on" : "Auto POV capture off")
    }

    func simulateVoiceCommand(_ transcript: String) {
        voiceController.simulateTranscript(transcript, requireWakePhrase: false)
    }

    func showHUDToast(_ message: String, speakText: String? = nil) {
        hudToast = message
        voiceController.recordFeedback(message)
        refreshPreviewSnapshot()
        wakeHUD()
        if let speakText, voiceAnnouncementsEnabled {
            speaker.speak(speakText)
        }
        hudToastTask?.cancel()
        hudToastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard let self, !Task.isCancelled else { return }
            self.hudToast = nil
            self.refreshPreviewSnapshot()
        }
    }

    func handleVoiceCommand(_ command: VoiceCommand) {
        guard round != nil || command == .speakYardage else {
            showHUDToast("Start a round first", speakText: "Start a round to use voice scoring.")
            return
        }

        switch command {
        case .logScore(let strokes):
            logScoreByVoice(strokes: strokes, label: "\(strokes)")

        case .logRelativeScore(let term):
            guard let hole = currentHole else { return }
            let strokes = term.strokes(forPar: hole.par)
            logScoreByVoice(strokes: strokes, label: "\(term.spokenLabel) (\(strokes))")

        case .logPutts(let putts):
            guard let hole = currentHole else { return }
            let prev = round?.scores.first(where: { $0.hole == hole.number })
            pushUndo(VoiceUndoEntry(description: "\(putts) putts", kind: .holeScore(hole: hole.number, previous: prev)))
            setPutts(putts)
            let word = putts == 1 ? "1 putt" : "\(putts) putts"
            showHUDToast("H\(hole.number) · \(word)", speakText: "Logged \(word) on hole \(hole.number).")

        case .logFairway(let result):
            guard let hole = currentHole else { return }
            let prev = round?.scores.first(where: { $0.hole == hole.number })
            pushUndo(VoiceUndoEntry(description: "fairway \(result.rawValue)", kind: .holeScore(hole: hole.number, previous: prev)))
            setFairway(result)
            let spoken: String
            let hud: String
            switch result {
            case .hit: spoken = "Fairway hit"; hud = "FIR ✓"
            case .left: spoken = "Fairway missed left"; hud = "FIR ← Left"
            case .right: spoken = "Fairway missed right"; hud = "FIR → Right"
            }
            showHUDToast("H\(hole.number) · \(hud)", speakText: "\(spoken) on hole \(hole.number).")

        case .logGir(let result):
            guard let hole = currentHole else { return }
            let prev = round?.scores.first(where: { $0.hole == hole.number })
            pushUndo(VoiceUndoEntry(description: "green \(result.rawValue)", kind: .holeScore(hole: hole.number, previous: prev)))
            setGir(result)
            let spoken = result == .hit ? "Green hit" : "Green missed"
            let hud = result == .hit ? "GIR ✓" : "GIR ✕"
            showHUDToast("H\(hole.number) · \(hud)", speakText: "\(spoken) on hole \(hole.number).")

        case .nextHole:
            guard let prevHole = round?.currentHole else { return }
            pushUndo(VoiceUndoEntry(description: "next hole", kind: .currentHole(previousHole: prevHole)))
            stepHole(1)
            if let now = currentHole {
                showHUDToast("Hole \(now.number) · Par \(now.par)", speakText: "Hole \(now.number), par \(now.par).")
            }

        case .previousHole:
            guard let prevHole = round?.currentHole else { return }
            pushUndo(VoiceUndoEntry(description: "previous hole", kind: .currentHole(previousHole: prevHole)))
            stepHole(-1)
            if let now = currentHole {
                showHUDToast("Hole \(now.number) · Par \(now.par)", speakText: "Back to hole \(now.number), par \(now.par).")
            }

        case .speakYardage:
            speakYardage(force: true)
            if let hole = currentHole, let c = yardage.center {
                showHUDToast("H\(hole.number) · \(c) \(distanceUnit.abbreviation)")
            }

        case .markShot(let club):
            guard var currentRound = round, let hole = currentHole else { return }
            let marker = ShotMarker(
                id: UUID(),
                hole: hole.number,
                club: club,
                coordinate: playerCoordinate,
                createdAt: Date()
            )
            var markers = currentRound.shotMarkers ?? []
            markers.append(marker)
            currentRound.shotMarkers = markers
            self.round = currentRound
            self.activeClub = club
            persist()
            pushUndo(VoiceUndoEntry(description: "shot with \(club)", kind: .shotMarker(id: marker.id)))
            showHUDToast("Marked \(club) · H\(hole.number)", speakText: "Marked shot with \(club).")

        case .recordClip:
            showHUDToast("Recording POV clip…", speakText: "Recording shot clip.")
            Task { await recordPOVShotClip(club: activeClub) }

        case .undo:
            performVoiceUndo()
        }
    }

    private func logScoreByVoice(strokes: Int, label: String) {
        guard let hole = currentHole else { return }
        let prev = round?.scores.first(where: { $0.hole == hole.number })
        pushUndo(VoiceUndoEntry(description: "score \(strokes)", kind: .holeScore(hole: hole.number, previous: prev)))
        updateScore(hole: hole.number) { $0.strokes = strokes }
        persist()
        if let round {
            SocialStore.shared.syncHoleScore(round: round, hole: hole.number, par: hole.par, strokes: strokes)
        }
        showHUDToast("H\(hole.number) · Logged \(strokes)", speakText: "Logged \(label) on hole \(hole.number).")
    }

    private func pushUndo(_ entry: VoiceUndoEntry) {
        voiceUndoStack.append(entry)
        if voiceUndoStack.count > 10 {
            voiceUndoStack.removeFirst(voiceUndoStack.count - 10)
        }
    }

    func performVoiceUndo() {
        guard let last = voiceUndoStack.popLast() else {
            showHUDToast("Nothing to undo", speakText: "Nothing to undo.")
            return
        }
        switch last.kind {
        case .holeScore(let holeNumber, let previous):
            if let previous {
                updateScore(hole: holeNumber) { $0 = previous }
            } else {
                updateScore(hole: holeNumber) {
                    $0.strokes = nil
                    $0.putts = nil
                    $0.fairway = nil
                    $0.gir = nil
                }
            }
            persist()
            showHUDToast("Undid \(last.description)", speakText: "Undid \(last.description).")

        case .currentHole(let previousHole):
            setHole(previousHole)
            showHUDToast("Back to Hole \(previousHole)", speakText: "Back to hole \(previousHole).")

        case .shotMarker(let id):
            if var currentRound = round, var markers = currentRound.shotMarkers {
                markers.removeAll { $0.id == id }
                currentRound.shotMarkers = markers
                self.round = currentRound
                persist()
            }
            showHUDToast("Undid \(last.description)", speakText: "Removed shot marker.")
        }
    }

    /// Records a POV swing clip from the glasses camera (or simulated demo clip in Simulated mode),
    /// respects Meta DAT HFP-before-stream audio ordering, tags it with hole & club, and kicks off POV tracing.
    @discardableResult
    func recordPOVShotClip(club: String? = nil) async -> ShotClip? {
        guard var currentRound = round, let hole = currentHole, !isRecording else { return nil }

        let canUseLive = canRecordWithGlassesCamera
        let canUseSim = (glassesMode == .simulated)
        guard canUseLive || canUseSim else {
            lastError = "Connect Meta Ray-Ban glasses (or turn on Simulated HUD) to record a POV clip."
            return nil
        }

        // Meta DAT audio ordering constraint: settle/suspend HFP before starting camera stream
        if voiceController.state.isActive {
            await voiceController.prepareAudioRouteForCameraStream()
            voiceController.suspendForCameraStream()
        }
        defer {
            voiceController.resumeAfterCameraStream()
        }

        isRecording = true
        recordingRemaining = 6
        lastError = nil
        wakeHUD()

        let fileName = "pov-h\(hole.number)-\(UUID().uuidString).mp4"
        let url = store.clipURL(fileName: fileName)
        let duration: TimeInterval = canUseLive ? 6.0 : 2.2
        let countdown = Task {
            for remaining in stride(from: Int(ceil(duration)), through: 1, by: -1) {
                recordingRemaining = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }

        var recorded = false
        do {
            try await glasses.recordShotClip(to: url, seconds: duration, onFrame: nil)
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
                lastError = "The glasses camera did not save a POV clip."
            }
            return nil
        }

        let taggedClub = club ?? activeClub
        let clip = ShotClip(
            id: UUID(),
            hole: hole.number,
            createdAt: Date(),
            fileName: fileName,
            tracerFileName: nil,
            club: taggedClub,
            source: canUseLive ? .metaGlasses : .simulatorDemo,
            isPOV: true,
            estimatedYards: nil
        )
        currentRound.clips.insert(clip, at: 0)
        self.round = currentRound
        persist()
        showHUDToast("POV clip saved · H\(hole.number)", speakText: "POV clip saved. Tracing shot.")

        // Run POV tracer in background and attach traced output if ready
        Task { [weak self] in
            guard let self else { return }
            if let result = await ShotTracerProcessor.process(video: url, perspective: .pov) {
                let tracedName = "traced-\(clip.id.uuidString).mp4"
                let tracedURL = self.store.clipURL(fileName: tracedName)
                do {
                    try await ShotTracerProcessor.exportTracedVideo(
                        source: url,
                        arc: result.arc,
                        curve: result.curve,
                        to: tracedURL,
                        impactTime: result.impactTime,
                        stabilization: result.stabilization
                    )
                    self.attachTracer(clip: clip, fileName: tracedName)
                    self.showHUDToast("POV trace ready · H\(hole.number)")
                } catch {
                    // Keep raw POV clip; user can manually adjust ball/shape in Shot Clips.
                }
            }
        }

        return clip
    }

    func handlePOVAutoCaptureSample(_ sample: GPSSample) {
        guard autoCapturePOVEnabled, round != nil, !isRecording else { return }
        guard canRecordWithGlassesCamera || glassesMode == .simulated else { return }
        if povAutoCapture.ingest(sample) {
            showHUDToast("Address detected · REC POV", speakText: "Recording POV swing.")
            Task { await recordPOVShotClip(club: activeClub) }
        }
    }
}
