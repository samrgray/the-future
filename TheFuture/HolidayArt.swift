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
        // Rendered in 3D and lit by shaders: shown at full strength.
        case .christmas, .hanukkah, .christmasEve, .halloween, .lunarNewYear, .valentines,
             .stPatricks, .mothersDay, .memorialDay, .fathersDay, .independenceDay, .laborDay, .thanksgiving,
             .newYearsEve, .juneteenth, .presidentsDay, .mlkDay, .easter: return 1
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
        case .newYearsEve: glowFireworks([rgb(1, 0.78, 0.3), rgb(1, 0.95, 0.8), rgb(1, 0.65, 0.2)])
        case .mlkDay: doveFlight()
        case .lunarNewYear: lanterns()
        case .valentines: hearts()
        case .presidentsDay: wavingFlag()
        case .stPatricks: shamrockSprites()
        case .easter: rabbitSprite()
        case .mothersDay: flowerSprites([("HolidayTulipPink", 0.6, 0.26), ("HolidayTulipYellow", 0.74, 0.31), ("HolidayTulipRed", 0.88, 0.24)], aspect: 0.4)
        case .fathersDay: greetingCard()
        case .memorialDay: flowerSprites([("HolidayPoppy", 0.6, 0.24), ("HolidayPoppy", 0.75, 0.29), ("HolidayPoppy", 0.9, 0.22)], aspect: 0.65)
        case .juneteenth: glowFireworks([rgb(1, 0.2, 0.2), rgb(1, 0.75, 0.2), rgb(0.2, 0.85, 0.35)])
        case .independenceDay: glowFireworks([rgb(1, 0.2, 0.2), rgb(1, 1, 1), rgb(0.3, 0.5, 1)])
        case .laborDay: toolbox()
        case .halloween: halloween()
        case .thanksgiving: leafSprites()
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

    /// Lunar New Year: two red paper lanterns (a Blender render) hanging on strings from the
    /// top, swaying, each with a warm glow that flickers like a candle inside.
    private func lanterns() {
        let image = ctx.resolve(Image("HolidayLantern"))
        let string = dark ? rgb(0.9, 0.75, 0.35) : rgb(0.67, 0.47, 0.12)
        for (i, a) in [(x: 0.38, length: 0.5), (x: 0.74, length: 0.62)].enumerated() {
            let lw = min(w * 0.26, 15)
            let lh = lw / 0.625
            let hx = w * a.x
            let length = max(h * a.length - lh * 0.3, 8)
            let swing = sin(t * 1.2 + Double(i) * 1.9) * 0.1
            var c = ctx
            c.translateBy(x: hx, y: 0)
            c.rotate(by: .radians(swing))
            var thread = Path()
            thread.move(to: .zero)
            thread.addLine(to: pt(0, length))
            var sc = c
            sc.opacity = 0.8
            sc.stroke(thread, with: .color(string), lineWidth: 0.5)
            c.draw(image, in: CGRect(x: -lw / 2, y: length, width: lw, height: lh))
            // The glow follows the lantern's body as it swings.
            let by = length + 0.438 * lh
            let gx = hx - sin(swing) * by
            let gy = cos(swing) * by
            let flicker = 0.75 + 0.25 * sin(t * 5 + Double(i) * 3) * sin(t * 2.1 + Double(i))
            let r = lw * 0.75
            let shader = ShaderLibrary.holidayGlow(.float2(gx, gy), .float(r), .float(flicker * 0.8),
                                                   .color(rgb(1, 0.3, 0.08)), .float(dark ? 1 : 0))
            ctx.fill(Path(CGRect(x: gx - r * 2.2, y: gy - r * 2.2, width: r * 4.4, height: r * 4.4)), with: .shader(shader))
        }
    }

    /// Valentine's Day: glossy red hearts (a Blender render) drifting up and swaying, three at
    /// a time.
    private func hearts() {
        let image = ctx.resolve(Image("HolidayHeart"))
        drift(count: 3, up: true, period: 7, salt: 31) { x, y, s, sway, life, _ in
            let size = 8 + 4 * s
            var c = ctx
            c.opacity = fade(life)
            c.translateBy(x: x + sway * 4, y: y)
            c.rotate(by: .radians(sway * 0.18))
            let hh = size / 1.0345
            c.draw(image, in: CGRect(x: -size / 2, y: -hh / 2, width: size, height: hh))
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

    /// Halloween: a carved jack-o'-lantern (a Blender render) at the bottom right with light
    /// flickering in its eyes and mouth, and cobwebs in both top corners, a spider bobbing on
    /// a thread from the right one.
    private func halloween() {
        cobwebs()
        let pw = min(w * 0.44, 24)
        let ph = pw / 0.9502
        let x = w - pw - 3
        let y = h - ph - 2
        ctx.draw(ctx.resolve(Image("HolidayPumpkin")), in: CGRect(x: x, y: y, width: pw, height: ph))
        let flicker = 0.65 + 0.2 * sin(t * 9) + 0.15 * sin(t * 23.7 + 1)
        let face: [(Double, Double, Double)] = [(0.357, 0.389, 3), (0.643, 0.389, 3), (0.5, 0.489, 3), (0.5, 0.647, 5)]
        for (u, v, size) in face {
            let fx = x + u * pw
            let fy = y + v * ph
            let r = size * flicker
            let shader = ShaderLibrary.holidayGlow(.float2(fx, fy), .float(r), .float(flicker * 0.9),
                                                   .color(rgb(1, 0.7, 0.15)), .float(dark ? 1 : 0))
            ctx.fill(Path(CGRect(x: fx - r * 2.2, y: fy - r * 2.2, width: r * 4.4, height: r * 4.4)), with: .shader(shader))
        }
    }

    /// Cobwebs in the cell's top corners: spokes from the corner and sagging threads between
    /// them, stirring slightly in a breeze.
    private func cobwebs() {
        let reach = min(w * 0.42, 22)
        let thread = dark ? Color(red: 0.88, green: 0.88, blue: 0.92).opacity(0.5) : Color(red: 0.37, green: 0.37, blue: 0.41).opacity(0.5)
        for side in 0..<2 {
            let cx = side == 1 ? w : 0.0
            let dir = side == 1 ? -1.0 : 1.0
            let sway = sin(t * 0.8 + Double(side) * 2) * 0.6
            let spokes: [(dx: Double, dy: Double, len: Double)] = (0..<6).map { k -> (dx: Double, dy: Double, len: Double) in
                let a = Double(k) / 5 * .pi / 2
                return (cos(a) * dir, sin(a), reach * (0.82 + 0.18 * rnd(k + side * 9, 5)))
            }
            func at(_ k: Int, _ f: Double) -> CGPoint {
                let sp = spokes[k]
                return pt(cx + sp.dx * sp.len * f + sway * f * f, sp.dy * sp.len * f + sway * 0.5 * f * f)
            }
            var web = Path()
            for k in 0..<6 {
                web.move(to: pt(cx, 0))
                web.addLine(to: at(k, 1))
            }
            for f in [0.25, 0.42, 0.6, 0.78, 0.95] {
                for k in 0..<5 {
                    let a = at(k, f)
                    let b = at(k + 1, f)
                    let mx = (Double(a.x) + Double(b.x)) / 2
                    let my = (Double(a.y) + Double(b.y)) / 2
                    if k == 0 { web.move(to: a) }
                    web.addQuadCurve(to: b, control: pt(mx + (cx - mx) * 0.22, my - my * 0.22))
                }
            }
            ctx.stroke(web, with: .color(thread), lineWidth: 0.35)
            if side == 1 {
                // A small spider bobbing on its thread.
                let sx = w - reach * 0.45
                let drop = reach * 0.9 + sin(t * 1.1) * 3
                var line = Path()
                line.move(to: pt(sx, reach * 0.3))
                line.addLine(to: pt(sx, drop))
                for s2 in [-1.0, 1.0] {
                    for l in 0..<4 {
                        let ly = drop + 0.8 + Double(l) * 0.6
                        line.move(to: pt(sx + s2 * 0.8, ly))
                        line.addQuadCurve(to: pt(sx + s2 * 2.8, ly + 0.8),
                                          control: pt(sx + s2 * 2.2, ly - 1 + sin(t * 6 + Double(l)) * 0.2))
                    }
                }
                ctx.stroke(line, with: .color(thread), lineWidth: 0.35)
                let body = dark ? rgb(0.82, 0.82, 0.86) : rgb(0.16, 0.16, 0.18)
                var bc = ctx
                bc.opacity = 0.85
                bc.fill(Path(ellipseIn: CGRect(x: sx - 1.1, y: drop + 0.1, width: 2.2, height: 3.0)), with: .color(body))
            }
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

    /// Hanukkah: a brass menorah rendered in Blender (HolidayMenorah1-8, one per night,
    /// candles filling from the right plus the shamash), at the bottom right of the cell. A shader draws each flame, flickering and swaying.
    private func menorah(night: Int) {
        let n = max(1, min(8, night))
        let mw = min(w * 0.48, 28)
        let mh = mw / 0.8611
        let x = w - mw - 3
        let y = h - mh - 3
        let image = ctx.resolve(Image("HolidayMenorah\(n)"))
        ctx.draw(image, in: CGRect(x: x, y: y, width: mw, height: mh))
        // Wick tops in the render, as fractions of its width and height.
        let order = [8, 7, 6, 5, 3, 2, 1, 0]
        let lit = Set(order.prefix(n)).union([4])
        for j in lit.sorted() {
            let tx = x + (0.0553 + Double(j) * 0.111175) * mw
            let ty = y + (j == 4 ? 0.1127 : 0.2133) * mh
            let size = mw * 0.075
            let shader = ShaderLibrary.holidayFlame(.float2(tx, ty), .float(size), .float(t),
                                                    .float(Double(j) * 7.13), .float(dark ? 1 : 0))
            ctx.fill(Path(CGRect(x: tx - size * 3, y: ty - size * 4, width: size * 6, height: size * 6)), with: .shader(shader))
        }
    }

    /// Christmas Eve: Santa's bright red sack with white fur trim and a long gold cord (a
    /// Blender render), sitting at the
    /// bottom right and settling a little, as if just set down.
    private func christmasEve() {
        // A wrapped present (Blender render) at the bottom right.
        let sw = min(w * 0.42, 24)
        let sh = sw / 1.0714
        ctx.draw(ctx.resolve(Image("HolidayPresent")), in: CGRect(x: w - sw - 3, y: h - sh - 2, width: sw, height: sh))
    }

    /// Christmas: glass bulbs rendered in Blender (HolidayBulb*), on a wire wrapped up the left
    /// edge, across the top and down the right edge, pointing every which way and poking past
    /// the cell's sides. A shader gives each a colored glow and a hot pinpoint that breathe,
    /// with now and then a sparkle.
    // MARK: Blender renders (round 7)

    /// St. Patrick's Day: three rendered shamrocks drifting down, turning slowly.
    private func shamrockSprites() {
        let image = ctx.resolve(Image("HolidayShamrock"))
        drift(count: 3, up: false, period: 8, salt: 51) { x, y, s, sway, life, seed in
            let size = 9 + 4 * s
            var c = ctx
            c.opacity = fade(life, 0.15)
            c.translateBy(x: x + sway * 6, y: y)
            c.rotate(by: .radians(sway * 0.7 + rnd(seed, 9) * 6))
            let hh = size / 0.9651
            c.draw(image, in: CGRect(x: -size / 2, y: -hh / 2, width: size, height: hh))
        }
    }

    /// Thanksgiving: rendered maple leaves tumbling down, flipping as they turn.
    private func leafSprites() {
        let images = ["HolidayLeafOrange", "HolidayLeafRed", "HolidayLeafGold"].map { ctx.resolve(Image($0)) }
        drift(count: 5, up: false, period: 8, salt: 91) { x, y, s, sway, life, seed in
            let size = 9 + 5 * s
            var c = ctx
            c.opacity = fade(life, 0.12)
            c.translateBy(x: x + sway * 8, y: y)
            c.rotate(by: .radians(sway * 0.9 + rnd(seed, 7) * 6 + t * 0.4 * (seed % 2 == 0 ? 1 : -1)))
            c.scaleBy(x: 0.25 + 0.75 * abs(cos(t * (1.2 + rnd(seed, 8)) + Double(seed))), y: 1)
            let hh = size / 1.0934
            c.draw(images[seed % 3], in: CGRect(x: -size / 2, y: -hh / 2, width: size, height: hh))
        }
    }

    /// Mother's Day tulips and Memorial Day poppies: a small group of rendered flowers at
    /// the bottom right, swaying gently. Each entry is (image, x as a share of the width,
    /// height as a share of the cell's height).
    private func flowerSprites(_ list: [(String, Double, Double)], aspect: Double) {
        for (i, item) in list.enumerated() {
            let image = ctx.resolve(Image(item.0))
            let hh = min(h * item.2, item.2 * 90)
            let ww = hh * aspect
            var c = ctx
            c.translateBy(x: w * item.1, y: h)
            c.rotate(by: .radians(sin(t + Double(i) * 1.4) * 0.07))
            if i == 1 { c.scaleBy(x: -1, y: 1) }
            c.draw(image, in: CGRect(x: -ww / 2, y: -hh, width: ww, height: hh))
        }
    }

    /// Father's Day: a small dark blue greeting card with a red heart, standing open at the
    /// bottom left and breathing open and shut a touch.
    private func greetingCard() {
        let image = ctx.resolve(Image("HolidayCard"))
        let ch = min(h * 0.3, 21)
        let cw = ch * 0.7
        var c = ctx
        c.translateBy(x: 4, y: h - 2)
        c.scaleBy(x: 1 + 0.03 * sin(t * 1.1), y: 1)
        c.draw(image, in: CGRect(x: 0, y: -ch, width: cw, height: ch))
    }

    /// Labor Day: an open red toolbox, turned at an angle, with tools sticking out.
    private func toolbox() {
        let image = ctx.resolve(Image("HolidayToolbox"))
        let bw = min(w * 0.55, 32)
        let bh = bw / 1.0
        ctx.draw(image, in: CGRect(x: w - bw - 3, y: h - bh - 2, width: bw, height: bh))
    }

    /// July 4: rockets rise, burst into rings of glowing points that spread, droop and
    /// fade, in red, white and blue. Each point is lit by the glow shader.
    private func glowFireworks(_ palette: [Color]) {
        let period = 3.6
        let reach = min(w, h) * 0.34
        let darkFlag = Float(dark ? 1 : 0)
        func glow(_ x: Double, _ y: Double, _ r: Double, _ bright: Double, _ color: Color) {
            let shader = ShaderLibrary.holidayGlow(.float2(x, y), .float(r), .float(bright), .color(color), .float(darkFlag))
            ctx.fill(Path(CGRect(x: x - r * 2.2, y: y - r * 2.2, width: r * 4.4, height: r * 4.4)), with: .shader(shader))
        }
        for k in 0..<4 {
            let local = t / period + Double(k) / 4 + 0.13 * Double(k)
            let pass = Int(floor(local))
            let p = local - floor(local)
            let seed = pass * 7 + k * 101
            let cx = w * (0.2 + 0.6 * rnd(seed, 1))
            let cy = h * (0.3 + 0.35 * rnd(seed, 2))
            let color = palette[Int(rnd(seed, 3) * 3) % 3]
            if p < 0.2 {
                let q = p / 0.2
                glow(cx, h + 2 - (h + 2 - cy) * (1 - (1 - q) * (1 - q)), 1.6, 0.8, color)
            } else if p < 0.92 {
                let q = (p - 0.2) / 0.72
                let spread = 1 - pow(1 - q, 3)
                let alpha = pow(1 - q, 1.5)
                let rad = reach * (0.75 + 0.35 * rnd(seed, 4))
                let droop = rad * 0.4 * q * q
                let turn = rnd(seed, 5) * 6
                for i in 0..<12 {
                    let a = Double(i) / 12 * .pi * 2 + turn
                    let d = rad * spread * (0.85 + 0.3 * rnd(seed * 31 + i, 6))
                    glow(cx + cos(a) * d, cy + sin(a) * d + droop, 1.3 + 0.6 * alpha, alpha, color)
                }
            }
        }
    }

    /// Presidents' Day: a small American flag on a pole at the bottom left, waving (eight
    /// rendered frames of rippling cloth, looped).
    private func wavingFlag() {
        let frame = Int(floor(t * 9)) % 8
        let image = ctx.resolve(Image("HolidayFlag\(frame)"))
        let fh = min(h * 0.6, 40)
        let fw = fh * 0.6813
        ctx.draw(image, in: CGRect(x: 4, y: h - fh - 1, width: fw, height: fh))
    }

    /// MLK Day: a white dove carrying an olive branch (a 3D model, 24 rendered frames of
    /// wingbeat) rising from the bottom of the cell and flying up and across, one at a time.
    private func doveFlight() {
        let period = 9.0
        let loc = t / period
        let pass = Int(floor(loc))
        let q = loc - floor(loc)
        let dh = min(h * 0.42, 26)
        let dw = dh * 0.6308
        let x0 = w * (0.05 + 0.25 * rnd(pass, 71))
        let x1 = w * (0.6 + 0.35 * rnd(pass, 72))
        let x = x0 + (x1 - x0) * q
        let y = h + dh * 0.6 - (h + dh * 1.2) * q
        let frame = Int((t / 0.55).truncatingRemainder(dividingBy: 1) * 24) % 24
        let image = ctx.resolve(Image(String(format: "HolidayDove%02d", frame)))
        var c = ctx
        c.translateBy(x: x, y: y)
        c.rotate(by: .radians(0.3))
        c.draw(image, in: CGRect(x: -dw / 2, y: -dh / 2, width: dw, height: dh))
    }

    /// Easter: a realistic wild rabbit (a 3D model) sitting at the bottom right, hopping now
    /// and then.
    private func rabbitSprite() {
        let image = ctx.resolve(Image("HolidayRabbit"))
        let bh = min(h * 0.4, 26)
        let bw = bh * 1.0429
        let cycle = 5.0
        let n = Int(floor(t / cycle))
        let q = t / cycle - floor(t / cycle)
        let hop = rnd(n, 81) < 0.6 && q < 0.16 ? sin(q / 0.16 * .pi) : 0
        let land = q > 0.16 && q < 0.2 ? 0.05 : 0
        let squash = 1 + 0.06 * hop - land
        let x = w - bw - 4 - (rnd(n, 82) < 0.5 ? 0 : 3)
        var c = ctx
        c.translateBy(x: x + bw / 2, y: h - 1 - hop * 5)
        c.scaleBy(x: 1 / squash, y: squash)
        c.draw(image, in: CGRect(x: -bw / 2, y: -bh, width: bw, height: bh))
    }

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
        wc.opacity = 0.9
        wc.stroke(wire, with: .color(dark ? rgb(0.27, 0.43, 0.29) : rgb(0.12, 0.31, 0.16)),
                  style: StrokeStyle(lineWidth: 0.6, lineJoin: .round))

        let names = ["Red", "Gold", "Green", "Blue", "Pink"]
        let glows = [rgb(1, 0.15, 0.12), rgb(1, 0.62, 0.1), rgb(0.2, 1, 0.35), rgb(0.25, 0.5, 1), rgb(1, 0.3, 0.7)]
        let images = names.map { ctx.resolve(Image("HolidayBulb\($0)")) }
        let count = Int(total / spacing)
        let bw = 3.0
        let bh = 4.2 * 1.53
        for i in 1..<max(2, count) {
            let p = along(Double(i) * spacing)
            let breathe = 0.5 + 0.5 * sin(t * (1.1 + 1.2 * rnd(i, 111)) + rnd(i, 112) * 6.3)
            // Now and then a bulb swells brighter and fades back over ~3s.
            let period = 3.2
            let loc = t / period + rnd(i, 115)
            let slot = floor(loc)
            let q = loc - slot
            let swell = rnd(i * 7919 + Int(slot), 113) < 0.14 ? pow(sin(.pi * q), 2) : 0
            let bright = min(1, 0.35 + 0.4 * breathe + swell * 0.55)
            let angle = atan2(p.inY, p.inX) + (rnd(i, 114) - 0.5) * 3.6
            var c = ctx
            c.opacity = 0.8 + 0.2 * bright
            c.translateBy(x: p.x, y: p.y)
            c.rotate(by: .radians(angle - .pi / 2))
            c.draw(images[i % 5], in: CGRect(x: -bw / 2, y: 0, width: bw, height: bh))
            let cx = p.x + cos(angle) * bh * 0.62
            let cy = p.y + sin(angle) * bh * 0.62
            let r = 2.6 + 1.4 * bright
            let shader = ShaderLibrary.holidaySpike(.float2(cx, cy), .float(r), .float(bright),
                                                    .color(glows[i % 5]), .float(dark ? 1 : 0))
            let e = r * (1.4 + 2.2 * bright * bright) * 4
            ctx.fill(Path(CGRect(x: cx - e, y: cy - e, width: e * 2, height: e * 2)), with: .shader(shader))
        }
    }
}
