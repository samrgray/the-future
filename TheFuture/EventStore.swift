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
    @Published var errorMessage: String?
    @Published var hiddenCalendarIDs: Set<String> {
        didSet { UserDefaults.standard.set(Array(hiddenCalendarIDs), forKey: Keys.hidden) }
    }

    private enum Keys {
        static let hidden = "hiddenCalendarIDs"
        static let hiddenInitialized = "hiddenCalendarIDsInitialized"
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

    init(api: GoogleCalendarAPI) {
        self.api = api
        hiddenCalendarIDs = Set(UserDefaults.standard.stringArray(forKey: Keys.hidden) ?? [])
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
    func save(_ draft: EventDraft, original: CalendarEvent?, originalDraft: EventDraft?) async throws -> CalendarEvent {
        guard let original, let originalDraft else {
            let created = try await api.insert(calendarID: draft.calendarID, body: draft.payload(comparedTo: nil), palette: palette)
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
        replace(oldID: original.id, with: saved)
        return saved
    }

    func delete(_ event: CalendarEvent) async throws {
        try await api.delete(calendarID: event.calendarID, eventID: event.eventID)
        replace(oldID: event.id, with: nil)
    }

    /// Swaps an event in the local chunks without waiting for a refetch.
    private func replace(oldID: String?, with event: CalendarEvent?) {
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
        await loadCalendars()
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
        let api = api
        let palette = palette
        let calendarIDs = calendars.map(\.id)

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
        for (id, result) in results {
            switch result {
            case .success(let batch): events += batch
            case .failure(let error):
                failed.insert(id)
                firstError = firstError ?? error
            }
        }

        if let firstError, failed.count == calendarIDs.count {
            handle(firstError)
            return
        }
        // Keep cached events for any calendar that failed this time.
        events += (chunks[key] ?? []).filter { failed.contains($0.calendarID) }
        chunks[key] = events
        if failed.isEmpty { freshChunks.insert(key) }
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
        let data = try? JSONEncoder().encode(Cache(calendars: calendars, palette: palette, chunks: chunks))
        let url = Self.cacheURL
        Task.detached(priority: .utility) {
            try? data?.write(to: url, options: .atomic)
        }
    }
}
