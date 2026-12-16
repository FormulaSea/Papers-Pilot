import SwiftUI

// MARK: The v5 design language (canvas "Full redesign · Dec 16")
//
// One card style, iOS grouped lists, 32 pt large titles, one dark primary button per screen.

extension View {
    /// White card, 20 pt corners, hairline edge.
    func v5Card(_ c: Palette, radius: CGFloat = 20, padding: CGFloat? = nil) -> some View {
        self
            .padding(padding ?? 0)
            .background(c.paper, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            .shadow(color: c.dark ? .clear : Color(hex: 0x14213D).opacity(0.04), radius: 1, y: 1)
    }
}

/// "Today" with the date above it and buttons on the right.
struct LargeTitle<Trailing: View>: View {
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    let title: String
    var subtitle: String = ""
    let trailing: Trailing

    init(_ title: String, subtitle: String = "", @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(PPFont.body(14, .medium))
                        .foregroundStyle(c.muted)
                        .lineLimit(1)
                }
                Text(title)
                    .font(PPFont.display(layout.wide ? 34 : 32, .bold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { trailing }
                .padding(.bottom, 2)
        }
    }
}

extension LargeTitle where Trailing == EmptyView {
    init(_ title: String, subtitle: String = "") {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

/// A round button for the title bar (search, filters, settings).
struct V5IconButton: View {
    @Environment(\.pp) private var c
    let icon: String
    let label: String
    var size: CGFloat = 40
    var badge: Int = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(c.ink)
                .frame(width: size, height: size)
                .ppGlass(in: Circle(), interactive: true, fallback: c.paper, border: c.line)
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text("\(badge)")
                            .font(PPFont.body(11, .bold))
                            .foregroundStyle(c.onAccent)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(c.accent, in: Capsule())
                            .offset(x: 3, y: -3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(badge > 0 ? "\(label), \(badge)" : label)
    }
}

/// Your initial, with a dot that says whether you are synced.
struct V5Avatar: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    var size: CGFloat = 40

    var body: some View {
        let name = app.user?.firstName ?? ""
        Text(name.isEmpty ? "Y" : String(name.prefix(1)).uppercased())
            .font(PPFont.display(size * 0.42, .bold))
            .foregroundStyle(c.onPrimary)
            .frame(width: size, height: size)
            .background(c.primary, in: Circle())
            .overlay(alignment: .bottomTrailing) {
                Circle()
                    .fill(app.offline ? c.line2 : Color(hex: 0x22A05A))
                    .frame(width: size * 0.28, height: size * 0.28)
                    .overlay(Circle().strokeBorder(c.bg, lineWidth: 2))
            }
            .accessibilityHidden(true)
    }
}

/// "‹ Physics   A.1 Kinematics   [buttons]".
struct V5BackBar<Trailing: View>: View {
    @Environment(\.pp) private var c
    let back: String
    var title: String = ""
    var subtitle: String = ""
    let onBack: () -> Void
    let trailing: Trailing

    init(_ back: String, title: String = "", subtitle: String = "", onBack: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.back = back
        self.title = title
        self.subtitle = subtitle
        self.onBack = onBack
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                    Text(back).font(PPFont.body(15, .semibold)).lineLimit(1)
                }
                .foregroundStyle(c.ink)
                .padding(.leading, 8)
                .padding(.trailing, 14)
                .frame(height: 40)
                .ppGlass(in: Capsule(), interactive: true, fallback: c.paper, border: c.line)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Back to \(back)")
            VStack(spacing: 1) {
                if !title.isEmpty {
                    Text(title).font(PPFont.body(16, .bold)).foregroundStyle(c.ink).lineLimit(1)
                }
                if !subtitle.isEmpty {
                    Text(subtitle).font(PPFont.body(12, .medium)).foregroundStyle(c.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) { trailing }
        }
    }
}

extension V5BackBar where Trailing == EmptyView {
    init(_ back: String, title: String = "", subtitle: String = "", onBack: @escaping () -> Void) {
        self.init(back, title: title, subtitle: subtitle, onBack: onBack) { EmptyView() }
    }
}

/// "Today's plan            Edit".
struct V5Section: View {
    @Environment(\.pp) private var c
    let title: String
    var action: String = ""
    var onAction: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(PPFont.display(20, .bold))
                .foregroundStyle(c.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            if let onAction = onAction, !action.isEmpty {
                Button(action, action: onAction)
                    .font(PPFont.body(14, .semibold))
                    .foregroundStyle(c.accent)
                    .frame(minHeight: 36)
            }
        }
        .padding(.horizontal, 4)
    }
}

/// Small grey caps over a group ("A · SPACE, TIME AND MOTION").
struct V5Caption: View {
    @Environment(\.pp) private var c
    let text: String
    var color: Color? = nil

    var body: some View {
        Text(text.uppercased())
            .font(PPFont.body(12, .semibold))
            .tracking(0.3)
            .foregroundStyle(color ?? c.muted)
            .lineLimit(1)
    }
}

/// A grouped list: rows in one white card, hairlines between them.
struct V5List<Content: View>: View {
    @Environment(\.pp) private var c
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) { content }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .v5Card(c)
    }
}

/// One row of a grouped list.
struct V5Row<Lead: View, Trail: View>: View {
    @Environment(\.pp) private var c
    let title: String
    var subtitle: String = ""
    var last = false
    var chevron = true
    let lead: Lead
    let trail: Trail

    init(_ title: String, subtitle: String = "", last: Bool = false, chevron: Bool = true,
         @ViewBuilder lead: () -> Lead, @ViewBuilder trail: () -> Trail) {
        self.title = title
        self.subtitle = subtitle
        self.last = last
        self.chevron = chevron
        self.lead = lead()
        self.trail = trail()
    }

    var body: some View {
        HStack(spacing: 12) {
            lead
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink).lineLimit(2).multilineTextAlignment(.leading)
                if !subtitle.isEmpty {
                    Text(subtitle).font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trail
            if chevron {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(c.muted.opacity(0.7))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 16) }
        }
    }
}

extension V5Row where Trail == EmptyView {
    init(_ title: String, subtitle: String = "", last: Bool = false, chevron: Bool = true, @ViewBuilder lead: () -> Lead) {
        self.init(title, subtitle: subtitle, last: last, chevron: chevron, lead: lead) { EmptyView() }
    }
}

/// A rounded square with an SF Symbol in a soft tint.
struct V5LeadIcon: View {
    let icon: String
    let tint: Color
    var size: CGFloat = 34
    var background: Color? = nil

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(background ?? tint.opacity(0.10), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The subject's symbol in its colour on a soft tint.
struct V5SubjectIcon: View {
    @Environment(\.pp) private var c
    let subject: String
    var size: CGFloat = 38

    var body: some View {
        V5LeadIcon(icon: Syllabus.symbol(subject), tint: BannerArt.tone(subject, dark: c.dark), size: size)
    }
}

/// A thin rounded progress bar.
struct V5Bar: View {
    @Environment(\.pp) private var c
    let value: Double
    var tint: Color? = nil
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(c.surface2)
                Capsule().fill(tint ?? c.accent).frame(width: max(value > 0 ? height : 0, g.size.width * CGFloat(min(1, max(0, value)))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A ring with the percentage in the middle.
struct V5Ring: View {
    @Environment(\.pp) private var c
    let value: Double?
    var size: CGFloat = 44
    var line: CGFloat = 4.5
    var tint: Color? = nil
    var label = true

    var body: some View {
        ZStack {
            Circle().stroke(c.surface2, lineWidth: line)
            Circle()
                .trim(from: 0, to: CGFloat(min(1, max(0, value ?? 0))))
                .stroke(tint ?? V5.masteryTint(value, c), style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if label {
                Text(value == nil ? "—" : "\(Int(((value ?? 0) * 100).rounded()))%")
                    .font(PPFont.body(size * 0.26, .bold))
                    .foregroundStyle(c.ink)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(line / 2)
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(value == nil ? "Not practised yet" : "\(Int(((value ?? 0) * 100).rounded())) percent")
    }
}

/// A big number with a label under it, in a card.
struct V5Stat: View {
    @Environment(\.pp) private var c
    let value: String
    let label: String
    var tint: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(PPFont.display(24, .bold)).foregroundStyle(tint ?? c.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(PPFont.body(12.5, .medium)).foregroundStyle(c.muted).lineLimit(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c, radius: 18)
        .accessibilityElement(children: .combine)
    }
}

enum V5 {
    /// Red under 35%, amber under 65%, green above; grey when never practised.
    static func masteryTint(_ value: Double?, _ c: Palette) -> Color {
        guard let v = value else { return c.line2 }
        return v < 0.35 ? c.bad : (v < 0.65 ? c.warn : c.ok)
    }
}
