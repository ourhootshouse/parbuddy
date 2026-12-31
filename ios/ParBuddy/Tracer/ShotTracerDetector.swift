import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import Vision

struct BallDetection: Sendable {
    var point: TracePoint
    var confidence: Double
    var impactTime: Double
    var addressTime: Double
    var horizonY: Double
}

enum ShotTracerDetector {
    struct Frame {
        var t: Double
        var width: Int
        var height: Int
        /// Luma 0...255
        var luma: [Float]
        /// Saturation 0...1
        var saturation: [Float]
        /// Blue minus green, positive in sky.
        var blueOverGreen: [Float]
    }

    struct Blob {
        var x: Double
        var y: Double
        var area: Int
        var contrast: Float
    }

    /// Finds impact and the ball at address. Returns nil when the clip cannot be read.
    static func analyze(video url: URL, deadline: Date) async -> BallDetection? {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard duration > 0.2 else { return nil }

        let audioImpact = await audioImpactTime(asset: asset, duration: duration)
        let frames = orientedFrames(asset: asset, duration: duration, fps: 12, maxWidth: 240, deadline: deadline)
        guard frames.count >= 3 else { return nil }

        let motionImpact = motionImpactTime(frames: frames)
        let impact: Double
        if let audioImpact, let motionImpact, abs(audioImpact - motionImpact) < 1.2 {
            impact = audioImpact
        } else if let audioImpact {
            impact = audioImpact
        } else if let motionImpact {
            impact = motionImpact
        } else {
            impact = min(duration * 0.45, duration - 0.2)
        }

        let addressTime = max(0, impact - 0.25)
        let horizon = horizonY(frame: frames.min(by: { abs($0.t - addressTime) < abs($1.t - addressTime) }) ?? frames[0])
        guard let ball = findBall(frames: frames, impact: impact, horizon: horizon) else {
            return BallDetection(
                point: TracePoint(x: 0.5, y: 0.74, t: addressTime),
                confidence: 0,
                impactTime: impact,
                addressTime: addressTime,
                horizonY: horizon
            )
        }
        return BallDetection(
            point: TracePoint(x: ball.x, y: ball.y, t: addressTime),
            confidence: ball.confidence,
            impactTime: impact,
            addressTime: addressTime,
            horizonY: horizon
        )
    }

    // MARK: - Frames

    static func orientedFrames(asset: AVAsset, duration: Double, fps: Double, maxWidth: CGFloat, deadline: Date) -> [Frame] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxWidth, height: maxWidth * 2.2)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)
        var frames: [Frame] = []
        let step = 1.0 / fps
        var t = 0.0
        while t < duration - 0.02 {
            if Date() > deadline { break }
            if let cg = try? generator.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil),
               let frame = makeFrame(cg, t: t) {
                frames.append(frame)
            }
            t += step
        }
        return frames
    }

    static func makeFrame(_ image: CGImage, t: Double) -> Frame? {
        let width = image.width
        let height = image.height
        guard width > 8, height > 8 else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let ok = rgba.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        var luma = [Float](repeating: 0, count: width * height)
        var sat = [Float](repeating: 0, count: width * height)
        var bog = [Float](repeating: 0, count: width * height)
        for i in 0..<(width * height) {
            let r = Float(rgba[i * 4])
            let g = Float(rgba[i * 4 + 1])
            let b = Float(rgba[i * 4 + 2])
            luma[i] = 0.299 * r + 0.587 * g + 0.114 * b
            let mx = max(r, max(g, b))
            let mn = min(r, min(g, b))
            sat[i] = mx > 1 ? (mx - mn) / mx : 0
            bog[i] = b - g
        }
        return Frame(t: t, width: width, height: height, luma: luma, saturation: sat, blueOverGreen: bog)
    }

    // MARK: - Impact

    static func motionImpactTime(frames: [Frame]) -> Double? {
        guard frames.count >= 4 else { return nil }
        var diffs: [(Double, Float)] = []
        for i in 1..<frames.count {
            let a = frames[i - 1]
            let b = frames[i]
            guard a.width == b.width, a.height == b.height else { continue }
            var sum: Float = 0
            let count = a.luma.count
            var n = 0
            var idx = 0
            while idx < count {
                sum += abs(a.luma[idx] - b.luma[idx])
                n += 1
                idx += 3
            }
            diffs.append((b.t, sum / Float(max(n, 1))))
        }
        guard diffs.count >= 3 else { return nil }
        // Impact is followed by the swing and often a camera pan, so look for the first
        // sustained rise in motion after a quiet address, not the global maximum.
        var bestTime: Double?
        var bestScore: Float = 0
        for i in 2..<diffs.count {
            let prev = (diffs[i - 1].1 + diffs[i - 2].1) / 2
            let rise = diffs[i].1 - prev
            if diffs[i].1 > 6, rise > bestScore, rise > max(2.5, prev * 0.8) {
                bestScore = rise
                bestTime = diffs[i - 1].0
            }
        }
        return bestTime
    }

    static func audioImpactTime(asset: AVAsset, duration: Double) async -> Double? {
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return nil }
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1,
        ])
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        var samples: [Float] = []
        samples.reserveCapacity(Int(duration * 16000) + 16000)
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var data = [Float](repeating: 0, count: length / 4)
            data.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            samples.append(contentsOf: data)
            if samples.count > 16000 * 90 { break }
        }
        guard samples.count > 1600 else { return nil }
        let win = 160 // 10 ms
        let n = samples.count / win
        var energy = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var sum: Float = 0
            for j in 0..<win {
                let v = samples[i * win + j]
                sum += v * v
            }
            energy[i] = sqrt(sum / Float(win))
        }
        // The first sharp transient is the strike. Later peaks are often footsteps
        // or the golfer walking, which can be louder than impact.
        let start = 30 // ignore the first 0.3 s
        for i in start..<n {
            let lo = max(0, i - 30)
            let window = Array(energy[lo..<i]).sorted()
            let median = window[window.count / 2] + 1e-5
            let ratio = energy[i] / median
            if ratio > 4.5, energy[i] > 0.01 {
                return Double(i) * 0.01
            }
        }
        return nil
    }

    // MARK: - Ball

    static func horizonY(frame: Frame) -> Double {
        let w = frame.width
        let h = frame.height
        // First row from the top where the middle band stops looking like sky.
        let x0 = w / 4
        let x1 = (w * 3) / 4
        // Clouds are bright but not blue, so require the ground (green over blue)
        // to hold for several rows before calling it the horizon.
        var run = 0
        for y in 0..<h {
            var ground = 0
            var count = 0
            for x in stride(from: x0, to: x1, by: 2) {
                let i = y * w + x
                if frame.blueOverGreen[i] < -8 { ground += 1 }
                count += 1
            }
            let isGround = count > 0 && Double(ground) / Double(count) > 0.55
            run = isGround ? run + 1 : 0
            if run >= 6 && y > h / 6 {
                let top = y - run + 1
                return min(0.62, max(0.18, Double(top) / Double(h)))
            }
        }
        return 0.40
    }

    static func blobs(in frame: Frame, horizon: Double) -> [Blob] {
        let w = frame.width
        let h = frame.height
        var mask = [Bool](repeating: false, count: w * h)
        let yStart = max(1, Int(Double(h) * max(horizon + 0.04, 0.38)))
        let radius = 4
        for y in yStart..<(h - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let lum = frame.luma[i]
                if lum < 150 || frame.saturation[i] > 0.32 { continue }
                var neighbors: [Float] = []
                neighbors.reserveCapacity(16)
                for dy in [-radius, radius] {
                    let yy = min(max(y + dy, 0), h - 1)
                    neighbors.append(frame.luma[yy * w + x])
                }
                for dx in [-radius, radius] {
                    let xx = min(max(x + dx, 0), w - 1)
                    neighbors.append(frame.luma[y * w + xx])
                }
                let bg = neighbors.reduce(0, +) / Float(neighbors.count)
                if lum - bg > 32 {
                    mask[i] = true
                }
            }
        }
        var visited = [Bool](repeating: false, count: w * h)
        var result: [Blob] = []
        var stack: [Int] = []
        for start in 0..<(w * h) where mask[start] && !visited[start] {
            stack.removeAll(keepingCapacity: true)
            stack.append(start)
            visited[start] = true
            var xs: [Int] = []
            var ys: [Int] = []
            var contrastSum: Float = 0
            while let i = stack.popLast() {
                let x = i % w
                let y = i / w
                xs.append(x)
                ys.append(y)
                contrastSum += frame.luma[i]
                for dy in -1...1 {
                    for dx in -1...1 {
                        let xx = x + dx
                        let yy = y + dy
                        if xx < 0 || yy < 0 || xx >= w || yy >= h { continue }
                        let j = yy * w + xx
                        if mask[j] && !visited[j] {
                            visited[j] = true
                            stack.append(j)
                        }
                    }
                }
            }
            let area = xs.count
            if area < 2 || area > 48 { continue }
            let bw = (xs.max() ?? 0) - (xs.min() ?? 0) + 1
            let bh = (ys.max() ?? 0) - (ys.min() ?? 0) + 1
            if bw > 12 || bh > 12 { continue }
            let aspect = Double(max(bw, bh)) / Double(max(1, min(bw, bh)))
            if aspect > 2.4 { continue }
            let cx = Double(xs.reduce(0, +)) / Double(area)
            let cy = Double(ys.reduce(0, +)) / Double(area)
            result.append(Blob(
                x: cx / Double(w),
                y: cy / Double(h),
                area: area,
                contrast: contrastSum / Float(area)
            ))
        }
        return result
    }

    static func findBall(frames: [Frame], impact: Double, horizon: Double) -> (x: Double, y: Double, confidence: Double)? {
        let window = frames.filter { $0.t >= max(0, impact - 2.2) && $0.t <= impact - 0.02 }
        let sample = window.isEmpty ? Array(frames.prefix(6)) : window
        guard !sample.isEmpty else { return nil }
        let after = frames.filter { $0.t >= impact + 0.15 && $0.t <= impact + 1.4 }

        struct Track {
            var x: Double
            var y: Double
            var frames: Set<Int>
            var brightness: Float
            var observations: Int
            var area: Double
        }
        var tracks: [Track] = []
        for (index, frame) in sample.enumerated() {
            for blob in blobs(in: frame, horizon: horizon) {
                if let idx = tracks.firstIndex(where: { abs($0.x - blob.x) < 0.025 && abs($0.y - blob.y) < 0.025 }) {
                    let n = Double(tracks[idx].observations)
                    tracks[idx].x = (tracks[idx].x * n + blob.x) / (n + 1)
                    tracks[idx].y = (tracks[idx].y * n + blob.y) / (n + 1)
                    tracks[idx].frames.insert(index)
                    tracks[idx].brightness += blob.contrast
                    tracks[idx].observations += 1
                    tracks[idx].area += Double(blob.area)
                } else {
                    tracks.append(Track(x: blob.x, y: blob.y, frames: [index], brightness: blob.contrast, observations: 1, area: Double(blob.area)))
                }
            }
        }
        guard !tracks.isEmpty else { return nil }

        var afterBlobs: [Blob] = []
        for frame in after {
            afterBlobs.append(contentsOf: blobs(in: frame, horizon: horizon))
        }

        let framesCount = Double(sample.count)
        let scored = tracks.map { track -> (Track, Double, Double) in
            let persistence = Double(track.frames.count) / framesCount
            let brightness = Double(track.brightness / Float(max(track.observations, 1))) / 255.0
            let area = track.area / Double(max(track.observations, 1))
            let stillThere = afterBlobs.contains { abs($0.x - track.x) < 0.04 && abs($0.y - track.y) < 0.04 }
            let smallBonus = area <= 14 ? 0.25 : 0
            let lowerBonus = track.y > horizon + 0.12 ? 0.15 : 0
            // A golf ball is still before impact and gone right after it.
            let goneBonus = (!after.isEmpty && !stillThere) ? 0.45 : 0
            let score = persistence * 0.55 + brightness * 0.35 + smallBonus + lowerBonus + goneBonus
            return (track, score, persistence)
        }.sorted { $0.1 > $1.1 }

        guard let best = scored.first else { return nil }
        let persistence = best.2
        let runnerUp = scored.dropFirst().first?.1 ?? 0
        let margin = best.1 - runnerUp
        var confidence = min(1, max(0, persistence * 0.55 + max(0, margin) * 0.9))
        if persistence < 0.35 { confidence = min(confidence, 0.3) }
        if best.0.y < horizon + 0.05 { confidence = min(confidence, 0.2) }
        return (best.0.x, best.0.y, confidence)
    }
}

enum ShotTracerStabilizer {
    /// Frame-to-frame translation from the address frame forward, normalized to the oriented frame.
    static func samples(video url: URL, from start: Double, deadline: Date) async -> [StabilizationSample] {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        guard duration > start else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 180, height: 400)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        var result: [StabilizationSample] = [StabilizationSample(t: start, offset: .zero)]
        guard var previous = try? generator.copyCGImage(at: CMTime(seconds: start, preferredTimescale: 600), actualTime: nil) else {
            return result
        }
        var cumulative = TraceOffset.zero
        var t = start + 0.12
        while t <= duration + 0.001 {
            if Date() > deadline { break }
            guard let current = try? generator.copyCGImage(at: CMTime(seconds: min(t, duration - 0.01), preferredTimescale: 600), actualTime: nil) else {
                t += 0.12
                continue
            }
            if let step = translation(from: previous, to: current) {
                cumulative.dx += step.dx
                cumulative.dy += step.dy
            }
            result.append(StabilizationSample(t: min(t, duration), offset: cumulative))
            previous = current
            t += 0.12
        }
        return result
    }

    /// Returns how far the scene moved, in normalized top-left coordinates.
    static func translation(from previous: CGImage, to current: CGImage) -> TraceOffset? {
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: current)
        let handler = VNImageRequestHandler(cgImage: previous, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first as? VNImageTranslationAlignmentObservation else { return nil }
        let tx = Double(observation.alignmentTransform.tx)
        let ty = Double(observation.alignmentTransform.ty)
        let w = Double(max(previous.width, 1))
        let h = Double(max(previous.height, 1))
        // Vision uses a lower-left origin, so flip dy for top-left normalized coordinates.
        let dx = tx / w
        let dy = -ty / h
        // Reject wild jumps from failed registration (golfer crossing the frame).
        if abs(dx) > 0.18 || abs(dy) > 0.18 { return nil }
        return TraceOffset(dx: dx, dy: dy)
    }
}
