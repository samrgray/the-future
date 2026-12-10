import SwiftUI
import UIKit

struct EventDetailView: View {
    @State private var event: CalendarEvent

    @EnvironmentObject private var store: EventStore
    @Environment(\.dismiss) private var dismiss
    @State private var notes: AttributedString?
    @State private var editing = false
    @State private var deleted = false
    /// The answer being sent, while it's on its way.
    @State private var sendingResponse: String?
    /// An answer to a repeating invitation, waiting for "this event" or "all events".
    @State private var pendingSeriesResponse: String?
    @State private var responseError: String?
    @AppStorage("rsvpNotifiesOrganizer") private var notifyOrganizer = true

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

                if canRespond {
                    responseBar
                }

                VStack(alignment: .leading, spacing: 14) {
                    DetailRow(icon: "clock") {
                        Text(EventFormat.when(event))
                    }
                    if event.isFloating {
                        DetailRow(icon: "globe") {
                            Text("Floating time zone")
                        }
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
                                    .contextMenu {
                                        Link(destination: url) {
                                            Label("Open in Apple Maps", systemImage: "map")
                                        }
                                        if let google = EventFormat.googleMapsURL(for: location) {
                                            Link(destination: google) {
                                                Label("Open in Google Maps", systemImage: "globe")
                                            }
                                        }
                                        Button {
                                            UIPasteboard.general.string = location
                                        } label: {
                                            Label("Copy", systemImage: "doc.on.doc")
                                        }
                                    }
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
        .confirmationDialog(
            "This is a repeating event.",
            isPresented: Binding(get: { pendingSeriesResponse != nil }, set: { if !$0 { pendingSeriesResponse = nil } }),
            titleVisibility: .visible,
            presenting: pendingSeriesResponse
        ) { response in
            Button("This Event Only") {
                Task { await respond(response, wholeSeries: false) }
            }
            Button("All Events") {
                Task { await respond(response, wholeSeries: true) }
            }
        } message: { _ in
            Text("Answer for this event only, or for every event in the series?")
        }
        .alert(
            "Couldn’t send your answer",
            isPresented: Binding(get: { responseError != nil }, set: { if !$0 { responseError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(responseError ?? "")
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

    /// An invitation from someone else, on a calendar the user can write to.
    private var canRespond: Bool {
        event.isInvitation && store.calendar(for: event)?.canEdit == true
    }

    /// Yes, No and Maybe, like Google's "Going?" row, with whether to email the organizer.
    private var responseBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Going?")
                    .font(.subheadline.weight(.semibold))
                    .padding(.trailing, 4)
                responseButton("Yes", value: "accepted")
                responseButton("No", value: "declined")
                responseButton("Maybe", value: "tentative")
            }
            Toggle(isOn: $notifyOrganizer) {
                Text(organizerName.map { "Email \($0)" } ?? "Email the organizer")
                    .font(.footnote)
                    .foregroundStyle(Color.dimmedText)
                    .lineLimit(1)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }

    private var organizerName: String? {
        event.attendees.first(where: \.isOrganizer)?.displayName ?? event.organizer
    }

    private func responseButton(_ label: String, value: String) -> some View {
        let current = event.selfAttendee?.response == value
        let color = EventFormat.responseColor(value)
        return Button {
            guard !current, sendingResponse == nil else { return }
            if event.isRecurring {
                pendingSeriesResponse = value
            } else {
                Task { await respond(value, wholeSeries: false) }
            }
        } label: {
            ZStack {
                Text(label).opacity(sendingResponse == value ? 0 : 1)
                if sendingResponse == value {
                    ProgressView().controlSize(.small)
                }
            }
            .font(.callout.weight(current ? .semibold : .regular))
            .foregroundStyle(current ? Color.white : Color.primary)
            .frame(minWidth: 64)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(current ? color : Color.clear)
            )
            .overlay(
                Capsule().strokeBorder(current ? Color.clear : Color.gridLine, lineWidth: 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(sendingResponse != nil)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    private func respond(_ response: String, wholeSeries: Bool) async {
        sendingResponse = response
        defer { sendingResponse = nil }
        do {
            if let saved = try await store.respond(to: event, with: response, wholeSeries: wholeSeries, notify: notifyOrganizer) {
                event = saved
            }
        } catch {
            responseError = error.localizedDescription
        }
    }

    private var attendeeList: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.attendees.count == 1 ? "1 guest" : "\(event.attendees.count) guests")
                    .font(.subheadline.weight(.semibold))
                if let summary = EventFormat.responseSummary(event.attendees) {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(Color.dimmedText)
                }
            }
            ForEach(EventFormat.sortedGuests(event.attendees), id: \.email) { person in
                HStack(spacing: 10) {
                    Image(systemName: EventFormat.responseIcon(person.response))
                        .foregroundStyle(EventFormat.responseColor(person.response))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(person.displayName + (person.isSelf ? " (you)" : ""))
                            .font(.callout)
                        if let caption = EventFormat.guestCaption(person) {
                            Text(caption)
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

    /// Opens the Google Maps app when it's installed, otherwise Google Maps on the web.
    static func googleMapsURL(for location: String) -> URL? {
        var comps = URLComponents(string: "https://www.google.com/maps/search/")
        comps?.queryItems = [URLQueryItem(name: "api", value: "1"), URLQueryItem(name: "query", value: location)]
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

    /// "3 yes, 1 no, 2 awaiting", leaving out answers nobody gave.
    static func responseSummary(_ attendees: [Attendee]) -> String? {
        guard attendees.count > 1 else { return nil }
        let counts = Dictionary(grouping: attendees, by: \.response).mapValues(\.count)
        let parts = [("accepted", "yes"), ("declined", "no"), ("tentative", "maybe"), ("needsAction", "awaiting")]
            .compactMap { key, word in counts[key].map { "\($0) \(word)" } }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Organizer first, then yes, maybe, awaiting and no, as Google lists them.
    static func sortedGuests(_ attendees: [Attendee]) -> [Attendee] {
        let order = ["accepted": 0, "tentative": 1, "needsAction": 2, "declined": 3]
        return attendees.enumerated().sorted { a, b in
            if a.element.isOrganizer != b.element.isOrganizer { return a.element.isOrganizer }
            let ra = order[a.element.response] ?? 2, rb = order[b.element.response] ?? 2
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    static func guestCaption(_ person: Attendee) -> String? {
        var parts: [String] = []
        if person.isOrganizer { parts.append("Organizer") }
        if person.name != nil { parts.append(person.email) }
        switch person.response {
        case "accepted": if !person.isOrganizer { parts.append("Going") }
        case "declined": parts.append("Not going")
        case "tentative": parts.append("Maybe")
        default: parts.append("Awaiting response")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
