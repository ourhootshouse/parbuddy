import CoreGraphics
import Foundation

/// Shared broadcast-quality CoreGraphics shot-tracer renderer.
/// Used identically by both live 60/120Hz SwiftUI playback and AVAssetWriter video export.
enum ShotTracerRenderer {
    struct Style: Sendable {
        var primaryColor: CGColor
        var glowColor: CGColor
        var coreColor: CGColor
        var baseWidthFraction: Double

        static let broadcastEmerald = Style(
            primaryColor: CGColor(red: 0.22, green: 0.96, blue: 0.54, alpha: 1.0),
            glowColor: CGColor(red: 0.16, green: 0.90, blue: 0.48, alpha: 1.0),
            coreColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            baseWidthFraction: 0.0085
        )
    }

    /// Draws the broadcast-style tracer into `ctx` in top-left-origin view/canvas coordinates.
    static func draw(
        in ctx: CGContext,
        curve: FlightCurve,
        rect: TracerVideoRect,
        progress: Double,
        offset: TraceOffset = .zero,
        pulsePhase: Double = 0.0,
        style: Style = .broadcastEmerald
    ) {
        let clamped = min(max(progress, 0.0), 1.0)
        guard clamped > 0.002, curve.points.count >= 2 else { return }

        // Collect visible points up to `clamped`, appending the exact interpolated head.
        var cgPoints: [CGPoint] = []
        cgPoints.reserveCapacity(curve.points.count + 1)
        for pt in curve.points where pt.t <= clamped {
            cgPoints.append(TracerCoordinateSpace.viewPoint(pt, in: rect, offset: offset))
        }
        let headNorm = curve.point(at: clamped)
        let headCG = TracerCoordinateSpace.viewPoint(headNorm, in: rect, offset: offset)
        if let last = cgPoints.last {
            if hypot(last.x - headCG.x, last.y - headCG.y) > 0.25 {
                cgPoints.append(headCG)
            }
        } else {
            cgPoints.append(headCG)
        }
        guard cgPoints.count >= 2 else { return }

        let baseWidth = max(2.2, min(rect.width, rect.height) * style.baseWidthFraction)

        ctx.saveGState()
        ctx.setShouldAntialias(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Pass 1: Wide soft outer broadcast bloom (single smooth path).
        let fullPath = smoothPath(through: cgPoints)
        ctx.saveGState()
        ctx.setShadow(
            offset: .zero,
            blur: CGFloat(baseWidth * 2.6),
            color: style.glowColor.copy(alpha: 0.72)
        )
        ctx.addPath(fullPath)
        ctx.setStrokeColor(style.glowColor.copy(alpha: 0.26) ?? style.glowColor)
        ctx.setLineWidth(CGFloat(baseWidth * 2.7))
        ctx.strokePath()
        ctx.restoreGState()

        // Pass 2: Tapered, fading-tail saturated neon trail + crisp white leading core.
        // Rendered in overlapping smooth sub-spans so width and opacity taper continuously.
        let segmentCount = cgPoints.count - 1
        let buckets = min(24, max(6, segmentCount))
        for b in 0..<buckets {
            let i0 = (b * segmentCount) / buckets
            let i1 = max(i0 + 1, ((b + 1) * segmentCount) / buckets)
            guard i1 <= segmentCount else { continue }
            let subPts = Array(cgPoints[i0...i1])
            let rel = Double(b + 1) / Double(buckets) // 0 at tee -> 1 at head
            let alpha = 0.28 + 0.72 * pow(rel, 0.70)
            let midWidth = baseWidth * (0.90 + 0.55 * rel)

            let subPath = smoothPath(through: subPts)
            ctx.addPath(subPath)
            ctx.setStrokeColor(style.primaryColor.copy(alpha: alpha * 0.92) ?? style.primaryColor)
            ctx.setLineWidth(CGFloat(midWidth))
            ctx.strokePath()

            if rel > 0.22 {
                let coreAlpha = min(1.0, (rel - 0.15) * 1.15)
                ctx.addPath(subPath)
                ctx.setStrokeColor(style.coreColor.copy(alpha: coreAlpha * 0.92) ?? style.coreColor)
                ctx.setLineWidth(CGFloat(baseWidth * (0.34 + 0.22 * rel)))
                ctx.strokePath()
            }
        }

        // Pass 3: Bright leading ball orb while flying, or pulsing landing ring when complete.
        if clamped < 0.99 {
            let orbRadius = CGFloat(baseWidth * 0.95)
            ctx.saveGState()
            ctx.setShadow(
                offset: .zero,
                blur: CGFloat(baseWidth * 2.4),
                color: style.primaryColor.copy(alpha: 0.95)
            )
            ctx.setFillColor(style.coreColor)
            ctx.fillEllipse(in: CGRect(
                x: headCG.x - orbRadius,
                y: headCG.y - orbRadius,
                width: orbRadius * 2,
                height: orbRadius * 2
            ))
            ctx.restoreGState()
        } else {
            let pulse = 0.5 + 0.5 * abs(sin(pulsePhase * .pi * 2.0))
            let ringRadius = CGFloat(baseWidth * (1.8 + pulse * 1.1))
            ctx.setStrokeColor(style.primaryColor.copy(alpha: 0.85) ?? style.primaryColor)
            ctx.setLineWidth(CGFloat(max(1.8, baseWidth * 0.36)))
            ctx.strokeEllipse(in: CGRect(
                x: headCG.x - ringRadius,
                y: headCG.y - ringRadius,
                width: ringRadius * 2,
                height: ringRadius * 2
            ))
            let dotRadius = CGFloat(baseWidth * 0.72)
            ctx.setFillColor(style.coreColor)
            ctx.fillEllipse(in: CGRect(
                x: headCG.x - dotRadius,
                y: headCG.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            ))
        }

        ctx.restoreGState()
    }

    /// Convenience overload for legacy BezierArc callers.
    static func draw(
        in ctx: CGContext,
        arc: BezierArc,
        rect: TracerVideoRect,
        progress: Double,
        offset: TraceOffset = .zero,
        pulsePhase: Double = 0.0,
        style: Style = .broadcastEmerald
    ) {
        draw(
            in: ctx,
            curve: FlightCurve.from(arc: arc),
            rect: rect,
            progress: progress,
            offset: offset,
            pulsePhase: pulsePhase,
            style: style
        )
    }

    /// Builds a C1-smooth quadratic midpoint path through `points`.
    private static func smoothPath(through points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for i in 1..<(points.count - 1) {
            let mid = CGPoint(
                x: (points[i].x + points[i + 1].x) * 0.5,
                y: (points[i].y + points[i + 1].y) * 0.5
            )
            path.addQuadCurve(to: mid, control: points[i])
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}
