import SwiftUI
import UIKit

// The website's own drawings: subject banners, icons and topic covers. The pictures are made from the
// website's SVG by tool/web_art (render.py, lanterns.js, ios_art.py) and live in Resources/Art.

enum WebArt {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 160
        return c
    }()

    /// A picture from Resources/Art by its file name without ".webp".
    static func image(_ name: String) -> UIImage? {
        let key = name as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let url = Bundle.main.url(forResource: name, withExtension: "webp")
            ?? Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: "Art")
        guard let path = url?.path, let img = UIImage(contentsOfFile: path) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }
}

/// One of the website's pictures, fitted into the space it gets. Decorative.
struct WebPicture: View {
    let name: String

    init(_ name: String) { self.name = name }

    var body: some View {
        Group {
            if let img = WebArt.image(name) {
                Image(uiImage: img).resizable().interpolation(.high).scaledToFit()
            } else {
                Color.clear
            }
        }
        .accessibilityHidden(true)
    }
}

enum BannerArt {
    private static let rules: [(String, String)] = [
        ("math", "math"), ("physics", "physics"), ("chem", "chemistry"), ("sport|exercise|health", "sehs"), ("biolog", "biology"),
        ("econ", "economics"), ("business", "business"), ("computer", "cs"), ("environment|\\bess\\b|systems and societies", "ess"),
        ("politic|global", "politics"), ("psych", "psychology"), ("history", "history"), ("geograph", "geography"),
        ("philosoph|religion|anthropolog", "humanities"), ("music", "music"),
        ("visual arts|\\bart\\b|design|theatre|film|dance", "arts"), ("english|literature|language a", "english"),
        ("language|spanish|french|german|turkish|italian|mandarin|chinese|japanese|arabic|russian|ab initio", "language"),
    ]
    private static var keyCache: [String: String] = [:]
    private static let lock = NSLock()

    private static func has(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The website's banner key for a subject name (physics, chemistry, math, …).
    static func key(for subject: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let hit = keyCache[subject] { return hit }
        let found = rules.first(where: { has(subject, $0.0) })?.1 ?? "default"
        keyCache[subject] = found
        return found
    }

    /// The banner drawing; the maths courses each have their own.
    static func file(for subject: String, dark: Bool) -> String {
        var k = key(for: subject)
        if k == "math" {
            if has(subject, "analysis|\\baa\\b") {
                k = "math-aa"
            } else if has(subject, "applications|interpretation|\\bai\\b") {
                k = "math-ai"
            } else if has(subject, "studies") {
                k = "math-studies"
            }
        }
        if !WebArtData.bannerKeys.contains(k) { k = "default" }
        return "bn_\(k)_\(dark ? "d" : "l")"
    }

    /// The three wash colours behind a banner.
    static func wash(_ subject: String, _ c: Palette) -> [Color] {
        let p = WebArtData.palette[key(for: subject)] ?? (g1: 0xD9D6CF, g2: 0xEADFD0, g3: 0xD6DFEA, tone: 0x6A665E)
        let g = [Color(hex: p.g1), Color(hex: p.g2), Color(hex: p.g3)]
        if !c.dark { return g }
        return [g[0].blended(over: c.paper, opacity: 0.38), g[1].blended(over: c.paper, opacity: 0.33), g[2].blended(over: c.paper, opacity: 0.38)]
    }

    /// One strong colour per subject: numbers, spines, icons.
    static func tone(_ subject: String, dark: Bool = false) -> Color {
        let base = Color(hex: WebArtData.palette[key(for: subject)]?.tone ?? 0x6A665E)
        return dark ? base.blended(over: Color.white, opacity: 0.65) : base
    }
}

/// The subject's colour wash with its fine white pattern.
struct SubjectWash: View {
    @Environment(\.pp) private var c
    let subject: String

    var body: some View {
        let key = BannerArt.key(for: subject)
        let w = BannerArt.wash(subject, c)
        let dark = c.dark
        LinearGradient(
            stops: [.init(color: w[0], location: 0), .init(color: w[1], location: 0.55), .init(color: w[2], location: 1)],
            startPoint: UnitPoint(x: 0, y: 0.2),
            endPoint: UnitPoint(x: 1, y: 0.8)
        )
        .overlay {
            Canvas { ctx, size in Self.pattern(key, dark: dark, ctx, size) }
        }
        .accessibilityHidden(true)
    }

    private static func pattern(_ key: String, dark: Bool, _ ctx: GraphicsContext, _ size: CGSize) {
        let white = Color.white.opacity(dark ? 0.10 : 0.55)
        var p = Path()
        switch key {
        case "physics", "psychology", "geography":
            let o = CGPoint(x: size.width * (key == "psychology" ? 0.18 : 0.76), y: size.height * 0.46)
            var r: CGFloat = 16
            while r < size.width * 1.2 {
                p.addEllipse(in: CGRect(x: o.x - r, y: o.y - r, width: r * 2, height: r * 2))
                r += 16.5
            }
            ctx.stroke(p, with: .color(white), lineWidth: 1.2)
        case "math", "sehs":
            let step: CGFloat = key == "math" ? 16 : 12
            var x: CGFloat = 0
            while x < size.width {
                p.move(to: CGPoint(x: x, y: 0))
                p.addLine(to: CGPoint(x: x, y: size.height))
                x += step
            }
            var y: CGFloat = 0
            while y < size.height {
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                y += step
            }
            ctx.stroke(p, with: .color(key == "sehs" ? Color(hex: 0xE03D63).opacity(0.12) : white), lineWidth: 1.2)
        case "chemistry", "biology":
            // the honeycomb
            let r: CGFloat = 14
            let w = r * CGFloat(3).squareRoot()
            var row = 0
            var y: CGFloat = 0
            while y < size.height + r {
                var x: CGFloat = row % 2 == 0 ? 0 : w / 2
                while x < size.width + w {
                    for i in 0..<6 {
                        let a = CGFloat(i) * .pi / 3 - .pi / 2
                        let q = CGPoint(x: x + cos(a) * r, y: y + sin(a) * r)
                        if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                    }
                    p.closeSubpath()
                    x += w
                }
                y += r * 1.5
                row += 1
            }
            ctx.stroke(p, with: .color(white), lineWidth: 1)
        case "economics", "history", "music", "english":
            var y: CGFloat = 0
            while y < size.height {
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                y += 13
            }
            ctx.stroke(p, with: .color(white), lineWidth: 1.2)
        case "business", "arts", "ess":
            var x = -size.height
            while x < size.width {
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 12
            }
            ctx.stroke(p, with: .color(white), lineWidth: 1.2)
        default:
            var y: CGFloat = 10
            while y < size.height {
                var x: CGFloat = 10
                while x < size.width {
                    p.addEllipse(in: CGRect(x: x - 2.2, y: y - 2.2, width: 4.4, height: 4.4))
                    x += 20
                }
                y += 20
            }
            ctx.fill(p, with: .color(white))
        }
    }
}

/// A subject's banner as on the website: wash, pattern, drawing, and a soft fade into the card below.
struct SubjectBanner: View {
    @Environment(\.pp) private var c
    let subject: String
    var height: CGFloat = 98
    /// Fills the height with the drawing and lets the sides run off (book covers).
    var cover = false
    var fadeTo: Color? = nil

    var body: some View {
        let to = fadeTo ?? c.paper
        SubjectWash(subject: subject)
            .frame(height: height)
            .overlay(alignment: cover ? .leading : .center) {
                if let img = WebArt.image(BannerArt.file(for: subject, dark: c.dark)) {
                    if cover {
                        Image(uiImage: img).resizable().interpolation(.high)
                            .frame(width: (height - 4) * 400 / 110, height: height - 4)
                            .offset(x: -6)
                    } else {
                        Image(uiImage: img).resizable().interpolation(.high).scaledToFit()
                            .frame(maxHeight: height * 0.88)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    stops: [.init(color: to.opacity(0), location: 0), .init(color: to.opacity(0.65), location: 0.58), .init(color: to, location: 1)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: height * (cover ? 0.3 : 0.46))
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// The website's line icon for a subject.
struct SubjectIcon: View {
    let subject: String
    var size: CGFloat = 20

    var body: some View {
        let key = BannerArt.key(for: subject)
        Group {
            if UIImage(named: "si-\(key)") != nil {
                Image("si-\(key)").resizable().renderingMode(.template).scaledToFit()
            } else {
                Image(systemName: "book.closed").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Small square with the subject's wash and its icon in the subject colour.
struct SubjectThumb: View {
    @Environment(\.pp) private var c
    let subject: String
    var size: CGFloat = 36
    var radius: CGFloat = 10

    var body: some View {
        SubjectWash(subject: subject)
            .frame(width: size, height: size)
            .overlay { SubjectIcon(subject: subject, size: size * 0.5).foregroundStyle(BannerArt.tone(subject, dark: c.dark)) }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(c.ink.opacity(0.06), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// HL / SL as the website's small ink badge.
struct LevelTag: View {
    @Environment(\.pp) private var c
    let level: String

    var body: some View {
        Text(level)
            .font(PPFont.mono(10.5, .semibold))
            .foregroundStyle(c.onPrimary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(c.primary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
    }
}
