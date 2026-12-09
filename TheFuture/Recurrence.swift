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
    /// Monthly, when not by weekday: days of the month, 1…31, or -1…-7 counted
    /// back from the end (-1 is the last day). Empty means the start date's day.
    /// Months without a chosen day (the 31st in April) skip it.
    var monthDays: Set<Int> = []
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
        case .monthly where !monthDays.isEmpty:
            parts.append("BYMONTHDAY=" + Self.ordered(monthDays).map(String.init).joined(separator: ","))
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

}

extension Recurrence {
    // MARK: - Reading Google's rule

    /// Reads a series' rule back, or nil if it uses parts the editor can't
    /// show (several weekdays in a month, several rules, and so on). EXDATE
    /// and RDATE lines aren't part of the rule and are kept as they are.
    init?(lines: [String], start: Date, calendar cal: Calendar = .current) {
        let rules = lines.filter { $0.uppercased().hasPrefix("RRULE:") }
        guard rules.count == 1 else { return nil }
        var fields: [String: String] = [:]
        for part in rules[0].dropFirst("RRULE:".count).split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { String($0).uppercased() }
            guard pair.count == 2 else { return nil }
            fields[pair[0]] = pair[1]
        }
        guard let freq = fields.removeValue(forKey: "FREQ"), let frequency = Frequency(rawValue: freq) else { return nil }
        self.frequency = frequency
        fields["WKST"] = nil

        if let value = fields.removeValue(forKey: "INTERVAL") {
            guard let n = Int(value), n >= 1 else { return nil }
            interval = n
        }

        if let count = fields.removeValue(forKey: "COUNT") {
            guard let n = Int(count), n >= 1 else { return nil }
            end = .afterCount(n)
        } else if let until = fields.removeValue(forKey: "UNTIL") {
            guard let day = Self.parseUntil(until, calendar: cal) else { return nil }
            end = .onDate(day)
        }

        let startDay = cal.component(.day, from: start)
        let startMonth = cal.component(.month, from: start)
        switch frequency {
        case .weekly:
            if let byDay = fields.removeValue(forKey: "BYDAY") {
                var days: Set<Int> = []
                for code in byDay.split(separator: ",") {
                    guard let i = Self.weekdayCodes.firstIndex(of: String(code)) else { return nil }
                    days.insert(i + 1)
                }
                // Just the start's own weekday is the same as leaving it out.
                weekdays = days == [cal.component(.weekday, from: start)] ? [] : days
            }
        case .monthly:
            if let byDay = fields.removeValue(forKey: "BYDAY") {
                let (ordinal, weekday) = Self.weekdayOrdinal(of: start, calendar: cal)
                guard byDay == "\(ordinal)\(Self.weekdayCodes[weekday - 1])" else { return nil }
                monthlyByWeekday = true
            } else if let byMonthDay = fields.removeValue(forKey: "BYMONTHDAY") {
                var days: Set<Int> = []
                for value in byMonthDay.split(separator: ",") {
                    // Negative days count back from the month's end; the editor shows the last seven.
                    guard let day = Int(value), (1...31).contains(day) || (-7 ... -1).contains(day) else { return nil }
                    days.insert(day)
                }
                monthDays = days == [startDay] ? [] : days
            }
        case .yearly:
            if let byMonth = fields.removeValue(forKey: "BYMONTH") {
                guard Int(byMonth) == startMonth else { return nil }
            }
            if let byMonthDay = fields.removeValue(forKey: "BYMONTHDAY") {
                guard Int(byMonthDay) == startDay else { return nil }
            }
        case .daily:
            break
        }
        // Anything left over is more than the editor can show.
        guard fields.isEmpty else { return nil }
    }

    /// The local day an UNTIL falls on.
    private static func parseUntil(_ value: String, calendar cal: Calendar) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        if value.count == 8 {
            f.timeZone = cal.timeZone
            f.dateFormat = "yyyyMMdd"
            return f.date(from: value).map { cal.startOfDay(for: $0) }
        }
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = value.hasSuffix("Z") ? "yyyyMMdd'T'HHmmss'Z'" : "yyyyMMdd'T'HHmmss"
        return f.date(from: value).map { cal.startOfDay(for: $0) }
    }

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
            text += " " + monthlyDescription(start: start, calendar: cal)
        case .daily, .yearly:
            break
        }
        return text
    }

    /// “on day 14”, “on days 1 and 15” or “on the second Tuesday”.
    func monthlyDescription(start: Date, calendar cal: Calendar = .current) -> String {
        if monthlyByWeekday { return Self.weekdayOrdinalDescription(of: start, calendar: cal) }
        let days = monthDays.isEmpty ? [cal.component(.day, from: start)] : Self.ordered(monthDays)
        let fromStart = days.filter { $0 > 0 }
        var parts: [String] = []
        if fromStart.count == 1 {
            parts.append("day \(fromStart[0])")
        } else if !fromStart.isEmpty {
            parts.append("days " + ListFormatter.localizedString(byJoining: fromStart.map(String.init)))
        }
        parts += days.filter { $0 < 0 }.map { "the " + Self.fromEndName($0) + " day" }
        return "on " + ListFormatter.localizedString(byJoining: parts)
    }

    /// 1…31 in order, then the last day, second-to-last, and so on.
    static func ordered(_ days: Set<Int>) -> [Int] {
        days.filter { $0 > 0 }.sorted() + days.filter { $0 < 0 }.sorted(by: >)
    }

    /// -1 → “last”, -2 → “second-to-last”.
    static func fromEndName(_ day: Int) -> String {
        let names = [2: "second", 3: "third", 4: "fourth", 5: "fifth", 6: "sixth", 7: "seventh"]
        return day == -1 ? "last" : "\(names[-day] ?? "\(-day)th")-to-last"
    }

    /// “on the second Tuesday”.
    static func weekdayOrdinalDescription(of start: Date, calendar cal: Calendar = .current) -> String {
        let (ordinal, weekday) = weekdayOrdinal(of: start, calendar: cal)
        let names = [1: "first", 2: "second", 3: "third", 4: "fourth", -1: "last"]
        return "on the \(names[ordinal] ?? "") \(cal.weekdaySymbols[weekday - 1])"
    }

    var endSummary: String {
        switch end {
        case .never: "Never"
        case .onDate(let day): day.formatted(date: .abbreviated, time: .omitted)
        case .afterCount(let n): n == 1 ? "After 1 time" : "After \(n) times"
        }
    }
}
