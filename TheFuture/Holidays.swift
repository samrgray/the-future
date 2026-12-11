import SwiftUI

/// Holidays that get animated art behind their day cells (HolidayArt.swift).
enum Holiday: Equatable {
    case newYearsDay, mlkDay, lunarNewYear, valentines, presidentsDay, stPatricks, easter,
         mothersDay, fathersDay, memorialDay, juneteenth, independenceDay, laborDay, halloween,
         thanksgiving, christmasEve, christmas, newYearsEve
    /// A day of Hanukkah, by the night whose candles are lit that evening (1 to 8).
    case hanukkah(night: Int)
}

extension Holiday {
    /// Names the holiday in the hidden list, whatever its Hanukkah night.
    var key: String {
        switch self {
        case .newYearsDay: return "newYearsDay"
        case .mlkDay: return "mlkDay"
        case .lunarNewYear: return "lunarNewYear"
        case .valentines: return "valentines"
        case .presidentsDay: return "presidentsDay"
        case .stPatricks: return "stPatricks"
        case .easter: return "easter"
        case .mothersDay: return "mothersDay"
        case .fathersDay: return "fathersDay"
        case .memorialDay: return "memorialDay"
        case .juneteenth: return "juneteenth"
        case .independenceDay: return "independenceDay"
        case .laborDay: return "laborDay"
        case .halloween: return "halloween"
        case .thanksgiving: return "thanksgiving"
        case .hanukkah: return "hanukkah"
        case .christmasEve: return "christmasEve"
        case .christmas: return "christmas"
        case .newYearsEve: return "newYearsEve"
        }
    }

    /// Every holiday with art, in calendar order, for the settings page.
    static let catalog: [(key: String, name: String, icon: String)] = [
        ("newYearsDay", "New Year\u{2019}s Day", "party.popper"),
        ("mlkDay", "Martin Luther King Jr. Day", "bird"),
        ("lunarNewYear", "Lunar New Year", "lamp.ceiling"),
        ("valentines", "Valentine\u{2019}s Day", "heart"),
        ("presidentsDay", "Presidents\u{2019} Day", "star"),
        ("stPatricks", "St. Patrick\u{2019}s Day", "leaf"),
        ("easter", "Easter", "oval.portrait"),
        ("mothersDay", "Mother\u{2019}s Day", "camera.macro"),
        ("memorialDay", "Memorial Day", "flag"),
        ("fathersDay", "Father\u{2019}s Day", "figure.fishing"),
        ("juneteenth", "Juneteenth", "sparkle"),
        ("independenceDay", "Independence Day", "sparkles"),
        ("laborDay", "Labor Day", "hammer"),
        ("halloween", "Halloween", "moon.stars"),
        ("thanksgiving", "Thanksgiving", "leaf.fill"),
        ("hanukkah", "Hanukkah", "flame"),
        ("christmasEve", "Christmas Eve", "star.fill"),
        ("christmas", "Christmas", "gift"),
        ("newYearsEve", "New Year\u{2019}s Eve", "fireworks"),
    ]
}

enum HolidaySettings {
    /// Side menu switch: animated art behind holidays' day cells.
    static let enabledKey = "showHolidayArt"
    /// Holidays whose art is turned off, as their keys joined by commas.
    static let hiddenKey = "hiddenHolidayArt"

    static func hiddenSet(_ stored: String) -> Set<String> {
        Set(stored.split(separator: ",").map(String.init))
    }

    static func stored(_ hidden: Set<String>) -> String {
        hidden.sorted().joined(separator: ",")
    }
}

/// Works out which days are holidays, in the US, from rules rather than a calendar feed,
/// so the art shows for any year without a network call.
enum Holidays {
    /// Per year: month × 100 + day → holiday. Each year is worked out once, on first use.
    private static var byYear: [Int: [Int: Holiday]] = [:]

    /// Calendar math runs in UTC at noon, so time zones and daylight saving never shift a day.
    private static let gregorian: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? .current
        return c
    }()

    /// The holidays with art on a day, the one to draw first. Usually none or one.
    static func holidays(on date: Date, calendar cal: Calendar) -> [Holiday] {
        guard let day = utcNoon(date, cal) else { return [] }
        let c = gregorian.dateComponents([.year, .month, .day], from: day)
        guard let y = c.year, let m = c.month, let d = c.day else { return [] }
        var found: [Holiday] = []
        if let night = hanukkahNight(on: day, year: y, calendar: cal) {
            found.append(.hanukkah(night: night))
        }
        if byYear[y] == nil { byYear[y] = table(for: y) }
        if let h = byYear[y]?[m * 100 + d] { found.append(h) }
        return found
    }

    /// The same calendar day as `date` in `cal`, at noon UTC.
    private static func utcNoon(_ date: Date, _ cal: Calendar) -> Date? {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return gregorian.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: 12))
    }

    /// The menorah shows on one day of each Hanukkah: today while it's Hanukkah, the
    /// first day before it starts, and the last day once it's over. Returns that day's
    /// night (the candles lit that evening), or nil on every other day.
    private static func hanukkahNight(on day: Date, year y: Int, calendar cal: Calendar) -> Int? {
        guard let today = utcNoon(Date(), cal) else { return nil }
        for start in [hanukkahStart(y - 1), hanukkahStart(y)].compactMap({ $0 }) {
            guard let index = gregorian.dateComponents([.day], from: start, to: day).day,
                  (0...7).contains(index),
                  let todayIndex = gregorian.dateComponents([.day], from: start, to: today).day else { continue }
            let shown = min(7, max(0, todayIndex))
            return index == shown ? index + 1 : nil
        }
        return nil
    }

    /// Each year's first candle evening, worked out once.
    private static var hanukkahStarts: [Int: Date] = [:]
    private static var hanukkahChecked: Set<Int> = []

    private static func hanukkahStart(_ y: Int) -> Date? {
        if !hanukkahChecked.contains(y) {
            hanukkahChecked.insert(y)
            hanukkahStarts[y] = hanukkahFirstEvening(y)
        }
        return hanukkahStarts[y]
    }

    private static func table(for y: Int) -> [Int: Holiday] {
        var t: [Int: Holiday] = [:]
        // The first holiday set on a day wins.
        func set(_ md: (month: Int, day: Int)?, _ h: Holiday) {
            guard let md else { return }
            let key = md.month * 100 + md.day
            if t[key] == nil { t[key] = h }
        }
        set((1, 1), .newYearsDay)
        set(nth(3, weekday: 2, month: 1, year: y), .mlkDay)
        set(lunarNewYear(y), .lunarNewYear)
        set((2, 14), .valentines)
        set(nth(3, weekday: 2, month: 2, year: y), .presidentsDay)
        set((3, 17), .stPatricks)
        set(easter(y), .easter)
        set(nth(2, weekday: 1, month: 5, year: y), .mothersDay)
        set(nth(-1, weekday: 2, month: 5, year: y), .memorialDay)
        set(nth(3, weekday: 1, month: 6, year: y), .fathersDay)
        set((6, 19), .juneteenth)
        set((7, 4), .independenceDay)
        set(nth(1, weekday: 2, month: 9, year: y), .laborDay)
        set((10, 31), .halloween)
        set(nth(4, weekday: 5, month: 11, year: y), .thanksgiving)
        set((12, 24), .christmasEve)
        set((12, 25), .christmas)
        set((12, 31), .newYearsEve)

        return t
    }

    /// The nth given weekday (1 = Sunday) of a month; n = -1 for the last one.
    private static func nth(_ n: Int, weekday: Int, month: Int, year: Int) -> (month: Int, day: Int)? {
        guard let first = gregorian.date(from: DateComponents(year: year, month: month, day: 1, hour: 12)),
              let length = gregorian.range(of: .day, in: .month, for: first)?.count else { return nil }
        let firstWeekday = gregorian.component(.weekday, from: first)
        let firstMatch = 1 + (weekday - firstWeekday + 7) % 7
        if n > 0 {
            let day = firstMatch + 7 * (n - 1)
            guard day <= length else { return nil }
            return (month, day)
        }
        var day = firstMatch
        while day + 7 <= length { day += 7 }
        return (month, day)
    }

    /// Western Easter Sunday (the anonymous Gregorian computus).
    private static func easter(_ y: Int) -> (month: Int, day: Int) {
        let a = y % 19
        let b = y / 100
        let c = y % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let n = h + l - 7 * m + 114
        return (n / 31, n % 31 + 1)
    }

    /// The evening the first candle is lit: the day before 25 Kislev.
    private static func hanukkahFirstEvening(_ y: Int) -> Date? {
        var hebrew = Calendar(identifier: .hebrew)
        hebrew.timeZone = gregorian.timeZone
        guard var day = gregorian.date(from: DateComponents(year: y, month: 11, day: 20, hour: 12)) else { return nil }
        for _ in 0..<50 {
            // Foundation's Hebrew months count from Tishri, so Kislev is 3.
            let c = hebrew.dateComponents([.month, .day], from: day)
            if c.month == 3 && c.day == 25 {
                return gregorian.date(byAdding: .day, value: -1, to: day)
            }
            guard let next = gregorian.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        return nil
    }

    /// The first day of the first month in the Chinese calendar.
    private static func lunarNewYear(_ y: Int) -> (month: Int, day: Int)? {
        var chinese = Calendar(identifier: .chinese)
        chinese.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? gregorian.timeZone
        // Noon UTC is evening in China, the same calendar day.
        guard var day = gregorian.date(from: DateComponents(year: y, month: 1, day: 19, hour: 12)) else { return nil }
        for _ in 0..<36 {
            let c = chinese.dateComponents([.month, .day], from: day)
            if c.month == 1 && c.day == 1 {
                let g = gregorian.dateComponents([.month, .day], from: day)
                if let m = g.month, let d = g.day { return (m, d) }
            }
            guard let next = gregorian.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        return nil
    }
}

/// Builds SwiftUI paths from SVG path data, so holiday shapes can be drawn and checked in a
/// browser first. Handles absolute M, L, Q, C and Z only. Parsed paths are cached.
enum SVGPath {
    private static var cache: [String: Path] = [:]

    static func path(_ d: String) -> Path {
        if let cached = cache[d] { return cached }
        let parsed = parse(d)
        cache[d] = parsed
        return parsed
    }

    private static func parse(_ d: String) -> Path {
        // Tokens: command letters and numbers (a minus sign starts a new number).
        var tokens: [String] = []
        var current = ""
        func flush() {
            if !current.isEmpty { tokens.append(current) }
            current = ""
        }
        for ch in d {
            if ch.isLetter {
                flush()
                tokens.append(String(ch))
            } else if ch == " " || ch == "," || ch == "\n" {
                flush()
            } else if ch == "-" {
                flush()
                current = "-"
            } else {
                current.append(ch)
            }
        }
        flush()

        var path = Path()
        var command = "M"
        var numbers: [CGFloat] = []
        func p(_ i: Int) -> CGPoint { CGPoint(x: numbers[i], y: numbers[i + 1]) }
        for token in tokens {
            if let value = Double(token) {
                numbers.append(CGFloat(value))
            } else {
                command = token
                numbers.removeAll()
                if command == "Z" || command == "z" { path.closeSubpath() }
                continue
            }
            switch command {
            case "M" where numbers.count == 2:
                path.move(to: p(0))
                numbers.removeAll()
                command = "L"
            case "L" where numbers.count == 2:
                path.addLine(to: p(0))
                numbers.removeAll()
            case "Q" where numbers.count == 4:
                path.addQuadCurve(to: p(2), control: p(0))
                numbers.removeAll()
            case "C" where numbers.count == 6:
                path.addCurve(to: p(4), control1: p(0), control2: p(2))
                numbers.removeAll()
            default:
                break
            }
        }
        return path
    }
}
