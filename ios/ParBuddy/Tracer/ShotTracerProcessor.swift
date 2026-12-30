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

    static func process(video url: URL, manual: (TracePoint, TracePoint, TracePoint)? = nil) async -> TracerResult? {
        if let manual {
            let arc = ShotTracerMath.arcFromManualSeeds(launch: manual.0, apex: manual.1, landing: manual.2)
            return TracerResult(points: [manual.0, manual.1, manual.2], arc: arc, usedManualSeeds: true)
        }
        let detected = await detect(video: url)
        guard let arc = ShotTracerMath.quadraticArc(from: detected) else { return nil }
        return TracerResult(points: ShotTracerMath.smooth(detected), arc: arc, usedManualSeeds: false)
    }

    static func exportTracedVideo(source: URL, arc: BezierArc, to output: URL) async throws {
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
        let readerOutput = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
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
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
            let progress = min(1, max(0, pts.seconds / totalSeconds))
            guard let pixel = CMSampleBufferGetImageBuffer(sample) else { continue }
            let frame = composite(pixelBuffer: pixel, size: size, arc: arc, progress: progress) ?? pixel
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

    static func renderOverlay(base: UIImage, arc: BezierArc) -> UIImage {
        let size = base.size
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            base.draw(in: CGRect(origin: .zero, size: size))
            let path = UIBezierPath()
            path.move(to: CGPoint(x: arc.start.x * size.width, y: arc.start.y * size.height))
            path.addQuadCurve(
                to: CGPoint(x: arc.end.x * size.width, y: arc.end.y * size.height),
                controlPoint: CGPoint(x: arc.control.x * size.width, y: arc.control.y * size.height)
            )
            ctx.cgContext.setShadow(offset: .zero, blur: 12, color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 0.95).cgColor)
            UIColor(red: 1, green: 0.92, blue: 0.35, alpha: 1).setStroke()
            path.lineWidth = 5
            path.lineCapStyle = .round
            path.stroke()
            let apex = CGPoint(x: arc.apex.x * size.width, y: arc.apex.y * size.height)
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: apex.x - 6, y: apex.y - 6, width: 12, height: 12))
        }
    }

    private static func composite(pixelBuffer: CVPixelBuffer, size: CGSize, arc: BezierArc, progress: Double) -> CVPixelBuffer? {
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let context = CIContext()
        guard let cg = context.createCGImage(ciImage, from: CGRect(origin: .zero, size: size)) else { return nil }
        let image = UIImage(cgImage: cg)
        let drawn = UIGraphicsImageRenderer(size: size).image { ctx in
            image.draw(in: CGRect(origin: .zero, size: size))
            drawPartialArc(arc, progress: progress, size: size, in: ctx.cgContext)
        }
        return pixelBufferFromImage(drawn, size: size)
    }

    private static func drawPartialArc(_ arc: BezierArc, progress: Double, size: CGSize, in context: CGContext) {
        let path = UIBezierPath()
        let steps = 36
        let last = max(1, Int(Double(steps) * progress))
        for i in 0...last {
            let t = Double(i) / Double(steps)
            let p = ShotTracerMath.point(on: arc, t: t)
            let point = CGPoint(x: p.x * size.width, y: p.y * size.height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.setShadow(offset: .zero, blur: 12, color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 0.95).cgColor)
        UIColor(red: 1, green: 0.92, blue: 0.35, alpha: 1).setStroke()
        path.lineWidth = 5
        path.lineCapStyle = .round
        path.stroke()
        if progress > 0.45 {
            let apex = CGPoint(x: arc.apex.x * size.width, y: arc.apex.y * size.height)
            UIColor.white.setFill()
            context.fillEllipse(in: CGRect(x: apex.x - 6, y: apex.y - 6, width: 12, height: 12))
        }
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
