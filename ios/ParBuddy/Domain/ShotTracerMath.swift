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
        // Control point lifted so the curve passes near the observed apex.
        let control = TracePoint(
            x: apex.x,
            y: apex.y - max(8, abs(start.y - apex.y) * 0.15),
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
        BezierArc(start: launch, control: apex, end: landing, apex: apex)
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
