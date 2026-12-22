import SwiftUI

// MARK: SVG path data

enum SVGPath {
    private static func tokens(_ d: String) -> [String] {
        var out: [String] = []
        var current = ""
        var lastWasExp = false
        func flush() {
            if !current.isEmpty { out.append(current) }
            current = ""
        }
        for ch in d {
            if ch.isLetter && ch != "e" && ch != "E" {
                flush()
                out.append(String(ch))
                lastWasExp = false
            } else if ch == "-" || ch == "+" {
                if lastWasExp {
                    current.append(ch)
                } else {
                    flush()
                    current.append(ch)
                }
                lastWasExp = false
            } else if ch == "." {
                if current.contains(".") && !current.contains("e") && !current.contains("E") { flush() }
                current.append(ch)
                lastWasExp = false
            } else if ch == "e" || ch == "E" {
                current.append(ch)
                lastWasExp = true
            } else if ch.isNumber {
                current.append(ch)
                lastWasExp = false
            } else {
                flush()
                lastWasExp = false
            }
        }
        flush()
        return out
    }

    static func parse(_ d: String) -> Path {
        var path = Path()
        let list = tokens(d)
        var i = 0
        var command: Character = "M"
        var point = CGPoint.zero
        var start = CGPoint.zero
        var lastControl: CGPoint?
        var lastQuad: CGPoint?

        func isNumber(_ s: String) -> Bool { Double(s) != nil }
        func next() -> CGFloat {
            let v = i < list.count ? Double(list[i]) ?? 0 : 0
            i += 1
            return CGFloat(v)
        }
        // The website's art always separates arc flags with spaces, so they read as plain numbers.
        while i < list.count {
            if let ch = list[i].first, list[i].count == 1, ch.isLetter {
                command = ch
                i += 1
                if command == "Z" || command == "z" {
                    path.closeSubpath()
                    point = start
                    lastControl = nil
                    lastQuad = nil
                    continue
                }
            }
            guard i < list.count, isNumber(list[i]) else {
                if i < list.count && !(list[i].first?.isLetter ?? false) { i += 1 }
                continue
            }
            let rel = command.isLowercase
            switch command {
            case "M", "m":
                let x = next(), y = next()
                point = rel ? CGPoint(x: point.x + x, y: point.y + y) : CGPoint(x: x, y: y)
                path.move(to: point)
                start = point
                command = rel ? "l" : "L"
                lastControl = nil
                lastQuad = nil
            case "L", "l":
                let x = next(), y = next()
                point = rel ? CGPoint(x: point.x + x, y: point.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: point)
                lastControl = nil
                lastQuad = nil
            case "H", "h":
                let x = next()
                point = CGPoint(x: rel ? point.x + x : x, y: point.y)
                path.addLine(to: point)
                lastControl = nil
                lastQuad = nil
            case "V", "v":
                let y = next()
                point = CGPoint(x: point.x, y: rel ? point.y + y : y)
                path.addLine(to: point)
                lastControl = nil
                lastQuad = nil
            case "C", "c":
                var c1 = CGPoint(x: next(), y: next())
                var c2 = CGPoint(x: next(), y: next())
                var end = CGPoint(x: next(), y: next())
                if rel {
                    c1 = CGPoint(x: point.x + c1.x, y: point.y + c1.y)
                    c2 = CGPoint(x: point.x + c2.x, y: point.y + c2.y)
                    end = CGPoint(x: point.x + end.x, y: point.y + end.y)
                }
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2
                lastQuad = nil
                point = end
            case "S", "s":
                let c1 = lastControl.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                var c2 = CGPoint(x: next(), y: next())
                var end = CGPoint(x: next(), y: next())
                if rel {
                    c2 = CGPoint(x: point.x + c2.x, y: point.y + c2.y)
                    end = CGPoint(x: point.x + end.x, y: point.y + end.y)
                }
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2
                lastQuad = nil
                point = end
            case "Q", "q":
                var c = CGPoint(x: next(), y: next())
                var end = CGPoint(x: next(), y: next())
                if rel {
                    c = CGPoint(x: point.x + c.x, y: point.y + c.y)
                    end = CGPoint(x: point.x + end.x, y: point.y + end.y)
                }
                path.addQuadCurve(to: end, control: c)
                lastQuad = c
                lastControl = nil
                point = end
            case "T", "t":
                let c = lastQuad.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
                var end = CGPoint(x: next(), y: next())
                if rel { end = CGPoint(x: point.x + end.x, y: point.y + end.y) }
                path.addQuadCurve(to: end, control: c)
                lastQuad = c
                lastControl = nil
                point = end
            case "A", "a":
                let rx = abs(next()), ry = abs(next())
                let angle = next()
                let large = next() != 0
                let sweep = next() != 0
                var end = CGPoint(x: next(), y: next())
                if rel { end = CGPoint(x: point.x + end.x, y: point.y + end.y) }
                arc(&path, from: point, to: end, rx: rx, ry: ry, angle: angle, large: large, sweep: sweep)
                point = end
                lastControl = nil
                lastQuad = nil
            default:
                i += 1
            }
        }
        return path
    }

    /// SVG endpoint arc to centre form (SVG spec, appendix F.6).
    private static func arc(_ path: inout Path, from p1: CGPoint, to p2: CGPoint, rx rxIn: CGFloat, ry ryIn: CGFloat,
                            angle: CGFloat, large: Bool, sweep: Bool) {
        if p1 == p2 { return }
        if rxIn == 0 || ryIn == 0 {
            path.addLine(to: p2)
            return
        }
        var rx = rxIn, ry = ryIn
        let phi = angle * .pi / 180
        let cosP = cos(phi), sinP = sin(phi)
        let dx = (p1.x - p2.x) / 2, dy = (p1.y - p2.y) / 2
        let x1p = cosP * dx + sinP * dy
        let y1p = -sinP * dx + cosP * dy
        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 {
            rx *= sqrt(lambda)
            ry *= sqrt(lambda)
        }
        let num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        var coef = den == 0 ? 0 : sqrt(max(0, num / den))
        if large == sweep { coef = -coef }
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * (-ry * x1p / rx)
        let cx = cosP * cxp - sinP * cyp + (p1.x + p2.x) / 2
        let cy = sinP * cxp + cosP * cyp + (p1.y + p2.y) / 2
        func ang(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let a = atan2(ux * vy - uy * vx, ux * vx + uy * vy)
            return a
        }
        let theta1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }
        let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: phi).scaledBy(x: rx, y: ry)
        path.addRelativeArc(center: .zero, radius: 1, startAngle: .radians(Double(theta1)), delta: .radians(Double(delta)), transform: t)
    }
}
