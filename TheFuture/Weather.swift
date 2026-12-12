import SwiftUI
import CoreLocation
import WeatherKit

/// How much of each kind of weather a day has during daylight, each 0...1.
/// A mixed day has several above zero, and the scene draws a little of each.
struct DayWeather: Codable, Equatable {
    var sun: Double = 0
    var cloud: Double = 0
    var rain: Double = 0
    var snow: Double = 0
    var storm: Double = 0
    var fog: Double = 0
    /// Daylight wind, 0 (calm) to 1 (a gale). Leans the rain and snow and draws wind lines.
    var wind: Double = 0
    /// The day's forecast snowfall in cm and rain in mm, which build up at the bottom of the cell.
    var snowCm: Double = 0
    var rainMm: Double = 0

    static let none = DayWeather()

    init(sun: Double = 0, cloud: Double = 0, rain: Double = 0, snow: Double = 0, storm: Double = 0,
         fog: Double = 0, wind: Double = 0, snowCm: Double = 0, rainMm: Double = 0) {
        self.sun = sun; self.cloud = cloud; self.rain = rain; self.snow = snow; self.storm = storm
        self.fog = fog; self.wind = wind; self.snowCm = snowCm; self.rainMm = rainMm
    }

    // Older caches lack the newer fields; missing ones read as zero.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys) -> Double { (try? c.decodeIfPresent(Double.self, forKey: k)) ?? 0 }
        self.init(sun: v(.sun), cloud: v(.cloud), rain: v(.rain), snow: v(.snow), storm: v(.storm),
                  fog: v(.fog), wind: v(.wind), snowCm: v(.snowCm), rainMm: v(.rainMm))
    }

    func value(_ kind: WeatherKind) -> Double {
        switch kind {
        case .sun: sun
        case .cloud: cloud
        case .rain: rain
        case .snow: snow
        case .storm: storm
        case .fog: fog
        }
    }
}

/// The numbers behind a day's forecast, for the day pane: the day's high and low, the best
/// chance of rain or snow, and the strongest daylight wind. Amounts come from DayWeather.
struct DayDetails: Codable, Equatable {
    var highC: Double
    var lowC: Double
    /// 0...1, or nil when the service gave no probabilities.
    var chance: Double?
    var windKmh: Double
}

extension DayWeather {
    /// A word or two for the day and an SF Symbol to match, picked the way the scene is drawn.
    var condition: (name: String, symbol: String) {
        if storm >= 0.3 { return ("Thunderstorms", "cloud.bolt.rain.fill") }
        if snow >= 0.3 && rain >= 0.3 { return ("Rain and snow", "cloud.sleet.fill") }
        if snow >= 0.3 { return ("Snow", "cloud.snow.fill") }
        if rain >= 0.5 { return ("Rain", "cloud.rain.fill") }
        if rain > 0 || snow > 0 {
            if snow > rain { return ("Flurries", "cloud.snow.fill") }
            return sun >= 0.25 ? ("Showers", "cloud.sun.rain.fill") : ("Drizzle", "cloud.drizzle.fill")
        }
        if fog >= 0.4 { return ("Fog", "cloud.fog.fill") }
        if cloud >= 0.75 { return ("Cloudy", "cloud.fill") }
        if sun >= 0.6 && cloud < 0.35 { return (wind >= 0.5 ? "Sunny and windy" : "Sunny", wind >= 0.5 ? "wind" : "sun.max.fill") }
        if wind >= 0.5 { return ("Windy", "wind") }
        return ("Partly cloudy", "cloud.sun.fill")
    }
}

/// One hour of a day's forecast, for the day pane's hourly timeline.
struct HourForecast: Codable, Equatable {
    /// 0...23 in the forecast location's own day.
    var hour: Int
    var tempC: Double
    /// 0...1.
    var humidity: Double
    /// Liquid amount in mm (snow counted as its water).
    var precipMm: Double
    /// An SF Symbol for the hour's condition.
    var symbol: String
}

enum WeatherKind: CaseIterable {
    case sun, cloud, rain, snow, storm, fog
}

enum WeatherSettings {
    static let enabledKey = "showWeather"
}

/// Forecasts for where the phone is, turned into daylight-only weather per day. Apple
/// Weather (WeatherKit) gives the hourly forecast; if it can't (the build isn't signed for
/// WeatherKit, or Apple's service fails), Open-Meteo (free, no key) fills in. Refreshed at
/// most hourly while the app is open.
@MainActor
final class WeatherStore: NSObject, ObservableObject {
    /// Keyed by "yyyy-MM-dd" in the forecast location's own days.
    @Published private(set) var days: [String: DayWeather] = [:]
    /// Highs, lows, chances and wind for the same days, shown in the day pane.
    @Published private(set) var details: [String: DayDetails] = [:]
    /// Each day's hours, in order, for the day pane's timeline.
    @Published private(set) var hourly: [String: [HourForecast]] = [:]
    /// A short note for the settings menu when weather can't be shown.
    @Published private(set) var problem: String?
    /// Which service the shown forecast came from, for the settings menu.
    @Published private(set) var source: Source?
    /// Apple Weather's required attribution: its mark and a link to its data sources.
    @Published private(set) var attribution: (lightMark: URL, darkMark: URL, legal: URL)?

    enum Source: String, Codable {
        case apple, openMeteo
    }

    private let manager = CLLocationManager()
    private var lastFetch: Date?
    private var lastCoordinate: CLLocationCoordinate2D?
    private var waitingForLocation = false
    private static let cacheKey = "weatherCache"
    private static let staleAfter: TimeInterval = 60 * 60

    private struct Cache: Codable {
        let fetched: Date
        let latitude: Double
        let longitude: Double
        let days: [String: DayWeather]
        var details: [String: DayDetails]?
        var hourly: [String: [HourForecast]]?
        var source: Source?
        /// Bumped when DayWeather gains fields, so an older cache is refetched straight away.
        var version: Int?
        static let currentVersion = 4
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            days = cache.days
            details = cache.details ?? [:]
            hourly = cache.hourly ?? [:]
            source = cache.source
            // A cache from before Apple Weather was added is refetched straight away.
            lastFetch = cache.source == nil || cache.version != Cache.currentVersion ? nil : cache.fetched
            lastCoordinate = CLLocationCoordinate2D(latitude: cache.latitude, longitude: cache.longitude)
        }
    }

    /// A made-up forecast shown instead of the real one, for previewing the scenes.
    @Published private(set) var usingFake = false
    private var fakeDays: [String: DayWeather] = [:]
    private var fakeDetails: [String: DayDetails] = [:]
    private var fakeHourly: [String: [HourForecast]] = [:]

    func toggleFake() {
        if usingFake {
            usingFake = false
        } else {
            (fakeDays, fakeDetails) = Self.makeFake()
            fakeHourly = Self.fakeHours(fakeDays, fakeDetails)
            usingFake = true
        }
    }

    /// Eighteen days from today of plausible-looking random weather. Spells tend to last a
    /// few days, the way real weather does, with some days in between that mix two kinds.
    private static func makeFake() -> ([String: DayWeather], [String: DayDetails]) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        enum Kind: CaseIterable { case sunny, partly, cloudy, rain, storm, snow, fog }
        func r(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b) }
        var kind = Kind.allCases.randomElement()!
        var result: [String: DayWeather] = [:]
        var details: [String: DayDetails] = [:]
        var high = r(-2, 28)
        for i in 0..<18 {
            if i > 0, Double.random(in: 0...1) > 0.55 { kind = Kind.allCases.randomElement()! }
            let windy = Double.random(in: 0...1) < 0.35
            var d = DayWeather(wind: windy ? r(0.4, 1) : r(0, 0.25))
            switch kind {
            case .sunny: d.sun = r(0.85, 1); d.cloud = r(0, 0.15)
            case .partly: d.sun = r(0.4, 0.75); d.cloud = r(0.3, 0.6)
            case .cloudy: d.cloud = r(0.85, 1); d.sun = r(0, 0.15)
            case .rain: d.cloud = 1; d.rain = r(0.5, 1); d.rainMm = r(2, 30); d.sun = Bool.random() ? r(0, 0.3) : 0
            case .storm: d.cloud = 1; d.rain = 1; d.storm = r(0.6, 1); d.rainMm = r(10, 40)
            case .snow: d.cloud = r(0.8, 1); d.snow = r(0.5, 1); d.snowCm = r(2, 25)
            case .fog: d.fog = r(0.6, 1); d.cloud = r(0.4, 0.8)
            }
            // Temperatures wander a few degrees a day; snow keeps them near freezing.
            high = min(32, max(-8, high + r(-4, 4)))
            if kind == .snow { high = min(high, r(-3, 2)) }
            let chance: Double = switch kind {
            case .sunny: r(0, 0.1)
            case .partly, .fog: r(0, 0.25)
            case .cloudy: r(0.1, 0.35)
            case .rain, .storm, .snow: r(0.6, 1)
            }
            if let day = cal.date(byAdding: .day, value: i, to: today) {
                result[key(day, cal)] = d
                details[key(day, cal)] = DayDetails(highC: high, lowC: high - r(4, 11), chance: chance,
                                                    windKmh: 5 + d.wind * 50 + r(0, 6))
            }
        }
        return (result, details)
    }

    /// Hours for the made-up days: temperatures swing from the low before dawn to the high
    /// mid-afternoon, humidity runs opposite, and wet days spread their amount over the hours.
    private static func fakeHours(_ days: [String: DayWeather], _ details: [String: DayDetails]) -> [String: [HourForecast]] {
        var result: [String: [HourForecast]] = [:]
        for (key, w) in days {
            guard let d = details[key] else { continue }
            let total = w.rainMm + w.snowCm
            let wetHours = Set((0..<24).shuffled().prefix(total > 0 ? Int.random(in: 4...14) : 0))
            let wetCount = Double(max(wetHours.count, 1))
            result[key] = (0..<24).map { h in
                // Warmest at 3pm, coolest at 3am.
                let warm = (cos(Double(h - 15) / 24 * 2 * .pi) + 1) / 2
                let temp = d.lowC + (d.highC - d.lowC) * warm
                let wet = wetHours.contains(h)
                let night = h < 7 || h > 18
                var symbol = w.condition.symbol
                if night, symbol == "sun.max.fill" { symbol = "moon.stars.fill" }
                if night, symbol == "cloud.sun.fill" { symbol = "cloud.moon.fill" }
                if !wet, total > 0 { symbol = night ? "cloud.moon.fill" : "cloud.fill" }
                return HourForecast(hour: h, tempC: temp,
                                    humidity: min(1, max(0.25, 0.9 - warm * 0.35 + (wet ? 0.08 : 0) + Double.random(in: -0.04...0.04))),
                                    precipMm: wet ? total / wetCount * Double.random(in: 0.5...1.5) : 0,
                                    symbol: symbol)
            }
        }
        return result
    }

    /// The day's hours for the timeline, or nil when there are none for it.
    func hours(on day: Date, calendar cal: Calendar) -> [HourForecast]? {
        guard forecast(on: day, calendar: cal) != nil else { return nil }
        let list = (usingFake ? fakeHourly : hourly)[Self.key(day, cal)] ?? []
        return list.count >= 12 ? list : nil
    }

    /// One day's forecast for the day pane, or nil for past days and days with none.
    func forecast(on day: Date, calendar cal: Calendar) -> (weather: DayWeather, details: DayDetails?)? {
        guard isEnabled, day >= cal.startOfDay(for: Date()) else { return nil }
        let key = Self.key(day, cal)
        guard let w = (usingFake ? fakeDays : days)[key] else { return nil }
        return (w, (usingFake ? fakeDetails : details)[key])
    }

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: WeatherSettings.enabledKey) as? Bool ?? true
    }

    /// The week's seven days, Sunday-or-whatever first, nil where there's no forecast.
    /// Days before today get nothing, so an old cache never paints the past.
    func week(_ weekStart: Date, calendar cal: Calendar) -> [DayWeather?] {
        let days = usingFake ? fakeDays : self.days
        guard isEnabled, !days.isEmpty else { return [] }
        let today = cal.startOfDay(for: Date())
        var result: [DayWeather?] = []
        var any = false
        for i in 0..<7 {
            let day = cal.date(byAdding: .day, value: i, to: weekStart) ?? weekStart
            guard day >= today, let w = days[Self.key(day, cal)] else {
                result.append(nil)
                continue
            }
            any = true
            result.append(w)
        }
        return any ? result : []
    }

    static func key(_ day: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Fetches a new forecast if the last one is over an hour old.
    func refreshIfStale(force: Bool = false) {
        guard isEnabled else { return }
        if !force, let lastFetch, Date().timeIntervalSince(lastFetch) < Self.staleAfter { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingForLocation = true
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            waitingForLocation = true
            manager.requestLocation()
        default:
            problem = "Allow location for The Future in the iPhone’s Settings to see the weather."
        }
    }

    fileprivate func located(_ coordinate: CLLocationCoordinate2D) {
        guard waitingForLocation else { return }
        waitingForLocation = false
        lastCoordinate = coordinate
        Task { await fetch(coordinate) }
    }

    fileprivate func locationFailed() {
        guard waitingForLocation else { return }
        waitingForLocation = false
        // Fall back to the last place the phone was.
        if let lastCoordinate { Task { await fetch(lastCoordinate) } }
    }

    fileprivate func authorizationChanged(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            problem = nil
            if waitingForLocation { manager.requestLocation() }
        case .denied, .restricted:
            waitingForLocation = false
            problem = "Allow location for The Future in the iPhone’s Settings to see the weather."
        default:
            break
        }
    }

    private func fetch(_ coordinate: CLLocationCoordinate2D) async {
        // Two decimals is about a kilometer: plenty for a forecast.
        let lat = (coordinate.latitude * 100).rounded() / 100
        let lon = (coordinate.longitude * 100).rounded() / 100

        var summary: [String: DayWeather] = [:]
        var dayDetails: [String: DayDetails] = [:]
        var dayHours: [String: [HourForecast]] = [:]
        var from: Source = .apple
        do {
            let hours = try await appleHours(lat, lon)
            summary = Self.summarize(hours)
            dayDetails = Self.details(hours)
            dayHours = Self.hourly(hours)
            await loadAttribution()
        } catch {
            appleError = error.localizedDescription
        }
        if summary.isEmpty {
            from = .openMeteo
            do {
                let hours = try await openMeteoHours(lat, lon)
                summary = Self.summarize(hours)
                dayDetails = Self.details(hours)
                dayHours = Self.hourly(hours)
            } catch {
                problem = "Couldn’t get the weather. It’ll try again later."
                return
            }
        }
        guard !summary.isEmpty else { return }
        days = summary
        details = dayDetails
        hourly = dayHours
        source = from
        problem = nil
        lastFetch = Date()
        let cache = Cache(fetched: Date(), latitude: lat, longitude: lon, days: summary, details: dayDetails, hourly: dayHours, source: from, version: Cache.currentVersion)
        if let encoded = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(encoded, forKey: Self.cacheKey)
        }
    }

    /// Why Apple Weather last failed, if it did. Shown in settings when Open-Meteo is in use.
    @Published private(set) var appleError: String?

    /// The next ten days, hour by hour, from Apple Weather.
    private func appleHours(_ lat: Double, _ lon: Double) async throws -> [HourSample] {
        let location = CLLocation(latitude: lat, longitude: lon)
        let start = Calendar.current.startOfDay(for: Date())
        let end = Calendar.current.date(byAdding: .day, value: 10, to: start) ?? start
        let forecast = try await WeatherService.shared.weather(for: location, including: .hourly(startDate: start, endDate: end))
        appleError = nil
        let cal = Calendar.current
        return forecast.forecast.map { hour in
            let c = hour.condition
            let snowy: Bool
            switch hour.precipitation {
            case .snow, .sleet, .mixed: snowy = true
            case .rain, .hail: snowy = false
            default:
                snowy = [.snow, .heavySnow, .flurries, .sunFlurries, .blizzard, .blowingSnow, .sleet, .wintryMix, .frigid].contains(c)
                    || hour.temperature.converted(to: .celsius).value <= 0.5
            }
            let rainyCode: [WeatherCondition] = [
                .drizzle, .rain, .heavyRain, .sunShowers, .freezingDrizzle, .freezingRain, .hail,
                .snow, .heavySnow, .flurries, .sunFlurries, .blizzard, .blowingSnow, .sleet, .wintryMix,
                .isolatedThunderstorms, .scatteredThunderstorms, .thunderstorms, .strongStorms,
                .tropicalStorm, .hurricane,
            ]
            // Liquid amount; as snow, about 1 cm per mm of water.
            let mm = hour.precipitationAmount.converted(to: .millimeters).value
            return HourSample(
                day: Self.key(hour.date, cal),
                hour: cal.component(.hour, from: hour.date),
                humidity: hour.humidity,
                precipMm: mm,
                symbol: hour.symbolName,
                isDaylight: hour.isDaylight,
                chance: hour.precipitationChance,
                codeSaysWet: rainyCode.contains(c),
                cloudCover: hour.cloudCover,
                snowy: snowy,
                stormy: [.isolatedThunderstorms, .scatteredThunderstorms, .thunderstorms, .strongStorms, .tropicalStorm, .hurricane].contains(c),
                foggy: [.foggy, .haze, .smoky].contains(c),
                tempC: hour.temperature.converted(to: .celsius).value,
                windKmh: hour.wind.speed.converted(to: .kilometersPerHour).value,
                rainMm: snowy ? 0 : mm,
                snowCm: snowy ? mm : 0
            )
        }
    }

    /// Fetches Apple Weather's mark and legal link when a cached Apple forecast is shown
    /// before this launch has fetched a new one.
    func loadAttributionIfNeeded() async {
        guard source == .apple, !usingFake else { return }
        await loadAttribution()
    }

    private func loadAttribution() async {
        guard attribution == nil, let a = try? await WeatherService.shared.attribution else { return }
        attribution = (a.combinedMarkLightURL, a.combinedMarkDarkURL, a.legalPageURL)
    }

    /// Sixteen days, hour by hour, from Open-Meteo.
    private func openMeteoHours(_ lat: Double, _ lon: Double) async throws -> [HourSample] {
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        url.queryItems = [
            .init(name: "latitude", value: String(lat)),
            .init(name: "longitude", value: String(lon)),
            .init(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code,cloud_cover,snowfall,is_day,precipitation,wind_speed_10m,relative_humidity_2m"),
            .init(name: "forecast_days", value: "16"),
            .init(name: "timezone", value: "auto"),
        ]
        let (data, response) = try await URLSession.shared.data(from: url.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let h = try JSONDecoder().decode(OpenMeteoResponse.self, from: data).hourly
        return h.time.indices.compactMap { i -> HourSample? in
            let time = h.time[i]
            guard time.count >= 13 else { return nil }
            let hour = Int(time.dropFirst(11).prefix(2)) ?? 12
            let code = Self.value(h.weather_code, i) ?? 0
            let temp = Self.value(h.temperature_2m, i) ?? 10
            let snowfall = Self.value(h.snowfall, i) ?? 0
            let chance = Self.value(h.precipitation_probability, i).map { $0 / 100 }
            let isDay = Self.value(h.is_day, i).map { $0 == 1 } ?? (7...18).contains(hour)
            return HourSample(
                day: String(time.prefix(10)),
                hour: hour,
                humidity: (Self.value(h.relative_humidity_2m ?? [], i) ?? .nan) / 100,
                precipMm: Self.value(h.precipitation ?? [], i) ?? 0,
                symbol: Self.symbol(code: code, isDay: isDay),
                // Daylight per the forecast; if missing, 8am to 6pm.
                isDaylight: Self.value(h.is_day, i).map { $0 == 1 } ?? (8...18).contains(hour),
                chance: chance ?? -1,
                codeSaysWet: (51...99).contains(code),
                cloudCover: (Self.value(h.cloud_cover, i) ?? 0) / 100,
                snowy: (71...77).contains(code) || code == 85 || code == 86 || snowfall > 0 || temp <= 0.5,
                stormy: (95...99).contains(code),
                foggy: code == 45 || code == 48,
                tempC: temp,
                windKmh: Self.value(h.wind_speed_10m ?? [], i) ?? 0,
                // Snowfall comes in cm; the rest of the precipitation counts as rain.
                rainMm: max(0, (Self.value(h.precipitation ?? [], i) ?? 0) - snowfall * 0.7),
                snowCm: snowfall
            )
        }
    }

    // MARK: Turning hours into a day

    private struct OpenMeteoResponse: Decodable {
        let hourly: Hourly
    }

    struct Hourly: Decodable {
        let time: [String]
        let temperature_2m: [Double?]
        let precipitation_probability: [Double?]
        let weather_code: [Int?]
        let cloud_cover: [Double?]
        let snowfall: [Double?]
        let is_day: [Int?]
        let precipitation: [Double?]?
        let wind_speed_10m: [Double?]?
        let relative_humidity_2m: [Double?]?
    }

    /// An SF Symbol for an Open-Meteo (WMO) weather code.
    static func symbol(code: Int, isDay: Bool) -> String {
        switch code {
        case 0: isDay ? "sun.max" : "moon.stars"
        case 1, 2: isDay ? "cloud.sun" : "cloud.moon"
        case 3: "cloud"
        case 45, 48: "cloud.fog"
        case 51...57: "cloud.drizzle"
        case 65, 82: "cloud.heavyrain"
        case 61...67, 80, 81: isDay && code >= 80 ? "cloud.sun.rain" : "cloud.rain"
        case 71...77, 85, 86: "cloud.snow"
        case 95...99: "cloud.bolt.rain"
        default: isDay ? "cloud.sun" : "cloud.moon"
        }
    }

    /// One forecast hour, from either service.
    struct HourSample {
        let day: String
        var hour: Int = 12
        var humidity: Double = .nan
        var precipMm: Double = 0
        var symbol: String = "cloud"
        let isDaylight: Bool
        /// 0...1, or negative when the service gave none.
        let chance: Double
        let codeSaysWet: Bool
        let cloudCover: Double
        let snowy: Bool
        let stormy: Bool
        let foggy: Bool
        var tempC: Double = .nan
        var windKmh: Double = 0
        var rainMm: Double = 0
        var snowCm: Double = 0
    }

    /// Averages each day's daylight hours (overnight is ignored) into amounts of each kind.
    /// Rain or snow counts once it's likely: a 30% chance adds nothing and 70% or more counts fully.
    static func summarize(_ hours: [HourSample]) -> [String: DayWeather] {
        struct Sum { var hours = 0.0, sun = 0.0, cloud = 0.0, rain = 0.0, snow = 0.0, storm = 0.0, fog = 0.0, wind = 0.0, rainMm = 0.0, snowCm = 0.0 }
        var sums: [String: Sum] = [:]

        // What builds up counts the whole day, overnight included.
        for h in hours {
            var s = sums[h.day] ?? Sum()
            s.rainMm += h.rainMm
            s.snowCm += h.snowCm
            sums[h.day] = s
        }
        for h in hours where h.isDaylight {
            // No probability given: go by the conditions alone.
            let chance = h.chance >= 0 ? h.chance : (h.codeSaysWet ? 0.8 : 0)
            let likely = smooth((chance - 0.3) / 0.4)
            let cover = h.cloudCover

            var s = sums[h.day] ?? Sum()
            s.hours += 1
            s.cloud += clamp((cover - 0.2) / 0.7)
            s.sun += clamp((0.85 - cover) / 0.6) * (1 - likely * 0.8)
            if h.snowy { s.snow += likely } else { s.rain += likely }
            if h.stormy { s.storm += max(likely, 0.5) }
            if h.foggy { s.fog += 1 }
            // Calm below about 12 km/h, a full gale from about 45 km/h.
            s.wind += smooth((h.windKmh - 12) / 33)
            sums[h.day] = s
        }

        return sums.compactMapValues { s in
            guard s.hours > 0 else { return nil }
            let n = s.hours
            // Light amounts are dropped so a stray hour doesn't clutter a day.
            func amount(_ v: Double, floor: Double = 0.12) -> Double {
                let a = v / n
                return a < floor ? 0 : min(1, a)
            }
            return DayWeather(
                sun: amount(s.sun, floor: 0.2),
                cloud: amount(s.cloud, floor: 0.15),
                rain: amount(s.rain),
                snow: amount(s.snow),
                storm: amount(s.storm, floor: 0.1),
                fog: amount(s.fog, floor: 0.2),
                wind: amount(s.wind, floor: 0.1),
                // Under a millimeter of rain or a centimeter of snow doesn't show.
                snowCm: s.snowCm < 1 ? 0 : s.snowCm,
                rainMm: s.rainMm < 1 ? 0 : s.rainMm
            )
        }
    }

    /// Each day's hours in order, for the day pane's timeline.
    static func hourly(_ hours: [HourSample]) -> [String: [HourForecast]] {
        var result: [String: [HourForecast]] = [:]
        for h in hours where !h.tempC.isNaN {
            result[h.day, default: []].append(HourForecast(
                hour: h.hour, tempC: h.tempC,
                humidity: h.humidity.isNaN ? -1 : h.humidity,
                precipMm: h.precipMm, symbol: h.symbol))
        }
        return result.mapValues { $0.sorted { $0.hour < $1.hour } }
    }

    /// Each day's high and low over all its hours, its best chance of rain or snow, and its
    /// strongest daylight wind.
    static func details(_ hours: [HourSample]) -> [String: DayDetails] {
        var result: [String: DayDetails] = [:]
        for h in hours where !h.tempC.isNaN {
            var d = result[h.day] ?? DayDetails(highC: h.tempC, lowC: h.tempC, chance: nil, windKmh: 0)
            d.highC = max(d.highC, h.tempC)
            d.lowC = min(d.lowC, h.tempC)
            if h.chance >= 0 { d.chance = max(d.chance ?? 0, h.chance) }
            if h.isDaylight { d.windKmh = max(d.windKmh, h.windKmh) }
            result[h.day] = d
        }
        return result
    }

    private static func value<T>(_ array: [T?], _ i: Int) -> T? {
        i < array.count ? array[i] : nil
    }

    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }

    private static func smooth(_ x: Double) -> Double {
        let t = clamp(x)
        return t * t * (3 - 2 * t)
    }
}

extension WeatherStore: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated { authorizationChanged(status) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        MainActor.assumeIsolated { located(coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { locationFailed() }
    }
}
