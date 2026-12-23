import SwiftUI
import CoreText
import UIKit

/// The four Studylantern themes, same names and colours as the website and the Android app, then the website's
/// experimental ones (colours in ExperimentalThemes).
enum PPTheme: String, CaseIterable, Identifiable {
    case light, ivory, midnight, plum
    case nixie, blueprint, chalk, festival, sumi, aizome
    case bojagi, dancheong, iznik, zellige, diwali, nouveau

    /// The ones the server stores and every device shares.
    static let standard: [PPTheme] = [.light, .ivory, .midnight, .plum]
    static let experimental: [PPTheme] = PPTheme.allCases.filter { $0.isExperimental }

    var isExperimental: Bool { !PPTheme.standard.contains(self) }
    var titles: PPFont.Titles { ExperimentalThemes.sheets[self]?.titles ?? .sans }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .light: return "Light"
        case .ivory: return "Ivory"
        case .midnight: return "Midnight"
        case .plum: return "Plum"
        default: return ExperimentalThemes.sheets[self]?.label ?? rawValue.capitalized
        }
    }

    var isDark: Bool { self == .midnight || self == .plum || (ExperimentalThemes.sheets[self]?.dark ?? false) }

    static func named(_ s: String?) -> PPTheme {
        s == "dark" ? .midnight : (PPTheme(rawValue: s ?? "") ?? .light)
    }
}

/// One accent option. `id` matches the value the website stores.
struct AccentOption: Identifiable {
    let id: String
    let label: String
    let color: Color
}

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }

    /// This colour painted over `base` at the given opacity, as one solid colour.
    func blended(over base: Color, opacity: Double) -> Color {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        UIColor(self).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(base).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = CGFloat(opacity)
        return Color(
            .sRGB,
            red: Double(r1 * t + r2 * (1 - t)),
            green: Double(g1 * t + g2 * (1 - t)),
            blue: Double(b1 * t + b2 * (1 - t)),
            opacity: 1
        )
    }
}

enum Accents {
    static func options(for theme: PPTheme) -> [AccentOption] {
        switch theme {
        case .light:
            return [
                AccentOption(id: "clay", label: "Clay", color: Color(hex: 0xC4410C)),
                AccentOption(id: "crimson", label: "Crimson", color: Color(hex: 0xB4233C)),
                AccentOption(id: "blue", label: "Blue", color: Color(hex: 0x2456C7)),
                AccentOption(id: "violet", label: "Violet", color: Color(hex: 0x6B3FC2)),
                AccentOption(id: "teal", label: "Teal", color: Color(hex: 0x0E7480)),
                AccentOption(id: "amber", label: "Amber", color: Color(hex: 0x8A5A00)),
            ]
        case .ivory:
            return [
                AccentOption(id: "clay", label: "Clay", color: Color(hex: 0xB4471B)),
                AccentOption(id: "crimson", label: "Crimson", color: Color(hex: 0xA3263A)),
                AccentOption(id: "blue", label: "Blue", color: Color(hex: 0x245BB8)),
                AccentOption(id: "violet", label: "Violet", color: Color(hex: 0x663DB0)),
                AccentOption(id: "teal", label: "Teal", color: Color(hex: 0x0B6B75)),
                AccentOption(id: "amber", label: "Amber", color: Color(hex: 0x7E5300)),
            ]
        case .midnight:
            return [
                AccentOption(id: "clay", label: "Ember", color: Color(hex: 0xF0894A)),
                AccentOption(id: "crimson", label: "Rose", color: Color(hex: 0xFF8FA3)),
                AccentOption(id: "blue", label: "Sky", color: Color(hex: 0x7FA8FF)),
                AccentOption(id: "violet", label: "Lilac", color: Color(hex: 0xB9A0FF)),
                AccentOption(id: "teal", label: "Mint", color: Color(hex: 0x4CC9C0)),
                AccentOption(id: "amber", label: "Gold", color: Color(hex: 0xE8C25A)),
            ]
        case .plum:
            return [
                AccentOption(id: "clay", label: "Apricot", color: Color(hex: 0xF4A27A)),
                AccentOption(id: "crimson", label: "Rose", color: Color(hex: 0xFF8FB0)),
                AccentOption(id: "blue", label: "Sky", color: Color(hex: 0x8DB0FF)),
                AccentOption(id: "violet", label: "Orchid", color: Color(hex: 0xD7A6FF)),
                AccentOption(id: "teal", label: "Mint", color: Color(hex: 0x5FD0C0)),
                AccentOption(id: "amber", label: "Gold", color: Color(hex: 0xEBC866)),
            ]
        default:
            // An experimental theme has its own accent.
            return [AccentOption(id: "clay", label: theme.label, color: Color(hex: ExperimentalThemes.sheets[theme]?.accent ?? 0xC4410C))]
        }
    }

    static func option(for theme: PPTheme, id: String?) -> AccentOption {
        let list = options(for: theme)
        return list.first(where: { $0.id == id }) ?? list[0]
    }
}

/// Colour tokens for one theme and accent. Views read it with `@Environment(\.pp)`.
struct Palette {
    let bg: Color
    let surface2: Color
    let paper: Color
    let line: Color
    let line2: Color
    let ink: Color
    let ink2: Color
    let muted: Color
    let primary: Color
    let onPrimary: Color
    let ok: Color
    let okSoft: Color
    let warn: Color
    let warnSoft: Color
    let bad: Color
    let badSoft: Color
    let accent: Color
    let accentSoft: Color
    let onAccent: Color
    let brandFold: Color
    let tintBlue: Color
    let tintViolet: Color
    let tintOrange: Color
    let dark: Bool
    /// An experimental theme's page background (Resources/Art), and how much of its top edge is ornament.
    var backdrop = ""
    var topStrip: CGFloat = 0

    static func build(_ theme: PPTheme, accent: Color) -> Palette {
        if let extra = ExperimentalThemes.palette(theme) { return extra }
        switch theme {
        case .ivory:
            let bg = Color(hex: 0xF3EDE1)
            return Palette(
                bg: bg, surface2: Color(hex: 0xE9E1D1), paper: Color(hex: 0xFCF9F2),
                line: Color(hex: 0xE1D8C6), line2: Color(hex: 0xCDC2AD),
                ink: Color(hex: 0x1E1A15), ink2: Color(hex: 0x3A342B), muted: Color(hex: 0x655C4E),
                primary: Color(hex: 0x1E1A15), onPrimary: Color(hex: 0xF3EDE1),
                ok: Color(hex: 0x2F6E3F), okSoft: Color(hex: 0xE3EBDA),
                warn: Color(hex: 0x93530A), warnSoft: Color(hex: 0xF2E3C8),
                bad: Color(hex: 0xA6301F), badSoft: Color(hex: 0xF2DED6),
                accent: accent, accentSoft: accent.blended(over: bg, opacity: 0.14), onAccent: .white,
                brandFold: Color(hex: 0xE9935C),
                tintBlue: Color(hex: 0x245BB8), tintViolet: Color(hex: 0x663DB0), tintOrange: Color(hex: 0xB4471B),
                dark: false
            )
        case .midnight:
            let bg = Color(hex: 0x111110)
            return Palette(
                bg: bg, surface2: Color(hex: 0x1D1C1A), paper: Color(hex: 0x191917),
                line: Color(hex: 0x2A2926), line2: Color(hex: 0x3B3934),
                ink: Color(hex: 0xF1EEE8), ink2: Color(hex: 0xD5D1C8), muted: Color(hex: 0xA19C92),
                primary: Color(hex: 0xF1EEE8), onPrimary: Color(hex: 0x111110),
                ok: Color(hex: 0x6FCB91), okSoft: Color(hex: 0x17291E),
                warn: Color(hex: 0xE7B24E), warnSoft: Color(hex: 0x2D2413),
                bad: Color(hex: 0xF28A7E), badSoft: Color(hex: 0x321B18),
                accent: accent, accentSoft: accent.blended(over: bg, opacity: 0.16), onAccent: Color(hex: 0x111110),
                brandFold: Color(hex: 0xC4410C),
                tintBlue: Color(hex: 0x7FA8FF), tintViolet: Color(hex: 0xB9A0FF), tintOrange: Color(hex: 0xF0894A),
                dark: true
            )
        case .plum:
            let bg = Color(hex: 0x1A1120)
            return Palette(
                bg: bg, surface2: Color(hex: 0x2A1D33), paper: Color(hex: 0x221729),
                line: Color(hex: 0x37283F), line2: Color(hex: 0x4D3959),
                ink: Color(hex: 0xF3ECF4), ink2: Color(hex: 0xDACDDC), muted: Color(hex: 0xAC98B1),
                primary: Color(hex: 0xF3ECF4), onPrimary: Color(hex: 0x1A1120),
                ok: Color(hex: 0x74CFA0), okSoft: Color(hex: 0x1A2C25),
                warn: Color(hex: 0xE9B656), warnSoft: Color(hex: 0x33291A),
                bad: Color(hex: 0xF58C8C), badSoft: Color(hex: 0x3B1D27),
                accent: accent, accentSoft: accent.blended(over: bg, opacity: 0.16), onAccent: Color(hex: 0x1A1120),
                brandFold: Color(hex: 0xC4410C),
                tintBlue: Color(hex: 0x8DB0FF), tintViolet: Color(hex: 0xD7A6FF), tintOrange: Color(hex: 0xF4A27A),
                dark: true
            )
        default:
            // Matches the winning web light palette (studio.css:6516-6550) & Android tokens.dart.
            let bg = Color(hex: 0xFAF9F7)
            return Palette(
                bg: bg, surface2: Color(hex: 0xF0EEE9), paper: Color(hex: 0xFFFFFF),
                line: Color(hex: 0xE7E4DD), line2: Color(hex: 0xD4D0C7),
                ink: Color(hex: 0x141414), ink2: Color(hex: 0x34322E), muted: Color(hex: 0x6A665E),
                primary: Color(hex: 0x141414), onPrimary: Color(hex: 0xFAF9F7),
                ok: Color(hex: 0x2E7A4B), okSoft: Color(hex: 0xE6F1E9),
                warn: Color(hex: 0x9A5B0A), warnSoft: Color(hex: 0xF7EEDD),
                bad: Color(hex: 0xB3261E), badSoft: Color(hex: 0xF8E7E4),
                accent: accent, accentSoft: accent.blended(over: bg, opacity: 0.14), onAccent: .white,
                brandFold: Color(hex: 0xF08A4B),
                tintBlue: Color(hex: 0x2456C7), tintViolet: Color(hex: 0x6B3FC2), tintOrange: Color(hex: 0xC4410C),
                dark: false
            )
        }
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue: Palette = Palette.build(.light, accent: Color(hex: 0xC4410C))
}

extension EnvironmentValues {
    var pp: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// The brand typefaces. All sizes scale with the phone's text size setting.
enum PPFont {
    private static var registered = false

    /// What page and card titles are set in: some experimental themes use a serif or the mono.
    enum Titles { case sans, serif, mono, mincho, chalk }
    static var titles: Titles = .sans

    /// Loads the bundled .ttf files once at launch.
    static func register() {
        if registered { return }
        registered = true
        let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    private static func suffix(_ weight: Font.Weight) -> String {
        switch weight {
        case .bold, .heavy, .black: return "Bold"
        case .semibold: return "SemiBold"
        case .medium: return "Medium"
        default: return "Regular"
        }
    }

    /// Inter Tight, for titles and big numbers.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        let w = suffix(weight) == "Regular" ? "Medium" : suffix(weight)
        if size >= 18 && titles == .serif { return Font.custom("SourceSerif4-SemiBold", size: size, relativeTo: .title2) }
        if size >= 18 && titles == .mincho { return Font.custom("HiraMinProN-W6", size: size, relativeTo: .title2) }
        if size >= 18 && titles == .chalk { return Font.custom("ChalkboardSE-Regular", size: size, relativeTo: .title2) }
        if size >= 18 && titles == .mono { return Font.custom("JetBrainsMono-SemiBold", size: size * 0.9, relativeTo: .title2) }
        return Font.custom("InterTight-\(w)", size: size, relativeTo: .title2)
    }

    /// Inter, for everything you read.
    static func body(_ size: CGFloat = 15, _ weight: Font.Weight = .regular) -> Font {
        Font.custom("Inter-\(suffix(weight))", size: max(size, 11), relativeTo: .body)
    }

    /// JetBrains Mono, for small labels and codes.
    static func mono(_ size: CGFloat = 11, _ weight: Font.Weight = .medium) -> Font {
        let w = suffix(weight) == "Bold" ? "SemiBold" : suffix(weight)
        return Font.custom("JetBrainsMono-\(w)", size: max(size, 10), relativeTo: .caption)
    }

    /// Source Serif 4, for question text.
    static func serif(_ size: CGFloat = 17, _ weight: Font.Weight = .regular) -> Font {
        let w = suffix(weight) == "Medium" ? "Regular" : suffix(weight)
        return Font.custom("SourceSerif4-\(w)", size: size, relativeTo: .body)
    }
}
