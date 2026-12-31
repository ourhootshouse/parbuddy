import AVFoundation
import AVKit
import PhotosUI
import SwiftUI
import UIKit

struct ShotGalleryView: View {
    @ObservedObject var session: RoundSession
    @Environment(\.dismiss) private var dismiss
    @State private var selected: ShotClip?
    @State private var showCamera = false
    @State private var showCameraUnavailable = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var importing = false
    @State private var importError: String?
    @State private var showRecap = false

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        captureActions
                        if let round = session.round, !round.clips.isEmpty {
                            Button {
                                PBHaptics.tap()
                                showRecap = true
                            } label: {
                                Label("Build Round Recap Reel (\(round.clips.count) clips)", systemImage: "film.stack")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(PBTheme.ivory)
                                    .frame(maxWidth: .infinity, minHeight: 46)
                            }
                            .buttonStyle(PBSecondaryButtonStyle())
                        }
                        if (session.round?.clips ?? []).isEmpty {
                            EmptyStateCard(
                                icon: "video.fill",
                                title: "No shot clips yet",
                                message: session.isRecording
                                    ? "Recording \(session.recordingRemaining)s from the glasses camera…"
                                    : "Film a slow-mo swing with this iPhone, or import one from Photos, then trace the ball on this phone."
                            )
                        } else {
                            clipGrid
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Shot clips")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("shotGallery.done") } }
            .sheet(item: $selected) { clip in
                ClipDetailView(session: session, clip: clip)
            }
            .sheet(isPresented: $showRecap) {
                if let round = session.round {
                    RoundRecapView(session: session, round: round)
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                SlowMoCameraView { url in
                    showCamera = false
                    guard let url else { return }
                    Task { await ingest(url, kind: .iPhoneCamera) }
                }
                .ignoresSafeArea()
            }
            .alert("Camera unavailable", isPresented: $showCameraUnavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("This device cannot open the iPhone camera. Import a swing from Photos, or try again on a real iPhone.")
            }
            .alert("Could not import swing", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task { await importFromPhotos(item) }
            }
        }
    }

    private var captureActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            PrimaryCTA(title: "Record with iPhone Camera (Slow-Mo)", icon: "camera.fill") {
                if CameraCaptureAvailability.isCameraAvailable {
                    showCamera = true
                } else {
                    showCameraUnavailable = true
                }
            }
            PhotosPicker(selection: $pickerItem, matching: .videos) {
                HStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 16, weight: .bold))
                    Text(importing ? "Importing…" : "Import Swing from Photos")
                        .font(.system(size: 16, weight: .heavy))
                }
                .foregroundStyle(PBTheme.ivory)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(PBTheme.hairline, lineWidth: 1)
                )
            }
            .disabled(importing)
            .buttonStyle(PressableButtonStyle())

            if session.canRecordWithGlassesCamera {
                Button {
                    PBHaptics.confirm()
                    Task {
                        if let clip = await session.recordGlassesShotClip() {
                            selected = clip
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "eyeglasses")
                        Text(session.isRecording ? "Recording \(session.recordingRemaining)s…" : "Meta Glasses Camera")
                            .font(.system(size: 15, weight: .bold))
                    }
                    .foregroundStyle(PBTheme.ivory)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(PBTheme.interactive, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(session.isRecording)
            }

            if session.showsSimulatorDemoClip {
                Button {
                    PBHaptics.tap()
                    Task {
                        if let clip = await session.loadSimulatorDemoClip() {
                            selected = clip
                        }
                    }
                } label: {
                    Text("Load Simulator Demo Clip")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .pbCard()
    }

    private var clipGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ForEach(session.round?.clips ?? []) { clip in
                Button {
                    PBHaptics.tap()
                    selected = clip
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(PBTheme.interactive)
                            .frame(height: 120)
                            .overlay(
                                Image(systemName: "play.circle.fill")
                                    .font(.system(size: 32))
                                    .foregroundStyle(PBTheme.emerald)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(PBTheme.hairline, lineWidth: 1)
                            )
                        Text("Hole \(clip.hole)")
                            .font(.pbNumber(16, weight: .bold))
                            .foregroundStyle(PBTheme.ivory)
                        if clip.tracerFileName != nil {
                            MetaPill(text: "Traced", tint: PBTheme.amber)
                        }
                    }
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
    }

    private func ingest(_ url: URL, kind: ShotCaptureSource) async {
        do {
            let clip = try session.ingestShotVideo(from: url, sourceKind: kind)
            selected = clip
        } catch {
            importError = error.localizedDescription
        }
    }

    private func importFromPhotos(_ item: PhotosPickerItem) async {
        importing = true
        defer {
            importing = false
            pickerItem = nil
        }
        do {
            guard let movie = try await item.loadTransferable(type: MovieFile.self) else {
                importError = "That Photos item is not a video ParBuddy can trace."
                return
            }
            await ingest(movie.url, kind: .photosLibrary)
        } catch {
            importError = error.localizedDescription
        }
    }
}

struct ClipDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: RoundSession
    let clip: ShotClip

    @State private var tracing = false
    @State private var player: AVPlayer?
    @State private var adjusting = false
    @State private var showShapePicker = false
    @State private var poster: UIImage?

    @State private var startHandle = ShotTracerMath.defaultHandles.start
    @State private var apexHandle = ShotTracerMath.defaultHandles.apex
    @State private var landHandle = ShotTracerMath.defaultHandles.land
    @State private var manualLanding: TracePoint?
    @State private var trackedPoints: [TracePoint] = []
    @State private var horizonY: Double = 0.46

    @State private var previewCurve: FlightCurve?
    @State private var previewArc: BezierArc?
    @State private var videoSize: CGSize = .zero
    @State private var tapMode: TapMode = .none
    @State private var statusMessage: String?
    @State private var impactTime: Double = 0
    @State private var stabilization: [StabilizationSample] = []
    @State private var hasTrace = false
    @State private var showShareClip = false

    @State private var shapeConfig: ShotShapeConfig = ShotShapeConfig.loadSaved()

    enum TapMode {
        case none
        case ball
        case landing
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 12) {
                        videoStage
                        if let statusMessage {
                            Text(statusMessage)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PBTheme.amber)
                                .multilineTextAlignment(.center)
                        } else if adjusting {
                            Text("Drag Start, Apex, or Land — or pick your shot shape below.")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PBTheme.amber)
                                .multilineTextAlignment(.center)
                        }
                        if showShapePicker || adjusting || hasTrace {
                            shotShapePickerCard
                        }
                        actionRow
                    }
                    .padding()
                }
            }
            .navigationTitle("Shot Tracer")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() }.accessibilityIdentifier("shotTracer.done") } }
            .sheet(isPresented: $showShareClip) {
                let targetName = currentClip.tracerFileName ?? currentClip.fileName
                let targetURL = session.store.clipURL(fileName: targetName)
                ShareClipSheet(
                    fileURL: targetURL,
                    courseName: session.round?.course.name,
                    defaultHole: currentClip.hole,
                    roundId: session.round?.id
                )
            }
            .onAppear {
                reloadPlayer()
                Task {
                    let url = session.store.clipURL(fileName: clip.fileName)
                    videoSize = await ShotTracerProcessor.orientedVideoSize(url: url)
                    poster = await ShotTracerProcessor.thumbnail(for: url)
                }
            }
        }
    }

    private var videoStage: some View {
        GeometryReader { geo in
            let rect = videoRect(in: geo.size)
            ZStack {
                if (adjusting || tapMode != .none), let poster {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                } else if let player {
                    VideoPlayer(player: player)
                }

                if adjusting {
                    TracerArcCanvas(
                        curve: activeCurveForDisplay,
                        progress: 1,
                        videoRect: rect,
                        offset: .zero
                    )
                    handleLayer(in: rect)
                } else if let curve = previewCurve, hasTrace {
                    // Display-rate (60/120Hz) smooth animated tracer synced directly to AVPlayer time.
                    TimelineView(.animation) { timeline in
                        let time = player?.currentTime().seconds ?? 0
                        let grown = ShotTracerPhysics.flightProgress(
                            elapsed: time - impactTime,
                            flightDuration: curve.flightDuration
                        )
                        let progress = time <= 0.05 ? 1.0 : grown
                        let shift = ShotTracerMath.offset(at: time, samples: stabilization)
                        TracerArcCanvas(
                            curve: curve,
                            progress: progress,
                            videoRect: rect,
                            offset: shift,
                            pulsePhase: timeline.date.timeIntervalSinceReferenceDate
                        )
                    }
                    .allowsHitTesting(false)
                }

                if tapMode != .none {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture(coordinateSpace: .named("tracerStage"))
                                .onEnded { value in
                                    guard let point = TracerCoordinateSpace.normalizedPoint(value.location, in: rect) else { return }
                                    handleStageTap(point)
                                }
                        )
                }
            }
            .coordinateSpace(name: "tracerStage")
        }
        .frame(height: 410)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var shotShapePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Shot Shape")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                Spacer()
                Button {
                    PBHaptics.tap()
                    player?.pause()
                    tapMode = .ball
                    statusMessage = "Tap the golf ball on the frame."
                } label: {
                    Label("Tap Ball", systemImage: "scope")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(tapMode == .ball ? PBTheme.onPrimary : PBTheme.emerald)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            tapMode == .ball ? PBTheme.primaryFill : PBTheme.interactive,
                            in: Capsule()
                        )
                }
                Button {
                    PBHaptics.tap()
                    player?.pause()
                    tapMode = .landing
                    statusMessage = "Optional: tap where the ball landed."
                } label: {
                    Label("Tap Landing", systemImage: "flag.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(tapMode == .landing ? PBTheme.canvas : PBTheme.amber)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            tapMode == .landing ? PBTheme.amber : PBTheme.interactive,
                            in: Capsule()
                        )
                }
            }

            // Shape segmented presets: Draw / Straight / Fade
            HStack(spacing: 6) {
                ForEach(ShotShapePreset.allCases) { preset in
                    let active = shapeConfig.shape == preset
                    Button {
                        PBHaptics.tap()
                        shapeConfig.shape = preset
                        shapeConfig.curveAmount = preset.defaultCurve
                        applyShapeConfig()
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(active ? PBTheme.onPrimary : PBTheme.ivory)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(active ? PBTheme.primaryFill : PBTheme.interactive, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            // Hook <-> Slice curve slider
            VStack(spacing: 2) {
                HStack {
                    Text("Hook")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                    Spacer()
                    Text(curveLabel)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(PBTheme.ivory)
                    Spacer()
                    Text("Slice")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                }
                Slider(value: Binding(
                    get: { shapeConfig.curveAmount },
                    set: { val in
                        shapeConfig.curveAmount = val
                        if val < -0.15 { shapeConfig.shape = .draw }
                        else if val > 0.15 { shapeConfig.shape = .fade }
                        else { shapeConfig.shape = .straight }
                        applyShapeConfig()
                    }
                ), in: -1.0...1.0)
                .tint(PBTheme.emerald)
            }

            // Height presets: Low / Mid / High
            HStack(spacing: 6) {
                Text("Height")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PBTheme.mute)
                ForEach(ShotHeightPreset.allCases) { preset in
                    let active = shapeConfig.height == preset
                    Button {
                        PBHaptics.tap()
                        shapeConfig.height = preset
                        applyShapeConfig()
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(active ? PBTheme.canvas : PBTheme.ivory)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(active ? PBTheme.amber : PBTheme.interactive, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var curveLabel: String {
        let c = shapeConfig.curveAmount
        if abs(c) < 0.12 { return "Straight" }
        let pct = Int(round(abs(c) * 100))
        return c < 0 ? "Draw / Hook \(pct)%" : "Fade / Slice \(pct)%"
    }

    private func videoRect(in size: CGSize) -> TracerVideoRect {
        let content = videoSize.width > 1 && videoSize.height > 1 ? videoSize : size
        return TracerCoordinateSpace.aspectFitRect(content: content, in: size)
    }

    private var aspectRatio: Double {
        videoSize.height > 1 ? Double(videoSize.width / videoSize.height) : (9.0 / 16.0)
    }

    private var actionRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                galleryAction(tracing ? "Tracing…" : "Trace Shot") {
                    Task { await traceAuto() }
                }
                .disabled(tracing)
                galleryAction(adjusting ? "Done Adjusting" : "Adjust Arc") {
                    if adjusting {
                        adjusting = false
                        tapMode = .none
                        statusMessage = nil
                    } else {
                        player?.pause()
                        tapMode = .none
                        adjusting = true
                        showShapePicker = true
                        if previewCurve == nil { applyShapeConfig() }
                        hasTrace = true
                    }
                }
            }
            HStack(spacing: 8) {
                galleryAction("Export Tracer Video") {
                    Task { await exportCurrentTrace() }
                }
                .disabled(tracing)
                galleryAction("Save to Photos") {
                    Task { await session.saveClipToPhotos(currentClip) }
                }
            }
            Button {
                PBHaptics.tap()
                showShareClip = true
            } label: {
                Label("Share with Friends", systemImage: "person.2.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PBTheme.canvas)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(PBTheme.emerald, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(tracing)
        }
    }

    private var currentClip: ShotClip {
        session.round?.clips.first(where: { $0.id == clip.id }) ?? clip
    }

    private var currentArc: BezierArc {
        let handles = ShotTracerMath.normalizedHandles(start: startHandle, apex: apexHandle, land: landHandle)
        return ShotTracerMath.clampedToFrame(
            ShotTracerMath.arcFromManualSeeds(launch: handles.0, apex: handles.1, landing: handles.2)
        )
    }

    private var activeCurveForDisplay: FlightCurve {
        previewCurve ?? FlightCurve.from(arc: currentArc)
    }

    private func handleLayer(in rect: TracerVideoRect) -> some View {
        ZStack {
            dragHandle(title: "Start", point: $startHandle, color: PBTheme.emerald, in: rect)
            dragHandle(title: "Apex", point: $apexHandle, color: PBTheme.amber, in: rect)
            dragHandle(title: "Land", point: $landHandle, color: PBTheme.coral, in: rect)
        }
    }

    private func dragHandle(title: String, point: Binding<TracePoint>, color: Color, in rect: TracerVideoRect) -> some View {
        let mapped = TracerCoordinateSpace.viewPoint(point.wrappedValue, in: rect)
        return VStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 22, height: 22)
                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                .shadow(color: color.opacity(0.9), radius: 10)
            Text(title)
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.55), in: Capsule())
        }
        .position(x: mapped.x, y: mapped.y)
        .gesture(
            DragGesture(coordinateSpace: .named("tracerStage"))
                .onChanged { value in
                    guard let normalized = TracerCoordinateSpace.normalizedPoint(value.location, in: rect, clamp: true) else { return }
                    point.wrappedValue.x = ShotTracerMath.clampHandle(normalized.x)
                    point.wrappedValue.y = ShotTracerMath.clampHandle(normalized.y)
                    let arc = currentArc
                    previewArc = arc
                    previewCurve = FlightCurve.from(arc: arc, flightDuration: previewCurve?.flightDuration ?? 2.8)
                }
        )
        .accessibilityLabel("\(title) arc handle")
    }

    private func galleryAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(PBTheme.onPrimary)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(PBTheme.primaryFill, in: Capsule())
        }
        .buttonStyle(PressableButtonStyle())
    }

    private func reloadPlayer() {
        let url = session.store.clipURL(fileName: clip.fileName)
        player = AVPlayer(url: url)
    }

    private func applyShapeConfig() {
        shapeConfig.save()
        let curve = ShotTracerPhysics.fit(
            ball: startHandle,
            horizonY: horizonY,
            landing: manualLanding,
            trackedPoints: trackedPoints,
            config: shapeConfig,
            aspectRatio: aspectRatio,
            perspective: clip.isPOV == true ? .pov : .downTheLine
        )
        previewCurve = curve
        previewArc = curve.bezierSummary
        apexHandle = curve.apex
        landHandle = curve.end
        hasTrace = true
    }

    private func handleStageTap(_ point: TracePoint) {
        switch tapMode {
        case .ball:
            tapMode = .none
            startHandle = point
            applyShapeConfig()
            showShapePicker = true
            adjusting = true
            statusMessage = "Ball set. Pick shape/height or drag handles, then Export."
        case .landing:
            tapMode = .none
            manualLanding = point
            applyShapeConfig()
            statusMessage = "Landing updated. Tap Export Tracer Video when ready."
        case .none:
            break
        }
    }

    private func traceAuto() async {
        tracing = true
        statusMessage = "Finding ball disappearance & impact…"
        defer { tracing = false }
        let url = session.store.clipURL(fileName: clip.fileName)
        let result = await withTimeout(seconds: 20) {
            await ShotTracerProcessor.process(video: url, config: shapeConfig, perspective: clip.isPOV == true ? .pov : .downTheLine)
        }
        guard let result else {
            await enterManualBallMode(message: "Tracing took too long. Tap the ball and pick shot shape.", addressTime: 0)
            return
        }
        if videoSize == .zero { videoSize = result.videoSize }
        impactTime = result.impactTime
        horizonY = result.horizonY
        trackedPoints = result.trackedPoints
        stabilization = result.stabilization
        startHandle = result.curve.start
        apexHandle = result.curve.apex
        landHandle = result.curve.end
        previewCurve = result.curve
        previewArc = result.arc
        showShapePicker = true

        if result.needsManualBall {
            await enterManualBallMode(
                message: result.message ?? "Tap the ball and pick your shot shape.",
                addressTime: result.addressTime
            )
            return
        }

        hasTrace = true
        tapMode = .none
        adjusting = false
        statusMessage = nil
        await export(curve: result.curve, arc: result.arc)
        await player?.seek(to: .zero)
        player?.play()
    }

    private func enterManualBallMode(message: String, addressTime: Double) async {
        let url = session.store.clipURL(fileName: clip.fileName)
        if let frame = await ShotTracerProcessor.poster(for: url, at: addressTime) {
            poster = frame
        }
        player?.pause()
        tapMode = .ball
        showShapePicker = true
        adjusting = false
        hasTrace = previewCurve != nil
        statusMessage = message
    }

    private func exportCurrentTrace() async {
        let curve = previewCurve ?? FlightCurve.from(arc: currentArc)
        let arc = previewArc ?? curve.bezierSummary
        await export(curve: curve, arc: arc)
    }

    private func export(curve: FlightCurve, arc: BezierArc) async {
        tracing = true
        defer { tracing = false }
        let url = session.store.clipURL(fileName: clip.fileName)
        let name = "tracer-\(clip.id.uuidString).mp4"
        let output = session.store.clipURL(fileName: name)
        do {
            try await ShotTracerProcessor.exportTracedVideo(
                source: url,
                arc: arc,
                curve: curve,
                to: output,
                impactTime: impactTime,
                stabilization: stabilization
            )
            session.attachTracer(clip: clip, fileName: name)
            previewCurve = curve
            previewArc = arc
            hasTrace = true
            adjusting = false
            tapMode = .none
            reloadPlayer()
        } catch {
            session.cleanupDeletedClipExport(clip: clip, fileName: name)
            statusMessage = error.localizedDescription
        }
    }

    private func withTimeout<T: Sendable>(seconds: Double, operation: @escaping @Sendable () async -> T?) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { await operation() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

struct TracerArcCanvas: View {
    let curve: FlightCurve
    var progress: Double = 1
    var videoRect: TracerVideoRect? = nil
    var offset: TraceOffset = .zero
    var pulsePhase: Double = 0

    init(
        curve: FlightCurve,
        progress: Double = 1,
        videoRect: TracerVideoRect? = nil,
        offset: TraceOffset = .zero,
        pulsePhase: Double = 0
    ) {
        self.curve = curve
        self.progress = progress
        self.videoRect = videoRect
        self.offset = offset
        self.pulsePhase = pulsePhase
    }

    init(
        arc: BezierArc,
        progress: Double = 1,
        videoRect: TracerVideoRect? = nil,
        offset: TraceOffset = .zero
    ) {
        self.curve = FlightCurve.from(arc: arc)
        self.progress = progress
        self.videoRect = videoRect
        self.offset = offset
        self.pulsePhase = 0
    }

    var body: some View {
        Canvas { context, size in
            let rect = videoRect ?? TracerVideoRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
            context.withCGContext { cg in
                ShotTracerRenderer.draw(
                    in: cg,
                    curve: curve,
                    rect: rect,
                    progress: progress,
                    offset: offset,
                    pulsePhase: pulsePhase
                )
            }
        }
        .allowsHitTesting(false)
    }
}
