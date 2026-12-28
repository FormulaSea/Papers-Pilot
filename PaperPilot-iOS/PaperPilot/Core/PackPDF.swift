import SwiftUI
import WebKit
import PDFKit

struct PackPDFOptions {
    var title = "Practice pack"
    var student = ""
    var workingSpace = true
    var markscheme = true
}

/// Lays a pack out as an A4 PDF on the phone: a cover, the questions with room to
/// work, then the markscheme. The page is typeset with the same KaTeX as the app,
/// so formulas print properly.
@MainActor
final class PackPDFBuilder: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: WKWebView?
    private var waiting: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func build(questions: [Question], options: PackPDFOptions) async throws -> Data {
        if questions.isEmpty { throw Failure(message: "The pack is empty.") }
        defer { cleanUp() }
        var neededURLs: [String] = []
        var seen = Set<String>()
        for q in questions {
            var urls = q.questionImages
            if options.markscheme { urls += q.markschemeImages }
            for segment in MathMarkup.segments(q.text) + (options.markscheme ? MathMarkup.segments(q.answer) : []) where segment.isImage {
                urls.append(segment.value)
            }
            for url in urls where seen.insert(url).inserted {
                neededURLs.append(url)
            }
        }
        var images: [String: String] = [:]
        for url in neededURLs {
            if let image = await ImageStore.shared.load(url) {
                let encoded: String? = await Task.detached(priority: .userInitiated) {
                    let resized = PackPDFBuilder.downscale(image, maxDimension: 1600)
                    guard let data = resized.jpegData(compressionQuality: 0.88) else { return nil }
                    return "data:image/jpeg;base64," + data.base64EncodedString()
                }.value
                if let src = encoded { images[url] = src }
            }
        }
        let html = PackPDFBuilder.html(questions: questions, options: options, images: images)
        try await load(html)
        // Give pictures and formulas a moment to settle before the pages are cut.
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard let view = webView else { throw Failure(message: "Couldn't lay out the pack.") }
        return try render(view, footer: options.title)
    }

    private nonisolated static func downscale(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        let scale = (longest > maxDimension && longest > 0) ? (maxDimension / longest) : 1.0
        let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // Composite onto pure white so transparent PNG scans never turn black when JPEG-encoded.
        return UIGraphicsImageRenderer(size: target, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func load(_ html: String) async throws {
        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakHandler(self), name: "ready")
        let view = WKWebView(frame: CGRect(x: -4000, y: 0, width: 595, height: 842), configuration: config)
        view.navigationDelegate = self
        view.isUserInteractionEnabled = false
        // The page has to be in a window for WebKit to lay it out for printing.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) ?? scenes.first?.windows.first {
            window.insertSubview(view, at: 0)
        }
        webView = view
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            waiting = continuation
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { return }
                self?.finish(Failure(message: "Laying out the pack took too long. Try a smaller pack."))
            }
            view.loadHTMLString(html, baseURL: Bundle.main.bundleURL)
        }
    }

    private func finish(_ error: Error?) {
        timeout?.cancel()
        timeout = nil
        guard let continuation = waiting else { return }
        waiting = nil
        if let error = error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }

    private func cleanUp() {
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "ready")
        webView?.removeFromSuperview()
        webView = nil
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(Failure(message: "Couldn't lay out the pack."))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(Failure(message: "Couldn't lay out the pack."))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(Failure(message: "This pack was too large for memory. Try a smaller pack."))
    }

    private func render(_ view: WKWebView, footer: String) throws -> Data {
        let renderer = PackPageRenderer()
        renderer.footerText = footer
        renderer.footerHeight = 26
        renderer.addPrintFormatter(view.viewPrintFormatter(), startingAtPageAt: 0)
        let paper = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let printable = paper.insetBy(dx: 44, dy: 40)
        renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: printable), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        let count = renderer.numberOfPages
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: count))
        for index in 0..<count {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: index, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        if count == 0 || data.length < 1000 { throw Failure(message: "Couldn't lay out the pack.") }
        return data as Data
    }

    // MARK: The page

    private static func block(_ raw: String, images: [String: String]) -> String {
        var out = ""
        for segment in MathMarkup.segments(raw) {
            if segment.isImage {
                if let src = images[segment.value] { out += "<img src=\"\(src)\">" }
            } else {
                out += "<div class=\"t\">\(MathMarkup.escape(MathMarkup.tidy(segment.value)))</div>"
            }
        }
        return out
    }

    private static func marksKnown(_ q: Question) -> Bool {
        if let v = q.raw["marks_verified"] as? Bool, !v { return false }
        if let v = q.raw["marks_known"] as? Bool, !v { return false }
        return q.marks > 0
    }

    static func html(questions: [Question], options: PackPDFOptions, images: [String: String]) -> String {
        let marks = questions.reduce(0) { $0 + $1.marks }
        let hasEstimated = questions.contains { !marksKnown($0) && $0.marks > 0 }
        let marksLabel = marks > 0 ? "\(hasEstimated ? "about " : "")\(marks)" : "—"
        var subjects: [String] = []
        for q in questions {
            let name = Syllabus.shortSubject(q.subject)
            if !name.isEmpty && !subjects.contains(name) { subjects.append(name) }
        }
        let date = DateFormatter.localizedString(from: Date(), dateStyle: .long, timeStyle: .none)
        var body = """
        <section class="cover">
          <div class="brand">Studylantern</div>
          <h1>\(MathMarkup.escape(options.title))</h1>
          <p class="sub">\(MathMarkup.escape(subjects.joined(separator: " · ")))</p>
          <table class="facts"><tr>
            <td><span>Questions</span><b>\(questions.count)</b></td>
            <td><span>Marks</span><b>\(marksLabel)</b></td>
            <td><span>Suggested time</span><b>\(marks > 0 ? "\(max(1, marks * 3 / 2)) min" : "—")</b></td>
          </tr></table>
          <p class="line">Name: \(MathMarkup.escape(options.student.isEmpty ? "________________________" : options.student))</p>
          <p class="line">Date: \(MathMarkup.escape(date))</p>
        </section>
        """
        for (index, q) in questions.enumerated() {
            var meta: [String] = []
            if !q.sourceLine.isEmpty { meta.append(q.sourceLine) }
            let code = Syllabus.code(q.topic)
            if !code.isEmpty { meta.append(code) }
            let mkBadge = marksKnown(q) ? "<i>[\(q.marks) mark\(q.marks == 1 ? "" : "s")]</i>" : ""
            body += "<section class=\"q\"><div class=\"qh\"><b>\(index + 1).</b><span>\(MathMarkup.escape(meta.joined(separator: " · ")))</span>\(mkBadge)</div>"
            for url in q.questionImages {
                if let src = images[url] { body += "<img src=\"\(src)\">" }
            }
            body += block(q.text, images: images)
            if q.isMCQ {
                body += "<div class=\"mcq\">A &nbsp;&#9633; &nbsp;&nbsp; B &nbsp;&#9633; &nbsp;&nbsp; C &nbsp;&#9633; &nbsp;&nbsp; D &nbsp;&#9633;</div>"
            } else if options.workingSpace {
                let effectiveMarks = marksKnown(q) ? q.marks : 5
                let height = min(240, max(84, effectiveMarks * 22))
                body += "<div class=\"work\" style=\"height:\(height)pt\"></div>"
            }
            body += "</section>"
        }
        if options.markscheme {
            body += "<section class=\"ms\"><h2>Markscheme</h2>"
            for (index, q) in questions.enumerated() {
                let mkBadge = marksKnown(q) ? "<i>[\(q.marks)]</i>" : ""
                body += "<div class=\"a\"><div class=\"qh\"><b>\(index + 1).</b><span>\(MathMarkup.escape(q.sourceLine))</span>\(mkBadge)</div>"
                if q.isMCQ && !q.effectiveMcqAnswer.isEmpty { body += "<div class=\"t\"><b>\(MathMarkup.escape(q.effectiveMcqAnswer))</b></div>" }
                for url in q.markschemeImages {
                    if let src = images[url] { body += "<img src=\"\(src)\">" }
                }
                body += block(q.answer, images: images)
                body += "</div>"
            }
            body += "</section>"
        }
        let css = """
        body { font-size: 11.5pt; line-height: 1.45; color: #141414; }
        h1 { font: 600 30pt -apple-system, 'Helvetica Neue', sans-serif; margin: 0 0 6pt; letter-spacing: -0.5pt; }
        h2 { font: 600 18pt -apple-system, 'Helvetica Neue', sans-serif; margin: 0 0 12pt; }
        .cover { page-break-after: always; padding-top: 120pt; }
        .brand { font: 600 11pt -apple-system, sans-serif; letter-spacing: 2pt; text-transform: uppercase; color: #c8410e; margin-bottom: 18pt; }
        .sub { font: 13pt -apple-system, sans-serif; color: #555; margin: 0 0 36pt; }
        .facts { width: 100%; border-collapse: collapse; margin-bottom: 40pt; }
        .facts td { border-top: 1.5pt solid #141414; padding: 8pt 0; width: 33%; vertical-align: top; }
        .facts span { display: block; font: 8.5pt -apple-system, sans-serif; letter-spacing: 1pt; text-transform: uppercase; color: #666; }
        .facts b { font: 600 18pt -apple-system, sans-serif; }
        .line { font: 12pt -apple-system, sans-serif; margin: 0 0 14pt; }
        .q, .a { margin: 0 0 18pt; }
        .qh { page-break-after: avoid; break-after: avoid; display: flex; align-items: baseline; gap: 8pt; font: 10pt -apple-system, sans-serif; margin-bottom: 5pt; border-bottom: 0.75pt solid #ddd; padding-bottom: 3pt; }
        .qh b { font-size: 12pt; }
        .qh span { flex: 1; color: #666; }
        .qh i { font-style: normal; color: #333; }
        img { max-width: 100%; height: auto; display: block; margin: 6pt 0; page-break-inside: avoid; break-inside: avoid; }
        .mcq { font: 12pt -apple-system, sans-serif; margin-top: 8pt; page-break-inside: avoid; }
        .work { margin-top: 8pt; page-break-inside: avoid; background-image: repeating-linear-gradient(to bottom, transparent 0, transparent 21pt, #cfcfcf 21pt, #cfcfcf 21.6pt); }
        .ms { page-break-before: always; }
        """
        return """
        <!doctype html><html><head>\(MathMarkup.head(fontSize: 15, ink: "#141414", bold: false, extraCSS: css))</head>
        <body>\(body)
        <script>
        \(MathMarkup.renderScript)
        ppRender(document.body);
        var finished = false;
        function done() {
            if (finished) { return; }
            finished = true;
            window.webkit.messageHandlers.ready.postMessage(1);
        }
        function fonts() { if (document.fonts && document.fonts.ready) { document.fonts.ready.then(done, done); } else { done(); } }
        var imgs = Array.prototype.slice.call(document.images);
        if (imgs.length === 0) {
            fonts();
        } else {
            var left = imgs.length;
            function one() { left -= 1; if (left <= 0) { fonts(); } }
            imgs.forEach(function (img) {
                var settled = false;
                function finishImg() { if (settled) { return; } settled = true; one(); }
                if (img.complete) {
                    finishImg();
                } else {
                    img.addEventListener('load', finishImg, { once: true });
                    img.addEventListener('error', finishImg, { once: true });
                    if (img.complete) { finishImg(); }
                }
            });
        }
        </script></body></html>
        """
    }
}

/// Adds a small footer with the pack's name and the page number.
private final class PackPageRenderer: UIPrintPageRenderer {
    var footerText = ""

    override func drawFooterForPage(at pageIndex: Int, in footerRect: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 8.5),
            .foregroundColor: UIColor(white: 0.45, alpha: 1),
        ]
        let left = "Studylantern · \(footerText)" as NSString
        let right = "\(pageIndex + 1) / \(numberOfPages)" as NSString
        let y = footerRect.minY + 8
        left.draw(at: CGPoint(x: footerRect.minX, y: y), withAttributes: attrs)
        let width = right.size(withAttributes: attrs).width
        right.draw(at: CGPoint(x: footerRect.maxX - width, y: y), withAttributes: attrs)
    }
}

/// Shows the finished PDF with Share and Print.
struct PackPDFView: View {
    @Environment(\.pp) private var c
    let title: String
    let data: Data
    @State private var file: URL?

    var body: some View {
        ZStack {
            if let doc = PDFDocument(data: data) {
                PDFKitView(document: doc, startPage: 1, background: UIColor(c.surface2)) { _, _ in }
                    .ignoresSafeArea(edges: .bottom)
            } else {
                MessageView(title: "Couldn't show the PDF")
            }
        }
        .ppPage(c)
        .navigationTitle("Pack PDF")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    printIt()
                } label: {
                    Image(systemName: "printer")
                }
                .accessibilityLabel("Print")
                if let url = file {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share or save")
                }
            }
        }
        .task { writeFile() }
    }

    private func writeFile() {
        var name = title.filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { name = "Practice pack" }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".pdf")
        if (try? data.write(to: url, options: .atomic)) != nil { file = url }
    }

    private func printIt() {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = title
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = data
        controller.present(animated: true, completionHandler: nil)
    }
}
