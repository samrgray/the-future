import SwiftUI
import UIKit

struct EventDetailView: View {
    @State private var event: CalendarEvent
    @AppStorage(MapsApp.storageKey) private var mapsApp: MapsApp = .apple

    @EnvironmentObject private var store: EventStore
    /// Closes the pane showing these details, as after the event is deleted.
    var onClose: () -> Void = {}
    @State private var notes: AttributedString?
    @State private var editing = false
    @State private var deleted = false
    /// The answer being sent, while it's on its way.
    @State private var sendingResponse: String?
    /// An answer to a repeating invitation, waiting for "this event" or "all events".
    @State private var pendingSeriesResponse: String?
    @State private var responseError: String?
    @AppStorage("rsvpNotifiesOrganizer") private var notifyOrganizer = true

    init(event: CalendarEvent, onClose: @escaping () -> Void = {}) {
        _event = State(initialValue: event)
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                content
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .paneScrollSwipeDown()
        }
        .background(Color.paneBackground)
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
            if deleted { onClose() }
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

    /// The title with the event's color and Edit. It's also the pane's drag handle.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: PaneMetrics.iconGap) {
            Circle()
                .fill(store.colors(for: event).background)
                .frame(width: 11, height: 11)
                .frame(width: PaneMetrics.iconWidth)
            Text(event.title)
                .font(.system(size: 20, weight: .semibold))
                .strikethrough(event.selfDeclined)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if store.canEdit(event) {
                Button {
                    editing = true
                } label: {
                    Text("Edit")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                }
                .buttonStyle(PanePlainButtonStyle())
                .padding(.trailing, -10)
            }
        }
        .padding(.horizontal, PaneMetrics.margin)
        .padding(.top, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .paneGrabArea()
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            let when = EventFormat.whenLines(event)
            PaneRow(icon: "clock") {
                VStack(alignment: .leading, spacing: 1) {
                    Text(when.first)
                    if let second = when.second {
                        Text(second)
                            .foregroundStyle(Color.dimmedText)
                            .monospacedDigit()
                    }
                }
            }
            if event.isFloating {
                PaneRow(icon: "globe") {
                    Text("Floating time zone")
                }
            }
            if let zones = event.foreignTimeZones {
                PaneRow(icon: "globe") {
                    Text(EventFormat.inOwnZones(event, start: zones.start, end: zones.end))
                }
            }
            if let location = event.location, !location.isEmpty {
                PaneRow(icon: "mappin.and.ellipse") {
                    locationText(location)
                }
            }
            if let link = event.videoLink, let url = URL(string: link) {
                PaneRow(icon: "video") {
                    Link("Join video call", destination: url)
                        .foregroundStyle(Color.accentColor)
                }
            }
            if let calendar = store.calendar(for: event) {
                PaneRow(icon: "calendar") {
                    Text(calendar.name)
                }
            }
            if let organizer = event.organizer, event.attendees.isEmpty {
                PaneRow(icon: "person") {
                    Text(organizer)
                }
            }

            if canRespond {
                responseBar
                    .padding(.top, 2)
            }

            if !event.attendees.isEmpty {
                attendeeList
            }

            if let notes {
                PaneRow(icon: "text.alignleft") {
                    Text(notes)
                        .textSelection(.enabled)
                }
            }

            if let link = event.htmlLink, let url = URL(string: link) {
                PaneRow(icon: "arrow.up.right.square") {
                    Link("Open in Google Calendar", destination: url)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .font(.system(size: 15))
    }

    @ViewBuilder
    private func locationText(_ location: String) -> some View {
        if let url = mapsApp.url(for: location) {
            Link(location, destination: url)
                .foregroundStyle(Color.accentColor)
                .multilineTextAlignment(.leading)
                .contextMenu {
                    ForEach(MapsApp.allCases) { app in
                        if let other = app.url(for: location) {
                            Link(destination: other) {
                                Label("Open in \(app.name)", systemImage: "map")
                            }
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

    /// An invitation from someone else, on a calendar the user can write to.
    private var canRespond: Bool {
        event.isInvitation && store.calendar(for: event)?.canEdit == true
    }

    /// Yes, No and Maybe, like Google's "Going?" row, with whether to email the organizer.
    private var responseBar: some View {
        PaneRow(icon: "envelope", alignment: .center) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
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
            .font(.system(size: 14, weight: current ? .semibold : .regular))
            .foregroundStyle(current ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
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
        PaneRow(icon: "person.2") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(event.attendees.count == 1 ? "1 guest" : "\(event.attendees.count) guests")
                    if let summary = EventFormat.responseSummary(event.attendees) {
                        Text(summary)
                            .font(.footnote)
                            .foregroundStyle(Color.dimmedText)
                    }
                }
                ForEach(EventFormat.sortedGuests(event.attendees), id: \.email) { person in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: EventFormat.responseIcon(person.response))
                            .font(.system(size: 12))
                            .foregroundStyle(EventFormat.responseColor(person.response))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(person.displayName + (person.isSelf ? " (you)" : ""))
                                .font(.system(size: 14))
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

    /// The event's day on the first line and its times on the second, such as
    /// "Thursday, December 11" and "9:00 – 10:00 AM". Events spanning days give
    /// their whole range on the first line. The year shows only when it isn't this one.
    static func whenLines(_ event: CalendarEvent) -> (first: String, second: String?) {
        let cal = Calendar.current
        let lastDay = event.isAllDay
            ? max(cal.date(byAdding: .day, value: -1, to: event.end) ?? event.start, event.start)
            : event.lastMoment
        let thisYear = cal.isDate(event.start, equalTo: Date(), toGranularity: .year)
            && cal.isDate(lastDay, equalTo: Date(), toGranularity: .year)
        let day = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        let dayStyle = thisYear ? day : day.year()
        if cal.isDate(event.start, inSameDayAs: lastDay) {
            let dayText = event.start.formatted(dayStyle)
            if event.isAllDay { return (dayText, "All day") }
            let f = DateIntervalFormatter()
            f.dateStyle = .none
            f.timeStyle = .short
            return (dayText, f.string(from: event.start, to: event.end))
        }
        let f = DateIntervalFormatter()
        f.dateTemplate = event.isAllDay
            ? (thisYear ? "EEEMMMd" : "EEEMMMdy")
            : (thisYear ? "EEEMMMdjmm" : "EEEMMMdyjmm")
        return (f.string(from: event.start, to: event.isAllDay ? lastDay : event.end), event.isAllDay ? "All day" : nil)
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
