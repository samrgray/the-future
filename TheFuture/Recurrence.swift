import Foundation

/// Which weekdays of a month: “the first and third Monday”, “the last
/// weekday”. Positions are 1…5 or -1 for the last.
struct WeekdayPattern: Equatable, Codable {
    enum Days: Equatable, Codable {
        /// 1 = Sunday … 7 = Saturday.
        case specific(Set<Int>)
        /// Any day, Monday to Friday, or Saturday and Sunday.
        case day, weekday, weekendDay

        var weekdays: Set<Int> {
            switch self {
            case .specific(let days): days
            case .day: [1, 2, 3, 4, 5, 6, 7]
            case .weekday: Recurrence.workWeek
            case .weekendDay: [1, 7]
            }
        }

        var isGroup: Bool {
            if case .specific = self { return false }
            return true
        }
    }

    var positions: Set<Int>
    var days: Days

    static let allPositions = [1, 2, 3, 4, 5, -1]

    /// The pattern `date` itself falls on, like “the second Tuesday”. A fifth
    /// weekday is taken as the last, since that's what people usually mean.
    static func of(_ date: Date, calendar cal: Calendar = .current) -> WeekdayPattern {
        let (ordinal, weekday) = Recurrence.weekdayOrdinal(of: date, calendar: cal)
        return WeekdayPattern(positions: [ordinal], days: .specific([weekday]))
    }

    var orderedPositions: [Int] {
        Self.allPositions.filter(positions.contains)
    }

    /// The RRULE parts: `BYDAY=1MO,3MO`, or for a group `BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1`.
    var ruleParts: [String] {
        let codes = Recurrence.mondayFirstOrder(days.weekdays).map { Recurrence.weekdayCodes[$0 - 1] }
        if days.isGroup {
            return ["BYDAY=" + codes.joined(separator: ","),
                    "BYSETPOS=" + orderedPositions.map(String.init).joined(separator: ",")]
        }
        return ["BYDAY=" + orderedPositions.flatMap { pos in codes.map { "\(pos)\($0)" } }.joined(separator: ",")]
    }

    /// Reads BYDAY (and BYSETPOS), or nil for combinations the editor can't show.
    init?(byDay: String, setPos: String?) {
        let items = byDay.split(separator: ",").map(String.init)
        if let setPos {
            var weekdays: Set<Int> = []
            for item in items {
                guard let i = Recurrence.weekdayCodes.firstIndex(of: item) else { return nil }
                weekdays.insert(i + 1)
            }
            var positions: Set<Int> = []
            for value in setPos.split(separator: ",") {
                guard let n = Int(value), Self.allPositions.contains(n) else { return nil }
                positions.insert(n)
            }
            switch weekdays {
            case [1, 2, 3, 4, 5, 6, 7]: days = .day
            case Recurrence.workWeek: days = .weekday
            case [1, 7]: days = .weekendDay
            default:
                // One day with BYSETPOS is the same as giving it a position.
                guard weekdays.count == 1 else { return nil }
                days = .specific(weekdays)
            }
            self.positions = positions
            return
        }
        var pairs: Set<String> = []
        var positions: Set<Int> = []
        var weekdays: Set<Int> = []
        for item in items {
            guard item.count > 2, let i = Recurrence.weekdayCodes.firstIndex(of: String(item.suffix(2))),
                  let n = Int(item.dropLast(2)), Self.allPositions.contains(n)
            else { return nil }
            positions.insert(n)
            weekdays.insert(i + 1)
            pairs.insert(item)
        }
        // Every position with every day; anything patchier is beyond the editor.
        guard !pairs.isEmpty, pairs.count == positions.count * weekdays.count else { return nil }
        self.positions = positions
        days = .specific(weekdays)
    }

    init(positions: Set<Int>, days: Days) {
        self.positions = positions
        self.days = days
    }

    /// Whether `date` is one of the days this picks in its month.
    func matches(_ date: Date, calendar cal: Calendar = .current) -> Bool {
        let weekday = cal.component(.weekday, from: date)
        guard days.weekdays.contains(weekday) else { return false }
        let day = cal.component(.day, from: date)
        let length = cal.range(of: .day, in: .month, for: date)?.count ?? 31
        guard let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: date)) else { return false }

        if days.isGroup {
            // Position among all the group's days in the month.
            let matching = (1...length).filter { d in
                guard let date = cal.date(byAdding: .day, value: d - 1, to: monthStart) else { return false }
                return days.weekdays.contains(cal.component(.weekday, from: date))
            }
            guard let index = matching.firstIndex(of: day) else { return false }
            return positions.contains(index + 1) || (positions.contains(-1) && index == matching.count - 1)
        }
        let ordinal = (day - 1) / 7 + 1
        return positions.contains(ordinal) || (positions.contains(-1) && day + 7 > length)
    }

    /// “the first and third Monday”, “the last weekday”.
    func description(calendar cal: Calendar = .current) -> String {
        let names = [1: "first", 2: "second", 3: "third", 4: "fourth", 5: "fifth", -1: "last"]
        let which = ListFormatter.localizedString(byJoining: orderedPositions.map { names[$0] ?? "" })
        let what: String
        switch days {
        case .specific(let set):
            what = ListFormatter.localizedString(byJoining: Recurrence.mondayFirstOrder(set).map { cal.weekdaySymbols[$0 - 1] })
        case .day: what = "day"
        case .weekday: what = "weekday"
        case .weekendDay: what = "weekend day"
        }
        return "the \(which) \(what)"
    }
}

/// How an event repeats, written to Google as an RFC 5545 RRULE.
/// Empty sets (weekdays, monthDays, months) mean “the start date's”, so
/// moving the start moves a simple pattern with it.
struct Recurrence: Equatable, Codable {
    enum Frequency: String, CaseIterable, Identifiable, Codable {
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

    enum End: Equatable, Codable {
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
    /// Monthly, when there's no pattern: days of the month, 1…31, or -1…-7
    /// counted back from the end (-1 is the last day). Empty means the start
    /// date's day. Months without a chosen day (the 31st in April) skip it.
    var monthDays: Set<Int> = []
    /// Yearly only: months, 1…12. Empty means the start date's month.
    var months: Set<Int> = []
    /// Monthly or yearly: repeat on weekdays of the month instead of a date.
    /// Yearly allows specific days only.
    var pattern: WeekdayPattern? = nil
    var end: End = .never

    // Beyond RFC 5545. Any of these makes the series app-generated: the app
    // works out the dates and creates them in Google as single events.

    /// RFC 7529's SKIP, for dates that don't exist (the 31st in April, Feb 29).
    var missingDay: MissingDay = .omit
    /// What to do when a date falls on a day off.
    var adjustment: DayAdjustment = .none
    var daysOff = DaysOff()
    /// How far ahead app-generated events are created.
    var horizonMonths = 24

    var isAppGenerated: Bool { missingDay != .omit || adjustment != .none }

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
        bare.daysOff = DaysOff()
        bare.horizonMonths = 24
        return Preset.allCases.first { $0.recurrence == bare }
    }

    // MARK: - RRULE

    /// For example `RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;UNTIL=20270301T045959Z`.
    func rule(start: Date, isAllDay: Bool, calendar cal: Calendar = .current) -> String {
        var parts = ["FREQ=\(frequency.rawValue)"]
        if interval > 1 { parts.append("INTERVAL=\(interval)") }

        switch frequency {
        case .weekly where !weekdays.isEmpty:
            parts.append("BYDAY=" + Self.mondayFirstOrder(weekdays).map { Self.weekdayCodes[$0 - 1] }.joined(separator: ","))
        case .monthly:
            if let pattern {
                parts += pattern.ruleParts
            } else if !monthDays.isEmpty {
                parts.append("BYMONTHDAY=" + Self.ordered(monthDays).map(String.init).joined(separator: ","))
            }
        case .yearly where !months.isEmpty || pattern != nil:
            let chosen = months.isEmpty ? [cal.component(.month, from: start)] : months.sorted()
            parts.append("BYMONTH=" + chosen.map(String.init).joined(separator: ","))
            if let pattern {
                parts += pattern.ruleParts
            } else {
                parts.append("BYMONTHDAY=\(cal.component(.day, from: start))")
            }
        default:
            break
        }

        switch end {
        case .never:
            break
        case .afterCount(let count):
            parts.append("COUNT=\(max(1, count))")
        case .onDate(let day):
            parts.append("UNTIL=" + Self.until(endOf: day, isAllDay: isAllDay, calendar: cal))
        }
        return "RRULE:" + parts.joined(separator: ";")
    }

    /// All-day events take a plain date. Timed events need UTC, so the end of
    /// the chosen local day is converted, keeping an event late that evening.
    static func until(endOf day: Date, isAllDay: Bool, calendar cal: Calendar) -> String {
        if isAllDay { return untilStamp(day, isAllDay: true, calendar: cal) }
        let lastSecond = cal.date(bySettingHour: 23, minute: 59, second: 59, of: day) ?? day
        return untilStamp(lastSecond, isAllDay: false, calendar: cal)
    }

    /// `20270301` for all-day events, `20270301T045959Z` (UTC) otherwise.
    static func untilStamp(_ date: Date, isAllDay: Bool, calendar cal: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        if isAllDay {
            f.timeZone = cal.timeZone
            f.dateFormat = "yyyyMMdd"
        } else {
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        }
        return f.string(from: date)
    }

    /// Which occurrence of its weekday `date` is in its month: 1…4, or -1 for
    /// the last (a fifth one, which not every month has).
    static func weekdayOrdinal(of date: Date, calendar cal: Calendar = .current) -> (ordinal: Int, weekday: Int) {
        let day = cal.component(.day, from: date)
        let weekday = cal.component(.weekday, from: date)
        let ordinal = (day - 1) / 7 + 1
        return (ordinal >= 5 ? -1 : ordinal, weekday)
    }

    static func mondayFirstOrder(_ weekdays: Set<Int>) -> [Int] {
        weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }
    }

    // MARK: - First occurrence

    /// Whether `date` fits the pattern, ignoring the interval and end.
    /// `start` supplies the defaults for empty sets.
    func matches(_ date: Date, start: Date, calendar cal: Calendar = .current) -> Bool {
        switch frequency {
        case .daily:
            return true
        case .weekly:
            let days = weekdays.isEmpty ? [cal.component(.weekday, from: start)] : weekdays
            return days.contains(cal.component(.weekday, from: date))
        case .monthly:
            if let pattern { return pattern.matches(date, calendar: cal) }
            return Self.matchesMonthDays(monthDays.isEmpty ? [cal.component(.day, from: start)] : monthDays, date, calendar: cal)
        case .yearly:
            let chosen = months.isEmpty ? [cal.component(.month, from: start)] : months
            guard chosen.contains(cal.component(.month, from: date)) else { return false }
            if let pattern { return pattern.matches(date, calendar: cal) }
            return cal.component(.day, from: date) == cal.component(.day, from: start)
        }
    }

    private static func matchesMonthDays(_ days: Set<Int>, _ date: Date, calendar cal: Calendar) -> Bool {
        let day = cal.component(.day, from: date)
        let length = cal.range(of: .day, in: .month, for: date)?.count ?? 31
        return days.contains(day) || days.contains(day - length - 1)
    }

    /// The first day on or after `start` that fits, within ten years. Google
    /// counts the start as an occurrence even when it doesn't fit the rule,
    /// so a new series should begin on a day that does.
    func firstMatchingDay(onOrAfter start: Date, calendar cal: Calendar = .current) -> Date? {
        var day = cal.startOfDay(for: start)
        for _ in 0..<3660 {
            if matches(day, start: start, calendar: cal) { return day }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        return nil
    }
}

extension Recurrence {
    // MARK: - Reading Google's rule

    /// Reads a series' rule back, or nil if it uses parts the editor can't
    /// show (several rules, hourly, by week number, and so on). EXDATE and
    /// RDATE lines aren't part of the rule and are kept as they are.
    init?(lines: [String], start: Date, calendar cal: Calendar = .current) {
        let rules = lines.filter { $0.uppercased().hasPrefix("RRULE:") }
        guard rules.count == 1, var fields = Self.fields(of: rules[0]) else { return nil }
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
                guard let pattern = WeekdayPattern(byDay: byDay, setPos: fields.removeValue(forKey: "BYSETPOS")) else { return nil }
                self.pattern = pattern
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
                var chosen: Set<Int> = []
                for value in byMonth.split(separator: ",") {
                    guard let m = Int(value), (1...12).contains(m) else { return nil }
                    chosen.insert(m)
                }
                months = chosen == [startMonth] ? [] : chosen
                if let byDay = fields.removeValue(forKey: "BYDAY") {
                    let setPos = fields.removeValue(forKey: "BYSETPOS")
                    // BYSETPOS counts across the whole year's set, so it only means
                    // “in the month” when there's one month.
                    guard setPos == nil || chosen.count == 1,
                          let pattern = WeekdayPattern(byDay: byDay, setPos: setPos)
                    else { return nil }
                    self.pattern = pattern
                } else if let byMonthDay = fields.removeValue(forKey: "BYMONTHDAY") {
                    guard Int(byMonthDay) == startDay else { return nil }
                }
            } else if let byMonthDay = fields.removeValue(forKey: "BYMONTHDAY") {
                guard Int(byMonthDay) == startDay else { return nil }
            }
        case .daily:
            break
        }
        // Anything left over is more than the editor can show.
        guard fields.isEmpty else { return nil }
    }

    /// An RRULE line's parts, upper-cased, or nil if it's malformed.
    static func fields(of rule: String) -> [String: String]? {
        guard rule.uppercased().hasPrefix("RRULE:") else { return nil }
        var fields: [String: String] = [:]
        for part in rule.dropFirst("RRULE:".count).split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { String($0).uppercased() }
            guard pair.count == 2 else { return nil }
            fields[pair[0]] = pair[1]
        }
        return fields
    }

    /// The same rule with its end replaced: COUNT and UNTIL removed, then
    /// `count` or `until` added. Works on rules the editor can't show too.
    static func replacingEnd(of rule: String, count: Int? = nil, until: String? = nil) -> String {
        let kept = rule.dropFirst("RRULE:".count).split(separator: ";").filter {
            let key = $0.split(separator: "=").first?.uppercased()
            return key != "COUNT" && key != "UNTIL"
        }.map(String.init)
        var parts = kept
        if let count { parts.append("COUNT=\(max(1, count))") }
        if let until { parts.append("UNTIL=\(until)") }
        return "RRULE:" + parts.joined(separator: ";")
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
        let base = baseSummary(start: start, calendar: cal)
        return adjustment == .none ? base : base + ", or the " + adjustment.phrase
    }

    private func baseSummary(start: Date, calendar cal: Calendar) -> String {
        if let preset { return preset.title }
        var text = interval == 1
            ? "Every \(frequency.unit(plural: false))"
            : "Every \(interval) \(frequency.unit(plural: true))"
        switch frequency {
        case .weekly:
            let days = weekdays.isEmpty ? [cal.component(.weekday, from: start)] : Self.mondayFirstOrder(weekdays)
            if Set(days) == Self.workWeek {
                text += " on weekdays"
            } else {
                text += " on " + ListFormatter.localizedString(byJoining: days.map { cal.weekdaySymbols[$0 - 1] })
            }
        case .monthly:
            text += " " + monthlyDescription(start: start, calendar: cal)
        case .yearly:
            if !months.isEmpty || pattern != nil {
                text += " " + yearlyDescription(start: start, calendar: cal)
            }
        case .daily:
            break
        }
        return text
    }

    /// “on day 14”, “on days 1 and 15”, “on the second Tuesday”.
    func monthlyDescription(start: Date, calendar cal: Calendar = .current) -> String {
        if let pattern { return "on " + pattern.description(calendar: cal) }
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

    /// “in March and September”, “on the fourth Thursday of November”.
    func yearlyDescription(start: Date, calendar cal: Calendar = .current) -> String {
        let chosen = months.isEmpty ? [cal.component(.month, from: start)] : months.sorted()
        let monthNames = ListFormatter.localizedString(byJoining: chosen.map { cal.monthSymbols[$0 - 1] })
        if let pattern { return "on " + pattern.description(calendar: cal) + " of " + monthNames }
        return "on the \(cal.component(.day, from: start))\(Self.ordinalSuffix(cal.component(.day, from: start))) of " + monthNames
    }

    static func ordinalSuffix(_ n: Int) -> String {
        if (11...13).contains(n % 100) { return "th" }
        switch n % 10 {
        case 1: return "st"
        case 2: return "nd"
        case 3: return "rd"
        default: return "th"
        }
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

    var endSummary: String {
        switch end {
        case .never: "Never"
        case .onDate(let day): day.formatted(date: .abbreviated, time: .omitted)
        case .afterCount(let n): n == 1 ? "After 1 time" : "After \(n) times"
        }
    }
}

// MARK: - App-generated series

/// RFC 7529 SKIP: what happens to a date that doesn't exist in a month.
enum MissingDay: String, Codable, CaseIterable, Identifiable {
    /// Leave that month out (RFC 5545's behavior, and Google's).
    case omit
    /// Use the month's last day.
    case backward
    /// Use the first day of the next month.
    case forward

    var id: String { rawValue }

    var title: String {
        switch self {
        case .omit: "Skip That Month"
        case .backward: "Use the Last Day"
        case .forward: "Use the Next Month’s 1st"
        }
    }
}

/// Business-day conventions, as used in finance.
enum DayAdjustment: String, Codable, CaseIterable, Identifiable {
    case none, preceding, following, modifiedFollowing, modifiedPreceding, nearest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Don’t Move"
        case .preceding: "Previous Business Day"
        case .following: "Next Business Day"
        case .modifiedFollowing: "Modified Following"
        case .modifiedPreceding: "Modified Preceding"
        case .nearest: "Nearest Business Day"
        }
    }

    var explanation: String {
        switch self {
        case .none: "Events stay on days off."
        case .preceding: "A day off moves to the business day before."
        case .following: "A day off moves to the business day after."
        case .modifiedFollowing: "A day off moves to the business day after, unless that’s next month; then to the one before."
        case .modifiedPreceding: "A day off moves to the business day before, unless that’s last month; then to the one after."
        case .nearest: "A day off moves to the closest business day; on a tie, the earlier one."
        }
    }

    /// For summaries: “moved to the previous business day”.
    var phrase: String {
        switch self {
        case .none: ""
        case .preceding: "previous business day"
        case .following: "next business day"
        case .modifiedFollowing: "next business day in the month"
        case .modifiedPreceding: "previous business day in the month"
        case .nearest: "nearest business day"
        }
    }
}

/// Which days count as days off for adjustments.
struct DaysOff: Codable, Equatable {
    /// 1 = Sunday … 7 = Saturday.
    var weekdays: Set<Int> = [1, 7]
    /// A day with any event on one of these calendars is a holiday.
    var holidayCalendarIDs: [String] = []
}

extension Recurrence {
    /// The days the rule produces in [start's day, through], before any
    /// day-off adjustment, honoring the interval, end and missing-day setting.
    func slots(start: Date, through: Date, calendar cal: Calendar = .current) -> [Date] {
        let first = cal.startOfDay(for: start)
        let last = cal.startOfDay(for: through)
        var untilDay: Date?
        var limit = Int.max
        switch end {
        case .never: break
        case .onDate(let day): untilDay = cal.startOfDay(for: day)
        case .afterCount(let n): limit = n
        }

        var result: [Date] = []
        var seen: Set<Date> = []
        var period = 0
        // Enough periods to pass `through`, with a hard stop.
        while period < 5000 {
            let step = period * interval
            period += 1
            guard let candidates = candidates(periodOffset: step, start: first, calendar: cal) else { break }
            for day in candidates.sorted() where day >= first && !seen.contains(day) {
                if let untilDay, day > untilDay { return result }
                if day > last || result.count >= limit { return result }
                seen.insert(day)
                result.append(day)
            }
        }
        return result
    }

    /// The days in one period (`offset` days, weeks, months or years after
    /// the start's), or nil once periods can't be computed.
    private func candidates(periodOffset offset: Int, start: Date, calendar cal: Calendar) -> [Date]? {
        switch frequency {
        case .daily:
            return cal.date(byAdding: .day, value: offset, to: start).map { [$0] }
        case .weekly:
            guard let week = cal.date(byAdding: .weekOfYear, value: offset, to: cal.weekStart(for: start)) else { return nil }
            let days = weekdays.isEmpty ? [cal.component(.weekday, from: start)] : weekdays
            return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: week) }
                .filter { days.contains(cal.component(.weekday, from: $0)) }
        case .monthly:
            guard let startMonth = cal.date(from: cal.dateComponents([.year, .month], from: start)),
                  let month = cal.date(byAdding: .month, value: offset, to: startMonth) else { return nil }
            if let pattern { return daysOfMonth(month, calendar: cal).filter { pattern.matches($0, calendar: cal) } }
            let days = monthDays.isEmpty ? [cal.component(.day, from: start)] : monthDays
            return days.compactMap { resolve(day: $0, in: month, calendar: cal) }
        case .yearly:
            let year = cal.component(.year, from: start) + offset
            let chosen = months.isEmpty ? [cal.component(.month, from: start)] : months
            return chosen.flatMap { m -> [Date] in
                guard let month = cal.date(from: DateComponents(year: year, month: m, day: 1)) else { return [] }
                if let pattern { return daysOfMonth(month, calendar: cal).filter { pattern.matches($0, calendar: cal) } }
                return resolve(day: cal.component(.day, from: start), in: month, calendar: cal).map { [$0] } ?? []
            }
        }
    }

    private func daysOfMonth(_ month: Date, calendar cal: Calendar) -> [Date] {
        let length = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        return (0..<length).compactMap { cal.date(byAdding: .day, value: $0, to: month) }
    }

    /// Day `day` of `month` (negative counts back from the end), applying the
    /// missing-day setting when the month is too short.
    private func resolve(day: Int, in month: Date, calendar cal: Calendar) -> Date? {
        let length = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        let number = day > 0 ? day : length + day + 1
        if (1...length).contains(number) {
            return cal.date(byAdding: .day, value: number - 1, to: month)
        }
        switch missingDay {
        case .omit: return nil
        case .backward: return cal.date(byAdding: .day, value: length - 1, to: month)
        case .forward: return cal.date(byAdding: .month, value: 1, to: month)
        }
    }

    /// Moves `day` off a day off, per the adjustment.
    func adjust(_ day: Date, isOff: (Date) -> Bool, calendar cal: Calendar = .current) -> Date {
        guard adjustment != .none, isOff(day) else { return day }
        func search(_ direction: Int) -> Date? {
            var d = day
            for _ in 0..<60 {
                guard let next = cal.date(byAdding: .day, value: direction, to: d) else { return nil }
                d = next
                if !isOff(d) { return d }
            }
            return nil
        }
        let month = cal.component(.month, from: day)
        switch adjustment {
        case .none:
            return day
        case .preceding:
            return search(-1) ?? day
        case .following:
            return search(1) ?? day
        case .modifiedFollowing:
            if let d = search(1), cal.component(.month, from: d) == month { return d }
            return search(-1) ?? day
        case .modifiedPreceding:
            if let d = search(-1), cal.component(.month, from: d) == month { return d }
            return search(1) ?? day
        case .nearest:
            for k in 1..<60 {
                if let d = cal.date(byAdding: .day, value: -k, to: day), !isOff(d) { return d }
                if let d = cal.date(byAdding: .day, value: k, to: day), !isOff(d) { return d }
            }
            return day
        }
    }
}
