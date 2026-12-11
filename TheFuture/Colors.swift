import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var value: UInt64 = 0x4285F4
        if s.count == 6 { Scanner(string: s).scanHexInt64(&value) }
        self.init(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    /// Black or white, whichever reads better on a background of this hex color.
    static func readableTextHex(on hex: String) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hex: hex).getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6 ? "#1d1d1d" : "#ffffff"
    }

    /// Hex string (#rrggbb) for this color, as sRGB.
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
    }

    /// Linear mix toward `other`. `amount` 0 keeps self, 1 gives other. Always opaque.
    func mixed(with other: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(
            red: r1 + (r2 - r1) * amount,
            green: g1 + (g2 - g1) * amount,
            blue: b1 + (b2 - b1) * amount,
            alpha: 1
        )
    }
}

extension Color {
    init(hex: String) {
        self.init(uiColor: UIColor(hex: hex))
    }

    /// Shifts a color toward the background it sits on rather than using
    /// transparency, so it stays opaque. Adapts to light and dark mode.
    static func faded(_ color: UIColor, by amount: CGFloat, toward background: UIColor = .systemBackground) -> Color {
        Color(uiColor: UIColor { traits in
            color.resolvedColor(with: traits).mixed(with: background.resolvedColor(with: traits), amount: amount)
        })
    }

    static func faded(_ color: Color, by amount: CGFloat) -> Color {
        faded(UIColor(color), by: amount)
    }

    /// A faint gray: label mixed almost all the way into the system background.
    private static let faintGray = UIColor { traits in
        UIColor.label.resolvedColor(with: traits)
            .mixed(with: UIColor.systemBackground.resolvedColor(with: traits), amount: 0.955)
    }
    /// Weekday cells, the same in every month: pure white in light mode, a
    /// very dark gray in dark mode.
    static let weekdayBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? faintGray.resolvedColor(with: traits) : .white
    })
    /// Saturday and Sunday cells: a light gray in light mode, pure black in dark mode.
    static let weekendBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? .black : faintGray.resolvedColor(with: traits)
    })
    /// The gap where a new month starts: darker than the day and weekend shades.
    static let monthGap = Color.faded(.label, by: 0.91)
    /// The bottom bar's solid background, a step off the day shades.
    static let bottomBar = Color(uiColor: .secondarySystemBackground)
    /// The bottom pane: solid white in light mode, the system's raised dark gray in dark mode.
    static let paneBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(hex: "#1C1C1E") : .white
    })
    static let gridLine = Color.faded(.label, by: 0.85)
    static let dimmedText = Color.faded(.label, by: 0.5)
    /// Side menu background: a step darker (light mode) or lighter (dark mode)
    /// than the day shades, so the menu reads as its own surface.
    static let menuBackground = Color.faded(.label, by: 0.9)
    static let menuDivider = Color.faded(.label, by: 0.8)
    /// Grouped rows in the side menu: white on the gray menu in light mode, a raised
    /// gray in dark mode.
    static let menuCard = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.label.resolvedColor(with: traits).mixed(with: .black, amount: 0.84)
            : .white
    })
    /// The day open in the pane: a translucent gray, so weather still shows through.
    static let selectedDay = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.16)
            : UIColor.black.withAlphaComponent(0.09)
    })
    /// Today's dot behind the date. System red adapts to dark mode.
    static let today = Color(uiColor: .systemRed)
}
