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

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        captureActions
                        if (session.round?.clips ?? []).isEmpty {
                            EmptyStateCard(
                                icon: "video.fill",
                                title: "No shot clips yet",
                                message: session.isRecording
                                    ? "Recording \(session.recordingRemaining)s from the glasses camera…"
                                    : "Film a real swing with this iPhone, or import one from Photos, then trace the ball on this phone."
                            )
                        } else {
                            clipGrid
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Shot clips")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $selected) { clip in
                ClipDetailView(session: session, clip: clip)
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraMoviePicker { url in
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
            PrimaryCTA(title: "Record with iPhone Camera", icon: "camera.fill") {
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
    @ObservedObject var session: RoundSession
    let clip: ShotClip
    @State private var tracing = false
    @State private var player: AVPlayer?
    @State private var adjusting = false
    @State private var poster: UIImage?
    @State private var startHandle = ShotTracerMath.defaultHandles.start
    @State private var apexHandle = ShotTracerMath.defaultHandles.apex
    @State private var landHandle = ShotTracerMath.defaultHandles.land
    @State private var previewArc: BezierArc?
    @State private var videoSize: CGSize = .zero
    @State private var awaitingBallTap = false
    @State private var statusMessage: String?
    @State private var impactTime: Double = 0
    @State private var stabilization: [StabilizationSample] = []
    @State private var hasTrace = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 14) {
                    videoStage
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PBTheme.amber)
                            .multilineTextAlignment(.center)
                    } else if adjusting {
                        Text("Drag Start, Apex, and Land onto the swing, then export the tracer.")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PBTheme.amber)
                            .multilineTextAlignment(.center)
                    }
                    actionRow
                    Spacer()
                }
                .padding()
            }
            .navigationTitle("Shot Tracer")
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
                if (adjusting || awaitingBallTap), let poster {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geo.size.width, height: geo.size.height)
                } else if let player {
                    VideoPlayer(player: player)
                }
                if adjusting {
                    TracerArcCanvas(arc: currentArc, progress: 1, videoRect: rect, offset: .zero)
                    handleLayer(in: rect)
                } else if let previewArc, hasTrace {
                    TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { _ in
                        let time = player?.currentTime().seconds ?? 0
                        let grown = ShotTracerMath.growthProgress(time: time, impact: impactTime)
                        // Before playback starts, show the full arc so the result is visible immediately.
                        let progress = time <= 0.05 ? 1 : grown
                        let shift = ShotTracerMath.offset(at: time, samples: stabilization)
                        TracerArcCanvas(
                            arc: previewArc,
                            progress: progress,
                            videoRect: rect,
                            offset: shift
                        )
                    }
                    .allowsHitTesting(false)
                }
                if awaitingBallTap {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            SpatialTapGesture(coordinateSpace: .named("tracerStage"))
                                .onEnded { value in
                                    guard let point = TracerCoordinateSpace.normalizedPoint(value.location, in: rect) else { return }
                                    applyBallTap(point)
                                }
                        )
                }
            }
            .coordinateSpace(name: "tracerStage")
        }
        .frame(height: 420)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func videoRect(in size: CGSize) -> TracerVideoRect {
        let content = videoSize.width > 1 && videoSize.height > 1 ? videoSize : size
        return TracerCoordinateSpace.aspectFitRect(content: content, in: size)
    }

    private var actionRow: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                galleryAction(tracing ? "Tracing…" : "Trace Shot") {
                    Task { await traceAuto() }
                }
                .disabled(tracing)
                galleryAction(adjusting ? "Adjusting…" : "Adjust Arc") {
                    player?.pause()
                    awaitingBallTap = false
                    adjusting = true
                    previewArc = currentArc
                    hasTrace = true
                }
            }
            HStack(spacing: 8) {
                galleryAction("Export Tracer Video") {
                    Task { await exportManualArc() }
                }
                .disabled(tracing)
                galleryAction("Save to Photos") {
                    Task { await session.saveClipToPhotos(currentClip) }
                }
            }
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
                    previewArc = currentArc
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
                .foregroundStyle(PBTheme.canvas)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(PBTheme.emerald, in: Capsule())
        }
        .buttonStyle(PressableButtonStyle())
    }

    private func reloadPlayer() {
        // Always preview the original swing and draw the tracer on top, so the
        // overlay, export, and saved video use the same arc.
        let url = session.store.clipURL(fileName: clip.fileName)
        player = AVPlayer(url: url)
    }

    private func applyBallTap(_ point: TracePoint) {
        awaitingBallTap = false
        startHandle = point
        let arc = ShotTracerMath.broadcastArc(ball: point)
        apexHandle = arc.apex
        landHandle = arc.end
        previewArc = arc
        hasTrace = true
        adjusting = true
        statusMessage = "Ball set. Drag Apex or Land to adjust, then export."
        Task { await export(arc: arc) }
    }

    private func traceAuto() async {
        tracing = true
        statusMessage = "Finding the ball and impact…"
        defer { tracing = false }
        let url = session.store.clipURL(fileName: clip.fileName)
        let result = await withTimeout(seconds: 20) {
            await ShotTracerProcessor.process(video: url)
        }
        guard let result else {
            await enterManualBallMode(message: "Tracing took too long. Tap the ball.", addressTime: 0)
            return
        }
        if videoSize == .zero { videoSize = result.videoSize }
        impactTime = result.impactTime
        stabilization = result.stabilization
        if result.needsManualBall {
            startHandle = result.arc.start
            apexHandle = result.arc.apex
            landHandle = result.arc.end
            await enterManualBallMode(
                message: result.message ?? "Tap the ball.",
                addressTime: result.addressTime
            )
            return
        }
        startHandle = result.arc.start
        apexHandle = result.arc.apex
        landHandle = result.arc.end
        previewArc = result.arc
        hasTrace = true
        awaitingBallTap = false
        adjusting = false
        statusMessage = nil
        await export(arc: result.arc)
        await player?.seek(to: .zero)
        player?.play()
    }

    private func enterManualBallMode(message: String, addressTime: Double) async {
        let url = session.store.clipURL(fileName: clip.fileName)
        if let frame = await ShotTracerProcessor.poster(for: url, at: addressTime) {
            poster = frame
        }
        player?.pause()
        awaitingBallTap = true
        adjusting = false
        hasTrace = false
        previewArc = nil
        statusMessage = message
    }

    private func exportManualArc() async {
        adjusting = true
        await export(arc: currentArc)
    }

    private func export(arc: BezierArc) async {
        tracing = true
        defer { tracing = false }
        let url = session.store.clipURL(fileName: clip.fileName)
        let name = "tracer-\(clip.id.uuidString).mp4"
        let output = session.store.clipURL(fileName: name)
        do {
            try await ShotTracerProcessor.exportTracedVideo(
                source: url,
                arc: arc,
                to: output,
                impactTime: impactTime,
                stabilization: stabilization
            )
            session.attachTracer(clip: clip, fileName: name)
            previewArc = arc
            hasTrace = true
            adjusting = false
            reloadPlayer()
        } catch {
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
    let arc: BezierArc
    var progress: Double = 1
    var videoRect: TracerVideoRect? = nil
    var offset: TraceOffset = .zero

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: progress < 0.88)) { timeline in
            Canvas { context, size in
                draw(in: &context, size: size, date: timeline.date)
            }
        }
        .allowsHitTesting(false)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, date: Date) {
        let rect = videoRect ?? TracerVideoRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
        let steps = 48
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0 else { return }
        let last = max(1, Int(Double(steps) * clamped))
        var bloom = Path()
        var core = Path()
        for i in 0...last {
            let t = Double(i) / Double(steps)
            let point = ShotTracerMath.point(on: arc, t: t)
            let cg = TracerCoordinateSpace.viewPoint(point, in: rect, offset: offset)
            if i == 0 {
                bloom.move(to: cg)
                core.move(to: cg)
            } else {
                bloom.addLine(to: cg)
                core.addLine(to: cg)
            }
        }
        context.stroke(
            bloom,
            with: .color(PBTheme.emerald.opacity(0.55)),
            style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
            core,
            with: .color(.white),
            style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round)
        )
        if clamped > 0.88 {
            let pulse = 0.5 + 0.5 * abs(sin(date.timeIntervalSinceReferenceDate * 6))
            let land = TracerCoordinateSpace.viewPoint(arc.end, in: rect, offset: offset)
            let radius = 8 + pulse * 7
            let ring = Path(ellipseIn: CGRect(x: land.x - radius, y: land.y - radius, width: radius * 2, height: radius * 2))
            context.stroke(ring, with: .color(PBTheme.emerald.opacity(0.85)), lineWidth: 2)
        }
    }
}
