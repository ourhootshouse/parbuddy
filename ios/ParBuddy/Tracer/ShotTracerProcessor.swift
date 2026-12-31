import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import UIKit

enum ShotTracerError: LocalizedError {
    case unreadableAsset
    case noVideoTrack
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .unreadableAsset: return "Could not read video clip."
        case .noVideoTrack: return "Video clip has no video track."
        case .exportFailed(let reason): return "Export failed: \(reason)"
        }
    }
}

struct TracerResult: Sendable {
    var arc: BezierArc
    var curve: FlightCurve
    var impactTime: Double
    var addressTime: Double
    var horizonY: Double
    var trackedPoints: [TracePoint]
    var confidence: Double
    var needsManualBall: Bool
    var message: String?
    var stabilization: [StabilizationSample]
    var videoSize: CGSize
}

enum ShotTracerProcessor {
    static func process(
        video url: URL,
        config: ShotShapeConfig = ShotShapeConfig.loadSaved(),
        perspective: TracerCameraPerspective = .downTheLine
    ) async -> TracerResult? {
        let deadline = Date().addingTimeInterval(18)
        let size = await orientedVideoSize(for: url)
        let aspect = size.height > 0 ? Double(size.width / size.height) : (9.0 / 16.0)
        let defaultBallY = perspective == .pov ? 0.78 : 0.72
        let defaultHorizonY = perspective == .pov ? 0.38 : 0.46
        let manualHint = perspective == .pov
            ? "POV clip — tap the ball or pick a shot shape."
            : "Couldn't find the ball automatically. Tap the ball."

        guard let detection = await ShotTracerDetector.analyze(video: url, deadline: deadline) else {
            let fallbackBall = TracePoint(x: 0.50, y: defaultBallY, t: 0)
            let curve = ShotTracerPhysics.fit(
                ball: fallbackBall,
                horizonY: defaultHorizonY,
                config: config,
                aspectRatio: aspect,
                perspective: perspective
            )
            return TracerResult(
                arc: curve.bezierSummary,
                curve: curve,
                impactTime: 0.5,
                addressTime: 0.0,
                horizonY: defaultHorizonY,
                trackedPoints: [],
                confidence: 0,
                needsManualBall: true,
                message: manualHint,
                stabilization: [],
                videoSize: size
            )
        }

        let stabilization = await ShotTracerStabilizer.samples(
            video: url,
            from: detection.impactTime,
            deadline: deadline
        )
        let curve = ShotTracerPhysics.fit(
            ball: detection.point,
            horizonY: detection.horizonY,
            trackedPoints: detection.trackedPoints,
            config: config,
            aspectRatio: aspect,
            perspective: perspective
        )
        let needsManual = detection.confidence < (perspective == .pov ? 0.55 : 0.45)
        return TracerResult(
            arc: curve.bezierSummary,
            curve: curve,
            impactTime: detection.impactTime,
            addressTime: detection.addressTime,
            horizonY: detection.horizonY,
            trackedPoints: detection.trackedPoints,
            confidence: detection.confidence,
            needsManualBall: needsManual,
            message: needsManual ? manualHint : nil,
            stabilization: stabilization,
            videoSize: size
        )
    }

    static func orientedVideoSize(url: URL) async -> CGSize {
        await orientedVideoSize(for: url)
    }

    static func thumbnail(for url: URL) async -> UIImage? {
        await poster(for: url, at: 0.2)
    }

    static func orientedVideoSize(for url: URL) async -> CGSize {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else {
            return CGSize(width: 720, height: 1280)
        }
        return TracerCoordinateSpace.orientedSize(naturalSize: natural, preferredTransform: transform)
    }

    static func poster(for url: URL, at seconds: Double = 0.2) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 1080, height: 1920)
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        guard let cg = try? gen.copyCGImage(at: time, actualTime: nil) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func renderOverlay(on image: UIImage, arc: BezierArc) -> UIImage {
        let size = image.size
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            image.draw(at: .zero)
            let rect = TracerVideoRect(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
            ShotTracerRenderer.draw(in: ctx.cgContext, arc: arc, rect: rect, progress: 1.0)
        }
    }

    /// Exports an upright MP4 with the exact same broadcast-quality 3D physics tracer
    /// rendered in live playback, preserving audio and handling variable frame rates (including 120/240fps slow-mo).
    static func exportTracedVideo(
        source: URL,
        arc: BezierArc,
        curve: FlightCurve? = nil,
        to destination: URL,
        impactTime: Double = 0.0,
        stabilization: [StabilizationSample] = []
    ) async throws {
        let activeCurve = curve ?? FlightCurve.from(arc: arc)
        let asset = AVURLAsset(url: source)
        guard let videoTrack = try? await asset.loadTracks(withMediaType: .video).first else {
            throw ShotTracerError.noVideoTrack
        }
        let natural = try await videoTrack.load(.naturalSize)
        let transform = try await videoTrack.load(.preferredTransform)
        let oriented = TracerCoordinateSpace.orientedSize(naturalSize: natural, preferredTransform: transform)
        let outW = max(2, Int(oriented.width) & ~1)
        let outH = max(2, Int(oriented.height) & ~1)
        let nominalFPS = (try? await videoTrack.load(.nominalFrameRate)) ?? 30

        try? FileManager.default.removeItem(at: destination)

        let reader = try AVAssetReader(asset: asset)
        let videoOutput: AVAssetReaderOutput
        if transform.isIdentity {
            // Upright clip: decode directly from the track to avoid unnecessary Metal/CoreImage composition overhead.
            let trackOutput = AVAssetReaderTrackOutput(
                track: videoTrack,
                outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
            )
            trackOutput.alwaysCopiesSampleData = false
            videoOutput = trackOutput
        } else {
            // Rotated clip: use AVAssetReaderVideoCompositionOutput so preferredTransform is baked upright.
            let composition = AVMutableVideoComposition(propertiesOf: asset)
            composition.renderSize = CGSize(width: outW, height: outH)
            let exportFPS = min(60, max(24, Int32(round(nominalFPS > 0 ? nominalFPS : 30))))
            composition.frameDuration = CMTime(value: 1, timescale: exportFPS)
            let compOutput = AVAssetReaderVideoCompositionOutput(
                videoTracks: [videoTrack],
                videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
            )
            compOutput.videoComposition = composition
            compOutput.alwaysCopiesSampleData = false
            videoOutput = compOutput
        }
        guard reader.canAdd(videoOutput) else { throw ShotTracerError.unreadableAsset }
        reader.add(videoOutput)

        // Optional audio pass-through
        let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first
        var audioOutput: AVAssetReaderTrackOutput?
        if let audioTrack {
            let aOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ])
            if reader.canAdd(aOut) {
                reader.add(aOut)
                audioOutput = aOut
            }
        }

        let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(4_000_000, outW * outH * 6)
            ]
        ])
        videoInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH
            ]
        )
        guard writer.canAdd(videoInput) else { throw ShotTracerError.exportFailed("Cannot add video input") }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if audioOutput != nil {
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: 2,
                AVSampleRateKey: 44100,
                AVEncoderBitRateKey: 128_000
            ])
            aIn.expectsMediaDataInRealTime = false
            if writer.canAdd(aIn) {
                writer.add(aIn)
                audioInput = aIn
            }
        }

        guard reader.startReading(), writer.startWriting() else {
            throw ShotTracerError.exportFailed(reader.error?.localizedDescription ?? writer.error?.localizedDescription ?? "Start failed")
        }
        writer.startSession(atSourceTime: .zero)

        let rect = TracerVideoRect(x: 0, y: 0, width: Double(outW), height: Double(outH))
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        while let sample = videoOutput.copyNextSampleBuffer() {
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            var waits = 0
            while !videoInput.isReadyForMoreMediaData {
                if writer.status == .failed || writer.status == .cancelled {
                    throw ShotTracerError.exportFailed(writer.error?.localizedDescription ?? "Writer failed")
                }
                waits += 1
                if waits > 500 { throw ShotTracerError.exportFailed("Video writer stalled") }
                try await Task.sleep(nanoseconds: 5_000_000)
            }

            let t = pts.seconds.isFinite ? pts.seconds : 0
            let progress = ShotTracerPhysics.flightProgress(
                elapsed: t - impactTime,
                flightDuration: activeCurve.flightDuration
            )
            let offset = ShotTracerMath.offset(at: t, samples: stabilization)

            if progress > 0.002 {
                composite(
                    curve: activeCurve,
                    into: pixelBuffer,
                    width: outW,
                    height: outH,
                    rect: rect,
                    progress: progress,
                    offset: offset,
                    pulsePhase: t,
                    colorSpace: colorSpace
                )
            }
            adaptor.append(pixelBuffer, withPresentationTime: pts)
        }
        videoInput.markAsFinished()

        if let audioOutput, let audioInput {
            while let sample = audioOutput.copyNextSampleBuffer() {
                var waits = 0
                while !audioInput.isReadyForMoreMediaData {
                    waits += 1
                    if waits > 500 { break }
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                if audioInput.isReadyForMoreMediaData {
                    audioInput.append(sample)
                }
            }
            audioInput.markAsFinished()
        }

        await writer.finishWriting()
        if writer.status != .completed {
            throw ShotTracerError.exportFailed(writer.error?.localizedDescription ?? "Writer did not complete")
        }
    }

    private static func composite(
        curve: FlightCurve,
        into pixelBuffer: CVPixelBuffer,
        width: Int,
        height: Int,
        rect: TracerVideoRect,
        progress: Double,
        offset: TraceOffset,
        pulsePhase: Double,
        colorSpace: CGColorSpace
    ) {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: base,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else { return }

        // Flip CGContext to top-left origin so ShotTracerRenderer draws identically to SwiftUI Canvas.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ShotTracerRenderer.draw(
            in: ctx,
            curve: curve,
            rect: rect,
            progress: progress,
            offset: offset,
            pulsePhase: pulsePhase
        )
        ctx.restoreGState()
    }
}
