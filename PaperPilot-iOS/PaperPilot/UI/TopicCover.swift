import SwiftUI

/// A topic's cover drawing, as on the website's notebook shelf: picked from the topic's
/// title, drawn in the subject's colour with a small tilt of its own.
struct TopicCover: View {
    let subject: String
    let title: String
    var code: String = ""
    let tone: Color

    var body: some View {
        let art = TopicCoverArt.make(subject: subject, title: title, code: code)
        Canvas { ctx, size in
            let scale = min(size.width / 120, size.height / 92)
            let ox = (size.width - 120 * scale) / 2
            let oy = (size.height - 92 * scale) / 2
            var c = ctx
            c.translateBy(x: ox, y: oy)
            c.scaleBy(x: scale, y: scale)
            c.concatenate(art.transform)
            for shape in art.shapes {
                var local = c
                local.opacity = shape.opacity
                switch shape.kind {
                case .dot:
                    local.fill(shape.path, with: .color(tone))
                case .soft:
                    local.fill(shape.path, with: .color(tone.opacity(0.16)))
                    local.stroke(shape.path, with: .color(tone), style: shape.style)
                case .line:
                    local.stroke(shape.path, with: .color(tone), style: shape.style)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

enum TopicCoverArt {
    enum Kind { case line, soft, dot }

    struct Shape {
        let path: Path
        let kind: Kind
        let style: StrokeStyle
        let opacity: Double
    }

    struct Art {
        let shapes: [Shape]
        let transform: CGAffineTransform
    }

    /// The website's banner key for a subject (PP_BANNER_RULES).
    static func key(_ subject: String) -> String {
        let rules: [(String, String)] = [
            ("math", "math"), ("physics", "physics"), ("chem", "chemistry"), ("sport|exercise|health", "sehs"), ("biolog", "biology"),
            ("econ", "economics"), ("business", "business"), ("computer", "cs"), ("environment|\\bess\\b|systems and societies", "ess"),
            ("politic|global", "politics"), ("psych", "psychology"), ("history", "history"), ("geograph", "geography"),
        ]
        for (p, k) in rules where subject.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil { return k }
        return "default"
    }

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

    private static var cache: [String: Art] = [:]

    static func make(subject: String, title: String, code: String) -> Art {
        let k = key(subject)
        let id = "\(k)|\(title)|\(code)"
        if let have = cache[id] { return have }
        let t = norm(title)
        var svg: String?
        for (keys, pattern, drawing) in TopicCoverData.rules {
            if !keys.isEmpty && !keys.split(separator: " ").contains(Substring(k)) { continue }
            if t.range(of: pattern, options: .regularExpression) != nil {
                svg = drawing
                break
            }
        }
        let matched = svg != nil
        var markup = svg ?? TopicCoverData.fallback[k] ?? TopicCoverData.fallback["default"] ?? ""
        let h = fnv("\(code)|\(title)")
        let s32 = Int32(bitPattern: h)
        let tilt = Double(Int(h % 9) - 4) * 1.2
        let dx = Double((s32 >> 4) % 7 - 3)
        let flip = !matched && (s32 >> 8) % 2 == 1
        if !matched {
            for i in 0..<3 {
                let v = Int((s32 >> Int32(10 + i * 6)) & 63)
                markup += "<circle class=\"d\" cx=\"\(8 + (v % 13) * 8)\" cy=\"\(6 + ((v >> 3) % 4) * 26)\" r=\"2.2\"/>"
            }
        }
        // translate(60+dx, 46) rotate(tilt) scale(flip, 1) translate(-60, -46)
        let transform = CGAffineTransform(translationX: -60, y: -46)
            .concatenating(CGAffineTransform(scaleX: flip ? -1 : 1, y: 1))
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(tilt * .pi / 180)))
            .concatenating(CGAffineTransform(translationX: 60 + CGFloat(dx), y: 46))
        let art = Art(shapes: parse(markup), transform: transform)
        cache[id] = art
        return art
    }

    private static func attributes(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: "([a-zA-Z-]+)=\"([^\"]*)\"") else { return out }
        let ns = s as NSString
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out[ns.substring(with: m.range(at: 1))] = ns.substring(with: m.range(at: 2))
        }
        return out
    }

    private static func num(_ a: [String: String], _ k: String, _ d: CGFloat = 0) -> CGFloat {
        guard let v = a[k], let x = Double(v) else { return d }
        return CGFloat(x)
    }

    /// rotate(a cx cy) — the only transform the drawings use on single shapes.
    private static func rotation(_ value: String?) -> CGAffineTransform {
        guard let value = value, value.hasPrefix("rotate(") else { return .identity }
        let inner = value.dropFirst(7).dropLast()
        let parts = inner.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
        guard let a = parts.first else { return .identity }
        let cx = parts.count > 2 ? CGFloat(parts[1]) : 0
        let cy = parts.count > 2 ? CGFloat(parts[2]) : 0
        return CGAffineTransform(translationX: -cx, y: -cy)
            .concatenating(CGAffineTransform(rotationAngle: CGFloat(a * .pi / 180)))
            .concatenating(CGAffineTransform(translationX: cx, y: cy))
    }

    static func parse(_ markup: String) -> [Shape] {
        guard let re = try? NSRegularExpression(pattern: "<(path|circle|ellipse|rect)\\s([^>]*?)/?>") else { return [] }
        let ns = markup as NSString
        var shapes: [Shape] = []
        for m in re.matches(in: markup, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range(at: 1))
            let a = attributes(ns.substring(with: m.range(at: 2)))
            var path: Path
            switch tag {
            case "path":
                path = SVGPath.parse(a["d"] ?? "")
            case "circle":
                let r = num(a, "r")
                path = Path(ellipseIn: CGRect(x: num(a, "cx") - r, y: num(a, "cy") - r, width: r * 2, height: r * 2))
            case "ellipse":
                let rx = num(a, "rx"), ry = num(a, "ry")
                path = Path(ellipseIn: CGRect(x: num(a, "cx") - rx, y: num(a, "cy") - ry, width: rx * 2, height: ry * 2))
            default:
                let rect = CGRect(x: num(a, "x"), y: num(a, "y"), width: num(a, "width"), height: num(a, "height"))
                path = Path(roundedRect: rect, cornerRadius: num(a, "rx"))
            }
            let rot = rotation(a["transform"])
            if !rot.isIdentity { path = path.applying(rot) }
            let cls = a["class"] ?? ""
            let kind: Kind = cls == "d" ? .dot : (cls == "f" ? .soft : .line)
            let dash = (a["stroke-dasharray"] ?? "").split(separator: " ").compactMap { Double($0) }.map { CGFloat($0) }
            let style = StrokeStyle(lineWidth: num(a, "stroke-width", 2.4), lineCap: .round, lineJoin: .round, dash: dash)
            shapes.append(Shape(path: path, kind: kind, style: style, opacity: Double(num(a, "opacity", 1))))
        }
        return shapes
    }
}
