import SwiftUI

/// How much room the current page has. Phones keep the single-column layout; on an iPad
/// (or any width of 700 points or more) pages use two columns and the side rail.
struct PPLayout {
    var width: CGFloat = 390

    /// Two columns fit.
    var wide: Bool { width >= 700 }
    /// Landscape iPad: room for a third column or side-by-side panes.
    var extraWide: Bool { width >= 1000 }
    /// Widest a page's content grows before it is centred.
    var maxContent: CGFloat { wide ? 1180 : 720 }
    var gutter: CGFloat { wide ? 28 : 20 }
}

private struct PPLayoutKey: EnvironmentKey {
    static let defaultValue = PPLayout()
}

extension EnvironmentValues {
    var ppLayout: PPLayout {
        get { self[PPLayoutKey.self] }
        set { self[PPLayoutKey.self] = newValue }
    }
}

/// Measures the space a page gets and hands it down to everything inside.
struct MeasuredLayout<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        GeometryReader { geo in
            content.environment(\.ppLayout, PPLayout(width: geo.size.width))
        }
    }
}

private struct ContentWidth: ViewModifier {
    @Environment(\.ppLayout) private var layout
    let wideMax: CGFloat?

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: layout.wide ? (wideMax ?? layout.maxContent) : 720)
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Centres a page's content: 720 points on a phone, wider on an iPad.
    func ppContentWidth(wide: CGFloat? = nil) -> some View {
        modifier(ContentWidth(wideMax: wide))
    }
}

/// Two columns side by side when there is room, otherwise one after the other.
/// With `rightWidth` the right column has that fixed width; otherwise both share the space.
struct PPColumns<Left: View, Right: View>: View {
    @Environment(\.ppLayout) private var layout
    var spacing: CGFloat
    var rightWidth: CGFloat?
    private let left: Left
    private let right: Right

    init(spacing: CGFloat = 20, rightWidth: CGFloat? = nil, @ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right) {
        self.spacing = spacing
        self.rightWidth = rightWidth
        self.left = left()
        self.right = right()
    }

    var body: some View {
        if layout.wide {
            HStack(alignment: .top, spacing: spacing) {
                VStack(alignment: .leading, spacing: 18) { left }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                if let w = rightWidth {
                    VStack(alignment: .leading, spacing: 18) { right }
                        .frame(width: w, alignment: .topLeading)
                } else {
                    VStack(alignment: .leading, spacing: 18) { right }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 18) {
                left
                right
            }
        }
    }
}

/// Grid columns: one on a phone, two (or more) when there is room.
func ppGridColumns(_ layout: PPLayout, minimum: CGFloat = 340, spacing: CGFloat = 14) -> [GridItem] {
    if !layout.wide { return [GridItem(.flexible(), spacing: spacing, alignment: .top)] }
    let count = max(2, min(3, Int((layout.width - 56) / (minimum + spacing))))
    return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: count)
}

// MARK: Side rail (iPad)

struct RailItem: Identifiable {
    let tag: Int
    let title: String
    let icon: String
    var id: Int { tag }
}

/// The iPad's navigation: a narrow rail down the left side, like the website and the
/// Android tablet app, instead of a tab bar.
struct SideRail: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    let items: [RailItem]

    var body: some View {
        if PPGlass.isOn {
            // iOS 26: a floating glass column, inset from the screen edges.
            column(itemWidth: 72)
                .padding(.bottom, 10)
                .frame(width: 80)
                .frame(maxHeight: .infinity)
                .ppGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), fallback: c.paper)
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
                .frame(width: 92)
        } else {
            column(itemWidth: 80)
                .frame(width: 92)
                .frame(maxHeight: .infinity)
                .background(c.paper.ignoresSafeArea())
                .overlay(alignment: .trailing) {
                    Rectangle().fill(c.line).frame(width: 1).ignoresSafeArea()
                }
        }
    }

    private func column(itemWidth: CGFloat) -> some View {
        VStack(spacing: 6) {
            BrandMark(size: 38)
                .padding(.top, 14)
                .padding(.bottom, 14)
                .accessibilityHidden(true)
            ForEach(items) { item in
                let on = app.tab == item.tag
                Button {
                    if app.tab == item.tag {
                        NotificationCenter.default.post(name: .ppTabReselected, object: item.tag)
                    }
                    app.tab = item.tag
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon)
                            .font(.system(size: 19, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? c.accent : c.muted)
                            .frame(width: 54, height: 32)
                            .background(on ? (PPGlass.isOn ? c.accent.opacity(0.14) : c.surface2) : Color.clear, in: Capsule())
                        Text(item.title)
                            .font(PPFont.body(11, on ? .semibold : .medium))
                            .foregroundStyle(on ? c.ink : c.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(width: itemWidth)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
            Spacer(minLength: 0)
        }
    }
}

extension Notification.Name {
    static let ppTabReselected = Notification.Name("ppTabReselected")
}
