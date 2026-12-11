import SwiftUI

/// Faint animated art behind a holiday's day cell: fireworks, drifting hearts, falling
/// leaves, a menorah with that night's candles, and so on. Drawn over the cell's shade and
/// weather and under the date and events, mostly in the lower part of the cell, where
/// events are least likely to sit. Holds still with Reduce Motion.
struct HolidayArt: View {
    let holiday: Holiday

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Time starts near zero, so the math keeps its precision.
    private static let start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 4.2 : timeline.date.timeIntervalSince(Self.start).truncatingRemainder(dividingBy: 86_400) + 4
            let dark = scheme == .dark
            Canvas { context, size in
                // The whole scene is drawn as one layer and faded as one, so overlapping
                // pieces don't build up into darker spots.
                context.opacity = strength(dark: dark)
                context.drawLayer { layer in
                    layer.translateBy(x: overhang, y: overhang)
                    let scene = HolidayScene(ctx: layer, w: Double(size.width - overhang * 2),
                                             h: Double(size.height - overhang * 2), t: t, dark: dark)
                    scene.draw(holiday)
                }
            }
            // Room past the cell's edges, for art that pokes out of it.
            .padding(-overhang)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Christmas lights may stick out past the cell's sides; everything else stays inside.
    private var overhang: CGFloat {
        holiday == .christmas ? 8 : 0
    }

    /// How strongly the scene shows. Christmas lights are meant to shine, and the small
    /// menorah needs a bit more to read; everything else stays faint.
    private func strength(dark: Bool) -> Double {
        switch holiday {
        case .christmas: return dark ? 0.9 : 0.85
        case .hanukkah: return dark ? 0.85 : 0.75
        case .mlkDay, .easter, .mothersDay, .memorialDay, .thanksgiving, .fathersDay: return dark ? 0.7 : 0.62
        default: return dark ? 0.62 : 0.5
        }
    }
}

/// One frame of a holiday's art. All math is in Doubles; w and h are the cell's size.
private struct HolidayScene {
    let ctx: GraphicsContext
    let w: Double
    let h: Double
    let t: Double
    let dark: Bool

    func draw(_ holiday: Holiday) {
        switch holiday {
        case .newYearsDay: confetti()
        case .newYearsEve: fireworks([gold, silver, gold.opacity(0.8)], bursts: 3)
        case .mlkDay: doves()
        case .lunarNewYear: lanterns()
        case .valentines: hearts()
        case .presidentsDay: twinklingStars()
        case .stPatricks: shamrocks()
        case .easter: bunny()
        case .mothersDay: tulips()
        case .fathersDay: fishing()
        case .memorialDay: poppies()
        case .juneteenth: fireworks([red, gold, green], bursts: 3)
        case .independenceDay: fireworks([red, silver, blue], bursts: 4)
        case .laborDay: bunting()
        case .halloween: halloween()
        case .thanksgiving: leaves()
        case .hanukkah(let night): menorah(night: night)
        case .christmasEve: christmasEve()
        case .christmas: christmas()
        }
    }

    // MARK: Palette (light / dark)

    private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
    private var red: Color { dark ? rgb(1.0, 0.36, 0.38) : rgb(0.86, 0.16, 0.22) }
    private var blue: Color { dark ? rgb(0.45, 0.62, 1.0) : rgb(0.16, 0.34, 0.78) }
    private var silver: Color { dark ? rgb(0.94, 0.95, 1.0) : rgb(0.56, 0.62, 0.72) }
    private var gold: Color { dark ? rgb(1.0, 0.82, 0.36) : rgb(0.93, 0.66, 0.1) }
    private var green: Color { dark ? rgb(0.38, 0.84, 0.48) : rgb(0.12, 0.6, 0.3) }
    private var orange: Color { dark ? rgb(1.0, 0.6, 0.22) : rgb(0.95, 0.5, 0.1) }

    // MARK: Helpers

    /// A stable pseudo-random number in 0..<1 from an integer seed (integer hash, no sin).
    private func rnd(_ i: Int, _ salt: Int = 0) -> Double {
        var x = UInt64(bitPattern: Int64((i &* 73_856_093) ^ (salt &* 19_349_663) ^ 0x5bd1e995))
        x ^= x >> 33
        x = x &* 0xff51_afd7_ed55_8ccd
        x ^= x >> 33
        x = x &* 0xc4ce_b9fe_1a85_ec53
        x ^= x >> 33
        return Double(x % 100_000) / 100_000
    }

    /// 0 at both ends of a 0...1 life, 1 in the middle, with soft ramps of `edge`.
    private func fade(_ p: Double, _ edge: Double = 0.18) -> Double {
        max(0, min(1, p / edge, (1 - p) / edge))
    }

    private func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }

    private func svg(_ d: String) -> Path { SVGPath.path(d) }

    private func dot(_ x: Double, _ y: Double, r: Double, _ color: Color, alpha: Double = 1) {
        var c = ctx
        c.opacity = alpha
        c.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
    }

    private func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, width: Double, alpha: Double = 1) {
        var c = ctx
        c.opacity = alpha
        var p = Path()
        p.move(to: a)
        p.addLine(to: b)
        c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    private func glow(_ x: Double, _ y: Double, radius r: Double, _ color: Color, alpha: Double) {
        guard r > 0, alpha > 0 else { return }
        var c = ctx
        c.opacity = alpha
        c.fill(
            Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
            with: .radialGradient(Gradient(colors: [color, color.opacity(0)]),
                                  center: pt(x, y), startRadius: 0, endRadius: r)
        )
    }

    /// Draws an SF Symbol fitted in a `size` box. `anchorY` 0.5 turns it about its center,
    /// 1 about its bottom edge.
    private func symbol(_ name: String, _ color: Color, x: Double, y: Double, size: Double,
                        angle: Double = 0, alpha: Double = 1, anchorY: Double = 0.5, flip: Bool = false) {
        guard alpha > 0 else { return }
        var c = ctx
        c.opacity = alpha
        c.translateBy(x: x, y: y)
        if angle != 0 { c.rotate(by: .degrees(angle)) }
        if flip { c.scaleBy(x: -1, y: 1) }
        var image = c.resolve(Image(systemName: name))
        image.shading = .color(color)
        let natural = image.size
        let aspect = natural.height > 0 ? Double(natural.width / natural.height) : 1
        let iw = aspect >= 1 ? size : size * aspect
        let ih = aspect >= 1 ? size / aspect : size
        c.draw(image, in: CGRect(x: -iw / 2, y: -ih * anchorY, width: iw, height: ih))
    }

    /// Particles that drift up or down through the cell, each on its own loop. The body gets
    /// x, y, a 0...1 size, a -1...1 sway, the 0...1 life and a per-pass seed.
    private func drift(count: Int, up: Bool, period: Double, salt: Int, margin: Double = 14,
                       _ body: (Double, Double, Double, Double, Double, Int) -> Void) {
        for i in 0..<count {
            let per = period * (0.75 + 0.5 * rnd(i, salt))
            let local = t / per + rnd(i, salt + 1)
            let pass = Int(floor(local))
            let life = local - floor(local)
            let seed = i * 977 + pass * 131 + salt
            let travel = h + margin * 2
            let y = up ? h + margin - travel * life : -margin + travel * life
            let x = w * (0.1 + 0.8 * rnd(seed, 3))
            let sway = sin(t * (0.8 + 0.6 * rnd(i, salt + 4)) + Double(i) * 1.7)
            body(x, y, rnd(seed, 2), sway, life, seed)
        }
    }

    // MARK: Scenes

    /// Bursts that rise from the bottom, open, droop and fade, a few at a time.
    private func fireworks(_ palette: [Color], bursts: Int) {
        let period = 3.6
        let reach = min(w, h) * 0.34
        for k in 0..<bursts {
            let local = t / period + Double(k) / Double(bursts) + 0.13 * Double(k)
            let pass = Int(floor(local))
            let p = local - floor(local)
            let seed = pass * 7 + k * 101
            let cx = w * (0.2 + 0.6 * rnd(seed, 1))
            let cy = h * (0.42 + 0.38 * rnd(seed, 2))
            let color = palette[Int(rnd(seed, 3) * Double(palette.count)) % palette.count]
            let launch = 0.2
            if p < launch {
                // The rising spark and its short trail.
                let q = p / launch
                let eased = 1 - (1 - q) * (1 - q)
                let y = h + 2 - (h + 2 - cy) * eased
                line(pt(cx, y), pt(cx, y + 7), color, width: 1, alpha: 0.35)
                dot(cx, y, r: 1.1, color, alpha: 0.9)
            } else if p < 0.92 {
                let q = (p - launch) / (0.92 - launch)
                let spread = 1 - pow(1 - q, 3)
                let alpha = pow(1 - q, 1.5)
                let radius = reach * (0.75 + 0.35 * rnd(seed, 4))
                let droop = radius * 0.4 * q * q
                if q < 0.3 { glow(cx, cy, radius: radius * 0.7, color, alpha: (1 - q / 0.3) * 0.45) }
                let sparks = 14
                let turn = rnd(seed, 5) * 6
                for i in 0..<sparks {
                    let a = Double(i) / Double(sparks) * 2 * .pi + turn
                    let d = radius * spread * (0.85 + 0.3 * rnd(seed * 31 + i, 6))
                    let tip = pt(cx + cos(a) * d, cy + sin(a) * d + droop)
                    let tailD = d * 0.68
                    let tail = pt(cx + cos(a) * tailD, cy + sin(a) * tailD + droop * 0.7)
                    line(tail, tip, color, width: 0.9, alpha: alpha * 0.55)
                    dot(Double(tip.x), Double(tip.y), r: 1.25 * (1 - q * 0.45), color, alpha: alpha)
                }
            }
        }
    }

    /// New Year's Day: confetti tumbling down, flipping as it falls.
    private func confetti() {
        let palette = [gold, red, blue, green, dark ? rgb(0.85, 0.55, 1.0) : rgb(0.6, 0.3, 0.85)]
        drift(count: 14, up: false, period: 6, salt: 11) { x, y, s, sway, life, seed in
            let color = palette[seed % palette.count]
            var c = ctx
            c.opacity = fade(life, 0.1)
            c.translateBy(x: x + sway * 6, y: y)
            c.rotate(by: .degrees(t * (60 + 80 * rnd(seed, 7)) + 360 * rnd(seed, 8)))
            c.scaleBy(x: cos(t * (2 + 3 * rnd(seed, 9)) + Double(seed)), y: 1)
            let cw = 2.2 + 1.4 * s
            c.fill(Path(CGRect(x: -cw / 2, y: -cw, width: cw, height: cw * 2)), with: .color(color))
        }
    }

    /// Martin Luther King Jr. Day: one dove at a time flying slowly across, flapping, with
    /// now and then a glide.
    private func doves() {
        let period = 12.0
        let local = t / period
        let pass = Int(floor(local))
        // It crosses in the first three quarters of each pass, then the sky stays empty a while.
        let p = (local - floor(local)) / 0.75
        guard p < 1 else { return }
        let k = min(w * 0.55, 30) / 84
        let leftward = rnd(pass, 201) < 0.5
        let span = 84 * k
        let x = leftward ? w + span / 2 - (w + span) * p : -span / 2 + (w + span) * p
        let y = h * (0.32 + 0.3 * rnd(pass, 202)) + sin(t * 1.4) * 2
        let glide = 0.5 + 0.5 * sin(t * 0.7)
        let beat = sin(t * 7.5)
        // Wing from fully up (1) to down (-0.5); held about level while gliding.
        let held = min(1, max(0, (glide - 0.75) / 0.15))
        let flap = (0.25 + 0.75 * beat) * (1 - held) + 0.45 * held
        let body = dark ? rgb(0.86, 0.89, 0.95) : rgb(0.6, 0.67, 0.8)
        let nearWing = dark ? rgb(0.97, 0.98, 1.0) : rgb(0.72, 0.78, 0.88)
        let farWing = dark ? rgb(0.64, 0.7, 0.8) : rgb(0.45, 0.53, 0.68)
        var c = ctx
        c.opacity = min(1, p / 0.06, (1 - p) / 0.06)
        c.translateBy(x: x, y: y - beat * 1.2)
        c.scaleBy(x: leftward ? -k : k, y: k)
        c.translateBy(x: -48, y: -26)
        let wing = svg(Self.doveWing)
        var far = c
        far.translateBy(x: 52, y: 24)
        far.scaleBy(x: 0.8, y: 0.75 * flap)
        far.fill(wing, with: .color(farWing))
        c.fill(svg(Self.doveBody), with: .color(body))
        c.fill(Path(ellipseIn: CGRect(x: 74.9, y: 17.4, width: 2.2, height: 2.2)), with: .color(rgb(0.2, 0.2, 0.27)))
        var near = c
        near.translateBy(x: 54, y: 25)
        near.scaleBy(x: 1, y: flap)
        near.fill(wing, with: .color(nearWing))
    }

    /// A dove facing right, about 84 wide; the wing turns about its shoulder at the origin.
    private static let doveBody = "M88 22 L83 21 C82 15 75 13 70 17 C66 21 60 21 52 22 C40 23 30 25 24 27 L8 24 C4 27 4 33 8 35 L26 34 C34 41 46 42 58 40 C68 38 74 32 77 28 C80 25 84 24 88 22 Z"
    private static let doveWing = "M0 0 C2 -12 -8 -29 -26 -41 L-24 -35 L-31 -37 L-25 -30 L-31 -30 L-24 -24 L-29 -22 L-20 -17 C-14 -11 -8 -4 -4 3 Z"

    /// Lunar New Year: two red lanterns hanging from the top, swaying and glowing.
    private func lanterns() {
        let lanternRed = dark ? rgb(1.0, 0.3, 0.26) : rgb(0.85, 0.1, 0.1)
        let anchors: [(x: Double, length: Double)] = [(0.6, 0.3), (0.85, 0.46)]
        for (i, a) in anchors.enumerated() {
            let size = min(w * 0.24, h * 0.28)
            let length = max(h * a.length, 20)
            var c = ctx
            c.translateBy(x: w * a.x, y: 0)
            c.rotate(by: .degrees(sin(t * 1.2 + Double(i) * 1.9) * 6))
            let bodyY = length + size * 0.45
            // String and caps.
            var string = Path()
            string.move(to: .zero)
            string.addLine(to: pt(0, length))
            c.stroke(string, with: .color(gold), lineWidth: 0.8)
            // Glow behind the body, flickering a little like a flame.
            let flicker = 0.8 + 0.2 * sin(t * 7 + Double(i) * 3) * sin(t * 3.1 + Double(i))
            var g = c
            g.opacity = 0.45 * flicker
            g.fill(Path(ellipseIn: CGRect(x: -size, y: bodyY - size, width: size * 2, height: size * 2)),
                   with: .radialGradient(Gradient(colors: [gold, gold.opacity(0)]), center: pt(0, bodyY),
                                         startRadius: 0, endRadius: size))
            let body = CGRect(x: -size / 2, y: bodyY - size * 0.42, width: size, height: size * 0.84)
            c.fill(Path(ellipseIn: body), with: .color(lanternRed))
            // Ribs.
            var ribs = c
            ribs.opacity = 0.35
            ribs.stroke(Path(ellipseIn: body.insetBy(dx: size * 0.22, dy: 0)), with: .color(gold), lineWidth: 0.6)
            let cap = CGRect(x: -size * 0.22, y: 0, width: size * 0.44, height: max(1.5, size * 0.1))
            c.fill(Path(roundedRect: cap.offsetBy(dx: 0, dy: body.minY - cap.height * 0.6), cornerRadius: 0.8), with: .color(gold))
            c.fill(Path(roundedRect: cap.offsetBy(dx: 0, dy: body.maxY - cap.height * 0.4), cornerRadius: 0.8), with: .color(gold))
            // Tassel.
            let tasselTop = Double(body.maxY) + Double(cap.height) * 0.6
            let swing = sin(t * 1.6 + Double(i)) * 1.5
            var tassel = Path()
            for k in -1...1 {
                tassel.move(to: pt(Double(k) * 0.9, tasselTop))
                tassel.addLine(to: pt(Double(k) * 1.2 + swing, tasselTop + size * 0.5))
            }
            c.stroke(tassel, with: .color(gold), style: StrokeStyle(lineWidth: 0.7, lineCap: .round))
        }
    }

    /// Valentine's Day: hearts rising and swaying, beating faintly.
    private func hearts() {
        let palette = [red, dark ? rgb(1.0, 0.55, 0.72) : rgb(0.93, 0.36, 0.56)]
        drift(count: 3, up: true, period: 7, salt: 31) { x, y, s, sway, life, seed in
            let beat = 1 + 0.08 * max(0, sin(t * 6 + Double(seed)))
            symbol("heart.fill", palette[seed % 2], x: x + sway * 5, y: y,
                   size: (6 + 5 * s) * beat, angle: sway * 12, alpha: fade(life))
        }
    }

    /// Presidents' Day: red and blue stars twinkling in and out.
    private func twinklingStars() {
        for i in 0..<9 {
            let x = w * (0.08 + 0.84 * rnd(i, 41))
            let y = h * (0.3 + 0.62 * rnd(i, 42))
            let s = 4 + 5 * rnd(i, 43)
            let wave = sin(t * (0.9 + 0.8 * rnd(i, 44)) + rnd(i, 45) * 6.3)
            let alpha = 0.15 + 0.85 * pow(max(0, wave), 2)
            symbol("star.fill", i % 2 == 0 ? red : blue, x: x, y: y, size: s * (0.85 + 0.15 * alpha),
                   angle: wave * 8, alpha: alpha)
        }
    }

    /// St. Patrick's Day: shamrocks drifting down, turning slowly.
    private func shamrocks() {
        let palette = [green, dark ? rgb(0.6, 0.9, 0.45) : rgb(0.3, 0.68, 0.2)]
        drift(count: 3, up: false, period: 8, salt: 51) { x, y, s, sway, life, seed in
            let size = 4 + 3 * s
            var c = ctx
            c.opacity = fade(life)
            c.translateBy(x: x + sway * 7, y: y)
            c.rotate(by: .degrees(sway * 40 + 360 * rnd(seed, 9)))
            let color = palette[seed % 2]
            var image = c.resolve(Image(systemName: "heart.fill"))
            image.shading = .color(color)
            for k in 0..<3 {
                var leaf = c
                leaf.rotate(by: .degrees(Double(k) * 120))
                leaf.draw(image, in: CGRect(x: -size / 2, y: -size * 0.98, width: size, height: size))
            }
            var stem = Path()
            stem.move(to: .zero)
            stem.addQuadCurve(to: pt(size * 0.4, size * 1.15), control: pt(size * 0.05, size * 0.75))
            c.stroke(stem, with: .color(color), style: StrokeStyle(lineWidth: 1, lineCap: .round))
        }
    }

    /// Easter: a rabbit sitting near the bottom, twitching its ears and nose, and now and
    /// then hopping a little way along, turning to face where it's going.
    private func bunny() {
        let k = min(h * 0.5, w * 0.62, 34) / 86
        // Every few seconds it may hop to a new spot in the left two thirds of the cell.
        let step = 5.5
        let n = Int(floor(t / step))
        let q = t / step - floor(t / step)
        func spot(_ i: Int) -> Double { w * 0.08 + (w * 0.6 - 80 * k) * rnd(i, 211) }
        let from = spot(n - 1), to = spot(n)
        let hopT = min(1, q / 0.12)
        let eased = hopT * hopT * (3 - 2 * hopT)
        let x = from + (to - from) * eased
        let lift = sin(hopT * .pi) * 7 * k * (abs(to - from) > 1 ? 1 : 0)
        let facingLeft = to < from - 0.5 ? true : (to > from + 0.5 ? false : rnd(n, 212) < 0.3)
        // Small twitches between hops.
        let earTwitch = pow(max(0, sin(t * 1.7 + 1)), 12) * 9
        let nose = sin(t * 14) * (sin(t * 0.9) > 0.3 ? 0.5 : 0)
        let breathe = 1 + 0.012 * sin(t * 3)

        let top = dark ? rgb(0.82, 0.72, 0.62) : rgb(0.71, 0.6, 0.51)
        let bottom = dark ? rgb(0.64, 0.53, 0.43) : rgb(0.54, 0.44, 0.35)
        let farEar = dark ? rgb(0.68, 0.57, 0.47) : rgb(0.61, 0.51, 0.41)
        let nearEar = dark ? rgb(0.74, 0.63, 0.53) : rgb(0.65, 0.55, 0.45)
        var c = ctx
        c.translateBy(x: x + 40 * k, y: h - 2 - lift)
        c.scaleBy(x: facingLeft ? -k : k, y: k * breathe)
        c.translateBy(x: -44, y: -80)
        var ear = c
        ear.translateBy(x: 60, y: 22)
        ear.rotate(by: .degrees(-earTwitch * 0.5))
        ear.translateBy(x: -60, y: -22)
        ear.fill(svg(Self.bunnyFarEar), with: .color(farEar))
        c.fill(svg(Self.bunnyBody), with: .linearGradient(Gradient(colors: [top, bottom]),
                                                            startPoint: pt(0, 20), endPoint: pt(0, 80)))
        var haunch = c
        haunch.opacity = 0.5
        haunch.fill(Path(ellipseIn: CGRect(x: 12, y: 47, width: 36, height: 30)), with: .color(top))
        c.fill(Path(ellipseIn: CGRect(x: 3, y: 54, width: 12, height: 12)), with: .color(rgb(0.95, 0.93, 0.9)))
        c.fill(svg(Self.bunnyFoot), with: .color(bottom))
        var near = c
        near.translateBy(x: 65, y: 23)
        near.rotate(by: .degrees(earTwitch))
        near.translateBy(x: -65, y: -23)
        near.fill(svg(Self.bunnyNearEar), with: .color(nearEar))
        near.fill(svg(Self.bunnyInnerEar), with: .color(rgb(0.89, 0.71, 0.68)))
        c.fill(Path(ellipseIn: CGRect(x: 70, y: 28, width: 4, height: 4)), with: .color(rgb(0.16, 0.11, 0.08)))
        c.fill(Path(ellipseIn: CGRect(x: 72, y: 28.8, width: 1.2, height: 1.2)), with: .color(.white))
        c.fill(Path(ellipseIn: CGRect(x: 80.3, y: 33.8 + nose, width: 2.4, height: 2.4)), with: .color(rgb(0.83, 0.56, 0.54)))
    }

    /// A rabbit sitting, facing right, about 80 wide and 86 tall, its feet on y = 80.
    private static let bunnyBody = "M20 78 C8 78 4 66 8 56 C12 44 24 38 36 38 C42 38 48 34 52 30 C54 24 60 20 68 21 C76 22 82 28 82 34 C82 38 79 40 76 41 C72 44 68 46 64 48 C66 56 66 66 62 72 L66 76 C68 78 66 80 62 80 L24 80 C22 80 21 79 20 78 Z"
    private static let bunnyFarEar = "M58 22 C56 10 58 0 62 -6 C64 -2 64 10 62 22 Z"
    private static let bunnyNearEar = "M62 24 C58 12 58 2 64 -6 C68 0 70 12 67 24 Z"
    private static let bunnyInnerEar = "M63.5 20 C61 12 61 4 64.5 -2 C66.5 3 67 12 65.5 20 Z"
    private static let bunnyFoot = "M54 72 C56 76 60 79 70 79 C72 79 72 77 70 76 L60 74 Z"

    /// Mother's Day: three tulips on curved stems with long leaves, swaying from the bottom.
    private func tulips() {
        let pink = (dark ? rgb(0.95, 0.42, 0.56) : rgb(0.83, 0.23, 0.36), dark ? rgb(1.0, 0.6, 0.72) : rgb(0.94, 0.42, 0.53), dark ? rgb(0.82, 0.3, 0.44) : rgb(0.71, 0.16, 0.28))
        let yellow = (dark ? rgb(1.0, 0.8, 0.3) : rgb(0.95, 0.7, 0.12), dark ? rgb(1.0, 0.9, 0.55) : rgb(1.0, 0.84, 0.35), dark ? rgb(0.9, 0.66, 0.2) : rgb(0.85, 0.56, 0.06))
        let coral = (dark ? rgb(1.0, 0.52, 0.4) : rgb(0.93, 0.38, 0.25), dark ? rgb(1.0, 0.68, 0.55) : rgb(0.98, 0.55, 0.42), dark ? rgb(0.88, 0.4, 0.3) : rgb(0.78, 0.26, 0.16))
        let leafColor = dark ? rgb(0.42, 0.68, 0.36) : rgb(0.31, 0.54, 0.24)
        let colors = [pink, yellow, coral]
        for (i, fx) in [0.24, 0.5, 0.76].enumerated() {
            let k = min(h * (0.44 + 0.1 * rnd(i, 221)), w * 0.7) / 86
            var c = ctx
            c.translateBy(x: w * fx, y: h)
            c.rotate(by: .degrees(sin(t * 1.0 + Double(i) * 1.4) * 4))
            c.scaleBy(x: i == 1 ? -k : k, y: k)
            c.fill(svg(Self.tulipLeaf), with: .color(leafColor))
            c.stroke(svg(Self.tulipStem), with: .color(leafColor), lineWidth: 2)
            let (back, light, darkSide) = colors[i]
            c.fill(svg(Self.tulipBack), with: .color(back))
            c.fill(svg(Self.tulipLeft), with: .color(light))
            c.fill(svg(Self.tulipRight), with: .color(darkSide))
        }
    }

    /// A tulip about 86 tall, its stem rising from the origin.
    private static let tulipLeaf = "M-1 0 C-14 -10 -18 -30 -12 -46 C-8 -30 -4 -16 0 -6 Z"
    private static let tulipStem = "M0 0 C1 -20 -1 -40 1 -58"
    private static let tulipBack = "M1 -56 C-9 -58 -11 -70 -8 -80 L-4 -74 L1 -84 L6 -74 L10 -80 C13 -70 11 -58 1 -56 Z"
    private static let tulipLeft = "M1 -56 C-6 -58 -7 -70 -4 -78 C0 -74 2 -66 1 -56 Z"
    private static let tulipRight = "M1 -56 C8 -58 10 -68 9 -78 C5 -72 3 -64 1 -56 Z"

    /// Memorial Day: red poppies, open, on thin wavy stems, swaying from the bottom.
    private func poppies() {
        let deep = dark ? rgb(0.85, 0.16, 0.18) : rgb(0.66, 0.06, 0.1)
        let back = dark ? rgb(0.92, 0.2, 0.2) : rgb(0.72, 0.08, 0.1)
        let front = dark ? rgb(1.0, 0.32, 0.3) : rgb(0.89, 0.15, 0.16)
        let front2 = dark ? rgb(0.98, 0.26, 0.26) : rgb(0.85, 0.12, 0.14)
        let stem = dark ? rgb(0.45, 0.68, 0.4) : rgb(0.37, 0.54, 0.29)
        for (i, fx) in [0.22, 0.52, 0.8].enumerated() {
            let k = min(h * (0.4 + 0.14 * rnd(i, 231)), w * 0.62) / 92
            var c = ctx
            c.translateBy(x: w * fx, y: h)
            c.rotate(by: .degrees(sin(t * 0.95 + Double(i) * 1.7) * 5))
            c.scaleBy(x: i == 1 ? -k : k, y: k)
            c.stroke(svg(Self.poppyStem), with: .color(stem), lineWidth: 1.6)
            c.fill(svg(Self.poppyBackRight), with: .color(deep))
            c.fill(svg(Self.poppyBackLeft), with: .color(back))
            c.fill(svg(Self.poppyFrontLeft), with: .color(front))
            c.fill(svg(Self.poppyFrontRight), with: .color(front2))
            c.fill(Path(ellipseIn: CGRect(x: -5, y: -73.4, width: 10, height: 6.8)), with: .color(rgb(0.1, 0.05, 0.05)))
            c.fill(Path(ellipseIn: CGRect(x: -2.6, y: -73, width: 5.2, height: 4)), with: .color(dark ? rgb(0.55, 0.65, 0.35) : rgb(0.42, 0.48, 0.27)))
        }
    }

    /// An open poppy about 92 tall, its stem rising from the origin.
    private static let poppyStem = "M0 0 C3 -20 -3 -40 0 -64"
    private static let poppyBackRight = "M0 -66 C-6 -84 8 -92 14 -82 C20 -74 14 -64 0 -66 Z"
    private static let poppyBackLeft = "M0 -66 C6 -84 -8 -92 -14 -82 C-20 -74 -14 -64 0 -66 Z"
    private static let poppyFrontLeft = "M0 -64 C-4 -60 -18 -58 -20 -68 C-22 -76 -12 -78 -2 -72 Z"
    private static let poppyFrontRight = "M0 -64 C4 -60 18 -58 20 -68 C22 -76 12 -78 2 -72 Z"

    /// Labor Day: a line of red, white and blue pennants fluttering across the cell.
    private func bunting() {
        let y0 = h * 0.52
        let sag = min(h * 0.12, 9)
        let p0 = (x: -2.0, y: y0), p2 = (x: w + 2, y: y0), ctl = (x: w / 2, y: y0 + sag * 2)
        func onRope(_ u: Double) -> (x: Double, y: Double) {
            let a = (1 - u) * (1 - u), b = 2 * u * (1 - u), d = u * u
            return (a * p0.x + b * ctl.x + d * p2.x, a * p0.y + b * ctl.y + d * p2.y)
        }
        var rope = Path()
        rope.move(to: pt(p0.x, p0.y))
        rope.addQuadCurve(to: pt(p2.x, p2.y), control: pt(ctl.x, ctl.y))
        ctx.stroke(rope, with: .color(silver), lineWidth: 0.7)
        let palette = [red, silver, blue]
        let count = 5
        let pw = w / Double(count) * 0.72
        for i in 0..<count {
            let at = onRope((Double(i) + 0.5) / Double(count))
            var c = ctx
            c.translateBy(x: at.x, y: at.y)
            c.rotate(by: .degrees(sin(t * 2.2 + Double(i) * 0.9) * 9))
            var flag = Path()
            flag.move(to: pt(-pw / 2, 0))
            flag.addLine(to: pt(pw / 2, 0))
            flag.addLine(to: pt(0, pw * 1.25))
            flag.closeSubpath()
            c.fill(flag, with: .color(palette[i % palette.count]))
        }
    }

    /// Halloween: a jack-o'-lantern flickering in the corner and bats flapping past.
    private func halloween() {
        // Pumpkin.
        // Sits above the bottom 22pt, where the week below's cloud tops reach up.
        let ground = h - 22
        let s = min(w * 0.38, max(10, (ground - 20) / 0.98))
        let px = w * 0.7, py = ground - s * 0.42
        let flicker = 0.7 + 0.18 * sin(t * 9) + 0.12 * sin(t * 23.7)
        glow(px, py, radius: s * 1.05, orange, alpha: 0.35 * flicker)
        let rind = dark ? rgb(1.0, 0.55, 0.15) : rgb(0.93, 0.48, 0.08)
        let shade = dark ? rgb(0.85, 0.4, 0.08) : rgb(0.8, 0.36, 0.05)
        for dx in [-0.22, 0.22] {
            ctx.fill(Path(ellipseIn: CGRect(x: px + s * dx - s * 0.32, y: py - s * 0.4, width: s * 0.64, height: s * 0.8)),
                     with: .color(shade))
        }
        ctx.fill(Path(ellipseIn: CGRect(x: px - s * 0.34, y: py - s * 0.42, width: s * 0.68, height: s * 0.84)),
                 with: .color(rind))
        ctx.fill(Path(roundedRect: CGRect(x: px - s * 0.05, y: py - s * 0.56, width: s * 0.1, height: s * 0.18), cornerRadius: 1),
                 with: .color(dark ? rgb(0.5, 0.65, 0.3) : rgb(0.35, 0.45, 0.15)))
        // Face, lit from inside.
        let lit = dark ? rgb(1.0, 0.92, 0.5) : rgb(1.0, 0.86, 0.3)
        var face = Path()
        for side in [-1.0, 1.0] {
            face.move(to: pt(px + side * s * 0.2, py - s * 0.18))
            face.addLine(to: pt(px + side * s * 0.08, py - s * 0.02))
            face.addLine(to: pt(px + side * s * 0.26, py - s * 0.02))
            face.closeSubpath()
        }
        face.move(to: pt(px - s * 0.24, py + s * 0.1))
        let teeth = 6
        for k in 1...teeth {
            let fx = px - s * 0.24 + s * 0.48 * Double(k) / Double(teeth)
            face.addLine(to: pt(fx, py + s * (k % 2 == 0 ? 0.1 : 0.17)))
        }
        face.addQuadCurve(to: pt(px - s * 0.24, py + s * 0.1), control: pt(px, py + s * 0.38))
        var f = ctx
        f.opacity = flicker
        f.fill(face, with: .color(lit))

        // Bats.
        let batColor = dark ? rgb(0.72, 0.6, 0.88) : rgb(0.24, 0.16, 0.3)
        for i in 0..<3 {
            let period = 6.5 + 2.5 * rnd(i, 81)
            let local = t / period + rnd(i, 82)
            let p = local - floor(local)
            let pass = Int(floor(local))
            let span = 5.5 + 2 * rnd(i, 83)
            let leftward = rnd(pass * 3 + i, 84) < 0.5
            let x = leftward ? w + span - (w + span * 2) * p : -span + (w + span * 2) * p
            let y = h * (0.3 + 0.3 * rnd(pass * 3 + i, 85)) + sin(p * 4 * .pi) * 4
            let flap = sin(t * 16 + Double(i) * 2)
            var c = ctx
            c.opacity = fade(p, 0.1)
            c.translateBy(x: x, y: y)
            c.fill(bat(span: span, flap: flap), with: .color(batColor))
        }
    }

    /// A bat facing the viewer, wings from fully up (flap 1) to down (-1).
    private func bat(span s: Double, flap: Double) -> Path {
        var p = Path()
        let lift = -s * 0.45 * flap
        for side in [-1.0, 1.0] {
            p.move(to: pt(0, -s * 0.05))
            p.addLine(to: pt(side * s * 0.45, lift - s * 0.12))
            p.addLine(to: pt(side * s, lift * 0.7))
            p.addQuadCurve(to: pt(side * s * 0.66, lift * 0.45 + s * 0.12), control: pt(side * s * 0.86, lift * 0.55 + s * 0.02))
            p.addQuadCurve(to: pt(side * s * 0.33, lift * 0.25 + s * 0.12), control: pt(side * s * 0.5, lift * 0.3 + s * 0.02))
            p.addQuadCurve(to: pt(0, s * 0.18), control: pt(side * s * 0.15, s * 0.06))
            p.closeSubpath()
        }
        p.addEllipse(in: CGRect(x: -s * 0.14, y: -s * 0.22, width: s * 0.28, height: s * 0.44))
        // Ears.
        for side in [-1.0, 1.0] {
            p.move(to: pt(side * s * 0.04, -s * 0.18))
            p.addLine(to: pt(side * s * 0.12, -s * 0.34))
            p.addLine(to: pt(side * s * 0.13, -s * 0.14))
            p.closeSubpath()
        }
        return p
    }

    /// Thanksgiving: maple and elm leaves tumbling down, flipping as they turn, each shaded
    /// from one autumn color to another with darker veins.
    private func leaves() {
        let palette = dark
            ? [rgb(1.0, 0.55, 0.2), rgb(0.95, 0.32, 0.2), rgb(1.0, 0.78, 0.3), rgb(0.82, 0.5, 0.28)]
            : [rgb(0.9, 0.42, 0.1), rgb(0.76, 0.18, 0.1), rgb(0.88, 0.6, 0.1), rgb(0.62, 0.36, 0.16)]
        drift(count: 5, up: false, period: 8, salt: 91) { x, y, s, sway, life, seed in
            let maple = seed % 3 != 0
            let size = 9 + 5 * s
            let k = size / 64
            let a = palette[seed % palette.count]
            let b = palette[(seed / 3 + 1) % palette.count]
            var c = ctx
            c.opacity = fade(life, 0.12)
            c.translateBy(x: x + sway * 10, y: y)
            c.rotate(by: .degrees(sway * 50 + 360 * rnd(seed, 7) + t * 25 * (seed % 2 == 0 ? 1 : -1)))
            // The flip: squash one way as the leaf turns edge-on.
            let turn = cos(t * (1.2 + rnd(seed, 8)) + Double(seed))
            c.scaleBy(x: k * (0.25 + 0.75 * abs(turn)), y: k)
            let shape = svg(maple ? Self.mapleLeaf : Self.elmLeaf)
            c.fill(shape, with: .linearGradient(Gradient(colors: [a, b]), startPoint: pt(0, -30), endPoint: pt(0, 30)))
            var veins = c
            veins.opacity = 0.45
            veins.stroke(svg(maple ? Self.mapleVeins : Self.elmVeins), with: .color(rgb(0.35, 0.15, 0.05)), lineWidth: 1.2)
        }
    }

    /// Leaves about 64 tall, centered on the origin, stems down.
    private static let mapleLeaf = "M0 30 L-1 18 C-8 22 -14 22 -22 20 L-19 14 L-30 4 L-25 2 L-28 -8 L-19 -6 L-17 -11 L-9 -3 L-11 -20 L-5 -17 L0 -30 L5 -17 L11 -20 L9 -3 L17 -11 L19 -6 L28 -8 L25 2 L30 4 L19 14 L22 20 C14 22 8 22 1 18 L1 30 Z"
    private static let mapleVeins = "M0 20 L0 -26 M0 16 L-22 -4 M0 16 L22 -4 M0 18 L-16 16 M0 18 L16 16"
    private static let elmLeaf = "M0 34 L0 26 C-8 25 -14 18 -15 8 L-13 7 L-16 3 L-14 1 L-16 -4 L-13 -5 L-14 -11 L-11 -11 L-11 -17 L-8 -17 L-7 -23 L-4 -23 L0 -32 L4 -23 L7 -23 L8 -17 L11 -17 L11 -11 L14 -11 L13 -5 L16 -4 L14 1 L16 3 L13 7 L15 8 C14 18 8 25 1 26 L1 34 Z"
    private static let elmVeins = "M0.5 26 L0.5 -28 M0.5 18 L-11 8 M0.5 18 L11 8 M0.5 8 L-13 -3 M0.5 8 L13 -3 M0.5 -2 L-11 -12 M0.5 -2 L11 -12 M0.5 -12 L-7 -19 M0.5 -12 L7 -19"

    /// Father's Day: a fishing bobber riding on still water, bobbing, with the odd nibble
    /// that dips it and sends out rings.
    private func fishing() {
        let water = h - 24 > 26 ? h - 24 : h * 0.62
        let bx = w * 0.62
        let r = min(w * 0.06, 3.6)
        let cycle = 4.5
        let n = Int(floor(t / cycle))
        let q = t / cycle - floor(t / cycle)
        let nibbled = rnd(n, 241) < 0.55
        let nibble = nibbled && q < 0.25 ? sin(q / 0.25 * .pi) : 0
        let bob = sin(t * 1.6) * 0.6 + nibble * r * 0.9
        let by = water + bob
        let ripple = dark ? rgb(0.6, 0.75, 0.95) : rgb(0.35, 0.5, 0.72)
        // Rings: a slow one always, and a quick one after each nibble.
        let rings: [(age: Double, alpha: Double)] = [
            ((t / 3.2).truncatingRemainder(dividingBy: 1), 0.5),
            (q / 0.6, nibbled ? 0.9 : 0),
        ]
        for ring in rings where ring.age < 1 && ring.alpha > 0 {
            let age = ring.age
            let rx = r * 1.4 + age * r * 4.5
            var c = ctx
            c.opacity = ring.alpha * (1 - age)
            c.stroke(Path(ellipseIn: CGRect(x: bx - rx, y: water - rx * 0.22, width: rx * 2, height: rx * 0.44)),
                     with: .color(ripple), lineWidth: 0.7)
        }
        // A faint waterline either side.
        var surface = Path()
        surface.move(to: pt(bx - r * 7, water))
        surface.addLine(to: pt(bx - r * 2.2, water))
        surface.move(to: pt(bx + r * 2.2, water))
        surface.addLine(to: pt(bx + r * 7, water))
        var sc = ctx
        sc.opacity = 0.35
        sc.stroke(surface, with: .color(ripple), lineWidth: 0.6)
        // The line, slack, up and out of the cell's top right.
        var fishingLine = Path()
        fishingLine.move(to: pt(bx, by - r * 2))
        fishingLine.addQuadCurve(to: pt(w + 2, -2), control: pt(bx + (w - bx) * 0.2, h * 0.15))
        var lc = ctx
        lc.opacity = 0.5
        lc.stroke(fishingLine, with: .color(silver), lineWidth: 0.5)
        // Bobber: red top, white bottom (below the waterline it's hidden).
        var c = ctx
        c.clip(to: Path(CGRect(x: bx - r * 3, y: -100, width: r * 6, height: water + 100 + r * 0.35)))
        c.fill(Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2)), with: .color(dark ? rgb(0.95, 0.95, 0.95) : rgb(0.82, 0.84, 0.88)))
        var top = c
        top.clip(to: Path(CGRect(x: bx - r * 2, y: by - r * 2, width: r * 4, height: r * 2)))
        top.fill(Path(ellipseIn: CGRect(x: bx - r, y: by - r, width: r * 2, height: r * 2)), with: .color(red))
        c.fill(Path(CGRect(x: bx - 0.4, y: by - r * 2, width: 0.8, height: r)), with: .color(red))
    }

    /// Hanukkah: a menorah along the bottom with that night's candles lit, right to left,
    /// plus the shamash in the middle. Flames flicker and glow.
    private func menorah(night: Int) {
        // Small: about two fifths of the cell's width.
        let width = min(w * 0.4, h * 0.6, 24)
        let spacing = width / 8
        // Right side, above the bottom 22pt where the week below's cloud tops reach up,
        // but never so high its flames leave the cell.
        let cx = w - width / 2 - 4
        let baseY = max(h - 24, width * 0.8 + 4)
        let armY = baseY - width * 0.42
        let metal = dark ? rgb(0.62, 0.74, 1.0) : rgb(0.22, 0.38, 0.75)
        let lw = max(0.6, spacing * 0.2)
        // Stand, foot and arms.
        line(pt(cx, baseY), pt(cx, armY), metal, width: lw)
        let footH = max(1.1, spacing * 0.45)
        ctx.fill(Path(roundedRect: CGRect(x: cx - width * 0.16, y: baseY - footH / 2, width: width * 0.32, height: footH), cornerRadius: footH / 2),
                 with: .color(metal))
        var arms = Path()
        for k in 1...4 {
            let dx = spacing * Double(k)
            arms.move(to: pt(cx - dx, armY))
            arms.addQuadCurve(to: pt(cx + dx, armY), control: pt(cx, armY + dx * 1.5))
        }
        ctx.stroke(arms, with: .color(metal), lineWidth: lw)

        // Candles: which branches are lit tonight. Branches fill from the right.
        let order = [8, 7, 6, 5, 3, 2, 1, 0]
        var lit = Set(order.prefix(max(0, min(8, night))))
        lit.insert(4)
        let wax = [dark ? rgb(0.75, 0.85, 1.0) : rgb(0.45, 0.62, 0.95), dark ? rgb(0.95, 0.96, 1.0) : rgb(0.7, 0.78, 0.9)]
        let flameOuter = dark ? rgb(1.0, 0.62, 0.2) : rgb(0.98, 0.55, 0.1)
        let flameInner = dark ? rgb(1.0, 0.92, 0.55) : rgb(1.0, 0.82, 0.25)
        for j in 0..<9 {
            let x = cx + spacing * Double(j - 4)
            let shamash = j == 4
            let cupY = shamash ? armY - spacing * 0.6 : armY
            // Cup.
            let cupW = spacing * 0.55
            let cupH = max(0.7, spacing * 0.3)
            ctx.fill(Path(roundedRect: CGRect(x: x - cupW / 2, y: cupY - cupH * 0.75, width: cupW, height: cupH), cornerRadius: cupH / 2),
                     with: .color(metal))
            if shamash { line(pt(x, armY), pt(x, cupY), metal, width: lw) }
            guard lit.contains(j) else { continue }
            let candleW = max(0.8, spacing * 0.34)
            let candleH = spacing * 1.05
            let top = cupY - cupH * 0.75 - candleH
            ctx.fill(Path(CGRect(x: x - candleW / 2, y: top, width: candleW, height: candleH)), with: .color(wax[j % 2]))
            // Flame: a teardrop that stretches and leans with a quick flicker.
            let phase = Double(j) * 1.9
            let flick = 1 + 0.16 * sin(t * 11 + phase) + 0.09 * sin(t * 17.3 + phase * 1.7)
            let fh = max(1.8, spacing * 0.95) * flick
            let fw = max(0.6, spacing * 0.24)
            let lean = sin(t * 3.3 + phase) * fw * 0.35
            let fy = top - 0.25
            glow(x + lean * 0.5, fy - fh * 0.45, radius: fh * 1.3, flameOuter, alpha: 0.4 * flick)
            ctx.fill(teardrop(x: x, baseY: fy, width: fw, height: fh, lean: lean), with: .color(flameOuter))
            ctx.fill(teardrop(x: x, baseY: fy - fh * 0.08, width: fw * 0.55, height: fh * 0.58, lean: lean * 0.7),
                     with: .color(flameInner))
        }
    }

    private func teardrop(x: Double, baseY y: Double, width fw: Double, height fh: Double, lean: Double) -> Path {
        var p = Path()
        let tip = pt(x + lean, y - fh)
        p.move(to: tip)
        p.addCurve(to: pt(x, y), control1: pt(x + fw * 1.15 + lean * 0.4, y - fh * 0.45), control2: pt(x + fw * 0.95, y))
        p.addCurve(to: tip, control1: pt(x - fw * 0.95, y), control2: pt(x - fw * 1.15 + lean * 0.4, y - fh * 0.45))
        p.closeSubpath()
        return p
    }

    /// Christmas Eve: a star twinkling high in the cell.
    private func christmasEve() {
        let x = w * 0.78
        let y = max(min(h * 0.3, 34), 12)
        let pulse = 0.75 + 0.25 * sin(t * 2.1)
        glow(x, y, radius: min(w * 0.3, 18) * pulse, gold, alpha: 0.55)
        symbol("star.fill", gold, x: x, y: y, size: min(w * 0.2, 11) * (0.92 + 0.08 * pulse), angle: sin(t * 0.7) * 6)
        // Four thin rays that slowly turn.
        let ray = min(w * 0.22, 13) * pulse
        for k in 0..<4 {
            let a = Double(k) * .pi / 2 + t * 0.25
            line(pt(x + cos(a) * ray * 0.45, y + sin(a) * ray * 0.45), pt(x + cos(a) * ray, y + sin(a) * ray),
                 gold, width: 0.6, alpha: 0.6)
        }
    }

    /// Christmas: a string of colored pinpoint lights wrapped up the left edge, across the
    /// top and down the right edge. Bulbs point every which way, some out past the cell,
    /// each glowing softly and twinkling on its own.
    private func christmas() {
        let inset = 3.0
        let left = h - inset
        let top = w - inset * 2
        let total = left * 2 + top
        let spacing = 12.0
        func along(_ d: Double) -> (x: Double, y: Double, inX: Double, inY: Double) {
            if d < left { return (inset, h - d, 1, 0) }
            if d < left + top { return (inset + d - left, inset, 0, 1) }
            return (w - inset, inset + d - left - top, -1, 0)
        }
        var wire = Path()
        var d = 0.0
        while d <= total {
            let p = along(d)
            let sag = 1.4 * abs(sin(.pi * d / spacing))
            let q = pt(p.x + p.inX * sag, p.y + p.inY * sag)
            if d == 0 { wire.move(to: q) } else { wire.addLine(to: q) }
            d += 1
        }
        var wc = ctx
        wc.opacity = 0.75
        wc.stroke(wire, with: .color(dark ? rgb(0.35, 0.5, 0.37) : rgb(0.16, 0.36, 0.2)),
                  style: StrokeStyle(lineWidth: 0.6, lineJoin: .round))

        let bulbs = [dark ? rgb(1.0, 0.2, 0.22) : rgb(0.92, 0.08, 0.12),
                     dark ? rgb(1.0, 0.76, 0.15) : rgb(0.98, 0.66, 0.0),
                     dark ? rgb(0.2, 0.92, 0.38) : rgb(0.05, 0.7, 0.25),
                     dark ? rgb(0.3, 0.58, 1.0) : rgb(0.1, 0.38, 0.98),
                     dark ? rgb(1.0, 0.36, 0.8) : rgb(0.92, 0.18, 0.6)]
        let count = Int(total / spacing)
        let sparkleStep = floor(t * 2)
        let sparklePhase = t * 2 - sparkleStep
        for i in 1..<max(2, count) {
            let p = along(Double(i) * spacing)
            let color = bulbs[i % bulbs.count]
            let breathe = 0.5 + 0.5 * sin(t * (1.1 + 1.2 * rnd(i, 111)) + rnd(i, 112) * 6.3)
            let sparkle = rnd(i * 7919 + Int(sparkleStep), 113) < 0.06 ? pow(1 - sparklePhase, 2) : 0
            let bright = min(1, 0.35 + 0.45 * breathe + sparkle * 0.6)
            // Each bulb points its own way off the wire: mostly inward, some along it, some out.
            let inward = atan2(p.inY, p.inX)
            let angle = inward + (rnd(i, 114) - 0.5) * 3.6
            let bx = p.x + cos(angle) * 2.6
            let by = p.y + sin(angle) * 2.6
            glow(bx, by, radius: 2.4 + 1.6 * bright, color, alpha: 0.7 * bright)
            var c = ctx
            c.translateBy(x: p.x, y: p.y)
            c.rotate(by: .radians(angle - .pi / 2))
            c.fill(Path(CGRect(x: -0.6, y: 0, width: 1.2, height: 1.0)), with: .color(dark ? rgb(0.3, 0.4, 0.3) : rgb(0.2, 0.3, 0.22)))
            var bulb = c
            bulb.opacity = 0.75 + 0.25 * bright
            bulb.fill(Path(ellipseIn: CGRect(x: -0.95, y: 0.9, width: 1.9, height: 2.8)), with: .color(color))
            var core = c
            core.opacity = max(0, bright - 0.6) * 2
            core.fill(Path(ellipseIn: CGRect(x: -0.45, y: 1.7, width: 0.9, height: 1.1)), with: .color(.white))
        }
    }
}
