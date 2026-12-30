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
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(session.round?.clips ?? []) { clip in
                            Button { selected = clip } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    RoundedRectangle(cornerRadius: 14)
                                        .fill(PBTheme.card)
                                        .frame(height: 120)
                                        .overlay(
                                            Image(systemName: "play.circle.fill")
                                                .font(.system(size: 32))
                                                .foregroundStyle(PBTheme.emerald)
                                        )
                                    Text("Hole \(clip.hole)")
                                        .font(.pbNumber(16, weight: .bold))
                                        .foregroundStyle(PBTheme.ivory)
                                    if clip.tracerFileName != nil {
                                        Text("Traced")
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(PBTheme.amber)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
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
                VStack {
                    if let player {
                        VideoPlayer(player: player)
                            .frame(maxHeight: 420)
                    }
                    if manualMode {
                        Text("Tap launch, apex, then landing")
                            .foregroundStyle(PBTheme.amber)
                    }
                    HStack {
                        Button(tracing ? "Tracing…" : "Trace Shot") {
                            Task { await trace(manual: nil) }
                        }
                        .disabled(tracing)
                        Button("Adjust arc") { manualMode = true; seeds = [] }
                        Button("Save") { Task { await session.saveClipToPhotos(clip) } }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(PBTheme.emerald)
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
        let asset = AVAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) {
            let overlay = ShotTracerProcessor.renderOverlay(base: UIImage(cgImage: cg), arc: result.arc)
            let name = "tracer-\(clip.id.uuidString).jpg"
            if let data = overlay.jpegData(compressionQuality: 0.9) {
                try? data.write(to: session.store.clipURL(fileName: name))
                session.attachTracer(clip: clip, fileName: name)
            }
        }
        manualMode = false
    }
}
