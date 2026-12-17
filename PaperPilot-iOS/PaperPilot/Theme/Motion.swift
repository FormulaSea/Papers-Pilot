import SwiftUI

/// Shared PaperPilot motion tokens aligned with Web (`studio.css`) and Flutter (`PPMotion`).
///
/// Always route animations through [anim(_:reduced:)] or [with(_:reduced:_:)] so
/// `@Environment(\.accessibilityReduceMotion)` is honoured everywhere.
enum PPMotion {
    static let instant: Animation = .timingCurve(0.22, 1, 0.36, 1, duration: 0.08)
    static let short: Animation = .timingCurve(0.22, 1, 0.36, 1, duration: 0.15)
    static let medium: Animation = .timingCurve(0.22, 1, 0.36, 1, duration: 0.24)
    static let long: Animation = .timingCurve(0.22, 1, 0.36, 1, duration: 0.36)
    static let hero: Animation = .timingCurve(0.22, 1, 0.36, 1, duration: 0.55)
    static let easeInOut: Animation = .timingCurve(0.45, 0, 0.2, 1, duration: 0.24)
    static let spring: Animation = .timingCurve(0.34, 1.32, 0.64, 1, duration: 0.36)

    /// Subtle active press scale matching web's `:active` scale (0.98) and Flutter's `PPMotion.pressScale`.
    static let pressScale: CGFloat = 0.98

    /// Returns `nil` when Reduce Motion is active, otherwise `animation`.
    static func anim(_ animation: Animation = medium, reduced: Bool) -> Animation? {
        reduced ? nil : animation
    }

    /// Runs `body` inside `withAnimation` unless Reduce Motion is active.
    @discardableResult
    static func with<Result>(
        _ animation: Animation = medium,
        reduced: Bool,
        _ body: () throws -> Result
    ) rethrows -> Result {
        if reduced {
            return try body()
        }
        return try withAnimation(animation, body)
    }
}
