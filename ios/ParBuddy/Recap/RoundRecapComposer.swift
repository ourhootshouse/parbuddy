import AVFoundation
import CoreGraphics
import Foundation
import QuartzCore
import UIKit

enum RoundRecapError: LocalizedError {
    case noClips
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noClips:
            return "Add at least one shot clip during your round to build a highlight reel."
        case .exportFailed(let reason):
            return "Could not export round recap: \(reason)"
        }
    }
}

enum RoundRecapComposer {
    static let renderSize = CGSize(width: 1080, height: 1920)
    static let frameRate: Int32 = 30

    /// Measures clip durations on disk so RoundRecapPlanner produces exact segment timings.
    static func measureDurations(for round: GolfRound, store: RoundStore) async -> [UUID: Double] {
        var result: [UUID: Double] = [:]
        for clip in round.clips {
            let fileName = clip.tracerFileName ?? clip.fileName
            let url = store.clipURL(fileName: fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let asset = AVURLAsset(url: url)
            if let dur = try? await asset.load(.duration) {
                let sec = CMTimeGetSeconds(dur)
                if sec.isFinite && sec > 0.2 {
                    result[clip.id] = sec
                }
            }
        }
        return result
    }

    /// Exports a vertical 1080x1920 highlight reel MP4 for the round.
    /// Uses original clip audio (music-free / royalty-free safe) and CoreAnimation title/overlay layers.
    static func export(
        round: GolfRound,
        store: RoundStore,
        progress: (@MainActor (Double) -> Void)? = nil
    ) async throws -> (url: URL, timeline: RecapTimeline) {
        let durations = await measureDurations(for: round, store: store)
        let timeline = RoundRecapPlanner.plan(round: round, clipDurations: durations)
        guard !timeline.isEmpty else { throw RoundRecapError.noClips }

        let composition = AVMutableComposition()
        guard let compVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw RoundRecapError.exportFailed("Unable to allocate video track.")
        }
        let compAudioTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        )

        var layerInstructions: [AVMutableVideoCompositionInstruction] = []

        // 1. Intro solid backdrop clip (rendered cleanly via synthetic single-color MP4 or first clip freeze)
        let introURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("parbuddy-recap-card-\(UUID().uuidString).mp4")
        let cardDuration = max(timeline.introDuration, timeline.outroDuration)
        try await writeBackdropVideo(to: introURL, duration: cardDuration, size: renderSize)
        defer { try? FileManager.default.removeItem(at: introURL) }

        let cardAsset = AVURLAsset(url: introURL)
        guard let cardVideo = try await cardAsset.loadTracks(withMediaType: .video).first else {
            throw RoundRecapError.exportFailed("Unable to prepare title card track.")
        }

        let introDur = CMTime(seconds: timeline.introDuration, preferredTimescale: 600)
        try compVideoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: introDur), of: cardVideo, at: .zero)
        layerInstructions.append(makeInstruction(
            track: compVideoTrack,
            timeRange: CMTimeRange(start: .zero, duration: introDur),
            sourceSize: renderSize,
            preferredTransform: .identity
        ))

        var cursor = introDur
        var appendedAnyClip = false

        // 2. Append each highlight clip
        for segment in timeline.segments {
            let fileName = segment.useTracedMedia ? (segment.clip.tracerFileName ?? segment.clip.fileName) : segment.clip.fileName
            let clipURL = store.clipURL(fileName: fileName)
            guard FileManager.default.fileExists(atPath: clipURL.path) else { continue }
            let asset = AVURLAsset(url: clipURL)
            guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else { continue }

            let assetDur = (try? await asset.load(.duration)) ?? CMTime(seconds: segment.duration, preferredTimescale: 600)
            let desiredDur = CMTime(seconds: segment.duration, preferredTimescale: 600)
            let clampedDur = CMTimeMinimum(assetDur, desiredDur)
            guard CMTimeGetSeconds(clampedDur) > 0.2 else { continue }

            let sourceRange = CMTimeRange(
                start: CMTime(seconds: segment.sourceTrimStart, preferredTimescale: 600),
                duration: clampedDur
            )
            try compVideoTrack.insertTimeRange(sourceRange, of: videoTrack, at: cursor)

            if let compAudioTrack,
               let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first {
                try? compAudioTrack.insertTimeRange(sourceRange, of: audioTrack, at: cursor)
            }

            let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? renderSize
            let transform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
            layerInstructions.append(makeInstruction(
                track: compVideoTrack,
                timeRange: CMTimeRange(start: cursor, duration: clampedDur),
                sourceSize: naturalSize,
                preferredTransform: transform
            ))

            cursor = CMTimeAdd(cursor, clampedDur)
            appendedAnyClip = true
        }

        guard appendedAnyClip else { throw RoundRecapError.noClips }

        // 3. Outro card
        let outroDur = CMTime(seconds: timeline.outroDuration, preferredTimescale: 600)
        try compVideoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: outroDur), of: cardVideo, at: cursor)
        layerInstructions.append(makeInstruction(
            track: compVideoTrack,
            timeRange: CMTimeRange(start: cursor, duration: outroDur),
            sourceSize: renderSize,
            preferredTransform: .identity
        ))
        let totalTime = CMTimeAdd(cursor, outroDur)

        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: frameRate)
        videoComposition.instructions = layerInstructions

        // 4. CoreAnimation overlays (Intro title, per-clip hole/score badges, Outro summary)
        let parentLayer = CALayer()
        let videoLayer = CALayer()
        let overlayLayer = CALayer()
        let bounds = CGRect(origin: .zero, size: renderSize)
        parentLayer.frame = bounds
        videoLayer.frame = bounds
        overlayLayer.frame = bounds
        overlayLayer.isGeometryFlipped = true
        parentLayer.addSublayer(videoLayer)
        parentLayer.addSublayer(overlayLayer)

        addIntroCardLayer(to: overlayLayer, timeline: timeline, bounds: bounds)
        for segment in timeline.segments {
            addSegmentOverlay(to: overlayLayer, segment: segment, bounds: bounds)
        }
        addOutroCardLayer(to: overlayLayer, timeline: timeline, outroStart: CMTimeGetSeconds(cursor), totalDuration: CMTimeGetSeconds(totalTime), bounds: bounds)

        videoComposition.animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer,
            in: parentLayer
        )

        let outName = "recap-\(round.id.uuidString).mp4"
        let outURL = store.clipURL(fileName: outName)
        try? FileManager.default.removeItem(at: outURL)

        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw RoundRecapError.exportFailed("Unable to create export session.")
        }
        exporter.outputURL = outURL
        exporter.outputFileType = .mp4
        exporter.videoComposition = videoComposition
        exporter.shouldOptimizeForNetworkUse = true

        let progressTask = Task { @MainActor in
            while exporter.status == .waiting || exporter.status == .exporting {
                progress?(Double(exporter.progress))
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }

        await exporter.export()
        progressTask.cancel()
        await progress?(1.0)

        guard exporter.status == .completed else {
            throw RoundRecapError.exportFailed(exporter.error?.localizedDescription ?? "Unknown export error")
        }
        return (outURL, timeline)
    }

    private static func makeInstruction(
        track: AVMutableCompositionTrack,
        timeRange: CMTimeRange,
        sourceSize: CGSize,
        preferredTransform: CGAffineTransform
    ) -> AVMutableVideoCompositionInstruction {
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = timeRange
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)

        let rect = CGRect(origin: .zero, size: sourceSize).applying(preferredTransform)
        let orientedSize = CGSize(width: abs(rect.width), height: abs(rect.height))
        let safeW = max(orientedSize.width, 1)
        let safeH = max(orientedSize.height, 1)

        // Aspect-fill into 1080x1920
        let scale = max(renderSize.width / safeW, renderSize.height / safeH)
        let scaledW = safeW * scale
        let scaledH = safeH * scale
        let tx = (renderSize.width - scaledW) / 2.0
        let ty = (renderSize.height - scaledH) / 2.0

        var transform = preferredTransform
        // Normalize origin after rotation
        transform = transform.concatenating(CGAffineTransform(translationX: -rect.origin.x, y: -rect.origin.y))
        transform = transform.concatenating(CGAffineTransform(scaleX: scale, y: scale))
        transform = transform.concatenating(CGAffineTransform(translationX: tx, y: ty))
        layer.setTransform(transform, at: timeRange.start)

        instruction.layerInstructions = [layer]
        return instruction
    }

    private static func writeBackdropVideo(to url: URL, duration: Double, size: CGSize) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let frame = renderFairwayCardImage(size: size)
        guard let buffer = makePixelBuffer(from: frame, size: size) else {
            throw RoundRecapError.exportFailed("Unable to render title backdrop.")
        }

        let totalFrames = max(2, Int(ceil(duration * Double(frameRate))))
        for i in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            let pts = CMTime(value: CMTimeValue(i), timescale: frameRate)
            adaptor.append(buffer, withPresentationTime: pts)
        }
        input.markAsFinished()
        await withCheckedContinuation { cont in
            writer.finishWriting { cont.resume() }
        }
    }

    private static func renderFairwayCardImage(size: CGSize) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let colors = [
                UIColor(red: 0.055, green: 0.118, blue: 0.086, alpha: 1).cgColor,
                UIColor(red: 0.039, green: 0.075, blue: 0.059, alpha: 1).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: 0, y: size.height),
                    options: []
                )
            }
        }
    }

    private static func makePixelBuffer(from image: UIImage, size: CGSize) -> CVPixelBuffer? {
        guard let cg = image.cgImage else { return nil }
        var pb: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(size.width),
            Int(size.height),
            kCVPixelFormatType_32BGRA,
            nil,
            &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(size.width),
            height: Int(size.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(origin: .zero, size: size))
        return buffer
    }

    private static func addIntroCardLayer(to parent: CALayer, timeline: RecapTimeline, bounds: CGRect) {
        let card = CALayer()
        card.frame = bounds
        card.opacity = 0

        let brand = makeTextLayer(
            text: "PARBUDDY ROUND RECAP",
            fontSize: 34,
            weight: .heavy,
            color: UIColor(red: 0.45, green: 0.72, blue: 0.56, alpha: 1),
            frame: CGRect(x: 80, y: 620, width: bounds.width - 160, height: 50),
            alignment: .center
        )
        let course = makeTextLayer(
            text: timeline.courseName,
            fontSize: 66,
            weight: .heavy,
            color: .white,
            frame: CGRect(x: 80, y: 700, width: bounds.width - 160, height: 170),
            alignment: .center
        )
        let df = DateFormatter()
        df.dateStyle = .medium
        let subtitle = makeTextLayer(
            text: "\(df.string(from: timeline.date)) · \(timeline.teeName) Tees",
            fontSize: 34,
            weight: .semibold,
            color: UIColor(white: 0.82, alpha: 1),
            frame: CGRect(x: 80, y: 890, width: bounds.width - 160, height: 56),
            alignment: .center
        )
        let scoreStr = timeline.totalStrokes > 0
            ? "\(timeline.totalStrokes) (\(timeline.toParText))"
            : "\(timeline.segments.count) Highlights"
        let score = makeTextLayer(
            text: scoreStr,
            fontSize: 82,
            weight: .heavy,
            color: UIColor(red: 0.96, green: 0.84, blue: 0.34, alpha: 1),
            frame: CGRect(x: 80, y: 980, width: bounds.width - 160, height: 110),
            alignment: .center
        )

        card.addSublayer(brand)
        card.addSublayer(course)
        card.addSublayer(subtitle)
        card.addSublayer(score)
        applyVisibilityAnimation(to: card, start: 0.0, duration: timeline.introDuration)
        parent.addSublayer(card)
    }

    private static func addSegmentOverlay(to parent: CALayer, segment: RecapClipSegment, bounds: CGRect) {
        let container = CALayer()
        container.frame = bounds
        container.opacity = 0

        let pill = CALayer()
        pill.frame = CGRect(x: 56, y: 120, width: bounds.width - 112, height: 146)
        pill.backgroundColor = UIColor(red: 0.05, green: 0.09, blue: 0.07, alpha: 0.78).cgColor
        pill.cornerRadius = 28
        pill.borderWidth = 2
        pill.borderColor = UIColor(red: 0.45, green: 0.72, blue: 0.56, alpha: 0.55).cgColor

        let badge = makeTextLayer(
            text: segment.overlaySubtitle,
            fontSize: 30,
            weight: .heavy,
            color: UIColor(red: 0.45, green: 0.72, blue: 0.56, alpha: 1),
            frame: CGRect(x: 32, y: 22, width: pill.frame.width - 64, height: 42),
            alignment: .left
        )
        let title = makeTextLayer(
            text: segment.overlayTitle,
            fontSize: 44,
            weight: .heavy,
            color: .white,
            frame: CGRect(x: 32, y: 72, width: pill.frame.width - 64, height: 56),
            alignment: .left
        )
        pill.addSublayer(badge)
        pill.addSublayer(title)
        container.addSublayer(pill)

        applyVisibilityAnimation(to: container, start: segment.startTime, duration: segment.duration)
        parent.addSublayer(container)
    }

    private static func addOutroCardLayer(
        to parent: CALayer,
        timeline: RecapTimeline,
        outroStart: Double,
        totalDuration: Double,
        bounds: CGRect
    ) {
        let card = CALayer()
        card.frame = bounds
        card.opacity = 0

        let title = makeTextLayer(
            text: timeline.totalStrokes > 0 ? "Final: \(timeline.totalStrokes) (\(timeline.toParText))" : "Round Complete",
            fontSize: 64,
            weight: .heavy,
            color: .white,
            frame: CGRect(x: 80, y: 760, width: bounds.width - 160, height: 90),
            alignment: .center
        )
        let footer = makeTextLayer(
            text: "Made with ParBuddy",
            fontSize: 36,
            weight: .bold,
            color: UIColor(red: 0.45, green: 0.72, blue: 0.56, alpha: 1),
            frame: CGRect(x: 80, y: 880, width: bounds.width - 160, height: 56),
            alignment: .center
        )
        card.addSublayer(title)
        card.addSublayer(footer)
        applyVisibilityAnimation(to: card, start: outroStart, duration: max(0.5, totalDuration - outroStart))
        parent.addSublayer(card)
    }

    private static func applyVisibilityAnimation(to layer: CALayer, start: Double, duration: Double) {
        let anim = CAKeyframeAnimation(keyPath: "opacity")
        anim.values = [1.0, 1.0]
        anim.keyTimes = [0.0, 1.0]
        anim.beginTime = AVCoreAnimationBeginTimeAtZero + start
        anim.duration = max(0.1, duration)
        anim.fillMode = .both
        anim.isRemovedOnCompletion = false

        // Ensure hidden outside [start, start + duration]
        let hideBefore = CABasicAnimation(keyPath: "opacity")
        hideBefore.fromValue = 0.0
        hideBefore.toValue = 0.0
        hideBefore.beginTime = AVCoreAnimationBeginTimeAtZero
        hideBefore.duration = max(0.001, start)
        hideBefore.fillMode = .backwards
        hideBefore.isRemovedOnCompletion = false

        let hideAfter = CABasicAnimation(keyPath: "opacity")
        hideAfter.fromValue = 0.0
        hideAfter.toValue = 0.0
        hideAfter.beginTime = AVCoreAnimationBeginTimeAtZero + start + duration
        hideAfter.duration = 0.01
        hideAfter.fillMode = .forwards
        hideAfter.isRemovedOnCompletion = false

        if start > 0.01 {
            layer.add(hideBefore, forKey: "hideBefore")
        }
        layer.add(anim, forKey: "show")
        layer.add(hideAfter, forKey: "hideAfter")
    }

    private static func makeTextLayer(
        text: String,
        fontSize: CGFloat,
        weight: UIFont.Weight,
        color: UIColor,
        frame: CGRect,
        alignment: CATextLayerAlignmentMode
    ) -> CATextLayer {
        let layer = CATextLayer()
        layer.string = text
        layer.font = UIFont.systemFont(ofSize: fontSize, weight: weight)
        layer.fontSize = fontSize
        layer.foregroundColor = color.cgColor
        layer.alignmentMode = alignment
        layer.isWrapped = true
        layer.contentsScale = 2.0
        layer.frame = frame
        return layer
    }
}
