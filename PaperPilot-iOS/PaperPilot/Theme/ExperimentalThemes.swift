import SwiftUI

/// The website's experimental themes (window.PP_XTHEMES): extra colours, a page background and a title typeface on
/// top of Light or Midnight. Kept on this device, as the website keeps them in the browser.
enum ExperimentalThemes {
    struct Sheet {
        let label: String
        let note: String
        let dark: Bool
        let titles: PPFont.Titles
        let bg: UInt32, surface2: UInt32, paper: UInt32, line: UInt32, line2: UInt32
        let ink: UInt32, ink2: UInt32, muted: UInt32, primary: UInt32, onPrimary: UInt32
        let accent: UInt32, accentSoft: UInt32, onAccent: UInt32
    }

    static let sheets: [PPTheme: Sheet] = [
        .nixie: Sheet(label: "Nixie", note: "Warm black and orange neon", dark: true, titles: .sans,
            bg: 0x0D0A08, surface2: 0x1D1510, paper: 0x17110D, line: 0x2E2219, line2: 0x45332A,
            ink: 0xFFE3BE, ink2: 0xD9B48D, muted: 0xB48C69, primary: 0xFF8A2A, onPrimary: 0x1A0F08,
            accent: 0xFF7A1F, accentSoft: 0x3A1E0C, onAccent: 0x1A0F08),
        .blueprint: Sheet(label: "Blueprint", note: "A blue grid, dashed lines and a yellow pencil", dark: true, titles: .mono,
            bg: 0x0F3A6E, surface2: 0x0D3463, paper: 0x134680, line: 0x3C6AA6, line2: 0x5C86BD,
            ink: 0xF2F7FF, ink2: 0xC8DBF5, muted: 0xA9C3E6, primary: 0xFFD34D, onPrimary: 0x10233F,
            accent: 0xFFD34D, accentSoft: 0x2A4B6B, onAccent: 0x10233F),
        .chalk: Sheet(label: "Chalkboard", note: "Slate green with chalk", dark: true, titles: .chalk,
            bg: 0x1F3328, surface2: 0x1A2C22, paper: 0x263C30, line: 0x4A6253, line2: 0x62796A,
            ink: 0xEDEBE3, ink2: 0xC9D3C9, muted: 0xA9B8AC, primary: 0xF5D76E, onPrimary: 0x1F3328,
            accent: 0xF5D76E, accentSoft: 0x3A4A30, onAccent: 0x1F3328),
        .festival: Sheet(label: "Lantern festival", note: "Indigo night with red and gold lanterns", dark: true, titles: .sans,
            bg: 0x131932, surface2: 0x161D3B, paper: 0x1D2647, line: 0x2E3966, line2: 0x404C7E,
            ink: 0xF6EEDC, ink2: 0xC9CEE2, muted: 0xA6AECB, primary: 0xC23B26, onPrimary: 0xFFF6EA,
            accent: 0xF2B544, accentSoft: 0x3A3222, onAccent: 0x1A1205),
        .sumi: Sheet(label: "Sumi-e", note: "Japan: ink wash on washi paper", dark: false, titles: .mincho,
            bg: 0xF3EEE3, surface2: 0xEAE3D4, paper: 0xFCF9F3, line: 0xD8CFBD, line2: 0xC4B8A2,
            ink: 0x1B1A17, ink2: 0x5A5347, muted: 0x6E675B, primary: 0x1B1A17, onPrimary: 0xF3EEE3,
            accent: 0xC8372D, accentSoft: 0xF3DCD4, onAccent: 0xFFFFFF),
        .aizome: Sheet(label: "Aizome", note: "Japan: indigo-dyed cotton with shibori rings", dark: true, titles: .sans,
            bg: 0x1B2A4A, surface2: 0x182543, paper: 0x243860, line: 0x3B5283, line2: 0x506AA0,
            ink: 0xEEF1F7, ink2: 0xC6CFE2, muted: 0xA9B4CC, primary: 0xEEF1F7, onPrimary: 0x1B2A4A,
            accent: 0xE9DFC4, accentSoft: 0x33456B, onAccent: 0x1B2A4A),
        .bojagi: Sheet(label: "Bojagi", note: "Korea: patchwork wrapping cloth", dark: false, titles: .sans,
            bg: 0xF7F1E8, surface2: 0xEFE6D8, paper: 0xFFFDF9, line: 0xE2D6C3, line2: 0xCDBFA8,
            ink: 0x2B2A33, ink2: 0x5D5866, muted: 0x6A6570, primary: 0x2B2A33, onPrimary: 0xF7F1E8,
            accent: 0xD6455D, accentSoft: 0xF8DDE2, onAccent: 0xFFFFFF),
        .dancheong: Sheet(label: "Dancheong", note: "Korea: painted temple eaves", dark: true, titles: .sans,
            bg: 0x1E4A44, surface2: 0x1A3F3A, paper: 0x265B53, line: 0x3E7A70, line2: 0x55918A,
            ink: 0xFBF3E2, ink2: 0xD6E5E0, muted: 0xB9D3CB, primary: 0xB8392A, onPrimary: 0xFFF7EA,
            accent: 0xF2C14E, accentSoft: 0x3D5A3C, onAccent: 0x1E2A1A),
        .iznik: Sheet(label: "İznik", note: "Türkiye: cobalt, red and turquoise tiles", dark: false, titles: .serif,
            bg: 0xFBF8F2, surface2: 0xEEF3F7, paper: 0xFFFFFF, line: 0xB9C6DD, line2: 0x94A6C6,
            ink: 0x13306B, ink2: 0x3E5486, muted: 0x4E628F, primary: 0x13306B, onPrimary: 0xFFFFFF,
            accent: 0xC8372D, accentSoft: 0xF6DDD8, onAccent: 0xFFFFFF),
        .zellige: Sheet(label: "Zellige", note: "Morocco: star tiles and a brass lantern", dark: false, titles: .sans,
            bg: 0xEEF3EF, surface2: 0xDDE8E1, paper: 0xFFFFFF, line: 0xB7CDC2, line2: 0x93B2A3,
            ink: 0x0E3B39, ink2: 0x3F625C, muted: 0x4D6F69, primary: 0x0E3B39, onPrimary: 0xEEF3EF,
            accent: 0x1F6FB2, accentSoft: 0xDCE8F4, onAccent: 0xFFFFFF),
        .diwali: Sheet(label: "Diwali", note: "India: the festival of lamps", dark: true, titles: .sans,
            bg: 0x2A0F2E, surface2: 0x240A28, paper: 0x391540, line: 0x5A2A63, line2: 0x723B7C,
            ink: 0xFFF1DC, ink2: 0xE9CFE3, muted: 0xD8B6D2, primary: 0xFF9F1C, onPrimary: 0x2A0F2E,
            accent: 0xFF9F1C, accentSoft: 0x4A2524, onAccent: 0x2A0F2E),
        .nouveau: Sheet(label: "Art Nouveau", note: "Cream paper, sage and gold, whiplash curves", dark: false, titles: .serif,
            bg: 0xF2EAD8, surface2: 0xE9DFC6, paper: 0xFCF8EE, line: 0xD6C7A3, line2: 0xBFAE86,
            ink: 0x2E3A2C, ink2: 0x5E6A4F, muted: 0x6E6A55, primary: 0x8C2F39, onPrimary: 0xFFF8EE,
            accent: 0x8C2F39, accentSoft: 0xF1DCD6, onAccent: 0xFFFFFF),
    ]

    static func palette(_ theme: PPTheme) -> Palette? {
        guard let s = sheets[theme] else { return nil }
        let accent = Color(hex: s.accent)
        let base = Palette.build(s.dark ? .midnight : .light, accent: accent)
        var p = Palette(
            bg: Color(hex: s.bg), surface2: Color(hex: s.surface2), paper: Color(hex: s.paper),
            line: Color(hex: s.line), line2: Color(hex: s.line2),
            ink: Color(hex: s.ink), ink2: Color(hex: s.ink2), muted: Color(hex: s.muted),
            primary: Color(hex: s.primary), onPrimary: Color(hex: s.onPrimary),
            ok: base.ok, okSoft: base.okSoft, warn: base.warn, warnSoft: base.warnSoft, bad: base.bad, badSoft: base.badSoft,
            accent: accent, accentSoft: Color(hex: s.accentSoft), onAccent: Color(hex: s.onAccent),
            brandFold: base.brandFold, tintBlue: base.tintBlue, tintViolet: base.tintViolet, tintOrange: base.tintOrange,
            dark: s.dark
        )
        p.backdrop = "theme_\(theme.rawValue)"
        // The stained glass and the string of lanterns run along the top edge; pages start below them.
        p.topStrip = theme == .nouveau ? 30 : (theme == .festival ? 26 : 0)
        return p
    }
}

/// The page background: one colour, or an experimental theme's own drawing.
struct ThemeBackdrop: View {
    @Environment(\.pp) private var c

    var body: some View {
        if c.backdrop.isEmpty {
            c.bg.ignoresSafeArea()
        } else {
            ZStack(alignment: .top) {
                c.bg.ignoresSafeArea()
                GeometryReader { geo in
                    if let img = WebArt.image(c.backdrop) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                            .clipped()
                    }
                }
                .ignoresSafeArea(edges: .bottom)
            }
            .accessibilityHidden(true)
        }
    }
}

/// Covers the clock area, and the theme's strip under it, so scrolled content never shows through.
struct ThemeTopEdge: View {
    @Environment(\.pp) private var c

    var body: some View {
        Group {
            if c.topStrip > 0, let img = WebArt.image(c.backdrop) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: c.topStrip)
                    .overlay(alignment: .top) {
                        GeometryReader { geo in
                            Image(uiImage: img)
                                .resizable()
                                // The whole page's height at this width; only its top edge shows.
                                .frame(width: geo.size.width, height: geo.size.width * img.size.height / max(1, img.size.width))
                        }
                    }
                    .clipped()
                    // Behind the ornament, so the page colour can only fill the clock area above it.
                    .background(c.bg.ignoresSafeArea(edges: .top))
            } else {
                c.bg.ignoresSafeArea(edges: .top).frame(height: 0)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
