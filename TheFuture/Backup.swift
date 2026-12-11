import BackgroundTasks
import Foundation
import SwiftUI

/// Backs up every Google calendar, and the app's own settings, to a folder
/// Sam picks in the Files app (iCloud Drive, or any cloud drive Files lists).
/// Picking the folder needs no iCloud entitlement or API keys: the app keeps
/// a bookmark to it and writes there itself.
///
/// Each backup is a dated folder holding, per calendar, Google's own JSON
/// (complete, used by restore) and an .ics file (opens in any calendar app),
/// plus manifest.json with the calendar list and the app's settings.
/// Runs once a day when the app opens or refreshes in the background;
/// keeps the newest `keep` backups.
@MainActor
final class BackupManager: ObservableObject {
    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Keys.enabled) }
    }
    @Published private(set) var folderName: String?
    @Published private(set) var lastBackup: Date? {
        didSet { defaults.set(lastBackup, forKey: Keys.last) }
    }
    @Published private(set) var lastSummary: String? {
        didSet { defaults.set(lastSummary, forKey: Keys.summary) }
    }
    @Published private(set) var lastError: String? {
        didSet { defaults.set(lastError, forKey: Keys.error) }
    }
    @Published private(set) var isRunning = false

    var hasFolder: Bool { defaults.data(forKey: Keys.bookmark) != nil }

    nonisolated static let taskID = "com.samrgray.thefuture.backup"
    nonisolated static let folderPrefix = "The Future backup "
    nonisolated static let interval: TimeInterval = 24 * 3600
    nonisolated static let keep = 30

    private enum Keys {
        static let enabled = "backup.enabled"
        static let bookmark = "backup.folderBookmark"
        static let folderName = "backup.folderName"
        static let last = "backup.last"
        static let lastAttempt = "backup.lastAttempt"
        static let summary = "backup.summary"
        static let error = "backup.error"
    }

    private let api: GoogleCalendarAPI
    private let defaults = UserDefaults.standard

    init(api: GoogleCalendarAPI) {
        self.api = api
        let saved = UserDefaults.standard
        isEnabled = saved.bool(forKey: Keys.enabled)
        folderName = saved.string(forKey: Keys.folderName)
        lastBackup = saved.object(forKey: Keys.last) as? Date
        lastSummary = saved.string(forKey: Keys.summary)
        lastError = saved.string(forKey: Keys.error)
    }

    // MARK: - Folder

    /// Saves access to a folder picked in Files, turns backups on and runs one.
    func choose(folder url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(bookmark, forKey: Keys.bookmark)
            folderName = Self.displayName(of: url)
            defaults.set(folderName, forKey: Keys.folderName)
            lastError = nil
            isEnabled = true
        } catch {
            lastError = "Couldn’t keep access to that folder: \(error.localizedDescription)"
            return
        }
        await backUpNow()
    }

    /// "iCloud Drive › Backups" for an iCloud Drive folder, else the folder's name.
    private static func displayName(of url: URL) -> String {
        let path = url.standardizedFileURL.path
        if let range = path.range(of: "com~apple~CloudDocs") {
            let rest = path[range.upperBound...].split(separator: "/")
            return (["iCloud Drive"] + rest.map(String.init)).joined(separator: " › ")
        }
        return url.lastPathComponent
    }

    /// The picked folder, opened for access. Call `stopAccessingSecurityScopedResource` after.
    private func openFolder() throws -> URL {
        guard let bookmark = defaults.data(forKey: Keys.bookmark) else {
            throw BackupError.noFolder
        }
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            throw BackupError.folderGone
        }
        guard url.startAccessingSecurityScopedResource() else { throw BackupError.folderGone }
        if stale, let fresh = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            defaults.set(fresh, forKey: Keys.bookmark)
        }
        return url
    }

    // MARK: - Backing up

    /// Backs up if it's on and the last backup is a day old. A failed try
    /// waits an hour before the next.
    func backUpIfDue() async {
        guard isEnabled, hasFolder, !isRunning else { return }
        if let last = lastBackup, Date().timeIntervalSince(last) < Self.interval { return }
        if let attempt = defaults.object(forKey: Keys.lastAttempt) as? Date,
           Date().timeIntervalSince(attempt) < 3600 { return }
        await backUpNow()
    }

    func backUpNow() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        defaults.set(Date(), forKey: Keys.lastAttempt)
        do {
            let settings = try JSONSerialization.data(withJSONObject: Self.currentSettings())
            let folder = try openFolder()
            defer { folder.stopAccessingSecurityScopedResource() }
            let result = try await Self.writeBackup(api: api, settings: settings, root: folder)
            lastBackup = Date()
            lastSummary = result
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Asks iOS to wake the app in the background around when the next backup is due.
    func scheduleBackgroundBackup() {
        guard isEnabled, hasFolder else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = (lastBackup ?? Date()).addingTimeInterval(Self.interval)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// The app's own settings, without sign-in, sync bookkeeping or anything
    /// that isn't plain JSON (such as dates).
    private static func currentSettings() -> [String: Any] {
        guard let id = Bundle.main.bundleIdentifier,
              let domain = UserDefaults.standard.persistentDomain(forName: id) else { return [:] }
        return domain.filter { key, value in
            !Self.unsavedPrefixes.contains(where: { key.hasPrefix($0) })
                && !Self.unsavedKeys.contains(key)
                && JSONSerialization.isValidJSONObject([key: value])
        }
    }

    private static let unsavedPrefixes = ["backup.", "google.", "com.apple", "Apple", "NS", "WebKit"]
    private static let unsavedKeys: Set<String> = ["lastSynced", "refloatedZone", "hiddenCalendarIDsInitialized", "weatherCache"]

    /// Fetches every calendar and writes a dated backup folder into `root`.
    /// Returns a one-line summary.
    nonisolated private static func writeBackup(api: GoogleCalendarAPI, settings: Data, root: URL) async throws -> String {
        let created = Date()
        let calendars = try await api.rawCalendarList()

        let stage = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let name = folderPrefix + folderStamp(created)
        let local = stage.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stage) }

        var entries: [[String: Any]] = []
        var eventCount = 0
        var failures = 0
        var usedFiles: Set<String> = []
        for (index, calendar) in calendars.enumerated() {
            guard let id = calendar["id"] as? String else { continue }
            let title = (calendar["summaryOverride"] as? String) ?? (calendar["summary"] as? String) ?? id
            var file = String(format: "%02d ", index + 1) + safeFileName(title)
            while usedFiles.contains(file) { file += "-" }
            usedFiles.insert(file)

            var entry: [String: Any] = ["id": id, "file": file]
            for key in ["summary", "summaryOverride", "description", "timeZone", "backgroundColor",
                        "foregroundColor", "accessRole", "primary", "hidden", "selected"] {
                if let value = calendar[key] { entry[key] = value }
            }
            do {
                let items = try await api.rawEvents(calendarID: id, showDeleted: true)
                    .filter { BackupEvents.isKept($0) }
                let json = try JSONSerialization.data(withJSONObject: ["calendar": entry, "items": items],
                                                      options: [.prettyPrinted, .sortedKeys])
                try json.write(to: local.appendingPathComponent(file + ".json"))
                let ics = BackupICS.calendar(named: title, items: items)
                try Data(ics.utf8).write(to: local.appendingPathComponent(file + ".ics"))
                let count = BackupEvents(items).primary.count
                entry["events"] = count
                eventCount += count
            } catch {
                entry["error"] = error.localizedDescription
                failures += 1
            }
            entries.append(entry)
        }
        guard failures < entries.count else {
            throw BackupError.nothingFetched(entries.first?["error"] as? String ?? "no calendars")
        }

        let manifest: [String: Any] = [
            "app": "The Future",
            "format": 1,
            "created": ISO8601DateFormatter().string(from: created),
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            "settings": (try? JSONSerialization.jsonObject(with: settings)) ?? [:],
            "calendars": entries,
        ]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            .write(to: local.appendingPathComponent("manifest.json"))

        try BackupFiles.copy(local, to: root.appendingPathComponent(name, isDirectory: true))
        BackupFiles.prune(root, prefix: folderPrefix, keep: keep)

        var summary = "\(eventCount) events in \(entries.count - failures) calendars"
        if failures > 0 { summary += "; \(failures) couldn’t be read" }
        return summary
    }

    nonisolated private static func folderStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: date)
    }

    nonisolated private static func safeFileName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.newlines).union(.controlCharacters)
        let cleaned = name.unicodeScalars.map { bad.contains($0) ? "-" : String($0) }.joined()
            .trimmingCharacters(in: .whitespaces)
        let short = String(cleaned.prefix(60))
        return short.isEmpty || short.hasPrefix(".") ? "Calendar" + short : short
    }

    // MARK: - Restoring

    /// Backups in the picked folder, newest first.
    func backups() throws -> [BackupItem] {
        let folder = try openFolder()
        defer { folder.stopAccessingSecurityScopedResource() }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return names.filter { $0.hasPrefix(Self.folderPrefix) }
            .sorted(by: >)
            .map { BackupItem(name: $0, date: f.date(from: String($0.dropFirst(Self.folderPrefix.count)))) }
    }

    /// Puts back what Sam picked from one backup: events that are in it but
    /// not in Google now, and the app's settings. Never changes or removes
    /// events that are there now. Returns what happened, for showing.
    func restore(_ backup: BackupItem, events: Bool, settings: Bool, store: EventStore) async -> String {
        isRunning = true
        defer { isRunning = false }
        do {
            let folder = try openFolder()
            defer { folder.stopAccessingSecurityScopedResource() }
            let dir = folder.appendingPathComponent(backup.name, isDirectory: true)
            let manifestData = try BackupFiles.read(dir.appendingPathComponent("manifest.json"))
            var lines: [String] = []
            if settings {
                let manifest = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
                let saved = manifest?["settings"] as? [String: Any] ?? [:]
                for (key, value) in saved { defaults.set(value, forKey: key) }
                store.reloadPreferences()
                lines.append("Settings restored.")
            }
            if events {
                let result = try await Self.restoreEvents(api: api, dir: dir, manifest: manifestData)
                lines.append(result)
                await store.refresh(force: true)
            }
            return lines.joined(separator: " ")
        } catch {
            return "Restore failed: \(error.localizedDescription)"
        }
    }

    nonisolated private static func restoreEvents(api: GoogleCalendarAPI, dir: URL, manifest data: Data) async throws -> String {
        guard let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let calendars = manifest["calendars"] as? [[String: Any]] else {
            throw BackupError.unreadable
        }
        let current = try await api.rawCalendarList()
        let currentRoles = Dictionary(current.compactMap { c in (c["id"] as? String).map { ($0, c["accessRole"] as? String) } },
                                      uniquingKeysWith: { a, _ in a })

        var restored = 0
        var failed = 0
        var created: [String] = []
        var notes: [String] = []
        for entry in calendars {
            guard let id = entry["id"] as? String, let file = entry["file"] as? String,
                  entry["error"] == nil else { continue }
            let name = (entry["summaryOverride"] as? String) ?? (entry["summary"] as? String) ?? id

            let target: String
            if let role = currentRoles[id] {
                // Calendars Sam can only read have nothing to put back.
                guard role == "owner" || role == "writer" else { continue }
                target = id
            } else if entry["accessRole"] as? String == "owner" {
                if entry["summary"] as? String == SmartRules.calendarName {
                    // The app may have made a new rules calendar since; reuse it.
                    guard let rules = try await api.rulesCalendarID(named: SmartRules.calendarName, create: true) else { continue }
                    target = rules
                    if currentRoles.keys.contains(rules) == false { created.append(name) }
                } else {
                    target = try await api.createCalendar(summary: entry["summary"] as? String ?? name,
                                                          timeZone: entry["timeZone"] as? String,
                                                          description: entry["description"] as? String)
                    created.append(name)
                }
            } else {
                notes.append("\(name) is no longer in your Google account and isn’t yours to recreate.")
                continue
            }

            let backupData = try BackupFiles.read(dir.appendingPathComponent(file + ".json"))
            guard let backup = try JSONSerialization.jsonObject(with: backupData) as? [String: Any] else { continue }
            let plan = BackupEvents(backup["items"] as? [[String: Any]] ?? [])
            let existing = Set(try await api.rawEvents(calendarID: target, showDeleted: false)
                .compactMap { $0["id"] as? String })

            // Whole events and series first, so changed occurrences have a series to land on.
            var newSeriesIDs: [String: String] = [:]
            for event in plan.primary {
                guard let oldID = event["id"] as? String, !existing.contains(oldID) else { continue }
                if let type = event["eventType"] as? String, type == "birthday" || type == "fromGmail" { continue }
                if let newID = await put(event, into: target, api: api) {
                    newSeriesIDs[oldID] = newID
                    restored += 1
                } else {
                    failed += 1
                }
            }
            // Occurrences that were changed within a series that had to be put back.
            for change in plan.changes {
                guard let oldSeries = change["recurringEventId"] as? String,
                      let series = newSeriesIDs[oldSeries],
                      let original = BackupEvents.googleTime(change["originalStartTime"] as? [String: Any]) else { continue }
                do {
                    guard let instance = try await api.instanceID(calendarID: target, seriesID: series, originalStart: original) else {
                        failed += 1
                        continue
                    }
                    try await api.patchRaw(calendarID: target, eventID: instance, fields: BackupEvents.changeFields(change))
                } catch {
                    failed += 1
                }
            }
        }

        var text = restored == 0 && failed == 0
            ? "Every event in that backup is already in Google."
            : "Put back \(restored) event\(restored == 1 ? "" : "s")."
        if !created.isEmpty { text += " Recreated \(created.joined(separator: ", "))." }
        if failed > 0 { text += " \(failed) couldn’t be put back." }
        if !notes.isEmpty { text += " " + notes.joined(separator: " ") }
        return text
    }

    /// Adds an event to Google: as an import first, which keeps its iCalUID,
    /// then as a new event if Google won't take the import. Returns its new id.
    nonisolated private static func put(_ event: [String: Any], into calendarID: String, api: GoogleCalendarAPI) async -> String? {
        let body = BackupEvents.restorable(event)
        if let made = try? await api.importRaw(calendarID: calendarID, event: body), let id = made["id"] as? String {
            return id
        }
        var fresh = body
        fresh.removeValue(forKey: "iCalUID")
        fresh.removeValue(forKey: "organizer")
        if let made = try? await api.insertRaw(calendarID: calendarID, event: fresh), let id = made["id"] as? String {
            return id
        }
        return nil
    }
}

struct BackupItem: Identifiable, Hashable {
    let name: String
    let date: Date?
    var id: String { name }
}

enum BackupError: LocalizedError {
    case noFolder, folderGone, unreadable
    case nothingFetched(String)

    var errorDescription: String? {
        switch self {
        case .noFolder: "Choose a backup folder first."
        case .folderGone: "The backup folder can’t be opened. It may have been moved or deleted; choose it again."
        case .unreadable: "That backup can’t be read."
        case .nothingFetched(let reason): "Couldn’t read any calendars from Google: \(reason)"
        }
    }
}

// MARK: - Event grouping

/// A calendar's events from Google, sorted into whole events and series
/// (with dates deleted from a series added as EXDATEs) and changed occurrences.
struct BackupEvents {
    /// Single events and series.
    private(set) var primary: [[String: Any]] = []
    /// Occurrences of a series that were moved or edited.
    private(set) var changes: [[String: Any]] = []

    init(_ items: [[String: Any]]) {
        var deletedDates: [String: [[String: Any]]] = [:]
        var masters: [[String: Any]] = []
        for item in items {
            let cancelled = item["status"] as? String == "cancelled"
            if let series = item["recurringEventId"] as? String {
                if cancelled {
                    if let original = item["originalStartTime"] as? [String: Any] {
                        deletedDates[series, default: []].append(original)
                    }
                } else {
                    changes.append(item)
                }
            } else if !cancelled {
                masters.append(item)
            }
        }
        primary = masters.map { master -> [String: Any] in
            guard let id = master["id"] as? String, let dates = deletedDates[id],
                  var rules = master["recurrence"] as? [String] else { return master }
            let zone = (master["start"] as? [String: Any])?["timeZone"] as? String
            rules += dates.compactMap { BackupICS.exdate($0, zone: zone) }
            var copy = master
            copy["recurrence"] = rules
            return copy
        }
    }

    /// What a backup keeps from Google's list: everything but whole events
    /// that were deleted. Deleted dates within a series are kept.
    static func isKept(_ item: [String: Any]) -> Bool {
        item["status"] as? String != "cancelled" || item["recurringEventId"] != nil
    }

    /// An event as Google will take it back: without fields Google sets itself.
    static func restorable(_ event: [String: Any]) -> [String: Any] {
        var body = event
        for key in ["id", "etag", "kind", "htmlLink", "created", "updated", "creator", "hangoutLink",
                    "conferenceData", "attachments", "gadget", "privateCopy", "locked", "recurringEventId",
                    "originalStartTime", "status"] {
            body.removeValue(forKey: key)
        }
        return body
    }

    /// The parts of a changed occurrence to lay over the restored series' one.
    static func changeFields(_ change: [String: Any]) -> [String: Any] {
        var fields: [String: Any] = [:]
        for key in ["summary", "description", "location", "start", "end", "colorId", "transparency",
                    "visibility", "attendees", "reminders", "extendedProperties"] {
            if let value = change[key] { fields[key] = value }
        }
        return fields
    }

    /// Google's own form of a start, for its originalStart parameter.
    static func googleTime(_ value: [String: Any]?) -> String? {
        (value?["dateTime"] as? String) ?? (value?["date"] as? String)
    }
}

// MARK: - iCalendar

/// Writes Google's events as an .ics file that Calendar, Google Calendar
/// and other apps can import.
enum BackupICS {
    static func calendar(named name: String, items: [[String: Any]]) -> String {
        let grouped = BackupEvents(items)
        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//The Future//Backup//EN",
            "CALSCALE:GREGORIAN",
            "X-WR-CALNAME:" + escape(name),
        ]
        var zoneOfSeries: [String: String] = [:]
        for event in grouped.primary {
            if let id = event["id"] as? String, let zone = (event["start"] as? [String: Any])?["timeZone"] as? String {
                zoneOfSeries[id] = zone
            }
            lines += vevent(event, recurrenceZone: nil)
        }
        for change in grouped.changes {
            let zone = (change["recurringEventId"] as? String).flatMap { zoneOfSeries[$0] }
            lines += vevent(change, recurrenceZone: zone)
        }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    private static func vevent(_ e: [String: Any], recurrenceZone: String?) -> [String] {
        guard let start = time(e["start"] as? [String: Any]) else { return [] }
        var lines = ["BEGIN:VEVENT"]
        lines.append("UID:" + ((e["iCalUID"] as? String) ?? (e["id"] as? String ?? UUID().uuidString)))
        let stamp = (e["updated"] as? String).flatMap(parse) ?? Date()
        lines.append("DTSTAMP:" + utc(stamp))
        lines.append("DTSTART" + start)
        if let end = time(e["end"] as? [String: Any]) { lines.append("DTEND" + end) }
        if e["recurringEventId"] != nil,
           let original = e["originalStartTime"] as? [String: Any],
           let recurrence = time(original, zoneOverride: recurrenceZone) {
            lines.append("RECURRENCE-ID" + recurrence)
        }
        for rule in e["recurrence"] as? [String] ?? [] { lines.append(rule) }
        if let summary = e["summary"] as? String { lines.append("SUMMARY:" + escape(summary)) }
        if let location = e["location"] as? String { lines.append("LOCATION:" + escape(location)) }
        if let notes = e["description"] as? String { lines.append("DESCRIPTION:" + escape(notes)) }
        if e["status"] as? String == "tentative" { lines.append("STATUS:TENTATIVE") }
        if e["transparency"] as? String == "transparent" { lines.append("TRANSP:TRANSPARENT") }
        if let organizer = e["organizer"] as? [String: Any], let email = organizer["email"] as? String {
            lines.append("ORGANIZER" + cn(organizer["displayName"] as? String) + ":mailto:" + email)
        }
        for guest in e["attendees"] as? [[String: Any]] ?? [] {
            guard let email = guest["email"] as? String else { continue }
            let status = (guest["responseStatus"] as? String).map(partstat) ?? "NEEDS-ACTION"
            lines.append("ATTENDEE" + cn(guest["displayName"] as? String) + ";PARTSTAT=\(status):mailto:" + email)
        }
        if let link = e["htmlLink"] as? String { lines.append("URL:" + link) }
        lines.append("END:VEVENT")
        return lines
    }

    /// A date-only EXDATE, or one in the series' zone, or in UTC.
    static func exdate(_ original: [String: Any], zone: String?) -> String? {
        time(original, zoneOverride: zone).map { "EXDATE" + $0 }
    }

    /// The part of a DTSTART-style line after its name: ";VALUE=DATE:20261210",
    /// ";TZID=Europe/London:20261210T090000" or ":20261210T090000Z".
    private static func time(_ value: [String: Any]?, zoneOverride: String? = nil) -> String? {
        guard let value else { return nil }
        if let day = value["date"] as? String {
            return ";VALUE=DATE:" + day.replacingOccurrences(of: "-", with: "")
        }
        guard let stamp = value["dateTime"] as? String, let date = parse(stamp) else { return nil }
        if let id = zoneOverride ?? (value["timeZone"] as? String), let zone = TimeZone(identifier: id) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = Calendar(identifier: .gregorian)
            f.timeZone = zone
            f.dateFormat = "yyyyMMdd'T'HHmmss"
            return ";TZID=\(id):" + f.string(from: date)
        }
        return ":" + utc(date)
    }

    private static func parse(_ stamp: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: stamp) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: stamp)
    }

    private static func utc(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: date)
    }

    private static func cn(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return "" }
        return ";CN=\"" + name.replacingOccurrences(of: "\"", with: "'") + "\""
    }

    private static func partstat(_ response: String) -> String {
        switch response {
        case "accepted": "ACCEPTED"
        case "declined": "DECLINED"
        case "tentative": "TENTATIVE"
        default: "NEEDS-ACTION"
        }
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// Splits lines longer than 75 bytes, as iCalendar requires.
    private static func fold(_ line: String) -> String {
        var out = ""
        var count = 0
        for ch in line {
            let size = String(ch).utf8.count
            if count + size > 75 {
                out += "\r\n "
                count = 1
            }
            out.append(ch)
            count += size
        }
        return out
    }
}

// MARK: - Files

/// Reads and writes through NSFileCoordinator, which iCloud Drive and other
/// cloud folders need so a file is downloaded before reading and uploaded after writing.
enum BackupFiles {
    static func copy(_ source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &coordinationError) { url in
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                try FileManager.default.copyItem(at: source, to: url)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError { throw error }
    }

    static func read(_ url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, Error> = .failure(BackupError.unreadable)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { url in
            result = Result { try Data(contentsOf: url) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    /// Deletes all but the newest `keep` backup folders.
    static func prune(_ root: URL, prefix: String, keep: Int) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        let backups = names.filter { $0.hasPrefix(prefix) }.sorted()
        for name in backups.dropLast(keep) {
            let url = root.appendingPathComponent(name, isDirectory: true)
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &error) { url in
                _ = try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
