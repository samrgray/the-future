import SwiftUI

/// Every event on one day, opened from a day cell or "+N more".
struct DayEventsView: View {
    let date: Date
    /// Called with an event's id when its details open from this list, and nil when they close.
    var onOpenEvent: (String?) -> Void = { _ in }

    @EnvironmentObject private var store: EventStore
    @State private var adding = false

    var body: some View {
        NavigationStack {
            let events = store.events(on: date)
            List {
                if events.isEmpty {
                    Text("No events")
                        .foregroundStyle(Color.dimmedText)
                }
                ForEach(events) { event in
                    NavigationLink {
                        EventDetailView(event: event)
                            .onAppear { onOpenEvent(event.id) }
                            .onDisappear { onOpenEvent(nil) }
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
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .listStyle(.plain)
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
            .sheet(isPresented: $adding) {
                if let calendarID = store.defaultCalendarID {
                    EventEditorView(newOn: date, calendarID: calendarID)
                        .environmentObject(store)
                }
            }
        }
    }
}
