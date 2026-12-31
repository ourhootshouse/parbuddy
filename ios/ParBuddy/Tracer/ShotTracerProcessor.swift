import AVFoundation
import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import UIKit
import Vision

struct TracerResult {
    var points: [TracePoint]
    var arc: BezierArc
    var usedManualSeeds: Bool
    var impactTime: Double = 0
    var addressTime: Double = 0
    var confidence: Double = 1
    var needsManualBall: Bool = false
    var message: String? = nil
    var stabilization: [StabilizationSample] = []
    var videoSize: CGSize = .zero
}

enum ShotTracerExportError: LocalizedError {
    case missingVideo
    case readerFailed
    case writerFailed

    var errorDescription: String? { "Could not export the traced shot clip." }
}

enum ShotTracerProcessor {
    static func detect(video url: URL) async -> [TracePoint] {
        let asset = AVAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceAfter = .zero
        generator.requestedTimeToleranceBefore = .zero
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard duration > 0 else { return [] }
        var points: [TracePoint] = []
        let samples = 28
        for i in 0..<samples {
            let t = duration * Double(i) / Double(samples - 1)
            let time = CMTime(seconds: t, preferredTimescale: 600)
            guard let cg = try? generator.copyCGImage(at: time, actualTime: nil) else { continue }
            if let ball = brightestBlob(in: cg) {
                points.append(TracePoint(x: ball.x, y: ball.y, t: t))
            }
        }
        return points
    }

    /// Auto trace. Always returns a result: when the ball is not confident, `needsManualBall` is true
    /// and the caller should ask the golfer to tap the ball.
    static func process(video url: URL, manual: (TracePoint, TracePoint, TracePoint)? = nil) async -> TracerResult? {
        let size = await orientedVideoSize(url: url)
        if let manual {
            let arc = ShotTracerMath.clampedToFrame(
                ShotTracerMath.arcFromManualSeeds(launch: manual.0, apex: manual.1, landing: manual.2)
            )
            return TracerResult(points: [manual.0, manual.1, manual.2], arc: arc, usedManualSeeds: true, videoSize: size)
        }
        let deadline = Date().addingTimeInterval(6)
        guard let detection = await ShotTracerDetector.analyze(video: url, deadline: deadline) else {
            let arc = ShotTracerMath.broadcastArc(ball: TracePoint(x: 0.5, y: 0.74, t: 0))
            return TracerResult(
                points: [],
                arc: arc,
                usedManualSeeds: false,
                confidence: 0,
                needsManualBall: true,
                message: "Couldn't read this clip automatically. Tap the ball.",
                videoSize: size
            )
        }
        let confident = detection.confidence >= 0.45
        let arc = ShotTracerMath.broadcastArc(ball: detection.point, horizonY: detection.horizonY)
        let stabilization = await ShotTracerStabilizer.samples(
            video: url,
            from: detection.addressTime,
            deadline: Date().addingTimeInterval(4)
        )
        return TracerResult(
            points: [detection.point],
            arc: arc,
            usedManualSeeds: false,
            impactTime: detection.impactTime,
            addressTime: detection.addressTime,
            confidence: detection.confidence,
            needsManualBall: !confident,
            message: confident ? nil : "Couldn't find the ball automatically. Tap the ball.",
            stabilization: stabilization,
            videoSize: size
        )
    }

    static func orientedVideoSize(url: URL) async -> CGSize {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let natural = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else {
            return .zero
        }
        return TracerCoordinateSpace.orientedSize(naturalSize: natural, preferredTransform: transform)
    }

    static func poster(for url: URL, at seconds: Double) async -> UIImage? {
        let asset = AVAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        let time = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        guard let cg = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func exportTracedVideo(
        source: URL,
        arc: BezierArc,
        to output: URL,
        impactTime: Double = 0,
        stabilization: [StabilizationSample] = []
    ) async throws {
        try? FileManager.default.removeItem(at: output)
        let asset = AVAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ShotTracerExportError.missingVideo
        }
        let duration = try await asset.load(.duration)
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let rendered = natural.applying(transform)
        let size = CGSize(width: abs(rendered.width), height: abs(rendered.height))
        let reader = try AVAssetReader(asset: asset)
        // Render through a video composition so portrait clips (stored landscape with a
        // preferred transform) come out upright, matching the on-screen preview.
        let composition = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        let readerOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [track],
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        readerOutput.videoComposition = composition
        reader.add(readerOutput)
        guard reader.startReading() else { throw ShotTracerExportError.readerFailed }

        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
            ]
        )
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
            ]
        )
        guard writer.canAdd(input) else { throw ShotTracerExportError.writerFailed }
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let totalSeconds = max(duration.seconds, 0.001)
        var appended = 0
        while let sample = readerOutput.copyNextSampleBuffer() {
            var waits = 0
            while !input.isReadyForMoreMediaData {
                waits += 1
                if waits > 2500 || writer.status == .failed {
                    throw writer.error ?? ShotTracerExportError.writerFailed
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            _ = totalSeconds
            let progress = ShotTracerMath.growthProgress(time: pts.seconds, impact: impactTime)
            let shift = ShotTracerMath.offset(at: pts.seconds, samples: stabilization)
            guard let pixel = CMSampleBufferGetImageBuffer(sample) else { continue }
            let frame = composite(pixelBuffer: pixel, size: size, arc: arc, progress: progress, offset: shift) ?? pixel
            if adaptor.append(frame, withPresentationTime: pts) {
                appended += 1
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed || appended == 0 {
            throw writer.error ?? ShotTracerExportError.writerFailed
        }
    }

    static func renderOverlay(base: UIImage, arc: BezierArc, progress: Double = 1) -> UIImage {
        let size = base.size
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            base.draw(in: CGRect(origin: .zero, size: size))
            if progress > 0 {
                drawBroadcastArc(arc, progress: progress, size: size, in: ctx.cgContext, offset: offset)
            }
        }
    }

    static func thumbnail(for url: URL) async -> UIImage? {
        let asset = AVAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1280, height: 1280)
        let time = CMTime(seconds: 0.05, preferredTimescale: 600)
        guard let cg = try? generator.copyCGImage(at: time, actualTime: nil) else { return nil }
        return UIImage(cgImage: cg)
    }

    private static func composite(pixelBuffer: CVPixelBuffer, size: CGSize, arc: BezierArc, progress: Double, offset: TraceOffset = .zero) -> CVPixelBuffer? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let context = CIContext()
        guard let cg = context.createCGImage(ciImage, from: CGRect(origin: .zero, size: size)) else { return nil }
        let image = UIImage(cgImage: cg)
        let drawn = UIGraphicsImageRenderer(size: size).image { ctx in
            image.draw(in: CGRect(origin: .zero, size: size))
            if progress > 0 {
                drawBroadcastArc(arc, progress: progress, size: size, in: ctx.cgContext, offset: offset)
            }
        }
        return pixelBufferFromImage(drawn, size: size)
    }

    static func drawBroadcastArc(_ arc: BezierArc, progress: Double, size: CGSize, in context: CGContext, offset: TraceOffset = .zero) {
        let steps = 56
        let clamped = min(max(progress, 0), 1)
        let last = max(1, Int(Double(steps) * clamped))
        let base = max(5.5, min(size.width, size.height) * 0.016)
        let emerald = UIColor(red: 0.13, green: 0.77, blue: 0.37, alpha: 1)
        let bloom = UIColor(red: 0.20, green: 0.95, blue: 0.52, alpha: 0.92)

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        for i in 0..<last {
            let t0 = Double(i) / Double(steps)
            let t1 = Double(i + 1) / Double(steps)
            let p0 = canvasPoint(ShotTracerMath.point(on: arc, t: t0), size: size, offset: offset)
            let p1 = canvasPoint(ShotTracerMath.point(on: arc, t: t1), size: size, offset: offset)
            let width = CGFloat(ShotTracerMath.tracerStrokeWidth(t: (t0 + t1) / 2, base: Double(base)))

            context.setShadow(offset: .zero, blur: 18, color: bloom.cgColor)
            context.setStrokeColor(emerald.withAlphaComponent(0.55).cgColor)
            context.setLineWidth(width * 2.6)
            context.move(to: p0)
            context.addLine(to: p1)
            context.strokePath()

            context.setShadow(offset: .zero, blur: 6, color: UIColor.white.withAlphaComponent(0.85).cgColor)
            context.setStrokeColor(UIColor.white.cgColor)
            context.setLineWidth(max(1.4, width * 0.42))
            context.move(to: p0)
            context.addLine(to: p1)
            context.strokePath()
        }

        if clamped > 0.45 {
            let apex = canvasPoint(arc.apex, size: size, offset: offset)
            context.setShadow(offset: .zero, blur: 8, color: bloom.cgColor)
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: CGRect(x: apex.x - 4.5, y: apex.y - 4.5, width: 9, height: 9))
        }

        let pulse = ShotTracerMath.landingPulse(progress: clamped)
        if pulse > 0 {
            let land = canvasPoint(arc.end, size: size, offset: offset)
            let radius = 7 + CGFloat(pulse) * 8
            context.setShadow(offset: .zero, blur: 14, color: bloom.cgColor)
            context.setStrokeColor(emerald.withAlphaComponent(0.35 + 0.5 * pulse).cgColor)
            context.setLineWidth(2.2)
            context.strokeEllipse(in: CGRect(x: land.x - radius, y: land.y - radius, width: radius * 2, height: radius * 2))
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: CGRect(x: land.x - 4, y: land.y - 4, width: 8, height: 8))
        }
        context.restoreGState()
    }

    private static func canvasPoint(_ point: TracePoint, size: CGSize, offset: TraceOffset = .zero) -> CGPoint {
        CGPoint(x: (point.x + offset.dx) * size.width, y: (point.y + offset.dy) * size.height)
    }

    private static func pixelBufferFromImage(_ image: UIImage, size: CGSize) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            kCFAllocatorDefault,
            Int(size.width),
            Int(size.height),
            kCVPixelFormatType_32BGRA,
            [
                kCVPixelBufferCGImageCompatibilityKey: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            ] as CFDictionary,
            &buffer
        )
        guard let buffer, let cg = image.cgImage else { return nil }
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

    /// High-contrast golf ball: small bright blob against sky or fairway.
    private static func brightestBlob(in image: CGImage) -> (x: Double, y: Double)? {
        let width = 80
        let height = 120
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = ctx.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height)
        var best = 0
        var bx = 0
        var by = 0
        for y in 0..<height {
            for x in 0..<width {
                let v = Int(pixels[y * width + x])
                if v > best {
                    best = v
                    bx = x
                    by = y
                }
            }
        }
        guard best >= 210 else { return nil }
        return (Double(bx) / Double(width), Double(by) / Double(height))
    }
}
