import SwiftUI

/// Every event on one day, opened from a day cell or "+N more". The date (a tear-off
/// calendar page) and the day's hourly forecast share one row at the top, which is also
/// the pane's drag handle.
struct DayEventsView: View {
    let date: Date
    /// Called when an event in the list is tapped; the pane then shows that event's details.
    var onOpenEvent: (CalendarEvent) -> Void = { _ in }

    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var weather: WeatherStore
    @State private var adding = false
    @Environment(\.paneDrag) private var paneDrag

    var body: some View {
        let events = store.events(on: date)
        VStack(spacing: 0) {
            header
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if events.isEmpty {
                        Text("No events")
                            .font(.subheadline)
                            .foregroundStyle(Color.dimmedText)
                            .padding(.horizontal, PaneMetrics.margin)
                            .padding(.vertical, 8)
                    }
                    ForEach(events) { event in
                        row(event)
                    }
                }
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .paneScrollSwipeDown()
        }
        .background(Color.paneBackground)
        .sheet(isPresented: $adding) {
            if let calendarID = store.defaultCalendarID {
                EventEditorView(newOn: date, calendarID: calendarID)
                    .environmentObject(store)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            let hours = weather.hours(on: date, calendar: .current)
            TearOffDate(date: date, height: hours.map { HourlyTimeline.height(for: $0) } ?? 64)
            if let hours {
                HourlyTimeline(hours: hours, isToday: Calendar.current.isDateInToday(date))
                    .frame(maxWidth: .infinity)
            } else {
                Spacer(minLength: 0)
                if let forecast = weather.forecast(on: date, calendar: .current) {
                    DayForecastView(weather: forecast.weather, details: forecast.details)
                        .frame(height: 64)
                }
            }
            Button {
                adding = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(PanePlainButtonStyle())
            .accessibilityLabel("New event")
            .disabled(store.defaultCalendarID == nil)
        }
        .padding(.leading, PaneMetrics.margin)
        .padding(.trailing, PaneMetrics.margin - 6)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .paneGrabArea()
    }

    private func row(_ event: CalendarEvent) -> some View {
        let color = store.colors(for: event).background
        return Button {
            // Lifting off a row after swiping the pane down isn't a tap on the event.
            if paneDrag?.movedRecently == true { return }
            onOpenEvent(event)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .strokeBorder(color, lineWidth: 1)
                    .background(
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(event.needsResponse ? Color.clear : color)
                    )
                    .frame(width: 3)
                    .padding(.vertical, 1)
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .strikethrough(event.selfDeclined)
                        .lineLimit(2)
                    Text(EventFormat.timeRange(event, on: date))
                        .font(.footnote)
                        .foregroundStyle(Color.dimmedText)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PaneMetrics.margin)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanePlainButtonStyle())
    }
}
