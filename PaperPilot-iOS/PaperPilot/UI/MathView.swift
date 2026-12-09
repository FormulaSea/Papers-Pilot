import SwiftUI
import WebKit

/// Question and markscheme text. Plain sentences are drawn natively; anything with
/// LaTeX (`$…$`, `\(…\)`, `$$…$$`, `\[…\]`) is typeset with KaTeX, which is bundled
/// with the app so it works without a connection. `[[IMG:…]]` tokens become pictures.
struct MathBlock: View {
    @Environment(\.pp) private var c
    let text: String
    var size: CGFloat = 17
    var weight: Font.Weight = .regular
    var color: Color?

    var body: some View {
        let parts = MathMarkup.segments(text)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                if part.isImage {
                    RemoteImage(url: part.value)
                } else if MathMarkup.hasMath(part.value) {
                    MathWebText(text: part.value, size: size, bold: weight == .semibold || weight == .bold, color: color ?? c.ink)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(MathMarkup.paragraphs(part.value).enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(PPFont.serif(size, weight))
                                .foregroundStyle(color ?? c.ink)
                                .lineSpacing(4)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum MathMarkup {
    struct Segment {
        let isImage: Bool
        let value: String
    }

    static func hasMath(_ s: String) -> Bool {
        s.contains("$") || s.contains("\\(") || s.contains("\\[")
    }

    static func isEmpty(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Splits text around `[[IMG:url]]` tokens.
    static func segments(_ raw: String) -> [Segment] {
        var out: [Segment] = []
        var rest = Substring(raw)
        while let open = rest.range(of: "[[IMG:") {
            let before = String(rest[rest.startIndex..<open.lowerBound])
            if !isEmpty(before) { out.append(Segment(isImage: false, value: before)) }
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "]]") else {
                rest = after
                break
            }
            let url = after[after.startIndex..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            if !url.isEmpty { out.append(Segment(isImage: true, value: url)) }
            rest = after[close.upperBound...]
        }
        if !isEmpty(String(rest)) { out.append(Segment(isImage: false, value: String(rest))) }
        return out
    }

    static func paragraphs(_ raw: String) -> [String] {
        raw.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Blank lines around a displayed formula would double its spacing, so they go.
    static func tidy(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        out = out.replacingOccurrences(of: "\\n+(\\$\\$[\\s\\S]+?\\$\\$|\\\\\\[[\\s\\S]+?\\\\\\])", with: "$1", options: .regularExpression)
        out = out.replacingOccurrences(of: "(\\$\\$[\\s\\S]+?\\$\\$|\\\\\\[[\\s\\S]+?\\\\\\])\\n+", with: "$1", options: .regularExpression)
        return out.replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// The shared page head: KaTeX, the app's serif face, and nothing from the network.
    static func head(fontSize: CGFloat, ink: String, bold: Bool, extraCSS: String = "") -> String {
        """
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no">
        <link rel="stylesheet" href="katex.min.css">
        <style>
        @font-face { font-family: 'PPSerif'; src: url('SourceSerif4-Regular.ttf'); font-weight: 400; }
        @font-face { font-family: 'PPSerif'; src: url('SourceSerif4-SemiBold.ttf'); font-weight: 600; }
        html, body { margin: 0; padding: 0; background: transparent; -webkit-text-size-adjust: 100%; }
        body { font-family: 'PPSerif', Georgia, serif; font-size: \(Int(fontSize.rounded()))px; line-height: 1.5;
               font-weight: \(bold ? 600 : 400); color: \(ink); overflow-wrap: break-word; }
        .t { white-space: pre-wrap; }
        .katex { font-size: 1.06em; }
        .katex-display { margin: 0.5em 0; overflow-x: auto; overflow-y: hidden; padding: 2px 0; }
        \(extraCSS)
        </style>
        <script src="katex.min.js"></script>
        <script src="auto-render.min.js"></script>
        """
    }

    static let renderScript = """
    function ppRender(root) {
      renderMathInElement(root, { throwOnError: false, delimiters: [
        { left: '$$', right: '$$', display: true }, { left: '\\\\[', right: '\\\\]', display: true },
        { left: '$', right: '$', display: false }, { left: '\\\\(', right: '\\\\)', display: false } ] });
    }
    """
}

extension Color {
    /// `#rrggbb`, for handing a theme colour to a web page.
    var cssHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int((max(0, min(1, r)) * 255).rounded()), Int((max(0, min(1, g)) * 255).rounded()), Int((max(0, min(1, b)) * 255).rounded()))
    }
}

/// A block of text with maths, sized to its content.
struct MathWebText: View {
    let text: String
    let size: CGFloat
    let bold: Bool
    let color: Color
    @State private var height: CGFloat = 44

    var body: some View {
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: size)
        MathWeb(text: text, fontSize: scaled, bold: bold, ink: color.cssHex, height: $height)
            .frame(height: max(20, height))
            .frame(maxWidth: .infinity)
            .accessibilityLabel(Syllabus.plain(text))
    }
}

private struct MathWeb: UIViewRepresentable {
    let text: String
    let fontSize: CGFloat
    let bold: Bool
    let ink: String
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(height: $height) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakHandler(context.coordinator), name: "size")
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 44), configuration: config)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.bounces = false
        view.navigationDelegate = context.coordinator
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let signature = "\(fontSize)|\(bold)|\(ink)|\(text)"
        if context.coordinator.signature == signature { return }
        context.coordinator.signature = signature
        context.coordinator.height = $height
        let html = """
        <!doctype html><html><head>\(MathMarkup.head(fontSize: fontSize, ink: ink, bold: bold))</head>
        <body><div id="c" class="t">\(MathMarkup.escape(MathMarkup.tidy(text)))</div>
        <script>
        \(MathMarkup.renderScript)
        ppRender(document.getElementById('c'));
        function post() { window.webkit.messageHandlers.size.postMessage(Math.ceil(document.getElementById('c').getBoundingClientRect().height)); }
        post();
        new ResizeObserver(post).observe(document.getElementById('c'));
        if (document.fonts && document.fonts.ready) { document.fonts.ready.then(post); }
        </script></body></html>
        """
        view.loadHTMLString(html, baseURL: Bundle.main.bundleURL)
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: "size")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var height: Binding<CGFloat>
        var signature = ""

        init(height: Binding<CGFloat>) {
            self.height = height
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let value = message.body as? NSNumber else { return }
            let next = CGFloat(truncating: value)
            if next > 0 && abs(next - height.wrappedValue) > 0.5 {
                DispatchQueue.main.async { self.height.wrappedValue = next }
            }
        }

        /// Links in question text open in Safari, never inside the small text view.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                UIApplication.shared.open(url)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }
    }
}

/// Lets a web view call back without keeping its owner alive.
final class WeakHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
