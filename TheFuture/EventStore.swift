import SwiftUI

/// Holds calendars and events, fetches them from Google in three-month chunks
/// around wherever the month view is scrolled, and caches them on disk.
@MainActor
final class EventStore: ObservableObject {
    /// Google's calendars with any name or color Sam set in the app laid over them.
    @Published private(set) var calendars: [GCalendar] = [] {
        didSet { calendarsByID = Dictionary(calendars.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    }
    /// Calendars as Google sends them. Cached as they are, so a custom name or color can be undone.
    private var googleCalendars: [GCalendar] = [] {
        didSet { applyCalendarOverrides() }
    }
    /// Names Sam gave calendars in the app only, by calendar id. Google keeps its own name.
    @Published private(set) var calendarNames: [String: String] {
        didSet {
            UserDefaults.standard.set(calendarNames, forKey: Keys.names)
            applyCalendarOverrides()
        }
    }
    /// Colors Sam gave calendars in the app only (hex), by calendar id.
    @Published private(set) var calendarColors: [String: String] {
        didSet {
            UserDefaults.standard.set(calendarColors, forKey: Keys.colors)
            applyCalendarOverrides()
        }
    }
    @Published private(set) var eventsByWeek: [Date: [CalendarEvent]] = [:]
    @Published private(set) var isLoading = false
    /// What the last sync got from Google, for diagnosing missing events.
    @Published private(set) var syncReport: [String] = []
    @Published var errorMessage: String?
    /// When events last came back from Google without errors.
    @Published private(set) var lastSynced: Date? {
        didSet { UserDefaults.standard.set(lastSynced, forKey: Keys.lastSynced) }
    }
    @Published var hiddenCalendarIDs: Set<String> {
        didSet { UserDefaults.standard.set(Array(hiddenCalendarIDs), forKey: Keys.hidden) }
    }
    /// Calendar ids in the order the side menu lists them. Calendars not in it go last.
    @Published private(set) var calendarOrder: [String] {
        didSet { UserDefaults.standard.set(calendarOrder, forKey: Keys.order) }
    }
    /// Calendars dragged into the side menu's collapsible More section.
    @Published private(set) var moreCalendarIDs: Set<String> {
        didSet { UserDefaults.standard.set(Array(moreCalendarIDs), forKey: Keys.more) }
    }
    /// Calendars listed in the quick calendars bar below the month.
    @Published var quickCalendarIDs: Set<String> {
        didSet { UserDefaults.standard.set(Array(quickCalendarIDs), forKey: Keys.quick) }
    }

    private enum Keys {
        static let hidden = "hiddenCalendarIDs"
        static let hiddenInitialized = "hiddenCalendarIDsInitialized"
        static let order = "calendarOrder"
        static let more = "moreCalendarIDs"
        static let quick = "quickCalendarIDs"
        static let names = "calendarNames"
        static let colors = "calendarColors"
        static let lastSynced = "lastSynced"
        /// The zone floating events were last moved to in Google.
        static let refloatedZone = "refloatedZone"
    }

    private let api: GoogleCalendarAPI
    /// Series the app generates itself (see SmartRules).
    let rules: SmartRules
    /// Read fresh each time, so a change of the iPhone's time zone applies.
    private var cal: Calendar { Calendar.current }
    /// Bumped when the time zone changes, so fetches begun before it are dropped.
    private var zoneGeneration = 0
    /// Set once per launch, since events saved elsewhere may need moving too.
    private var refloatPending = true
    private var calendarsByID: [String: GCalendar] = [:]
    private var palette: [String: EventColor] = [:]
    private var chunks: [Int: [CalendarEvent]] = [:]
    private var freshChunks: Set<Int> = []
    private var inFlight: Set<Int> = [] {
        didSet { isLoading = !inFlight.isEmpty }
    }
    private var calendarsLoaded = false
    private var lastRefresh = Date.distantPast
    private var anchor = Date()
    /// Recent creates, edits and deletes, replayed over any fetch that started
    /// before them so a slow response can't undo them.
    private var localEdits: [(at: Date, oldID: String?, event: CalendarEvent?)] = []

    init(api: GoogleCalendarAPI) {
        self.api = api
        rules = SmartRules(api: api)
        hiddenCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.hidden) ?? [])
        calendarOrder = UserDefaults.standard.stringArray(forKey: Keys.order) ?? []
        moreCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.more) ?? [])
        quickCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.quick) ?? [])
        calendarNames = UserDefaults.standard.dictionary(forKey: Keys.names) as? [String: String] ?? [:]
        calendarColors = UserDefaults.standard.dictionary(forKey: Keys.colors) as? [String: String] ?? [:]
        lastSynced = UserDefaults.standard.object(forKey: Keys.lastSynced) as? Date
        loadCache()
    }

    /// Reads the calendar choices again after a backup's settings were put back.
    func reloadPreferences() {
        hiddenCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.hidden) ?? [])
        calendarOrder = UserDefaults.standard.stringArray(forKey: Keys.order) ?? []
        moreCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.more) ?? [])
        quickCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.quick) ?? [])
        calendarNames = UserDefaults.standard.dictionary(forKey: Keys.names) as? [String: String] ?? [:]
        calendarColors = UserDefaults.standard.dictionary(forKey: Keys.colors) as? [String: String] ?? [:]
    }

    // MARK: - Reading

    func visibleEvents(weekStart: Date) -> [CalendarEvent] {
        (eventsByWeek[weekStart] ?? []).filter { !hiddenCalendarIDs.contains($0.calendarID) }
    }

    func events(on day: Date) -> [CalendarEvent] {
        let dayStart = cal.startOfDay(for: day)
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return visibleEvents(weekStart: cal.weekStart(for: day))
            .filter { $0.start < dayEnd && $0.lastMoment >= dayStart }
            .sorted { a, b in
                if a.isAllDay != b.isAllDay { return a.isAllDay }
                if a.start != b.start { return a.start < b.start }
                return a.title < b.title
            }
    }

    func calendar(for event: CalendarEvent) -> GCalendar? {
        calendarsByID[event.calendarID]
    }

    func colors(for event: CalendarEvent) -> (background: Color, foreground: Color) {
        if let own = GoogleEventColor.with(id: event.colorId) {
            return (own.color, Color(hex: own.textHex))
        }
        if let bg = event.backgroundHex {
            return (Color(hex: bg), Color(hex: event.foregroundHex ?? "#ffffff"))
        }
        if let c = calendarsByID[event.calendarID] {
            return (Color(hex: c.backgroundHex), Color(hex: c.foregroundHex))
        }
        return (.accentColor, .white)
    }

    /// Calendars the user can add events to.
    var writableCalendars: [GCalendar] { calendars.filter(\.canEdit) }

    /// Calendars in the order set by dragging them in the side menu.
    var orderedCalendars: [GCalendar] {
        let rank = Dictionary(calendarOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return calendars.enumerated().sorted { a, b in
            switch (rank[a.element.id], rank[b.element.id]) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
    }

    var mainCalendars: [GCalendar] { orderedCalendars.filter { !moreCalendarIDs.contains($0.id) } }
    var moreCalendars: [GCalendar] { orderedCalendars.filter { moreCalendarIDs.contains($0.id) } }

    /// The name Google has for a calendar, before any custom name.
    func googleName(of id: String) -> String? {
        googleCalendars.first { $0.id == id }?.name
    }

    /// Sets or, with nil or blank, clears a calendar's in-app name.
    func setCustomName(_ name: String?, for id: String) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        calendarNames[id] = trimmed.isEmpty || trimmed == googleName(of: id) ? nil : trimmed
    }

    /// Sets or, with nil, clears a calendar's in-app color.
    func setCustomColor(_ hex: String?, for id: String) {
        calendarColors[id] = hex
    }

    func moveCalendar(_ id: String, toMore: Bool) {
        var main = mainCalendars.map(\.id).filter { $0 != id }
        var more = moreCalendars.map(\.id).filter { $0 != id }
        if toMore { more.insert(id, at: 0) } else { main.append(id) }
        arrangeCalendars(main: main, more: more)
    }

    private func applyCalendarOverrides() {
        calendars = googleCalendars.map { c in
            let hex = calendarColors[c.id]
            return GCalendar(
                id: c.id,
                name: calendarNames[c.id] ?? c.name,
                backgroundHex: hex ?? c.backgroundHex,
                foregroundHex: hex.map(UIColor.readableTextHex(on:)) ?? c.foregroundHex,
                isPrimary: c.isPrimary,
                selectedInGoogle: c.selectedInGoogle,
                accessRole: c.accessRole
            )
        }
    }

    /// Saves a new arrangement from the side menu: the main list, then the More section.
    func arrangeCalendars(main: [String], more: [String]) {
        calendarOrder = main + more
        moreCalendarIDs = Set(more)
    }

    var defaultCalendarID: String? {
        writableCalendars.first(where: \.isPrimary)?.id ?? writableCalendars.first?.id
    }

    func canEdit(_ event: CalendarEvent) -> Bool {
        calendarsByID[event.calendarID]?.canEdit == true && event.canModify != false
    }

    // MARK: - Writing

    /// Creates the event, or saves changes to `original`. Updates the month view
    /// straight away with what Google returns.
    /// Returns nil if a one-off event became a series and its occurrence on
    /// the same day can't be found after reloading.
    /// `sendUpdates` ("all" or "none") says whether Google emails the guests.
    func save(_ draft: EventDraft, original: CalendarEvent?, originalDraft: EventDraft?, sendUpdates: String? = nil) async throws -> CalendarEvent? {
        var draft = draft
        if draft.recurrence != nil, draft.recurrence != originalDraft?.recurrence {
            draft.alignStartToRecurrence()
        }
        guard let original, let originalDraft else {
            let created = try await api.insert(calendarID: draft.calendarID, body: draft.payload(comparedTo: nil), palette: palette, sendUpdates: sendUpdates)
            if draft.recurrence != nil {
                // Google returns the series, not its occurrences, so fetch those.
                await reloadVisible()
                return created
            }
            replace(oldID: nil, with: created)
            return created
        }

        var saved = original
        var fieldsOnly = draft
        fieldsOnly.calendarID = originalDraft.calendarID
        if fieldsOnly != originalDraft {
            var body = draft.body(comparedTo: originalDraft)
            if draft.guestsChanged(from: originalDraft) {
                body["attendees"] = try await attendeesBody(calendarID: original.calendarID, eventID: original.eventID, guests: draft.guests)
            }
            saved = try await api.update(
                calendarID: original.calendarID,
                eventID: original.eventID,
                body: JSONSerialization.data(withJSONObject: body),
                palette: palette,
                sendUpdates: sendUpdates
            )
        }
        if draft.calendarID != original.calendarID {
            saved = try await api.move(
                calendarID: original.calendarID,
                eventID: original.eventID,
                to: draft.calendarID,
                palette: palette,
                sendUpdates: sendUpdates
            )
        }
        if draft.recurrence != nil, originalDraft.recurrence == nil {
            // Now a series: Google returns the series, so fetch its occurrences.
            replace(oldID: original.id, with: nil)
            await reloadVisible()
            let seriesID = saved.eventID
            return visibleEvents(weekStart: cal.weekStart(for: draft.start)).first {
                $0.seriesID == seriesID && $0.calendarID == saved.calendarID && cal.isDate($0.start, inSameDayAs: draft.start)
            }
        }
        replace(oldID: original.id, with: saved)
        return saved
    }

    /// The series an occurrence belongs to, with its repeat rule.
    func series(of occurrence: CalendarEvent) async throws -> CalendarEvent? {
        guard let seriesID = occurrence.seriesID else { return nil }
        return try await api.event(calendarID: occurrence.calendarID, eventID: seriesID, palette: palette)
    }

    func delete(_ event: CalendarEvent, sendUpdates: String? = nil) async throws {
        try await api.delete(calendarID: event.calendarID, eventID: event.eventID, sendUpdates: sendUpdates)
        replace(oldID: event.id, with: nil)
    }

    // MARK: - Repeating series

    /// Applies the edits made to one occurrence to its whole series.
    /// Title, location and notes are copied if they changed. A change of time
    /// is applied as a shift: the series keeps its own start date, moved by
    /// the same number of days, and takes the new time of day and length.
    /// Returns the edited occurrence as reloaded from Google, if it can be found.
    func saveSeries(_ draft: EventDraft, occurrence: CalendarEvent, originalDraft: EventDraft, sendUpdates: String? = nil) async throws -> CalendarEvent? {
        guard let seriesID = occurrence.seriesID else {
            return try await save(draft, original: occurrence, originalDraft: originalDraft, sendUpdates: sendUpdates)
        }
        let series = try await api.event(calendarID: occurrence.calendarID, eventID: seriesID, palette: palette)
        let seriesDraft = EventDraft(event: series)
        var updated = seriesDraft

        if draft.title != originalDraft.title { updated.title = draft.title }
        if draft.location != originalDraft.location { updated.location = draft.location }
        if draft.notes != originalDraft.notes { updated.notes = draft.notes }
        if draft.colorID != originalDraft.colorID { updated.colorID = draft.colorID }
        let guestsChanged = draft.guestsChanged(from: originalDraft)
        if guestsChanged { updated.guests = seriesDraft.applyingGuestChanges(from: originalDraft, to: draft) }
        if draft.guestsCanModify != originalDraft.guestsCanModify { updated.guestsCanModify = draft.guestsCanModify }
        if draft.guestsCanInviteOthers != originalDraft.guestsCanInviteOthers { updated.guestsCanInviteOthers = draft.guestsCanInviteOthers }
        if draft.guestsCanSeeOtherGuests != originalDraft.guestsCanSeeOtherGuests { updated.guestsCanSeeOtherGuests = draft.guestsCanSeeOtherGuests }
        let ruleChanged = draft.recurrence != originalDraft.recurrence && draft.recurrence != nil
        if ruleChanged { updated.recurrence = draft.recurrence }

        let zonesChanged = draft.startTimeZoneID != originalDraft.startTimeZoneID || draft.endTimeZoneID != originalDraft.endTimeZoneID
            || draft.isFloating != originalDraft.isFloating
        if draft.isAllDay != originalDraft.isAllDay || draft.start != originalDraft.start || draft.end != originalDraft.end || zonesChanged {
            // Days and times are counted on the clock of the event's own zone.
            var zoned = cal
            if !draft.isAllDay { zoned.timeZone = draft.startZone }
            var seriesZoned = cal
            if !seriesDraft.isAllDay { seriesZoned.timeZone = seriesDraft.startZone }
            let dayShift = zoned.dayCount(from: originalDraft.start, to: draft.start)
            let seriesDayParts = seriesZoned.dateComponents([.year, .month, .day], from: series.start)
            let seriesDay = zoned.date(byAdding: .day, value: dayShift, to: zoned.date(from: seriesDayParts) ?? series.start) ?? series.start
            updated.isAllDay = draft.isAllDay
            updated.startTimeZoneID = draft.startTimeZoneID
            updated.endTimeZoneID = draft.endTimeZoneID
            updated.isFloating = draft.isFloating
            if draft.isAllDay {
                updated.start = seriesDay
                let days = cal.dayCount(from: draft.start, to: draft.end)
                updated.end = cal.date(byAdding: .day, value: days, to: seriesDay) ?? seriesDay
            } else {
                let time = zoned.dateComponents([.hour, .minute], from: draft.start)
                updated.start = zoned.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: seriesDay) ?? seriesDay
                updated.end = updated.start.addingTimeInterval(draft.end.timeIntervalSince(draft.start))
            }
        }

        if ruleChanged { updated.alignStartToRecurrence() }

        if updated != seriesDraft {
            var body = updated.body(comparedTo: seriesDraft)
            if guestsChanged {
                body["attendees"] = try await attendeesBody(calendarID: series.calendarID, eventID: seriesID, guests: updated.guests)
            }
            _ = try await api.update(
                calendarID: series.calendarID,
                eventID: seriesID,
                body: JSONSerialization.data(withJSONObject: body),
                palette: palette,
                sendUpdates: sendUpdates
            )
        }
        var calendarID = occurrence.calendarID
        if draft.calendarID != occurrence.calendarID {
            _ = try await api.move(calendarID: occurrence.calendarID, eventID: seriesID, to: draft.calendarID, palette: palette, sendUpdates: sendUpdates)
            calendarID = draft.calendarID
        }

        // Every occurrence may have changed, so reload rather than patch locally.
        removeSeries(seriesID)
        await reloadVisible()
        return visibleEvents(weekStart: cal.weekStart(for: draft.start)).first {
            $0.seriesID == seriesID && $0.calendarID == calendarID && cal.isDate($0.start, inSameDayAs: draft.start)
        }
    }

    func deleteSeries(of occurrence: CalendarEvent, sendUpdates: String? = nil) async throws {
        guard let seriesID = occurrence.seriesID else { return try await delete(occurrence, sendUpdates: sendUpdates) }
        try await api.delete(calendarID: occurrence.calendarID, eventID: seriesID, sendUpdates: sendUpdates)
        removeSeries(seriesID)
        await reloadVisible()
    }

    // MARK: - This and following

    /// What splitting a series needs: its rule as Google has it, and how many
    /// occurrences come before the one being changed.
    private struct SeriesSource {
        var raw: [String: Any]
        let rule: String
        let extras: [String]
        let isAllDay: Bool
        let before: Int
    }

    private func loadSource(of seriesID: String, calendarID: String, before occurrence: CalendarEvent) async throws -> SeriesSource {
        let before = try await api.instanceIDs(calendarID: calendarID, seriesID: seriesID, before: occurrence.start).count
        let data = try await api.rawEvent(calendarID: calendarID, eventID: seriesID)
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let lines = raw["recurrence"] as? [String],
              let rule = lines.first(where: { $0.uppercased().hasPrefix("RRULE:") })
        else { throw APIError.http(0, "Google returned a repeating event the app couldn’t read.") }
        let isAllDay = (raw["start"] as? [String: Any])?["date"] != nil
        return SeriesSource(
            raw: raw, rule: rule,
            extras: lines.filter { !$0.uppercased().hasPrefix("RRULE:") },
            isAllDay: isAllDay, before: before
        )
    }

    /// Ends the series just before `occurrence`, and removes any of its
    /// occurrences that were moved past that point.
    private func endSeries(_ seriesID: String, calendarID: String, before occurrence: CalendarEvent, source: SeriesSource, sendUpdates: String? = nil) async throws {
        let lastMoment = source.isAllDay
            ? (cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: occurrence.start)) ?? occurrence.start)
            : occurrence.start.addingTimeInterval(-1)
        let until = Recurrence.untilStamp(lastMoment, isAllDay: source.isAllDay, calendar: cal)
        let lines = [Recurrence.replacingEnd(of: source.rule, until: until)] + source.extras
        let body = (try? JSONSerialization.data(withJSONObject: ["recurrence": lines])) ?? Data("{}".utf8)
        _ = try await api.update(calendarID: calendarID, eventID: seriesID, body: body, palette: palette, sendUpdates: sendUpdates)
        if let leftovers = try? await api.instanceIDs(calendarID: calendarID, seriesID: seriesID, from: occurrence.start) {
            for id in leftovers {
                try? await api.delete(calendarID: calendarID, eventID: id, sendUpdates: sendUpdates)
            }
        }
    }

    /// Applies the edits to `occurrence` and every one after it: the series
    /// ends just before it, and a copy (guests, reminders and all) starts there
    /// with the changes. From the first occurrence, this is the whole series.
    func saveFollowing(_ draft: EventDraft, occurrence: CalendarEvent, originalDraft: EventDraft, sendUpdates: String? = nil) async throws -> CalendarEvent? {
        guard let seriesID = occurrence.seriesID else {
            return try await save(draft, original: occurrence, originalDraft: originalDraft, sendUpdates: sendUpdates)
        }
        let calendarID = occurrence.calendarID
        var source = try await loadSource(of: seriesID, calendarID: calendarID, before: occurrence)
        if source.before == 0 {
            return try await saveSeries(draft, occurrence: occurrence, originalDraft: originalDraft, sendUpdates: sendUpdates)
        }

        var newDraft = draft
        newDraft.recurrenceExtras = source.extras
        var ruleLine: String?
        if var recurrence = draft.recurrence {
            if recurrence == originalDraft.recurrence {
                // Same rule: what's left of a count carries over.
                if case .afterCount(let n) = recurrence.end { recurrence.end = .afterCount(max(1, n - source.before)) }
                newDraft.recurrence = recurrence
            } else {
                newDraft.recurrence = recurrence
                newDraft.alignStartToRecurrence()
            }
        } else {
            // A rule the editor can't show: keep it as it is, less the occurrences before.
            let count = Recurrence.fields(of: source.rule)?["COUNT"].flatMap { Int($0) }
            ruleLine = count.map { Recurrence.replacingEnd(of: source.rule, count: $0 - source.before) } ?? source.rule
        }

        let originalDescription = source.raw["description"]
        let originalAttendees = source.raw["attendees"] as? [[String: Any]] ?? []
        for key in ["id", "iCalUID", "etag", "htmlLink", "created", "updated", "sequence", "recurringEventId",
                    "originalStartTime", "creator", "organizer", "hangoutLink", "conferenceData", "kind", "status"] {
            source.raw[key] = nil
        }
        var newBody = newDraft.body(comparedTo: nil)
        // Keep the series' own extended properties, adding the floating mark.
        if let marks = (newBody.removeValue(forKey: "extendedProperties") as? [String: Any])?["private"] as? [String: String] {
            EventDraft.addPrivateProperties(marks, to: &source.raw)
        }
        for (key, value) in newBody {
            source.raw[key] = value
        }
        source.raw["location"] = newDraft.location
        source.raw["colorId"] = newDraft.colorID
        // Untouched notes keep Google's formatting.
        if draft.notes == originalDraft.notes {
            source.raw["description"] = originalDescription
        } else {
            source.raw["description"] = newDraft.notes
        }
        if let ruleLine { source.raw["recurrence"] = [ruleLine] + source.extras }
        // Keep the series' rooms, responses and the owner's own entry.
        let attendees = Self.merge(originalAttendees, guests: newDraft.guests)
        source.raw["attendees"] = attendees.isEmpty ? nil : attendees

        let body = try JSONSerialization.data(withJSONObject: source.raw)
        let created = try await api.insert(calendarID: newDraft.calendarID, body: body, palette: palette, sendUpdates: sendUpdates)
        try await endSeries(seriesID, calendarID: calendarID, before: occurrence, source: source, sendUpdates: sendUpdates)

        removeSeries(seriesID)
        await reloadVisible()
        return visibleEvents(weekStart: cal.weekStart(for: newDraft.start)).first {
            $0.seriesID == created.eventID && $0.calendarID == newDraft.calendarID && cal.isDate($0.start, inSameDayAs: newDraft.start)
        }
    }

    /// Deletes `occurrence` and every one after it.
    func deleteFollowing(_ occurrence: CalendarEvent, sendUpdates: String? = nil) async throws {
        guard let seriesID = occurrence.seriesID else { return try await delete(occurrence, sendUpdates: sendUpdates) }
        let source = try await loadSource(of: seriesID, calendarID: occurrence.calendarID, before: occurrence)
        if source.before == 0 { return try await deleteSeries(of: occurrence, sendUpdates: sendUpdates) }
        try await endSeries(seriesID, calendarID: occurrence.calendarID, before: occurrence, source: source, sendUpdates: sendUpdates)
        removeSeries(seriesID)
        await reloadVisible()
    }

    // MARK: - Invitations

    /// Answers an invitation: "accepted", "declined" or "tentative". With
    /// `wholeSeries`, the answer goes on the series rather than this occurrence.
    /// `notify` emails the organizer. Returns the event as Google now has it.
    func respond(to event: CalendarEvent, with response: String, wholeSeries: Bool, notify: Bool) async throws -> CalendarEvent? {
        let seriesID = wholeSeries ? event.seriesID : nil
        let targetID = seriesID ?? event.eventID
        let data = try await api.rawEvent(calendarID: event.calendarID, eventID: targetID)
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var attendees = raw["attendees"] as? [[String: Any]],
              let mine = attendees.firstIndex(where: { $0["self"] as? Bool == true })
        else { throw APIError.http(0, "You’re not on this event’s guest list.") }
        attendees[mine]["responseStatus"] = response
        let body = try JSONSerialization.data(withJSONObject: ["attendees": attendees])
        let saved = try await api.update(
            calendarID: event.calendarID, eventID: targetID, body: body,
            palette: palette, sendUpdates: notify ? "all" : "none"
        )
        guard let seriesID else {
            replace(oldID: event.id, with: saved)
            return saved
        }
        removeSeries(seriesID)
        await reloadVisible()
        return visibleEvents(weekStart: cal.weekStart(for: event.start)).first {
            $0.seriesID == seriesID && $0.calendarID == event.calendarID && cal.isDate($0.start, inSameDayAs: event.start)
        }
    }

    /// The event's full guest list as Google has it, with `guests` as the
    /// people on it: rooms, responses and the owner's own entry are kept.
    private func attendeesBody(calendarID: String, eventID: String, guests: [String]) async throws -> [[String: Any]] {
        let data = try await api.rawEvent(calendarID: calendarID, eventID: eventID)
        let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return Self.merge(raw?["attendees"] as? [[String: Any]] ?? [], guests: guests)
    }

    private static func merge(_ existing: [[String: Any]], guests: [String]) -> [[String: Any]] {
        let wanted = Set(guests.map { $0.lowercased() })
        var result = existing.filter { entry in
            if entry["resource"] as? Bool == true || entry["self"] as? Bool == true { return true }
            return (entry["email"] as? String).map { wanted.contains($0.lowercased()) } ?? false
        }
        let present = Set(result.compactMap { ($0["email"] as? String)?.lowercased() })
        for email in guests where !present.contains(email.lowercased()) {
            result.append(["email": email])
        }
        // Only the owner left: no guests.
        if result.allSatisfy({ $0["self"] as? Bool == true }) { return [] }
        return result
    }

    /// People seen on loaded events' guest lists, most frequent first, for suggesting guests.
    var knownPeople: [Attendee] {
        var counts: [String: Int] = [:]
        var people: [String: Attendee] = [:]
        for events in chunks.values {
            for event in events {
                for person in event.attendees where !person.isSelf {
                    let key = person.email.lowercased()
                    counts[key, default: 0] += 1
                    if people[key]?.name == nil { people[key] = person }
                }
            }
        }
        return people.values.sorted { (counts[$0.email.lowercased()] ?? 0) > (counts[$1.email.lowercased()] ?? 0) }
    }

    private func removeSeries(_ seriesID: String) {
        for key in chunks.keys {
            chunks[key]?.removeAll { $0.seriesID == seriesID }
        }
        rebuildIndex()
        saveCache()
    }

    /// Marks everything stale and refetches around the current scroll position.
    /// Other cached months are refetched when scrolled to.
    private func reloadVisible() async {
        freshChunks.removeAll()
        await loadAround(anchor)
    }

    /// Swaps an event in the local chunks without waiting for a refetch.
    private func replace(oldID: String?, with event: CalendarEvent?) {
        let now = Date()
        localEdits.removeAll { now.timeIntervalSince($0.at) > 600 }
        localEdits.append((at: now, oldID: oldID, event: event))
        if let oldID {
            for key in chunks.keys {
                chunks[key]?.removeAll { $0.id == oldID }
            }
        }
        if let event {
            let first = chunkKey(event.start)
            let last = chunkKey(event.lastMoment)
            for key in first...max(first, last) {
                // A chunk that wasn't loaded yet still gets fetched later, since it isn't fresh.
                chunks[key, default: []].append(event)
            }
        }
        rebuildIndex()
        saveCache()
    }

    // MARK: - Loading

    func start() async {
        lastRefresh = Date()
        await loadCalendars()
        await loadAround(anchor)
        if await refloat() { await refresh(force: true) }
    }

    /// Re-fetches calendars and the events around the current scroll position.
    /// Without `force`, skips if the last refresh was under two minutes ago.
    func refresh(force: Bool) async {
        guard force || Date().timeIntervalSince(lastRefresh) > 120 else { return }
        lastRefresh = Date()
        freshChunks.removeAll()
        if force { syncReport = ["Sync started \(Date().formatted(date: .omitted, time: .standard))"] }
        await loadCalendars()
        if force {
            syncReport.append("Signed-in access: \(api.auth.grantedScope ?? "unknown")")
            syncReport.append("Calendars: \(calendars.count)" + (errorMessage.map { ", error: \($0)" } ?? ""))
        }
        await loadAround(anchor)
    }

    /// The iPhone's time zone changed: days and all-day dates were worked
    /// out on the old zone's clock, so drop them and fetch again.
    func timeZoneChanged() async {
        zoneGeneration += 1
        chunks = [:]
        freshChunks = []
        localEdits = []
        rebuildIndex()
        saveCache()
        await refresh(force: true)
        if await refloat() { await refresh(force: true) }
    }

    /// Moves floating events in Google to this iPhone's zone, keeping their
    /// clock times, so Google matches what the app shows. The app reads them
    /// as local either way; this is for Google and other apps. Runs at launch
    /// and on a zone change. Returns whether anything changed.
    @discardableResult
    func refloat() async -> Bool {
        let zone = TimeZone.current
        guard UserDefaults.standard.string(forKey: Keys.refloatedZone) != zone.identifier || refloatPending else { return false }
        refloatPending = false
        let from = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: Date())) ?? Date()
        var changed = 0
        var failed = false
        for calendar in writableCalendars {
            do {
                changed += try await api.refloat(calendarID: calendar.id, to: zone, from: from)
            } catch {
                failed = true
            }
        }
        if !failed { UserDefaults.standard.set(zone.identifier, forKey: Keys.refloatedZone) }
        return changed > 0
    }

    func ensureLoaded(around date: Date) {
        anchor = date
        Task { await loadAround(date) }
    }

    func clear() {
        googleCalendars = []
        chunks = [:]
        freshChunks = []
        localEdits = []
        lastSynced = nil
        eventsByWeek = [:]
        palette = [:]
        calendarsLoaded = false
        errorMessage = nil
        hiddenCalendarIDs = []
        UserDefaults.standard.removeObject(forKey: Keys.hiddenInitialized)
        try? FileManager.default.removeItem(at: Self.cacheURL)
    }

    private func loadCalendars() async {
        do {
            async let list = api.calendars()
            async let colors = api.eventColors()
            let (newCalendars, newPalette) = try await (list, colors)
            googleCalendars = newCalendars
            palette = newPalette
            calendarsLoaded = true
            if !UserDefaults.standard.bool(forKey: Keys.hiddenInitialized) {
                // First run: match what's checked in Google Calendar.
                hiddenCalendarIDs = Set(newCalendars.filter { !$0.selectedInGoogle }.map(\.id))
                UserDefaults.standard.set(true, forKey: Keys.hiddenInitialized)
            }
            errorMessage = nil
            saveCache()
        } catch {
            handle(error)
        }
    }

    private func loadAround(_ date: Date) async {
        guard calendarsLoaded else { return }
        let keys = Set([-1, 0, 2, 4].compactMap { cal.date(byAdding: .month, value: $0, to: date) }.map(chunkKey))
            .filter { !freshChunks.contains($0) && !inFlight.contains($0) }
        guard !keys.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for key in keys {
                group.addTask { await self.load(chunk: key) }
            }
        }
    }

    private func load(chunk key: Int) async {
        guard !inFlight.contains(key), !freshChunks.contains(key) else { return }
        inFlight.insert(key)
        defer { inFlight.remove(key) }

        let (start, end) = chunkRange(key)
        let startedAt = Date()
        let generation = zoneGeneration
        let api = api
        let palette = palette
        let calendarIDs = calendars.map(\.id)
        guard !calendarIDs.isEmpty else {
            syncReport.append("No calendars to fetch events from; kept saved events.")
            return
        }

        var report = ["\(start.formatted(.dateTime.month(.abbreviated).year())) to \(end.formatted(.dateTime.month(.abbreviated).year())), \(calendarIDs.count) calendars:"]
        defer { syncReport += report }

        // One calendar at a time: there are only a few, and it keeps every
        // answer accounted for before anything cached is replaced.
        var events: [CalendarEvent] = []
        var failed: Set<String> = []
        var firstError: Error?
        for id in calendarIDs {
            let name = calendarsByID[id]?.name ?? id
            do {
                let batch = try await api.events(calendarID: id, from: start, to: end, palette: palette)
                events += batch
                report.append("  \(name): \(batch.count) events")
            } catch {
                failed.insert(id)
                firstError = firstError ?? error
                report.append("  \(name): failed, \(error.localizedDescription)")
            }
        }
        // The time zone changed mid-fetch: these days are on the old clock.
        guard generation == zoneGeneration else { return }
        if let firstError, failed.count == calendarIDs.count {
            handle(firstError)
            return
        }
        // Keep cached events for any calendar that failed this time.
        events += (chunks[key] ?? []).filter { failed.contains($0.calendarID) }
        // Re-apply anything saved in the app while this fetch was in flight.
        for edit in localEdits where edit.at >= startedAt {
            let ids = Set([edit.oldID, edit.event?.id].compactMap { $0 })
            events.removeAll { ids.contains($0.id) }
            if let event = edit.event, chunkKey(event.start) <= key, key <= chunkKey(event.lastMoment) {
                events.append(event)
            }
        }
        let kept = Set(events.map(\.id))
        for gone in (chunks[key] ?? []) where !kept.contains(gone.id) {
            let name = calendarsByID[gone.calendarID]?.name ?? gone.calendarID
            report.append("  Removed “\(gone.title)” on \(gone.start.formatted(date: .abbreviated, time: .shortened)) from \(name)")
        }
        chunks[key] = events
        if failed.isEmpty {
            freshChunks.insert(key)
            lastSynced = Date()
        }
        rebuildIndex()
        saveCache()
    }

    private func handle(_ error: Error) {
        if case AuthError.notSignedIn = error { return }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { return }
            errorMessage = "Couldn’t reach Google. Showing saved events."
            return
        }
        errorMessage = error.localizedDescription
    }

    // MARK: - Chunks and index

    private func chunkKey(_ date: Date) -> Int {
        let c = cal.dateComponents([.year, .month], from: date)
        return ((c.year ?? 2000) * 12 + (c.month ?? 1) - 1) / 3
    }

    private func chunkRange(_ key: Int) -> (Date, Date) {
        let firstMonth = key * 3
        let start = cal.date(from: DateComponents(year: firstMonth / 12, month: firstMonth % 12 + 1, day: 1))!
        return (start, cal.date(byAdding: .month, value: 3, to: start)!)
    }

    private func rebuildIndex() {
        var seen = Set<String>()
        var index: [Date: [CalendarEvent]] = [:]
        for key in chunks.keys.sorted() {
            for event in chunks[key] ?? [] where seen.insert(event.id).inserted {
                var week = cal.weekStart(for: event.start)
                let last = event.lastMoment
                while week <= last {
                    index[week, default: []].append(event)
                    guard let next = cal.date(byAdding: .day, value: 7, to: week) else { break }
                    week = next
                }
            }
        }
        eventsByWeek = index
    }

    // MARK: - Disk cache

    private struct Cache: Codable {
        var calendars: [GCalendar]
        var palette: [String: EventColor]
        var chunks: [Int: [CalendarEvent]]
        /// The zone the chunks were worked out in; they're dropped in another.
        var timeZone: String?
    }

    private static let cacheQueue = DispatchQueue(label: "EventStore.cache", qos: .utility)

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("google-calendar-cache.json")
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return }
        googleCalendars = cache.calendars
        palette = cache.palette
        if cache.timeZone == TimeZone.current.identifier { chunks = cache.chunks }
        // Cached calendars are good enough to start fetching events with.
        calendarsLoaded = !cache.calendars.isEmpty
        rebuildIndex()
    }

    private func saveCache() {
        guard let data = try? JSONEncoder().encode(Cache(calendars: googleCalendars, palette: palette, chunks: chunks, timeZone: TimeZone.current.identifier)) else { return }
        let url = Self.cacheURL
        // A serial queue, so an older snapshot can never land after a newer one.
        Self.cacheQueue.async {
            try? data.write(to: url, options: .atomic)
        }
    }
}
