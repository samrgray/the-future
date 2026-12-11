import SwiftUI

/// A week row's weather, drawn behind its events from rendered textures (wx-* in the asset
/// catalog): a sky tint along the top of each day, sunlight with slow rays, cumulus clouds
/// and overcast drifting through the date strip, rain falling from them, snow, fog and
/// storm flashes.
///
/// Every kind is drawn across the whole row, then masked by a left-to-right strength
/// profile that eases between neighboring days. Matching days share one continuous scene,
/// and different days blend into each other instead of meeting at a hard edge.
struct WeatherScene: View {
    /// One per column; nil where there's no forecast.
    let days: [DayWeather?]
    let colWidth: CGFloat
    let height: CGFloat
    /// How far each column's cell sits below the row's top (the new month's days drop).
    let tops: [CGFloat]

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            Canvas { context, _ in
                let renderer = WeatherRenderer(
                    days: days, colWidth: colWidth, height: height, tops: tops,
                    dark: scheme == .dark,
                    t: reduceMotion ? 40 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 36_000)
                )
                renderer.draw(in: &context)
            }
        }
        // Composited on the GPU: many soft images with masks are slow on the CPU path.
        .drawingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The look, kept in one place for tuning. Light-mode value first, dark-mode second.
private enum Look {
    struct Pair<T> {
        let light: T
        let dark: T
        func v(_ isDark: Bool) -> T { isDark ? dark : light }
    }
    typealias RGB = (Double, Double, Double)

    // Sky tint along the top of each day, by kind of weather.
    static let skyClear = Pair<RGB>(light: (0.45, 0.70, 0.98), dark: (0.14, 0.30, 0.60))
    static let skyCloud = Pair<RGB>(light: (0.72, 0.78, 0.86), dark: (0.26, 0.30, 0.38))
    static let skyRain = Pair<RGB>(light: (0.58, 0.64, 0.73), dark: (0.20, 0.24, 0.32))
    static let skySnow = Pair<RGB>(light: (0.76, 0.80, 0.88), dark: (0.30, 0.32, 0.40))
    static let skyOpacity = Pair<Double>(light: 0.75, dark: 0.6)
    /// How far down the sky tint reaches, at most.
    static let skyDepth: CGFloat = 58

    static let sunGlow = Pair<RGB>(light: (1, 0.95, 0.80), dark: (1, 0.82, 0.5))
    static let sunGlowOpacity = Pair<Double>(light: 0.55, dark: 0.45)
    static let sunRays = Pair<RGB>(light: (1, 0.93, 0.72), dark: (1, 0.82, 0.5))
    static let sunRaysOpacity = Pair<Double>(light: 0.6, dark: 0.3)

    static let cloud = Pair<RGB>(light: (1, 1, 1), dark: (0.86, 0.88, 0.92))
    static let cloudOpacity = Pair<Double>(light: 1.0, dark: 0.75)
    static let rainCloud = Pair<RGB>(light: (0.50, 0.54, 0.60), dark: (0.40, 0.43, 0.50))
    static let overcast = Pair<RGB>(light: (0.92, 0.93, 0.95), dark: (0.72, 0.74, 0.78))
    static let overcastOpacity = Pair<Double>(light: 1.0, dark: 0.7)

    static let rain = Pair<RGB>(light: (0.22, 0.38, 0.68), dark: (0.68, 0.78, 1.0))
    static let snow = Pair<RGB>(light: (0.60, 0.70, 0.88), dark: (1, 1, 1))
    static let fog = Pair<RGB>(light: (0.78, 0.80, 0.84), dark: (0.85, 0.86, 0.90))
    static let fogOpacity = Pair<Double>(light: 0.9, dark: 0.45)
    static let flash = Pair<RGB>(light: (1, 1, 1), dark: (0.92, 0.94, 1))

    static func color(_ rgb: RGB, _ opacity: Double = 1) -> Color {
        Color(red: rgb.0, green: rgb.1, blue: rgb.2).opacity(opacity)
    }
}

private struct WeatherRenderer {
    let days: [DayWeather?]
    let colWidth: CGFloat
    let height: CGFloat
    let tops: [CGFloat]
    let dark: Bool
    let t: Double

    private var width: CGFloat { colWidth * 7 }

    private func amounts(_ f: (DayWeather) -> Double) -> [Double] {
        (0..<7).map { i in
            guard let day = days[weatherSafe: i] ?? nil else { return 0 }
            return f(day)
        }
    }

    func draw(in context: inout GraphicsContext) {
        guard colWidth > 0, height > 0 else { return }

        // The new month's days sit lower, so the scene is drawn once per level of cell tops,
        // each clipped to its own days and shifted so y = 0 is the top of those cells.
        var levels: [CGFloat: [Int]] = [:]
        for i in 0..<7 where (days[weatherSafe: i] ?? nil) != nil {
            levels[tops[weatherSafe: i] ?? 0, default: []].append(i)
        }
        for (top, cols) in levels {
            context.drawLayer { level in
                var clip = Path()
                for i in cols {
                    clip.addRect(CGRect(x: CGFloat(i) * colWidth, y: top, width: colWidth, height: height))
                }
                level.clip(to: clip)
                level.translateBy(x: 0, y: top)
                drawScene(&level)
            }
        }
    }

    private func drawScene(_ g: inout GraphicsContext) {
        let sun = amounts { $0.sun }
        let cloud = amounts { $0.cloud }
        let rain = amounts { $0.rain }
        let snow = amounts { $0.snow }
        let storm = amounts { $0.storm }
        let fog = amounts { $0.fog }
        let wet: [Double] = (0..<7).map { min(1, rain[$0] + snow[$0] + storm[$0]) }
        // Rain and snow come from clouds, even when the forecast's cover is patchy.
        let cloudy: [Double] = (0..<7).map { max(cloud[$0], wet[$0] * 0.8) }
        let overcast: [Double] = (0..<7).map { smooth((max(cloud[$0], wet[$0] * 0.9) - 0.35) / 0.5) }
        let grayClouds: [Double] = (0..<7).map { min(1, rain[$0] + storm[$0] * 1.3 + snow[$0] * 0.5) }
        let falling: [Double] = (0..<7).map { min(1, rain[$0] + storm[$0]) }

        drawSky(&g, sun: sun, cloud: cloud, rain: rain, snow: snow, storm: storm, fog: fog, wet: wet)
        if sun.contains(where: { $0 > 0.05 }) {
            masked(&g, sun) { drawSun(&$0, sun) }
        }
        if fog.contains(where: { $0 > 0 }) {
            masked(&g, fog) { drawFog(&$0) }
        }
        if overcast.contains(where: { $0 > 0 }) {
            masked(&g, overcast) { drawOvercast(&$0) }
        }
        if cloudy.contains(where: { $0 > 0 }) {
            masked(&g, cloudy) { drawClouds(&$0, tint: Look.cloud.v(dark), opacity: Look.cloudOpacity.v(dark)) }
        }
        if grayClouds.contains(where: { $0 > 0 }) {
            masked(&g, grayClouds) { drawClouds(&$0, tint: Look.rainCloud.v(dark), opacity: 1) }
        }
        let flash = flashLevel
        if flash > 0, storm.contains(where: { $0 > 0 }) {
            masked(&g, storm) { drawClouds(&$0, tint: Look.flash.v(dark), opacity: flash * 0.9) }
        }
        if falling.contains(where: { $0 > 0 }) {
            masked(&g, falling) { drawRain(&$0) }
        }
        if snow.contains(where: { $0 > 0 }) {
            masked(&g, snow) { drawSnow(&$0) }
        }
    }

    // MARK: Blending across days

    /// Draws `content` faded left to right by each day's amount, easing between days.
    private func masked(_ g: inout GraphicsContext, _ amounts: [Double], content: (inout GraphicsContext) -> Void) {
        let w = width
        let h = height
        let gradient = profile { Color.white.opacity(amounts[$0]) }
        g.drawLayer { layer in
            layer.clipToLayer { mask in
                mask.fill(
                    Path(CGRect(x: 0, y: -h, width: w, height: h * 3)),
                    with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
                )
            }
            content(&layer)
        }
    }

    /// A left-to-right gradient that holds each day's value across its middle 30% and
    /// eases into the next day's around each line between days.
    private func profile(_ color: (Int) -> Color) -> Gradient {
        var stops: [Gradient.Stop] = [Gradient.Stop(color: color(0), location: 0)]
        for i in 0..<7 {
            stops.append(Gradient.Stop(color: color(i), location: (CGFloat(i) + 0.35) / 7))
            stops.append(Gradient.Stop(color: color(i), location: (CGFloat(i) + 0.65) / 7))
        }
        stops.append(Gradient.Stop(color: color(6), location: 1))
        return Gradient(stops: stops)
    }

    // MARK: Kinds

    /// A tint of sky color at the top of each day, fading down, mixed by the day's weather.
    private func drawSky(_ g: inout GraphicsContext, sun: [Double], cloud: [Double], rain: [Double],
                         snow: [Double], storm: [Double], fog: [Double], wet: [Double]) {
        var colors: [Look.RGB] = []
        var alphas: [Double] = []
        for i in 0..<7 {
            let weights: [(Look.RGB, Double)] = [
                (Look.skyClear.v(dark), sun[i] * (1 - wet[i])),
                (Look.skyCloud.v(dark), max(cloud[i], fog[i]) * (1 - wet[i])),
                (Look.skyRain.v(dark), rain[i] + storm[i]),
                (Look.skySnow.v(dark), snow[i]),
            ]
            var r = 0.0, gr = 0.0, b = 0.0, total = 0.0
            for (c, w) in weights {
                r += c.0 * w
                gr += c.1 * w
                b += c.2 * w
                total += w
            }
            if total > 0.001 {
                colors.append((r / total, gr / total, b / total))
                alphas.append(min(1, total) * Look.skyOpacity.v(dark))
            } else {
                colors.append((0, 0, 0))
                alphas.append(0)
            }
        }
        guard alphas.contains(where: { $0 > 0 }) else { return }
        // A day with no sky borrows its neighbor's color at zero opacity, so the fade
        // into it doesn't pass through gray.
        for i in 0..<7 where alphas[i] == 0 {
            if i > 0, alphas[i - 1] > 0 {
                colors[i] = colors[i - 1]
            } else if i < 6, alphas[i + 1] > 0 {
                colors[i] = colors[i + 1]
            }
        }

        let depth = min(height * 0.6, Look.skyDepth)
        let w = width
        let gradient = profile { Look.color(colors[$0], alphas[$0]) }
        g.drawLayer { layer in
            layer.clipToLayer { mask in
                mask.fill(Path(CGRect(x: 0, y: 0, width: w, height: depth)), with: .linearGradient(
                    Gradient(stops: [
                        Gradient.Stop(color: .white, location: 0),
                        Gradient.Stop(color: .white.opacity(0.55), location: 0.35),
                        Gradient.Stop(color: .white.opacity(0), location: 1),
                    ]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: depth)
                ))
            }
            layer.fill(Path(CGRect(x: 0, y: 0, width: w, height: depth)), with: .linearGradient(
                gradient, startPoint: .zero, endPoint: CGPoint(x: w, y: 0)
            ))
        }
    }

    /// For each sunny day, a soft glow just above the top and a fan of rays that sways and breathes.
    private func drawSun(_ g: inout GraphicsContext, _ sun: [Double]) {
        let rays = g.resolve(Image("wx-sunrays"))
        let glow = Look.sunGlow.v(dark)
        let rayColor = Look.color(Look.sunRays.v(dark))
        let rayOpacity = Look.sunRaysOpacity.v(dark)
        let rayWidth = colWidth * 2.6
        let rayHeight = height * 1.15
        for i in 0..<7 where sun[i] > 0.05 {
            let cx = (CGFloat(i) + 0.5 + 0.18 * CGFloat(hash(i, 3) - 0.5)) * colWidth
            let cy: CGFloat = -14
            let phase = hash(i, 4) * 2 * Double.pi
            let r = colWidth * 0.7
            g.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)), with: .radialGradient(
                Gradient(colors: [Look.color(glow, Look.sunGlowOpacity.v(dark)), Look.color(glow, 0)]),
                center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: r
            ))
            let angle = Angle.degrees(3.5 * sin(t * 0.12 + phase))
            let breathe = 0.8 + 0.2 * sin(t * 0.35 + phase)
            g.drawLayer { layer in
                layer.translateBy(x: cx, y: cy)
                layer.rotate(by: angle)
                layer.opacity = rayOpacity * breathe
                layer.addFilter(.colorMultiply(rayColor))
                layer.draw(rays, in: CGRect(x: -rayWidth / 2, y: 0, width: rayWidth, height: rayHeight))
            }
        }
    }

    /// A seamless band of cloud along the top, sliding slowly sideways.
    private func drawOvercast(_ g: inout GraphicsContext) {
        let band = g.resolve(Image("wx-overcast"))
        let tileW: CGFloat = 420
        let offset = CGFloat((t * 3).truncatingRemainder(dividingBy: Double(tileW)))
        g.opacity = Look.overcastOpacity.v(dark)
        g.addFilter(.colorMultiply(Look.color(Look.overcast.v(dark))))
        var x = -offset
        while x < width {
            g.draw(band, in: CGRect(x: x, y: -4, width: tileW, height: 40))
            x += tileW
        }
    }

    /// Cumulus clouds drifting through the date strip, mostly above it, peeking out of the top.
    private func drawClouds(_ g: inout GraphicsContext, tint: Look.RGB, opacity: Double) {
        let sprites = [g.resolve(Image("wx-cloud1")), g.resolve(Image("wx-cloud2")), g.resolve(Image("wx-cloud3"))]
        g.opacity = opacity
        g.addFilter(.colorMultiply(Look.color(tint)))
        for k in 0..<14 {
            let w = colWidth * (1.5 + 0.8 * CGFloat(hash(k, 21)))
            let h = w * 190 / 480
            let span = Double(width + w * 2)
            let speed = Double(colWidth) * (0.04 + 0.04 * hash(k, 22))
            let travel = (hash(k, 23) * span + t * speed).truncatingRemainder(dividingBy: span)
            let x = CGFloat(travel) - w
            let y = -h * 0.45 + 7 * CGFloat(hash(k, 24))
            g.draw(sprites[k % 3], in: CGRect(x: x, y: y, width: w, height: h))
        }
    }

    /// Hairline streaks falling from the clouds, in a far and a near layer.
    private func drawRain(_ g: inout GraphicsContext) {
        let drop = g.resolve(Image("wx-raindrop"))
        g.addFilter(.colorMultiply(Look.color(Look.rain.v(dark))))
        for d in 0..<(7 * 22) {
            let near = hash(d, 36) > 0.55
            let length: CGFloat = (near ? 15 : 9) * (0.85 + 0.3 * CGFloat(hash(d, 32)))
            let w: CGFloat = near ? 1.1 : 0.8
            let speed = Double(height) * (near ? 1.6 : 1.1) + 40
            let fall = Double(height + length)
            let y = CGFloat((t * speed + hash(d, 34) * fall).truncatingRemainder(dividingBy: fall)) - length + 10
            // Fades in as it leaves the clouds.
            let fadeIn = smooth(Double(y - 14) / 12)
            guard fadeIn > 0 else { continue }
            let x = CGFloat(hash(d, 31)) * width
            g.opacity = (near ? 0.85 : 0.5) * fadeIn
            g.draw(drop, in: CGRect(x: x - w, y: y, width: w * 2, height: length))
        }
    }

    /// Soft flakes drifting down with a sway, near ones bigger and quicker.
    private func drawSnow(_ g: inout GraphicsContext) {
        let flake = g.resolve(Image("wx-snowflake"))
        g.addFilter(.colorMultiply(Look.color(Look.snow.v(dark))))
        for f in 0..<(7 * 16) {
            let near = hash(f, 48) > 0.6
            let r: CGFloat = (near ? 2.4 : 1.5) * (0.8 + 0.4 * CGFloat(hash(f, 43)))
            let speed = Double(height) * (near ? 0.16 : 0.10) + 5
            let fall = Double(height + r * 2)
            let y = CGFloat((t * speed + hash(f, 45) * fall).truncatingRemainder(dividingBy: fall)) - r + 8
            let fadeIn = smooth(Double(y - 4) / 10)
            guard fadeIn > 0 else { continue }
            let sway = CGFloat(sin(t * (0.8 + hash(f, 46)) + hash(f, 47) * 6.28)) * 3
            let x = CGFloat(hash(f, 41)) * width + sway
            g.opacity = (near ? 0.95 : 0.6) * fadeIn
            g.draw(flake, in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
    }

    /// Two wispy bands sliding past each other.
    private func drawFog(_ g: inout GraphicsContext) {
        let band = g.resolve(Image("wx-fog"))
        g.addFilter(.colorMultiply(Look.color(Look.fog.v(dark))))
        let tileW: CGFloat = 360
        let bands: [(CGFloat, Double, Double)] = [(height * 0.35, 4, 0.7), (height * 0.6, -3, 0.6)]
        for (centerY, speed, alpha) in bands {
            var offset = CGFloat((t * speed).truncatingRemainder(dividingBy: Double(tileW)))
            if offset < 0 { offset += tileW }
            g.opacity = alpha * Look.fogOpacity.v(dark)
            var x = -offset
            while x < width {
                g.draw(band, in: CGRect(x: x, y: centerY - 20, width: tileW, height: 40))
                x += tileW
            }
        }
    }

    /// Lightning inside the clouds: two quick flickers every seven seconds.
    private var flashLevel: Double {
        let cycle = t.truncatingRemainder(dividingBy: 7) / 7
        if cycle < 0.012 { return 1 }
        if cycle < 0.025 { return 0.25 }
        if cycle < 0.05 { return 0.8 * (1 - (cycle - 0.025) / 0.025) }
        return 0
    }

    // MARK: Helpers

    /// A fixed pseudo-random 0..<1 for particle `i`, so each one keeps its own lane and pace.
    private func hash(_ i: Int, _ salt: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: i &* 0x9E3779B1 &+ salt &* 0x85EBCA77)
        x ^= x >> 33
        x = x &* 0xff51afd7ed558ccd
        x ^= x >> 33
        x = x &* 0xc4ceb9fe1a85ec53
        x ^= x >> 33
        return Double(x % 1_000_000) / 1_000_000
    }

    private func smooth(_ x: Double) -> Double {
        let v = min(1, max(0, x))
        return v * v * (3 - 2 * v)
    }
}

private extension Array {
    subscript(weatherSafe i: Int) -> Element? {
        indices.contains(i) ? self[i] : nil
    }
}
