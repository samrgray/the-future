import Foundation

/// A repeat rule the app runs itself, for patterns Google's rules can't
/// express (days off, business-day moves, Feb 30). The rule is stored once,
/// as an event on a hidden “The Future rules” calendar, and the app creates
/// its occurrences in Google as single events tagged with the rule's ID.
struct SmartRule: Codable, Equatable {
    var recurrence: Recurrence
    var title: String
    var location: String
    var notes: String
    var isAllDay: Bool
    /// The first slot's start; its time of day is every occurrence's.
    var start: Date
    /// Timed events: length in seconds.
    var duration: TimeInterval
    /// All-day events: how many days each covers.
    var allDayDays: Int
    var calendarID: String
    /// The last slot already created. A missing occurrence up to here was
    /// deleted by hand and isn't made again.
    var generatedThrough: Date?
    /// Timed events: the zones whose clocks the start and end follow. Nil
    /// (rules saved before time zones) means this device's zone.
    var startTimeZone: String?
    var endTimeZone: String?
    /// Floating time: occurrences keep their clock time on the iPhone's zone.
    var isFloating: Bool?
    /// Google's colorId for the occurrences; nil uses the calendar's color.
    var colorID: String?

    /// The first slot's date: the start's day on the rule's own clock, as a
    /// day on this device's calendar, which slots are counted in.
    var startDay: Date { Self.day(of: start, zone: zone) }

    /// `date`'s day on `zone`'s clock, as midnight on this device's calendar.
    static func day(of date: Date, zone: TimeZone, calendar cal: Calendar = .current) -> Date {
        var zoned = cal
        zoned.timeZone = zone
        let parts = zoned.dateComponents([.year, .month, .day], from: date)
        return cal.date(from: parts) ?? cal.startOfDay(for: date)
    }

    /// The zone whose clock sets each occurrence's day and time.
    var zone: TimeZone {
        guard !isAllDay, isFloating != true, let startTimeZone, let zone = TimeZone(identifier: startTimeZone) else { return .current }
        return zone
    }

    init(draft: EventDraft, recurrence: Recurrence, calendar cal: Calendar = .current) {
        self.recurrence = recurrence
        title = draft.title
        location = draft.location
        notes = draft.notes
        isAllDay = draft.isAllDay
        start = draft.start
        duration = max(0, draft.end.timeIntervalSince(draft.start))
        allDayDays = max(1, cal.dayCount(from: draft.start, to: draft.end) + 1)
        calendarID = draft.calendarID
        generatedThrough = nil
        colorID = draft.colorID
        if !draft.isAllDay {
            startTimeZone = draft.startTimeZoneID
            endTimeZone = draft.endTimeZoneID
            isFloating = draft.isFloating ? true : nil
        }
    }

    /// `date`'s day on this rule's clock.
    func draftDay(of date: Date) -> Date { Self.day(of: date, zone: zone) }

    /// The event for one occurrence, on `day`.
    func draft(on day: Date, calendar cal: Calendar = .current) -> EventDraft {
        let start: Date
        let end: Date
        if isAllDay {
            start = cal.startOfDay(for: day)
            end = cal.date(byAdding: .day, value: allDayDays - 1, to: start) ?? start
        } else {
            // The slot's date, at the rule's time on its own zone's clock.
            var zoned = cal
            zoned.timeZone = zone
            var parts = cal.dateComponents([.year, .month, .day], from: day)
            let time = zoned.dateComponents([.hour, .minute], from: self.start)
            parts.hour = time.hour ?? 9
            parts.minute = time.minute ?? 0
            start = zoned.date(from: parts) ?? day
            end = start.addingTimeInterval(duration)
        }
        var draft = EventDraft(title: title, isAllDay: isAllDay, start: start, end: end,
                               calendarID: calendarID, location: location, notes: notes)
        draft.colorID = colorID
        if !isAllDay {
            draft.startTimeZoneID = zone.identifier
            draft.endTimeZoneID = endTimeZone.flatMap { TimeZone(identifier: $0)?.identifier } ?? zone.identifier
            if isFloating == true {
                draft.endTimeZoneID = zone.identifier
                draft.isFloating = true
            }
        }
        return draft
    }
}

@MainActor
final class SmartRules: ObservableObject {
    nonisolated static let calendarName = "The Future rules"
    nonisolated static let ruleKey = "futureRuleID"
    nonisolated static let slotKey = "futureSlot"
    /// The day the app put the occurrence on, to tell whether it was moved by hand.
    nonisolated static let dayKey = "futureDay"
    nonisolated private static let recordKey = "futureRule"

    private let api: GoogleCalendarAPI
    /// Read fresh each time, so a change of the iPhone's time zone applies.
    private var cal: Calendar { Calendar.current }
    private var calendarID: String?
    private var lastSync = Date.distantPast
    private var syncing = false

    init(api: GoogleCalendarAPI) {
        self.api = api
    }

    // MARK: - Keys

    nonisolated private static var dayFormatter: DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    nonisolated static func key(_ day: Date) -> String { dayFormatter.string(from: day) }
    /// The day an occurrence is on by its rule's own clock, to compare with
    /// the stored day, which was the slot's date.
    nonisolated static func key(_ date: Date, in zone: TimeZone) -> String {
        let f = dayFormatter
        f.timeZone = zone
        return f.string(from: date)
    }
    nonisolated static func day(_ key: String) -> Date? { dayFormatter.date(from: key) }

    // MARK: - Rule records

    private func rulesCalendar(create: Bool) async throws -> String? {
        if let calendarID { return calendarID }
        calendarID = try await api.rulesCalendarID(named: Self.calendarName, create: create)
        return calendarID
    }

    private func encode(_ rule: SmartRule) throws -> String {
        String(decoding: try JSONEncoder().encode(rule), as: UTF8.self)
    }

    private func decode(_ text: String?) -> SmartRule? {
        guard let text else { return nil }
        return try? JSONDecoder().decode(SmartRule.self, from: Data(text.utf8))
    }

    /// The rule record's event body: an all-day marker on the start day,
    /// with the rule as JSON in its description.
    private func recordBody(_ rule: SmartRule) throws -> Data {
        let day = Self.key(rule.startDay)
        let next = Self.key(cal.date(byAdding: .day, value: 1, to: rule.startDay) ?? rule.startDay)
        let body: [String: Any] = [
            "summary": "↻ " + (rule.title.isEmpty ? "(No title)" : rule.title),
            "description": try encode(rule),
            "start": ["date": day],
            "end": ["date": next],
            "transparency": "transparent",
            "extendedProperties": ["private": [Self.recordKey: "1"]],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    func rule(id: String) async throws -> SmartRule? {
        guard let calendarID = try await rulesCalendar(create: false) else { return nil }
        let records = try await api.taggedEvents(calendarID: calendarID, property: "\(Self.recordKey)=1")
        return decode(records.first { $0.id == id }?.description)
    }

    private func save(_ rule: SmartRule, id: String) async throws {
        guard let calendarID = try await rulesCalendar(create: true) else { return }
        _ = try await api.update(calendarID: calendarID, eventID: id, body: recordBody(rule), palette: [:])
    }

    // MARK: - Creating

    /// Stores the rule and creates its occurrences.
    func create(_ draft: EventDraft, recurrence: Recurrence) async throws {
        guard let calendarID = try await rulesCalendar(create: true) else { return }
        var rule = SmartRule(draft: draft, recurrence: recurrence, calendar: cal)
        // The first slot is the rule's start, so the defaults (“the start's day”) stay put.
        if let first = recurrence.slots(start: rule.startDay, through: horizonEnd(for: recurrence), calendar: cal).first,
           !cal.isDate(first, inSameDayAs: rule.startDay) {
            rule.start = rule.draft(on: first, calendar: cal).start
        }
        let record = try await api.insert(calendarID: calendarID, body: recordBody(rule), palette: [:])
        try await sync(rule, id: record.eventID)
    }

    // MARK: - Keeping up to date

    private func horizonEnd(for recurrence: Recurrence) -> Date {
        cal.date(byAdding: .month, value: recurrence.horizonMonths, to: cal.startOfDay(for: Date())) ?? Date()
    }

    /// Brings every rule's occurrences up to date: extends them to the
    /// horizon and moves any whose day became a day off. Returns whether
    /// anything in Google changed.
    @discardableResult
    func syncAll(force: Bool = false) async -> Bool {
        guard !syncing, force || Date().timeIntervalSince(lastSync) > 1800 else { return false }
        syncing = true
        defer { syncing = false }
        do {
            guard let calendarID = try await rulesCalendar(create: false) else {
                lastSync = Date()
                return false
            }
            var changed = false
            for record in try await api.taggedEvents(calendarID: calendarID, property: "\(Self.recordKey)=1") {
                guard let rule = decode(record.description) else { continue }
                if try await sync(rule, id: record.id) { changed = true }
            }
            lastSync = Date()
            return changed
        } catch {
            return false
        }
    }

    /// Creates, moves and removes one rule's occurrences from today on.
    @discardableResult
    private func sync(_ rule: SmartRule, id: String) async throws -> Bool {
        var rule = rule
        let today = cal.startOfDay(for: Date())
        let through = horizonEnd(for: rule.recurrence)
        let slots = rule.recurrence.slots(start: rule.startDay, through: through, calendar: cal)

        // Days off: chosen weekdays, plus any day with an event on a holiday calendar.
        var holidays: Set<String> = []
        let searchFrom = cal.date(byAdding: .day, value: -60, to: today) ?? today
        let searchTo = cal.date(byAdding: .day, value: 60, to: through) ?? through
        for holidayCalendar in rule.recurrence.daysOff.holidayCalendarIDs {
            for event in try await api.events(calendarID: holidayCalendar, from: searchFrom, to: searchTo, palette: [:]) {
                var day = cal.startOfDay(for: event.start)
                while day <= event.lastMoment {
                    holidays.insert(Self.key(day))
                    guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
                    day = next
                }
            }
        }
        let offWeekdays = rule.recurrence.daysOff.weekdays
        let isOff: (Date) -> Bool = { [cal] day in
            offWeekdays.contains(cal.component(.weekday, from: day)) || holidays.contains(Self.key(day))
        }

        let existing = try await api.taggedEvents(
            calendarID: rule.calendarID,
            property: "\(Self.ruleKey)=\(id)",
            from: cal.date(byAdding: .day, value: -60, to: today)
        )
        var bySlot: [String: TaggedEvent] = [:]
        for event in existing {
            if let slot = event.properties[Self.slotKey] { bySlot[slot] = event }
        }

        var changed = false
        var usedDays: Set<String> = []
        let slotKeys = Set(slots.map(Self.key))
        for slot in slots {
            let slotKey = Self.key(slot)
            let day = rule.recurrence.adjust(slot, isOff: isOff, calendar: cal)
            let dayKey = Self.key(day)
            // Two slots landing on one day make one event.
            guard !usedDays.contains(dayKey) else { continue }
            usedDays.insert(dayKey)

            if let event = bySlot[slotKey] {
                let currentDay = Self.key(event.start, in: rule.zone)
                // Moved by hand, or already right: leave it.
                guard currentDay == event.properties[Self.dayKey], currentDay != dayKey, day >= today else { continue }
                var body = rule.draft(on: day, calendar: cal).body(comparedTo: nil)
                body = body.filter { $0.key == "start" || $0.key == "end" }
                body["extendedProperties"] = ["private": [Self.ruleKey: id, Self.slotKey: slotKey, Self.dayKey: dayKey]]
                _ = try await api.update(calendarID: rule.calendarID, eventID: event.id,
                                         body: JSONSerialization.data(withJSONObject: body), palette: [:])
                changed = true
            } else if day >= today, rule.generatedThrough.map({ slot > $0 }) ?? true {
                var body = rule.draft(on: day, calendar: cal).body(comparedTo: nil)
                EventDraft.addPrivateProperties([Self.ruleKey: id, Self.slotKey: slotKey, Self.dayKey: dayKey], to: &body)
                _ = try await api.insert(calendarID: rule.calendarID,
                                         body: JSONSerialization.data(withJSONObject: body), palette: [:])
                changed = true
            }
        }

        // Occurrences the rule no longer makes (its end moved earlier), if untouched.
        for event in existing where event.start >= today {
            guard let slot = event.properties[Self.slotKey], !slotKeys.contains(slot),
                  let slotDay = Self.day(slot), slotDay >= rule.startDay,
                  Self.key(event.start, in: rule.zone) == event.properties[Self.dayKey]
            else { continue }
            try await api.delete(calendarID: rule.calendarID, eventID: event.id)
            changed = true
        }

        if let last = slots.last, rule.generatedThrough.map({ last > $0 }) ?? true {
            rule.generatedThrough = last
            try await save(rule, id: id)
        }
        return changed
    }

    // MARK: - Editing and deleting

    /// Ends the rule the day before `slot` and deletes its occurrences from
    /// there on. From the first slot, the rule itself is deleted.
    func endRule(id: String, before slot: Date) async throws {
        guard let rule = try await rule(id: id), let calendarID = try await rulesCalendar(create: false) else { return }
        let slotDay = cal.startOfDay(for: slot)
        for event in try await api.taggedEvents(calendarID: rule.calendarID, property: "\(Self.ruleKey)=\(id)") {
            guard let key = event.properties[Self.slotKey], let day = Self.day(key), day >= slotDay else { continue }
            try await api.delete(calendarID: rule.calendarID, eventID: event.id)
        }
        if slotDay <= rule.startDay {
            try await api.delete(calendarID: calendarID, eventID: id)
        } else {
            var ended = rule
            ended.recurrence.end = .onDate(cal.date(byAdding: .day, value: -1, to: slotDay) ?? slotDay)
            try await save(ended, id: id)
        }
    }

    /// Deletes every occurrence, past and future, and the rule.
    func deleteRule(id: String) async throws {
        guard let rule = try await rule(id: id), let calendarID = try await rulesCalendar(create: false) else { return }
        for event in try await api.taggedEvents(calendarID: rule.calendarID, property: "\(Self.ruleKey)=\(id)") {
            try await api.delete(calendarID: rule.calendarID, eventID: event.id)
        }
        try await api.delete(calendarID: calendarID, eventID: id)
    }

    /// Applies an edit to `occurrence` and every one after it: the old rule
    /// ends before it, and a new rule starts at its slot with the changes.
    /// If the new repeat is one Google can do itself, returns the draft for
    /// a Google series instead of making a rule.
    func editFuture(_ draft: EventDraft, occurrence: CalendarEvent) async throws -> EventDraft? {
        guard let id = occurrence.ruleID, let old = try await rule(id: id) else { return nil }
        let slot = occurrence.ruleSlot.flatMap(Self.day) ?? old.draftDay(of: occurrence.start)
        try await endRule(id: id, before: slot)

        var start = draft
        // The new rule begins at the slot, keeping the edited time of day and
        // length, counted on the clock of the event's own zone.
        var zoned = cal
        if !draft.isAllDay { zoned.timeZone = draft.startZone }
        let draftDay = draft.isAllDay ? cal.startOfDay(for: draft.start) : SmartRule.day(of: draft.start, zone: draft.startZone)
        let shift = cal.dayCount(from: draftDay, to: slot)
        start.start = zoned.date(byAdding: .day, value: shift, to: draft.start) ?? draft.start
        start.end = zoned.date(byAdding: .day, value: shift, to: draft.end) ?? draft.end

        var recurrence = draft.recurrence ?? old.recurrence
        if recurrence == old.recurrence, case .afterCount(let n) = recurrence.end {
            let before = old.recurrence.slots(start: old.startDay, through: cal.date(byAdding: .day, value: -1, to: slot) ?? slot, calendar: cal).count
            recurrence.end = .afterCount(max(1, n - before))
        }
        guard recurrence.isAppGenerated else {
            start.recurrence = recurrence
            return start
        }
        try await create(start, recurrence: recurrence)
        return nil
    }
}
