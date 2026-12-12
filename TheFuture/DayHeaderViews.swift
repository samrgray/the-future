import SwiftUI

/// The day pane's date, drawn like a page of a tear-off daily calendar: a red-outlined
/// box with a red top holding the month, the day's number in the middle, and the weekday
/// small underneath.
struct TearOffDate: View {
    let date: Date
    /// Matches the forecast timeline beside it.
    var height: CGFloat = 64

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        // The number grows to fill a taller page.
        let numberSize = min(34, max(22, (height - 31) * 0.62))
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 15)
                .background(Color.today)
            Spacer(minLength: 0)
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: numberSize, weight: .semibold))
                .foregroundStyle(Color.primary)
                .monospacedDigit()
            Spacer(minLength: 0)
            Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.primary)
                .padding(.bottom, 5)
        }
        .lineLimit(1)
        .frame(width: 48, height: height)
        .background(Color.paneBackground)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.today, lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityAddTraits(.isHeader)
    }
}

/// The day's forecast hour by hour across the pane. Overnight (midnight to 7am) is one
/// column on the left: its low, average humidity and total rain or snow. The rest of the
/// day is a graph: condition icons, a temperature line colored along a cold-to-hot
/// spectrum with its numbers, humidity percentages, and bars and amounts for any rain or
/// snow. Every hour is drawn; labels and numbers show every two hours so they fit.
struct HourlyTimeline: View {
    let hours: [HourForecast]
    let isToday: Bool

    // Rows, top to bottom.
    private static let labelY: CGFloat = 5
    private static let iconY: CGFloat = 20
    private static let tempTop: CGFloat = 40
    private static let tempBottom: CGFloat = 62
    private static let humidTextY: CGFloat = 72
    private static let precipTextY: CGFloat = 83

    /// Overnight is hours before this one.
    private static let dayStart = 7
    private static let nightWidth: CGFloat = 36
    private static let nightGap: CGFloat = 8

    /// The timeline's height for these hours, so the date beside it can match.
    static func height(for hours: [HourForecast]) -> CGFloat {
        if hours.contains(where: { FormatWeather.rainShows($0.precipMm) }) { return precipTextY + 6 }
        if hours.contains(where: { $0.humidity >= 0 }) { return humidTextY + 6 }
        return tempBottom + 4
    }

    private var dayHours: [HourForecast] { hours.filter { $0.hour >= Self.dayStart } }
    private var nightHours: [HourForecast] { hours.filter { $0.hour < Self.dayStart } }

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width - Self.nightWidth - Self.nightGap, 1)
            let slots = Self.slots(width: w)
            ZStack(alignment: .topLeading) {
                if let night = overnight {
                    nightColumn(night)
                }
                Canvas { context, size in
                    draw(in: &context, width: size.width)
                }
                .frame(width: w)
                .offset(x: Self.nightWidth + Self.nightGap)
                ForEach(slots, id: \.self) { h in
                    labels(hour: h, width: w)
                        .offset(x: Self.nightWidth + Self.nightGap)
                }
            }
        }
        .frame(height: Self.height(for: hours))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    // MARK: Layout

    /// The labelled hours: 8a, 10a … 10p, or every three hours when space is short.
    private static func slots(width: CGFloat) -> [Int] {
        let step = width >= 200 ? 2 : 3
        return Array(stride(from: dayStart + 1, through: 22, by: step))
    }

    private static func step(width: CGFloat) -> Int { width >= 200 ? 2 : 3 }

    private static func x(_ hour: Double, _ width: CGFloat) -> CGFloat {
        CGFloat((hour - Double(dayStart) + 0.5) / Double(24 - dayStart)) * width
    }

    private var tempRange: (lo: Double, span: Double) {
        let temps = hours.map(\.tempC)
        let lo = temps.min() ?? 0, hi = temps.max() ?? 0
        // A flat day sits in the middle rather than swinging the full height.
        let span = max(hi - lo, 5)
        return (lo - (span - (hi - lo)) / 2, span)
    }

    private func tempY(_ t: Double) -> CGFloat {
        let r = tempRange
        return Self.tempBottom - CGFloat((t - r.lo) / r.span) * (Self.tempBottom - Self.tempTop)
    }

    private func hour(_ h: Int) -> HourForecast? {
        let list = dayHours
        return list.first { $0.hour == h } ?? list.min { abs($0.hour - h) < abs($1.hour - h) }
    }

    // MARK: Overnight

    private struct Overnight {
        let low: Double
        let humidity: Double?
        let precip: Double
        let symbol: String
    }

    private var overnight: Overnight? {
        let night = nightHours
        guard !night.isEmpty else { return nil }
        let humid = night.map(\.humidity).filter { $0 >= 0 }
        // The wettest hour's icon if any rain or snow is due, else the middle of the night's.
        let wettest = night.max { $0.precipMm < $1.precipMm }
        let symbol = (wettest?.precipMm ?? 0) >= 0.1 ? wettest!.symbol : (night.first { $0.hour == 3 } ?? night[night.count / 2]).symbol
        return Overnight(low: night.map(\.tempC).min() ?? 0,
                         humidity: humid.isEmpty ? nil : humid.reduce(0, +) / Double(humid.count),
                         precip: night.reduce(0) { $0 + $1.precipMm },
                         symbol: symbol)
    }

    private func nightColumn(_ n: Overnight) -> some View {
        let x = Self.nightWidth / 2
        return ZStack(alignment: .topLeading) {
            Text(Self.uses24Hour ? "0–\(Self.dayStart)" : "12–\(Self.dayStart)a")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.dimmedText)
                .fixedSize()
                .position(x: x, y: Self.labelY)
            Image(systemName: Self.filled(n.symbol))
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 13))
                .position(x: x, y: Self.iconY)
            Text(FormatWeather.degrees(n.low))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.primary)
                .monospacedDigit()
                .fixedSize()
                .position(x: x, y: tempY(n.low) - 9)
            Circle()
                .fill(Self.color(forTemperature: n.low))
                .overlay(Circle().stroke(Color.paneBackground, lineWidth: 1))
                .frame(width: 5, height: 5)
                .position(x: x, y: tempY(n.low))
            if let humidity = n.humidity {
                Text(humidity.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Self.humidityColor)
                    .monospacedDigit()
                    .fixedSize()
                    .position(x: x, y: Self.humidTextY)
            }
            if FormatWeather.rainShows(n.precip) {
                Text(FormatWeather.rain(n.precip))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Self.precipColor)
                    .monospacedDigit()
                    .fixedSize()
                    .position(x: x, y: Self.precipTextY)
            }
            // Sets the night apart from the day's graph.
            Rectangle()
                .fill(Color.gridLine)
                .frame(width: 0.5, height: Self.height(for: hours) - 4)
                .position(x: Self.nightWidth + Self.nightGap / 2, y: Self.height(for: hours) / 2)
        }
        .frame(width: Self.nightWidth + Self.nightGap, alignment: .topLeading)
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, width w: CGFloat) {
        let day = dayHours
        guard day.count > 1 else { return }

        // A faint baseline under the graph.
        var baseline = Path()
        baseline.move(to: CGPoint(x: 0, y: Self.tempBottom))
        baseline.addLine(to: CGPoint(x: w, y: Self.tempBottom))
        context.stroke(baseline, with: .color(Color.gridLine), lineWidth: 0.5)

        // Rain or snow per hour, rising from the baseline.
        let barWidth = max(2, w / CGFloat(24 - Self.dayStart) - 2)
        for h in day where h.precipMm >= 0.05 {
            let tall = max(1.5, min(1, h.precipMm / 4) * 16)
            let rect = CGRect(x: Self.x(Double(h.hour), w) - barWidth / 2, y: Self.tempBottom - tall, width: barWidth, height: tall)
            context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Self.precipColor.opacity(0.45)))
        }

        // Temperature: a smooth line in spectrum colors.
        let points = day.map { CGPoint(x: Self.x(Double($0.hour), w), y: tempY($0.tempC)) }
        let gradient = Gradient(stops: day.map {
            .init(color: Self.color(forTemperature: $0.tempC), location: max(0, min(1, Self.x(Double($0.hour), w) / w)))
        })
        let shading = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
        context.stroke(Self.smoothPath(points), with: shading, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

        // Dots where the numbers are.
        for h in Self.slots(width: w) {
            guard let f = hour(h) else { continue }
            let p = CGPoint(x: Self.x(Double(f.hour), w), y: tempY(f.tempC))
            let dot = Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5))
            context.fill(dot, with: .color(Self.color(forTemperature: f.tempC)))
            context.stroke(dot, with: .color(Color.paneBackground), lineWidth: 1)
        }

        // Now, on today's timeline, once the night is over.
        if isToday {
            let cal = Calendar.current
            let now = Date()
            let hourNow = Double(cal.component(.hour, from: now)) + Double(cal.component(.minute, from: now)) / 60 - 0.5
            if hourNow >= Double(Self.dayStart) - 0.5 {
                let nx = Self.x(hourNow, w)
                var line = Path()
                line.move(to: CGPoint(x: nx, y: Self.iconY + 10))
                line.addLine(to: CGPoint(x: nx, y: Self.tempBottom))
                context.stroke(line, with: .color(Color.today.opacity(0.8)), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private func labels(hour h: Int, width w: CGFloat) -> some View {
        if let f = hour(h) {
            let x = Self.x(Double(f.hour), w)
            Text(Self.hourLabel(f.hour))
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.dimmedText)
                .fixedSize()
                .position(x: x, y: Self.labelY)
            Image(systemName: Self.filled(f.symbol))
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 13))
                .position(x: x, y: Self.iconY)
            Text(FormatWeather.degrees(f.tempC))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.primary)
                .monospacedDigit()
                .fixedSize()
                .position(x: x, y: tempY(f.tempC) - 9)
            if f.humidity >= 0 {
                Text(f.humidity.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Self.humidityColor)
                    .monospacedDigit()
                    .fixedSize()
                    .position(x: x, y: Self.humidTextY)
            }
            // The stretch's total, so a wet hour between labels still counts. The first
            // label also takes 7am and the last takes the hours to midnight.
            let step = Self.step(width: w)
            let start = h == Self.slots(width: w).first ? Self.dayStart : h - step / 2
            let end = h == Self.slots(width: w).last ? 24 : h - step / 2 + step
            let total = dayHours.filter { $0.hour >= start && $0.hour < end }.reduce(0) { $0 + $1.precipMm }
            if FormatWeather.rainShows(total) {
                Text(FormatWeather.rain(total))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Self.precipColor)
                    .monospacedDigit()
                    .fixedSize()
                    .position(x: x, y: Self.precipTextY)
            }
        }
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if let n = overnight {
            var s = "Overnight low \(FormatWeather.degrees(n.low))"
            if FormatWeather.rainShows(n.precip) { s += ", \(FormatWeather.rain(n.precip))" }
            parts.append(s)
        }
        parts += Self.slots(width: 300).compactMap { h -> String? in
            guard let f = hour(h) else { return nil }
            var s = "\(Self.hourLabel(f.hour)) \(FormatWeather.degrees(f.tempC))"
            if f.humidity >= 0 { s += ", humidity \(f.humidity.formatted(.percent.precision(.fractionLength(0))))" }
            if FormatWeather.rainShows(f.precipMm) { s += ", \(FormatWeather.rain(f.precipMm))" }
            return s
        }
        return "Hourly forecast. " + parts.joined(separator: "; ")
    }

    // MARK: Helpers

    static let humidityColor = Color(red: 0.2, green: 0.62, blue: 0.68)
    static let precipColor = Color(red: 0.2, green: 0.5, blue: 0.95)

    /// "1a", "4p" — or "13" where the phone uses a 24-hour clock.
    static func hourLabel(_ hour: Int) -> String {
        if uses24Hour { return String(hour) }
        let h = hour % 12 == 0 ? 12 : hour % 12
        return "\(h)\(hour < 12 ? "a" : "p")"
    }

    static let uses24Hour: Bool = {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
        return format.contains("H") || format.contains("k")
    }()

    /// The filled version of a symbol where there is one, which reads better in color.
    static func filled(_ symbol: String) -> String {
        if symbol.hasSuffix(".fill") { return symbol }
        return UIImage(systemName: symbol + ".fill") != nil ? symbol + ".fill" : symbol
    }

    /// Cold to hot: violet, blue, cyan, green, yellow, orange, red.
    static func color(forTemperature c: Double) -> Color {
        let stops: [(Double, (Double, Double, Double))] = [
            (-15, (0.55, 0.38, 0.92)),
            (-5, (0.25, 0.48, 1.0)),
            (4, (0.2, 0.74, 0.92)),
            (12, (0.3, 0.78, 0.42)),
            (19, (0.96, 0.78, 0.18)),
            (26, (1.0, 0.55, 0.15)),
            (34, (0.93, 0.24, 0.2)),
        ]
        if c <= stops[0].0 { let v = stops[0].1; return Color(red: v.0, green: v.1, blue: v.2) }
        for i in 1..<stops.count where c <= stops[i].0 {
            let (t0, a) = stops[i - 1], (t1, b) = stops[i]
            let f = (c - t0) / (t1 - t0)
            return Color(red: a.0 + (b.0 - a.0) * f, green: a.1 + (b.1 - a.1) * f, blue: a.2 + (b.2 - a.2) * f)
        }
        let v = stops.last!.1
        return Color(red: v.0, green: v.1, blue: v.2)
    }

    /// A Catmull-Rom curve through the points, so the line bends without overshooting much.
    static func smoothPath(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            points.dropFirst().forEach { path.addLine(to: $0) }
            return path
        }
        for i in 0..<(points.count - 1) {
            let p0 = points[max(i - 1, 0)], p1 = points[i], p2 = points[i + 1], p3 = points[min(i + 2, points.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

/// Weather numbers in the phone's own units.
enum FormatWeather {
    /// "12°".
    static func degrees(_ c: Double) -> String {
        Measurement(value: c, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    /// "1.20mm" or "0.05″": two decimal places.
    static func rain(_ mm: Double) -> String {
        Measurement(value: mm, unit: UnitLength.millimeters)
            .formatted(.measurement(width: .narrow, usage: .rainfall, numberFormatStyle: .number.precision(.fractionLength(2))))
    }

    /// Whether an amount is worth showing: it doesn't round to zero at two decimal places.
    static func rainShows(_ mm: Double) -> Bool {
        mm > 0 && rain(mm).contains { $0.isNumber && $0 != "0" }
    }
}
