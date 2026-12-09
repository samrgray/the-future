import Foundation
import CoreGraphics

/// Knobs for the hold-and-drag time picker. Tune these freely; nothing else
/// depends on their exact values.
enum TimeScrubTuning {
    /// How long to hold the time before drag mode starts.
    static let holdDuration: TimeInterval = 0.3

    // MARK: Hours (horizontal)

    /// false: the hour moves relative to where you pressed, one hour per
    /// `screen width / hoursAcrossScreen`, so nothing jumps when drag mode starts.
    /// true: the finger's position across the screen is the hour (left edge
    /// midnight, right edge 11 PM), so the hour jumps to wherever you pressed.
    static let absoluteHours = false
    /// Hour ticks across the full screen width.
    static let hoursAcrossScreen: Double = 24
    /// Relative mode only: holding the finger this close to a screen edge keeps
    /// moving the hour that way, so every hour is reachable from any press point.
    static let edgeZone: CGFloat = 28
    static let edgeHoursPerSecond: Double = 3

    // MARK: Minutes (vertical, velocity-sensitive)

    /// Step sizes by vertical speed, slowest first. Dragging at least `minSpeed`
    /// points per second moves `minutes` per `points` dragged, snapping to
    /// multiples of the step. Up is later, down is earlier.
    struct Step { let minSpeed: Double; let minutes: Int; let points: CGFloat }
    static let steps: [Step] = [
        Step(minSpeed: 0, minutes: 1, points: 7),
        Step(minSpeed: 220, minutes: 5, points: 14),
        Step(minSpeed: 550, minutes: 10, points: 18),
        Step(minSpeed: 1000, minutes: 15, points: 22),
    ]
    /// How quickly the measured speed follows the finger (seconds). Higher is
    /// smoother but slower to drop back to one-minute steps when you slow down.
    static let speedSmoothing: Double = 0.06
    /// Minutes running past :59 or below :00 carry into the hour.
    static let minutesCarryIntoHour = true
}

/// Turns finger movement into an hour and minute. Pure state, no UI, so it
/// can be reasoned about (and tested) on its own.
struct TimeScrubber {
    private typealias T = TimeScrubTuning

    let width: CGFloat
    let startX: CGFloat
    let startHour: Int
    /// The earliest allowed time, in minutes after midnight.
    let lowerBound: Int

    private(set) var hour: Int
    private(set) var minute: Int
    /// The minute step the current speed gives, for the readout.
    private(set) var stepMinutes = 1

    /// Hours added to the finger's mapping by edge movement, minute carries, and
    /// clamping, so the hour keeps following the finger without dead zones.
    private var shift: Double = 0
    private var lastY: CGFloat
    private var lastTime: TimeInterval
    private var speed: Double = 0
    /// Vertical points not yet turned into a step (up is positive).
    private var pending: CGFloat = 0

    private static let lastMinute = 23 * 60 + 59

    init(hour: Int, minute: Int, lowerBound: Int = 0, at point: CGPoint, width: CGFloat, time: TimeInterval) {
        self.width = max(width, 1)
        startX = point.x
        startHour = hour
        self.lowerBound = min(max(lowerBound, 0), Self.lastMinute)
        self.hour = hour
        self.minute = minute
        lastY = point.y
        lastTime = time
    }

    var totalMinutes: Int { hour * 60 + minute }

    /// Feeds the finger's position. Call it on every move and on a steady timer
    /// while held, so edge movement and slowing down register when the finger is still.
    /// Returns whether the time changed.
    @discardableResult
    mutating func update(to point: CGPoint, at time: TimeInterval) -> Bool {
        let before = totalMinutes
        let dt = max(time - lastTime, 0.001)
        lastTime = time

        // Hours.
        if !T.absoluteHours {
            let tick = width / CGFloat(T.hoursAcrossScreen)
            if point.x < T.edgeZone && point.x < startX - tick {
                shift -= T.edgeHoursPerSecond * dt
            } else if point.x > width - T.edgeZone && point.x > startX + tick {
                shift += T.edgeHoursPerSecond * dt
            }
        }
        var raw = rawHour(at: point.x) + shift
        let lowestHour = Double(lowerBound / 60)
        if raw < lowestHour - 0.49 { shift += lowestHour - 0.49 - raw; raw = lowestHour - 0.49 }
        if raw > 23.49 { shift -= raw - 23.49; raw = 23.49 }
        hour = Int(raw.rounded())

        // Minutes.
        let dy = lastY - point.y
        lastY = point.y
        let instant = Double(abs(dy)) / dt
        speed += (instant - speed) * (1 - exp(-dt / T.speedSmoothing))
        let step = T.steps.last(where: { speed >= $0.minSpeed }) ?? T.steps[0]
        stepMinutes = step.minutes
        pending += dy
        while abs(pending) >= step.points {
            let direction = pending > 0 ? 1 : -1
            pending -= CGFloat(direction) * step.points
            stepMinute(direction, by: step.minutes)
        }

        clampToLowerBound()
        return totalMinutes != before
    }

    private func rawHour(at x: CGFloat) -> Double {
        if T.absoluteHours {
            return Double(x / width) * T.hoursAcrossScreen - 0.5
        }
        let tick = width / CGFloat(T.hoursAcrossScreen)
        return Double(startHour) + Double((x - startX) / tick)
    }

    private mutating func stepMinute(_ direction: Int, by size: Int) {
        if T.minutesCarryIntoHour {
            let total = totalMinutes
            let next = direction > 0
                ? (total / size + 1) * size
                : ((total + size - 1) / size - 1) * size
            let clamped = min(max(next, 0), Self.lastMinute)
            let newHour = clamped / 60
            shift += Double(newHour - hour)
            hour = newHour
            minute = clamped % 60
        } else {
            let next = direction > 0
                ? (minute / size + 1) * size
                : ((minute + size - 1) / size - 1) * size
            minute = ((next % 60) + 60) % 60
        }
    }

    private mutating func clampToLowerBound() {
        guard totalMinutes < lowerBound else { return }
        let newHour = lowerBound / 60
        shift += Double(newHour - hour)
        hour = newHour
        minute = lowerBound % 60
    }
}
