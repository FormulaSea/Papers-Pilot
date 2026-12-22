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
    let id: String
    let tag: Int
    let title: String
    let icon: String
    /// Practice segment this item opens (Questions, Cards, Packs), if any.
    var practice: Int? = nil
    /// Notes shelf this item opens (Notes, IA & EE), if any.
    var shelf: Int? = nil
}

/// The iPad's navigation: a rail down the left side with every section, like the
/// website. On iOS 26 it floats in glass.
struct SideRail: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    let items: [RailItem]

    static let width: CGFloat = 96

    private func isOn(_ item: RailItem) -> Bool {
        guard app.tab == item.tag else { return false }
        if let p = item.practice, app.practiceTab != p { return false }
        if let s = item.shelf, app.notesShelf != s { return false }
        return true
    }

    private func go(_ item: RailItem) {
        if isOn(item) {
            NotificationCenter.default.post(name: .ppTabReselected, object: item.tag)
        }
        if let p = item.practice { app.practiceTab = p }
        if let s = item.shelf { app.notesShelf = s }
        app.tab = item.tag
    }

    var body: some View {
        if PPGlass.isOn {
            column
                .padding(.bottom, 12)
                .frame(width: 80)
                .frame(maxHeight: .infinity)
                .ppGlass(in: RoundedRectangle(cornerRadius: 30, style: .continuous), fallback: c.paper)
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
                .frame(width: SideRail.width)
        } else {
            column
                .padding(.bottom, 12)
                .frame(width: SideRail.width)
                .frame(maxHeight: .infinity)
                .background(c.paper.ignoresSafeArea())
                .overlay(alignment: .trailing) {
                    Rectangle().fill(c.line).frame(width: 1).ignoresSafeArea()
                }
        }
    }

    private var column: some View {
        VStack(spacing: 4) {
            BrandMark(size: 36)
                .padding(.top, 14)
                .padding(.bottom, 10)
                .accessibilityHidden(true)
            ForEach(items) { item in
                railButton(item)
            }
            Spacer(minLength: 0)
            youButton
        }
    }

    private func railButton(_ item: RailItem) -> some View {
        let on = isOn(item)
        return Button {
            go(item)
        } label: {
            VStack(spacing: 3) {
                Group {
                    if item.icon.hasPrefix("nav-") {
                        Image(item.icon).resizable().renderingMode(.template).scaledToFit().frame(width: 22, height: 22)
                    } else {
                        Image(systemName: item.icon).font(.title3.weight(on ? .semibold : .regular))
                    }
                }
                .frame(height: 24)
                Text(item.title)
                    .font(PPFont.body(10.5, on ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? c.ink : c.muted)
            .frame(width: 66)
            .padding(.vertical, 7)
            .background(on ? c.ink.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private var youButton: some View {
        let on = app.tab == 3
        let name = app.user?.firstName ?? ""
        let initial = name.isEmpty ? "Y" : String(name.prefix(1)).uppercased()
        return Button {
            go(RailItem(id: "you", tag: 3, title: "You", icon: "person"))
        } label: {
            VStack(spacing: 3) {
                Text(initial)
                    .font(PPFont.display(14, .semibold))
                    .foregroundStyle(c.onPrimary)
                    .frame(width: 34, height: 34)
                    .background(c.primary, in: Circle())
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(app.offline ? c.line2 : c.ok)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().strokeBorder(c.paper, lineWidth: 2))
                    }
                Text("You").font(PPFont.body(10.5, on ? .semibold : .medium)).foregroundStyle(on ? c.ink : c.muted)
            }
            .frame(width: 66)
            .padding(.vertical, 7)
            .background(on ? c.ink.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("You")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

extension Notification.Name {
    static let ppTabReselected = Notification.Name("ppTabReselected")
}
