import SwiftUI
import UIKit

/// Handwriting on one surface (a note page or a question's scratchpad), kept in the
/// website's own format so it shows up the same on every device: coordinates are
/// fractions of the surface from 0 to 1, widths are fractions of its width.
final class InkDoc {
    var objects: [[String: Any]] = []
    var deleted: Set<String> = []
    var updatedAt = ""
    var dirty = false
    /// Monotonically incremented on every local edit (draw/erase/undo/clear) to prevent in-flight save clobbering.
    var localVersion = 0
    var saving = false
    /// Ids drawn in this session, newest last, for Undo.
    var mine: [String] = []

    static let clientID: String = {
        let key = "pp_ink_client"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let made = "ios-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        UserDefaults.standard.set(made, forKey: key)
        return made
    }()

    func undo() -> Bool {
        while let id = mine.popLast() {
            if let index = objects.firstIndex(where: { ($0["id"] as? String) == id }) {
                objects.remove(at: index)
                deleted.insert(id)
                dirty = true
                localVersion += 1
                return true
            }
        }
        return false
    }

    /// Overlays any queued offline PUT for this path so reopening offline never loses unsynced strokes.
    func applyOfflinePending(path: String) {
        guard let entry = Offline.shared.pendingEntry(method: "PUT", path: path),
              let body = entry["body"] as? [String: Any] else { return }
        if let pendingObjs = body["objects"] as? [[String: Any]] {
            objects = pendingObjs
        }
        if let pendingDel = body["deleted_ids"] as? [String] {
            deleted.formUnion(pendingDel)
        }
        if let base = body["base_updated_at"] as? String, !base.isEmpty {
            updatedAt = base
        }
    }

    /// What to send when saving, paired with a snapshot of version and deleted IDs for safe acceptance.
    func snapshot() -> (body: [String: Any], version: Int, deleted: Set<String>) {
        let del = deleted
        var body: [String: Any] = [
            "objects": objects,
            "base_updated_at": updatedAt,
            "client_id": InkDoc.clientID,
            "deleted_ids": Array(del),
            "force_resolution": "merge",
        ]
        if objects.isEmpty && !del.isEmpty { body["clear_all"] = false }
        return (body, localVersion, del)
    }

    /// Takes the server's merged answer only if no local edit occurred while the PUT was in flight.
    func accept(_ response: J, sentVersion: Int, sentDeleted: Set<String>) {
        if response["queued"].bool { return }
        let stamp = response["updated_at"].string
        if !stamp.isEmpty { updatedAt = stamp }
        // Only remove the exact IDs that were acknowledged in this save; preserve any erased mid-flight.
        deleted.subtract(sentDeleted)
        if localVersion == sentVersion, response["objects"].exists {
            objects = response["objects"].list.map { $0.dict }
        }
    }
}

enum InkTool {
    case pen, highlighter, eraser
}

final class InkTools: ObservableObject {
    @Published var tool: InkTool = .pen
    @Published var color = "#1d4ed8"
    static let colors = ["#1d4ed8", "#111827", "#dc2626", "#15803d"]
    static let colorNames = ["Blue", "Black", "Red", "Green"]
}

/// Draws a surface's handwriting and, when drawing is on, records new strokes.
final class InkView: UIView {
    var doc: InkDoc
    var tools: InkTools?
    /// Dark ink is shown light on dark themes, as on the website.
    var invertDark = false
    var onChange: (() -> Void)?
    /// Objects tagged with this surface belong somewhere else and are left alone.
    var skipSurface: String?
    var drawingEnabled = false {
        didSet { isUserInteractionEnabled = drawingEnabled }
    }

    private var current: [CGPoint] = []

    init(doc: InkDoc) {
        self.doc = doc
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        isMultipleTouchEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        return nil
    }

    // MARK: Colours and sizes

    static func color(_ hex: String) -> UIColor {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count >= 6, let value = UInt32(text.prefix(6), radix: 16) else {
            return UIColor(red: 0.11, green: 0.31, blue: 0.85, alpha: 1)
        }
        return UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }

    private func isVeryDark(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b < 0.25
    }

    private func number(_ value: Any?, _ fallback: Double) -> Double {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String, let d = Double(s) { return d }
        return fallback
    }

    private func lineWidth(_ object: [String: Any]) -> CGFloat {
        let raw = number(object["width"], 0.004)
        let perThousand = raw < 1 ? raw * 1000 : raw
        return max(1.1, CGFloat(perThousand) * bounds.width / 1000)
    }

    private func points(_ object: [String: Any]) -> [CGPoint] {
        guard let list = object["points"] as? [Any] else { return [] }
        var out: [CGPoint] = []
        for item in list {
            guard let pair = item as? [Any], pair.count >= 2 else { continue }
            out.append(CGPoint(x: CGFloat(number(pair[0], 0)) * bounds.width, y: CGFloat(number(pair[1], 0)) * bounds.height))
        }
        return out
    }

    // MARK: Drawing

    private func strokePath(_ pts: [CGPoint]) -> UIBezierPath {
        let path = UIBezierPath()
        guard let first = pts.first else { return path }
        path.move(to: first)
        if pts.count == 2 {
            path.addLine(to: pts[1])
        } else {
            // Smooth through the midpoints so fast strokes don't look angular.
            for i in 1..<pts.count {
                let mid = CGPoint(x: (pts[i - 1].x + pts[i].x) / 2, y: (pts[i - 1].y + pts[i].y) / 2)
                path.addQuadCurve(to: mid, controlPoint: pts[i - 1])
            }
            if let last = pts.last { path.addLine(to: last) }
        }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        return path
    }

    private func render(_ object: [String: Any], in ctx: CGContext) {
        let type = (object["type"] as? String) ?? ""
        var ink = InkView.color((object["color"] as? String) ?? "#1d4ed8")
        if invertDark && type != "highlighter" && isVeryDark(ink) {
            ink = UIColor(red: 0.945, green: 0.933, blue: 0.91, alpha: 1)
        }
        let opacity = CGFloat(max(0, min(1, number(object["opacity"], type == "highlighter" ? 0.32 : 1))))
        let width = lineWidth(object)
        ctx.saveGState()
        ctx.setBlendMode(type == "highlighter" ? (invertDark ? .screen : .multiply) : .normal)
        ink.withAlphaComponent(opacity).setStroke()
        ink.withAlphaComponent(opacity).setFill()
        let x1 = CGFloat(number(object["x1"], 0)) * bounds.width
        let y1 = CGFloat(number(object["y1"], 0)) * bounds.height
        let x2 = CGFloat(number(object["x2"], 0)) * bounds.width
        let y2 = CGFloat(number(object["y2"], 0)) * bounds.height
        switch type {
        case "pen", "highlighter":
            let pts = points(object)
            if pts.count >= 2 {
                let path = strokePath(pts)
                path.lineWidth = type == "highlighter" ? max(width, bounds.width * 0.018) : width
                path.stroke()
            }
        case "rect":
            let path = UIBezierPath(rect: CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1)))
            path.lineWidth = width
            path.stroke()
        case "ellipse":
            let path = UIBezierPath(ovalIn: CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1)))
            path.lineWidth = width
            path.stroke()
        case "line", "arrow":
            let path = UIBezierPath()
            path.move(to: CGPoint(x: x1, y: y1))
            path.addLine(to: CGPoint(x: x2, y: y2))
            if type == "arrow" {
                let angle = atan2(y2 - y1, x2 - x1)
                let head = max(8, width * 4)
                path.move(to: CGPoint(x: x2, y: y2))
                path.addLine(to: CGPoint(x: x2 - head * cos(angle - 0.45), y: y2 - head * sin(angle - 0.45)))
                path.move(to: CGPoint(x: x2, y: y2))
                path.addLine(to: CGPoint(x: x2 - head * cos(angle + 0.45), y: y2 - head * sin(angle + 0.45)))
            }
            path.lineWidth = width
            path.lineCapStyle = .round
            path.stroke()
        case "text":
            let text = (object["text"] as? String) ?? ""
            let size = max(8, CGFloat(number(object["fontSize"], 16)) * bounds.width / 760)
            let bold = (object["bold"] as? Bool) ?? false
            let italic = (object["italic"] as? Bool) ?? false
            var font = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
            if italic, let desc = font.fontDescriptor.withSymbolicTraits(bold ? [.traitBold, .traitItalic] : [.traitItalic]) {
                font = UIFont(descriptor: desc, size: size)
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: ink.withAlphaComponent(opacity),
            ]
            let origin = CGPoint(x: CGFloat(number(object["x"], 0.05)) * bounds.width, y: CGFloat(number(object["y"], 0.05)) * bounds.height)
            let boxW = number(object["boxWidth"], 0)
            let maxW = boxW > 0 ? CGFloat(boxW) * bounds.width : max(40, bounds.width - origin.x - 4)
            (text as NSString).draw(
                in: CGRect(x: origin.x, y: origin.y, width: min(max(40, maxW), max(40, bounds.width - origin.x - 4)), height: max(20, bounds.height - origin.y)),
                withAttributes: attrs
            )
        default:
            break
        }
        ctx.restoreGState()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 0 else { return }
        for object in doc.objects where !skipped(object) { render(object, in: ctx) }
        if current.count >= 2, let tools = tools, tools.tool != .eraser {
            render(makeObject(tools: tools, id: "live"), in: ctx)
        }
    }

    // MARK: Touches

    private func normalized(_ p: CGPoint) -> CGPoint {
        CGPoint(x: max(0, min(1, p.x / max(1, bounds.width))), y: max(0, min(1, p.y / max(1, bounds.height))))
    }

    private func makeObject(tools: InkTools, id: String) -> [String: Any] {
        // The server keeps at most 260 points per stroke, so long strokes are thinned evenly.
        var pts = current
        if pts.count > 250 {
            let step = Double(pts.count - 1) / 249
            pts = (0..<250).map { current[min(current.count - 1, Int((Double($0) * step).rounded()))] }
        }
        let marker = tools.tool == .highlighter
        return [
            "id": id,
            "type": marker ? "highlighter" : "pen",
            "color": marker ? "#facc15" : tools.color,
            "width": marker ? 0.018 : 0.0042,
            "opacity": marker ? 0.32 : 1.0,
            "points": pts.map { [Double(($0.x * 10000).rounded() / 10000), Double(($0.y * 10000).rounded() / 10000)] },
        ]
    }

    private func skipped(_ object: [String: Any]) -> Bool {
        guard let skip = skipSurface else { return false }
        return (object["surface"] as? String) == skip
    }

    private func erase(at p: CGPoint) {
        let reach = max(12, bounds.width * 0.02)
        var removed = false
        doc.objects.removeAll { object in
            if skipped(object) { return false }
            let type = (object["type"] as? String) ?? ""
            var hit = false
            if type == "pen" || type == "highlighter" {
                hit = points(object).contains { hypot($0.x - p.x, $0.y - p.y) <= reach }
            } else if type == "text" {
                let x = CGFloat(number(object["x"], 0)) * bounds.width
                let y = CGFloat(number(object["y"], 0)) * bounds.height
                hit = CGRect(x: x, y: y, width: bounds.width * 0.3, height: reach * 2).insetBy(dx: -reach, dy: -reach).contains(p)
            } else {
                let x1 = CGFloat(number(object["x1"], 0)) * bounds.width
                let y1 = CGFloat(number(object["y1"], 0)) * bounds.height
                let x2 = CGFloat(number(object["x2"], 0)) * bounds.width
                let y2 = CGFloat(number(object["y2"], 0)) * bounds.height
                hit = CGRect(x: min(x1, x2), y: min(y1, y2), width: abs(x2 - x1), height: abs(y2 - y1)).insetBy(dx: -reach, dy: -reach).contains(p)
            }
            if hit, let id = object["id"] as? String {
                doc.deleted.insert(id)
                removed = true
            }
            return hit
        }
        if removed {
            doc.dirty = true
            doc.localVersion += 1
            setNeedsDisplay()
            onChange?()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drawingEnabled, let touch = touches.first, let tools = tools else { return }
        let p = touch.location(in: self)
        if tools.tool == .eraser {
            erase(at: p)
        } else {
            current = [normalized(p)]
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drawingEnabled, let touch = touches.first, let tools = tools else { return }
        if tools.tool == .eraser {
            erase(at: touch.location(in: self))
            return
        }
        for t in event?.coalescedTouches(for: touch) ?? [touch] {
            let n = normalized(t.location(in: self))
            if let last = current.last, hypot((last.x - n.x) * bounds.width, (last.y - n.y) * bounds.height) < 1.5 { continue }
            current.append(n)
        }
        setNeedsDisplay()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard drawingEnabled, let tools = tools, tools.tool != .eraser else { return }
        if current.count == 1, let only = current.first {
            // A tap leaves a dot.
            current.append(CGPoint(x: min(1, only.x + 0.002), y: only.y))
        }
        if current.count >= 2 {
            let id = "ios_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
            doc.objects.append(makeObject(tools: tools, id: id))
            doc.mine.append(id)
            doc.dirty = true
            doc.localVersion += 1
            onChange?()
        }
        current = []
        setNeedsDisplay()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        current = []
        setNeedsDisplay()
    }
}

/// The handwriting tools: pen, highlighter, eraser, colours, undo.
struct InkToolbar: View {
    @Environment(\.pp) private var c
    @ObservedObject var tools: InkTools
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            toolButton(.pen, "pencil.tip", "Pen")
            toolButton(.highlighter, "highlighter", "Highlighter")
            toolButton(.eraser, "eraser", "Eraser")
            Rectangle().fill(c.line2).frame(width: 1, height: 24).padding(.horizontal, 4)
            ForEach(Array(InkTools.colors.enumerated()), id: \.offset) { index, hex in
                Button {
                    tools.color = hex
                    tools.tool = .pen
                } label: {
                    ZStack {
                        Circle().fill(Color(InkView.color(hex))).frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(c.line2, lineWidth: 1))
                        if tools.color == hex && tools.tool == .pen {
                            Circle().strokeBorder(c.ink, lineWidth: 2).frame(width: 30, height: 30)
                        }
                    }
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(InkTools.colorNames[index]) pen")
                .accessibilityAddTraits(tools.color == hex && tools.tool == .pen ? .isSelected : [])
            }
            Spacer(minLength: 0)
            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(c.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo")
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 52)
        .background(c.paper)
        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
    }

    private func toolButton(_ tool: InkTool, _ icon: String, _ name: String) -> some View {
        let on = tools.tool == tool
        return Button {
            tools.tool = tool
        } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(on ? c.onPrimary : c.ink)
                .frame(width: 44, height: 40)
                .background(on ? c.primary : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A single handwriting surface inside SwiftUI (the scratchpad).
struct InkSurface: UIViewRepresentable {
    let doc: InkDoc
    let tools: InkTools
    let invertDark: Bool
    /// Bumped by the owner to ask for a redraw (after loading or Undo).
    let revision: Int
    /// False: shows the synced handwriting only (PencilKit draws on top).
    var editable = true
    let onChange: () -> Void

    func makeUIView(context: Context) -> InkView {
        let view = InkView(doc: doc)
        view.tools = tools
        view.drawingEnabled = editable
        view.onChange = onChange
        view.invertDark = invertDark
        view.skipSurface = "q"
        return view
    }

    func updateUIView(_ view: InkView, context: Context) {
        view.doc = doc
        view.onChange = onChange
        view.invertDark = invertDark
        view.setNeedsDisplay()
    }
}
