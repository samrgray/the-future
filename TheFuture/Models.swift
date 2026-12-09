import Foundation

struct GCalendar: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let backgroundHex: String
    let foregroundHex: String
    let isPrimary: Bool
    let selectedInGoogle: Bool
    /// "owner", "writer", "reader" or "freeBusyReader". Optional so older caches still decode.
    let accessRole: String?

    var canEdit: Bool { accessRole == "owner" || accessRole == "writer" }
}

struct Attendee: Codable, Hashable, Sendable {
    let name: String?
    let email: String
    let response: String
    let isSelf: Bool
    let isOrganizer: Bool

    var displayName: String { name ?? email }
}

struct CalendarEvent: Codable, Identifiable, Hashable, Sendable {
    /// "calendarID|eventID", since event IDs are only unique within a calendar.
    let id: String
    let calendarID: String
    let title: String
    let start: Date
    /// Exclusive. For all-day events this is midnight after the last day.
    let end: Date
    let isAllDay: Bool
    let location: String?
    let notes: String?
    let htmlLink: String?
    let videoLink: String?
    let backgroundHex: String?
    let foregroundHex: String?
    let attendees: [Attendee]
    let organizer: String?
    let selfDeclined: Bool
    /// For one occurrence of a repeating event, the ID of the series it belongs to.
    let seriesID: String?
    /// False for invitations whose details only the organizer can change.
    let canModify: Bool?
    /// Only on a series itself (not its occurrences): RRULE, EXDATE and RDATE lines.
    var recurrence: [String]? = nil
    /// For an app-generated occurrence: its rule's event ID on the rules
    /// calendar, and the day (yyyy-MM-dd) the rule produced before adjusting.
    var ruleID: String? = nil
    var ruleSlot: String? = nil

    var isGenerated: Bool { ruleID != nil }

    var isRecurring: Bool { seriesID != nil }

    /// Google's own event ID, without the calendar prefix.
    var eventID: String { String(id.dropFirst(calendarID.count + 1)) }

    /// The last instant the event occupies, for working out which days it covers.
    var lastMoment: Date { end > start ? end.addingTimeInterval(-1) : start }

    func spansMultipleDays(in cal: Calendar) -> Bool {
        !cal.isDate(start, inSameDayAs: lastMoment)
    }
}

struct EventColor: Codable, Hashable, Sendable {
    let background: String
    let foreground: String
}

extension Calendar {
    func weekStart(for date: Date) -> Date {
        dateInterval(of: .weekOfYear, for: date)?.start ?? startOfDay(for: date)
    }

    func dayCount(from a: Date, to b: Date) -> Int {
        dateComponents([.day], from: startOfDay(for: a), to: startOfDay(for: b)).day ?? 0
    }
}
