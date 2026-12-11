import SwiftUI

/// The day's forecast at the top of the day pane: condition, high and low, chance and amount
/// of rain or snow, and wind. The forecast's source and Apple Weather's attribution are in
/// the settings menu.
struct DayForecastView: View {
    let weather: DayWeather
    let details: DayDetails?

    var body: some View {
        let condition = weather.condition
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: condition.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 26))
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(condition.name)
                        .font(.body.weight(.semibold))
                    if let details {
                        Text("High \(Self.temperature(details.highC))  Low \(Self.temperature(details.lowC))")
                            .font(.subheadline)
                            .foregroundStyle(Color.dimmedText)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 14) {
                if let precip = precipitation {
                    item(weather.snowCm > weather.rainMm ? "snowflake" : "drop.fill", precip)
                }
                if let details {
                    item("wind", Self.speed(details.windKmh))
                }
            }
            .padding(.leading, 48)
        }
        .padding(.vertical, 4)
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
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(Color.dimmedText)
            Text(text)
                .font(.subheadline)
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
