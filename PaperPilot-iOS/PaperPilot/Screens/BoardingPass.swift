import SwiftUI

/// Today's "next up" card, drawn as a Paper Pilot Air boarding pass (as on Android):
/// route, topic, figures, a perforated tear line, and a stub with the board button
/// and a barcode. Slide the stub to tear it off and start. On iPad it lies sideways,
/// with the stub on the right.
struct BoardingPass: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let subject: String
    let topic: String
    let action: String
    let minutes: Int
    let mastery: String
    let tried: Int
    let flight: String
    var level = ""
    var sideways = false
    let onBoard: () -> Void
    let onNotes: () -> Void

    @State private var tear: CGFloat = 0

    private var code: String { Syllabus.airportCode(subject) }
    var body: some View {
        Group {
            if sideways {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        headerStrip
                        details.padding(18)
                    }
                    .frame(maxWidth: .infinity)
                    VerticalPerforation(notch: c.bg)
                    sideStub
                        .padding(16)
                        .frame(width: 250)
                        .offset(x: tear)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    headerStrip
                    details.padding(EdgeInsets(top: 14, leading: 16, bottom: 6, trailing: 16))
                    Perforation(notch: c.bg)
                    stub
                        .padding(EdgeInsets(top: 2, leading: 16, bottom: 14, trailing: 16))
                        .offset(x: tear)
                }
            }
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private var headerStrip: some View {
        HStack(spacing: 6) {
            Image(systemName: "airplane").font(.system(size: 11, weight: .semibold)).foregroundStyle(c.accent)
            Text("Paper Pilot Air · Boarding pass")
                .font(PPFont.mono(10.5))
                .tracking(1.1)
                .textCase(.uppercase)
                .foregroundStyle(c.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 6)
            Text(level.isEmpty ? flight : "\(flight) · \(level)")
                .font(PPFont.mono(10.5))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(c.paper, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(c.accentSoft)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Next up. Boarding pass \(flight)")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(code).font(PPFont.display(sideways ? 32 : 28, .bold)).foregroundStyle(c.ink)
                    Text(Syllabus.shortSubject(subject)).font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(1)
                }
                VStack(spacing: 2) {
                    RouteLine().frame(height: 14)
                    Text("\(minutes)m flight").font(PPFont.mono(10)).foregroundStyle(c.muted)
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(code).font(PPFont.display(sideways ? 32 : 28, .bold)).foregroundStyle(c.accent)
                    MonoLabel("Target")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Syllabus.shortSubject(subject)), \(minutes) minute flight")
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: Syllabus.symbol(subject))
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(c.ink)
                    .frame(width: 44, height: 44)
                    .background(c.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(topic.isEmpty ? Syllabus.shortSubject(subject) : topic)
                        .font(PPFont.display(sideways ? 21 : 19, .semibold))
                        .foregroundStyle(c.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(action.isEmpty ? "Practice" : action)
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                        .lineLimit(2)
                }
            }
            HStack(alignment: .top) {
                figure("Mastery", mastery)
                figure("Tried", "\(tried)")
                figure("Flight time", "\(minutes) min")
            }
            .padding(.top, 10)
            .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
        }
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            MonoLabel(label)
            Text(value).font(PPFont.display(18, .semibold)).foregroundStyle(c.ink).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The stub when the pass lies sideways: button across the full width, notes and
    /// barcode underneath.
    private var sideStub: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Slide to tear", systemImage: "scissors")
                    .font(PPFont.mono(10.5))
                    .foregroundStyle(c.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                MonoLabel("Gate · \(minutes)m")
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            PPButton("Board & Practice", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 50, action: onBoard)
            HStack(spacing: 10) {
                Button(action: onNotes) {
                    Label("Notes", systemImage: "book")
                        .font(PPFont.body(14, .medium))
                        .foregroundStyle(c.ink)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .ppGlass(in: Capsule(), interactive: true, fallback: c.paper, border: c.line)
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Open notes for \(Syllabus.shortSubject(subject))")
                TicketBarcode(seed: flight + topic)
                    .frame(height: 22)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .gesture(tearGesture)
    }

    private var tearGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in tear = max(0, min(140, v.translation.width)) }
            .onEnded { v in
                if v.translation.width > 110 {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onBoard()
                }
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { tear = 0 }
            }
    }

    private var stub: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Slide to tear", systemImage: "scissors")
                    .font(PPFont.mono(10.5))
                    .foregroundStyle(c.muted)
                    .labelStyle(.titleAndIcon)
                Spacer(minLength: 4)
                MonoLabel("Gate · \(minutes)m")
            }
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                PPButton("Board & Practice", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 50, action: onBoard)
                Button(action: onNotes) {
                    Image(systemName: "book")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(c.ink)
                        .frame(width: 50, height: 50)
                        .ppGlass(in: Circle(), interactive: true, fallback: c.paper, border: c.line)
                        .contentShape(Circle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Open notes for \(Syllabus.shortSubject(subject))")
            }
            HStack(spacing: 10) {
                TicketBarcode(seed: flight + topic)
                    .frame(height: 22)
                    .accessibilityHidden(true)
                Text(flight).font(PPFont.mono(10.5)).foregroundStyle(c.muted).accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .gesture(tearGesture)
    }
}

/// The dotted route with a plane between two airport codes.
private struct RouteLine: View {
    @Environment(\.pp) private var c

    var body: some View {
        Canvas { ctx, size in
            let y = size.height / 2
            ctx.stroke(Path(ellipseIn: CGRect(x: 0, y: y - 3, width: 6, height: 6)), with: .color(c.muted), lineWidth: 1.2)
            var line = Path()
            line.move(to: CGPoint(x: 9, y: y))
            line.addLine(to: CGPoint(x: size.width - 9, y: y))
            ctx.stroke(line, with: .color(c.line2), lineWidth: 1)
            ctx.fill(Path(ellipseIn: CGRect(x: size.width - 7, y: y - 3.5, width: 7, height: 7)), with: .color(c.accent))
            let mid = size.width / 2
            var plane = Path()
            plane.move(to: CGPoint(x: mid + 9, y: y))
            plane.addLine(to: CGPoint(x: mid - 7, y: y - 6))
            plane.addLine(to: CGPoint(x: mid - 3, y: y))
            plane.addLine(to: CGPoint(x: mid - 7, y: y + 6))
            plane.closeSubpath()
            ctx.fill(plane, with: .color(c.accent))
        }
    }
}

/// A barcode that is always the same for the same flight.
struct TicketBarcode: View {
    @Environment(\.pp) private var c
    let seed: String

    var body: some View {
        Canvas { ctx, size in
            var state: UInt32 = seed.unicodeScalars.reduce(2166136261) { ($0 ^ $1.value) &* 16777619 }
            func next() -> UInt32 {
                state = state &* 1664525 &+ 1013904223
                return state >> 16
            }
            var x: CGFloat = 0
            while x < size.width {
                let w = CGFloat(1 + next() % 3)
                ctx.fill(Path(CGRect(x: x, y: 0, width: min(w, size.width - x), height: size.height)), with: .color(c.muted))
                x += w + CGFloat(1 + next() % 3)
            }
        }
    }
}

/// The tear line between the ticket and the stub when the pass lies sideways.
struct VerticalPerforation: View {
    @Environment(\.pp) private var c
    var notch: Color

    var body: some View {
        Canvas { ctx, size in
            let x = size.width / 2
            var dash = Path()
            dash.move(to: CGPoint(x: x, y: 16))
            dash.addLine(to: CGPoint(x: x, y: size.height - 16))
            ctx.stroke(dash, with: .color(c.line2), style: StrokeStyle(lineWidth: 1.4, dash: [5, 5]))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 11, y: -11, width: 22, height: 22)), with: .color(notch))
            ctx.fill(Path(ellipseIn: CGRect(x: x - 11, y: size.height - 11, width: 22, height: 22)), with: .color(notch))
        }
        .frame(width: 22)
        .accessibilityHidden(true)
    }
}
