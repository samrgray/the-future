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
    /// While dragging one part, movement heading more than this far off its
    /// direction (drift per point along; 0.7 is about 35°) is ignored, so the
    /// curve of a turn toward the other direction can't change it.
    static let turnGate: Double = 0.7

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
    /// -1: dragging right goes earlier, so the hour strip (earlier hours on the
    /// left) moves with the finger, like the minute wheel. 1: right is later.
    static let hourDragDirection: Double = -1

    // MARK: Minutes (vertical)

    /// Minutes move in 5s, `coarsePoints` per step, at any speed. Up is later.
    /// Minutes loop within the hour (:59 wraps to :00) and never change the hour.
    static let coarseMinutes = 5
    static let coarsePoints: CGFloat = 14
    /// Resting on a minute for `fineAfterPause` switches to single minutes,
    /// `finePoints` per step, for the rest of the drag.
    static let fineAfterPause: TimeInterval = 0.7
    static let finePoints: CGFloat = 9
    /// How long the minute wheel takes to spread its 5s apart and fade in the
    /// 1s between them (and the reverse). The wheel keeps its position throughout.
    static let fineTransition: TimeInterval = 0.25
    /// Below this speed (points per second) the finger counts as resting.
    static let restingSpeed: Double = 15
    /// How quickly the measured speed follows the finger (seconds).
    static let speedSmoothing: Double = 0.06

    // MARK: Wheels

    /// How much the wheels cling to each value before snapping to the next:
    /// 1 follows the finger evenly; higher holds each value longer, then moves
    /// quickly through the change.
    static let wheelDetent: Double = 4
    /// The wheels follow that shaped position through a quick spring (time
    /// constant in seconds), so when a value changes the wheel settles onto
    /// the new number over a few frames instead of jumping there in one.
    static let wheelSnapTime: Double = 0.045
    /// How far toward the next value (in rows) the drag must go before the value
    /// changes: 0.5 is halfway; higher makes each value stickier, so drifting a
    /// little while turning to the other direction can't change it. Past it,
    /// the wheel snaps to the new value.
    static let valueStickiness: Double = 0.8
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
    /// Whole hours moved from `baseHour`; changes only once `hourTravel` passes
    /// it by `valueStickiness`.
    private var hourSteps = 0
    /// What the wheels show, eased toward where the drag puts them: hours from
    /// `baseHour`, and the minute wheel's center in minutes.
    private var shownHours: Double = 0
    private var shownMinute: Double
    private var last: CGPoint
    private var lastTime: TimeInterval
    private var lastMoving: TimeInterval
    /// Movement before a direction is picked.
    private var unlocked = CGSize.zero
    /// The current run toward a switch: along the other direction, and along this one.
    private var runOther: CGFloat = 0
    private var runSame: CGFloat = 0
    /// Where things stood when the current run began. A switch goes back to
    /// it, so drift during the turn doesn't move the part being left.
    private var runStart: (hourTravel: Double, hourSteps: Int, minute: Int, pending: CGFloat) = (0, 0, 0, 0)
    private var speed: Double = 0
    /// Smoothed finger velocity (points per second; y up), for its direction.
    private var velocity = CGVector.zero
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
        shownMinute = Double(minute)
        // A minute that isn't a multiple of 5 starts in single minutes.
        if minute % T.coarseMinutes != 0 {
            stepMinutes = 1
            fineness = 1
        }
    }

    /// How far the hour wheel sits between rows, from -0.5 to 0.5 (positive is
    /// toward later), shaped by `wheelDetent`.
    var hourFraction: Double {
        axis == .hours ? shownHours - Double(hourSteps) : 0
    }

    /// Where the minute wheel's center sits, in minutes, between whole values:
    /// the chosen minute plus how far the drag has gone toward the next one,
    /// shaped by `wheelDetent`. Can run below 0 or past 59 near the wrap.
    var minutePosition: Double { shownMinute }

    /// Maps a drag of -stickiness...stickiness rows onto -0.5...0.5 of wheel
    /// turn, flat near 0 and steep near the change.
    private static func detent(_ fraction: Double) -> Double {
        let sign: Double = fraction < 0 ? -1 : 1
        return sign * 0.5 * pow(min(abs(fraction) / T.valueStickiness, 1), T.wheelDetent)
    }

    private func minutePosition(shaped: Bool) -> Double {
        guard axis == .minutes else { return Double(minute) + settle }
        let raw = Double(pending / stepPoints)
        let fraction = shaped ? Self.detent(raw) : raw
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
        let smoothing = 1 - exp(-dt / T.speedSmoothing)
        speed += (instant - speed) * smoothing
        velocity.dx += (dx / dt - velocity.dx) * smoothing
        velocity.dy += (dy / dt - velocity.dy) * smoothing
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
                startRun()
            }
            if abs(runOther) >= T.switchDistance {
                let next: Axis = current == .hours ? .minutes : .hours
                // Undo whatever the turn itself did to the part being left.
                hourTravel = runStart.hourTravel
                hourSteps = runStart.hourSteps
                minute = runStart.minute
                pending = runStart.pending
                hour = ((baseHour + hourSteps) % 24 + 24) % 24
                // The new part starts from rest: the run that made the switch
                // doesn't count toward it, so the first move is a single step.
                lock(next)
            } else {
                // Only movement heading along this part's direction counts; a
                // curve toward the other direction is a turn, not a change.
                let (v, w) = current == .hours
                    ? (abs(velocity.dx), abs(velocity.dy))
                    : (abs(velocity.dy), abs(velocity.dx))
                if Double(w) <= Double(v) * T.turnGate {
                    if current == .hours { moveHours(by: dx) } else { moveMinutes(by: dy) }
                }
            }
        }

        if axis == .minutes {
            if stepMinutes != 1, time - lastMoving >= T.fineAfterPause {
                // Stay on the 5 nearest the center (the chosen minute) and
                // glide the wheel onto it, rather than picking a minute between.
                settle = minutePosition(shaped: true) - Double(minute)
                stepMinutes = 1
                pending = 0
            }
        }
        let target: Double = stepMinutes == 1 ? 1 : 0
        let change = dt / T.fineTransition
        fineness = target > fineness ? min(target, fineness + change) : max(target, fineness - change)
        settle *= max(0, 1 - dt / (T.fineTransition / 3))
        defer { ease(dt) }

        if axis == .hours {
            // Holding near an edge keeps going, whether or not the finger moves.
            let tick = width / CGFloat(T.hoursAcrossScreen)
            if point.x < T.edgeZone && point.x < startX - tick {
                hourTravel -= T.hourDragDirection * T.edgeHoursPerSecond * dt
            } else if point.x > width - T.edgeZone && point.x > startX + tick {
                hourTravel += T.hourDragDirection * T.edgeHoursPerSecond * dt
            }
            while hourTravel - Double(hourSteps) > T.valueStickiness { hourSteps += 1 }
            while hourTravel - Double(hourSteps) < -T.valueStickiness { hourSteps -= 1 }
            hour = ((baseHour + hourSteps) % 24 + 24) % 24
        }
    }

    /// Single minutes stay on across switches, unless you leave the minutes on
    /// a multiple of 5 for the hours; then the minute wheel goes back to 5s.
    /// Moves what the wheels show toward where the drag puts them.
    private mutating func ease(_ dt: TimeInterval) {
        let k = 1 - exp(-dt / T.wheelSnapTime)
        let hoursTarget = axis == .hours
            ? Double(hourSteps) + Self.detent(hourTravel - Double(hourSteps))
            : Double(hourSteps)
        shownHours += (hoursTarget - shownHours) * k
        // Minutes loop, so ease the short way round.
        let minuteTarget = minutePosition(shaped: true)
        var gap = (minuteTarget - shownMinute).truncatingRemainder(dividingBy: 60)
        if gap > 30 { gap -= 60 } else if gap < -30 { gap += 60 }
        shownMinute = minuteTarget - gap * (1 - k)
    }

    private mutating func lock(_ new: Axis) {
        axis = new
        if new == .hours, minute % T.coarseMinutes == 0 {
            stepMinutes = T.coarseMinutes
        }
        pending = 0
        baseHour = hour
        hourTravel = 0
        hourSteps = 0
        shownHours = 0
        startRun()
    }

    private mutating func startRun() {
        runOther = 0
        runSame = 0
        runStart = (hourTravel, hourSteps, minute, pending)
    }

    private mutating func moveHours(by dx: CGFloat) {
        hourTravel += T.hourDragDirection * Double(dx / (width / CGFloat(T.hoursAcrossScreen)))
    }

    private mutating func moveMinutes(by dy: CGFloat) {
        // Like the hours, the value changes only past `valueStickiness` of a
        // row, and the wheel (shaped by the same amount) snaps there, so the
        // minute you see in the middle is the chosen one.
        pending += dy
        while abs(pending) > stepPoints * CGFloat(T.valueStickiness) {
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
