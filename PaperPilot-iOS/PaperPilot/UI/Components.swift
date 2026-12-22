import SwiftUI
import UIKit

// MARK: Text

/// Small upper-case label in the mono face ("TODAY'S PLAN").
struct MonoLabel: View {
    @Environment(\.pp) private var c
    let text: String
    var color: Color?

    init(_ text: String, color: Color? = nil) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text.uppercased())
            .font(PPFont.mono(11))
            .tracking(0.7)
            .foregroundStyle(color ?? c.muted)
    }
}

struct SectionHead: View {
    @Environment(\.pp) private var c
    let title: String
    var actionLabel: String?
    var action: (() -> Void)?

    init(_ title: String, actionLabel: String? = nil, action: (() -> Void)? = nil) {
        self.title = title
        self.actionLabel = actionLabel
        self.action = action
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(PPFont.display(19, .semibold))
                .foregroundStyle(c.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let label = actionLabel, let action = action {
                Button(action: action) {
                    Text(label)
                        .font(PPFont.body(14))
                        .foregroundStyle(c.muted)
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: Buttons

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration)
    }

    private struct PressBody: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        let configuration: Configuration

        var body: some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.72 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? PPMotion.pressScale : 1)
                .animation(PPMotion.anim(PPMotion.instant, reduced: reduceMotion), value: configuration.isPressed)
        }
    }
}

enum ButtonKind {
    case primary, secondary, ghost, danger
}

/// The app's button. Never shorter than 44 pt, so it is always easy to hit.
struct PPButton: View {
    @Environment(\.pp) private var c
    @Environment(\.isEnabled) private var enabled
    let title: String
    var kind: ButtonKind
    var icon: String?
    var trailingIcon: String?
    var expand: Bool
    var busy: Bool
    var height: CGFloat
    let action: () -> Void

    init(
        _ title: String,
        kind: ButtonKind = .secondary,
        icon: String? = nil,
        trailingIcon: String? = nil,
        expand: Bool = false,
        busy: Bool = false,
        height: CGFloat = 46,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.kind = kind
        self.icon = icon
        self.trailingIcon = trailingIcon
        self.expand = expand
        self.busy = busy
        self.height = max(44, height)
        self.action = action
    }

    private var fg: Color {
        switch kind {
        case .primary: return c.onPrimary
        case .secondary, .ghost: return c.ink
        case .danger: return c.bad
        }
    }

    private var bg: Color {
        switch kind {
        case .primary: return c.primary
        case .secondary: return c.paper
        case .ghost: return Color.clear
        case .danger: return c.badSoft
        }
    }

    private var border: Color {
        switch kind {
        case .secondary: return c.line2
        default: return Color.clear
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(fg)
                } else if let icon = icon {
                    Image(systemName: icon).font(.subheadline.weight(.semibold))
                }
                Text(title)
                    .font(PPFont.body(15, .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let trailing = trailingIcon {
                    Image(systemName: trailing).font(.subheadline.weight(.semibold))
                }
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 16)
            .frame(maxWidth: expand ? .infinity : nil, minHeight: height)
            .modifier(ButtonSurface(bg: bg, border: border))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(PressStyle())
        .disabled(busy)
    }
}

/// A chosen chip stays solid; the others are clear glass on iOS 26.
private struct ChipSurface: ViewModifier {
    @Environment(\.pp) private var c
    let selected: Bool

    func body(content: Content) -> some View {
        if selected {
            content.background(c.primary, in: Capsule())
        } else {
            content.background(c.paper, in: Capsule()).overlay(Capsule().strokeBorder(c.line2, lineWidth: 1))
        }
    }
}

/// The fill behind a PPButton: the website's rounded rectangle.
private struct ButtonSurface: ViewModifier {
    let bg: Color
    let border: Color

    func body(content: Content) -> some View {
        content
            .background(bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(border, lineWidth: 1))
    }
}

/// Pill used for filters and choices.
struct Chip: View {
    @Environment(\.pp) private var c
    let title: String
    var selected: Bool
    var icon: String?
    let action: () -> Void

    init(_ title: String, selected: Bool = false, icon: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.selected = selected
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon = icon {
                    Image(systemName: icon).font(.footnote.weight(.medium))
                }
                Text(title).font(PPFont.body(14, selected ? .semibold : .medium)).lineLimit(1)
            }
            .foregroundStyle(selected ? c.onPrimary : c.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .modifier(ChipSurface(selected: selected))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Segmented control in the app's own look, for 2–3 choices.
struct Segmented<T: Hashable>: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let options: [(T, String)]
    @Binding var value: T
    /// The chosen part in solid ink (sign-in) instead of white.
    var solid = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let on = option.0 == value
                Button {
                    PPMotion.with(PPMotion.short, reduced: reduceMotion) { value = option.0 }
                } label: {
                    Text(option.1)
                        .font(PPFont.body(14, on ? .semibold : .regular))
                        .foregroundStyle(on ? (solid ? c.onPrimary : c.ink) : c.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(solid ? c.primary : c.paper)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .modifier(SegmentTrack())
    }
}

/// The website's grey rounded track.
private struct SegmentTrack: ViewModifier {
    @Environment(\.pp) private var c

    func body(content: Content) -> some View {
        content.background(c.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: Containers

/// A rectangle with its own radius per corner (folder tabs and the sheets under them); iOS 16 has no built-in one.
struct UnevenRoundedRectangleShape: Shape {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    /// The top right corner, when it differs from `top`.
    var trailingTop: CGFloat? = nil

    func path(in r: CGRect) -> Path {
        let tr = min(trailingTop ?? top, min(r.width, r.height) / 2)
        let tl = min(top, min(r.width, r.height) / 2)
        let b = min(bottom, min(r.width, r.height) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + tl, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY))
        p.addArc(center: CGPoint(x: r.maxX - tr, y: r.minY + tr), radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - b))
        p.addArc(center: CGPoint(x: r.maxX - b, y: r.maxY - b), radius: b, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX + b, y: r.maxY))
        p.addArc(center: CGPoint(x: r.minX + b, y: r.maxY - b), radius: b, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + tl))
        p.addArc(center: CGPoint(x: r.minX + tl, y: r.minY + tl), radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// White (or dark paper) card with a hairline border.
struct PPCard<Content: View>: View {
    @Environment(\.pp) private var c
    var padding: CGFloat
    var radius: CGFloat
    let content: Content

    init(padding: CGFloat = 16, radius: CGFloat = 16, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.radius = radius
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(c.paper, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }
}

/// Lays children out left to right and wraps to the next line when the row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? CGFloat.greatestFiniteMagnitude
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth + 0.5 {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width
            widest = max(widest, x)
            x += spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            // half a point of slack: the width measured above can come back rounded down
            if x > bounds.minX && x + size.width > bounds.maxX + 0.5 {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: Progress

struct AccentBar: View {
    @Environment(\.pp) private var c
    let value: Double
    var height: CGFloat = 5
    var color: Color?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(c.line)
                Capsule().fill(color ?? c.accent).frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Ring for a mastery value in 0…1. `nil` means not started, which is different from 0%.
struct MasteryRing: View {
    @Environment(\.pp) private var c
    let value: Double?
    var size: CGFloat = 44
    var lineWidth: CGFloat = 4
    var showLabel: Bool = false

    var body: some View {
        ZStack {
            Circle().stroke(c.line, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(max(0, min(1, value ?? 0))))
                .stroke(c.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if showLabel {
                Text(value == nil ? "—" : "\(Int(((value ?? 0) * 100).rounded()))%")
                    .font(PPFont.display(size * 0.24, .bold))
                    .foregroundStyle(c.accent)
            }
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: States

struct LoadingView: View {
    var body: some View {
        LanternLoader()
            .frame(maxWidth: .infinity, minHeight: 140)
    }
}

struct MessageView: View {
    @Environment(\.pp) private var c
    let title: String
    var message: String?
    var actionLabel: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(PPFont.display(20, .semibold))
                .foregroundStyle(c.ink)
                .multilineTextAlignment(.center)
            if let message = message {
                Text(message)
                    .font(PPFont.body(14))
                    .foregroundStyle(c.muted)
                    .multilineTextAlignment(.center)
            }
            if let label = actionLabel, let action = action {
                PPButton(label, action: action).padding(.top, 8)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

struct ToastView: View {
    @Environment(\.pp) private var c
    let text: String

    var body: some View {
        Text(text)
            .font(PPFont.body(14, .medium))
            .foregroundStyle(c.onPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .ppGlass(in: Capsule(), tint: c.primary, fallback: c.primary)
            .ppFloatShadow(0.2, radius: 12, y: 4)
            .padding(.horizontal, 20)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: Images from the server

final class ImageStore {
    static let shared = ImageStore()
    private let cache = NSCache<NSString, UIImage>()

    init() { cache.countLimit = 80 }

    func cached(_ url: String) -> UIImage? { cache.object(forKey: url as NSString) }

    func load(_ url: String) async -> UIImage? {
        if let hit = cached(url) { return hit }
        // Pictures already seen are kept on the phone, so they also show without a connection.
        if let saved = Offline.shared.image(url), let img = UIImage(data: saved) {
            cache.setObject(img, forKey: url as NSString)
            return img
        }
        guard let data = try? await API.shared.data(url), let img = UIImage(data: data) else { return nil }
        cache.setObject(img, forKey: url as NSString)
        Offline.shared.storeImage(url, data)
        return img
    }
}

/// A question or markscheme scan. Keeps its height once loaded so lists don't jump.
struct RemoteImage: View {
    @Environment(\.pp) private var c
    let url: String
    /// 0 for slices of one scan that sit edge to edge.
    var corner: CGFloat = 8
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let img = image ?? ImageStore.shared.cached(url) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            } else if failed {
                Text("Couldn't load this image. Pull down to try again.")
                    .font(PPFont.body(13))
                    .foregroundStyle(c.muted)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ProgressView().tint(c.accent).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            if ImageStore.shared.cached(url) != nil { return }
            let img = await ImageStore.shared.load(url)
            image = img
            failed = img == nil
        }
        .accessibilityLabel("Question image")
    }
}

/// A scanned question or markscheme: its slices joined with no gap, on one white sheet,
/// so it reads like the paper (the website's q-img-frame).
struct ScanSheet: View {
    @Environment(\.pp) private var c
    let urls: [String]
    var corner: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            ForEach(urls, id: \.self) { url in
                RemoteImage(url: url, corner: 0)
            }
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(urls.count > 1 ? "Scanned paper, \(urls.count) parts" : "Scanned paper")
    }
}

// MARK: Fields

extension View {
    /// The app's text field look.
    func ppField(_ c: Palette) -> some View {
        self
            .font(PPFont.body(16))
            .foregroundStyle(c.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.line2, lineWidth: 1))
    }

    /// Standard page background and horizontal padding.
    func ppPage(_ c: Palette) -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: c.topStrip) }
            .background(ThemeBackdrop())
            // Keeps scrolled content from showing through behind the clock and battery.
            .overlay(alignment: .top) { ThemeTopEdge() }
    }
}

// MARK: Page scrolling

/// A page's scroll view. With sample data it can open at a named section
/// (`-PPAnchor subjects`), which is how the lower half of a screen gets checked.
struct PageScroll<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content
            }
            .task {
                guard API.shared.demo, let anchor = Launch.anchor, !anchor.isEmpty else { return }
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                proxy.scrollTo(anchor, anchor: .top)
            }
        }
    }
}


/// A label with its icon after the text ("Drill them →").
struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}

/// The last seven days as dots, darker for busier days, with today ringed.
struct WeekDots: View {
    @Environment(\.pp) private var c
    let days: [J]
    var size: CGFloat = 24

    var body: some View {
        let letters = ["S", "M", "T", "W", "T", "F", "S"]
        let alphas: [Double] = [0.0, 0.3, 0.55, 0.8, 1.0]
        HStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { idx, day in
                let count = day["attempts"].int(day["count"].int)
                let wp = day["weighted_points"].int(count)
                let rawLvl = day["level"].exists ? day["level"].int : (wp <= 0 ? 0 : (wp < 5 ? 1 : (wp < 12 ? 2 : (wp < 24 ? 3 : 4))))
                let lvl = min(4, max(count > 0 ? 1 : 0, rawLvl))
                let isToday = day["is_today"].bool || idx == days.count - 1
                let wd: String = {
                    guard let dt = Dates.parse(day["date"].string) else { return "" }
                    let w = Calendar.current.component(.weekday, from: dt) - 1
                    return (w >= 0 && w < letters.count) ? letters[w] : ""
                }()
                VStack(spacing: 5) {
                    Circle()
                        .fill(lvl == 0 ? c.paper : c.accent.opacity(alphas[lvl]))
                        .frame(width: size, height: size)
                        .overlay(
                            Circle().strokeBorder(isToday ? c.ink : (lvl == 0 ? c.line2 : Color.clear), lineWidth: isToday ? 2 : 1.4)
                        )
                    Text(wd)
                        .font(PPFont.body(11, isToday ? .semibold : .regular))
                        .foregroundStyle(isToday ? c.ink : c.muted)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last seven days of practice")
    }
}
