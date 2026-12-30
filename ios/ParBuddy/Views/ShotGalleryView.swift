import AVKit
import SwiftUI

struct ShotGalleryView: View {
    @ObservedObject var session: RoundSession
    @Environment(\.dismiss) private var dismiss
    @State private var selected: ShotClip?

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                if (session.round?.clips ?? []).isEmpty {
                    EmptyStateCard(
                        icon: "video.fill",
                        title: "No shot clips yet",
                        message: session.isRecording
                            ? "Recording \(session.recordingRemaining)s…"
                            : "Tap Clip during a round to capture an 8-second swing, then trace the ball on this iPhone."
                    )
                    .padding(18)
                } else {
                    ScrollView {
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
                        .padding(16)
                    }
                }
            }
            .navigationTitle("Shot clips")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $selected) { clip in
                ClipDetailView(session: session, clip: clip)
            }
        }
    }
}

struct ClipDetailView: View {
    @ObservedObject var session: RoundSession
    let clip: ShotClip
    @State private var tracing = false
    @State private var player: AVPlayer?
    @State private var manualMode = false
    @State private var seeds: [CGPoint] = []

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 14) {
                    if let player {
                        VideoPlayer(player: player)
                            .frame(maxHeight: 420)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    if manualMode {
                        Text("Tap launch, apex, then landing")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PBTheme.amber)
                    }
                    HStack(spacing: 8) {
                        galleryAction(tracing ? "Tracing…" : "Trace Shot") {
                            Task { await trace(manual: nil) }
                        }
                        .disabled(tracing)
                        galleryAction("Adjust arc") { manualMode = true; seeds = [] }
                        galleryAction("Save") { Task { await session.saveClipToPhotos(clip) } }
                    }
                    Spacer()
                }
                .padding()
            }
            .onAppear {
                let name = clip.tracerFileName ?? clip.fileName
                player = AVPlayer(url: session.store.clipURL(fileName: name))
            }
            .gesture(
                DragGesture(minimumDistance: 0).onEnded { value in
                    guard manualMode else { return }
                    seeds.append(value.location)
                    if seeds.count == 3 {
                        Task { await trace(manual: seeds) }
                    }
                }
            )
        }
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

    private func trace(manual: [CGPoint]?) async {
        tracing = true
        defer { tracing = false }
        let url = session.store.clipURL(fileName: clip.fileName)
        let result: TracerResult?
        if let manual, manual.count == 3 {
            let pts = manual.map { TracePoint(x: min(max($0.x / 360, 0), 1), y: min(max($0.y / 640, 0), 1), t: 0) }
            result = await ShotTracerProcessor.process(video: url, manual: (pts[0], pts[1], pts[2]))
        } else {
            result = await ShotTracerProcessor.process(video: url)
            if result == nil { manualMode = true }
        }
        guard let result else { return }
        let name = "tracer-\(clip.id.uuidString).mp4"
        let output = session.store.clipURL(fileName: name)
        do {
            try await ShotTracerProcessor.exportTracedVideo(source: url, arc: result.arc, to: output)
            session.attachTracer(clip: clip, fileName: name)
            player = AVPlayer(url: output)
        } catch {
            session.lastError = error.localizedDescription
        }
        manualMode = false
    }
}
