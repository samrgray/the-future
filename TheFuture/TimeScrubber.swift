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
    /// Switching between hours and minutes takes both a pause and a straight
    /// move: after the finger rests for `pauseToRepick`, its next
    /// `switchDistance` points switch only if they head the other way within
    /// `straightness` (sideways points per point along, plus `straightSlack`).
    /// Anything else, including any diagonal, carries on with the current part.
    static let pauseToRepick: TimeInterval = 0.18
    /// Below this speed (points per second) the finger counts as resting.
    static let restingSpeed: Double = 15
    static let switchDistance: CGFloat = 18
    static let straightness: CGFloat = 0.36  // about 20°
    static let straightSlack: CGFloat = 4

    // MARK: Readout wheels

    /// How long the wheels take to roll one row; 0 changes instantly.
    static let wheelRoll: TimeInterval = 0.08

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
            let distance = hypot(unlocked.width, unlocked.height)
            if let current = axis {
                // After a pause: switch only on a straight move the other way.
                let (along, other) = current == .hours
                    ? (unlocked.width, unlocked.height)
                    : (unlocked.height, unlocked.width)
                let straight = abs(along) <= abs(other) * T.straightness + T.straightSlack
                if !straight {
                    // Not a switch; the movement so far counts for the current part.
                    lastMoving = time
                    lock(current)
                    move(current, by: along)
                } else if distance >= T.switchDistance {
                    let next: Axis = current == .hours ? .minutes : .hours
                    lastMoving = time
                    lock(next)
                    move(next, by: other)
                }
            } else if distance >= T.lockDistance {
                // The first movement picks the direction, and counts toward it.
                lastMoving = time
                if abs(unlocked.width) >= abs(unlocked.height) {
                    lock(.hours)
                    moveHours(by: unlocked.width)
                } else {
                    lock(.minutes)
                    moveMinutes(by: unlocked.height)
                }
            }
        } else if axis == .hours {
            moveHours(by: dx)
        } else if axis == .minutes {
            moveMinutes(by: dy)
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
        pending = 0
        baseHour = hour
        hourTravel = 0
    }

    private mutating func move(_ part: Axis, by distance: CGFloat) {
        if part == .hours { moveHours(by: distance) } else { moveMinutes(by: distance) }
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
            minute = Self.minute(after: minute, step: step.minutes, direction: direction)
        }
    }

    /// The next minute up (1) or down (-1), snapped to multiples of `step`, looping within the hour.
    static func minute(after minute: Int, step: Int, direction: Int) -> Int {
        let next = direction > 0
            ? (minute / step + 1) * step
            : ((minute + step - 1) / step - 1) * step
        return ((next % 60) + 60) % 60
    }
}
