import SwiftUI

/// Every event on one day, opened from a day cell or "+N more".
struct DayEventsView: View {
    let date: Date
    /// Called when an event in the list is tapped; the pane then shows that event's details.
    var onOpenEvent: (CalendarEvent) -> Void = { _ in }

    @EnvironmentObject private var store: EventStore
    @EnvironmentObject private var weather: WeatherStore
    @State private var adding = false

    var body: some View {
        NavigationStack {
            let events = store.events(on: date)
            List {
                if let forecast = weather.forecast(on: date, calendar: .current) {
                    DayForecastView(weather: forecast.weather, details: forecast.details)
                        .listRowBackground(Color.clear)
                }
                if events.isEmpty {
                    Text("No events")
                        .foregroundStyle(Color.dimmedText)
                        .listRowBackground(Color.clear)
                }
                ForEach(events) { event in
                    Button {
                        onOpenEvent(event)
                    } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .strokeBorder(store.colors(for: event).background, lineWidth: 1)
                                .background(
                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                        .fill(event.needsResponse ? Color.clear : store.colors(for: event).background)
                                )
                                .frame(width: 4)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title)
                                    .strikethrough(event.selfDeclined)
                                    .lineLimit(2)
                                Text(EventFormat.timeRange(event, on: date))
                                    .font(.caption)
                                    .foregroundStyle(Color.dimmedText)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.faded(.label, by: 0.7))
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        adding = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New event")
                    .disabled(store.defaultCalendarID == nil)
                }
            }
            .containerBackground(Color.paneBackground, for: .navigation)
            .sheet(isPresented: $adding) {
                if let calendarID = store.defaultCalendarID {
                    EventEditorView(newOn: date, calendarID: calendarID)
                        .environmentObject(store)
                }
            }
        }
    }
}
