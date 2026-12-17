import SwiftUI

/// Small aviation details shared with the website and the Android app. Each uses a
/// different mechanic (boarding pass, split-flap board, runway, flight clock, holding
/// pattern) and all of them stay still when Reduce Motion is on.
enum PlaneDrawing {
    /// Draws the little two-tone plane pointing along `angle` (radians).
    static func draw(_ context: GraphicsContext, at point: CGPoint, angle: CGFloat, scale: CGFloat = 1, body: Color, wing: Color) {
        var ctx = context
        ctx.translateBy(x: point.x, y: point.y)
        ctx.rotate(by: .radians(Double(angle)))
        ctx.scaleBy(x: scale, y: scale)
        var top = Path()
        top.move(to: CGPoint(x: 10, y: 0))
        top.addLine(to: CGPoint(x: -8, y: -7))
        top.addLine(to: CGPoint(x: -3, y: 0))
        top.closeSubpath()
        var bottom = Path()
        bottom.move(to: CGPoint(x: 10, y: 0))
        bottom.addLine(to: CGPoint(x: -3, y: 0))
        bottom.addLine(to: CGPoint(x: -8, y: 7))
        bottom.closeSubpath()
        ctx.fill(top, with: .color(body))
        ctx.fill(bottom, with: .color(wing))
    }
}

// MARK: Sign-in background

/// Faint navigation chart: grid, compass rose and a dashed route with two waypoints.
struct NavChartBackground: View {
    @Environment(\.pp) private var c

    var body: some View {
        Canvas { ctx, size in
            var grid = Path()
            var x: CGFloat = 64
            while x < size.width {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
                x += 64
            }
            var y: CGFloat = 64
            while y < size.height {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
                y += 64
            }
            ctx.stroke(grid, with: .color(c.line.opacity(0.6)), lineWidth: 1)

            let rc = CGPoint(x: size.width - 56, y: 96)
            ctx.stroke(Path(ellipseIn: CGRect(x: rc.x - 40, y: rc.y - 40, width: 80, height: 80)), with: .color(c.line), lineWidth: 1.2)
            ctx.stroke(Path(ellipseIn: CGRect(x: rc.x - 27, y: rc.y - 27, width: 54, height: 54)), with: .color(c.line), lineWidth: 1.2)
            var star = Path()
            for i in 0..<4 {
                let a = CGFloat(i) * .pi / 2 - .pi / 2
                star.move(to: CGPoint(x: rc.x + cos(a) * 50, y: rc.y + sin(a) * 50))
                star.addLine(to: CGPoint(x: rc.x + cos(a - .pi / 4) * 5, y: rc.y + sin(a - .pi / 4) * 5))
                star.addLine(to: rc)
                star.addLine(to: CGPoint(x: rc.x + cos(a + .pi / 4) * 5, y: rc.y + sin(a + .pi / 4) * 5))
                star.closeSubpath()
            }
            ctx.fill(star, with: .color(c.line))

            var route = Path()
            route.move(to: CGPoint(x: -20, y: size.height * 0.88))
            route.addCurve(
                to: CGPoint(x: size.width * 0.5, y: size.height * 0.72),
                control1: CGPoint(x: size.width * 0.25, y: size.height * 0.78),
                control2: CGPoint(x: size.width * 0.35, y: size.height * 0.92)
            )
            route.addCurve(
                to: CGPoint(x: size.width + 20, y: size.height * 0.30),
                control1: CGPoint(x: size.width * 0.7, y: size.height * 0.46),
                control2: CGPoint(x: size.width * 0.82, y: size.height * 0.5)
            )
            ctx.stroke(route, with: .color(c.accent.opacity(0.35)), style: StrokeStyle(lineWidth: 1.6, dash: [7, 7]))
            let w1 = CGPoint(x: size.width * 0.5, y: size.height * 0.72)
            ctx.fill(Path(ellipseIn: CGRect(x: w1.x - 4, y: w1.y - 4, width: 8, height: 8)), with: .color(c.accent.opacity(0.6)))
        }
        .background(c.bg)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: Boarding pass pieces

private struct RouteArcCanvas: View, Animatable {
    var t: Double
    let line: Color
    let accent: Color
    let plane: Color

    var animatableData: Double {
        get { t }
        set { t = newValue }
    }

    private func point(_ u: CGFloat, _ size: CGSize) -> CGPoint {
        let p0 = CGPoint(x: 2, y: size.height - 4)
        let p1 = CGPoint(x: size.width / 2, y: -size.height * 0.6)
        let p2 = CGPoint(x: size.width - 2, y: size.height - 4)
        let a = 1 - u
        let x = a * a * p0.x + 2 * a * u * p1.x + u * u * p2.x
        let y = a * a * p0.y + 2 * a * u * p1.y + u * u * p2.y
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        Canvas { ctx, size in
            var full = Path()
            full.move(to: point(0, size))
            var u: CGFloat = 0.02
            while u <= 1.0001 {
                full.addLine(to: point(min(1, u), size))
                u += 0.02
            }
            ctx.stroke(full, with: .color(line), style: StrokeStyle(lineWidth: 1.6, dash: [5, 5]))

            let tt = CGFloat(max(0, min(1, t)))
            if tt > 0 {
                var done = Path()
                done.move(to: point(0, size))
                var v: CGFloat = 0.02
                while v < tt {
                    done.addLine(to: point(v, size))
                    v += 0.02
                }
                done.addLine(to: point(tt, size))
                ctx.stroke(done, with: .color(accent), lineWidth: 2)
            }
            let here = point(tt, size)
            let ahead = point(min(1, tt + 0.01), size)
            let behind = point(max(0, tt - 0.01), size)
            let angle = atan2(ahead.y - behind.y, ahead.x - behind.x)
            PlaneDrawing.draw(ctx, at: here, angle: angle, scale: 0.9, body: plane, wing: accent)
        }
    }
}

/// "From STUCK → To SURE", with the plane flying the arc once.
struct RouteArc: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let from: String
    let fromSub: String
    let to: String
    let toSub: String
    @State private var progress: Double = 0

    private func port(_ small: String, _ big: String, _ sub: String, trailing: Bool) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 2) {
            Text(small.uppercased()).font(PPFont.mono(10.5)).foregroundStyle(c.muted)
            Text(big)
                .font(PPFont.display(30, .bold))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(sub)
                .font(PPFont.body(12))
                .foregroundStyle(c.muted)
                .multilineTextAlignment(trailing ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            port("From", from, fromSub, trailing: false)
            RouteArcCanvas(t: progress, line: c.line2, accent: c.accent, plane: c.ink)
                .frame(width: 84, height: 40)
                .padding(.top, 14)
            port("To", to, toSub, trailing: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("From \(from), \(fromSub), to \(to), \(toSub)")
        .onAppear {
            PPMotion.with(PPMotion.hero, reduced: reduceMotion) { progress = 1 }
        }
    }
}

/// Decorative barcode, the same for a given seed.
struct Barcode: View {
    @Environment(\.pp) private var c
    var seed: UInt64 = 2027
    var height: CGFloat = 30

    var body: some View {
        Canvas { ctx, size in
            var state = seed
            func next(_ n: UInt64) -> UInt64 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return (state >> 33) % n
            }
            var x: CGFloat = 0
            while x < size.width {
                let w = CGFloat(1 + next(3))
                if next(100) > 35 {
                    ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)), with: .color(c.ink))
                }
                x += w + CGFloat(1 + next(2))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Perforated tear line with a notch cut into each edge.
struct Perforation: View {
    @Environment(\.pp) private var c
    var notch: Color

    var body: some View {
        Canvas { ctx, size in
            let y = size.height / 2
            var dash = Path()
            dash.move(to: CGPoint(x: 16, y: y))
            dash.addLine(to: CGPoint(x: size.width - 16, y: y))
            ctx.stroke(dash, with: .color(c.line2), style: StrokeStyle(lineWidth: 1.4, dash: [5, 5]))
            ctx.fill(Path(ellipseIn: CGRect(x: -11, y: y - 11, width: 22, height: 22)), with: .color(notch))
            ctx.fill(Path(ellipseIn: CGRect(x: size.width - 11, y: y - 11, width: 22, height: 22)), with: .color(notch))
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }
}

// MARK: Split-flap board (exam countdown)

struct SplitFlap: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    var size: CGFloat = 14
    @State private var shown = false

    var body: some View {
        let tile = c.dark ? c.surface2 : Color(hex: 0x1C1B19)
        let ink = c.dark ? c.ink : Color(hex: 0xF3EDE1)
        HStack(spacing: 2) {
            ForEach(Array(text.enumerated()), id: \.offset) { index, ch in
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(tile)
                    Text(String(ch))
                        .font(.system(size: size, weight: .bold, design: .monospaced))
                        .foregroundStyle(ink)
                        .rotation3DEffect(.degrees(shown ? 0 : 90), axis: (x: 1, y: 0, z: 0))
                        .animation(PPMotion.anim(PPMotion.medium.delay(Double(index) * 0.07), reduced: reduceMotion), value: shown)
                    Rectangle().fill(c.bg.opacity(0.7)).frame(height: 1)
                }
                .frame(width: size * 1.0, height: size * 1.5)
            }
        }
        .onAppear { shown = true }
        .accessibilityHidden(true)
    }
}

// MARK: Runway (Getting started)

private struct RunwayCanvas: View, Animatable {
    var t: Double
    let stops: Int
    let c: Palette

    var animatableData: Double {
        get { t }
        set { t = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            guard size.width >= 28, size.height > 12 else { return }
            let strip = CGRect(x: 0, y: 6, width: size.width, height: size.height - 12)
            ctx.fill(Path(roundedRect: strip, cornerRadius: 4), with: .color(c.surface2))
            let y = size.height / 2
            let startX: CGFloat = 18
            let endX = size.width - 18
            let clamped = CGFloat(max(0, min(1, t)))
            let px = startX + (endX - startX) * clamped
            // Remaining centreline dashes ONLY ahead of the plane nose (matching web .lp-top-track).
            let dashStart = max(startX, px + 12)
            if dashStart < endX {
                var centre = Path()
                centre.move(to: CGPoint(x: dashStart, y: y))
                centre.addLine(to: CGPoint(x: endX, y: y))
                ctx.stroke(centre, with: .color(c.line2), style: StrokeStyle(lineWidth: 2, dash: [8, 8]))
            }
            for i in 0..<3 {
                let yy = 9 + CGFloat(i) * 4
                ctx.fill(Path(CGRect(x: 4, y: yy, width: 7, height: 2)), with: .color(c.line2))
                ctx.fill(Path(CGRect(x: size.width - 11, y: yy, width: 7, height: 2)), with: .color(c.line2))
            }
            let lightStart = min(CGFloat(20), size.width / 2)
            let lightSpan = max(CGFloat(0), size.width - 40)
            if stops > 0 {
                for i in 1...stops {
                    let x = lightStart + lightSpan * CGFloat(i) / CGFloat(stops)
                    let lit = t * Double(stops) >= Double(i) - 0.001
                    let col = lit ? c.ok : c.line2
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 2.6, y: 6 - 2.6, width: 5.2, height: 5.2)), with: .color(col))
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 2.6, y: size.height - 6 - 2.6, width: 5.2, height: 5.2)), with: .color(col))
                }
            }
            let trailEnd = px - 5
            if trailEnd > startX {
                var rolled = Path()
                rolled.move(to: CGPoint(x: startX, y: y))
                rolled.addLine(to: CGPoint(x: trailEnd, y: y))
                ctx.stroke(rolled, with: .color(c.accent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            PlaneDrawing.draw(ctx, at: CGPoint(x: px, y: y), angle: 0, body: c.ink, wing: c.accent)
        }
    }
}

struct RunwayProgress: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let done: Int
    let total: Int
    @State private var progress: Double = 0

    private var target: Double { total == 0 ? 0 : Double(done) / Double(total) }

    var body: some View {
        RunwayCanvas(t: progress, stops: total, c: c)
            .frame(height: 30)
            .onAppear {
                PPMotion.with(PPMotion.hero, reduced: reduceMotion) { progress = target }
            }
            .onChange(of: done) { _ in
                PPMotion.with(PPMotion.hero, reduced: reduceMotion) { progress = target }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(done) of \(total) done")
    }
}

// MARK: Flight clock (timed papers)

struct FlightClock: View {
    @Environment(\.pp) private var c
    let departed: Date
    let length: TimeInterval
    let elapsed: TimeInterval

    private static let hmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private func hm(_ d: Date) -> String {
        Self.hmFormatter.string(from: d)
    }

    var body: some View {
        let late = elapsed > length
        let t = length <= 0 ? 0 : max(0, min(1, elapsed / length))
        let left = Int(abs(length - elapsed))
        HStack(spacing: 8) {
            Text("DEP \(hm(departed))").font(PPFont.mono(11)).foregroundStyle(c.muted)
            Canvas { ctx, size in
                guard size.width >= 12, size.height > 0 else { return }
                let y = size.height / 2
                let px = size.width * CGFloat(t)
                let planeX = max(CGFloat(8), min(max(CGFloat(8), size.width - 8), px))
                let dashStart = planeX + 10
                if dashStart < size.width {
                    var line = Path()
                    line.move(to: CGPoint(x: dashStart, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(line, with: .color(c.line2), style: StrokeStyle(lineWidth: 1.4, dash: [4, 4]))
                }
                let trailEnd = planeX - 3
                if trailEnd > 0 {
                    var done = Path()
                    done.move(to: CGPoint(x: 0, y: y))
                    done.addLine(to: CGPoint(x: trailEnd, y: y))
                    ctx.stroke(done, with: .color(late ? c.bad : c.accent), lineWidth: 2.4)
                }
                PlaneDrawing.draw(ctx, at: CGPoint(x: planeX, y: y), angle: 0, scale: 0.8, body: c.ink, wing: late ? c.bad : c.accent)
            }
            .frame(height: 18)
            Text("ARR \(hm(departed.addingTimeInterval(length)))").font(PPFont.mono(11)).foregroundStyle(late ? c.bad : c.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(late ? "Over time by \(left / 60) minutes" : "\(left / 60) minutes \(left % 60) seconds left")
    }
}

// MARK: Holding pattern (nothing due)

struct HoldingPattern: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var height: CGFloat = 120

    /// Point and heading on a racetrack: two straights joined by two half circles.
    private func track(_ t: Double, in size: CGSize) -> (CGPoint, CGFloat) {
        let w = min(size.width * 0.7, 260)
        let r = min(size.height * 0.32, 34)
        let cx = size.width / 2
        let cy = size.height / 2
        let straight = max(0, w - 2 * r)
        let arc = CGFloat.pi * r
        let total = 2 * straight + 2 * arc
        var d = CGFloat(t - floor(t)) * total
        if d < straight {
            return (CGPoint(x: cx - straight / 2 + d, y: cy - r), 0)
        }
        d -= straight
        if d < arc {
            let a = -CGFloat.pi / 2 + d / r
            return (CGPoint(x: cx + straight / 2 + cos(a) * r, y: cy + sin(a) * r), a + .pi / 2)
        }
        d -= arc
        if d < straight {
            return (CGPoint(x: cx + straight / 2 - d, y: cy + r), .pi)
        }
        d -= straight
        let a = CGFloat.pi / 2 + d / r
        return (CGPoint(x: cx - straight / 2 + cos(a) * r, y: cy + sin(a) * r), a + .pi / 2)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, _ t: Double) {
        var path = Path()
        var u: Double = 0
        path.move(to: track(0, in: size).0)
        while u < 1 {
            u += 0.01
            path.addLine(to: track(min(u, 0.9999), in: size).0)
        }
        path.closeSubpath()
        ctx.stroke(path, with: .color(c.line2), style: StrokeStyle(lineWidth: 1.6, dash: [6, 6]))
        let fix = track(0.62, in: size).0
        ctx.fill(Path(ellipseIn: CGRect(x: fix.x - 4, y: fix.y - 4, width: 8, height: 8)), with: .color(c.accent))
        let pos = track(t, in: size)
        PlaneDrawing.draw(ctx, at: pos.0, angle: pos.1, body: c.ink, wing: c.accent)
    }

    var body: some View {
        Group {
            if reduceMotion {
                Canvas { ctx, size in draw(ctx, size, 0.15) }
            } else {
                TimelineView(.animation) { timeline in
                    let seconds = timeline.date.timeIntervalSinceReferenceDate
                    Canvas { ctx, size in draw(ctx, size, seconds / 7.0) }
                }
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}
