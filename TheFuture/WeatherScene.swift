import SwiftUI

/// A week row's weather, drawn faintly behind its events: rain falling from the top of the
/// cell, sunlight shining down, clouds drifting, snow, fog and storm flashes. Each kind is
/// drawn across the whole row at once, with its strength blended between neighboring days,
/// so a run of similar days reads as one scene instead of seven boxes.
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
            Canvas(rendersAsynchronously: true) { context, size in
                let renderer = WeatherRenderer(
                    days: days, colWidth: colWidth, height: height, tops: tops,
                    dark: scheme == .dark,
                    t: timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 36_000)
                )
                renderer.draw(in: &context, size: size)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

    func draw(in context: inout GraphicsContext, size: CGSize) {
        guard colWidth > 0, height > 0 else { return }
        // Keep everything inside the day cells, which step down at a month's 1st.
        var clip = Path()
        for i in 0..<7 where (days[weatherSafe: i] ?? nil) != nil {
            clip.addRect(CGRect(x: CGFloat(i) * colWidth, y: top(i), width: colWidth, height: height))
        }
        context.clip(to: clip)

        if has(.sun) { drawSun(&context) }
        if has(.fog) { drawFog(&context) }
        if has(.cloud) { drawClouds(&context) }
        if has(.rain) || has(.storm) { drawRain(&context) }
        if has(.snow) { drawSnow(&context) }
        if has(.storm) { drawFlash(&context) }
    }

    // MARK: Strength across the row

    private func has(_ kind: WeatherKind) -> Bool {
        days.contains { ($0?.value(kind) ?? 0) > 0 }
    }

    private func raw(_ kind: WeatherKind, _ col: Int) -> Double {
        days[weatherSafe: col]??.value(kind) ?? 0
    }

    /// The kind's strength at x. Flat across the middle of a day, easing to the average of
    /// the two days at the line between them, so matching days join with no edge.
    private func strength(_ kind: WeatherKind, at x: CGFloat) -> Double {
        let pos = Double(x / colWidth)
        let col = min(6, max(0, Int(pos.rounded(.down))))
        let u = pos - Double(col)
        let own = raw(kind, col)
        let edge = 0.35
        if u < edge, col > 0 {
            let w = 0.5 * smooth(1 - u / edge)
            return own + (raw(kind, col - 1) - own) * w
        }
        if u > 1 - edge, col < 6 {
            let w = 0.5 * smooth(1 - (1 - u) / edge)
            return own + (raw(kind, col + 1) - own) * w
        }
        return own
    }

    private func column(_ x: CGFloat) -> Int {
        min(6, max(0, Int((x / colWidth).rounded(.down))))
    }

    private func top(_ col: Int) -> CGFloat {
        tops[weatherSafe: col] ?? 0
    }

    // MARK: Kinds

    /// Warm light from the top of the cell, with slow beams slanting down.
    private func drawSun(_ context: inout GraphicsContext) {
        let warm = dark ? Color(red: 1, green: 0.78, blue: 0.3) : Color(red: 1, green: 0.72, blue: 0.15)
        let glow = dark ? 0.16 : 0.24
        let slices = 56
        let sliceW = width / CGFloat(slices)
        for s in 0..<slices {
            let x = CGFloat(s) * sliceW
            let k = strength(.sun, at: x + sliceW / 2)
            guard k > 0.01 else { continue }
            let y0 = top(column(x + sliceW / 2))
            let rect = CGRect(x: x, y: y0, width: sliceW + 0.5, height: height * 0.8)
            context.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [warm.opacity(glow * k), warm.opacity(0)]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)
            ))
        }

        let beams = 14
        let beamAlpha = dark ? 0.10 : 0.16
        for b in 0..<beams {
            let baseX = CGFloat(hash(b, 11)) * width
            let phase = hash(b, 12) * 2 * .pi
            let x = baseX + CGFloat(sin(t * 0.15 + phase)) * colWidth * 0.12
            let k = strength(.sun, at: x)
            guard k > 0.01 else { continue }
            let pulse = 0.55 + 0.45 * sin(t * 0.45 + phase)
            let alpha = beamAlpha * k * pulse
            guard alpha > 0.005 else { continue }
            let y0 = top(column(x))
            let topW = colWidth * 0.06
            let bottomW = colWidth * (0.18 + 0.12 * CGFloat(hash(b, 13)))
            let slant = height * 0.35
            var beam = Path()
            beam.move(to: CGPoint(x: x - topW / 2, y: y0))
            beam.addLine(to: CGPoint(x: x + topW / 2, y: y0))
            beam.addLine(to: CGPoint(x: x + slant + bottomW / 2, y: y0 + height))
            beam.addLine(to: CGPoint(x: x + slant - bottomW / 2, y: y0 + height))
            beam.closeSubpath()
            context.fill(beam, with: .linearGradient(
                Gradient(colors: [warm.opacity(alpha), warm.opacity(0)]),
                startPoint: CGPoint(x: x, y: y0),
                endPoint: CGPoint(x: x + slant * 0.7, y: y0 + height * 0.7)
            ))
        }
    }

    /// Soft clouds drifting sideways across the row, fading as they reach clearer days.
    /// Overcast days also get a gray wash from the top.
    private func drawClouds(_ context: inout GraphicsContext) {
        let tone = dark ? Color.white : Color(white: 0.42)
        let puffAlpha = dark ? 0.13 : 0.17
        let washAlpha = dark ? 0.08 : 0.10

        let slices = 28
        let sliceW = width / CGFloat(slices)
        for s in 0..<slices {
            let x = CGFloat(s) * sliceW
            let k = strength(.cloud, at: x + sliceW / 2)
            let wash = k * k
            guard wash > 0.02 else { continue }
            let y0 = top(column(x + sliceW / 2))
            let rect = CGRect(x: x, y: y0, width: sliceW + 0.5, height: height)
            context.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [tone.opacity(washAlpha * wash), tone.opacity(0)]),
                startPoint: CGPoint(x: rect.midX, y: rect.minY),
                endPoint: CGPoint(x: rect.midX, y: rect.maxY)
            ))
        }

        let count = 12
        for c in 0..<count {
            let cloudW = colWidth * (0.9 + 0.7 * CGFloat(hash(c, 21)))
            let span = width + cloudW * 2
            let speed = Double(colWidth) * (0.05 + 0.05 * hash(c, 22))
            let travel = (Double(hash(c, 23)) * Double(span) + t * speed).truncatingRemainder(dividingBy: Double(span))
            let cx = CGFloat(travel) - cloudW
            let k = strength(.cloud, at: min(width - 1, max(0, cx)))
            guard k > 0.02 else { continue }
            let y0 = top(column(min(width - 1, max(0, cx))))
            let cy = y0 + height * (0.12 + 0.55 * CGFloat(hash(c, 24)))
            let alpha = puffAlpha * k
            // Three overlapping puffs make the shape.
            for p in 0..<3 {
                let px = cx + cloudW * (CGFloat(p) - 1) * 0.3
                let r = cloudW * (p == 1 ? 0.42 : 0.3)
                let py = cy - (p == 1 ? r * 0.25 : 0)
                let rect = CGRect(x: px - r, y: py - r * 0.6, width: r * 2, height: r * 1.2)
                context.fill(Path(ellipseIn: rect), with: .radialGradient(
                    Gradient(colors: [tone.opacity(alpha), tone.opacity(0)]),
                    center: CGPoint(x: rect.midX, y: rect.midY),
                    startRadius: 0,
                    endRadius: r
                ))
            }
        }
    }

    /// Thin streaks falling from the top of the cell. More of them where rain is likelier.
    private func drawRain(_ context: inout GraphicsContext) {
        let color = dark ? Color(red: 0.55, green: 0.72, blue: 1) : Color(red: 0.2, green: 0.42, blue: 0.85)
        let count = 7 * 16
        let slant: CGFloat = 0.18
        var path = Path()
        for d in 0..<count {
            let baseX = CGFloat(hash(d, 31)) * (width + height * slant)
            let len = 5 + 6 * CGFloat(hash(d, 32))
            let speed = Double(height) * (1.0 + 0.6 * hash(d, 33)) + 60
            let fall = height + len
            let y = CGFloat((t * speed + hash(d, 34) * Double(fall)).truncatingRemainder(dividingBy: Double(fall))) - len
            let x = baseX - y * slant
            guard x >= 0, x < width else { continue }
            let k = max(strength(.rain, at: x), strength(.storm, at: x))
            guard hash(d, 35) < k else { continue }
            let y0 = top(column(x))
            path.move(to: CGPoint(x: x, y: y0 + y))
            path.addLine(to: CGPoint(x: x - len * slant, y: y0 + y + len))
        }
        context.stroke(path, with: .color(color.opacity(dark ? 0.5 : 0.45)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
    }

    /// Flakes drifting down with a little sway.
    private func drawSnow(_ context: inout GraphicsContext) {
        let color = dark ? Color.white : Color(red: 0.5, green: 0.64, blue: 0.85)
        let count = 7 * 12
        var path = Path()
        for f in 0..<count {
            let baseX = CGFloat(hash(f, 41)) * width
            guard hash(f, 42) < strength(.snow, at: baseX) else { continue }
            let r = 0.9 + 1.1 * CGFloat(hash(f, 43))
            let speed = Double(height) * (0.12 + 0.1 * hash(f, 44)) + 6
            let fall = height + r * 2
            let y = CGFloat((t * speed + hash(f, 45) * Double(fall)).truncatingRemainder(dividingBy: Double(fall))) - r
            let x = baseX + CGFloat(sin(t * (0.8 + hash(f, 46)) + hash(f, 47) * 6.28)) * 4
            let y0 = top(column(baseX))
            path.addEllipse(in: CGRect(x: x - r, y: y0 + y - r, width: r * 2, height: r * 2))
        }
        context.fill(path, with: .color(color.opacity(dark ? 0.7 : 0.75)))
    }

    /// Wide pale bands sliding slowly sideways.
    private func drawFog(_ context: inout GraphicsContext) {
        let tone = dark ? Color.white : Color(white: 0.55)
        let alpha = dark ? 0.09 : 0.14
        for b in 0..<8 {
            let bandW = colWidth * 2.2
            let span = width + bandW
            let speed = Double(colWidth) * 0.03 * (hash(b, 51) > 0.5 ? 1 : -1)
            var travel = (Double(hash(b, 52)) * Double(span) + t * speed).truncatingRemainder(dividingBy: Double(span))
            if travel < 0 { travel += Double(span) }
            let cx = CGFloat(travel) - bandW / 2
            let k = strength(.fog, at: min(width - 1, max(0, cx)))
            guard k > 0.02 else { continue }
            let y0 = top(column(min(width - 1, max(0, cx))))
            let cy = y0 + height * (0.2 + 0.65 * CGFloat(hash(b, 53)))
            let rect = CGRect(x: cx - bandW / 2, y: cy - height * 0.12, width: bandW, height: height * 0.24)
            context.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(colors: [tone.opacity(alpha * k), tone.opacity(0)]),
                center: CGPoint(x: rect.midX, y: rect.midY),
                startRadius: 0,
                endRadius: bandW / 2
            ))
        }
    }

    /// Now and then a faint flash over stormy days.
    private func drawFlash(_ context: inout GraphicsContext) {
        let period = 7.0
        let cycle = t.truncatingRemainder(dividingBy: period) / period
        // Two quick flickers near the start of each cycle.
        let flicker: Double
        switch cycle {
        case 0..<0.012: flicker = 1
        case 0.012..<0.025: flicker = 0.2
        case 0.025..<0.045: flicker = 0.7 * (1 - (cycle - 0.025) / 0.02)
        default: return
        }
        let tone = dark ? Color(red: 0.85, green: 0.88, blue: 1) : Color(red: 0.55, green: 0.6, blue: 0.85)
        let slices = 28
        let sliceW = width / CGFloat(slices)
        for s in 0..<slices {
            let x = CGFloat(s) * sliceW
            let k = strength(.storm, at: x + sliceW / 2)
            guard k > 0.02 else { continue }
            let y0 = top(column(x + sliceW / 2))
            context.fill(
                Path(CGRect(x: x, y: y0, width: sliceW + 0.5, height: height)),
                with: .color(tone.opacity(0.14 * k * flicker))
            )
        }
    }

    // MARK: Helpers

    /// A fixed pseudo-random 0..<1 for particle `i`, so each drop keeps its own lane and pace.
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
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }
}

private extension Array {
    subscript(weatherSafe i: Int) -> Element? {
        indices.contains(i) ? self[i] : nil
    }
}
