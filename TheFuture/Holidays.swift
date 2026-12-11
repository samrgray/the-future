import Foundation

/// Holidays that get animated art behind their day cells (HolidayArt.swift).
enum Holiday: Equatable {
    case newYearsDay, mlkDay, lunarNewYear, valentines, presidentsDay, stPatricks, easter,
         mothersDay, memorialDay, juneteenth, independenceDay, laborDay, halloween,
         thanksgiving, christmasEve, christmas, newYearsEve
    /// A day of Hanukkah, by the night whose candles are lit that evening (1 to 8).
    case hanukkah(night: Int)
}

enum HolidaySettings {
    /// Side menu switch: animated art behind holidays' day cells.
    static let enabledKey = "showHolidayArt"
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

    static func holiday(on date: Date, calendar cal: Calendar) -> Holiday? {
        let c = cal.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        if byYear[y] == nil { byYear[y] = table(for: y) }
        return byYear[y]?[m * 100 + d]
    }

    private static func table(for y: Int) -> [Int: Holiday] {
        var t: [Int: Holiday] = [:]
        // The first holiday set on a day wins, so Hanukkah goes last.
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
        set((6, 19), .juneteenth)
        set((7, 4), .independenceDay)
        set(nth(1, weekday: 2, month: 9, year: y), .laborDay)
        set((10, 31), .halloween)
        set(nth(4, weekday: 5, month: 11, year: y), .thanksgiving)
        set((12, 24), .christmasEve)
        set((12, 25), .christmas)
        set((12, 31), .newYearsEve)

        // Hanukkah can run past New Year's, so last year's nights may land in this year.
        for start in [hanukkahFirstEvening(y - 1), hanukkahFirstEvening(y)].compactMap({ $0 }) {
            for night in 1...8 {
                guard let day = gregorian.date(byAdding: .day, value: night - 1, to: start) else { continue }
                let c = gregorian.dateComponents([.year, .month, .day], from: day)
                if c.year == y, let m = c.month, let d = c.day {
                    set((m, d), .hanukkah(night: night))
                }
            }
        }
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
