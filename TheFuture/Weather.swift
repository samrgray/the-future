import SwiftUI
import CoreLocation

/// How much of each kind of weather a day has during daylight, each 0...1.
/// A mixed day has several above zero, and the scene draws a little of each.
struct DayWeather: Codable, Equatable {
    var sun: Double = 0
    var cloud: Double = 0
    var rain: Double = 0
    var snow: Double = 0
    var storm: Double = 0
    var fog: Double = 0

    static let none = DayWeather()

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

enum WeatherKind: CaseIterable {
    case sun, cloud, rain, snow, storm, fog
}

enum WeatherSettings {
    static let enabledKey = "showWeather"
}

/// Daily forecasts for where the phone is, from Open-Meteo (free, no key), turned into
/// daylight-only weather per day. Refreshed at most hourly while the app is open.
@MainActor
final class WeatherStore: NSObject, ObservableObject {
    /// Keyed by "yyyy-MM-dd" in the forecast location's own days.
    @Published private(set) var days: [String: DayWeather] = [:]
    /// A short note for the settings menu when weather can't be shown.
    @Published private(set) var problem: String?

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
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            days = cache.days
            lastFetch = cache.fetched
            lastCoordinate = CLLocationCoordinate2D(latitude: cache.latitude, longitude: cache.longitude)
        }
    }

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: WeatherSettings.enabledKey) as? Bool ?? true
    }

    /// The week's seven days, Sunday-or-whatever first, nil where there's no forecast.
    /// Days before today get nothing, so an old cache never paints the past.
    func week(_ weekStart: Date, calendar cal: Calendar) -> [DayWeather?] {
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
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        url.queryItems = [
            .init(name: "latitude", value: String(lat)),
            .init(name: "longitude", value: String(lon)),
            .init(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code,cloud_cover,snowfall,is_day"),
            .init(name: "forecast_days", value: "16"),
            .init(name: "timezone", value: "auto"),
        ]
        do {
            let (data, response) = try await URLSession.shared.data(from: url.url!)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                problem = "The weather service didn’t answer. It’ll try again later."
                return
            }
            let forecast = try JSONDecoder().decode(Forecast.self, from: data)
            let summary = Self.summarize(forecast.hourly)
            guard !summary.isEmpty else { return }
            days = summary
            problem = nil
            lastFetch = Date()
            let cache = Cache(fetched: Date(), latitude: lat, longitude: lon, days: summary)
            if let encoded = try? JSONEncoder().encode(cache) {
                UserDefaults.standard.set(encoded, forKey: Self.cacheKey)
            }
        } catch {
            problem = "Couldn’t get the weather. It’ll try again later."
        }
    }

    // MARK: Turning hours into a day

    private struct Forecast: Decodable {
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
    }

    /// Averages each day's daylight hours (overnight is ignored) into amounts of each kind.
    /// Rain or snow counts once it's likely: a 30% chance adds nothing and 70% or more counts fully.
    static func summarize(_ h: Hourly) -> [String: DayWeather] {
        struct Sum { var hours = 0.0, sun = 0.0, cloud = 0.0, rain = 0.0, snow = 0.0, storm = 0.0, fog = 0.0 }
        var sums: [String: Sum] = [:]

        for i in h.time.indices {
            let time = h.time[i]
            guard time.count >= 13 else { continue }
            let dayKey = String(time.prefix(10))
            let hour = Int(time.dropFirst(11).prefix(2)) ?? 12
            // Daylight per the forecast; if missing, 8am to 6pm.
            let isDay = value(h.is_day, i).map { $0 == 1 } ?? (8...18).contains(hour)
            guard isDay else { continue }

            let code = value(h.weather_code, i) ?? 0
            let cover = (value(h.cloud_cover, i) ?? 0) / 100
            let temp = value(h.temperature_2m, i) ?? 10
            let snowfall = value(h.snowfall, i) ?? 0
            var chance = (value(h.precipitation_probability, i) ?? -1) / 100
            if chance < 0 {
                // No probability given: go by the weather code alone.
                chance = (51...99).contains(code) && code != 45 && code != 48 ? 0.8 : 0
            }
            let likely = smooth((chance - 0.3) / 0.4)
            let snowy = (71...77).contains(code) || code == 85 || code == 86 || snowfall > 0 || temp <= 0.5
            let stormy = (95...99).contains(code)

            var s = sums[dayKey] ?? Sum()
            s.hours += 1
            s.cloud += clamp((cover - 0.2) / 0.7)
            s.sun += clamp((0.85 - cover) / 0.6) * (1 - likely * 0.8)
            if snowy { s.snow += likely } else { s.rain += likely }
            if stormy { s.storm += max(likely, 0.5) }
            if code == 45 || code == 48 { s.fog += 1 }
            sums[dayKey] = s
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
                fog: amount(s.fog, floor: 0.2)
            )
        }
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
