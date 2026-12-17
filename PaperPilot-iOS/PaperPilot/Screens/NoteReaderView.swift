import SwiftUI
import PDFKit
import PencilKit

/// Handwriting for every page of one note, loaded from and saved to the server.
final class NoteInk: ObservableObject {
    let noteID: Int
    @Published var revision = 0
    /// Shows a short message to the student (set by the reader).
    var onNotice: (@MainActor (String) -> Void)?
    private var pages: [Int: InkDoc] = [:]
    private var timers: [Int: Task<Void, Never>] = [:]

    init(noteID: Int) {
        self.noteID = noteID
    }

    func doc(_ page: Int) -> InkDoc {
        if let have = pages[page] { return have }
        let made = InkDoc()
        pages[page] = made
        return made
    }

    @MainActor
    func load() async {
        if let d = try? await API.shared.get("/api/notes/\(noteID)/canvas") {
            let stamps = d["page_updated_at"]
            for (key, value) in d["pages"].dict {
                guard let page = Int(key) else { continue }
                let target = doc(page)
                if target.dirty { continue }
                target.objects = J(value).list.map { $0.dict }
                target.updatedAt = stamps[key].string
            }
        }
        // Overlay any unsynced offline PUTs so reopening a note offline never loses strokes.
        let prefix = "/api/notes/\(noteID)/canvas/"
        for entry in Offline.shared.pendingEntries(method: "PUT", pathPrefix: prefix) {
            guard let path = entry["path"] as? String,
                  let page = Int(String(path.dropFirst(prefix.count))) else { continue }
            let target = doc(page)
            if !target.dirty {
                target.applyOfflinePending(path: path)
            }
        }
        revision += 1
    }

    /// Called after each stroke: saves shortly after the pen lifts.
    func changed(page: Int) {
        timers[page]?.cancel()
        timers[page] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            await self?.save(page: page)
        }
    }

    @MainActor
    func save(page: Int) async {
        let target = doc(page)
        if !target.dirty || target.saving { return }
        target.saving = true
        defer { target.saving = false }
        while target.dirty {
            target.dirty = false
            let snap = target.snapshot()
            do {
                let d = try await API.shared.put("/api/notes/\(noteID)/canvas/\(page)", snap.body)
                target.accept(d, sentVersion: snap.version, sentDeleted: snap.deleted)
                revision += 1
            } catch let e as APIError where e.status == 409 {
                // Multi-device conflict: retry once with force_resolution=merge (matching web & Android).
                var mergeBody = snap.body
                mergeBody["force_resolution"] = "merge"
                do {
                    let d = try await API.shared.put("/api/notes/\(noteID)/canvas/\(page)", mergeBody)
                    target.accept(d, sentVersion: snap.version, sentDeleted: snap.deleted)
                    revision += 1
                } catch {
                    target.dirty = true
                    if let me = error as? APIError, me.status == 413 {
                        onNotice?("This page is full. Erase some strokes, then try again.")
                    }
                    return
                }
            } catch {
                // The strokes stay on the page and in `target`; the server just won't take more.
                target.dirty = true
                if let e = error as? APIError, e.status == 413 {
                    onNotice?("This page is full. Erase some strokes, then try again.")
                }
                return
            }
        }
    }

    /// Saves anything still waiting (leaving the reader).
    @MainActor
    func flush() async {
        for task in timers.values { task.cancel() }
        timers = [:]
        for page in pages.keys.sorted() where pages[page]?.dirty == true {
            await save(page: page)
        }
    }

    func undo(page: Int) -> Bool {
        let done = doc(page).undo()
        if done {
            revision += 1
            changed(page: page)
        }
        return done
    }
}

/// Reads a note's PDF, remembers the page, and lets you write on it.
struct NoteReaderView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let note: Note
    let startPage: Int

    @StateObject private var ink: NoteInk
    @StateObject private var tools = InkTools()
    @State private var document: PDFDocument?
    @State private var error: String?
    @State private var page = 1
    @State private var pages = 0
    @State private var writing = false
    @State private var booklets: [Booklet] = []
    @State private var openBooklet: Booklet?
    @State private var videos: [NoteVideo] = []
    @State private var showVideos = false

    private var matchingBooklet: Booklet? {
        booklets.first(where: { $0.matches(subject: note.subject, paper: "", year: 2025) })
    }

    init(note: Note, startPage: Int) {
        self.note = note
        self.startPage = startPage
        _ink = StateObject(wrappedValue: NoteInk(noteID: note.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                if let doc = document {
                    PDFKitView(
                        document: doc,
                        startPage: startPage,
                        background: UIColor(c.surface2),
                        ink: ink,
                        tools: tools,
                        writing: writing,
                        revision: ink.revision
                    ) { current, total in
                        if current != page || total != pages {
                            page = current
                            pages = total
                            app.rememberRead(noteID: note.id, page: current, pageCount: total)
                        }
                    }
                    .ignoresSafeArea(edges: writing ? [] : .bottom)
                    Text("\(page) / \(pages)")
                        .font(PPFont.mono(12, .semibold))
                        .foregroundStyle(c.onPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(c.primary.opacity(0.9), in: Capsule())
                        .padding(.bottom, 14)
                        .accessibilityLabel("Page \(page) of \(pages)")
                } else if let error = error {
                    MessageView(title: "Couldn't open this note", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    VStack(spacing: 12) {
                        ProgressView().tint(c.accent)
                        Text("Opening the note").font(PPFont.body(14)).foregroundStyle(c.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if writing {
                HStack(spacing: 4) {
                    Button { PencilPicker.shared.undo() } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Undo")
                    Button { PencilPicker.shared.redo() } label: {
                        Image(systemName: "arrow.uturn.forward")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Redo")
                    Text("Apple Pencil or one finger writes · two fingers scroll · saved on this device")
                        .font(PPFont.body(12))
                        .foregroundStyle(c.muted)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.headline)
                .foregroundStyle(c.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(c.paper)
            }
        }
        .ppPage(c)
        .navigationTitle(note.code.isEmpty ? Syllabus.shortSubject(note.subject) : note.code)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if !videos.isEmpty {
                    Button {
                        showVideos = true
                    } label: {
                        Image(systemName: "play.circle")
                            .foregroundStyle(c.accent)
                    }
                    .accessibilityLabel("Video lessons (\(videos.count))")
                }
                if let b = matchingBooklet {
                    Button {
                        openBooklet = b
                    } label: {
                        Image(systemName: "book.closed")
                    }
                    .accessibilityLabel(b.shortLabel)
                }
                if document != nil {
                    Button {
                        PPMotion.with(PPMotion.medium, reduced: reduceMotion) { writing.toggle() }
                        if !writing { Task { await ink.flush() } }
                    } label: {
                        Image(systemName: writing ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                    }
                    .accessibilityLabel(writing ? "Stop writing" : "Write on this note")
                }
                if !note.topic.isEmpty {
                    Button("Practise") {
                        app.openBank(BankRequest(subject: note.subject, topic: note.topic, noteKey: "\(note.id)", sort: "weakest"))
                    }
                }
            }
        }
        .onChange(of: showVideos) { open in
            if open && writing { writing = false }
        }
        .onChange(of: openBooklet != nil) { open in
            if open && writing { writing = false }
        }
        .sheet(isPresented: $showVideos) {
            NoteVideosSheet(videos: videos)
                .environment(\.pp, c)
        }
        .sheet(item: $openBooklet) { b in
            BookletSheet(booklet: b)
                .environmentObject(app)
                .environment(\.pp, c)
        }
        .task {
            let state = app
            ink.onNotice = { message in state.show(message) }
            if document == nil { await load() }
            booklets = await Booklets.all(app.api)
            if !app.offline && NoteVideoCatalog.family(for: note.subject) != nil {
                let cat = await NoteVideoCatalog.load(app.api)
                videos = NoteVideoCatalog.match(note: note, catalog: cat)
            }
            if app.api.demo && Launch.screen == "ink" { writing = true }
        }
        .onDisappear {
            Task { await ink.flush() }
        }
    }

    private func load() async {
        error = nil
        do {
            let data = try await app.api.notePDF(id: note.id, expectedSHA256: note.pdfSHA256)
            let parsed = await Task.detached(priority: .userInitiated) {
                PDFDocument(data: data)
            }.value
            guard let doc = parsed, doc.pageCount > 0 else {
                error = "The PDF couldn't be read."
                return
            }
            pages = doc.pageCount
            page = min(max(1, startPage), doc.pageCount)
            document = doc
            app.rememberRead(noteID: note.id, page: page, pageCount: doc.pageCount)
            await ink.load()
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// PDFKit's reader. Each page carries a handwriting layer that moves and zooms with it.
struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let startPage: Int
    let background: UIColor
    var ink: NoteInk?
    var tools: InkTools?
    var writing = false
    var revision = 0
    var jumpPage: Int = 0
    var jumpTrigger: Int = 0
    let onPage: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPage: onPage, ink: ink, tools: tools) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = background
        if ink != nil {
            view.pageOverlayViewProvider = context.coordinator
        }
        view.document = document
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.pageChanged(_:)),
            name: .PDFViewPageChanged,
            object: view
        )
        if startPage > 1, let target = document.page(at: startPage - 1) {
            DispatchQueue.main.async { view.go(to: target) }
        }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        view.backgroundColor = background
        let coordinator = context.coordinator
        coordinator.onPage = onPage
        if coordinator.writing != writing {
            coordinator.writing = writing
            view.isInMarkupMode = writing
            // While writing, one finger draws and two fingers scroll.
            for case let scroll as UIScrollView in view.subviews {
                scroll.panGestureRecognizer.minimumNumberOfTouches = writing ? 2 : 1
            }
        }
        if jumpTrigger != coordinator.lastJumpTrigger && jumpPage >= 1 {
            coordinator.lastJumpTrigger = jumpTrigger
            let idx = min(max(0, jumpPage - 1), max(0, document.pageCount - 1))
            if let target = document.page(at: idx) {
                view.go(to: target)
            }
        }
        coordinator.refresh()
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.saveAll()
        Task { @MainActor in PencilPicker.shared.hideActive() }
    }

    final class Coordinator: NSObject, PDFPageOverlayViewProvider {
        var onPage: (Int, Int) -> Void
        let ink: NoteInk?
        let tools: InkTools?
        var writing = false
        var lastJumpTrigger = 0
        private var live: [Int: PencilPageOverlay] = [:]
        weak var pdfView: PDFView?

        init(onPage: @escaping (Int, Int) -> Void, ink: NoteInk?, tools: InkTools?) {
            self.onPage = onPage
            self.ink = ink
            self.tools = tools
        }

        @objc func pageChanged(_ notification: Notification) {
            guard let view = notification.object as? PDFView,
                  let doc = view.document,
                  let current = view.currentPage else { return }
            onPage(doc.index(for: current) + 1, doc.pageCount)
            if writing, let layer = live[doc.index(for: current) + 1] {
                let canvas = layer.board.canvas
                Task { @MainActor in PencilPicker.shared.show(true, for: canvas, dark: false) }
            }
        }

        func saveAll() {
            for view in live.values {
                view.board.saveNow()
            }
        }

        func refresh() {
            for view in live.values {
                view.writing = writing
                view.shared.setNeedsDisplay()
            }
            // The palette follows the page you are on (PDF paper is always white: light palette).
            var current: PencilPageOverlay?
            if let view = pdfView, let doc = view.document, let page = view.currentPage {
                current = live[doc.index(for: page) + 1]
            }
            if let target = current ?? live.values.first {
                let canvas = target.board.canvas
                let isWriting = writing
                Task { @MainActor in PencilPicker.shared.show(isWriting, for: canvas, dark: false) }
            }
        }

        func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> UIView? {
            guard let ink = ink, let doc = view.document else { return nil }
            pdfView = view
            let number = doc.index(for: page) + 1
            // Handwriting from the website and Android, shown read-only under this device's PencilKit drawing.
            let shared = InkView(doc: ink.doc(number))
            shared.tools = tools
            let layer = PencilPageOverlay(shared: shared, key: "note-\(ink.noteID)-p\(number)")
            layer.writing = writing
            live[number] = layer
            // Only activate the palette when this overlay belongs to the current page; offscreen preloads
            // must not steal first responder or Undo/Redo focus from the page the student is writing on.
            if writing && view.currentPage === page {
                let canvas = layer.board.canvas
                Task { @MainActor in PencilPicker.shared.show(true, for: canvas, dark: false) }
            }
            return layer
        }

        func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: UIView, for page: PDFPage) {
            guard let doc = pdfView.document else { return }
            let number = doc.index(for: page) + 1
            if live[number] === overlayView {
                live[number]?.board.saveNow()
                live[number] = nil
            }
        }
    }
}

/// Sirius Revision topic video lessons sheet inside the note reader.
struct NoteVideosSheet: View {
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let videos: [NoteVideo]
    @State private var seen: Set<String> = NoteVideoCatalog.seenIDs()

    private var totalMinutes: Int {
        max(1, Int((Double(videos.reduce(0) { $0 + $1.secs }) / 60.0).rounded()))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(videos.count) \(videos.count == 1 ? "lesson" : "lessons") · ~\(totalMinutes) min · Sirius Revision")
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                        .padding(.bottom, 2)
                    ForEach(videos) { v in
                        let watched = seen.contains(v.id)
                        Button {
                            NoteVideoCatalog.markSeen(v.id)
                            seen.insert(v.id)
                            if let url = URL(string: "https://www.youtube.com/watch?v=\(v.id)") {
                                openURL(url)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: watched ? "checkmark.circle.fill" : "play.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(watched ? c.accent : c.ink)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(v.title)
                                        .font(PPFont.body(14.5, .medium))
                                        .foregroundStyle(c.ink)
                                        .multilineTextAlignment(.leading)
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        MonoLabel(v.durationLabel)
                                        if v.hl {
                                            MonoLabel("HL", color: c.accent)
                                        }
                                        if watched {
                                            MonoLabel("Watched", color: c.accent)
                                        }
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(c.muted)
                            }
                            .padding(12)
                            .background(c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(watched ? c.accent.opacity(0.45) : c.line, lineWidth: 1)
                            )
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(16)
            }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Video lessons")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
