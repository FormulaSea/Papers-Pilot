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
        if let d = try? await app.api.get("/api/bank/question/\(question.id)/scratchpad") {
            if !doc.dirty {
                doc.objects = d["objects"].list.map { $0.dict }
                doc.updatedAt = d["updated_at"].string
            }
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
        if !doc.dirty { return }
        doc.dirty = false
        let sent = doc.objects.count
        do {
            let d = try await app.api.put("/api/bank/question/\(question.id)/scratchpad", doc.payload())
            doc.accept(d, sentCount: sent)
        } catch {
            doc.dirty = true
            app.show("Couldn't save the scratchpad. It will try again.")
        }
    }
}

// MARK: Data booklets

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
    static func all(_ api: API) async -> [Booklet] {
        if !cached.isEmpty && Date().timeIntervalSince(fetched) < 600 { return cached }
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

    private var pageKey: String { "pp_booklet_page_\(booklet.id)" }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                if let doc = document {
                    let saved = UserDefaults.standard.integer(forKey: pageKey)
                    PDFKitView(document: doc, startPage: saved > 0 ? saved : booklet.defaultPage, background: UIColor(c.surface2)) { current, _ in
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

// MARK: Tour

/// A short first-visit walk through the four tabs.
struct TourView: View {
    @Environment(\.pp) private var c
    let onDone: () -> Void
    @State private var step = 0

    private let steps: [(String, String, String)] = [
        ("house", "Today", "Your plan for the day, the next topic to practise, and what is due."),
        ("square.and.pencil", "Practice", "Past-paper questions with markschemes, concept cards, and packs you can print or do on screen."),
        ("book", "Notes", "Revision notes by syllabus topic. The app remembers your page, and you can write on them."),
        ("person.crop.circle", "You", "Every topic on one map, coloured by how well you know it, so you can see what to fix next."),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BrandMark(size: 32)
                Spacer()
                Button("Skip") { onDone() }
                    .font(PPFont.body(15))
                    .foregroundStyle(c.muted)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            TabView(selection: $step) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, item in
                    VStack(spacing: 16) {
                        Image(systemName: item.0)
                            .font(.system(size: 40, weight: .medium))
                            .foregroundStyle(c.accent)
                            .frame(width: 96, height: 96)
                            .background(c.accentSoft, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .accessibilityHidden(true)
                        MonoLabel("\(index + 1) of \(steps.count)")
                        Text(item.1)
                            .font(PPFont.display(28, .semibold))
                            .foregroundStyle(c.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(item.2)
                            .font(PPFont.body(16))
                            .foregroundStyle(c.ink2)
                            .multilineTextAlignment(.center)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 32)
                    .frame(maxWidth: 520)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            HStack(spacing: 6) {
                ForEach(0..<steps.count, id: \.self) { index in
                    Capsule().fill(index == step ? c.accent : c.line2).frame(width: index == step ? 20 : 7, height: 7)
                }
            }
            .padding(.bottom, 18)
            .accessibilityHidden(true)
            PPButton(step == steps.count - 1 ? "Get started" : "Next", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 50) {
                if step == steps.count - 1 {
                    onDone()
                } else {
                    withAnimation { step += 1 }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .background(c.bg.ignoresSafeArea())
    }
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
