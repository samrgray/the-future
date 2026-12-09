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
    var isHint = false
}

/// A time that changes by holding it, then dragging: sideways for the hour,
/// up and down for minutes (faster drags take bigger steps).
struct DragTimeField: View {
    let label: String
    let time: Date
    /// Shown in red when not being dragged, such as an end before its start.
    var isInvalid = false
    let onChange: (Date) -> Void
    @Binding var readout: TimeScrubReadout?

    @State private var driver = ScrubDriver()
    @State private var active = false

    var body: some View {
        Text(time.formatted(Self.timeStyle))
            .font(.body.monospaced())
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                active ? Color.accentColor.opacity(0.2) : Color(.tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .foregroundStyle(active ? Color.accentColor : isInvalid ? Color.red : Color.primary)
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
            .accessibilityValue(time.formatted(date: .omitted, time: .shortened))
            .accessibilityAdjustableAction { direction in
                let minutes = direction == .increment ? 5 : -5
                onChange(time.addingTimeInterval(TimeInterval(minutes * 60)))
            }
    }

    /// "09:05 AM": a leading zero and a monospaced font keep every character in place while dragging.
    static let timeStyle = Date.FormatStyle.dateTime
        .hour(.twoDigits(amPM: .abbreviated))
        .minute(.twoDigits)

    private func begin(at point: CGPoint, width: CGFloat) {
        let cal = Calendar.current
        let day = time
        active = true
        driver.begin(
            hour: cal.component(.hour, from: day),
            minute: cal.component(.minute, from: day),
            at: point,
            width: width
        ) { hour, minute, step, axis in
            guard let new = cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) else { return }
            if new != time { onChange(new) }
            readout = TimeScrubReadout(label: label, time: new, stepMinutes: step, axis: axis)
        }
        readout = TimeScrubReadout(label: label, time: time, stepMinutes: 1)
    }

    private func end() {
        driver.end()
        active = false
        readout = nil
    }

    private func showHint() {
        let hint = TimeScrubReadout(label: label, time: time, stepMinutes: 1, isHint: true)
        readout = hint
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if readout == hint { readout = nil }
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
    private var emit: ((Int, Int, Int, TimeScrubber.Axis?) -> Void)?
    private let selection = UISelectionFeedbackGenerator()
    private var lastStep = 1

    func begin(hour: Int, minute: Int, at point: CGPoint, width: CGFloat,
               emit: @escaping (_ hour: Int, _ minute: Int, _ step: Int, _ axis: TimeScrubber.Axis?) -> Void) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        selection.prepare()
        scrubber = TimeScrubber(hour: hour, minute: minute,
                                at: point, width: width, time: CACurrentMediaTime())
        lastPoint = point
        lastStep = 1
        self.emit = emit
        timer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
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
        let changed = scrubber.update(to: point, at: CACurrentMediaTime())
        self.scrubber = scrubber
        if changed {
            selection.selectionChanged()
            selection.prepare()
        }
        if changed || scrubber.stepMinutes != lastStep {
            lastStep = scrubber.stepMinutes
            emit?(scrubber.hour, scrubber.minute, scrubber.stepMinutes, scrubber.axis)
        }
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

/// The big live time shown at the top of the editor while dragging.
struct TimeScrubReadoutView: View {
    let readout: TimeScrubReadout

    var body: some View {
        VStack(spacing: 8) {
            if readout.isHint {
                Text("Hold the time, then drag")
                    .font(.headline)
                Text("Sideways for the hour, up and down for minutes. Pause or move straight the other way to switch.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Text(readout.label)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                bigTime
                    .font(.system(size: 44, weight: .semibold, design: .monospaced))
                hourStrip
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .allowsHitTesting(false)
    }

    /// "09:05 AM", with the part being dragged in the accent color.
    private var bigTime: Text {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: readout.time)
        let minute = cal.component(.minute, from: readout.time)
        let hour12 = hour % 12 == 0 ? 12 : hour % 12
        let amPM = hour < 12 ? cal.amSymbol : cal.pmSymbol
        let hourColor: Color = readout.axis == .hours ? .accentColor : .primary
        let minuteColor: Color = readout.axis == .minutes ? .accentColor : .primary
        return Text(String(format: "%02d", hour12)).foregroundColor(hourColor)
            + Text(":")
            + Text(String(format: "%02d", minute)).foregroundColor(minuteColor)
            + Text(" " + amPM).foregroundColor(hourColor)
    }

    private var status: String {
        switch readout.axis {
        case .hours?: "Hours"
        case .minutes?: readout.stepMinutes == 1 ? "Minutes, 1 min steps" : "Minutes, \(readout.stepMinutes) min steps (slow down for 1)"
        case nil: "Drag sideways for hours, up or down for minutes"
        }
    }

    /// 24 ticks, one per hour, with the current one lit; taller at 6, noon and 6 PM.
    private var hourStrip: some View {
        let hour = Calendar.current.component(.hour, from: readout.time)
        return HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<24, id: \.self) { h in
                Capsule()
                    .fill(h == hour ? Color.accentColor : Color.secondary.opacity(h < 12 ? 0.25 : 0.45))
                    .frame(width: 5, height: h == hour ? 18 : (h % 6 == 0 ? 12 : 8))
            }
        }
        .frame(height: 18)
    }
}
