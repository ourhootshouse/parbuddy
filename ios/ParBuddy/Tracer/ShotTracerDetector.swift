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
    var trackedPoints: [TracePoint]
}

struct AudioTransientPeak: Sendable {
    var time: Double
    var rms: Double
    var sharpness: Double
}

/// Detects the ball at address, requires ball disappearance from its tee/turf spot
/// (with audio transients and swing motion as supporting cues), tracks bright moving
/// balls in flight against dark/contrasting skies, and estimates scene stabilization.
enum ShotTracerDetector {
    struct Frame {
        let t: Double
        let width: Int
        let height: Int
        let r: [Float]
        let g: [Float]
        let b: [Float]
        let luma: [Float]
        let sat: [Float]
    }

    struct Blob {
        let x: Double
        let y: Double
        let area: Int
        let contrast: Double
    }

    static func analyze(video url: URL, deadline: Date) async -> BallDetection? {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds,
              duration.isFinite, duration > 0.25 else {
            return nil
        }

        async let audioPeaksTask = audioTransientPeaks(asset: asset, duration: duration)

        // Scan ~12 fps (up to 220 frames) across the clip using real presentation timestamps
        // so both 30fps and 120/240fps slow-mo clips work accurately.
        let targetFPS = min(12.0, max(5.0, 220.0 / max(duration, 1.0)))
        let frames = orientedFrames(
            asset: asset,
            duration: duration,
            fps: targetFPS,
            maxWidth: 360,
            deadline: deadline
        )
        let audioPeaks = await audioPeaksTask
        guard frames.count >= 6 else { return nil }

        let refFrame = frames[min(frames.count / 3, frames.count - 1)]
        let horizon = horizonY(frame: refFrame)
        let motion = motionEnergy(frames: frames)
        let golferX = golferColumnX(frames: frames)

        // 1. Primary path: Ball-disappearance-anchored impact detection (white OR yellow balls).
        // Immune to practice swings (ball returns) and other golfers' sounds (ball stays on tee).
        if let hit = findDisappearingBall(
            frames: frames,
            motion: motion,
            audioPeaks: audioPeaks,
            golferX: golferX,
            horizon: horizon
        ) {
            let addressTime = max(0, hit.impactTime - 0.8)
            let tracked = trackFlightPoints(
                asset: asset,
                impactTime: hit.impactTime,
                duration: duration,
                ball: TracePoint(x: hit.x, y: hit.y, t: 0),
                golferX: golferX,
                deadline: deadline
            )
            return BallDetection(
                point: TracePoint(x: hit.x, y: hit.y, t: 0),
                confidence: hit.confidence,
                impactTime: hit.impactTime,
                addressTime: addressTime,
                horizonY: horizon,
                trackedPoints: tracked
            )
        }

        // 2. Fallback: Use best motion/audio impact cue and flag low confidence so the UI
        // pre-fills the best guess and invites a quick ball tap + shape pick.
        let fallbackImpact = motionImpactTime(frames: frames, motion: motion)
            ?? audioPeaks.first?.time
            ?? (duration * 0.45)
        return BallDetection(
            point: TracePoint(x: 0.50, y: 0.72, t: 0),
            confidence: 0.20,
            impactTime: fallbackImpact,
            addressTime: max(0, fallbackImpact - 0.8),
            horizonY: horizon,
            trackedPoints: []
        )
    }

    // MARK: - Frame Extraction

    static func orientedFrames(
        asset: AVAsset,
        duration: Double,
        fps: Double,
        maxWidth: CGFloat,
        deadline: Date
    ) -> [Frame] {
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxWidth, height: maxWidth * 2.2)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.04, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.04, preferredTimescale: 600)

        let step = 1.0 / max(fps, 1.0)
        var frames: [Frame] = []
        var t = 0.05
        while t < duration - 0.03 && Date() < deadline && frames.count < 240 {
            let cm = CMTime(seconds: t, preferredTimescale: 600)
            var actual = CMTime.zero
            if let cg = try? gen.copyCGImage(at: cm, actualTime: &actual),
               let f = makeFrame(cg, t: actual.seconds.isFinite ? actual.seconds : t) {
                frames.append(f)
            }
            t += step
        }
        return frames
    }

    static func makeFrame(_ image: CGImage, t: Double) -> Frame? {
        let w = image.width
        let h = image.height
        guard w >= 16, h >= 16 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let count = w * h
        var rArr = [Float](repeating: 0, count: count)
        var gArr = [Float](repeating: 0, count: count)
        var bArr = [Float](repeating: 0, count: count)
        var luma = [Float](repeating: 0, count: count)
        var sat = [Float](repeating: 0, count: count)

        for i in 0..<count {
            let o = i * 4
            let r = Float(bytes[o])
            let g = Float(bytes[o + 1])
            let b = Float(bytes[o + 2])
            rArr[i] = r
            gArr[i] = g
            bArr[i] = b
            luma[i] = 0.299 * r + 0.587 * g + 0.114 * b
            let mx = max(r, max(g, b))
            let mn = min(r, min(g, b))
            sat[i] = mx > 1 ? (mx - mn) / mx : 0
        }
        return Frame(t: t, width: w, height: h, r: rArr, g: gArr, b: bArr, luma: luma, sat: sat)
    }

    // MARK: - Audio Transients

    static func audioTransientPeaks(asset: AVAsset, duration: Double) async -> [AudioTransientPeak] {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio),
              let audioTrack = tracks.first,
              let reader = try? AVAssetReader(asset: asset) else {
            return []
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 16000
        ]
        let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: settings)
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        var samples: [Float] = []
        samples.reserveCapacity(Int(min(duration, 45) * 16000))
        while let buf = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buf) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == kCMBlockBufferNoErr,
                  let ptr else { continue }
            let count = length / 2
            ptr.withMemoryRebound(to: Int16.self, capacity: count) { ints in
                for i in 0..<count {
                    samples.append(Float(ints[i]) / 32768.0)
                }
            }
        }

        let win = 320 // 20 ms at 16 kHz
        let nBins = samples.count / win
        guard nBins >= 10 else { return [] }
        var rms = [Double](repeating: 0, count: nBins)
        for b in 0..<nBins {
            var sumSq = 0.0
            let base = b * win
            for j in 0..<win {
                let s = Double(samples[base + j])
                sumSq += s * s
            }
            rms[b] = sqrt(sumSq / Double(win))
        }

        let sortedRMS = rms.sorted()
        let p85 = sortedRMS[min(sortedRMS.count - 1, Int(Double(sortedRMS.count) * 0.85))]
        let thr = max(0.015, p85 * 1.4)

        var peaks: [AudioTransientPeak] = []
        for i in 2..<(nBins - 2) {
            let v = rms[i]
            guard v > thr else { continue }
            // Must be local max within ±160ms
            let lo = max(0, i - 8)
            let hi = min(nBins - 1, i + 8)
            var isMax = true
            for k in lo...hi where rms[k] > v { isMax = false; break }
            guard isMax else { continue }

            // Local 1.0s baseline median
            let bLo = max(0, i - 25)
            let bHi = min(nBins - 1, i + 25)
            let localSlice = Array(rms[bLo...bHi]).sorted()
            let med = localSlice[localSlice.count / 2]
            let ratio = v / max(med, 0.002)
            guard ratio > 2.0 else { continue }

            let t = Double(i) * 0.02
            if let last = peaks.last, t - last.time < 0.35 {
                if v > last.rms {
                    peaks[peaks.count - 1] = AudioTransientPeak(time: t, rms: v, sharpness: ratio)
                }
            } else {
                peaks.append(AudioTransientPeak(time: t, rms: v, sharpness: ratio))
            }
        }
        return peaks
    }

    // MARK: - Scene Analysis (Horizon, Motion, Golfer Column)

    static func horizonY(frame: Frame) -> Double {
        let w = frame.width
        let h = frame.height
        let yStart = Int(Double(h) * 0.25)
        let yEnd = Int(Double(h) * 0.72)
        var run = 0
        for y in yStart..<yEnd {
            var greenSum: Float = 0
            let rowOff = y * w
            for x in stride(from: 0, to: w, by: 2) {
                let idx = rowOff + x
                greenSum += frame.g[idx] - 0.5 * (frame.r[idx] + frame.b[idx])
            }
            let meanGreen = greenSum / Float(max(1, w / 2))
            if meanGreen > 7.5 {
                run += 1
                if run >= 14 {
                    return Double(y - 14) / Double(h)
                }
            } else {
                run = 0
            }
        }
        return 0.46
    }

    static func motionEnergy(frames: [Frame]) -> [Double] {
        guard frames.count >= 2 else { return [0] }
        var out = [Double](repeating: 0, count: frames.count)
        for i in 1..<frames.count {
            let a = frames[i - 1].luma
            let b = frames[i].luma
            let count = min(a.count, b.count)
            var sum = 0.0
            for k in stride(from: 0, to: count, by: 4) {
                sum += Double(abs(a[k] - b[k]))
            }
            out[i] = sum / Double(max(1, count / 4))
        }
        return out
    }

    static func motionImpactTime(frames: [Frame], motion: [Double]) -> Double? {
        guard frames.count >= 4, motion.count == frames.count else { return nil }
        var bestI = 1
        var bestV = -1.0
        for i in 1..<(frames.count - 1) {
            if motion[i] > bestV {
                bestV = motion[i]
                bestI = i
            }
        }
        return frames[bestI].t
    }

    /// Finds the horizontal x-column (0...1) of the golfer's swinging torso so shoes/gloves
    /// directly under the golfer don't masquerade as the golf ball.
    static func golferColumnX(frames: [Frame]) -> Double {
        guard frames.count >= 3 else { return 0.28 }
        let w = frames[0].width
        let h = frames[0].height
        let y0 = Int(Double(h) * 0.25)
        let y1 = Int(Double(h) * 0.68)
        var col = [Double](repeating: 0, count: w)
        for i in 1..<frames.count {
            let a = frames[i - 1].luma
            let b = frames[i].luma
            guard a.count == b.count else { continue }
            for y in stride(from: y0, to: y1, by: 3) {
                let row = y * w
                for x in 0..<w {
                    col[x] += Double(abs(a[row + x] - b[row + x]))
                }
            }
        }
        // Smooth column energy with a box window
        let half = max(4, w / 16)
        var bestX = w / 3
        var bestSum = -1.0
        for x in 0..<w {
            let lo = max(0, x - half)
            let hi = min(w - 1, x + half)
            var s = 0.0
            for k in lo...hi { s += col[k] }
            if s > bestSum {
                bestSum = s
                bestX = x
            }
        }
        return Double(bestX) / Double(w)
    }

    // MARK: - Disappearing Ball Detection (White + Yellow Balls)

    private struct DisappearanceCandidate {
        let score: Double
        let x: Double
        let y: Double
        let impactTime: Double
        let confidence: Double
    }

    private static func findDisappearingBall(
        frames: [Frame],
        motion: [Double],
        audioPeaks: [AudioTransientPeak],
        golferX: Double,
        horizon: Double
    ) -> DisappearanceCandidate? {
        let w = frames[0].width
        let h = frames[0].height

        // Sample up to 16 frames across the first 85% of the clip to cluster stationary white/yellow balls.
        let sampleCount = min(16, max(4, frames.count - 2))
        let maxIdx = max(2, Int(Double(frames.count) * 0.85))
        var clusters: [(x: Double, y: Double, count: Int)] = []

        for s in 0..<sampleCount {
            let fi = 1 + (s * (maxIdx - 1)) / max(1, sampleCount - 1)
            let frame = frames[min(fi, frames.count - 1)]
            let detected = candidateBlobs(in: frame, minY: max(0.58, horizon + 0.06), maxY: 0.88)
            for b in detected {
                var merged = false
                for idx in clusters.indices {
                    if abs(clusters[idx].x - b.x) < 5.5 && abs(clusters[idx].y - b.y) < 5.5 {
                        let c = Double(clusters[idx].count)
                        clusters[idx].x = (clusters[idx].x * c + b.x) / (c + 1)
                        clusters[idx].y = (clusters[idx].y * c + b.y) / (c + 1)
                        clusters[idx].count += 1
                        merged = true
                        break
                    }
                }
                if !merged {
                    clusters.append((x: b.x, y: b.y, count: 1))
                }
            }
        }

        let persistent = clusters.filter { $0.count >= 3 }
        guard !persistent.isEmpty else { return nil }

        let dt = frames.count >= 2 ? max(0.03, (frames.last!.t - frames.first!.t) / Double(frames.count - 1)) : 0.1
        let wPre = max(4, Int(round(2.0 / dt)))
        let minPostCount = max(3, Int(round(0.4 / dt)))
        let refFrame = frames[min(frames.count / 3, frames.count - 1)]
        let medianMotion = max(0.3, motion.sorted()[motion.count / 2])

        var best: DisappearanceCandidate?

        for cl in persistent {
            let ix = Int(round(cl.x))
            let iy = Int(round(cl.y))
            let rIn = 4
            let rOut = 11
            guard ix >= rOut, ix < w - rOut, iy >= rOut, iy < h - rOut else { continue }

            let normX = cl.x / Double(w)
            let normY = cl.y / Double(h)
            // Reject blobs directly under the golfer's swinging torso/shoes column.
            if abs(normX - golferX) < 0.13 { continue }

            // Check green-turf surround at reference frame.
            let greenEx = ringGreenExcess(frame: refFrame, cx: ix, cy: iy, rMin: 5, rMax: 12)
            if greenEx < 7.0 { continue }

            // Compute 3D RGB color-distance presence curve across every frame.
            var pres = [Double](repeating: 0, count: frames.count)
            for (fi, f) in frames.enumerated() {
                pres[fi] = patchColorContrast(frame: f, cx: ix, cy: iy, rIn: rIn, rOut: rOut)
            }

            guard frames.count > wPre + minPostCount + 2 else { continue }
            for i in wPre..<(frames.count - minPostCount) {
                let preSlice = Array(pres[max(0, i - wPre)..<max(1, i - 1)]).sorted()
                guard !preSlice.isEmpty else { continue }
                let preMed = preSlice[preSlice.count / 2]
                let preP20 = preSlice[Int(Double(preSlice.count - 1) * 0.20)]
                if preMed < 42.0 || preP20 < 28.0 { continue }

                // Require the ball to stay GONE until the end of the clip (immune to practice swings!).
                let postStart = min(frames.count - 1, i + 2)
                let postSlice = Array(pres[postStart..<frames.count]).sorted()
                guard postSlice.count >= 3 else { continue }
                let postMed = postSlice[postSlice.count / 2]
                let postP75 = postSlice[Int(Double(postSlice.count - 1) * 0.75)]
                let drop = preMed - postMed
                if drop < 30.0 || postP75 > preMed * 0.66 { continue }

                let tDis = frames[i].t
                let nearAudio = audioPeaks.filter { abs($0.time - tDis) <= 0.40 }
                let tSnap: Double
                let audioBonus: Double
                if let nearest = nearAudio.min(by: { abs($0.time - tDis) < abs($1.time - tDis) }) {
                    tSnap = nearest.time
                    audioBonus = 70.0 + min(30.0, nearest.sharpness * 4.0)
                } else {
                    tSnap = tDis
                    audioBonus = 0.0
                }

                let mLo = max(0, i - 3)
                let mHi = min(motion.count - 1, i + 3)
                let mPeak = (motion[mLo...mHi].max() ?? 0) / medianMotion
                let fgBonus = normY >= 0.60 ? 45.0 : 0.0
                let score = drop + audioBonus + min(25.0, mPeak * 4.0) + min(30.0, greenEx * 0.9) + fgBonus

                if best == nil || score > best!.score {
                    let conf = min(0.98, max(0.55, score / 280.0))
                    best = DisappearanceCandidate(
                        score: score,
                        x: normX,
                        y: normY,
                        impactTime: tSnap,
                        confidence: conf
                    )
                }
            }
        }
        return best
    }

    /// Finds compact white OR yellow/optic-yellow golf ball blobs in the lower foreground.
    private static func candidateBlobs(in frame: Frame, minY: Double, maxY: Double) -> [Blob] {
        let w = frame.width
        let h = frame.height
        let y0 = max(6, Int(Double(h) * minY))
        let y1 = min(h - 6, Int(Double(h) * maxY))
        var mask = [Bool](repeating: false, count: w * h)

        for y in y0..<y1 {
            let row = y * w
            for x in 6..<(w - 6) {
                let idx = row + x
                let l = frame.luma[idx]
                let r = frame.r[idx]
                let g = frame.g[idx]
                let b = frame.b[idx]
                // Fast local surround luma sample (4 points at radius 6)
                let bg = 0.25 * (
                    frame.luma[(y - 6) * w + x] +
                    frame.luma[(y + 6) * w + x] +
                    frame.luma[y * w + (x - 6)] +
                    frame.luma[y * w + (x + 6)]
                )
                let isWhite = l > 135 && (l - bg) > 18 && frame.sat[idx] < 0.42
                let isYellow = r > 175 && g > 155 && (r - b) > 55 && (g - b) > 45
                if isWhite || isYellow {
                    mask[idx] = true
                }
            }
        }

        // Connected components (4-connected flood fill)
        var visited = [Bool](repeating: false, count: w * h)
        var blobs: [Blob] = []
        var stack: [Int] = []
        stack.reserveCapacity(128)

        for y in y0..<y1 {
            let row = y * w
            for x in 6..<(w - 6) {
                let start = row + x
                guard mask[start] && !visited[start] else { continue }
                visited[start] = true
                stack.removeAll(keepingCapacity: true)
                stack.append(start)
                var sumX = 0.0, sumY = 0.0
                var minX = x, maxX = x, minY_ = y, maxY_ = y
                var area = 0
                while let cur = stack.popLast() {
                    let cx = cur % w
                    let cy = cur / w
                    sumX += Double(cx)
                    sumY += Double(cy)
                    minX = min(minX, cx); maxX = max(maxX, cx)
                    minY_ = min(minY_, cy); maxY_ = max(maxY_, cy)
                    area += 1
                    if area > 100 { break }
                    let neighbors = [cur - 1, cur + 1, cur - w, cur + w]
                    for n in neighbors where n >= 0 && n < w * h && mask[n] && !visited[n] {
                        visited[n] = true
                        stack.append(n)
                    }
                }
                let bw = maxX - minX + 1
                let bh = maxY_ - minY_ + 1
                let aspect = Double(bw) / Double(max(1, bh))
                if area >= 4 && area <= 85 && bw <= 14 && bh <= 14 && aspect >= 0.45 && aspect <= 2.2 {
                    blobs.append(Blob(x: sumX / Double(area), y: sumY / Double(area), area: area, contrast: 1.0))
                }
            }
        }
        return blobs
    }

    private static func ringGreenExcess(frame: Frame, cx: Int, cy: Int, rMin: Int, rMax: Int) -> Double {
        let w = frame.width
        var sum = 0.0
        var count = 0
        for dy in -rMax...rMax {
            for dx in -rMax...rMax {
                let d2 = dx * dx + dy * dy
                guard d2 >= rMin * rMin && d2 <= rMax * rMax else { continue }
                let idx = (cy + dy) * w + (cx + dx)
                sum += Double(frame.g[idx] - 0.5 * (frame.r[idx] + frame.b[idx]))
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : 0
    }

    /// Peak RGB Euclidean distance of any pixel in `rIn` from the median RGB of `rOut`.
    private static func patchColorContrast(frame: Frame, cx: Int, cy: Int, rIn: Int, rOut: Int) -> Double {
        let w = frame.width
        var rVals: [Float] = []
        var gVals: [Float] = []
        var bVals: [Float] = []
        rVals.reserveCapacity(120)
        gVals.reserveCapacity(120)
        bVals.reserveCapacity(120)

        for dy in stride(from: -rOut, through: rOut, by: 2) {
            for dx in stride(from: -rOut, through: rOut, by: 2) {
                if abs(dx) <= rIn && abs(dy) <= rIn { continue }
                let idx = (cy + dy) * w + (cx + dx)
                rVals.append(frame.r[idx])
                gVals.append(frame.g[idx])
                bVals.append(frame.b[idx])
            }
        }
        guard !rVals.isEmpty else { return 0 }
        rVals.sort(); gVals.sort(); bVals.sort()
        let medR = rVals[rVals.count / 2]
        let medG = gVals[gVals.count / 2]
        let medB = bVals[bVals.count / 2]

        var maxDist = 0.0
        for dy in -rIn...rIn {
            for dx in -rIn...rIn {
                let idx = (cy + dy) * w + (cx + dx)
                let dr = Double(frame.r[idx] - medR)
                let dg = Double(frame.g[idx] - medG)
                let db = Double(frame.b[idx] - medB)
                let dist = sqrt(dr * dr + dg * dg + db * db)
                if dist > maxDist { maxDist = dist }
            }
        }
        return maxDist
    }

    // MARK: - Dark-Sky / High-Contrast In-Flight Ball Tracking

    /// Tracks small bright moving specks rising from the ball into a dark/contrasting sky
    /// after impact using a temporal high-pass filter `luma[t] - max(luma[t-2], luma[t+2])`.
    static func trackFlightPoints(
        asset: AVAsset,
        impactTime: Double,
        duration: Double,
        ball: TracePoint,
        golferX: Double,
        deadline: Date
    ) -> [TracePoint] {
        let endT = min(duration - 0.03, impactTime + 1.8)
        guard endT - impactTime > 0.25, Date() < deadline else { return [] }

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 360, height: 640)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.015, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.015, preferredTimescale: 600)

        var frames: [Frame] = []
        var t = impactTime
        let step = 1.0 / 30.0
        while t <= endT && Date() < deadline && frames.count < 56 {
            var actual = CMTime.zero
            if let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: &actual),
               let f = makeFrame(cg, t: actual.seconds.isFinite ? actual.seconds : t) {
                frames.append(f)
            }
            t += step
        }
        guard frames.count >= 7 else { return [] }

        let w = frames[0].width
        let h = frames[0].height
        let yMax = max(12, Int(Double(h) * min(0.50, ball.y - 0.08)))
        let yMin = max(8, Int(Double(h) * 0.04))

        // Extract top dark-sky moving speck per frame, excluding golfer's body column.
        var rawDetections: [TracePoint] = []
        for i in 2..<(frames.count - 2) {
            let cur = frames[i]
            let prev = frames[i - 2]
            let next = frames[i + 2]
            let dt = cur.t - impactTime
            guard dt > 0.06 else { continue }

            var bestScore: Float = 14.0
            var bestX = -1
            var bestY = -1

            for y in yMin..<yMax {
                let row = y * w
                for x in 8..<(w - 8) {
                    let normX = Double(x) / Double(w)
                    // Skip golfer's body/clubhead side
                    if abs(normX - golferX) < 0.16 { continue }
                    let idx = row + x
                    let bg = max(prev.luma[idx], next.luma[idx])
                    // Prefer dark sky / high contrast where ball is clearly brighter than background
                    guard bg < 95 else { continue }
                    let diff = cur.luma[idx] - bg
                    if diff > bestScore {
                        // Verify it's a compact dot, not a large moving arm/clubhead
                        let ringBg = 0.25 * (
                            cur.luma[(y - 5) * w + x] + cur.luma[(y + 5) * w + x] +
                            cur.luma[y * w + (x - 5)] + cur.luma[y * w + (x + 5)]
                        )
                        if cur.luma[idx] - ringBg > 12 {
                            bestScore = diff
                            bestX = x
                            bestY = y
                        }
                    }
                }
            }
            if bestX >= 0 {
                rawDetections.append(TracePoint(
                    x: Double(bestX) / Double(w),
                    y: Double(bestY) / Double(h),
                    t: dt
                ))
            }
        }

        // Keep only detections forming a smooth, monotonically consistent flight chain.
        guard rawDetections.count >= 3 else { return [] }
        var chain: [TracePoint] = []
        for pt in rawDetections {
            if let last = chain.last {
                let dist = hypot(pt.x - last.x, pt.y - last.y)
                let dt = max(0.02, pt.t - last.t)
                if dist / dt < 0.95 {
                    chain.append(pt)
                }
            } else {
                // First point must be plausibly above the ball
                if pt.y < ball.y - 0.05 && abs(pt.x - ball.x) < 0.30 {
                    chain.append(pt)
                }
            }
        }
        return chain.count >= 3 ? chain : []
    }
}

/// Estimates smooth camera stabilization (translation + zoom) after impact via Vision
/// image registration, filtered with zero-phase forward-backward smoothing.
enum ShotTracerStabilizer {
    static func samples(video url: URL, from start: Double, deadline: Date) async -> [StabilizationSample] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds,
              duration.isFinite, duration > start + 0.1 else {
            return []
        }

        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 320, height: 568)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)

        let endT = min(duration - 0.02, start + 5.0)
        let step = 1.0 / 12.0
        var raw: [StabilizationSample] = [StabilizationSample(t: start, offset: .zero)]
        var prevImage: CGImage?
        var accDx = 0.0
        var accDy = 0.0

        var t = start
        while t <= endT && Date() < deadline && raw.count < 64 {
            var actual = CMTime.zero
            guard let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: &actual) else {
                t += step
                continue
            }
            let ts = actual.seconds.isFinite ? actual.seconds : t
            if let prev = prevImage, let delta = translation(from: prev, to: cg) {
                // Reject wild single-frame jumps (e.g., golfer walking directly across lens)
                if abs(delta.dx) < 0.06 && abs(delta.dy) < 0.06 {
                    accDx = min(max(accDx + delta.dx, -0.22), 0.22)
                    accDy = min(max(accDy + delta.dy, -0.15), 0.15)
                }
                raw.append(StabilizationSample(t: ts, offset: TraceOffset(dx: accDx, dy: accDy, scale: 1.0)))
            }
            prevImage = cg
            t += step
        }
        return ShotTracerMath.smoothStabilization(raw, alpha: 0.28)
    }

    static func translation(from previous: CGImage, to current: CGImage) -> TraceOffset? {
        let req = VNTranslationalImageRegistrationRequest(targetedCGImage: previous)
        let handler = VNImageRequestHandler(cgImage: current, options: [:])
        guard (try? handler.perform([req])) != nil,
              let obs = req.results?.first as? VNImageTranslationAlignmentObservation else {
            return nil
        }
        let w = Double(max(1, current.width))
        let h = Double(max(1, current.height))
        let tx = Double(obs.alignmentTransform.tx) / w
        // Vision alignmentTransform uses bottom-left origin; flip dy for top-left video coordinates.
        let ty = -Double(obs.alignmentTransform.ty) / h
        return TraceOffset(dx: tx, dy: ty, scale: 1.0)
    }
}
