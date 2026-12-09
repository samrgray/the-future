import Foundation
import CoreGraphics

/// Knobs for the hold-and-drag time picker. Tune these freely; nothing else
/// depends on their exact values.
enum TimeScrubTuning {
    /// How long to hold the time before drag mode starts.
    static let holdDuration: TimeInterval = 0.3

    // MARK: Direction

    /// Only one direction counts at a time: sideways for hours, up and down for
    /// minutes. The first `lockDistance` points of movement pick the direction.
    static let lockDistance: CGFloat = 10
    /// Two ways to switch between hours and minutes:
    /// 1. Pause: after the finger rests for `pauseToRepick`, the next
    ///    `lockDistance` of movement picks the direction afresh.
    /// 2. A straight run: `switchDistance` points in the other direction, staying
    ///    within `straightness` (sideways points per point along the run, plus
    ///    `straightSlack`). Anything more diagonal restarts the run, so
    ///    diagonals never switch.
    static let pauseToRepick: TimeInterval = 0.18
    /// Below this speed (points per second) the finger counts as resting.
    static let restingSpeed: Double = 15
    static let switchDistance: CGFloat = 26
    static let straightness: CGFloat = 0.36  // about 20°
    static let straightSlack: CGFloat = 5

    // MARK: Hours (horizontal)

    /// Hour ticks across the full screen width; the hour moves one tick at a
    /// time from where it was, so nothing jumps when drag mode starts.
    static let hoursAcrossScreen: Double = 24
    /// Holding the finger this close to a screen edge keeps moving the hour that
    /// way. Hours loop (11 PM wraps to midnight and back), so every hour is
    /// reachable from any press point.
    static let edgeZone: CGFloat = 28
    static let edgeHoursPerSecond: Double = 3

    // MARK: Minutes (vertical, velocity-sensitive)

    /// Step sizes by vertical speed, slowest first. Dragging at least `minSpeed`
    /// points per second moves `minutes` per `points` dragged, snapping to
    /// multiples of the step. Normal drags move 5 minutes; only a very slow
    /// drag moves 1. Up is later, down is earlier. Minutes loop within
    /// the hour (:59 wraps to :00) and never change the hour.
    struct Step { let minSpeed: Double; let minutes: Int; let points: CGFloat }
    static let steps: [Step] = [
        Step(minSpeed: 0, minutes: 1, points: 8),
        Step(minSpeed: 70, minutes: 5, points: 14),
    ]
    /// How quickly the measured speed follows the finger (seconds). Higher is
    /// smoother but slower to drop back to one-minute steps when you slow down.
    static let speedSmoothing: Double = 0.06
}

/// Turns finger movement into an hour and minute. Pure state, no UI, so it
/// can be reasoned about (and tested) on its own.
struct TimeScrubber {
    private typealias T = TimeScrubTuning

    enum Axis: Equatable { case hours, minutes }

    let width: CGFloat
    let startX: CGFloat

    private(set) var hour: Int
    private(set) var minute: Int
    /// Which part the drag is changing; nil until the finger has moved enough to tell.
    private(set) var axis: Axis?
    /// The minute step the current speed gives, for the readout.
    private(set) var stepMinutes = 1

    /// The hour where the current horizontal stretch began, and how far it has gone.
    private var baseHour: Int
    private var hourTravel: Double = 0
    private var last: CGPoint
    private var lastTime: TimeInterval
    /// Movement before a direction is picked (at the start, or after a pause).
    private var unlocked = CGSize.zero
    private var picking = true
    /// When the finger last moved faster than resting speed.
    private var lastMoving: TimeInterval
    /// The current run toward a switch: along the other direction, and along this one.
    private var runOther: CGFloat = 0
    private var runSame: CGFloat = 0
    private var speed: Double = 0
    /// Vertical points not yet turned into a step (up is positive).
    private var pending: CGFloat = 0

    init(hour: Int, minute: Int, at point: CGPoint, width: CGFloat, time: TimeInterval) {
        self.width = max(width, 1)
        startX = point.x
        self.hour = hour
        self.minute = minute
        baseHour = hour
        last = point
        lastTime = time
        lastMoving = time
    }

    /// Feeds the finger's position. Call it on every move and on a steady timer
    /// while held, so edge movement and slowing down register when the finger is still.
    /// Returns whether the time or the direction changed.
    @discardableResult
    mutating func update(to point: CGPoint, at time: TimeInterval) -> Bool {
        let before = (hour, minute, axis)
        let dt = max(time - lastTime, 0.001)
        lastTime = time
        let dx = point.x - last.x
        let dy = last.y - point.y  // up is positive
        last = point

        let instant = Double(abs(dy)) / dt
        speed += (instant - speed) * (1 - exp(-dt / T.speedSmoothing))

        if hypot(dx, dy) / dt > T.restingSpeed {
            lastMoving = time
        } else if !picking, time - lastMoving >= T.pauseToRepick {
            // A pause: the next movement picks the direction afresh.
            picking = true
            unlocked = .zero
        }

        if picking {
            unlocked.width += dx
            unlocked.height += dy
            if hypot(unlocked.width, unlocked.height) >= T.lockDistance {
                // The movement that picked the direction counts toward it.
                lastMoving = time
                if abs(unlocked.width) >= abs(unlocked.height) {
                    lock(.hours)
                    moveHours(by: unlocked.width)
                } else {
                    lock(.minutes)
                    moveMinutes(by: unlocked.height)
                }
            }
        } else if let current = axis {
            let (along, other) = current == .hours ? (dx, dy) : (dy, dx)
            runOther += other
            runSame += along
            if abs(runSame) > abs(runOther) * T.straightness + T.straightSlack {
                runOther = 0
                runSame = 0
            }
            if abs(runOther) >= T.switchDistance {
                lock(current == .hours ? .minutes : .hours)
            } else if current == .hours {
                moveHours(by: dx)
            } else {
                moveMinutes(by: dy)
            }
        }

        if axis == .hours {
            // Holding near an edge keeps going, whether or not the finger moves.
            let tick = width / CGFloat(T.hoursAcrossScreen)
            if point.x < T.edgeZone && point.x < startX - tick {
                hourTravel -= T.edgeHoursPerSecond * dt
            } else if point.x > width - T.edgeZone && point.x > startX + tick {
                hourTravel += T.edgeHoursPerSecond * dt
            }
            let raw = baseHour + Int(hourTravel.rounded())
            hour = ((raw % 24) + 24) % 24
        }

        return before.0 != hour || before.1 != minute || before.2 != axis
    }

    private mutating func lock(_ new: Axis) {
        axis = new
        picking = false
        runOther = 0
        runSame = 0
        pending = 0
        baseHour = hour
        hourTravel = 0
    }

    private mutating func moveHours(by dx: CGFloat) {
        hourTravel += Double(dx / (width / CGFloat(T.hoursAcrossScreen)))
    }

    private mutating func moveMinutes(by dy: CGFloat) {
        let step = T.steps.last(where: { speed >= $0.minSpeed }) ?? T.steps[0]
        stepMinutes = step.minutes
        pending += dy
        while abs(pending) >= step.points {
            let direction = pending > 0 ? 1 : -1
            pending -= CGFloat(direction) * step.points
            let next = direction > 0
                ? (minute / step.minutes + 1) * step.minutes
                : ((minute + step.minutes - 1) / step.minutes - 1) * step.minutes
            minute = ((next % 60) + 60) % 60
        }
    }
}
