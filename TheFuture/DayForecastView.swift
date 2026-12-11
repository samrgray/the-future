import SwiftUI

/// The day's forecast on one line in the day pane's header: the condition's symbol,
/// high and low, chance and amount of rain or snow, and wind, dropping wind and then
/// rain when the line runs short. The forecast's source and Apple Weather's attribution
/// are in the settings menu.
struct DayForecastView: View {
    let weather: DayWeather
    let details: DayDetails?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(precipitation: true, wind: true)
            line(precipitation: true, wind: false)
            line(precipitation: false, wind: false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private func line(precipitation showsPrecip: Bool, wind showsWind: Bool) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: weather.condition.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 16))
                if let details {
                    HStack(spacing: 3) {
                        Text(Self.temperature(details.highC))
                            .foregroundStyle(Color.primary)
                        Text(Self.temperature(details.lowC))
                            .foregroundStyle(Color.dimmedText)
                    }
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                } else {
                    Text(weather.condition.name)
                        .font(.subheadline)
                }
            }
            if showsPrecip, let precip = precipitation {
                item(weather.snowCm > weather.rainMm ? "snowflake" : "drop.fill", precip)
            }
            if showsWind, let details {
                item("wind", Self.speed(details.windKmh))
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var accessibilityText: String {
        var parts = [weather.condition.name]
        if let details {
            parts.append("High \(Self.temperature(details.highC)), low \(Self.temperature(details.lowC))")
            parts.append("Wind \(Self.speed(details.windKmh))")
        }
        if let precipitation { parts.append(precipitation) }
        return parts.joined(separator: ", ")
    }

    /// "40%", "40% · 6 mm", or "3 cm" for snow; nil when the day is dry and no chance is given.
    private var precipitation: String? {
        var parts: [String] = []
        if let chance = details?.chance {
            // To the nearest 10%, the way Apple Weather shows it.
            let tens = (max(0, min(1, chance)) * 10).rounded() / 10
            parts.append(tens.formatted(.percent.precision(.fractionLength(0))))
        }
        if weather.rainMm >= 1 { parts.append(Self.length(weather.rainMm, .millimeters, usage: .rainfall)) }
        if weather.snowCm >= 1 { parts.append(Self.length(weather.snowCm, .centimeters, usage: .snowfall)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func item(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.dimmedText)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Color.dimmedText)
                .monospacedDigit()
        }
    }

    /// In the phone's own units: "12°".
    static func temperature(_ c: Double) -> String {
        Measurement(value: c, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func speed(_ kmh: Double) -> String {
        Measurement(value: kmh, unit: UnitSpeed.kilometersPerHour)
            .formatted(.measurement(width: .abbreviated, usage: .wind, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func length(_ value: Double, _ unit: UnitLength, usage: MeasurementFormatUnitUsage<UnitLength>) -> String {
        Measurement(value: value, unit: unit)
            .formatted(.measurement(width: .abbreviated, usage: usage, numberFormatStyle: .number.precision(.fractionLength(0...1))))
    }
}
