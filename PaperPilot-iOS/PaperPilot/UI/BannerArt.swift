import SwiftUI

// The illustrated subject banners from the website's Questions directory, drawn natively.
// The drawings themselves live in BannerArtData.swift, generated from the website's SVG;
// this file draws them and adds the same gentle motion as the website's CSS.

/// How one shape is coloured. Colour 0 is the banner's ink, 1–6 are its six pens.
struct BnPaint {
    var fill: Int?
    var stroke: Int?
    var width: CGFloat
    var opacity: Double
    var dash: [CGFloat]
}

enum BnMotion {
    case scroll, scrollMed, scrollSlow, spin, spinSlow, bob, nudge, rise, wobble, sway, sway2, pulse, bar, fade, turn, ping, blink
}

/// Motion, timing and a fixed transform for a shape or a group.
struct BnFx {
    var motion: BnMotion?
    var delay: Double = 0
    /// Turning point in drawing units when the website sets one; otherwise the shape's own centre.
    var origin: CGPoint?
    var matrix: CGAffineTransform?
}

indirect enum BnNode {
    case path(String, BnPaint)
    case ellipse(CGFloat, CGFloat, CGFloat, CGFloat, BnPaint)
    case circle(CGFloat, CGFloat, CGFloat, BnPaint)
    case rect(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, BnPaint)
    case text(String, CGFloat, CGFloat, CGFloat, italic: Bool, color: Int)
    case group([BnNode])
    case clip(CGRect, [BnNode])
    case fx(BnNode, BnFx)
}

enum BannerArt {
    /// Same matching rules as the website (PP_BANNER_RULES).
    static func key(for subject: String) -> String {
        let rules: [(String, String)] = [
            ("math", "math"), ("physics", "physics"), ("chem", "chemistry"), ("biolog|sport|exercise|health", "biology"),
            ("econ|business", "economics"), ("computer", "cs"), ("environment|\\bess\\b|systems and societies", "ess"),
            ("history|geograph|politic|psych|global|philosoph|religion", "humanities"),
            ("music|visual arts|\\bart\\b|design|theatre|film|dance", "arts"),
            ("english|literature|language|spanish|french|german|turkish|italian|mandarin|chinese|japanese|arabic|russian|ab initio", "language"),
        ]
        for (pattern, key) in rules where subject.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return key
        }
        return "default"
    }

    struct Colours {
        let ink: Color
        let pens: [Color]
        let wash: [Color]
    }

    static func colours(_ key: String, dark: Bool, paper: Color) -> Colours {
        var pens: [UInt32] = [0x3B63E0, 0xE0457B, 0xF2A93B, 0x7B4AE2, 0x0F9F7A, 0xD9521C]
        var wash: [UInt32] = [0xE8EEFF, 0xF4ECFF, 0xFFF1E3]
        switch key {
        case "chemistry":
            pens[0] = 0x2A7FD4; pens[2] = 0xF2B21B; pens[4] = 0x0F9F7A
            wash = [0xE2F6EE, 0xEAF7FF, 0xFFF3D9]
        case "math":
            pens[0] = 0x2A7FD4; pens[2] = 0xF08A4B
            wash = [0xFFEFE5, 0xF3EAFF, 0xE6F1FF]
        case "biology": wash = [0xE9F8E6, 0xFDF0F5, 0xEAF4FF]
        case "economics": wash = [0xFFF6DE, 0xEAF1FF, 0xF1FBEF]
        case "cs": wash = [0xEAF0FF, 0xEEFBF5, 0xF6EEFF]
        case "ess": wash = [0xE6F7EC, 0xEAF6FF, 0xFFF6DC]
        case "humanities": wash = [0xEAF3FF, 0xFFF4E6, 0xF4EEFF]
        case "language": wash = [0xEEF1FF, 0xFFEFF4, 0xFFF8E3]
        case "arts": wash = [0xF6EDFF, 0xFFEDEF, 0xFFF6DE]
        default: break
        }
        if dark {
            // Deep tinted washes and brighter pens on the dark themes.
            pens = [0x7B9BFF, 0xFF7AA6, 0xFFC25C, 0xA98BFF, 0x3DD6A6, 0xFF8A52]
            let mix = [0.12, 0.10, 0.12]
            return Colours(
                ink: Color(hex: 0xFAF9F7),
                pens: pens.map { Color(hex: $0) },
                wash: zip(wash, mix).map { Color(hex: $0.0).blended(over: paper, opacity: $0.1) }
            )
        }
        return Colours(ink: Color(hex: 0x141414), pens: pens.map { Color(hex: $0) }, wash: wash.map { Color(hex: $0) })
    }
}

// MARK: SVG path data

enum SVGPath {
    private static func tokens(_ d: String) -> [String] {
        var out: [String] = []
        var current = ""
        var lastWasExp = false
        func flush() {
            if !current.isEmpty { out.append(current) }
            current = ""
        }
        for ch in d {
            if ch.isLetter && ch != "e" && ch != "E" {
                flush()
                out.append(String(ch))
                lastWasExp = false
            } else if ch == "-" || ch == "+" {
                if lastWasExp {
                    current.append(ch)
                } else {
                    flush()
                    current.append(ch)
                }
                lastWasExp = false
            } else if ch == "." {
                if current.contains(".") && !current.contains("e") && !current.contains("E") { flush() }
                current.append(ch)
                lastWasExp = false
            } else if ch == "e" || ch == "E" {
                current.append(ch)
                lastWasExp = true
            } else if ch.isNumber {
                current.append(ch)
                lastWasExp = false
            } else {
                flush()
                lastWasExp = false
            }
        }
        flush()
        return out
    }

    static func parse(_ d: String) -> Path {
        var path = Path()
        let list = tokens(d)
        var i = 0
        var command: Character = "M"
        var point = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?
        var lastQuad: CGPoint?

        func isNumber(_ s: String) -> Bool { Double(s) != nil }
        func next() -> CGFloat {
            let v = i < list.count ? Double(list[i]) ?? 0 : 0
            i += 1
            return CGFloat(v)
        }
        // The website's art always separates arc flags with spaces, so they read as plain numbers.
        while i < list.count {
            if let ch = list[i].first, list[i].count == 1, ch.isLetter {
                command = ch
                i += 1
                if command == "Z" || command == "z" {
                    path.closeSubpath()
                    point = start
                    lastControl = nil
                    lastQuad = nil
                    continue
                }
            }
            guard i < list.count, isNumber(list[i]) else {
                if i < list.count && !(list[i].first?.isLetter ?? false) { i += 1 }
                continue
            }
            let rel = command.isLowercase
            switch command {
            case "M", "m":
                let x = next(), y = next()
                point = rel ? CGPoint(x: point.x + x, y: point.y + y) : CGPoint(x: x, y: y)
                path.move(to: point)
                start = point
                command = rel ? "l" : "L"
                lastControl = nil
                lastQuad = nil
            case "L", "l":
                let x = next(), y = next()
                point = rel ? CGPoint(x: point.x + x, y: point.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: point)
                lastControl = nil
                lastQuad = nil
            case "H", "h":
                let x = next()
                point = CGPoint(x: rel ? point.x + x : x, y: point.y)
                path.addLine(to: point)
                lastControl = nil
                lastQuad = nil
            case "V", "v":
                let y = next()
                point = CGPoint(x: point.x, y: rel ? point.y + y : y)
                path.addLine(to: point)
                lastControl = nil
                lastQuad = nil
            case "C", "c":
                var c1 = CGPoint(x: next(), y: next())
                var c2 = CGPoint(x: next(), y: next())
                var end = CGPoint(x: next(), y: next())
                if rel {
                    c1 = CGPoint(x: point.x + c1.x, y: point.y + c1.y)
                    c2 = CGPoint(x: point.x + c2.x, y: point.y + c2.y)
                    end = CGPoint(x: point.x + end.x, y: point.y + end.y)
                }
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2
                lastQuad = nil
                point = end
            case "S", "s":
                let c1 = lastControl.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                var c2 = CGPoint(x: next(), y: next())
                var end = CGPoint(x: next(), y: next())
                if rel {
                    c2 = CGPoint(x: point.x + c2.x, y: point.y + c2.y)
                    end = CGPoint(x: point.x + end.x, y: point.y + end.y)
                }
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2
                lastQuad = nil
                point = end
            case "Q", "q":
                var c = CGPoint(x: next(), y: next())
                var end = CGPoint(x: next(), y: next())
                if rel {
                    c = CGPoint(x: point.x + c.x, y: point.y + c.y)
                    end = CGPoint(x: point.x + end.x, y: point.y + end.y)
                }
                path.addQuadCurve(to: end, control: c)
                lastQuad = c
                lastControl = nil
                point = end
            case "T", "t":
                let c = lastQuad.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                var end = CGPoint(x: next(), y: next())
                if rel { end = CGPoint(x: point.x + end.x, y: point.y + end.y) }
                path.addQuadCurve(to: end, control: c)
                lastQuad = c
                lastControl = nil
                point = end
            case "A", "a":
                let rx = abs(next()), ry = abs(next())
                let angle = next()
                let large = next() != 0
                let sweep = next() != 0
                var end = CGPoint(x: next(), y: next())
                if rel { end = CGPoint(x: point.x + end.x, y: point.y + end.y) }
                arc(&path, from: point, to: end, rx: rx, ry: ry, angle: angle, large: large, sweep: sweep)
                point = end
                lastControl = nil
                lastQuad = nil
            default:
                i += 1
            }
        }
        return path
    }

    /// SVG endpoint arc to centre form (SVG spec, appendix F.6).
    private static func arc(_ path: inout Path, from p1: CGPoint, to p2: CGPoint, rx rxIn: CGFloat, ry ryIn: CGFloat,
                            angle: CGFloat, large: Bool, sweep: Bool) {
        if p1 == p2 { return }
        if rxIn == 0 || ryIn == 0 {
            path.addLine(to: p2)
            return
        }
        var rx = rxIn, ry = ryIn
        let phi = angle * .pi / 180
        let cosP = cos(phi), sinP = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1p = cosP * dx + sinP * dy
        let y1p = -sinP * dx + cosP * dy
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            rx *= sqrt(lambda)
            ry *= sqrt(lambda)
        }
        let num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        var coef = den == 0 ? 0 : sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * (-ry * x1p / rx)
        let cx = cosP * cxp - sinP * cyp + (p1.x + p2.x) / 2
        let cy = sinP * cxp + cosP * cyp + (p1.y + p2.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: phi).scaledBy(x: rx, y: ry)
        path.addRelativeArc(center: .zero, radius: 1, startAngle: .radians(Double(theta1)), delta: .radians(Double(delta)), transform: t)
    }
}

// MARK: Drawing

struct SubjectBanner: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let subject: String
    var height: CGFloat = 98
    /// Only hero banners opt into live animation; grid/list cards stay static so scrolling
    /// never spawns multiple 30fps `TimelineView` timers at once.
    var animated: Bool = false

    var body: some View {
        let key = BannerArt.key(for: subject)
        let colours = BannerArt.colours(key, dark: c.dark, paper: c.paper)
        ZStack(alignment: .top) {
            LinearGradient(
                stops: [
                    .init(color: colours.wash[0], location: 0),
                    .init(color: colours.wash[1], location: 0.55),
                    .init(color: colours.wash[2], location: 1),
                ],
                startPoint: UnitPoint(x: 0, y: 0.2),
                endPoint: UnitPoint(x: 1, y: 0.8)
            )
            if !animated || reduceMotion {
                BannerCanvas(key: key, colours: colours, time: nil)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                    BannerCanvas(key: key, colours: colours, time: context.date.timeIntervalSinceReferenceDate)
                }
            }
            // Fades into the card, as the website's acrylic edge does.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(
                    stops: [
                        .init(color: c.paper.opacity(0), location: 0),
                        .init(color: c.paper.opacity(0.65), location: 0.58),
                        .init(color: c.paper, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: height * 0.46)
            }
        }
        .frame(height: height)
        .clipped()
        .accessibilityHidden(true)
    }
}

private struct BannerCanvas: View {
    let key: String
    let colours: BannerArt.Colours
    let time: Double?

    var body: some View {
        Canvas { ctx, size in
            let nodes = BannerArt.art[key] ?? BannerArt.art["default"] ?? []
            // The drawing is 400 × 110, fitted inside the banner above its faded edge.
            let area = CGRect(x: 0, y: 6, width: size.width, height: max(1, size.height - 26))
            let scale = min(area.width / 400, area.height / 110)
            let ox = area.minX + (area.width - 400 * scale) / 2
            let oy = area.minY + (area.height - 110 * scale) / 2
            var c = ctx
            c.translateBy(x: ox, y: oy)
            c.scaleBy(x: scale, y: scale)
            let painter = BannerPainter(colours: colours, time: time)
            for node in nodes { painter.draw(node, in: &c, alpha: 1) }
        }
    }
}

private struct BannerPainter {
    let colours: BannerArt.Colours
    let time: Double?

    private func color(_ index: Int) -> Color {
        if index <= 0 { return colours.ink }
        return colours.pens[min(index, colours.pens.count) - 1]
    }

    private static let pathCacheLock = NSLock()
    private static var pathCache: [String: Path] = [:]

    private static func cachedPath(_ d: String) -> Path {
        pathCacheLock.lock()
        if let hit = pathCache[d] {
            pathCacheLock.unlock()
            return hit
        }
        pathCacheLock.unlock()
        let parsed = SVGPath.parse(d)
        pathCacheLock.lock()
        pathCache[d] = parsed
        pathCacheLock.unlock()
        return parsed
    }

    // Shapes in drawing units, for both painting and finding a group's centre.
    private func shape(_ node: BnNode) -> Path? {
        switch node {
        case .path(let d, _): return Self.cachedPath(d)
        case .ellipse(let cx, let cy, let rx, let ry, _): return Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
        case .circle(let cx, let cy, let r, _): return Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
        case .rect(let x, let y, let w, let h, let r, _): return Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
        default: return nil
        }
    }

    private func bounds(_ node: BnNode) -> CGRect {
        switch node {
        case .text(let s, let x, let y, let size, _, _):
            return CGRect(x: x, y: y - size * 0.8, width: CGFloat(s.count) * size * 0.6, height: size)
        case .group(let kids), .clip(_, let kids):
            return kids.map { bounds($0) }.reduce(CGRect.null) { $0.union($1) }
        case .fx(let inner, let fx):
            let b = bounds(inner)
            if let m = fx.matrix { return b.applying(m) }
            return b
        default:
            return shape(node)?.boundingRect ?? .null
        }
    }

    /// One cycle of an ease-in-out keyframe that goes 0 → 1 → 0.
    private func wave(_ t: Double, _ period: Double) -> Double {
        let p = (t.truncatingRemainder(dividingBy: period) + period).truncatingRemainder(dividingBy: period) / period
        return 0.5 - 0.5 * cos(2 * .pi * p)
    }

    private func linear(_ t: Double, _ period: Double) -> Double {
        let p = (t.truncatingRemainder(dividingBy: period) + period).truncatingRemainder(dividingBy: period)
        return p / period
    }

    /// The transform and opacity a motion gives at this moment.
    private func motion(_ m: BnMotion, delay: Double, box: CGRect, origin: CGPoint?) -> (CGAffineTransform, Double) {
        guard let now = time else { return (.identity, 1) }
        let t = now - delay
        let centre = origin ?? CGPoint(x: box.midX, y: box.midY)
        func about(_ p: CGPoint, _ inner: CGAffineTransform) -> CGAffineTransform {
            CGAffineTransform(translationX: -p.x, y: -p.y).concatenating(inner).concatenating(CGAffineTransform(translationX: p.x, y: p.y))
        }
        let deg = CGFloat.pi / 180
        switch m {
        case .scroll: return (CGAffineTransform(translationX: CGFloat(-80 * linear(t, 5)), y: 0), 1)
        case .scrollMed: return (CGAffineTransform(translationX: CGFloat(-80 * linear(t, 6.4)), y: 0), 1)
        case .scrollSlow: return (CGAffineTransform(translationX: CGFloat(-80 * linear(t, 8)), y: 0), 1)
        case .spin: return (about(centre, CGAffineTransform(rotationAngle: CGFloat(linear(t, 26)) * 2 * .pi)), 1)
        case .spinSlow: return (about(centre, CGAffineTransform(rotationAngle: CGFloat(linear(t, 40)) * 2 * .pi)), 1)
        case .bob: return (CGAffineTransform(translationX: 0, y: CGFloat(-4 * wave(t, 3.6))), 1)
        case .nudge: return (CGAffineTransform(translationX: CGFloat(6 * wave(t, 2.8)), y: 0), 1)
        case .rise:
            let e = wave(t, 3.2)
            return (CGAffineTransform(translationX: 0, y: CGFloat(-6 * e)), 1 - 0.4 * e)
        case .wobble: return (about(centre, CGAffineTransform(rotationAngle: CGFloat(-4 + 8 * wave(t, 6)) * deg)), 1)
        case .sway:
            let e = wave(t, 5)
            return (about(centre, CGAffineTransform(rotationAngle: CGFloat(-3 + 6 * e) * deg).scaledBy(x: CGFloat(1 - 0.06 * e), y: 1)), 1)
        case .sway2:
            let corner = CGPoint(x: box.minX, y: box.maxY)
            return (about(corner, CGAffineTransform(rotationAngle: CGFloat(-2.5 + 5 * wave(t, 4.4)) * deg)), 1)
        case .pulse:
            let s = CGFloat(1 + 0.18 * wave(t, 2.6))
            return (about(centre, CGAffineTransform(scaleX: s, y: s)), 1)
        case .bar:
            let foot = CGPoint(x: box.midX, y: box.maxY)
            return (about(foot, CGAffineTransform(scaleX: 1, y: CGFloat(1 - 0.14 * wave(t, 3.2)))), 1)
        case .fade: return (.identity, 1 - 0.65 * wave(t, 2.4))
        case .turn: return (about(centre, CGAffineTransform(scaleX: CGFloat(1 - 0.75 * wave(t, 5)), y: 1)), 1)
        case .ping:
            let e = wave(t, 2.2)
            return (CGAffineTransform(translationX: CGFloat(-3 + 6 * e), y: 0), 0.25 + 0.75 * e)
        case .blink: return (.identity, linear(t, 1.1) < 0.5 ? 1 : 0)
        }
    }

    private func stroke(_ path: Path, _ p: BnPaint, in ctx: inout GraphicsContext, alpha: Double) {
        let o = p.opacity * alpha
        if let f = p.fill {
            ctx.fill(path, with: .color(color(f).opacity(o)))
        }
        if let s = p.stroke {
            let style = StrokeStyle(lineWidth: p.width, lineCap: .round, lineJoin: .round, dash: p.dash)
            ctx.stroke(path, with: .color(color(s).opacity(o)), style: style)
        }
    }

    func draw(_ node: BnNode, in ctx: inout GraphicsContext, alpha: Double) {
        switch node {
        case .path(_, let p), .ellipse(_, _, _, _, let p), .circle(_, _, _, let p), .rect(_, _, _, _, _, let p):
            if let path = shape(node) { stroke(path, p, in: &ctx, alpha: alpha) }
        case .text(let s, let x, let y, let size, let italic, let colour):
            // Fixed sizes: the drawing scales with the banner, not with the text size setting.
            let font: Font = italic ? .custom("Georgia-Italic", fixedSize: size) : .custom("JetBrainsMono-Medium", fixedSize: size)
            let text = Text(s).font(font).foregroundColor(color(colour).opacity(alpha))
            ctx.draw(text, at: CGPoint(x: x, y: y + size * 0.22), anchor: .bottomLeading)
        case .group(let kids):
            for kid in kids { draw(kid, in: &ctx, alpha: alpha) }
        case .clip(let rect, let kids):
            var inner = ctx
            inner.clip(to: Path(rect))
            for kid in kids { draw(kid, in: &inner, alpha: alpha) }
        case .fx(let inner, let fx):
            var local = ctx
            var a = alpha
            if let m = fx.motion {
                let (t, o) = motion(m, delay: fx.delay, box: bounds(node), origin: fx.origin)
                local.concatenate(t)
                a *= o
            }
            if let matrix = fx.matrix { local.concatenate(matrix) }
            draw(inner, in: &local, alpha: a)
        }
    }
}

extension BannerArt {
    /// One strong colour per subject, as on the website (PP_SUBJ_TONE): numbers, bands, thumbnails.
    static func tone(_ subject: String, dark: Bool = false) -> Color {
        let s = subject.lowercased()
        let table: [(String, UInt32)] = [
            ("math", 0x2A7FD4), ("physics", 0x3B63E0), ("chem", 0x0B8A68), ("sport|exercise|health", 0xE03D63),
            ("biolog", 0x2E8B57), ("econ", 0xC2335F), ("business", 0xB85C12), ("computer", 0x3B63E0),
            ("environment|\\bess\\b|systems and societies", 0x2E8B57), ("politic|global", 0x2A62C9), ("psych", 0x7046D6),
            ("history", 0x9A5B1E), ("geograph", 0x2E8B57), ("music", 0x7B4AE2), ("visual arts|\\bart\\b|design|theatre|film|dance", 0xD9521C),
            ("english|literature", 0x3B63E0), ("language|spanish|french|german|turkish|italian|mandarin|chinese|japanese|arabic|russian", 0x7B4AE2),
        ]
        var hex: UInt32 = 0x6A665E
        for (pattern, value) in table where s.range(of: pattern, options: .regularExpression) != nil {
            hex = value
            break
        }
        let base = Color(hex: hex)
        return dark ? base.blended(over: Color.white, opacity: 0.65) : base
    }
}

/// Small square with the subject's wash and its symbol in the subject colour.
struct SubjectThumb: View {
    @Environment(\.pp) private var c
    let subject: String
    var size: CGFloat = 36
    var radius: CGFloat = 10

    var body: some View {
        let colours = BannerArt.colours(BannerArt.key(for: subject), dark: c.dark, paper: c.paper)
        ZStack {
            LinearGradient(colors: colours.wash, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: Syllabus.symbol(subject))
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(BannerArt.tone(subject, dark: c.dark))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(c.ink.opacity(0.06), lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// HL / SL as a small ink box.
struct LevelTag: View {
    @Environment(\.pp) private var c
    let level: String

    var body: some View {
        Text(level)
            .font(PPFont.body(10.5, .bold))
            .tracking(0.4)
            .foregroundStyle(c.ink2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(c.surface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityHidden(true)
    }
}
