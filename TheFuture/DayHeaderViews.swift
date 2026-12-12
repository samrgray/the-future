import SwiftUI

/// The day pane's date, drawn like a page of a tear-off daily calendar: a red-outlined
/// box with a red top holding the month, the day's number in the middle, and the weekday
/// small underneath.
struct TearOffDate: View {
    let date: Date

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 15)
                .background(Color.today)
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(Color.primary)
                .monospacedDigit()
                .padding(.top, 2)
            Text(date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(Color.primary)
                .padding(.top, -1)
                .padding(.bottom, 5)
        }
        .lineLimit(1)
        .frame(width: 48)
        .background(Color.paneBackground)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.today, lineWidth: 1.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityAddTraits(.isHeader)
    }
}

/// The day's forecast hour by hour across the pane: condition icons, a temperature line
/// colored along a cold-to-hot spectrum with its numbers, a humidity line with its
/// percentages, and bars and amounts for any rain or snow. Every hour is drawn; labels
/// and numbers show every few hours so they fit.
struct HourlyTimeline: View {
    let hours: [HourForecast]
    let isToday: Bool

    // Rows, top to bottom.
    private static let labelY: CGFloat = 5
    private static let iconY: CGFloat = 20
    private static let tempTop: CGFloat = 40
    private static let tempBottom: CGFloat = 62
    private static let humidTop: CGFloat = 67
    private static let humidBottom: CGFloat = 75
    private static let humidTextY: CGFloat = 83
    private static let precipTextY: CGFloat = 94

    private var hasPrecip: Bool { hours.contains { $0.precipMm >= 0.1 } }
    private var hasHumidity: Bool { hours.contains { $0.humidity >= 0 } }

    var body: some View {
        let height: CGFloat = hasPrecip ? Self.precipTextY + 6 : hasHumidity ? Self.humidTextY + 6 : Self.tempBottom + 4
        GeometryReader { geo in
            let w = geo.size.width
            let slots = Self.slots(width: w)
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    draw(in: &context, width: size.width)
                }
                ForEach(slots, id: \.self) { h in
                    labels(hour: h, span: 24 / slots.count, width: w)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    // MARK: Layout

    /// The hour at the middle of each labelled stretch: 1, 4, 7… when eight fit, else 2, 6, 10….
    private static func slots(width: CGFloat) -> [Int] {
        let count = width >= 250 ? 8 : 6
        let span = 24 / count
        return (0..<count).map { $0 * span + span / 2 }
    }

    private static func x(_ hour: Double, _ width: CGFloat) -> CGFloat {
        CGFloat((hour + 0.5) / 24) * width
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

    private func humidY(_ h: Double) -> CGFloat {
        Self.humidBottom - CGFloat(h) * (Self.humidBottom - Self.humidTop)
    }

    private func hour(_ h: Int) -> HourForecast? {
        hours.first { $0.hour == h } ?? hours.min { abs($0.hour - h) < abs($1.hour - h) }
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, width w: CGFloat) {
        guard hours.count > 1 else { return }
        let hairline = Color.gridLine

        // Faint baselines under each graph.
        for y in [Self.tempBottom] + (hasHumidity ? [Self.humidBottom] : []) {
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: w, y: y))
            context.stroke(line, with: .color(hairline), lineWidth: 0.5)
        }

        // Rain or snow per hour, rising from the temperature graph's baseline.
        let barWidth = max(2, w / 24 - 2)
        for h in hours where h.precipMm >= 0.05 {
            let tall = max(1.5, min(1, h.precipMm / 4) * 16)
            let rect = CGRect(x: Self.x(Double(h.hour), w) - barWidth / 2, y: Self.tempBottom - tall, width: barWidth, height: tall)
            context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Self.precipColor.opacity(0.45)))
        }

        // Temperature: a smooth line in spectrum colors with a faint fill beneath.
        let tempPoints = hours.map { CGPoint(x: Self.x(Double($0.hour), w), y: tempY($0.tempC)) }
        let gradient = Gradient(stops: hours.map {
            .init(color: Self.color(forTemperature: $0.tempC), location: Self.x(Double($0.hour), w) / w)
        })
        let shading = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
        let tempLine = Self.smoothPath(tempPoints)
        var fill = tempLine
        fill.addLine(to: CGPoint(x: tempPoints.last!.x, y: Self.tempBottom))
        fill.addLine(to: CGPoint(x: tempPoints.first!.x, y: Self.tempBottom))
        fill.closeSubpath()
        var faint = context
        faint.opacity = 0.16
        faint.fill(fill, with: shading)
        context.stroke(tempLine, with: shading, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

        // Dots where the numbers are.
        for h in Self.slots(width: w) {
            guard let f = hour(h) else { continue }
            let p = CGPoint(x: Self.x(Double(f.hour), w), y: tempY(f.tempC))
            let dot = Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5))
            context.fill(dot, with: .color(Self.color(forTemperature: f.tempC)))
            context.stroke(dot, with: .color(Color.paneBackground), lineWidth: 1)
        }

        // Humidity: a thin line in its own strip.
        let humid = hours.filter { $0.humidity >= 0 }
        if humid.count > 1 {
            let line = Self.smoothPath(humid.map { CGPoint(x: Self.x(Double($0.hour), w), y: humidY($0.humidity)) })
            context.stroke(line, with: .color(Self.humidityColor), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
        }

        // Now, on today's timeline.
        if isToday {
            let cal = Calendar.current
            let now = Date()
            let hourNow = Double(cal.component(.hour, from: now)) + Double(cal.component(.minute, from: now)) / 60 - 0.5
            let nx = Self.x(hourNow, w)
            var line = Path()
            line.move(to: CGPoint(x: nx, y: Self.iconY + 10))
            line.addLine(to: CGPoint(x: nx, y: hasHumidity ? Self.humidBottom : Self.tempBottom))
            context.stroke(line, with: .color(Color.today.opacity(0.8)), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func labels(hour h: Int, span: Int, width w: CGFloat) -> some View {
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
                Text((f.humidity).formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Self.humidityColor)
                    .monospacedDigit()
                    .fixedSize()
                    .position(x: x, y: Self.humidTextY)
            }
            // The stretch's total, so a wet hour between labels still counts.
            let start = h - span / 2
            let total = hours.filter { $0.hour >= start && $0.hour < start + span }.reduce(0) { $0 + $1.precipMm }
            if total >= 0.1 {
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
        let parts = Self.slots(width: 300).compactMap { h -> String? in
            guard let f = hour(h) else { return nil }
            var s = "\(Self.hourLabel(f.hour)) \(FormatWeather.degrees(f.tempC))"
            if f.humidity >= 0 { s += ", humidity \(f.humidity.formatted(.percent.precision(.fractionLength(0))))" }
            if f.precipMm >= 0.1 { s += ", \(FormatWeather.rain(f.precipMm))" }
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

    private static let uses24Hour: Bool = {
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

    /// "1.2mm" or "0.05in".
    static func rain(_ mm: Double) -> String {
        Measurement(value: mm, unit: UnitLength.millimeters)
            .formatted(.measurement(width: .narrow, usage: .rainfall, numberFormatStyle: .number.precision(.significantDigits(1...2))))
    }
}
