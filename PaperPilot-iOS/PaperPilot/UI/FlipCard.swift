import SwiftUI

/// A card with two faces that turns over in 3D. Both faces take the size of the
/// larger one, so the card doesn't jump when it turns. With Reduce Motion on, the
/// faces cross-fade instead of turning.
struct FlipCard<Front: View, Back: View>: View {
    var flipped: Bool
    /// Turn around the vertical axis (a card) or the horizontal one (a row).
    var vertical = true
    let front: Front
    let back: Back

    init(flipped: Bool, vertical: Bool = true, @ViewBuilder front: () -> Front, @ViewBuilder back: () -> Back) {
        self.flipped = flipped
        self.vertical = vertical
        self.front = front()
        self.back = back()
    }

    var body: some View {
        EqualStack {
            front
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .modifier(FlipFace(angle: flipped ? 180 : 0, vertical: vertical))
            back
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .modifier(FlipFace(angle: flipped ? 0 : -180, vertical: vertical))
        }
    }
}

enum Flip {
    /// The spring a card turns with.
    static let turn = Animation.spring(response: 0.52, dampingFraction: 0.8)
}

/// Lays its views on top of each other, all at the size of the largest one,
/// also inside a scroll view (where a ZStack would leave the smaller face short).
private struct EqualStack: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? sizes.map(\.width).max() ?? 0
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            view.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// One face of a FlipCard: visible while it faces you (under 90°).
private struct FlipFace: ViewModifier, Animatable {
    var angle: Double
    let vertical: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        let facing = abs(angle) < 90
        if reduceMotion {
            content
                .opacity(max(0, 1 - abs(angle) / 90))
                .allowsHitTesting(facing)
                .accessibilityHidden(!facing)
        } else {
            content
                .opacity(facing ? 1 : 0)
                .rotation3DEffect(.degrees(angle), axis: vertical ? (0, 1, 0) : (1, 0, 0), perspective: 0.42)
                .allowsHitTesting(facing)
                .accessibilityHidden(!facing)
        }
    }
}
