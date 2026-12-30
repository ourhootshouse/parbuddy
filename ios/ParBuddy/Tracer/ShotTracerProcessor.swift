import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import UIKit
import Vision

struct TracerResult {
    var points: [TracePoint]
    var arc: BezierArc
    var usedManualSeeds: Bool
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
