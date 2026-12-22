import SwiftUI

/// A topic's cover drawing, as on the website's notebooks: picked from the topic's title, with a small
/// tilt of its own so no two covers on a shelf look the same.
struct TopicCover: View {
    @Environment(\.pp) private var c
    let subject: String
    let title: String
    var code: String = ""
    let tone: Color

    var body: some View {
        let pick = TopicCoverPick.make(subject: subject, title: title, code: code)
        GeometryReader { geo in
            let u = min(geo.size.width / 120, geo.size.height / 92)
            ZStack {
                if let img = WebArt.image("\(pick.file)_\(c.dark ? "d" : "l")") {
                    Image(uiImage: img).resizable().interpolation(.high)
                }
                ForEach(0..<pick.dots.count, id: \.self) { i in
                    Circle().fill(tone).frame(width: 4.4 * u, height: 4.4 * u)
                        .position(x: pick.dots[i].x * u, y: pick.dots[i].y * u)
                }
            }
            .frame(width: 120 * u, height: 92 * u)
            .scaleEffect(x: pick.flip ? -1 : 1, y: 1)
            .rotationEffect(.degrees(pick.tilt))
            .offset(x: pick.dx * u)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .accessibilityHidden(true)
    }
}

/// Which picture a topic gets, with the same matching, tilt, offset and mirror as ppTopicCoverSvg on the website.
struct TopicCoverPick {
    let file: String
    let tilt: Double
    let dx: CGFloat
    let flip: Bool
    let dots: [CGPoint]

    private static var cache: [String: TopicCoverPick] = [:]

    private static func norm(_ s: String) -> String {
        let lower = s.lowercased().replacingOccurrences(of: "&", with: " ")
        return lower.replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static func fnv(_ s: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for u in s.utf16 {
            h ^= UInt32(u)
            h = h &* 16777619
        }
        return h
    }

    static func make(subject: String, title: String, code: String) -> TopicCoverPick {
        let key = BannerArt.key(for: subject)
        let id = "\(key)|\(title)|\(code)"
        if let hit = cache[id] { return hit }
        let t = norm(title)
        var prefix: String?
        for rule in WebArtData.covers {
            if !rule.keys.isEmpty && !rule.keys.split(separator: " ").contains(Substring(key)) { continue }
            if t.range(of: rule.pattern, options: .regularExpression) != nil {
                prefix = rule.prefix
                break
            }
        }
        let matched = prefix != nil
        let h = fnv("\(code)|\(title)")
        let s32 = Int32(bitPattern: h)
        var dots: [CGPoint] = []
        if !matched {
            for i in 0..<3 {
                let v = Int((h >> UInt32(10 + i * 6)) & 63)
                dots.append(CGPoint(x: CGFloat(8 + (v % 13) * 8), y: CGFloat(6 + ((v >> 3) % 4) * 26)))
            }
        }
        let pick = TopicCoverPick(
            file: "\(prefix ?? "fb")_\(key)",
            tilt: Double(Int(h % 9) - 4) * 1.2,
            dx: CGFloat((s32 >> 4) % 7 - 3),
            flip: !matched && !WebArtData.fallbackWithText.contains(key) && (s32 >> 8) % 2 == 1,
            dots: dots
        )
        cache[id] = pick
        return pick
    }
}
