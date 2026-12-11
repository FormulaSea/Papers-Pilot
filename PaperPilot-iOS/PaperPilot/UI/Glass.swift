import SwiftUI
import UIKit

/// "iPad" or "iPhone", for wording such as "saved on this iPad".
enum PPDevice {
    static var noun: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
}

// Liquid Glass (iOS 26) with the old flat look as the fallback.
//
// Everything here compiles with Xcode 16 as well as Xcode 26: the iOS 26 calls
// sit behind `#if compiler(>=6.2)` (Xcode 26's Swift) and `#available(iOS 26)`.
// Built with Xcode 26.x, iOS 26 devices get glass; iOS 16–25 keep the paper look.
// Glass follows the system's Reduce Transparency and Increase Contrast settings
// by itself, so there is nothing extra to switch here.

enum PPGlass {
    /// True when this build and this device can draw Liquid Glass.
    static var isOn: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { return true }
        #endif
        return false
    }
}

extension View {
    /// A glass surface in `shape` on iOS 26; otherwise a flat fill with an
    /// optional hairline border, exactly as before.
    @ViewBuilder
    func ppGlass<S: InsettableShape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false,
        fallback: Color,
        border: Color? = nil
    ) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self.ppFlat(in: shape, fill: fallback, border: border)
        }
        #else
        self.ppFlat(in: shape, fill: fallback, border: border)
        #endif
    }

    @ViewBuilder
    fileprivate func ppFlat<S: InsettableShape>(in shape: S, fill: Color, border: Color?) -> some View {
        if let border {
            self.background(fill, in: shape).overlay(shape.strokeBorder(border, lineWidth: 1))
        } else {
            self.background(fill, in: shape)
        }
    }

    /// A drop shadow for floating things, only where there is no glass
    /// (glass draws its own depth).
    @ViewBuilder
    func ppFloatShadow(_ opacity: Double = 0.18, radius: CGFloat = 12, y: CGFloat = 6) -> some View {
        if PPGlass.isOn {
            self
        } else {
            self.shadow(color: Color.black.opacity(opacity), radius: radius, y: y)
        }
    }

    /// iOS 26: the tab bar shrinks while you scroll down a page.
    @ViewBuilder
    func ppTabBarMinimizes() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// A bottom bar that floats over the page in glass on iOS 26 (content
    /// scrolls underneath it), and sits below the page as a paper strip before.
    @ViewBuilder
    func ppBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if PPGlass.isOn {
            self.safeAreaInset(edge: .bottom, spacing: 0) { bar() }
        } else {
            VStack(spacing: 0) {
                self
                bar()
            }
        }
    }
}

/// Groups nearby glass shapes so they blend and morph into each other on
/// iOS 26. Before iOS 26 it just shows its content.
struct PPGlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}
