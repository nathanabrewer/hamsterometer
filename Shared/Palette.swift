import AppKit
import SwiftUI

/// Chart colors. Categorical slots are used in this fixed order (never
/// cycled) and validated for color-vision deficiency in both appearances;
/// status colors are reserved for states and always paired with an icon and
/// a label.
enum Palette {
    static let series1 = Color.dynamic(light: 0x257DE0, dark: 0x338CED) // blue
    static let series2 = Color.dynamic(light: 0xF47230, dark: 0xE76624) // orange
    static let series3 = Color.dynamic(light: 0x00B894, dark: 0x00A888) // aqua
    static let series4 = Color.dynamic(light: 0xF2A600, dark: 0xD28E05) // yellow

    static let good = Color(hex: 0x0AAC23)
    static let warning = Color(hex: 0xFBB315)
    static let serious = Color(hex: 0xF18A59)
    static let critical = Color(hex: 0xDC3C3D)

    static let surface = Color.dynamic(light: 0xFFFFFF, dark: 0x191919)
    static let grid = Color.dynamic(light: 0xE7E7E7, dark: 0x303030)
    static let baseline = Color.dynamic(light: 0xC2C2C2, dark: 0x474747)
    /// Unfilled part of a meter: neutral, so it never reads as a series.
    static let track = Color.dynamic(light: 0xEDEDED, dark: 0x2C2C2C)
    static let border = Color.dynamic(light: 0x0B0B0B, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.10)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua, .vibrantDark, .vibrantLight]).map {
                $0 == .darkAqua || $0 == .vibrantDark
            } ?? false
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// Single-hue sequential ramp for heatmaps (blue), interpolated in OKLab so
/// equal steps in load look like equal steps in color. Light mode runs
/// pale → deep; dark mode runs from near the surface up to bright, so in both
/// appearances "busy" is the high-contrast end.
enum HeatRamp {
    struct RGB: Equatable { var r: UInt8; var g: UInt8; var b: UInt8 }

    static let light = makeLUT(stops: [
        (0.00, 0xEEF4FC), (0.10, 0xCCE3FD), (0.30, 0x84B9F3),
        (0.55, 0x338CED), (0.80, 0x1B64BE), (1.00, 0x0E3D7E),
    ])

    static let dark = makeLUT(stops: [
        (0.00, 0x1D2128), (0.12, 0x0E3D7E), (0.35, 0x1B64BE),
        (0.60, 0x338CED), (0.85, 0x84B9F3), (1.00, 0xCCE3FD),
    ])

    static func color(_ value: Float, dark isDark: Bool) -> RGB {
        let lut = isDark ? dark : light
        let index = Int((max(0, min(1, value)) * 255).rounded())
        return lut[index]
    }

    private static func makeLUT(stops: [(Double, UInt32)]) -> [RGB] {
        let labs = stops.map { (position: $0.0, lab: OKLab(hex: $0.1)) }
        return (0..<256).map { i in
            let t = Double(i) / 255
            let upper = labs.firstIndex { $0.position >= t } ?? labs.count - 1
            let lower = max(0, upper - 1)
            let a = labs[lower], b = labs[upper]
            let f = b.position > a.position ? (t - a.position) / (b.position - a.position) : 0
            return a.lab.mixed(with: b.lab, f).rgb
        }
    }
}

struct OKLab {
    var l: Double, a: Double, b: Double

    init(l: Double, a: Double, b: Double) {
        self.l = l
        self.a = a
        self.b = b
    }

    init(hex: UInt32) {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let r = linear(Double((hex >> 16) & 0xFF) / 255)
        let g = linear(Double((hex >> 8) & 0xFF) / 255)
        let bl = linear(Double(hex & 0xFF) / 255)
        let lc = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl)
        let mc = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl)
        let sc = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl)
        l = 0.2104542553 * lc + 0.7936177850 * mc - 0.0040720468 * sc
        a = 1.9779984951 * lc - 2.4285922050 * mc + 0.4505937099 * sc
        b = 0.0259040371 * lc + 0.7827717662 * mc - 0.8086757660 * sc
    }

    func mixed(with other: OKLab, _ t: Double) -> OKLab {
        OKLab(l: l + (other.l - l) * t, a: a + (other.a - a) * t, b: b + (other.b - b) * t)
    }

    var rgb: HeatRamp.RGB {
        let lc = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let mc = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let sc = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        let r = 4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc
        let g = -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc
        let bl = -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc
        func encode(_ c: Double) -> UInt8 {
            let v = c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
            return UInt8(max(0, min(255, (v * 255).rounded())))
        }
        return HeatRamp.RGB(r: encode(r), g: encode(g), b: encode(bl))
    }
}

/// Status colors and symbols for memory pressure and thermal state.
enum StatusStyle {
    case good, warning, serious, critical

    var color: Color {
        switch self {
        case .good: Palette.good
        case .warning: Palette.warning
        case .serious: Palette.serious
        case .critical: Palette.critical
        }
    }

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .serious: "exclamationmark.triangle.fill"
        case .critical: "xmark.octagon.fill"
        }
    }
}
