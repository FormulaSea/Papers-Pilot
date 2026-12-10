import SwiftUI

/// A set of questions to work through one by one.
struct PagerRoute {
    let title: String
    let questions: [Question]
    let start: Int
    let timed: Bool
}

/// The question bank list: filters, pages already loaded, and loading more.
@MainActor
final class BankModel: ObservableObject {
    @Published var subject = ""
    @Published var topic = ""
    @Published var noteKey = ""
    @Published var status = ""
    @Published var paper = ""
    @Published var sort = "year_desc"
    @Published var search = ""
    @Published var questions: [Question] = []
    @Published var total = 0
    @Published var loading = false
    @Published var error: String?
    @Published var facetSubjects: [String] = []
    /// Subject cards for the directory, from the last unfiltered load.
    @Published var directory: [DirSubject] = []
    /// Set when the student chose to see every question instead of the subject cards.
    @Published var browseAll = false
    /// When a note's topic had no exact questions, the closest topic or unit the server used.
    @Published var matchedLabel = ""
    @Published var matchMode = ""
    /// Changes whenever the list shows different questions, to ease new cards in.
    @Published var contentKey = ""

    /// The directory shows when nothing narrows the bank yet, as on the website.
    var showsDirectory: Bool {
        subject.isEmpty && topic.isEmpty && noteKey.isEmpty && status.isEmpty && paper.isEmpty
            && search.trimmingCharacters(in: .whitespaces).isEmpty && !browseAll && !directory.isEmpty
    }

    private(set) var loaded = false
    private var page = 0
    private var totalPages = 1
    private var generation = 0

    var hasMore: Bool { page < totalPages }

    func reload() async {
        generation += 1
        page = 0
        totalPages = 1
        loading = true
        error = nil
        await fetch(generation, reset: true)
    }

    func loadMore() async {
        if loading || !hasMore || !loaded { return }
        loading = true
        await fetch(generation, reset: false)
    }

    private func fetch(_ gen: Int, reset: Bool) async {
        var q: [String: String] = [
            "page": "\(page + 1)",
            "page_size": "15",
            "sort": sort,
            "include_facets": "1",
        ]
        if subject.isEmpty {
            q["my_subjects_only"] = "true"
        } else {
            q["subject"] = subject
        }
        if !topic.isEmpty { q["topic"] = topic }
        if !noteKey.isEmpty { q["note_key"] = noteKey }
        if !status.isEmpty { q["status"] = status }
        if !paper.isEmpty { q["paper"] = paper }
        let term = search.trimmingCharacters(in: .whitespaces)
        if !term.isEmpty { q["search"] = term }
        do {
            let d = try await API.shared.get("/api/bank", query: q)
            if gen != generation { return }
            let items = d["questions"].list.map { Question($0) }
            if reset {
                questions = items
            } else {
                let have = Set(questions.map { $0.id })
                questions.append(contentsOf: items.filter { !have.contains($0.id) })
            }
            page += 1
            totalPages = max(1, d["total_pages"].int(1))
            total = d["total_matching"].int(d["total"].int(questions.count))
            let names = d["facets"]["subjects"].list.map { $0["name"].string }.filter { !$0.isEmpty }
            if !names.isEmpty { facetSubjects = names }
            if reset {
                if subject.isEmpty && topic.isEmpty && status.isEmpty && paper.isEmpty && noteKey.isEmpty
                    && search.trimmingCharacters(in: .whitespaces).isEmpty {
                    let cards = DirSubject.list(from: d["facets"])
                    if !cards.isEmpty { directory = cards }
                }
                matchMode = d["topic_match_mode"].string
                matchedLabel = d["resolved_topic_label"].string
                contentKey = [subject, topic, noteKey, status, paper, sort, search, browseAll ? "all" : ""].joined(separator: "|")
            }
            loaded = true
            error = nil
        } catch is CancellationError {
            // The screen went away; nothing to show.
        } catch {
            if gen == generation { self.error = error.localizedDescription }
        }
        if gen == generation { loading = false }
    }
}

/// Practice: Questions, Flashcards and Packs under one tab.
struct PracticeView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @StateObject private var bank = BankModel()
    @State private var route: PagerRoute?
    @State private var showPager = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if layout.wide {
                    HStack(alignment: .center, spacing: 20) {
                        Text("Practice")
                            .font(PPFont.display(30, .semibold))
                            .foregroundStyle(c.ink)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Segmented(options: [(0, "Questions"), (1, "Flashcards"), (2, "Packs")], value: $app.practiceTab)
                            .frame(maxWidth: 440)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Practice")
                            .font(PPFont.display(28, .semibold))
                            .foregroundStyle(c.ink)
                            .accessibilityAddTraits(.isHeader)
                        Segmented(options: [(0, "Questions"), (1, "Flashcards"), (2, "Packs")], value: $app.practiceTab)
                    }
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, layout.wide ? 20 : 8)
            .padding(.bottom, 10)
            .ppContentWidth()

            switch app.practiceTab {
            case 1: FlashcardsView()
            case 2: PacksView(open: open)
            default: QuestionsView(bank: bank, open: open)
            }
        }
        .ppPage(c)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showPager) {
            if let r = route {
                QuestionPagerView(route: r)
            }
        }
    }

    private func open(_ r: PagerRoute) {
        if r.questions.isEmpty { return }
        route = r
        showPager = true
    }
}

// MARK: Question bank

struct QuestionsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @ObservedObject var bank: BankModel
    let open: (PagerRoute) -> Void
    @State private var demoOpened = false

    private let statuses: [(String, String)] = [
        ("", "All"), ("unseen", "New"), ("mistakes", "Mistakes"), ("correct", "Correct"), ("bookmarked", "Saved"),
    ]
    private let sorts: [(String, String)] = [
        ("year_desc", "Newest first"), ("year_asc", "Oldest first"), ("weakest", "Weakest topics first"),
        ("difficulty_desc", "Hardest first"), ("difficulty_asc", "Easiest first"),
    ]

    private var subjectNames: [String] {
        let mine = app.user?.subjects.map { $0.subject } ?? []
        return Syllabus.deduplicatedSubjects(mine.isEmpty ? bank.facetSubjects : mine)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                searchField
                filterRow
                if !bank.topic.isEmpty || !bank.paper.isEmpty { topicRow }
                if app.api.demo && Launch.screen == "banners" {
                    bannerGallery
                } else if bank.showsDirectory {
                    directory
                } else {
                    if !bank.topic.isEmpty && (bank.matchMode == "unit" || bank.matchMode == "subtopic") && !bank.matchedLabel.isEmpty {
                        matchedNote
                    }
                    summary
                    content
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.bottom, 24)
            .ppContentWidth()
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await bank.reload() }
        .task {
            if app.api.demo && Launch.screen == "questionlist" && !bank.loaded { bank.browseAll = true }
            if takeRequest() || !bank.loaded { await bank.reload() }
            demoJump()
        }
        .onChange(of: app.bankRequest) { _ in
            if takeRequest() { Task { await bank.reload() } }
        }
    }

    /// Filters handed over from another tab ("practise this topic").
    private func takeRequest() -> Bool {
        guard let r = app.bankRequest else { return false }
        app.bankRequest = nil
        bank.subject = r.subject
        bank.topic = r.topic
        bank.noteKey = r.noteKey
        bank.status = r.status
        bank.paper = r.paper
        bank.sort = r.sort
        bank.search = ""
        bank.browseAll = false
        return true
    }

    private func demoJump() {
        if !app.api.demo || demoOpened || bank.questions.isEmpty { return }
        let screen = Launch.screen
        if ["question", "timed", "scratchpad", "booklet"].contains(screen) {
            demoOpened = true
            open(PagerRoute(title: "Questions", questions: bank.questions, start: 0, timed: screen == "timed"))
        }
    }

    private func reload() {
        Task { await bank.reload() }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(c.muted)
            TextField("Search questions", text: $bank.search)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { reload() }
            if !bank.search.isEmpty {
                Button {
                    bank.search = ""
                    reload()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(c.muted).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .ppField(c)
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("All my subjects") {
                        bank.subject = ""
                        bank.topic = ""
                        bank.noteKey = ""
                        bank.browseAll = false
                        reload()
                    }
                    Button("Every question") {
                        bank.subject = ""
                        bank.topic = ""
                        bank.noteKey = ""
                        bank.browseAll = true
                        reload()
                    }
                    ForEach(subjectNames, id: \.self) { name in
                        Button(Syllabus.shortSubject(name)) {
                            bank.subject = name
                            bank.topic = ""
                            bank.noteKey = ""
                            reload()
                        }
                    }
                } label: {
                    ChipLabel(title: bank.subject.isEmpty ? "All subjects" : Syllabus.shortSubject(bank.subject), icon: "chevron.down", selected: !bank.subject.isEmpty)
                }
                ForEach(statuses, id: \.0) { item in
                    Chip(item.1, selected: bank.status == item.0) {
                        bank.status = item.0
                        reload()
                    }
                }
                Menu {
                    ForEach(sorts, id: \.0) { item in
                        Button {
                            bank.sort = item.0
                            reload()
                        } label: {
                            if bank.sort == item.0 {
                                Label(item.1, systemImage: "checkmark")
                            } else {
                                Text(item.1)
                            }
                        }
                    }
                } label: {
                    ChipLabel(title: "Sort", icon: "arrow.up.arrow.down", selected: false)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var topicRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !bank.topic.isEmpty {
                    MonoLabel("Topic")
                    Chip(bank.topic, selected: true, icon: "xmark") {
                        bank.topic = ""
                        bank.noteKey = ""
                        reload()
                    }
                }
                if !bank.paper.isEmpty {
                    MonoLabel("Paper")
                    Chip(bank.paper, selected: true, icon: "xmark") {
                        bank.paper = ""
                        reload()
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Directory

    private var myLevels: [String: String] {
        var out: [String: String] = [:]
        for s in app.user?.subjects ?? [] { out[Syllabus.canonicalSubjectKey(s.subject)] = s.level }
        return out
    }

    /// Subject cards. With subjects picked, only those; otherwise every subject.
    private var directorySubjects: [DirSubject] {
        let mine = app.user?.subjects.map { $0.subject } ?? []
        var seen = Set<String>()
        var out: [DirSubject] = []
        for s in bank.directory {
            let key = Syllabus.canonicalSubjectKey(s.name)
            if seen.contains(key) { continue }
            if !mine.isEmpty && !mine.contains(where: { Syllabus.sameSubject($0, s.name) }) { continue }
            seen.insert(key)
            out.append(s)
        }
        return out.isEmpty ? bank.directory : out
    }

    private var directory: some View {
        let list = directorySubjects
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                MonoLabel("\(list.count) subject\(list.count == 1 ? "" : "s")")
                Spacer(minLength: 0)
                directoryLegend
            }
            LazyVGrid(columns: ppGridColumns(layout, minimum: 360), alignment: .leading, spacing: 14) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, s in
                SubjectDirectoryCard(
                    subject: s,
                    level: myLevels[Syllabus.canonicalSubjectKey(s.name)] ?? "",
                    onTopic: { topic in
                        bank.subject = s.name
                        bank.topic = topic
                        bank.noteKey = ""
                        reload()
                    },
                    onBrowse: {
                        bank.subject = s.name
                        bank.topic = ""
                        bank.noteKey = ""
                        reload()
                    }
                )
                .staggerIn(index, key: "dir")
            }
            }
            Button {
                bank.browseAll = true
                reload()
            } label: {
                Label("Browse every question", systemImage: "list.bullet")
                    .font(PPFont.body(14, .medium))
                    .foregroundStyle(c.ink2)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// Every banner, for comparing with the website (sample data only).
    private var bannerGallery: some View {
        let names = ["Physics", "Chemistry", "Mathematics", "Biology", "Economics", "Computer Science",
                     "Environmental Systems and Societies", "History", "English", "Music", "Theory of Knowledge"]
        return VStack(spacing: 10) {
            ForEach(names, id: \.self) { name in
                ZStack(alignment: .bottomLeading) {
                    SubjectBanner(subject: name, height: 98)
                    Text("\(name) → \(BannerArt.key(for: name))").font(PPFont.mono(10)).foregroundStyle(c.muted).padding(6)
                }
                .background(c.paper)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            }
        }
    }

    private var directoryLegend: some View {
        HStack(spacing: 8) {
            ForEach([("weak", "Weak"), ("building", "Building"), ("strong", "Strong")], id: \.0) { item in
                HStack(spacing: 4) {
                    Capsule().fill(TopicLook.edge(item.0, c)).frame(width: 10, height: 5)
                    Text(item.1).font(PPFont.body(11.5)).foregroundStyle(c.muted)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// When a note's topic has no questions of its own, say which related ones are shown.
    private var matchedNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(c.muted)
                .padding(.top, 2)
            Text(bank.matchMode == "unit"
                ? "No questions for this exact topic yet. Showing the closest unit: \(bank.matchedLabel)."
                : "Showing questions for the closest topic: \(bank.matchedLabel).")
                .font(PPFont.body(13))
                .foregroundStyle(c.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var summary: some View {
        HStack {
            MonoLabel(bank.loaded ? "\(bank.total) questions" : "Loading")
            Spacer()
            if !bank.questions.isEmpty {
                Button {
                    open(PagerRoute(title: "Timed practice", questions: bank.questions, start: 0, timed: true))
                } label: {
                    Label("Timed practice", systemImage: "timer")
                        .font(PPFont.body(14, .semibold))
                        .foregroundStyle(c.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if bank.questions.isEmpty {
            if bank.loading || !bank.loaded && bank.error == nil {
                LoadingView()
            } else if let error = bank.error {
                MessageView(title: "Couldn't load questions", message: error, actionLabel: "Try again") { reload() }
            } else {
                MessageView(title: "No questions match", message: "Try fewer filters or another subject.", actionLabel: "Clear filters") {
                    bank.subject = ""
                    bank.topic = ""
                    bank.noteKey = ""
                    bank.status = ""
                    bank.paper = ""
                    bank.search = ""
                    reload()
                }
            }
        } else {
            LazyVGrid(columns: ppGridColumns(layout, minimum: 380, spacing: 10), alignment: .leading, spacing: 10) {
            ForEach(Array(bank.questions.enumerated()), id: \.element.id) { index, q in
                Button {
                    open(PagerRoute(title: "Questions", questions: bank.questions, start: index, timed: false))
                } label: {
                    QuestionRow(question: q)
                }
                .buttonStyle(PressStyle())
                .staggerIn(index, key: bank.contentKey)
                .onAppear {
                    if index >= bank.questions.count - 3 { Task { await bank.loadMore() } }
                }
            }
            }
            if bank.loading {
                ProgressView().tint(c.accent).frame(maxWidth: .infinity, minHeight: 56)
            } else if let error = bank.error {
                MessageView(title: "Couldn't load more", message: error, actionLabel: "Try again") {
                    Task { await bank.loadMore() }
                }
            }
        }
    }
}

/// Looks like a `Chip`, for use as a menu label.
struct ChipLabel: View {
    @Environment(\.pp) private var c
    let title: String
    var icon: String?
    var selected: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(PPFont.body(14, selected ? .semibold : .medium)).lineLimit(1)
            if let icon = icon {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            }
        }
        .foregroundStyle(selected ? c.onPrimary : c.ink)
        .padding(.horizontal, 14)
        .frame(minHeight: 40)
        .background(selected ? c.primary : c.paper, in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Color.clear : c.line2, lineWidth: 1))
        .contentShape(Capsule())
    }
}

enum StatusLook {
    static func icon(_ status: String) -> String {
        switch status {
        case "correct": return "checkmark.circle.fill"
        case "partial": return "circle.lefthalf.filled"
        case "wrong": return "xmark.circle.fill"
        default: return "circle"
        }
    }

    static func label(_ status: String) -> String {
        switch status {
        case "correct": return "Correct"
        case "partial": return "Partly right"
        case "wrong": return "Missed"
        default: return "Not tried"
        }
    }

    static func color(_ status: String, _ c: Palette) -> Color {
        switch status {
        case "correct": return c.ok
        case "partial": return c.warn
        case "wrong": return c.bad
        default: return c.line2
        }
    }
}

struct QuestionRow: View {
    @Environment(\.pp) private var c
    @ObservedObject var question: Question

    private var preview: String {
        let text = Syllabus.plain(question.text)
        return text.isEmpty ? "Scanned question. Open to view." : text
    }

    private var meta: String {
        var parts: [String] = []
        let code = Syllabus.code(question.topic)
        let title = Syllabus.title(question.topic)
        if !code.isEmpty {
            parts.append(code)
        } else if !title.isEmpty {
            parts.append(title)
        }
        if question.marks > 0 { parts.append(question.marks == 1 ? "1 mark" : "\(question.marks) marks") }
        if !question.difficulty.isEmpty { parts.append(question.difficulty.capitalized) }
        return parts.joined(separator: " · ")
    }

    private var tried: Bool {
        question.attempts > 0 || (!question.status.isEmpty && question.status != "unseen")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Neutral indicator so previous right/wrong outcomes stay hidden on revisit.
            Image(systemName: tried ? "circle.inset.filled" : "circle")
                .font(.system(size: 18))
                .foregroundStyle(tried ? c.muted : c.line2)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    MonoLabel(question.sourceLine.isEmpty ? Syllabus.shortSubject(question.subject) : question.sourceLine)
                    Spacer(minLength: 0)
                    if question.bookmarked {
                        Image(systemName: "bookmark.fill").font(.system(size: 12)).foregroundStyle(c.accent)
                    }
                }
                Text(preview)
                    .font(PPFont.body(15))
                    .foregroundStyle(c.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(meta)
                    .font(PPFont.body(12.5))
                    .foregroundStyle(c.muted)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tried ? "Attempted" : "New"). \(question.sourceLine). \(preview). \(meta)")
    }
}
