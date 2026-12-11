import SwiftUI

/// Draws a week's weather into its day cells with the Metal shader in WeatherShader.metal:
/// billowy clouds peeking into the date strip, warm sunlight with shafts through gaps, rain
/// that pools and ripples, snow that drifts and glints, fog, wind lines and storm flashes.
///
/// Applied as a layer effect over the row's cell backgrounds, so it composites onto each
/// day's own shade. Days without a forecast (the past) are left untouched.
struct WeatherEffect: ViewModifier {
    /// One per column; nil where there's no forecast.
    let days: [DayWeather?]
    let colWidth: CGFloat
    let height: CGFloat
    /// How far each column's cell sits below the row's top (the new month's days drop).
    let tops: [CGFloat]

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Shader time starts near zero: large values lose precision on the GPU.
    private static let start = Date()

    @ViewBuilder
    func body(content: Content) -> some View {
        if days.isEmpty || days.allSatisfy({ $0 == nil }) {
            content
        } else {
            let data = packed
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                let t = reduceMotion ? 40 : timeline.date.timeIntervalSince(Self.start).truncatingRemainder(dividingBy: 3600) + 20
                content.layerEffect(
                    ShaderLibrary.weatherScene(
                        .float(t),
                        .float(colWidth),
                        .float(height),
                        .float(scheme == .dark ? 1 : 0),
                        .float(displayScale),
                        .floatArray(data)
                    ),
                    maxSampleOffset: .zero
                )
            }
        }
    }

    /// Twelve numbers per day, in the order the shader reads them.
    private var packed: [Float] {
        (0..<7).flatMap { i -> [Float] in
            let top = Float(i < tops.count ? tops[i] : 0)
            guard i < days.count, let d = days[i] else {
                return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, top, 0]
            }
            // About 1pt of snow per cm (up to a quarter of the cell), 1pt of water per 3mm (up to 10pt).
            let snowPt = min(Double(height) * 0.28, d.snowCm * 1.1)
            let waterPt = min(10, d.rainMm * 0.35)
            return [d.sun, d.cloud, d.rain, d.snow, d.storm, d.fog, d.wind, 0, snowPt, waterPt].map { Float($0) }
                + [top, 1]
        }
    }
}

extension View {
    func weather(_ days: [DayWeather?], colWidth: CGFloat, height: CGFloat, tops: [CGFloat]) -> some View {
        modifier(WeatherEffect(days: days, colWidth: colWidth, height: height, tops: tops))
    }
}
