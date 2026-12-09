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
    /// Switching takes a strictly straight run of `switchDistance` points the
    /// other way: no more than `straightness` points of drift per point along
    /// the run, plus `straightSlack`. Anything more diagonal restarts the run.
    static let switchDistance: CGFloat = 24
    static let straightness: CGFloat = 0.2  // about 11°
    static let straightSlack: CGFloat = 3

    // MARK: Hours (horizontal)

    /// Hours per full screen width of drag (about 10pt per hour on most
    /// iPhones); the hour moves from where it was, so nothing jumps when drag
    /// mode starts.
    static let hoursAcrossScreen: Double = 40
    /// Holding the finger this close to a screen edge keeps moving the hour that
    /// way. Hours loop (11 PM wraps to midnight and back), so every hour is
    /// reachable from any press point.
    static let edgeZone: CGFloat = 28
    static let edgeHoursPerSecond: Double = 3

    // MARK: Minutes (vertical)

    /// Minutes move in 5s, `coarsePoints` per step, at any speed. Up is later.
    /// Minutes loop within the hour (:59 wraps to :00) and never change the hour.
    static let coarseMinutes = 5
    static let coarsePoints: CGFloat = 14
    /// Resting on a minute for `fineAfterPause` switches to single minutes,
    /// `finePoints` per step, until the drag speeds past `fineMaxSpeed`.
    static let fineAfterPause: TimeInterval = 0.3
    static let finePoints: CGFloat = 9
    static let fineMaxSpeed: Double = 150
    /// How long the minute wheel takes to spread its 5s apart and fade in the
    /// 1s between them (and the reverse). The wheel keeps its position throughout.
    static let fineTransition: TimeInterval = 0.25
    /// Below this speed (points per second) the finger counts as resting.
    static let restingSpeed: Double = 15
    /// How quickly the measured speed follows the finger (seconds).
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
    /// 5, or 1 after resting on a minute.
    private(set) var stepMinutes = T.coarseMinutes
    /// 0 shows only 5s on the minute wheel, 1 shows every minute; eases between.
    private(set) var fineness: Double = 0
    /// Minutes the wheel still has to glide to center the chosen minute after
    /// resting into single minutes; eases to 0.
    private var settle: Double = 0

    /// The hour where the current horizontal stretch began, and how far it has gone.
    private var baseHour: Int
    private var hourTravel: Double = 0
    private var last: CGPoint
    private var lastTime: TimeInterval
    private var lastMoving: TimeInterval
    /// Movement before a direction is picked.
    private var unlocked = CGSize.zero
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

    /// How far the hour wheel sits between rows, from -0.5 to 0.5 (positive is toward later).
    var hourFraction: Double {
        axis == .hours ? hourTravel - hourTravel.rounded() : 0
    }

    /// Where the minute wheel's center sits, in minutes, between whole values:
    /// the chosen minute plus how far the drag has gone toward the next one.
    /// Can run below 0 or past 59 near the wrap.
    var minutePosition: Double {
        guard axis == .minutes else { return Double(minute) + settle }
        let fraction = Double(pending / stepPoints)
        let direction = fraction >= 0 ? 1 : -1
        let neighbor = Self.minute(after: minute, step: stepMinutes, direction: direction)
        let gap = Double(((neighbor - minute) * direction + 60) % 60)
        return Double(minute) + fraction * (gap == 0 ? 60 : gap) + settle
    }

    private var stepPoints: CGFloat { stepMinutes == 1 ? T.finePoints : T.coarsePoints }

    /// Feeds the finger's position. Call it on every move and on a steady timer
    /// while held, so edge movement and resting register when the finger is still.
    mutating func update(to point: CGPoint, at time: TimeInterval) {
        let dt = max(time - lastTime, 0.001)
        lastTime = time
        let dx = point.x - last.x
        let dy = last.y - point.y  // up is positive
        last = point

        let instant = Double(hypot(dx, dy)) / dt
        speed += (instant - speed) * (1 - exp(-dt / T.speedSmoothing))
        if instant > T.restingSpeed { lastMoving = time }

        switch axis {
        case nil:
            unlocked.width += dx
            unlocked.height += dy
            if hypot(unlocked.width, unlocked.height) >= T.lockDistance {
                // The movement that picked the direction counts toward it.
                if abs(unlocked.width) >= abs(unlocked.height) {
                    lock(.hours)
                    moveHours(by: unlocked.width)
                } else {
                    lock(.minutes)
                    moveMinutes(by: unlocked.height)
                }
            }
        case let current?:
            let (along, other) = current == .hours ? (dx, dy) : (dy, dx)
            runOther += other
            runSame += along
            if abs(runSame) > abs(runOther) * T.straightness + T.straightSlack {
                runOther = 0
                runSame = 0
            }
            if abs(runOther) >= T.switchDistance {
                let next: Axis = current == .hours ? .minutes : .hours
                let carried = runOther
                lock(next)
                if next == .hours { moveHours(by: carried) } else { moveMinutes(by: carried) }
            } else if current == .hours {
                moveHours(by: dx)
            } else {
                moveMinutes(by: dy)
            }
        }

        if axis == .minutes {
            if stepMinutes != 1, time - lastMoving >= T.fineAfterPause {
                // Stay on the 5 nearest the center (the chosen minute) and
                // glide the wheel onto it, rather than picking a minute between.
                settle = minutePosition - Double(minute)
                stepMinutes = 1
                pending = 0
            } else if stepMinutes == 1, speed > T.fineMaxSpeed {
                setStep(T.coarseMinutes)
            }
        }
        let target: Double = stepMinutes == 1 ? 1 : 0
        let change = dt / T.fineTransition
        fineness = target > fineness ? min(target, fineness + change) : max(target, fineness - change)
        settle *= max(0, 1 - dt / (T.fineTransition / 3))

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
    }

    /// Changes the step without moving the wheel: the minute becomes the one
    /// nearest the wheel's current center (any minute for 1s, a multiple of 5
    /// for 5s), and what's left over stays as drag in progress.
    private mutating func setStep(_ step: Int) {
        let center = minutePosition
        settle = 0
        stepMinutes = step
        let nearest = (center / Double(step)).rounded() * Double(step)
        minute = ((Int(nearest) % 60) + 60) % 60
        pending = CGFloat((center - nearest) / Double(step)) * stepPoints
    }

    private mutating func lock(_ new: Axis) {
        axis = new
        runOther = 0
        runSame = 0
        pending = 0
        baseHour = hour
        hourTravel = 0
        stepMinutes = T.coarseMinutes
    }

    private mutating func moveHours(by dx: CGFloat) {
        hourTravel += Double(dx / (width / CGFloat(T.hoursAcrossScreen)))
    }

    private mutating func moveMinutes(by dy: CGFloat) {
        // Like the hours, the value changes halfway between rows, so the minute
        // in the middle is always the one closest to the wheel's center, and
        // resting into single minutes keeps the one you see there.
        pending += dy
        while abs(pending) > stepPoints / 2 {
            let direction = pending > 0 ? 1 : -1
            pending -= CGFloat(direction) * stepPoints
            minute = Self.minute(after: minute, step: stepMinutes, direction: direction)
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
