import AVKit
import Photos
import SwiftUI

struct RoundRecapView: View {
    @ObservedObject var session: RoundSession
    let round: GolfRound
    @Environment(\.dismiss) private var dismiss

    @State private var timeline: RecapTimeline
    @State private var exportedURL: URL?
    @State private var isExporting = false
    @State private var progress: Double = 0
    @State private var errorMessage: String?
    @State private var savedToPhotos = false
    @State private var showShareSheet = false

    init(session: RoundSession, round: GolfRound) {
        self.session = session
        self.round = round
        _timeline = State(initialValue: RoundRecapPlanner.plan(round: round))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        headerCard
                        if timeline.isEmpty {
                            EmptyStateCard(
                                icon: "film.stack",
                                title: "No clips in this round",
                                message: "Record POV swings from your glasses or film clips during a round to auto-build a highlight reel."
                            )
                        } else {
                            if let exportedURL {
                                playerCard(url: exportedURL)
                            }
                            highlightsList
                            actionButtons
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PBTheme.coral)
                                .padding(12)
                                .pbCard()
                        }
                    }
                    .padding(18)
                }
            }
            .navigationTitle("Round Recap")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let exportedURL {
                    ShareClipSheet(
                        fileURL: exportedURL,
                        courseName: round.course.name,
                        defaultHole: timeline.segments.first?.holeNumber ?? 1,
                        roundId: round.id
                    )
                }
            }
            .task {
                let existing = session.store.clipURL(fileName: "recap-\(round.id.uuidString).mp4")
                if FileManager.default.fileExists(atPath: existing.path) {
                    exportedURL = existing
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(round.course.name)
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
            HStack(spacing: 12) {
                if timeline.totalStrokes > 0 {
                    Text("\(timeline.totalStrokes)")
                        .font(.pbNumber(24, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    ToParBadge(text: timeline.toParText)
                }
                Spacer()
                Text("\(timeline.segments.count) clips · \(Int(timeline.totalDuration.rounded()))s")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(PBTheme.sage)
            }
            Text("Auto-selects your best shots (hole-in-one, eagle, birdie, longest drive, and traced clips) with title cards and hole overlays.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PBTheme.mute)
        }
        .padding(16)
        .pbCard()
    }

    private func playerCard(url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("HIGHLIGHT REEL")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            VideoPlayer(player: AVPlayer(url: url))
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(maxHeight: 420)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(14)
        .pbCard()
    }

    private var highlightsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("INCLUDED HIGHLIGHTS")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            ForEach(timeline.segments) { segment in
                HStack(spacing: 12) {
                    Image(systemName: segment.useTracedMedia ? "sparkles.tv.fill" : "video.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(PBTheme.sage)
                        .frame(width: 34, height: 34)
                        .background(PBTheme.sage.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(segment.overlayTitle)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(PBTheme.ivory)
                        Text(segment.overlaySubtitle)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(PBTheme.mute)
                    }
                    Spacer()
                    Text("\(String(format: "%.1fs", segment.duration))")
                        .font(.pbNumber(13, weight: .bold))
                        .foregroundStyle(PBTheme.mute)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .pbCard()
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            if isExporting {
                VStack(spacing: 8) {
                    ProgressView(value: progress)
                        .tint(PBTheme.sage)
                    Text("Building highlight reel… \(Int(progress * 100))%")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                }
                .padding(14)
                .pbCard()
            } else {
                PrimaryCTA(
                    title: exportedURL == nil ? "Build Round Recap Reel" : "Rebuild Recap Reel",
                    icon: "film.stack"
                ) {
                    Task { await buildReel() }
                }
            }

            if let exportedURL {
                Button {
                    PBHaptics.tap()
                    Task { await saveToPhotos(exportedURL) }
                } label: {
                    Label(savedToPhotos ? "Saved to Photos" : "Save Reel to Photos", systemImage: savedToPhotos ? "checkmark.circle.fill" : "square.and.arrow.down")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(PBSecondaryButtonStyle())

                Button {
                    PBHaptics.tap()
                    showShareSheet = true
                } label: {
                    Label("Share Reel with Friends", systemImage: "paperplane.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(PBSecondaryButtonStyle())
            }
        }
    }

    private func buildReel() async {
        isExporting = true
        errorMessage = nil
        savedToPhotos = false
        progress = 0.05
        do {
            let result = try await RoundRecapComposer.export(round: round, store: session.store) { pct in
                progress = pct
            }
            exportedURL = result.url
            timeline = result.timeline
        } catch {
            errorMessage = error.localizedDescription
        }
        isExporting = false
    }

    private func saveToPhotos(_ url: URL) async {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            savedToPhotos = true
        } catch {
            errorMessage = "Photos permission is needed to save the recap reel."
        }
    }
}
