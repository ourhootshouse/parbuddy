import AVFoundation
import CoreMedia
import Foundation
import UIKit

enum ShotClipRecorderError: LocalizedError {
    case writerFailed
    var errorDescription: String? { "Could not save the shot clip." }
}

/// Writes glasses camera frames into a short H.264 clip. Recording starts only after an explicit trigger.
final class ShotClipRecorder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "parbuddy.clipwriter")
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var started = false
    private var frameIndex: Int64 = 0
    private(set) var outputURL: URL?

    func start(to url: URL, size: CGSize) throws {
        try queue.sync {
            try? FileManager.default.removeItem(at: url)
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(size.width),
                AVVideoHeightKey: Int(size.height),
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: Int(size.width),
                    kCVPixelBufferHeightKey as String: Int(size.height),
                ]
            )
            guard writer.canAdd(input) else { throw ShotClipRecorderError.writerFailed }
            writer.add(input)
            writer.startWriting()
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
            self.started = true
            self.frameIndex = 0
            self.outputURL = url
        }
    }

    func append(_ image: UIImage) {
        queue.sync {
            guard self.started, let adaptor = self.adaptor, let input = self.input else { return }
            var spins = 0
            while !input.isReadyForMoreMediaData && spins < 250 {
                Thread.sleep(forTimeInterval: 0.004)
                spins += 1
            }
            guard input.isReadyForMoreMediaData, let buffer = Self.pixelBuffer(from: image) else { return }
            let time = CMTime(value: self.frameIndex, timescale: 24)
            adaptor.append(buffer, withPresentationTime: time)
            self.frameIndex += 1
        }
    }

    func finish() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                guard let writer = self.writer, let input = self.input, let url = self.outputURL else {
                    continuation.resume(throwing: ShotClipRecorderError.writerFailed)
                    return
                }
                input.markAsFinished()
                writer.finishWriting {
                    self.started = false
                    if writer.status == .completed {
                        continuation.resume(returning: url)
                    } else {
                        continuation.resume(throwing: writer.error ?? ShotClipRecorderError.writerFailed)
                    }
                }
            }
        }
    }

    private static func pixelBuffer(from image: UIImage) -> CVPixelBuffer? {
        guard let cg = image.cgImage else { return nil }
        let width = cg.width
        let height = cg.height
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer)
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }
}

enum SyntheticClipFactory {
    /// Simulator / permission-denied fallback so Shot Tracer can still be exercised.
    static func writeDemoClip(to url: URL, seconds: Double = 6) async throws {
        let recorder = ShotClipRecorder()
        let size = CGSize(width: 360, height: 640)
        try recorder.start(to: url, size: size)
        let frames = Int(seconds * 24)
        for i in 0..<frames {
            let t = Double(i) / Double(max(frames - 1, 1))
            let image = renderFrame(t: t, size: size)
            recorder.append(image)
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        _ = try await recorder.finish()
    }

    private static func renderFrame(t: Double, size: CGSize) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            UIColor(red: 0.45, green: 0.72, blue: 0.95, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.22, green: 0.48, blue: 0.24, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: size.height * 0.62, width: size.width, height: size.height * 0.38))
            let x = 40 + t * (size.width - 80)
            let y = size.height * 0.72 - sin(t * .pi) * size.height * 0.38
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: x - 7, y: y - 7, width: 14, height: 14))
        }
    }
}
