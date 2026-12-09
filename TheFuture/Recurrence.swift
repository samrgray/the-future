import Foundation

/// How a new event repeats, written to Google as an RFC 5545 RRULE.
/// Anything that follows the start date (which weekday, which day of the
/// month) is worked out from the start when the rule is built, so moving the
/// start moves the pattern with it.
struct Recurrence: Equatable {
    enum Frequency: String, CaseIterable, Identifiable {
        case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY"
        var id: String { rawValue }

        func unit(plural: Bool) -> String {
            switch self {
            case .daily: plural ? "days" : "day"
            case .weekly: plural ? "weeks" : "week"
            case .monthly: plural ? "months" : "month"
            case .yearly: plural ? "years" : "year"
            }
        }
    }

    enum End: Equatable {
        case never
        /// Last day an occurrence may fall on.
        case onDate(Date)
        case afterCount(Int)
    }

    var frequency: Frequency
    var interval: Int = 1
    /// Weekly only. 1 = Sunday … 7 = Saturday, as Calendar numbers them.
    /// Empty means the start date's weekday.
    var weekdays: Set<Int> = []
    /// Monthly only: “on the second Tuesday” rather than “on the 14th”.
    var monthlyByWeekday = false
    var end: End = .never

    static let weekdayCodes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
    static let workWeek: Set<Int> = [2, 3, 4, 5, 6]

    // MARK: - Presets

    enum Preset: String, CaseIterable, Identifiable {
        case daily, weekdays, weekly, biweekly, monthly, yearly
        var id: String { rawValue }

        var title: String {
            switch self {
            case .daily: "Every Day"
            case .weekdays: "Every Weekday"
            case .weekly: "Every Week"
            case .biweekly: "Every 2 Weeks"
            case .monthly: "Every Month"
            case .yearly: "Every Year"
            }
        }

        var recurrence: Recurrence {
            switch self {
            case .daily: Recurrence(frequency: .daily)
            case .weekdays: Recurrence(frequency: .weekly, weekdays: Recurrence.workWeek)
            case .weekly: Recurrence(frequency: .weekly)
            case .biweekly: Recurrence(frequency: .weekly, interval: 2)
            case .monthly: Recurrence(frequency: .monthly)
            case .yearly: Recurrence(frequency: .yearly)
            }
        }
    }

    /// The preset this matches, ignoring when it ends; nil for a custom rule.
    var preset: Preset? {
        var bare = self
        bare.end = .never
        return Preset.allCases.first { $0.recurrence == bare }
    }

    // MARK: - RRULE

    /// For example `RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;UNTIL=20270301T045959Z`.
    func rule(start: Date, isAllDay: Bool, calendar cal: Calendar = .current) -> String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }

        switch frequency {
        case .weekly where !weekdays.isEmpty:
            let codes = weekdays.sorted { Self.mondayFirst($0) < Self.mondayFirst($1) }.map { Self.weekdayCodes[$0 - 1] }
            parts.append("BYDAY=" + codes.joined(separator: ","))
        case .monthly where monthlyByWeekday:
            let (ordinal, weekday) = Self.weekdayOrdinal(of: start, calendar: cal)
            parts.append("BYDAY=\(ordinal)\(Self.weekdayCodes[weekday - 1])")
        default:
            break
        }

        switch end {
        case .never:
            break
        case .afterCount(let count):
            parts.append("COUNT=\(max(1, count))")
        case .onDate(let day):
            parts.append("UNTIL=" + Self.until(day, isAllDay: isAllDay, calendar: cal))
        }
        return "RRULE:" + parts.joined(separator: ";")
    }

    /// All-day events take a plain date. Timed events need UTC, so the end of
    /// the chosen local day is converted, keeping an event late that evening.
    private static func until(_ day: Date, isAllDay: Bool, calendar cal: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        if isAllDay {
            f.timeZone = cal.timeZone
            f.dateFormat = "yyyyMMdd"
            return f.string(from: day)
        }
        let lastSecond = cal.date(bySettingHour: 23, minute: 59, second: 59, of: day) ?? day
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: lastSecond)
    }

    /// Which occurrence of its weekday `date` is in its month: 1…4, or -1 for
    /// the last (a fifth one, which not every month has).
    static func weekdayOrdinal(of date: Date, calendar cal: Calendar = .current) -> (ordinal: Int, weekday: Int) {
        let day = cal.component(.day, from: date)
        let weekday = cal.component(.weekday, from: date)
        let ordinal = (day - 1) / 7 + 1
        return (ordinal >= 5 ? -1 : ordinal, weekday)
    }

    private static func mondayFirst(_ weekday: Int) -> Int { (weekday + 5) % 7 }

    // MARK: - Description

    /// For example “Every 2 weeks on Monday and Wednesday”.
    func summary(start: Date, calendar cal: Calendar = .current) -> String {
        if let preset { return preset.title }
        var text = interval == 1
            ? "Every \(frequency.unit(plural: false))"
            : "Every \(interval) \(frequency.unit(plural: true))"
        switch frequency {
        case .weekly:
            let days = weekdays.isEmpty ? [cal.component(.weekday, from: start)] : weekdays.sorted { Self.mondayFirst($0) < Self.mondayFirst($1) }
            if Set(days) == Self.workWeek {
                text += " on weekdays"
            } else {
                text += " on " + ListFormatter.localizedString(byJoining: days.map { cal.weekdaySymbols[$0 - 1] })
            }
        case .monthly:
            text += " " + monthlyDescription(start: start, byWeekday: monthlyByWeekday, calendar: cal)
        case .daily, .yearly:
            break
        }
        return text
    }

    /// “on day 14” or “on the second Tuesday”.
    func monthlyDescription(start: Date, byWeekday: Bool, calendar cal: Calendar = .current) -> String {
        if byWeekday {
            let (ordinal, weekday) = Self.weekdayOrdinal(of: start, calendar: cal)
            let names = [1: "first", 2: "second", 3: "third", 4: "fourth", -1: "last"]
            return "on the \(names[ordinal] ?? "") \(cal.weekdaySymbols[weekday - 1])"
        }
        return "on day \(cal.component(.day, from: start))"
    }

    var endSummary: String {
        switch end {
        case .never: "Never"
        case .onDate(let day): day.formatted(date: .abbreviated, time: .omitted)
        case .afterCount(let n): n == 1 ? "After 1 time" : "After \(n) times"
        }
    }
}
