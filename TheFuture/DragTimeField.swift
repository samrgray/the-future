import SwiftUI
import UIKit

/// What the editor shows over the form while a time is held: the live time
/// (the finger covers the field itself), or a hint after a plain tap.
struct TimeScrubReadout: Equatable {
    var label: String
    var time: Date
    var stepMinutes: Int
    /// The part being dragged, once the finger has picked a direction.
    var axis: TimeScrubber.Axis? = nil
    /// How far each wheel sits between rows, so they follow the finger.
    var hourFraction: Double = 0
    /// The minute wheel's center in minutes, and how far it shows single minutes (0 to 1).
    var minutePosition: Double = 0
    var minuteFineness: Double = 0
    var isHint = false
}

/// The readout shared by an editor's time fields. Observable, so only the
/// overlay that reads `readout` redraws as the finger moves; the editor reads
/// just `isShown` and `isDragging`, which change once per drag.
@Observable
final class TimeScrubState {
    private(set) var readout: TimeScrubReadout?
    private(set) var isShown = false
    private(set) var isDragging = false

    func set(_ new: TimeScrubReadout?) {
        readout = new
        let shown = new != nil
        let dragging = new.map { !$0.isHint } ?? false
        // Only on a real change, so the editor isn't redrawn every frame.
        if shown != isShown { isShown = shown }
        if dragging != isDragging { isDragging = dragging }
    }
}

/// Shows the readout at the top of the editor while there is one.
struct TimeScrubOverlay: View {
    let state: TimeScrubState

    var body: some View {
        if let readout = state.readout {
            TimeScrubReadoutView(readout: readout)
                .padding(.top, 8)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
        }
    }
}

/// A time that changes by holding it, then dragging: sideways for the hour,
/// up and down for minutes (faster drags take bigger steps).
struct DragTimeField: View {
    let label: String
    let time: Date
    /// Shown in red when not being dragged, such as an end before its start.
    var isInvalid = false
    let onChange: (Date) -> Void
    /// Where the live readout goes; only the overlay reads it, so the form
    /// doesn't redraw on every frame of a drag.
    let scrub: TimeScrubState

    @State private var driver = ScrubDriver()
    @State private var active = false
    /// The event's zone for this time; the field shows that zone's clock.
    @Environment(\.timeZone) private var timeZone

    private var cal: Calendar {
        var cal = Calendar.current
        cal.timeZone = timeZone
        return cal
    }

    var body: some View {
        Self.timeText(time, in: timeZone)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                active ? Color(.systemFill) : Color(.tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .foregroundStyle(isInvalid && !active ? Color.red : Color.primary)
            .scaleEffect(active ? 1.1 : 1)
            .animation(.snappy(duration: 0.15), value: active)
            .contentShape(Rectangle())
            .onTapGesture { showHint() }
            .gesture(TimeDragRecognizer(
                onBegan: begin,
                onChanged: { driver.move(to: $0) },
                onEnded: end
            ))
            .accessibilityElement()
            .accessibilityLabel("\(label) time")
            .accessibilityValue(time.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)))
            .accessibilityAdjustableAction { direction in
                let minutes = direction == .increment ? 5 : -5
                onChange(time.addingTimeInterval(TimeInterval(minutes * 60)))
            }
    }

    /// "9:05 AM": room for a two-digit hour, digits of equal width, and room for
    /// the wider of AM and PM keep every character in place while dragging.
    static func timeText(_ time: Date, in zone: TimeZone = .current) -> some View {
        var cal = Calendar.current
        cal.timeZone = zone
        let hour = cal.component(.hour, from: time)
        let minute = cal.component(.minute, from: time)
        return HStack(spacing: 4) {
            HStack(spacing: 0) {
                ZStack(alignment: .trailing) {
                    Text("00").hidden()
                    Text(String(hour % 12 == 0 ? 12 : hour % 12))
                }
                Text(String(format: ":%02d", minute))
            }
            .monospacedDigit()
            ZStack(alignment: .leading) {
                Text(cal.amSymbol).hidden()
                Text(cal.pmSymbol).hidden()
                Text(hour < 12 ? cal.amSymbol : cal.pmSymbol)
            }
        }
    }

    private func begin(at point: CGPoint, width: CGFloat) {
        let cal = self.cal
        let day = time
        active = true
        driver.begin(
            hour: cal.component(.hour, from: day),
            minute: cal.component(.minute, from: day),
            at: point,
            width: width
        ) { scrubber in
            guard let new = cal.date(bySettingHour: scrubber.hour, minute: scrubber.minute, second: 0, of: day) else { return }
            if new != time { onChange(new) }
            scrub.set(TimeScrubReadout(
                label: label, time: new, stepMinutes: scrubber.stepMinutes, axis: scrubber.axis,
                hourFraction: scrubber.hourFraction,
                minutePosition: scrubber.minutePosition, minuteFineness: scrubber.fineness
            ))
        }
        // A minute that isn't a multiple of 5 opens in single minutes.
        let minute = cal.component(.minute, from: time)
        let fine = minute % TimeScrubTuning.coarseMinutes != 0
        scrub.set(TimeScrubReadout(label: label, time: time,
                                   stepMinutes: fine ? 1 : TimeScrubTuning.coarseMinutes,
                                   minutePosition: Double(minute), minuteFineness: fine ? 1 : 0))
    }

    private func end() {
        driver.end()
        active = false
        scrub.set(nil)
    }

    private func showHint() {
        let hint = TimeScrubReadout(label: label, time: time, stepMinutes: TimeScrubTuning.coarseMinutes, isHint: true)
        scrub.set(hint)
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if scrub.readout == hint { scrub.set(nil) }
        }
    }
}

/// Holds the scrubber between gesture callbacks and re-feeds the last finger
/// position on a timer, so holding near an edge or slowing down takes effect
/// even when the finger is still.
@MainActor
final class ScrubDriver {
    private var scrubber: TimeScrubber?
    private var lastPoint = CGPoint.zero
    private var timer: Timer?
    private var emit: ((TimeScrubber) -> Void)?
    private let selection = UISelectionFeedbackGenerator()

    func begin(hour: Int, minute: Int, at point: CGPoint, width: CGFloat,
               emit: @escaping (TimeScrubber) -> Void) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        selection.prepare()
        scrubber = TimeScrubber(hour: hour, minute: minute,
                                at: point, width: width, time: CACurrentMediaTime())
        lastPoint = point
        self.emit = emit
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.feed(self.lastPoint)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func move(to point: CGPoint) {
        lastPoint = point
        feed(point)
    }

    func end() {
        timer?.invalidate()
        timer = nil
        scrubber = nil
        emit = nil
    }

    private func feed(_ point: CGPoint) {
        guard var scrubber else { return }
        let before = (scrubber.hour, scrubber.minute, scrubber.axis, scrubber.stepMinutes)
        scrubber.update(to: point, at: CACurrentMediaTime())
        self.scrubber = scrubber
        if scrubber.stepMinutes == 1 && before.3 != 1 {
            // Settling into single minutes gets its own, firmer tap.
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else if before.0 != scrubber.hour || before.1 != scrubber.minute || before.2 != scrubber.axis {
            selection.selectionChanged()
            selection.prepare()
        }
        // Every frame, so the wheels follow the finger between values.
        emit?(scrubber)
    }
}

/// A long press that keeps reporting the finger in window coordinates after
/// it's recognized. Once it begins it blocks the form's scrolling and the
/// sheet's swipe to dismiss, so the drag belongs to the time.
struct TimeDragRecognizer: UIGestureRecognizerRepresentable {
    var onBegan: (CGPoint, CGFloat) -> Void
    var onChanged: (CGPoint) -> Void
    var onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = TimeScrubTuning.holdDuration
        recognizer.allowableMovement = 10
        recognizer.numberOfTouchesRequired = 1
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = recognizer.location(in: nil)
        switch recognizer.state {
        case .began:
            let width = recognizer.view?.window?.bounds.width ?? 390
            onBegan(point, width)
        case .changed:
            onChanged(point)
        case .ended, .cancelled, .failed:
            onEnded()
        default:
            break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject {}
}

/// The live time shown at the top of the editor while dragging, as hour and
/// minute wheels like a standard picker. The wheels only show the drag, and
/// follow the finger between values; they aren't touched themselves.
struct TimeScrubReadoutView: View {
    let readout: TimeScrubReadout

    @Environment(\.timeZone) private var timeZone
    private var cal: Calendar {
        var cal = Calendar.current
        cal.timeZone = timeZone
        return cal
    }
    private var hour: Int { cal.component(.hour, from: readout.time) }
    private var minute: Int { cal.component(.minute, from: readout.time) }

    var body: some View {
        VStack(spacing: 8) {
            if readout.isHint {
                Text("Hold the time, then drag")
                    .font(.headline)
                Text("Sideways for the hour, up and down for minutes. Rest on a minute for single minutes.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text(readout.label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                wheels
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .allowsHitTesting(false)
    }

    /// Every minute near the center, laid out by value. With only 5s showing,
    /// five minutes share a row's height and the 1s between are invisible; as
    /// single minutes come in, the spacing grows to a row each and the 1s fade
    /// in, around a center that doesn't move.
    private var minuteRows: [TimeWheel.Row] {
        let center = readout.minutePosition
        let f = readout.minuteFineness
        let eased = f * f * (3 - 2 * f)
        let rowsPerMinute = 0.2 + 0.8 * eased
        let first = Int(center.rounded(.down)) - 16
        return (first...(first + 33)).compactMap { (k: Int) -> TimeWheel.Row? in
            let position = (Double(k) - center) * rowsPerMinute
            guard abs(position) < 3 else { return nil }
            let value = ((k % 60) + 60) % 60
            let visibility = value % 5 == 0 || value == minute ? 1 : eased
            return TimeWheel.Row(id: k, label: String(format: "%02d", value),
                                 position: position, visibility: visibility)
        }
    }

    private static let colonWidth: CGFloat = 14
    private static let bandWidth = HourWheel.columnWidth + colonWidth + TimeWheel.width

    private var wheels: some View {
        HStack(spacing: 0) {
            HourWheel(rows: (-4...4).map { (offset: Int) -> TimeWheel.Row in
                let h = ((hour + offset) % 24 + 24) % 24
                return TimeWheel.Row(id: offset, label: String(h % 12 == 0 ? 12 : h % 12),
                                     position: Double(offset) - readout.hourFraction,
                                     caption: h < 12 ? cal.amSymbol : cal.pmSymbol)
            })
            Text(":")
                .font(TimeWheel.font)
                .padding(.bottom, 4)
                .frame(width: Self.colonWidth)
            TimeWheel(rows: minuteRows)
        }
        // The band covers just the chosen time: from the chosen hour's left
        // edge to the minutes, not the earlier hours fading out to the left.
        .background(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.tertiarySystemFill))
                .frame(width: Self.bandWidth, height: TimeWheel.rowHeight)
        }
        // Balance the earlier hours on the left with as much empty room on the
        // right, so the chosen time sits in the middle of the card and screen.
        .padding(.trailing, HourWheel.columnWidth * (HourWheel.visibleColumns - 1))
    }
}

/// The hours as a sideways strip, matching the sideways drag: the chosen hour
/// sits just left of the colon, earlier hours fade out to the left, and later
/// ones fade out fast to the right so they're gone before the minutes. Each
/// hour carries its own small AM or PM underneath.
struct HourWheel: View {
    let rows: [TimeWheel.Row]

    /// Width per hour; labels are centered in it, so the hours are evenly spaced.
    static let columnWidth: CGFloat = 40
    static let captionHeight: CGFloat = 16
    /// How many columns wide the strip is; the chosen hour takes the last.
    static let visibleColumns: CGFloat = 3.2
    /// Columns shown to the left of the chosen hour, fading out.
    static let leftColumns: Double = 2.2
    /// Columns to the right of the chosen hour at which a label is fully gone.
    static let rightFadeColumns: Double = 0.55
    /// true puts later hours on the left, so the strip moves with the finger
    /// (like the minutes) instead of the way a timeline reads.
    static let laterOnLeft = false

    var body: some View {
        // Each hour is placed at an exact point, so columns can't bunch up or
        // drift away from the colon: the chosen hour's column ends at the
        // strip's right edge, beside the colon.
        let width = Self.columnWidth * Self.visibleColumns
        let height = TimeWheel.rowHeight + 2 * Self.captionHeight
        ZStack {
            ForEach(rows) { row in
                let x = Self.laterOnLeft ? -row.position : row.position
                VStack(spacing: 0) {
                    Text(row.label)
                        .font(TimeWheel.font)
                        .lineLimit(1)
                        .frame(width: Self.columnWidth, height: TimeWheel.rowHeight)
                    Text(row.caption ?? "")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.6))
                        .lineLimit(1)
                        .frame(width: Self.columnWidth, height: Self.captionHeight)
                }
                .opacity(x >= 0
                         ? max(0, 1 - x / Self.rightFadeColumns)
                         : max(0, 1 + x / Self.leftColumns))
                .position(
                    x: width - Self.columnWidth / 2 + CGFloat(x) * Self.columnWidth,
                    // The digits sit on the middle line, level with the minutes.
                    y: height / 2 + Self.captionHeight / 2
                )
            }
        }
        .frame(width: width, height: height)
        .transaction { $0.animation = nil }
    }
}

/// One drum of the readout: the current value in the middle, neighbors above
/// and below fading out. Later values sit below, as in iOS pickers, so
/// dragging up rolls them toward the middle.
struct TimeWheel: View {
    struct Row: Identifiable {
        let id: Int
        let label: String
        /// Rows from the middle; positive is later, below.
        let position: Double
        /// Extra fade on top of the drum's own, for minutes fading in and out.
        var visibility: Double = 1
        /// Small text under the label, for AM or PM on each hour.
        var caption: String? = nil
    }

    let rows: [Row]
    var alignment: Alignment = .center

    static let rowHeight: CGFloat = 36
    static let width: CGFloat = 50
    /// Equal-width digits in the system font (whose zero has no slash).
    static let font = Font.system(size: 30, weight: .semibold).monospacedDigit()

    var body: some View {
        ZStack {
            ForEach(rows) { row in
                let distance = abs(row.position)
                Text(row.label)
                    .font(Self.font)
                    .frame(width: Self.width, alignment: alignment)
                    .opacity(row.visibility * (distance <= 1 ? 1 - 0.55 * distance : max(0, 0.45 - 0.27 * (distance - 1))))
                    .scaleEffect(x: 1, y: max(0.5, 1 - 0.18 * distance))
                    // Rows beyond the neighbors bunch up a little, like a drum's curve.
                    .offset(y: CGFloat((row.position < 0 ? -1 : 1) * (min(distance, 1) + max(distance - 1, 0) * 0.84)) * Self.rowHeight)
            }
        }
        .frame(width: Self.width, height: Self.rowHeight * 4.4)
        .clipped()
        // Follow the finger exactly; never let a surrounding animation cross-fade the digits.
        .transaction { $0.animation = nil }
    }
}
