import SwiftUI

// Studylantern's small details, as on the website: the lamp seal, lanterns, the ember that runs along a lit
// string, the incense-stick timer and the nixie-tube exam countdown. All of them stay still with Reduce Motion.

// MARK: Logo

/// The vermilion 灯 seal.
struct BrandMark: View {
    var size: CGFloat = 40

    private static let glyph: Path = SVGPath.parse("M28.5 22.58Q28.75 22.58 28.99 22.72Q32.38 24.75 32.38 25.2Q32.38 25.31 32.07 25.38L31.9 25.41Q31.37 25.48 31.02 25.76Q29.03 27.41 26.12 29.23Q25.63 29.51 25.6 30.07Q25.35 33.6 24.97 35.81Q24.93 35.88 24.93 36.02Q24.93 36.51 25.53 36.68Q28.54 37.7 29.97 39.31Q31.41 40.92 31.41 42.49Q31.41 43.51 30.86 44.17Q30.32 44.84 29.48 44.84Q28.96 44.84 28.36 44.52Q27.91 44.28 27.8 43.72Q27.21 41.2 25.25 38.54Q24.97 38.22 24.76 38.22Q24.41 38.22 24.23 38.75Q23.32 41.58 21.57 43.8Q19.82 46.03 16.99 47.78Q16.36 48.16 16.18 47.88Q16.15 47.85 16.15 47.74Q16.15 47.53 16.46 47.15Q18.77 44.77 19.96 41.74Q21.15 38.71 21.55 35.09Q21.96 31.47 21.99 26.15Q21.99 25.59 21.96 25.24Q21.82 19.39 21.61 16.7V16.56Q21.61 16 22.17 16Q22.34 16 22.45 16.03Q24.83 16.56 25.74 16.89Q26.65 17.22 26.65 17.47Q26.65 17.61 26.37 17.78L26.23 17.85Q25.74 18.17 25.74 18.73L25.67 26.29Q25.67 26.53 25.77 26.69Q25.88 26.85 26.02 26.85Q26.37 26.85 26.65 26.25Q27.63 23.94 27.98 23.03Q28.12 22.58 28.5 22.58ZM47.82 19.11Q47.99 19.29 47.99 19.5Q47.99 19.71 47.78 19.88Q47.54 20.06 47.12 20.06H42.78Q42.43 20.06 42.24 20.25Q42.04 20.44 42.04 20.79V42.95Q42.04 44.38 41.73 45.36Q41.41 46.34 40.45 47.02Q39.49 47.71 37.67 47.99H37.53Q36.93 47.99 36.83 47.29Q36.65 45.75 36.13 45.08Q35.74 44.66 35.15 44.35Q34.55 44.03 33.57 43.82Q32.91 43.65 32.91 43.44Q32.91 43.26 33.68 43.26Q37.04 43.47 37.46 43.47Q37.88 43.47 38.05 43.3Q38.23 43.12 38.23 42.77V20.79Q38.23 20.44 38.04 20.25Q37.84 20.06 37.49 20.06H33.96Q31.83 20.09 29.34 20.44H29.13Q28.64 20.44 28.43 19.99L28.29 19.74Q28.19 19.53 28.19 19.36Q28.19 18.83 28.89 18.9Q30.08 19.01 32.49 19.08H41.9Q42.46 19.08 42.78 18.59L43.37 17.68Q43.55 17.43 43.81 17.05Q44.07 16.66 44.23 16.47Q44.39 16.28 44.53 16.28Q44.81 16.28 46.05 17.36Q47.29 18.45 47.82 19.11ZM16.01 31.36Q16.01 30.28 17.13 29.3Q17.79 28.74 18.33 27.41Q18.88 26.08 18.95 24.4Q18.95 23.66 19.16 23.66Q19.37 23.66 19.58 24.26Q20.56 26.88 20.56 28.88Q20.56 31.43 19.05 32.59Q18.39 33.11 17.69 33.11Q16.99 33.11 16.5 32.61Q16.01 32.1 16.01 31.36Z")

    var body: some View {
        Canvas { ctx, box in
            var g = ctx
            let s = min(box.width, box.height) / 64
            g.scaleBy(x: s, y: s)
            let cream = Color(hex: 0xF8F2E8)
            g.fill(Path(roundedRect: CGRect(x: 1, y: 1, width: 62, height: 62), cornerRadius: 12), with: .color(Color(hex: 0xC4593A)))
            g.stroke(Path(roundedRect: CGRect(x: 6.5, y: 6.5, width: 51, height: 51), cornerRadius: 8), with: .color(cream.opacity(0.78)), lineWidth: 1.6)
            g.fill(Self.glyph, with: .color(cream))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// "Studylantern", the second half in the accent colour.
struct Wordmark: View {
    @Environment(\.pp) private var c
    var size: CGFloat = 24

    var body: some View {
        (Text("Study").foregroundColor(c.ink) + Text("lantern").foregroundColor(c.accent))
            .font(PPFont.display(size, .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityLabel("Studylantern")
    }
}

// MARK: Sign-in background

/// The website's faint square grid behind the sign-in page.
struct GridBackground: View {
    @Environment(\.pp) private var c

    var body: some View {
        Canvas { ctx, size in
            var grid = Path()
            var x: CGFloat = 10
            while x < size.width {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
                x += 185
            }
            var y: CGFloat = 70
            while y < size.height {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
                y += 185
            }
            ctx.stroke(grid, with: .color(c.line.opacity(0.7)), lineWidth: 1)
        }
        .background(c.bg)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A sky lantern that rises to its place and then bobs gently.
struct SkyLantern: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var width: CGFloat = 60
    var rise: CGFloat = 90
    @State private var up = false
    @State private var bob = false

    var body: some View {
        WebPicture("sky_lantern")
            .frame(width: width, height: width * 66 / 52)
            .offset(y: (up ? 0 : rise) + (bob ? -4 : 0))
            .opacity(up ? 1 : 0)
            .onAppear {
                if reduceMotion {
                    up = true
                    return
                }
                withAnimation(.easeOut(duration: 1.6)) { up = true }
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true).delay(1.6)) { bob = true }
            }
    }
}

// MARK: Lantern light

enum LanternLight {
    static let core = Color(hex: 0xFFF1C2)
    static let warm = Color(hex: 0xFF9A3D)
    static let glow = Color(hex: 0xFFB451)
    static let rope = Color(hex: 0x7E746A)
    static let stick = Color(hex: 0x8C5534)

    /// The glowing ember.
    static func ember(_ ctx: GraphicsContext, at p: CGPoint, radius: CGFloat) {
        let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
        let g = Gradient(stops: [
            .init(color: core, location: 0), .init(color: core, location: 0.2), .init(color: warm, location: 0.45),
            .init(color: warm.opacity(0), location: 0.8), .init(color: warm.opacity(0), location: 1),
        ])
        ctx.fill(Path(ellipseIn: rect), with: .radialGradient(g, center: p, startRadius: 0, endRadius: radius))
    }
}

/// Loading mark: a swaying chōchin and a revolving sōmatō take turns, as on the website.
struct LanternLoader: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var size: CGFloat = 44
    @State private var swing = false
    @State private var somato = LanternLoader.nextIsSomato()

    private static var turn = 0
    private static func nextIsSomato() -> Bool {
        turn += 1
        return turn % 2 == 0
    }

    var body: some View {
        WebPicture(somato ? "lantern_somato" : "lantern_chochin")
            .frame(width: size, height: size)
            .rotationEffect(.degrees(somato || reduceMotion ? 0 : (swing ? 4 : -4)), anchor: UnitPoint(x: 0.5, y: 0.02))
            .opacity(somato && swing ? 0.74 : 1)
            .onAppear {
                if reduceMotion { return }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { swing = true }
            }
            .accessibilityElement()
            .accessibilityLabel("Loading")
    }
}

// MARK: Getting started bar

/// The website's Getting started bar: a solid part for what is done, dashes for what is left, an ember at the tip.
struct RunwayProgress: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let done: Int
    let total: Int
    @State private var progress: CGFloat = 0

    private var target: CGFloat { total == 0 ? 0 : min(1, CGFloat(done) / CGFloat(total)) }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(c.surface2).frame(height: 10)
                Path { p in
                    p.move(to: CGPoint(x: 6, y: 10))
                    p.addLine(to: CGPoint(x: w - 6, y: 10))
                }
                .stroke(c.muted.opacity(0.7), style: StrokeStyle(lineWidth: 2, dash: [8, 7]))
                RoundedRectangle(cornerRadius: 3).fill(c.accent).frame(width: w * progress, height: 10)
                if progress > 0 && progress < 1 {
                    Canvas { ctx, size in LanternLight.ember(ctx, at: CGPoint(x: size.width / 2, y: size.height / 2), radius: size.width / 2) }
                        .frame(width: 20, height: 20)
                        .offset(x: w * progress - 10)
                }
            }
            .frame(height: 20)
        }
        .frame(height: 20)
        .onAppear { PPMotion.with(PPMotion.hero, reduced: reduceMotion) { progress = target } }
        .onChange(of: done) { _ in PPMotion.with(PPMotion.hero, reduced: reduceMotion) { progress = target } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(done) of \(total) done")
    }
}

// MARK: Tour route

/// The tour's route: a string of chōchin or a path of stone tōrō, picked by the username as on the website.
struct LanternRoute: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let step: Int
    let total: Int
    let username: String

    /// tour.js _routeKind.
    static func isStonePath(_ username: String) -> Bool {
        var h: UInt32 = 0
        for u in username.utf16 { h = h &* 31 &+ UInt32(u) }
        return h % 2 == 1
    }

    var body: some View {
        let stone = Self.isStonePath(username)
        let lw: CGFloat = stone ? 22 : 18
        let lh: CGFloat = stone ? lw * 70 / 48 : lw * 36 / 24
        GeometryReader { geo in
            let w = geo.size.width
            let gap = total > 1 ? (w - lw - 6) / CGFloat(total - 1) : 0
            let ropeY: CGFloat = stone ? lh + 3 : 4
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: ropeY))
                    p.addLine(to: CGPoint(x: w, y: ropeY))
                }
                .stroke(stone ? c.line2 : LanternLight.rope.opacity(0.7), lineWidth: 1.3)
                Rectangle().fill(LanternLight.warm)
                    .frame(width: gap * CGFloat(step) + lw / 2 + 3, height: 1.6)
                    .offset(y: ropeY - 0.8)
                ForEach(0..<max(0, total), id: \.self) { i in
                    WebPicture(stone ? (i <= step ? "route_toro_lit" : "route_toro_dim") : (i <= step ? "route_lantern_lit" : "route_lantern_dim"))
                        .frame(width: lw, height: lh)
                        .scaleEffect(i == step ? 1.22 : 1, anchor: stone ? .bottom : .top)
                        .offset(x: 3 + gap * CGFloat(i), y: stone ? 2 : 3)
                }
                Canvas { ctx, size in LanternLight.ember(ctx, at: CGPoint(x: size.width / 2, y: size.height / 2), radius: size.width / 2) }
                    .frame(width: 14, height: 14)
                    .offset(x: 3 + gap * CGFloat(step) + lw / 2 - 7, y: ropeY - 7)
            }
            .animation(PPMotion.anim(PPMotion.hero, reduced: reduceMotion), value: step)
        }
        .frame(height: lh + 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stop \(step + 1) of \(total)")
    }
}

// MARK: Incense clock (timed papers)

/// A stick of incense that burns down over the paper: ash behind the ember, the stick still to burn ahead of it.
struct IncenseClock: View {
    @Environment(\.pp) private var c
    let started: Date
    let length: TimeInterval
    let elapsed: TimeInterval

    private static let hmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private func hm(_ d: Date) -> String { Self.hmFormatter.string(from: d) }

    var body: some View {
        let late = elapsed > length
        let t = length <= 0 ? 1 : max(0, min(1, elapsed / length))
        let left = Int(abs(length - elapsed))
        HStack(spacing: 8) {
            Text(hm(started)).font(PPFont.mono(11)).foregroundStyle(c.muted)
            Canvas { ctx, size in
                guard size.width > 24 else { return }
                let y = size.height * 0.62
                let usable = size.width - 8
                let x = max(4, usable * CGFloat(t))
                var d: CGFloat = 2
                while d < x - 4 {
                    ctx.fill(Path(ellipseIn: CGRect(x: d - 1, y: y - 1, width: 2, height: 2)), with: .color(c.muted.opacity(0.55)))
                    d += 5
                }
                if x < usable {
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: y - 1.6, width: usable - x, height: 3.2), cornerRadius: 1.6), with: .color(LanternLight.stick))
                }
                ctx.fill(Path(roundedRect: CGRect(x: usable - 2, y: y - 6, width: 8, height: 12), cornerRadius: 2.5), with: .color(c.ink2))
                if late {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(c.line2))
                } else {
                    var smoke = Path()
                    smoke.move(to: CGPoint(x: x, y: y - 4))
                    smoke.addCurve(to: CGPoint(x: x + 2, y: 0), control1: CGPoint(x: x + 5, y: y - 8), control2: CGPoint(x: x - 4, y: 5))
                    ctx.stroke(smoke, with: .color(c.muted.opacity(0.45)), lineWidth: 1)
                    LanternLight.ember(ctx, at: CGPoint(x: x, y: y), radius: 7)
                }
            }
            .frame(height: 26)
            Text(hm(started.addingTimeInterval(length))).font(PPFont.mono(11)).foregroundStyle(late ? c.bad : c.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(late ? "Over time by \(left / 60) minutes" : "\(left / 60) minutes \(left % 60) seconds left, hand in at \(hm(started.addingTimeInterval(length)))")
    }
}

// MARK: Exam countdown

/// Days to the exam in nixie tubes. Under 100 days the leading tube stays dark.
struct NixieDays: View {
    @Environment(\.pp) private var c
    let days: Int
    var height: CGFloat = 62

    private var digits: [String] {
        let s = String(max(0, days))
        let pad = max(0, 3 - s.count)
        return Array(repeating: "off", count: pad) + s.map { String($0) }
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 1) {
                ForEach(Array(digits.enumerated()), id: \.offset) { _, d in
                    WebPicture("nixie_\(d)").frame(width: height * 0.5, height: height)
                }
            }
            Text(days == 1 ? "DAY" : "DAYS")
                .font(PPFont.body(11, .semibold))
                .tracking(2.2)
                .foregroundStyle(c.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(days) day\(days == 1 ? "" : "s")")
    }
}

// MARK: Streak flame

/// The website's flame: dashed while today is still empty, then it fills and grows with today's progress.
struct StreakFlame: View {
    @Environment(\.pp) private var c
    /// 0…1 of today's goal.
    let value: Double

    private static let outer = SVGPath.parse("M18 3C21.6 9.4 29 14.3 29 25.2A11 11 0 0 1 7 25.2C7 19.6 9.6 15.7 12.6 12.8C13 16.7 14.6 19 16.9 20.1C15.9 14.3 16.2 8.3 18 3Z")
    private static let inner = SVGPath.parse("M18 22.5C20.6 25.4 23 27.7 23 31.1A5 5 0 0 1 13 31.1C13 28 15.4 25.4 18 22.5Z")

    var body: some View {
        let p = max(0, min(1, value))
        Canvas { ctx, size in
            var g = ctx
            let s = min(size.width / 36, size.height / 44)
            g.scaleBy(x: s, y: s)
            if p <= 0 {
                g.stroke(Self.outer, with: .color(c.line2), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round, dash: [2.6, 2.6]))
            } else {
                g.fill(Self.outer, with: .color(c.accent.opacity(0.18 + 0.82 * p)))
                g.stroke(Self.outer, with: .color(c.accent), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                var i = g
                i.opacity = min(1, max(0, (p - 0.2) * 1.6))
                i.fill(Self.inner, with: .color(Color(hex: 0xFFD28A)))
            }
        }
        .frame(width: 52, height: 64)
        .scaleEffect(0.6 + 0.4 * p, anchor: .bottom)
        .frame(width: 64, height: 70, alignment: .bottom)
        .accessibilityHidden(true)
    }
}
