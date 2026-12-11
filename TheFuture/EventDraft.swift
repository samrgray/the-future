import Foundation

/// The editable fields of an event, as the editor shows them.
/// For all-day events `end` is the last day (inclusive); Google's is the day after.
struct EventDraft: Equatable {
    var title: String
    var isAllDay: Bool
    var start: Date
    var end: Date
    var calendarID: String
    var location: String
    var notes: String
    /// How the event repeats. For an occurrence of a series this is nil until
    /// the series is loaded (see EventEditorView).
    var recurrence: Recurrence? = nil
    /// EXDATE and RDATE lines, sent back unchanged with a new rule.
    var recurrenceExtras: [String] = []
    /// The series has a rule the editor can't show or change.
    var recurrenceUnreadable = false
    /// IANA zones for a timed event's start and end. The editor shows each
    /// time on its zone's clock; Google gets them as start/end.timeZone.
    var startTimeZoneID: String = TimeZone.current.identifier
    var endTimeZoneID: String = TimeZone.current.identifier

    var startZone: TimeZone { TimeZone(identifier: startTimeZoneID) ?? .current }
    var endZone: TimeZone { TimeZone(identifier: endTimeZoneID) ?? .current }
    var hasSeparateTimeZones: Bool { startTimeZoneID != endTimeZoneID }
    /// Floating time: keeps its clock time in any zone (see CalendarEvent).
    /// Times are on this iPhone's clock while editing.
    var isFloating = false

    /// The private extended property that marks a floating event in Google.
    static let floatingKey = "futureFloating"

    /// Adds `properties` to a body's private extended properties, keeping any
    /// already there, such as the floating mark.
    static func addPrivateProperties(_ properties: [String: String], to body: inout [String: Any]) {
        var extended = body["extendedProperties"] as? [String: Any] ?? [:]
        var privateProperties = extended["private"] as? [String: String] ?? [:]
        privateProperties.merge(properties) { _, new in new }
        extended["private"] = privateProperties
        body["extendedProperties"] = extended
    }
    /// Guests' email addresses, without the calendar owner or rooms.
    /// The full guest list is merged in when saving (see EventStore.attendeesBody).
    var guests: [String] = []
    var guestsCanModify = false
    var guestsCanInviteOthers = true
    var guestsCanSeeOtherGuests = true
    /// Google's colorId for the event's own color; nil uses the calendar's.
    var colorID: String? = nil

    private static var cal: Calendar { Calendar.current }

    /// A one-hour event on `day`: at the next full hour if `day` is today, otherwise 9:00.
    static func new(on day: Date, calendarID: String) -> EventDraft {
        let cal = Self.cal
        let start: Date
        if cal.isDateInToday(day) {
            let nextHour = cal.dateInterval(of: .hour, for: Date())?.end ?? Date()
            start = nextHour
        } else {
            start = cal.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        }
        return EventDraft(
            title: "",
            isAllDay: false,
            start: start,
            end: start.addingTimeInterval(3600),
            calendarID: calendarID,
            location: "",
            notes: ""
        )
    }

    init(title: String, isAllDay: Bool, start: Date, end: Date, calendarID: String, location: String, notes: String) {
        self.title = title
        self.isAllDay = isAllDay
        self.start = start
        self.end = end
        self.calendarID = calendarID
        self.location = location
        self.notes = notes
    }

    init(event: CalendarEvent) {
        let cal = Self.cal
        title = event.title == "(No title)" ? "" : event.title
        isAllDay = event.isAllDay
        start = event.start
        end = event.isAllDay
            ? cal.startOfDay(for: event.lastMoment)
            : event.end
        calendarID = event.calendarID
        location = event.location ?? ""
        notes = Self.plainText(event.notes ?? "")
        isFloating = event.isFloating && !event.isAllDay
        if isFloating {
            // Already read on this iPhone's clock.
        } else if let zone = event.startTimeZone, TimeZone(identifier: zone) != nil {
            startTimeZoneID = zone
        }
        if isFloating {
            endTimeZoneID = startTimeZoneID
        } else if let zone = event.endTimeZone, TimeZone(identifier: zone) != nil {
            endTimeZoneID = zone
        } else {
            endTimeZoneID = startTimeZoneID
        }
        guests = event.attendees.filter { !$0.isSelf }.map(\.email)
        guestsCanModify = event.guestsCanModify ?? false
        guestsCanInviteOthers = event.guestsCanInviteOthers ?? true
        guestsCanSeeOtherGuests = event.guestsCanSeeOtherGuests ?? true
        colorID = event.colorId
        if let lines = event.recurrence {
            recurrence = Recurrence(lines: lines, start: event.start, calendar: cal)
            recurrenceExtras = lines.filter { !$0.uppercased().hasPrefix("RRULE:") }
            recurrenceUnreadable = recurrence == nil
        }
    }

    /// Changes the start and, unless `keepingDuration` is false, moves the end
    /// with it so the event keeps its length.
    mutating func moveStart(to newStart: Date, keepingDuration: Bool = true) {
        let cal = Self.cal
        if isAllDay {
            let days = cal.dayCount(from: start, to: newStart)
            if keepingDuration {
                end = cal.date(byAdding: .day, value: days, to: end) ?? end
            }
            start = cal.startOfDay(for: newStart)
            end = max(end, start)
        } else {
            if keepingDuration {
                end = end.addingTimeInterval(newStart.timeIntervalSince(start))
            }
            start = newStart
        }
        if case .onDate(let last)? = recurrence?.end, last < cal.startOfDay(for: start) {
            recurrence?.end = .onDate(cal.startOfDay(for: start))
        }
    }

    mutating func setAllDay(_ allDay: Bool) {
        guard allDay != isAllDay else { return }
        let cal = Self.cal
        if allDay {
            start = cal.startOfDay(for: start)
            end = max(cal.startOfDay(for: end), start)
        } else {
            let day = start
            var zoned = cal
            zoned.timeZone = startZone
            start = zoned.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
            end = start.addingTimeInterval(3600)
        }
        isAllDay = allDay
    }

    /// Puts the start in `zone`, keeping the time its clock shows, as Google
    /// Calendar does. Without separate zones the end moves to it too.
    mutating func setStartTimeZone(_ zone: TimeZone, movingEnd: Bool = true) {
        start = Self.sameClockTime(start, from: startZone, to: zone)
        startTimeZoneID = zone.identifier
        if movingEnd { setEndTimeZone(zone) }
    }

    mutating func setEndTimeZone(_ zone: TimeZone) {
        end = Self.sameClockTime(end, from: endZone, to: zone)
        endTimeZoneID = zone.identifier
    }

    /// Turns floating time on or off. Either way the times keep what the
    /// editor shows: on, they move to this iPhone's clock; off, they stay in
    /// this iPhone's zone.
    mutating func setFloating(_ floating: Bool) {
        if floating {
            setStartTimeZone(.current, movingEnd: false)
            setEndTimeZone(.current)
        }
        isFloating = floating
    }

    /// The moment `zone`'s clock shows what `old`'s clock showed at `date`.
    static func sameClockTime(_ date: Date, from old: TimeZone, to zone: TimeZone) -> Date {
        var from = Calendar(identifier: .gregorian)
        from.timeZone = old
        var to = Calendar(identifier: .gregorian)
        to.timeZone = zone
        let parts = from.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return to.date(from: parts) ?? date
    }

    /// JSON for Google. With `original`, only what changed (for PATCH);
    /// without, the whole new event (for insert).
    func payload(comparedTo original: EventDraft?) -> Data {
        (try? JSONSerialization.data(withJSONObject: body(comparedTo: original))) ?? Data("{}".utf8)
    }

    func body(comparedTo original: EventDraft?) -> [String: Any] {
        var body: [String: Any] = [:]
        let patching = original != nil

        if title != original?.title { body["summary"] = title }
        if location != original?.location, patching || !location.isEmpty { body["location"] = location }
        if notes != original?.notes, patching || !notes.isEmpty { body["description"] = notes }

        let sendRule = recurrence != nil && (!patching || recurrence != original?.recurrence)
        // A repeating timed event needs a time zone on its start, so send the
        // times with a new rule in case the event was saved without one.
        if !patching || sendRule || isAllDay != original?.isAllDay || start != original?.start || end != original?.end
            || startTimeZoneID != original?.startTimeZoneID || endTimeZoneID != original?.endTimeZoneID
            || isFloating != original?.isFloating {
            let cal = Self.cal
            let exclusiveEnd = isAllDay
                ? (cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: end)) ?? end)
                : end
            body["start"] = time(start, zone: startZone, clearingOthers: patching)
            body["end"] = time(exclusiveEnd, zone: endZone, clearingOthers: patching)
        }

        if guestsChanged(from: original), patching || !guests.isEmpty {
            body["attendees"] = guests.map { ["email": $0] }
        }
        if !patching || guestsCanModify != original?.guestsCanModify { body["guestsCanModify"] = guestsCanModify }
        if !patching || guestsCanInviteOthers != original?.guestsCanInviteOthers { body["guestsCanInviteOthers"] = guestsCanInviteOthers }
        if !patching || guestsCanSeeOtherGuests != original?.guestsCanSeeOtherGuests { body["guestsCanSeeOtherGuests"] = guestsCanSeeOtherGuests }

        // Null clears the event's own color, so it takes its calendar's again.
        if colorID != original?.colorID, patching || colorID != nil {
            body["colorId"] = colorID.map { $0 as Any } ?? NSNull()
        }

        // Google can't float a time, so the app marks it and reads it as local.
        if patching ? isFloating != original?.isFloating : isFloating && !isAllDay {
            body["extendedProperties"] = ["private": [Self.floatingKey: isFloating && !isAllDay ? "1" : "0"]]
        }

        if sendRule, let recurrence {
            body["recurrence"] = [recurrence.rule(start: start, isAllDay: isAllDay, calendar: Self.cal)] + recurrenceExtras
        }

        return body
    }

    /// Whether the guest list differs, ignoring order and letter case.
    func guestsChanged(from original: EventDraft?) -> Bool {
        Set(guests.map { $0.lowercased() }) != Set((original?.guests ?? []).map { $0.lowercased() })
    }

    /// The guest list with the same additions and removals as `edited` made to `original`.
    func applyingGuestChanges(from original: EventDraft, to edited: EventDraft) -> [String] {
        let removed = Set(original.guests.map { $0.lowercased() }).subtracting(edited.guests.map { $0.lowercased() })
        var result = guests.filter { !removed.contains($0.lowercased()) }
        for email in edited.guests where !result.contains(where: { $0.caseInsensitiveCompare(email) == .orderedSame }) {
            result.append(email)
        }
        return result
    }

    /// The day a new rule's first occurrence falls on, if not the start's own.
    var firstOccurrenceIfMoved: Date? {
        guard let recurrence, let first = recurrence.firstMatchingDay(onOrAfter: start, calendar: Self.cal),
              !Self.cal.isDate(first, inSameDayAs: start)
        else { return nil }
        return first
    }

    /// Moves start and end to the rule's first occurrence, keeping the times,
    /// since Google would otherwise show the start as an extra occurrence.
    mutating func alignStartToRecurrence() {
        guard let first = firstOccurrenceIfMoved else { return }
        let days = Self.cal.dayCount(from: start, to: first)
        start = Self.cal.date(byAdding: .day, value: days, to: start) ?? start
        end = Self.cal.date(byAdding: .day, value: days, to: end) ?? end
    }

    /// When patching, the unused form is sent as null so switching between
    /// all-day and timed doesn't leave both set.
    private func time(_ date: Date, zone: TimeZone, clearingOthers: Bool) -> [String: Any] {
        if isAllDay {
            var value: [String: Any] = ["date": Self.dayFormatter.string(from: date)]
            if clearingOthers {
                value["dateTime"] = NSNull()
                value["timeZone"] = NSNull()
            }
            return value
        }
        // The wall-clock time in the event's own zone, so Google shows what was picked.
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = zone
        var value: [String: Any] = [
            "dateTime": formatter.string(from: date),
            "timeZone": zone.identifier,
        ]
        if clearingOthers { value["date"] = NSNull() }
        return value
    }

    private static var dayFormatter: DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    /// Google descriptions can be HTML. The editor shows plain text; the
    /// description is only sent back if the user changes it, so HTML that
    /// isn't touched stays as it was.
    static func plainText(_ raw: String) -> String {
        guard raw.range(of: "<[a-zA-Z/][^>]*>", options: .regularExpression) != nil else { return raw }
        var s = raw
        for (pattern, replacement) in [
            ("(?i)<br\\s*/?>", "\n"),
            ("(?i)</(p|div|li|h[1-6])>", "\n"),
            ("<[^>]+>", ""),
        ] {
            s = s.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        for (entity, char) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
