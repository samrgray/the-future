import SwiftUI

struct EventDetailView: View {
    @State private var event: CalendarEvent

    @EnvironmentObject private var store: EventStore
    @Environment(\.dismiss) private var dismiss
    @State private var notes: AttributedString?
    @State private var editing = false
    @State private var deleted = false

    init(event: CalendarEvent) {
        _event = State(initialValue: event)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(store.colors(for: event).background)
                        .frame(width: 12, height: 12)
                    Text(event.title)
                        .font(.title2.weight(.semibold))
                        .strikethrough(event.selfDeclined)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if store.canEdit(event) {
                        Button("Edit") { editing = true }
                            .font(.body.weight(.medium))
                    }
                }

                VStack(alignment: .leading, spacing: 14) {
                    DetailRow(icon: "clock") {
                        Text(EventFormat.when(event))
                    }
                    if let zones = event.foreignTimeZones {
                        DetailRow(icon: "globe") {
                            Text(EventFormat.inOwnZones(event, start: zones.start, end: zones.end))
                        }
                    }
                    if let calendar = store.calendar(for: event) {
                        DetailRow(icon: "calendar") {
                            Text(calendar.name)
                        }
                    }
                    if let location = event.location, !location.isEmpty {
                        DetailRow(icon: "mappin.and.ellipse") {
                            if let url = EventFormat.mapsURL(for: location) {
                                Link(location, destination: url)
                                    .multilineTextAlignment(.leading)
                            } else {
                                Text(location)
                            }
                        }
                    }
                    if let link = event.videoLink, let url = URL(string: link) {
                        DetailRow(icon: "video") {
                            Link("Join video call", destination: url)
                        }
                    }
                    if let organizer = event.organizer, event.attendees.isEmpty {
                        DetailRow(icon: "person") {
                            Text(organizer)
                        }
                    }
                }

                if !event.attendees.isEmpty {
                    attendeeList
                }

                if let notes {
                    Divider()
                    Text(notes)
                        .font(.callout)
                        .textSelection(.enabled)
                }

                if let link = event.htmlLink, let url = URL(string: link) {
                    Divider()
                    Link("Open in Google Calendar", destination: url)
                        .font(.callout)
                }
            }
            .padding(20)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: event) {
            if let raw = event.notes, !raw.isEmpty {
                notes = EventFormat.notes(raw)
            } else {
                notes = nil
            }
        }
        .sheet(isPresented: $editing, onDismiss: {
            if deleted { dismiss() }
        }) {
            EventEditorView(
                editing: event,
                onSaved: { saved in
                    if let saved { event = saved } else { deleted = true }
                },
                onDeleted: { deleted = true }
            )
            .environmentObject(store)
        }
    }

    private var attendeeList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(event.attendees.count == 1 ? "1 guest" : "\(event.attendees.count) guests")
                .font(.subheadline.weight(.semibold))
            ForEach(event.attendees, id: \.email) { person in
                HStack(spacing: 10) {
                    Image(systemName: EventFormat.responseIcon(person.response))
                        .foregroundStyle(EventFormat.responseColor(person.response))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(person.displayName + (person.isSelf ? " (you)" : ""))
                            .font(.callout)
                        if person.isOrganizer {
                            Text("Organizer")
                                .font(.caption)
                                .foregroundStyle(Color.dimmedText)
                        }
                    }
                }
            }
        }
    }
}

struct DetailRow<Content: View>: View {
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Color.dimmedText)
                .frame(width: 20)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

enum EventFormat {
    static func when(_ event: CalendarEvent) -> String {
        let f = DateIntervalFormatter()
        f.dateStyle = .full
        if event.isAllDay {
            f.timeStyle = .none
            let lastDay = Calendar.current.date(byAdding: .day, value: -1, to: event.end) ?? event.start
            return f.string(from: event.start, to: max(lastDay, event.start)) + " · All day"
        }
        f.timeStyle = .short
        return f.string(from: event.start, to: event.end)
    }

    /// The times on the clocks of the event's own zones, such as
    /// "9:00 AM – 10:00 AM London time" or "9:00 AM London – 5:00 PM New York".
    /// Dates are added where a zone's day differs from this device's.
    static func inOwnZones(_ event: CalendarEvent, start startZone: TimeZone, end endZone: TimeZone) -> String {
        let device = Calendar.current
        var startCal = device
        startCal.timeZone = startZone
        var endCal = device
        endCal.timeZone = endZone
        let day: (Date, Calendar) -> DateComponents = { $1.dateComponents([.year, .month, .day], from: $0) }
        let startDated = day(event.start, startCal) != day(event.start, device)
        let endDated = day(event.end, endCal) != day(event.start, startCal)
        let startText = startDated ? TimeZoneNames.dayAndTime(event.start, in: startZone) : TimeZoneNames.time(event.start, in: startZone)
        let endText = endDated ? TimeZoneNames.dayAndTime(event.end, in: endZone) : TimeZoneNames.time(event.end, in: endZone)
        if startZone.identifier == endZone.identifier {
            return "\(startText) – \(endText) \(TimeZoneNames.city(startZone)) time (\(TimeZoneNames.offset(startZone, at: event.start)))"
        }
        return "\(startText) \(TimeZoneNames.city(startZone)) – \(endText) \(TimeZoneNames.city(endZone))"
    }

    static func timeRange(_ event: CalendarEvent, on day: Date) -> String {
        if event.isAllDay { return "All day" }
        let cal = Calendar.current
        let startsToday = cal.isDate(event.start, inSameDayAs: day)
        let endsToday = cal.isDate(event.lastMoment, inSameDayAs: day)
        switch (startsToday, endsToday) {
        case (true, true):
            let f = DateIntervalFormatter()
            f.dateStyle = .none
            f.timeStyle = .short
            return f.string(from: event.start, to: event.end)
        case (true, false):
            return "From " + event.start.formatted(date: .omitted, time: .shortened)
        case (false, true):
            return "Until " + event.end.formatted(date: .omitted, time: .shortened)
        case (false, false):
            return "All day"
        }
    }

    static func mapsURL(for location: String) -> URL? {
        var comps = URLComponents(string: "https://maps.apple.com/")
        comps?.queryItems = [URLQueryItem(name: "q", value: location)]
        return comps?.url
    }

    static func responseIcon(_ response: String) -> String {
        switch response {
        case "accepted": "checkmark.circle.fill"
        case "declined": "xmark.circle.fill"
        case "tentative": "questionmark.circle.fill"
        default: "circle"
        }
    }

    static func responseColor(_ response: String) -> Color {
        switch response {
        case "accepted": .green
        case "declined": .red
        case "tentative": .orange
        default: .dimmedText
        }
    }

    /// Google descriptions can be plain text or HTML. Keep the text and links,
    /// drop the HTML styling so it matches the rest of the pane.
    @MainActor
    static func notes(_ raw: String) -> AttributedString {
        var source = NSAttributedString(string: raw)
        if raw.range(of: "<[a-zA-Z/][^>]*>", options: .regularExpression) != nil,
           let data = raw.data(using: .utf8),
           let html = try? NSAttributedString(
               data: data,
               options: [
                   .documentType: NSAttributedString.DocumentType.html,
                   .characterEncoding: String.Encoding.utf8.rawValue,
               ],
               documentAttributes: nil
           ) {
            source = html
        }

        let text = source.string
        let out = NSMutableAttributedString(string: text)
        let full = NSRange(location: 0, length: out.length)
        source.enumerateAttribute(.link, in: full) { value, range, _ in
            if let value { out.addAttribute(.link, value: value, range: range) }
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            for match in detector.matches(in: text, range: full) {
                guard let url = match.url,
                      out.attribute(.link, at: match.range.location, effectiveRange: nil) == nil
                else { continue }
                out.addAttribute(.link, value: url, range: match.range)
            }
        }

        // Trim trailing whitespace that HTML conversion leaves behind.
        while out.length > 0,
              let last = out.string.unicodeScalars.last,
              CharacterSet.whitespacesAndNewlines.contains(last) {
            out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1))
        }

        return (try? AttributedString(out, including: \.foundation)) ?? AttributedString(out.string)
    }
}
