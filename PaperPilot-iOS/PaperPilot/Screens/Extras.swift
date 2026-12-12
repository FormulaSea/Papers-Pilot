import SwiftUI
import PDFKit

// MARK: Scratchpad

/// A page to work a question out by hand. It is saved with the question and shows
/// up on the website and the Android app too.
struct ScratchpadSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss
    let question: Question

    @StateObject private var tools = InkTools()
    @State private var doc = InkDoc()
    @State private var revision = 0
    @State private var loading = true
    @State private var saver: Task<Void, Never>?
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack {
                    (c.dark ? c.paper : Color.white)
                    InkSurface(doc: doc, tools: tools, invertDark: c.dark, revision: revision) { scheduleSave() }
                    if loading { ProgressView().tint(c.accent) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.line2, lineWidth: 1))
                .padding(12)
                InkToolbar(tools: tools) {
                    if doc.undo() {
                        revision += 1
                        scheduleSave()
                    }
                }
            }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Scratchpad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { confirmClear = true }
                        .disabled(doc.objects.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        saver?.cancel()
                        Task { await save() }
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Clear the scratchpad?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear", role: .destructive) { clear() }
                Button("Cancel", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled()
        .task { await load() }
    }

    private func load() async {
        let path = "/api/bank/question/\(question.id)/scratchpad"
        if let d = try? await app.api.get(path) {
            if !doc.dirty {
                doc.objects = d["objects"].list.map { $0.dict }
                doc.updatedAt = d["updated_at"].string
            }
        }
        if !doc.dirty {
            doc.applyOfflinePending(path: path)
        }
        loading = false
        revision += 1
    }

    private func clear() {
        for object in doc.objects where (object["surface"] as? String) != "q" {
            if let id = object["id"] as? String { doc.deleted.insert(id) }
        }
        doc.objects.removeAll(where: { ($0["surface"] as? String) != "q" })
        doc.dirty = true
        doc.localVersion += 1
        revision += 1
        scheduleSave()
    }

    private func scheduleSave() {
        saver?.cancel()
        saver = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            await save()
        }
    }

    private func save() async {
        if !doc.dirty || doc.saving { return }
        doc.saving = true
        defer { doc.saving = false }
        let path = "/api/bank/question/\(question.id)/scratchpad"
        while doc.dirty {
            doc.dirty = false
            let snap = doc.snapshot()
            do {
                let d = try await app.api.put(path, snap.body)
                doc.accept(d, sentVersion: snap.version, sentDeleted: snap.deleted)
            } catch {
                doc.dirty = true
                if let e = error as? APIError, e.status == 413 {
                    app.show("This page is full. Erase some strokes, then try again.")
                } else {
                    app.show("Couldn't save the scratchpad. It will try again.")
                }
                return
            }
        }
    }
}

// MARK: Data booklets

struct BookletSection: Identifiable {
    let label: String
    let page: Int
    var id: String { "\(page)|\(label)" }
}

/// An official IB data or formula booklet, and which questions may use it.
struct Booklet: Identifiable {
    let id: String
    let title: String
    let shortLabel: String
    let pages: Int
    let defaultPage: Int
    let version: String
    let keywords: [String]
    let exclude: [String]
    let papers: [String]
    let paper1MinYear: Int
    let sections: [BookletSection]

    init(_ j: J) {
        id = j["id"].string
        title = j["title"].string("IB Data Booklet")
        shortLabel = j["short_label"].string("Data booklet")
        pages = max(1, j["pages"].int(1))
        defaultPage = min(max(1, j["default_page"].int(1)), max(1, j["pages"].int(1)))
        version = j["v"].string
        keywords = j["subject_keywords"].strings.map { $0.lowercased() }
        exclude = j["exclude_keywords"].strings.map { $0.lowercased() }
        papers = j["allowed_papers"].strings.map { $0.lowercased() }
        paper1MinYear = j["paper1_min_year"].int
        sections = j["sections"].list.compactMap { item in
            let lbl = item["label"].string
            let pg = item["page"].int
            return (!lbl.isEmpty && pg > 0) ? BookletSection(label: lbl, page: pg) : nil
        }
    }

    /// The same rule as the website: right subject, and a paper where the booklet is allowed.
    func matches(subject: String, paper: String, year: Int) -> Bool {
        let name = subject.trimmingCharacters(in: .whitespaces).lowercased()
        if name.isEmpty { return false }
        let padded = " \(name) "
        if !keywords.contains(where: { padded.contains($0) }) { return false }
        if exclude.contains(where: { padded.contains($0) }) { return false }
        let p = paper.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        if !p.isEmpty {
            let paperOne = ["paper 1", "p1", "1", "paper 1a", "p1a"].contains(p)
            if paperOne && paper1MinYear > 0 && year > 0 && year < paper1MinYear { return false }
            if !papers.isEmpty && !papers.contains(where: { p.contains($0) || $0.contains(p) }) {
                if p.range(of: "\\b(?:paper\\s*)?[123][ab]?\\b", options: .regularExpression) == nil { return false }
            }
        }
        return true
    }
}

enum Booklets {
    private static var cached: [Booklet] = []
    private static var fetched = Date.distantPast

    @MainActor
    static func invalidate() {
        cached = []
        fetched = Date.distantPast
    }

    @MainActor
    static func all(_ api: API, force: Bool = false) async -> [Booklet] {
        if !force && !cached.isEmpty && Date().timeIntervalSince(fetched) < 600 { return cached }
        guard let d = try? await api.get("/api/data-booklets/manifest") else { return cached }
        let list = d["booklets"].dict.values.map { Booklet(J($0)) }.filter { !$0.id.isEmpty }
        cached = list.sorted { $0.id < $1.id }
        fetched = Date()
        return cached
    }
}

struct BookletSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss
    let booklet: Booklet

    @State private var document: PDFDocument?
    @State private var error: String?
    @State private var page = 1
    @State private var jumpPage = 0
    @State private var jumpTrigger = 0

    private var pageKey: String { "pp_booklet_page_\(booklet.id)" }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if let doc = document {
                    let saved = UserDefaults.standard.integer(forKey: pageKey)
                    PDFKitView(
                        document: doc,
                        startPage: saved > 0 ? saved : booklet.defaultPage,
                        background: UIColor(c.surface2),
                        jumpPage: jumpPage,
                        jumpTrigger: jumpTrigger
                    ) { current, _ in
                        page = current
                        UserDefaults.standard.set(current, forKey: pageKey)
                    }
                    .ignoresSafeArea(edges: .bottom)
                    Text("\(page) / \(doc.pageCount)")
                        .font(PPFont.mono(12, .semibold))
                        .foregroundStyle(c.onPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(c.primary.opacity(0.9), in: Capsule())
                        .padding(.bottom, 14)
                } else if let error = error {
                    MessageView(title: "Couldn't open the booklet", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ProgressView().tint(c.accent).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle(booklet.shortLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !booklet.sections.isEmpty && document != nil {
                        Menu {
                            ForEach(booklet.sections) { sec in
                                Button("\(sec.label) · p. \(sec.page)") {
                                    jumpPage = sec.page
                                    jumpTrigger += 1
                                }
                            }
                        } label: {
                            Label("Contents", systemImage: "list.bullet")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { if document == nil { await load() } }
    }

    private func load() async {
        error = nil
        do {
            let data = try await app.api.bookletPDF(id: booklet.id, version: booklet.version)
            guard let doc = PDFDocument(data: data), doc.pageCount > 0 else {
                error = "The booklet couldn't be read."
                return
            }
            let saved = UserDefaults.standard.integer(forKey: pageKey)
            page = min(doc.pageCount, saved > 0 ? saved : booklet.defaultPage)
            document = doc
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: Live Guided Tour

/// Live guided walkthrough that switches through real tabs underneath a compact coach card.
struct LiveTourOverlay: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    let onDone: () -> Void
    @State private var step = 0

    private struct Stop {
        let tab: Int
        let practiceTab: Int
        let icon: String
        let tag: String
        let title: String
        let body: String
    }

    private let stops: [Stop] = [
        Stop(tab: 0, practiceTab: 0, icon: "house", tag: "Today", title: "Your daily study route", body: "See your streak, exam countdown, and today's next topic. Tap any stop to jump straight into practice."),
        Stop(tab: 1, practiceTab: 0, icon: "square.and.pencil", tag: "Questions", title: "Past papers & timed practice", body: "Filter by subject, topic, or mistakes. Mark honestly against the markscheme — prior answers stay hidden on revisits."),
        Stop(tab: 1, practiceTab: 1, icon: "rectangle.on.rectangle.angled", tag: "Flashcards", title: "Spaced-repetition cards", body: "Review due concept cards by subject. Cards come back automatically right before you forget them."),
        Stop(tab: 1, practiceTab: 2, icon: "tray.full", tag: "Packs", title: "Custom & printable packs", body: "Auto-fill a custom practice pack, run it timed, or export a clean A4 PDF with markschemes."),
        Stop(tab: 2, practiceTab: 0, icon: "book", tag: "Notes", title: "Syllabus notes & handwriting", body: "Notes filtered to your subjects and level. Write directly on PDF pages and save subjects offline."),
        Stop(tab: 2, practiceTab: 1, icon: "doc.text.magnifyingglass", tag: "IA & EE", title: "Examiner-marked coursework", body: "In Notes, switch to IA & EE to see how real marks are won and lost in IAs and extended essays, criterion by criterion, and use one as a checklist for your draft."),
        Stop(tab: 3, practiceTab: 0, icon: "person.crop.circle", tag: "You", title: "Topic map & mistake patterns", body: "Track mastery across every unit in order, spot mistake patterns, and configure your study plan in Settings."),
    ]

    private func syncTab(for index: Int) {
        guard index >= 0 && index < stops.count else { return }
        let s = stops[index]
        app.tab = s.tab
        if s.tab == 1 { app.practiceTab = s.practiceTab }
        if s.tab == 2 { app.notesShelf = s.practiceTab }
    }

    var body: some View {
        let current = stops[min(max(0, step), stops.count - 1)]
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.36)
                .ignoresSafeArea()
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: current.icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(c.accent)
                        .frame(width: 34, height: 34)
                        .background(c.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        MonoLabel("\(current.tag) · \(step + 1) of \(stops.count)", color: c.accent)
                        Text(current.title)
                            .font(PPFont.display(18, .semibold))
                            .foregroundStyle(c.ink)
                    }
                    Spacer(minLength: 4)
                    Button("Skip") { onDone() }
                        .font(PPFont.body(14))
                        .foregroundStyle(c.muted)
                        .frame(minWidth: 44, minHeight: 44)
                }
                Text(current.body)
                    .font(PPFont.body(14.5))
                    .foregroundStyle(c.ink2)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                RunwayProgress(done: step + 1, total: stops.count)
                HStack(spacing: 10) {
                    if step > 0 {
                        PPButton("Back", icon: "chevron.left", height: 44) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                step -= 1
                                syncTab(for: step)
                            }
                        }
                    }
                    PPButton(step == stops.count - 1 ? "Done" : "Next", kind: .primary, trailingIcon: step == stops.count - 1 ? "checkmark" : "arrow.right", expand: true, height: 44) {
                        if step == stops.count - 1 {
                            onDone()
                        } else {
                            withAnimation(.easeOut(duration: 0.2)) {
                                step += 1
                                syncTab(for: step)
                            }
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: 520)
            .ppGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), fallback: c.paper, border: c.line)
            .ppFloatShadow(0.22, radius: 18, y: 6)
            .padding(.horizontal, 16)
            .padding(.bottom, 64)
        }
        .onAppear { syncTab(for: step) }
    }
}

/// Alias preserved for compatibility.
struct TourView: View {
    let onDone: () -> Void
    var body: some View { LiveTourOverlay(onDone: onDone) }
}

// MARK: Announcements

struct Announcement: Identifiable {
    let id: String
    let title: String
    let body: String

    init(_ j: J) {
        id = j["id"].string
        title = j["title"].string
        body = j["body"].string
    }
}

/// A message from the teachers at the top of Today. Tap to read, or dismiss it.
struct AnnouncementCard: View {
    @Environment(\.pp) private var c
    let item: Announcement
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(c.accent).frame(width: 7, height: 7).accessibilityHidden(true)
            Button(action: onOpen) {
                Text(item.title)
                    .font(PPFont.body(14))
                    .foregroundStyle(c.ink2)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(item.body.isEmpty)
            .accessibilityLabel("Announcement: \(item.title)")
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(c.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss announcement")
        }
        .padding(.leading, 14)
        .background(c.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct AnnouncementSheet: View {
    @Environment(\.pp) private var c
    let item: Announcement

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                MonoLabel("Announcement", color: c.accent)
                Text(item.title)
                    .font(PPFont.display(22, .semibold))
                    .foregroundStyle(c.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.body)
                    .font(PPFont.body(16))
                    .foregroundStyle(c.ink2)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .background(c.bg.ignoresSafeArea())
    }
}
