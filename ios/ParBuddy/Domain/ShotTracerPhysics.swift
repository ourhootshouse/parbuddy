import CoreGraphics
import Foundation

enum ShotShapePreset: String, CaseIterable, Identifiable, Sendable {
    case draw
    case straight
    case fade

    var id: String { rawValue }

    var label: String {
        switch self {
        case .draw: return "Draw"
        case .straight: return "Straight"
        case .fade: return "Fade"
        }
    }

    /// Default Hook (-1) ... Slice (+1) curve value.
    var defaultCurve: Double {
        switch self {
        case .draw: return -0.45
        case .straight: return 0.0
        case .fade: return 0.45
        }
    }

    /// Default initial launch direction in degrees (opposite to curve so ball works back toward target).
    var defaultLaunchDirDeg: Double {
        switch self {
        case .draw: return 3.8
        case .straight: return 0.5
        case .fade: return -3.8
        }
    }
}

enum ShotHeightPreset: String, CaseIterable, Identifiable, Sendable {
    case low
    case mid
    case high

    var id: String { rawValue }

    var label: String {
        switch self {
        case .low: return "Low"
        case .mid: return "Mid"
        case .high: return "High"
        }
    }

    var launchAngleDeg: Double {
        switch self {
        case .low: return 11.5
        case .mid: return 15.8
        case .high: return 20.5
        }
    }

    var ballSpeedMS: Double {
        switch self {
        case .low: return 61.0
        case .mid: return 59.0
        case .high: return 56.0
        }
    }
}

struct ShotShapeConfig: Equatable, Sendable {
    var shape: ShotShapePreset
    /// -1.0 = heavy hook (left), 0.0 = straight, +1.0 = heavy slice (right).
    var curveAmount: Double
    var height: ShotHeightPreset

    init(
        shape: ShotShapePreset = .draw,
        curveAmount: Double? = nil,
        height: ShotHeightPreset = .mid
    ) {
        self.shape = shape
        self.curveAmount = min(max(curveAmount ?? shape.defaultCurve, -1.0), 1.0)
        self.height = height
    }

    static let defaultConfig = ShotShapeConfig(shape: .draw, curveAmount: -0.45, height: .mid)

    enum StorageKey {
        static let shape = "parbuddy.tracer.lastShape"
        static let curve = "parbuddy.tracer.lastCurve"
        static let height = "parbuddy.tracer.lastHeight"
    }

    static func loadSaved(defaults: UserDefaults = .standard) -> ShotShapeConfig {
        let shape = defaults.string(forKey: StorageKey.shape).flatMap(ShotShapePreset.init(rawValue:)) ?? .draw
        let height = defaults.string(forKey: StorageKey.height).flatMap(ShotHeightPreset.init(rawValue:)) ?? .mid
        let curve = defaults.object(forKey: StorageKey.curve) != nil
            ? defaults.double(forKey: StorageKey.curve)
            : shape.defaultCurve
        return ShotShapeConfig(shape: shape, curveAmount: curve, height: height)
    }

    func save(defaults: UserDefaults = .standard) {
        defaults.set(shape.rawValue, forKey: StorageKey.shape)
        defaults.set(curveAmount, forKey: StorageKey.curve)
        defaults.set(height.rawValue, forKey: StorageKey.height)
    }
}

struct BallFlightPoint3D: Equatable, Sendable {
    var t: Double
    var x: Double // meters right (+x) / left (-x)
    var y: Double // meters up (+y)
    var z: Double // meters downrange (+z)
}

struct PhysicsFlightParams: Equatable, Sendable {
    var speedMS: Double
    var launchAngleDeg: Double
    var launchDirDeg: Double
    var curve: Double // -1..+1
    var vanishU: Double
    var focalY: Double
}

/// 3D aerodynamic golf-ball flight model, down-the-line pinhole camera projection,
/// and least-squares trajectory fitter.
enum ShotTracerPhysics {
    /// Integrates 3D golf ball flight using RK2 with gravity, quadratic drag,
    /// decaying backspin lift (asymmetric apex ~58–62% carry, steeper descent),
    /// and Magnus lateral spin.
    static func simulate3D(
        speedMS: Double = 59.0,
        launchAngleDeg: Double = 15.8,
        launchDirDeg: Double = 3.2,
        curve: Double = -0.45,
        maxDuration: Double = 5.2,
        dt: Double = 0.04
    ) -> [BallFlightPoint3D] {
        let speed = min(max(speedMS, 30.0), 85.0)
        let el = min(max(launchAngleDeg, 5.0), 36.0) * .pi / 180.0
        let az = min(max(launchDirDeg, -22.0), 22.0) * .pi / 180.0
        let spinCurve = min(max(curve, -1.2), 1.2)

        var vx = speed * cos(el) * sin(az)
        var vy = speed * sin(el)
        var vz = speed * cos(el) * cos(az)
        var x = 0.0
        var y = 0.0
        var z = 0.0
        var t = 0.0

        let g = 9.81
        let cd = 0.0046
        let cl0 = 0.0038

        func accel(_ vx: Double, _ vy: Double, _ vz: Double, _ tNow: Double) -> (Double, Double, Double) {
            let v = sqrt(vx * vx + vy * vy + vz * vz) + 1e-6
            let spinDecay = exp(-0.28 * tNow)
            let ax = -cd * v * vx + spinCurve * 0.0024 * spinDecay * v * vz
            let ay = -cd * v * vy - g + cl0 * spinDecay * v * vz
            let az_ = -cd * v * vz
            return (ax, ay, az_)
        }

        var points: [BallFlightPoint3D] = [BallFlightPoint3D(t: 0, x: 0, y: 0, z: 0)]
        while t < maxDuration {
            let (ax1, ay1, az1) = accel(vx, vy, vz, t)
            let vxm = vx + 0.5 * dt * ax1
            let vym = vy + 0.5 * dt * ay1
            let vzm = vz + 0.5 * dt * az1
            let (ax2, ay2, az2) = accel(vxm, vym, vzm, t + 0.5 * dt)

            let nx = x + dt * vxm
            let ny = y + dt * vym
            let nz = z + dt * vzm
            vx += dt * ax2
            vy += dt * ay2
            vz += dt * az2
            t += dt

            if ny <= 0.0 && t > 0.3 {
                let frac = y / max(y - ny, 1e-6)
                points.append(BallFlightPoint3D(
                    t: (t - dt) + frac * dt,
                    x: x + frac * (nx - x),
                    y: 0.0,
                    z: z + frac * (nz - z)
                ))
                break
            }
            x = nx; y = ny; z = nz
            points.append(BallFlightPoint3D(t: t, x: x, y: y, z: z))
        }
        return points
    }

    /// Projects a 3D flight trajectory into normalized camera coordinates (top-left origin),
    /// anchored exactly at `ball` and `horizonY`.
    static func project(
        _ pts3D: [BallFlightPoint3D],
        ball: TracePoint,
        horizonY: Double,
        vanishU: Double,
        aspectRatio: Double = 9.0 / 16.0,
        camDist: Double = 4.2,
        focalY: Double = 0.84
    ) -> FlightCurve {
        guard let last = pts3D.last, pts3D.count >= 2 else {
            return FlightCurve.from(arc: ShotTracerMath.broadcastArc(ball: ball, horizonY: horizonY))
        }
        let horizon = min(max(horizonY, 0.16), 0.68)
        let ballV = max(ball.y, horizon + 0.08)
        let hCam = max(0.30, (ballV - horizon) * camDist / focalY)
        // Compensate horizontal focal length for frame aspect ratio (portrait vs landscape).
        let focalX = focalY / max(aspectRatio, 0.4)
        let tEnd = max(last.t, 0.4)

        var projected = pts3D.map { pt -> TracePoint in
            let denom = pt.z + camDist
            let u = vanishU + ((ball.x - vanishU) * camDist + focalX * pt.x) / denom
            let v = horizon + focalY * (hCam - pt.y) / denom
            return TracePoint(x: u, y: v, t: pt.t / tEnd)
        }

        // Gently keep the projected arc inside the visible frame without clipping into flat lines.
        let minY = projected.map(\.y).min() ?? 0.2
        if minY < 0.06 {
            let scaleY = (ball.y - 0.06) / max(ball.y - minY, 1e-4)
            projected = projected.map { p in
                TracePoint(x: p.x, y: ball.y - (ball.y - p.y) * scaleY, t: p.t)
            }
        }
        projected = projected.map { p in
            TracePoint(
                x: min(max(p.x, 0.03), 0.97),
                y: min(max(p.y, 0.04), 0.96),
                t: p.t
            )
        }
        // Guarantee exact ball start.
        projected[0] = TracePoint(x: ball.x, y: ball.y, t: 0)
        return FlightCurve(points: projected, flightDuration: tEnd)
    }

    /// Fits a physically plausible 3D trajectory to the ball origin, horizon, optional landing point,
    /// optional tracked in-flight points, and user shot-shape priors using least-squares coordinate search.
    static func fit(
        ball: TracePoint,
        horizonY: Double = 0.46,
        landing: TracePoint? = nil,
        trackedPoints: [TracePoint] = [],
        config: ShotShapeConfig = .defaultConfig,
        aspectRatio: Double = 9.0 / 16.0,
        perspective: TracerCameraPerspective = .downTheLine
    ) -> FlightCurve {
        let clampedBall = TracePoint(
            x: ShotTracerMath.clampHandle(ball.x),
            y: ShotTracerMath.clampHandle(ball.y),
            t: 0
        )
        let isPOV = perspective == .pov
        let camDist = isPOV ? 2.1 : 4.2
        let baseFocalY = isPOV ? 0.68 : 0.84
        let horizon = min(max(isPOV ? min(horizonY, 0.42) : horizonY, 0.18), 0.65)
        let defaultVanish = landing?.x ?? (clampedBall.x <= 0.52 ? min(0.62, clampedBall.x + 0.08) : max(0.38, clampedBall.x - 0.10))

        // Base parameters from user's shot-shape & height priors.
        let baseCurve = config.curveAmount
        // Start line opens slightly opposite to the curve so the arch stays open and broadcast-clear.
        let baseDir = -baseCurve * 7.5 + (clampedBall.x <= 0.52 ? 0.6 : -0.6)
        var params = PhysicsFlightParams(
            speedMS: config.height.ballSpeedMS,
            launchAngleDeg: config.height.launchAngleDeg,
            launchDirDeg: baseDir,
            curve: baseCurve,
            vanishU: defaultVanish,
            focalY: baseFocalY
        )

        let hasObservations = landing != nil || trackedPoints.count >= 2
        if hasObservations {
            func loss(_ p: PhysicsFlightParams) -> Double {
                let pts3D = simulate3D(
                    speedMS: p.speedMS,
                    launchAngleDeg: p.launchAngleDeg,
                    launchDirDeg: p.launchDirDeg,
                    curve: p.curve
                )
                let curve = project(
                    pts3D,
                    ball: clampedBall,
                    horizonY: horizon,
                    vanishU: p.vanishU,
                    aspectRatio: aspectRatio,
                    camDist: camDist,
                    focalY: p.focalY
                )
                var cost = 0.0
                // Weak prior toward user's chosen shape/height.
                cost += 0.0008 * pow(p.launchAngleDeg - config.height.launchAngleDeg, 2)
                cost += 0.0015 * pow(p.curve - baseCurve, 2)

                if let landing {
                    let end = curve.end
                    let dx = end.x - landing.x
                    let dy = end.y - landing.y
                    cost += 2.5 * (dx * dx + dy * dy)
                }

                if !trackedPoints.isEmpty {
                    for obs in trackedPoints {
                        let frac = min(max(obs.t / max(curve.flightDuration, 0.5), 0.02), 0.98)
                        let pred = curve.point(at: frac)
                        let dx = pred.x - obs.x
                        let dy = pred.y - obs.y
                        cost += 3.0 * (dx * dx + dy * dy)
                    }
                }
                return cost
            }

            // Coordinate-descent least squares refinement (fast: ~40 evaluations, < 2ms on iPhone).
            var bestLoss = loss(params)
            var stepAngle = 2.4
            var stepDir = 2.2
            var stepCurve = 0.18
            var stepVanish = 0.05

            for _ in 0..<4 {
                for delta in [-stepAngle, stepAngle] {
                    var cand = params
                    cand.launchAngleDeg = min(max(cand.launchAngleDeg + delta, 8.0), 28.0)
                    let c = loss(cand)
                    if c < bestLoss { bestLoss = c; params = cand }
                }
                for delta in [-stepDir, stepDir] {
                    var cand = params
                    cand.launchDirDeg = min(max(cand.launchDirDeg + delta, -14.0), 14.0)
                    let c = loss(cand)
                    if c < bestLoss { bestLoss = c; params = cand }
                }
                for delta in [-stepCurve, stepCurve] {
                    var cand = params
                    cand.curve = min(max(cand.curve + delta, -1.0), 1.0)
                    let c = loss(cand)
                    if c < bestLoss { bestLoss = c; params = cand }
                }
                for delta in [-stepVanish, stepVanish] {
                    var cand = params
                    cand.vanishU = min(max(cand.vanishU + delta, 0.12), 0.88)
                    let c = loss(cand)
                    if c < bestLoss { bestLoss = c; params = cand }
                }
                stepAngle *= 0.55
                stepDir *= 0.55
                stepCurve *= 0.55
                stepVanish *= 0.55
            }
        }

        let pts3D = simulate3D(
            speedMS: params.speedMS,
            launchAngleDeg: params.launchAngleDeg,
            launchDirDeg: params.launchDirDeg,
            curve: params.curve
        )
        return project(
            pts3D,
            ball: clampedBall,
            horizonY: horizon,
            vanishU: params.vanishU,
            aspectRatio: aspectRatio,
            camDist: camDist,
            focalY: params.focalY
        )
    }

    /// Maps real elapsed time since impact into normalized flight progress (0...1).
    /// Because `FlightCurve.points` are spaced by real 3D physics timestamps, linear normalized
    /// time naturally produces fast launch off the clubface, slower hang near apex, and steeper descent!
    static func flightProgress(elapsed: Double, flightDuration: Double) -> Double {
        guard elapsed > 0 else { return 0 }
        return min(1.0, elapsed / max(flightDuration, 0.4))
    }
}
