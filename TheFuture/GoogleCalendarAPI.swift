import Foundation

enum APIError: LocalizedError {
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .http(0, let body): body
        case .http(let code, let body): "Google Calendar returned \(code): \(body.prefix(200))"
        }
    }
}

/// Client for the Google Calendar v3 REST API.
struct GoogleCalendarAPI: Sendable {
    let auth: GoogleAuth

    private static let base = "https://www.googleapis.com/calendar/v3"

    /// No HTTP cache. Each chunk is always the same URL, so URLSession.shared's cache
    /// could hand back an old copy of it, without the events added since.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    func calendars() async throws -> [GCalendar] {
        var result: [GCalendar] = []
        var listed = 0
        var pageToken: String?
        repeat {
            var query = [URLQueryItem(name: "maxResults", value: "250")]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: CalendarListPage = try await get("/users/me/calendarList", query: query)
            listed += page.items?.count ?? 0
            for item in page.items ?? [] where item.deleted != true && item.hidden != true {
                result.append(GCalendar(
                    id: item.id,
                    name: item.summaryOverride ?? item.summary ?? item.id,
                    backgroundHex: item.backgroundColor ?? "#4285f4",
                    foregroundHex: item.foregroundColor ?? "#ffffff",
                    isPrimary: item.primary ?? false,
                    selectedInGoogle: item.selected ?? false,
                    accessRole: item.accessRole
                ))
            }
            pageToken = page.nextPageToken
        } while pageToken != nil

        // An empty list would leave nothing to fetch events from, and wipe the month view.
        guard !result.isEmpty else {
            throw APIError.http(0, "Google returned no calendars (\(listed) listed, all hidden or deleted).")
        }
        return result.sorted {
            if $0.isPrimary != $1.isPrimary { return $0.isPrimary }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func eventColors() async throws -> [String: EventColor] {
        let response: ColorsResponse = try await get("/colors", query: [])
        return response.event ?? [:]
    }

    private static func encode(_ component: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~@")
        return component.addingPercentEncoding(withAllowedCharacters: allowed) ?? component
    }

    private static func eventsPath(_ calendarID: String) -> String {
        "/calendars/\(encode(calendarID))/events"
    }

    /// Events overlapping [from, to), with recurring events expanded into instances.
    func events(calendarID: String, from: Date, to: Date, palette: [String: EventColor]) async throws -> [CalendarEvent] {
        let iso = ISO8601DateFormatter()
        let path = Self.eventsPath(calendarID)

        var result: [CalendarEvent] = []
        var pageToken: String?
        repeat {
            var query = [
                URLQueryItem(name: "timeMin", value: iso.string(from: from)),
                URLQueryItem(name: "timeMax", value: iso.string(from: to)),
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "maxResults", value: "2500"),
            ]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: EventListPage = try await get(path, query: query)
            result += (page.items ?? []).compactMap { Self.makeEvent($0, calendarID: calendarID, palette: palette) }
            pageToken = page.nextPageToken
        } while pageToken != nil
        return result
    }

    // MARK: - Writing

    /// `body` is a JSON event resource (see EventDraft.payload).
    /// `sendUpdates` ("all", "externalOnly" or "none") says whether Google emails the guests.
    func insert(calendarID: String, body: Data, palette: [String: EventColor], sendUpdates: String? = nil) async throws -> CalendarEvent {
        let e: APIEvent = try await send("POST", Self.eventsPath(calendarID), query: Self.updatesQuery(sendUpdates), body: body)
        return try Self.require(Self.makeEvent(e, calendarID: calendarID, palette: palette))
    }

    func event(calendarID: String, eventID: String, palette: [String: EventColor]) async throws -> CalendarEvent {
        let path = Self.eventsPath(calendarID) + "/" + Self.encode(eventID)
        let e: APIEvent = try await get(path, query: [])
        return try Self.require(Self.makeEvent(e, calendarID: calendarID, palette: palette))
    }

    /// PATCH: only the fields in `body` change.
    func update(calendarID: String, eventID: String, body: Data, palette: [String: EventColor], sendUpdates: String? = nil) async throws -> CalendarEvent {
        let path = Self.eventsPath(calendarID) + "/" + Self.encode(eventID)
        let e: APIEvent = try await send("PATCH", path, query: Self.updatesQuery(sendUpdates), body: body)
        return try Self.require(Self.makeEvent(e, calendarID: calendarID, palette: palette))
    }

    func move(calendarID: String, eventID: String, to destination: String, palette: [String: EventColor], sendUpdates: String? = nil) async throws -> CalendarEvent {
        let path = Self.eventsPath(calendarID) + "/" + Self.encode(eventID) + "/move"
        let e: APIEvent = try await send("POST", path, query: [URLQueryItem(name: "destination", value: destination)] + Self.updatesQuery(sendUpdates))
        return try Self.require(Self.makeEvent(e, calendarID: destination, palette: palette))
    }

    func delete(calendarID: String, eventID: String, sendUpdates: String? = nil) async throws {
        let path = Self.eventsPath(calendarID) + "/" + Self.encode(eventID)
        do {
            _ = try await data("DELETE", path, query: Self.updatesQuery(sendUpdates), body: nil)
        } catch APIError.http(410, _) {
            // Already deleted.
        }
    }

    /// The event exactly as Google sends it, for copying a series with
    /// everything the app doesn't model (guests, reminders, color).
    func rawEvent(calendarID: String, eventID: String) async throws -> Data {
        let path = Self.eventsPath(calendarID) + "/" + Self.encode(eventID)
        return try await data("GET", path, query: [], body: nil)
    }

    /// IDs of a series' occurrences that start in [from, before), either bound optional.
    func instanceIDs(calendarID: String, seriesID: String, from: Date? = nil, before: Date? = nil) async throws -> [String] {
        let iso = ISO8601DateFormatter()
        let path = Self.eventsPath(calendarID) + "/" + Self.encode(seriesID) + "/instances"
        var ids: [String] = []
        var pageToken: String?
        repeat {
            var query = [URLQueryItem(name: "maxResults", value: "2500")]
            if let from { query.append(URLQueryItem(name: "timeMin", value: iso.string(from: from))) }
            if let before { query.append(URLQueryItem(name: "timeMax", value: iso.string(from: before))) }
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: EventListPage = try await get(path, query: query)
            for item in page.items ?? [] where item.status != "cancelled" {
                // timeMin compares against an event's end, so drop any that start earlier.
                if let from, let start = item.start.flatMap(Self.parse), start < from { continue }
                ids.append(item.id)
            }
            pageToken = page.nextPageToken
        } while pageToken != nil
        return ids
    }

    // MARK: - App-generated series

    /// The hidden calendar holding the app's own repeat rules, found by name.
    /// Created, and hidden from calendar lists, when `create` is set.
    func rulesCalendarID(named name: String, create: Bool) async throws -> String? {
        var pageToken: String?
        repeat {
            var query = [URLQueryItem(name: "maxResults", value: "250"), URLQueryItem(name: "showHidden", value: "true")]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: CalendarListPage = try await get("/users/me/calendarList", query: query)
            if let match = page.items?.first(where: { $0.summary == name && $0.deleted != true && $0.accessRole == "owner" }) {
                return match.id
            }
            pageToken = page.nextPageToken
        } while pageToken != nil
        guard create else { return nil }

        let body = try JSONSerialization.data(withJSONObject: [
            "summary": name,
            "description": "Repeat rules for The Future app. Deleting this calendar deletes the rules, not the events they made.",
            "timeZone": TimeZone.current.identifier,
        ])
        let created: CreatedCalendar = try await send("POST", "/calendars", body: body)
        let hide = try JSONSerialization.data(withJSONObject: ["hidden": true, "selected": false])
        _ = try? await data("PATCH", "/users/me/calendarList/" + Self.encode(created.id), query: [], body: hide)
        return created.id
    }

    /// Events carrying a private extended property, such as `futureRuleID=abc`.
    func taggedEvents(calendarID: String, property: String, from: Date? = nil) async throws -> [TaggedEvent] {
        let iso = ISO8601DateFormatter()
        let path = Self.eventsPath(calendarID)
        var result: [TaggedEvent] = []
        var pageToken: String?
        repeat {
            var query = [
                URLQueryItem(name: "privateExtendedProperty", value: property),
                URLQueryItem(name: "singleEvents", value: "true"),
                URLQueryItem(name: "maxResults", value: "2500"),
            ]
            if let from { query.append(URLQueryItem(name: "timeMin", value: iso.string(from: from))) }
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: EventListPage = try await get(path, query: query)
            for item in page.items ?? [] where item.status != "cancelled" {
                let floating = item.extendedProperties?.privateProperties?[EventDraft.floatingKey] == "1"
                guard let startValue = item.start,
                      let start = floating ? Self.parseFloating(startValue) : Self.parse(startValue) else { continue }
                result.append(TaggedEvent(
                    id: item.id,
                    start: start,
                    isAllDay: startValue.date != nil,
                    description: item.description,
                    properties: item.extendedProperties?.privateProperties ?? [:]
                ))
            }
            pageToken = page.nextPageToken
        } while pageToken != nil
        return result
    }

    /// Re-saves this calendar's floating events (see EventDraft.floatingKey)
    /// that end after `from` in `zone`, at the same clock times, so Google
    /// shows them where the iPhone now is. A series is re-saved once, as a
    /// whole. Guests aren't emailed. Returns how many changed.
    func refloat(calendarID: String, to zone: TimeZone, from: Date) async throws -> Int {
        let path = Self.eventsPath(calendarID)
        var changed = 0
        var pageToken: String?
        repeat {
            var query = [
                URLQueryItem(name: "privateExtendedProperty", value: "\(EventDraft.floatingKey)=1"),
                URLQueryItem(name: "singleEvents", value: "false"),
                URLQueryItem(name: "maxResults", value: "2500"),
                URLQueryItem(name: "timeMin", value: ISO8601DateFormatter().string(from: from)),
            ]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page: EventListPage = try await get(path, query: query)
            for item in page.items ?? [] where item.status != "cancelled" {
                guard let start = item.start?.dateTime, let end = item.end?.dateTime,
                      start.count >= 19, end.count >= 19,
                      item.start?.timeZone != zone.identifier || item.end?.timeZone != zone.identifier
                else { continue }
                // The clock time without its offset, placed in the new zone.
                let body = try JSONSerialization.data(withJSONObject: [
                    "start": ["dateTime": String(start.prefix(19)), "timeZone": zone.identifier],
                    "end": ["dateTime": String(end.prefix(19)), "timeZone": zone.identifier],
                ])
                do {
                    _ = try await data("PATCH", path + "/" + Self.encode(item.id),
                                       query: Self.updatesQuery("none"), body: body)
                    changed += 1
                } catch {
                    // An invitation the app can't change: leave it as it is.
                }
            }
            pageToken = page.nextPageToken
        } while pageToken != nil
        return changed
    }

    private static func updatesQuery(_ sendUpdates: String?) -> [URLQueryItem] {
        sendUpdates.map { [URLQueryItem(name: "sendUpdates", value: $0)] } ?? []
    }

    private static func require(_ event: CalendarEvent?) throws -> CalendarEvent {
        guard let event else { throw APIError.http(0, "Google returned an event the app couldn’t read.") }
        return event
    }

    // MARK: - Request

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem]) async throws -> T {
        try await send("GET", path, query: query)
    }

    private func send<T: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> T {
        let data = try await data(method, path, query: query, body: body)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func data(_ method: String, _ path: String, query: [URLQueryItem], body: Data?, retry: Bool = true) async throws -> Data {
        var comps = URLComponents(string: Self.base)!
        comps.percentEncodedPath += path
        comps.queryItems = query.isEmpty ? nil : query

        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let token = try await auth.accessToken()
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await Self.session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 && retry {
            await auth.invalidateAccessToken()
            return try await self.data(method, path, query: query, body: body, retry: false)
        }
        guard (200..<300).contains(status) else {
            throw APIError.http(status, Self.message(from: data))
        }
        return data
    }

    /// Google's error message, if the body has one.
    private static func message(from data: Data) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let error = json["error"] as? [String: Any],
           let message = error["message"] as? String {
            return message
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Mapping

    /// Made fresh, so all-day dates follow the iPhone's current time zone.
    private static var dayFormatter: DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }

    private static func parse(_ value: APIDate) -> Date? {
        if let day = value.date { return dayFormatter.date(from: day) }
        guard let stamp = value.dateTime else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: stamp) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: stamp)
    }

    /// A floating time: the clock time Google has, ignoring its offset, on
    /// this iPhone's clock.
    private static func parseFloating(_ value: APIDate) -> Date? {
        guard let stamp = value.dateTime, stamp.count >= 19 else { return parse(value) }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(stamp.prefix(19))) ?? parse(value)
    }

    private static func makeEvent(_ e: APIEvent, calendarID: String, palette: [String: EventColor]) -> CalendarEvent? {
        let floating = e.extendedProperties?.privateProperties?[EventDraft.floatingKey] == "1"
        let read: (APIDate) -> Date? = floating ? parseFloating : parse
        guard e.status != "cancelled",
              let startValue = e.start, let endValue = e.end,
              let start = read(startValue), let end = read(endValue)
        else { return nil }

        let attendees = (e.attendees ?? [])
            .filter { $0.resource != true }
            .compactMap { a -> Attendee? in
                guard let email = a.email else { return nil }
                return Attendee(
                    name: a.displayName,
                    email: email,
                    response: a.responseStatus ?? "needsAction",
                    isSelf: a.isSelf ?? false,
                    isOrganizer: a.organizer ?? false
                )
            }

        let video = e.hangoutLink ?? e.conferenceData?.entryPoints?
            .first(where: { $0.entryPointType == "video" })?.uri
        let color = e.colorId.flatMap { palette[$0] }

        return CalendarEvent(
            id: "\(calendarID)|\(e.id)",
            calendarID: calendarID,
            title: (e.summary?.isEmpty == false) ? e.summary! : "(No title)",
            start: start,
            end: max(end, start),
            isAllDay: startValue.date != nil,
            location: e.location,
            notes: e.description,
            htmlLink: e.htmlLink,
            videoLink: video,
            backgroundHex: color?.background,
            foregroundHex: color?.foreground,
            attendees: attendees,
            organizer: e.organizer?.displayName ?? e.organizer?.email,
            selfDeclined: attendees.contains { $0.isSelf && $0.response == "declined" },
            seriesID: e.recurringEventId,
            // Google marks the organizer with self: true when it’s the calendar this copy is on.
            canModify: e.organizer == nil || e.organizer?.isSelf == true || e.guestsCanModify == true,
            recurrence: e.recurrence,
            ruleID: e.extendedProperties?.privateProperties?[SmartRules.ruleKey],
            ruleSlot: e.extendedProperties?.privateProperties?[SmartRules.slotKey],
            startTimeZone: startValue.date == nil ? startValue.timeZone : nil,
            endTimeZone: endValue.date == nil ? endValue.timeZone : nil,
            floatingFlag: floating && startValue.date == nil ? true : nil,
            guestsCanInviteOthers: e.guestsCanInviteOthers ?? true,
            guestsCanSeeOtherGuests: e.guestsCanSeeOtherGuests ?? true,
            guestsCanModify: e.guestsCanModify ?? false,
            colorId: e.colorId
        )
    }
}

// MARK: - Wire format

private struct CalendarListPage: Decodable {
    let items: [CalendarListItem]?
    let nextPageToken: String?
}

private struct CalendarListItem: Decodable {
    let id: String
    let summary: String?
    let summaryOverride: String?
    let backgroundColor: String?
    let foregroundColor: String?
    let primary: Bool?
    let selected: Bool?
    let hidden: Bool?
    let deleted: Bool?
    let accessRole: String?
}

private struct CreatedCalendar: Decodable {
    let id: String
}

/// An event found by its app tag, with just what the rule engine needs.
struct TaggedEvent: Sendable {
    let id: String
    let start: Date
    let isAllDay: Bool
    let description: String?
    let properties: [String: String]
}

private struct ColorsResponse: Decodable {
    let event: [String: EventColor]?
}

private struct EventListPage: Decodable {
    let items: [APIEvent]?
    let nextPageToken: String?
}

private struct APIEvent: Decodable {
    let id: String
    let status: String?
    let summary: String?
    let description: String?
    let location: String?
    let htmlLink: String?
    let hangoutLink: String?
    let colorId: String?
    let start: APIDate?
    let end: APIDate?
    let attendees: [APIAttendee]?
    let organizer: APIPerson?
    let conferenceData: APIConference?
    let recurringEventId: String?
    let recurrence: [String]?
    let extendedProperties: APIExtendedProperties?
    let guestsCanModify: Bool?
    let guestsCanInviteOthers: Bool?
    let guestsCanSeeOtherGuests: Bool?
}

private struct APIExtendedProperties: Decodable {
    let privateProperties: [String: String]?

    enum CodingKeys: String, CodingKey {
        case privateProperties = "private"
    }
}

private struct APIDate: Decodable {
    let date: String?
    let dateTime: String?
    let timeZone: String?
}

private struct APIAttendee: Decodable {
    let email: String?
    let displayName: String?
    let responseStatus: String?
    let isSelf: Bool?
    let organizer: Bool?
    let resource: Bool?

    enum CodingKeys: String, CodingKey {
        case email, displayName, responseStatus, organizer, resource
        case isSelf = "self"
    }
}

private struct APIPerson: Decodable {
    let email: String?
    let displayName: String?
    let isSelf: Bool?

    enum CodingKeys: String, CodingKey {
        case email, displayName
        case isSelf = "self"
    }
}

private struct APIConference: Decodable {
    let entryPoints: [APIEntryPoint]?
}

private struct APIEntryPoint: Decodable {
    let entryPointType: String?
    let uri: String?
}

// MARK: - Backup and restore

/// Google's JSON as it is, for backups: nothing the app doesn't model is lost.
extension GoogleCalendarAPI {
    /// Every calendar in the list, hidden ones included, as Google sends them.
    func rawCalendarList() async throws -> [[String: Any]] {
        var items: [[String: Any]] = []
        var pageToken: String?
        repeat {
            var query = [URLQueryItem(name: "maxResults", value: "250"), URLQueryItem(name: "showHidden", value: "true")]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page = try Self.jsonObject(try await data("GET", "/users/me/calendarList", query: query, body: nil))
            items += (page["items"] as? [[String: Any]] ?? []).filter { $0["deleted"] as? Bool != true }
            pageToken = page["nextPageToken"] as? String
        } while pageToken != nil
        return items
    }

    /// A calendar's events with series kept whole (not expanded). With
    /// `showDeleted`, includes the cancelled occurrences that mark dates
    /// deleted from a series.
    func rawEvents(calendarID: String, showDeleted: Bool) async throws -> [[String: Any]] {
        var items: [[String: Any]] = []
        var pageToken: String?
        repeat {
            var query = [
                URLQueryItem(name: "singleEvents", value: "false"),
                URLQueryItem(name: "showDeleted", value: showDeleted ? "true" : "false"),
                URLQueryItem(name: "maxResults", value: "2500"),
            ]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            let page = try Self.jsonObject(try await data("GET", Self.eventsPath(calendarID), query: query, body: nil))
            items += page["items"] as? [[String: Any]] ?? []
            pageToken = page["nextPageToken"] as? String
        } while pageToken != nil
        return items
    }

    /// Adds a copy of an event, keeping its iCalUID. Guests aren't emailed.
    func importRaw(calendarID: String, event: [String: Any]) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: event)
        return try Self.jsonObject(try await data("POST", Self.eventsPath(calendarID) + "/import", query: [], body: body))
    }

    /// Adds an event as new, without emailing guests.
    func insertRaw(calendarID: String, event: [String: Any]) async throws -> [String: Any] {
        let body = try JSONSerialization.data(withJSONObject: event)
        return try Self.jsonObject(try await data("POST", Self.eventsPath(calendarID),
                                                  query: Self.updatesQuery("none"), body: body))
    }

    /// Changes fields of an event without emailing guests.
    func patchRaw(calendarID: String, eventID: String, fields: [String: Any]) async throws {
        let body = try JSONSerialization.data(withJSONObject: fields)
        _ = try await data("PATCH", Self.eventsPath(calendarID) + "/" + Self.encode(eventID),
                           query: Self.updatesQuery("none"), body: body)
    }

    /// The id of a series' occurrence that originally started at `originalStart`
    /// (Google's own date or dateTime string).
    func instanceID(calendarID: String, seriesID: String, originalStart: String) async throws -> String? {
        let path = Self.eventsPath(calendarID) + "/" + Self.encode(seriesID) + "/instances"
        let page = try Self.jsonObject(try await data("GET", path, query: [
            URLQueryItem(name: "originalStart", value: originalStart),
            URLQueryItem(name: "showDeleted", value: "true"),
        ], body: nil))
        return (page["items"] as? [[String: Any]])?.first?["id"] as? String
    }

    /// Makes a new calendar owned by the signed-in account.
    func createCalendar(summary: String, timeZone: String?, description: String?) async throws -> String {
        var fields: [String: Any] = ["summary": summary]
        if let timeZone { fields["timeZone"] = timeZone }
        if let description { fields["description"] = description }
        let body = try JSONSerialization.data(withJSONObject: fields)
        let created = try Self.jsonObject(try await data("POST", "/calendars", query: [], body: body))
        guard let id = created["id"] as? String else {
            throw APIError.http(0, "Google didn’t return the new calendar’s id.")
        }
        return id
    }

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.http(0, "Google sent a reply the app couldn’t read.")
        }
        return object
    }
}
