import CoreGraphics
import Foundation

struct TracePoint: Equatable, Sendable {
    var x: Double
    var y: Double
    var t: Double
}

struct BezierArc: Equatable, Sendable {
    var start: TracePoint
    var control: TracePoint
    var end: TracePoint
    var apex: TracePoint
}

/// Dense, physics-sampled 2D flight curve in normalized video coordinates (0...1),
/// with each point's `t` representing normalized flight progress (0 = impact, 1 = landing)
/// paced by real 3D physical flight time.
struct FlightCurve: Equatable, Sendable {
    var points: [TracePoint]
    var flightDuration: Double

    var start: TracePoint { points.first ?? ShotTracerMath.defaultHandles.start }
    var end: TracePoint { points.last ?? ShotTracerMath.defaultHandles.land }
    var apex: TracePoint {
        points.min(by: { $0.y < $1.y }) ?? ShotTracerMath.defaultHandles.apex
    }

    /// Interpolates the position at normalized flight progress `progress` (0...1).
    func point(at progress: Double) -> TracePoint {
        guard !points.isEmpty else { return ShotTracerMath.defaultHandles.start }
        let p = min(max(progress, 0), 1)
        if points.count == 1 || p <= points[0].t { return points[0] }
        if p >= points[points.count - 1].t { return points[points.count - 1] }
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            if p <= b.t {
                let span = max(b.t - a.t, 1e-6)
                let f = (p - a.t) / span
                return TracePoint(
                    x: a.x + (b.x - a.x) * f,
                    y: a.y + (b.y - a.y) * f,
                    t: p
                )
            }
        }
        return points[points.count - 1]
    }

    /// Returns a dense curve sampled from a legacy BezierArc.
    static func from(arc: BezierArc, flightDuration: Double = 2.8, steps: Int = 96) -> FlightCurve {
        let count = max(8, steps)
        let pts = (0...count).map { i -> TracePoint in
            let linear = Double(i) / Double(count)
            // Ease-out pacing so legacy manual arcs still launch fast off the clubface.
            let eased = 1.0 - pow(1.0 - linear, 1.35)
            var pt = ShotTracerMath.point(on: arc, t: eased)
            pt.t = linear
            return pt
        }
        return FlightCurve(points: pts, flightDuration: max(0.4, flightDuration))
    }

    /// Summarizes the curve as a BezierArc for Start / Apex / Land drag handles.
    var bezierSummary: BezierArc {
        var ctrl = ShotTracerMath.controlPoint(start: start, apex: apex, end: end)
        ctrl.y = max(-0.18, ctrl.y)
        return ShotTracerMath.clampedToFrame(
            BezierArc(start: start, control: ctrl, end: end, apex: apex)
        )
    }
}

enum ShotTracerMath {
    static func smooth(_ points: [TracePoint], window: Int = 3) -> [TracePoint] {
        guard points.count >= 2 else { return points }
        let w = max(1, window)
        return points.indices.map { i in
            let lo = max(0, i - w)
            let hi = min(points.count - 1, i + w)
            let slice = points[lo...hi]
            let x = slice.map(\.x).reduce(0, +) / Double(slice.count)
            let y = slice.map(\.y).reduce(0, +) / Double(slice.count)
            return TracePoint(x: x, y: y, t: points[i].t)
        }
    }

    static func quadraticArc(from points: [TracePoint]) -> BezierArc? {
        let cleaned = smooth(points)
        guard let start = cleaned.first, let end = cleaned.last, cleaned.count >= 2 else { return nil }
        let apex = cleaned.min(by: { $0.y < $1.y }) ?? cleaned[cleaned.count / 2]
        let lift = min(0.08, max(0.02, abs(start.y - apex.y) * 0.15))
        let control = TracePoint(
            x: apex.x,
            y: max(0.02, apex.y - lift),
            t: apex.t
        )
        return BezierArc(start: start, control: control, end: end, apex: apex)
    }

    static func point(on arc: BezierArc, t: Double) -> TracePoint {
        let u = 1 - t
        let x = u * u * arc.start.x + 2 * u * t * arc.control.x + t * t * arc.end.x
        let y = u * u * arc.start.y + 2 * u * t * arc.control.y + t * t * arc.end.y
        return TracePoint(x: x, y: y, t: t)
    }

    /// Manual seed: golfer taps launch, apex, and landing. Always usable when auto detect fails.
    static func arcFromManualSeeds(launch: TracePoint, apex: TracePoint, landing: TracePoint) -> BezierArc {
        BezierArc(
            start: launch,
            control: controlPoint(start: launch, apex: apex, end: landing),
            end: landing,
            apex: apex
        )
    }

    /// Broadcast tracer tapers from a thicker tee stroke to a finer landing stroke.
    static func tracerStrokeWidth(t: Double, base: Double = 7.0) -> Double {
        let clamped = min(max(t, 0), 1)
        return max(1.6, base * (1.0 - 0.58 * clamped))
    }

    static func landingPulse(progress: Double) -> Double {
        guard progress >= 0.88 else { return 0 }
        let local = (progress - 0.88) / 0.12
        return 0.45 + 0.55 * abs(sin(local * .pi * 3))
    }

    static func clampHandle(_ value: Double) -> Double {
        min(max(value, 0.02), 0.98)
    }

    static func normalizedHandles(
        start: TracePoint,
        apex: TracePoint,
        land: TracePoint
    ) -> (TracePoint, TracePoint, TracePoint) {
        (
            TracePoint(x: clampHandle(start.x), y: clampHandle(start.y), t: start.t),
            TracePoint(x: clampHandle(apex.x), y: clampHandle(apex.y), t: apex.t),
            TracePoint(x: clampHandle(land.x), y: clampHandle(land.y), t: land.t)
        )
    }

    static let defaultHandles = (
        start: TracePoint(x: 0.18, y: 0.78, t: 0),
        apex: TracePoint(x: 0.50, y: 0.26, t: 0.5),
        land: TracePoint(x: 0.84, y: 0.74, t: 1)
    )
}

/// Where the oriented video is drawn inside a view (aspect-fit letterboxing).
struct TracerVideoRect: Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

enum TracerCoordinateSpace {
    /// Display size after applying the track's preferred transform (portrait iPhone clips are stored landscape).
    static func orientedSize(naturalSize: CGSize, preferredTransform: CGAffineTransform) -> CGSize {
        let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        return CGSize(width: abs(rect.width), height: abs(rect.height))
    }

    static func aspectFitRect(content: CGSize, in bounds: CGSize) -> TracerVideoRect {
        guard content.width > 0, content.height > 0, bounds.width > 0, bounds.height > 0 else {
            return TracerVideoRect(x: 0, y: 0, width: Double(bounds.width), height: Double(bounds.height))
        }
        let scale = min(bounds.width / content.width, bounds.height / content.height)
        let w = content.width * scale
        let h = content.height * scale
        return TracerVideoRect(
            x: Double((bounds.width - w) / 2),
            y: Double((bounds.height - h) / 2),
            width: Double(w),
            height: Double(h)
        )
    }

    /// Normalized video point (top-left origin, oriented) -> point in the view,
    /// applying similarity stabilization (scale around frame center + translation).
    static func viewPoint(_ point: TracePoint, in rect: TracerVideoRect, offset: TraceOffset = .zero) -> CGPoint {
        let u = 0.5 + offset.scale * (point.x - 0.5) + offset.dx
        let v = 0.5 + offset.scale * (point.y - 0.5) + offset.dy
        return CGPoint(
            x: rect.x + u * rect.width,
            y: rect.y + v * rect.height
        )
    }

    /// View point -> normalized video point. Returns nil when the touch is outside the video.
    static func normalizedPoint(_ point: CGPoint, in rect: TracerVideoRect, clamp: Bool = false) -> TracePoint? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        var x = (Double(point.x) - rect.x) / rect.width
        var y = (Double(point.y) - rect.y) / rect.height
        if !clamp && (x < -0.02 || x > 1.02 || y < -0.02 || y > 1.02) { return nil }
        x = min(max(x, 0.0), 1.0)
        y = min(max(y, 0.0), 1.0)
        return TracePoint(x: x, y: y, t: 0)
    }
}

/// Normalized scene shift + zoom caused by camera motion, relative to the impact frame.
struct TraceOffset: Equatable, Sendable {
    var dx: Double
    var dy: Double
    var scale: Double

    init(dx: Double, dy: Double, scale: Double = 1.0) {
        self.dx = dx
        self.dy = dy
        self.scale = scale
    }

    static let zero = TraceOffset(dx: 0, dy: 0, scale: 1.0)
}

struct StabilizationSample: Equatable, Sendable {
    var t: Double
    var offset: TraceOffset
}

extension ShotTracerMath {
    static func controlPoint(start: TracePoint, apex: TracePoint, end: TracePoint) -> TracePoint {
        TracePoint(
            x: 2 * apex.x - 0.5 * (start.x + end.x),
            y: 2 * apex.y - 0.5 * (start.y + end.y),
            t: 0.5
        )
    }

    static func broadcastArc(
        ball: TracePoint,
        landing: TracePoint? = nil,
        apex apexOverride: TracePoint? = nil,
        horizonY: Double = 0.44
    ) -> BezierArc {
        let start = TracePoint(x: clampHandle(ball.x), y: clampHandle(ball.y), t: ball.t)
        let horizon = min(max(horizonY, 0.15), 0.70)
        let land: TracePoint
        if let landing {
            land = TracePoint(x: clampHandle(landing.x), y: clampHandle(landing.y), t: 1)
        } else {
            let towardCenter = (0.5 - start.x) * 0.4
            let landX = clampHandle(start.x + towardCenter + (start.x <= 0.55 ? 0.24 : -0.24))
            var landY = horizon + 0.01
            if landY > start.y - 0.12 { landY = start.y - 0.12 }
            land = TracePoint(x: landX, y: clampHandle(max(0.10, landY)), t: 1)
        }
        let apex: TracePoint
        if let apexOverride {
            apex = TracePoint(x: clampHandle(apexOverride.x), y: clampHandle(apexOverride.y), t: 0.5)
        } else {
            let ax = clampHandle((start.x + land.x) / 2 + (land.x - start.x) * 0.05)
            let ceiling = min(start.y, land.y)
            let ay = clampHandle(max(0.06, min(ceiling - 0.16, horizon - 0.18)))
            apex = TracePoint(x: ax, y: ay, t: 0.5)
        }
        return BezierArc(start: start, control: controlPoint(start: start, apex: apex, end: land), end: land, apex: apex)
    }

    static func arcStaysInsideFrame(_ arc: BezierArc, margin: Double = 0.0) -> Bool {
        for i in 0...48 {
            let p = point(on: arc, t: Double(i) / 48)
            if p.x < margin || p.x > 1 - margin || p.y < margin || p.y > 1 - margin { return false }
            if !p.x.isFinite || !p.y.isFinite { return false }
        }
        return true
    }

    static func clampedToFrame(_ arc: BezierArc) -> BezierArc {
        if arcStaysInsideFrame(arc) { return arc }
        var apex = arc.apex
        for _ in 0..<12 {
            apex.y = min(0.98, apex.y + 0.03)
            apex.x = min(max(apex.x, 0.04), 0.96)
            let candidate = BezierArc(
                start: arc.start,
                control: controlPoint(start: arc.start, apex: apex, end: arc.end),
                end: arc.end,
                apex: apex
            )
            if arcStaysInsideFrame(candidate) { return candidate }
        }
        return broadcastArc(ball: arc.start)
    }

    static func offset(at time: Double, samples: [StabilizationSample]) -> TraceOffset {
        guard let first = samples.first else { return .zero }
        if time <= first.t { return first.offset }
        guard let last = samples.last else { return .zero }
        if time >= last.t { return last.offset }
        for i in 1..<samples.count {
            let a = samples[i - 1]
            let b = samples[i]
            if time <= b.t {
                let span = max(b.t - a.t, 1e-6)
                let f = (time - a.t) / span
                return TraceOffset(
                    dx: a.offset.dx + (b.offset.dx - a.offset.dx) * f,
                    dy: a.offset.dy + (b.offset.dy - a.offset.dy) * f,
                    scale: a.offset.scale + (b.offset.scale - a.offset.scale) * f
                )
            }
        }
        return last.offset
    }

    /// Zero-phase forward-backward EMA smoother for stabilization samples (eliminates jitter without phase lag).
    static func smoothStabilization(_ samples: [StabilizationSample], alpha: Double = 0.28) -> [StabilizationSample] {
        guard samples.count >= 3 else { return samples }
        let a = min(max(alpha, 0.05), 0.95)
        var out = samples
        for i in 1..<out.count {
            out[i].offset.dx = a * out[i].offset.dx + (1 - a) * out[i - 1].offset.dx
            out[i].offset.dy = a * out[i].offset.dy + (1 - a) * out[i - 1].offset.dy
            out[i].offset.scale = a * out[i].offset.scale + (1 - a) * out[i - 1].offset.scale
        }
        for i in stride(from: out.count - 2, through: 0, by: -1) {
            out[i].offset.dx = a * out[i].offset.dx + (1 - a) * out[i + 1].offset.dx
            out[i].offset.dy = a * out[i].offset.dy + (1 - a) * out[i + 1].offset.dy
            out[i].offset.scale = a * out[i].offset.scale + (1 - a) * out[i + 1].offset.scale
        }
        return out
    }

    /// Tracer growth: hidden before impact, grows over `flight` seconds, then stays complete.
    static func growthProgress(time: Double, impact: Double, flight: Double = 1.8) -> Double {
        guard time >= impact else { return 0 }
        return min(1, (time - impact) / max(flight, 0.1))
    }
}
