import SwiftUI

/// Holds calendars and events, fetches them from Google in three-month chunks
/// around wherever the month view is scrolled, and caches them on disk.
@MainActor
final class EventStore: ObservableObject {
    @Published private(set) var calendars: [GCalendar] = [] {
        didSet { calendarsByID = Dictionary(calendars.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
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

    private enum Keys {
        static let hidden = "hiddenCalendarIDs"
        static let hiddenInitialized = "hiddenCalendarIDsInitialized"
        static let lastSynced = "lastSynced"
    }

    private let api: GoogleCalendarAPI
    private let cal = Calendar.current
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
        hiddenCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.hidden) ?? [])
        lastSynced = UserDefaults.standard.object(forKey: Keys.lastSynced) as? Date
        loadCache()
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
    func save(_ draft: EventDraft, original: CalendarEvent?, originalDraft: EventDraft?) async throws -> CalendarEvent? {
        guard let original, let originalDraft else {
            let created = try await api.insert(calendarID: draft.calendarID, body: draft.payload(comparedTo: nil), palette: palette)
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
            saved = try await api.update(
                calendarID: original.calendarID,
                eventID: original.eventID,
                body: draft.payload(comparedTo: originalDraft),
                palette: palette
            )
        }
        if draft.calendarID != original.calendarID {
            saved = try await api.move(
                calendarID: original.calendarID,
                eventID: original.eventID,
                to: draft.calendarID,
                palette: palette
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

    func delete(_ event: CalendarEvent) async throws {
        try await api.delete(calendarID: event.calendarID, eventID: event.eventID)
        replace(oldID: event.id, with: nil)
    }

    // MARK: - Repeating series

    /// Applies the edits made to one occurrence to its whole series.
    /// Title, location and notes are copied if they changed. A change of time
    /// is applied as a shift: the series keeps its own start date, moved by
    /// the same number of days, and takes the new time of day and length.
    /// Returns the edited occurrence as reloaded from Google, if it can be found.
    func saveSeries(_ draft: EventDraft, occurrence: CalendarEvent, originalDraft: EventDraft) async throws -> CalendarEvent? {
        guard let seriesID = occurrence.seriesID else {
            return try await save(draft, original: occurrence, originalDraft: originalDraft)
        }
        let series = try await api.event(calendarID: occurrence.calendarID, eventID: seriesID, palette: palette)
        let seriesDraft = EventDraft(event: series)
        var updated = seriesDraft

        if draft.title != originalDraft.title { updated.title = draft.title }
        if draft.location != originalDraft.location { updated.location = draft.location }
        if draft.notes != originalDraft.notes { updated.notes = draft.notes }
        if draft.recurrence != originalDraft.recurrence, let recurrence = draft.recurrence {
            updated.recurrence = recurrence
        }

        if draft.isAllDay != originalDraft.isAllDay || draft.start != originalDraft.start || draft.end != originalDraft.end {
            let dayShift = cal.dayCount(from: originalDraft.start, to: draft.start)
            let seriesDay = cal.date(byAdding: .day, value: dayShift, to: cal.startOfDay(for: series.start)) ?? series.start
            updated.isAllDay = draft.isAllDay
            if draft.isAllDay {
                updated.start = seriesDay
                let days = cal.dayCount(from: draft.start, to: draft.end)
                updated.end = cal.date(byAdding: .day, value: days, to: seriesDay) ?? seriesDay
            } else {
                let time = cal.dateComponents([.hour, .minute], from: draft.start)
                updated.start = cal.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: seriesDay) ?? seriesDay
                updated.end = updated.start.addingTimeInterval(draft.end.timeIntervalSince(draft.start))
            }
        }

        if updated != seriesDraft {
            _ = try await api.update(
                calendarID: series.calendarID,
                eventID: seriesID,
                body: updated.payload(comparedTo: seriesDraft),
                palette: palette
            )
        }
        var calendarID = occurrence.calendarID
        if draft.calendarID != occurrence.calendarID {
            _ = try await api.move(calendarID: occurrence.calendarID, eventID: seriesID, to: draft.calendarID, palette: palette)
            calendarID = draft.calendarID
        }

        // Every occurrence may have changed, so reload rather than patch locally.
        removeSeries(seriesID)
        await reloadVisible()
        return visibleEvents(weekStart: cal.weekStart(for: draft.start)).first {
            $0.seriesID == seriesID && $0.calendarID == calendarID && cal.isDate($0.start, inSameDayAs: draft.start)
        }
    }

    func deleteSeries(of occurrence: CalendarEvent) async throws {
        guard let seriesID = occurrence.seriesID else { return try await delete(occurrence) }
        try await api.delete(calendarID: occurrence.calendarID, eventID: seriesID)
        removeSeries(seriesID)
        await reloadVisible()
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

    func ensureLoaded(around date: Date) {
        anchor = date
        Task { await loadAround(date) }
    }

    func clear() {
        calendars = []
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
            calendars = newCalendars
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
        let api = api
        let palette = palette
        let calendarIDs = calendars.map(\.id)
        guard !calendarIDs.isEmpty else {
            syncReport.append("No calendars to fetch events from; kept saved events.")
            return
        }

        let results = await withTaskGroup(of: (String, Result<[CalendarEvent], Error>).self) { group in
            for id in calendarIDs {
                group.addTask {
                    do {
                        return (id, .success(try await api.events(calendarID: id, from: start, to: end, palette: palette)))
                    } catch {
                        return (id, .failure(error))
                    }
                }
            }
            var all: [(String, Result<[CalendarEvent], Error>)] = []
            for await result in group { all.append(result) }
            return all
        }

        var events: [CalendarEvent] = []
        var failed: Set<String> = []
        var firstError: Error?
        var report = ["\(start.formatted(.dateTime.month(.abbreviated).year())) to \(end.formatted(.dateTime.month(.abbreviated).year())):"]
        for (id, result) in results {
            let name = calendarsByID[id]?.name ?? id
            switch result {
            case .success(let batch):
                events += batch
                report.append("  \(name): \(batch.count) events")
            case .failure(let error):
                failed.insert(id)
                firstError = firstError ?? error
                report.append("  \(name): failed, \(error.localizedDescription)")
            }
        }
        defer { syncReport += report }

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
    }

    private static let cacheQueue = DispatchQueue(label: "EventStore.cache", qos: .utility)

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("google-calendar-cache.json")
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let cache = try? JSONDecoder().decode(Cache.self, from: data) else { return }
        calendars = cache.calendars
        palette = cache.palette
        chunks = cache.chunks
        // Cached calendars are good enough to start fetching events with.
        calendarsLoaded = !cache.calendars.isEmpty
        rebuildIndex()
    }

    private func saveCache() {
        guard let data = try? JSONEncoder().encode(Cache(calendars: calendars, palette: palette, chunks: chunks)) else { return }
        let url = Self.cacheURL
        // A serial queue, so an older snapshot can never land after a newer one.
        Self.cacheQueue.async {
            try? data.write(to: url, options: .atomic)
        }
    }
}
