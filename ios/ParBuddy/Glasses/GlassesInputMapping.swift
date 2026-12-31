import Foundation
import MWDATInputs

/// What a glasses input should do in the round.
enum GlassesInputAction: Equatable {
    case scoreNudge(Int)
    case scoreConfirm
    case scorePrompt
    case voice
    case captureClip
    /// +1 next hole, −1 previous hole.
    case holeStep(Int)
    /// On-display Refresh button: redraw the HUD without changing the round.
    case wake
    /// On-display fallback button to upload logs immediately.
    case sendLogs
    case none
}

/// A glasses input event, decoupled from the SDK delivery.
enum GlassesInput: Equatable {
    case nav(NavDirection, InputSource)
    case select(InputSource)
    case back(InputSource)
    case button(ButtonType, InputSource)
    case capture(CapturePressType, InputSource)
    case drag(DragAction, dx: Float, dy: Float, InputSource)

    init(_ event: InputEvent) {
        switch event {
        case .nav(let direction, let source, _):
            self = .nav(direction, source)
        case .select(let source, _):
            self = .select(source)
        case .back(let source, _):
            self = .back(source)
        case .button(let type, let source, _):
            self = .button(type, source)
        case .capture(let press, let source, _):
            self = .capture(press, source)
        case .drag(let action, _, _, let dx, let dy, let source, _):
            self = .drag(action, dx: dx, dy: dy, source)
        @unknown default:
            self = .back(event.source)
        }
    }

    var logDescription: String {
        switch self {
        case .nav(let direction, let source):
            return "nav \(direction) from \(source)"
        case .select(let source):
            return "select from \(source)"
        case .back(let source):
            return "back from \(source)"
        case .button(let type, let source):
            return "button \(type) from \(source)"
        case .capture(let press, let source):
            return "capture \(press) from \(source)"
        case .drag(let action, let dx, let dy, let source):
            return "drag \(action) dx=\(Int(dx)) dy=\(Int(dy)) from \(source)"
        }
    }
}

/// Maps glasses inputs to round actions. The same mapping applies on or off the course.
///
/// - Swipe up / down: score +1 / −1.
/// - Swipe right / left: next / previous hole.
/// - Tap or pinch (select): confirm the score, or open score entry.
/// - Action button: open score entry.
/// - Capture button hold or double-press: voice. Short press: POV clip.
/// - Back: ignored.
/// - Neural Band drags: resolved into a swipe when the finger lifts.
struct GlassesInputMapper {
    /// Minimum travel, in the SDK's drag units, before a drag counts as a swipe.
    static let dragThreshold: Float = 24

    private var dragDX: Float = 0
    private var dragDY: Float = 0
    private var dragging = false

    mutating func action(for input: GlassesInput) -> GlassesInputAction {
        switch input {
        case .nav(let direction, _):
            switch direction {
            case .up: return .scoreNudge(1)
            case .down: return .scoreNudge(-1)
            case .right: return .holeStep(1)
            case .left: return .holeStep(-1)
            }
        case .select:
            return .scoreConfirm
        case .back:
            return .none
        case .button:
            return .scorePrompt
        case .capture(let press, _):
            switch press {
            case .hold, .doublePress:
                return .voice
            case .shortPress:
                return .captureClip
            }
        case .drag(let action, let dx, let dy, _):
            switch action {
            case .down:
                dragging = true
                dragDX = 0
                dragDY = 0
                return .none
            case .move:
                if dragging {
                    dragDX += dx
                    dragDY += dy
                }
                return .none
            case .up:
                guard dragging else { return .none }
                dragging = false
                dragDX += dx
                dragDY += dy
                return Self.swipe(dx: dragDX, dy: dragDY)
            }
        }
    }

    static func swipe(dx: Float, dy: Float) -> GlassesInputAction {
        let ax = abs(dx), ay = abs(dy)
        guard max(ax, ay) >= dragThreshold else { return .none }
        if ax > ay {
            return .holeStep(dx > 0 ? 1 : -1)
        }
        // Screen-style coordinates: negative dy is upward.
        return .scoreNudge(dy < 0 ? 1 : -1)
    }
}

extension GlassesInputAction {
    var logDescription: String {
        switch self {
        case .scoreNudge(let delta): return delta > 0 ? "score +1" : "score −1"
        case .scoreConfirm: return "confirm score"
        case .scorePrompt: return "open score entry"
        case .voice: return "voice"
        case .captureClip: return "POV clip"
        case .holeStep(let delta): return delta > 0 ? "next hole" : "previous hole"
        case .wake: return "refresh HUD"
        case .sendLogs: return "send logs"
        case .none: return "no action"
        }
    }
}
