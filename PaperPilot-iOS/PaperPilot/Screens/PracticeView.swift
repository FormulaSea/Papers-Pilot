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
        if subject.isEmpty && !browseAll {
            q["my_subjects_only"] = "true"
        } else if !subject.isEmpty {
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

/// Practice: Questions, Cards and Packs under one tab.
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
                let kickers = ["Question bank · Past IB papers", "Exam essentials · Markscheme wording", "Practice packs · Print or on screen"]
                let titles = ["My IB Subjects", "Cards", "Packs"]
                let tab = min(max(app.practiceTab, 0), 2)
                let heading = VStack(alignment: .leading, spacing: 3) {
                    Text(kickers[tab].uppercased())
                        .font(PPFont.mono(10.5, .medium))
                        .tracking(0.8)
                        .foregroundStyle(c.accent)
                        .lineLimit(1)
                    Text(titles[tab])
                        .font(PPFont.display(layout.wide ? 32 : 31, .bold))
                        .foregroundStyle(c.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                if layout.wide {
                    HStack(alignment: .bottom, spacing: 20) {
                        heading
                        Spacer(minLength: 0)
                        Segmented(options: [(0, "Questions"), (1, "Cards"), (2, "Packs")], value: $app.practiceTab)
                            .frame(maxWidth: 440)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        heading
                        Segmented(options: [(0, "Questions"), (1, "Cards"), (2, "Packs")], value: $app.practiceTab)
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
        .onChange(of: app.practiceTab) { _ in showPager = false }
        .onReceive(NotificationCenter.default.publisher(for: .ppTabReselected)) { n in
            if (n.object as? Int) == 1 { showPager = false }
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
    @State private var recent: [Question] = []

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
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    searchField
                    filterMenu
                    practiceMenu
                }
                if !bank.topic.isEmpty || !bank.paper.isEmpty || !bank.status.isEmpty { topicRow }
                if app.api.demo && Launch.screen == "banners" {
                    bannerGallery
                } else if bank.showsDirectory {
                    directory
                    if layout.wide { wideSections }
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !bank.showsDirectory && !bank.questions.isEmpty {
                startBar
            }
        }
        .task {
            if layout.wide && recent.isEmpty {
                if let d = try? await app.api.get("/api/bank", query: ["status": "mistakes", "page_size": "4", "my_subjects_only": "true"]) {
                    recent = d["questions"].list.map { Question($0) }
                }
            }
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

    /// The website's Practice menu: a timed paper, a mistake drill or an unseen set.
    private var practiceMenu: some View {
        Menu {
            Section("Timed paper") {
                ForEach([15, 30, 60], id: \.self) { m in
                    Button("\(m) minutes") { timed(m, from: bank.questions) }
                        .disabled(bank.questions.isEmpty)
                }
            }
            Section {
                Button {
                    bank.status = "mistakes"
                    bank.sort = "weakest"
                    reload()
                } label: { Label("Mistake drill", systemImage: "xmark.square") }
                Button {
                    bank.status = "unseen"
                    reload()
                } label: { Label("Unseen set", systemImage: "star") }
            }
        } label: {
            HStack(spacing: 4) {
                Text("Practice").font(PPFont.body(14, .semibold))
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(c.ink)
            .padding(.horizontal, 12)
            .frame(height: 48)
            .ppGlass(in: Capsule(), interactive: true, fallback: c.paper, border: c.line)
            .contentShape(Capsule())
        }
        .accessibilityLabel("Practice: timed paper, mistake drill or unseen set")
    }

    /// Subject, status and order, behind one glass button next to search.
    private var filterMenu: some View {
        Menu {
            Section("Subject") {
                Button {
                    bank.subject = ""
                    bank.topic = ""
                    bank.noteKey = ""
                    bank.browseAll = false
                    reload()
                } label: { menuLabel("My subjects", on: bank.subject.isEmpty && !bank.browseAll) }
                Button {
                    bank.subject = ""
                    bank.topic = ""
                    bank.noteKey = ""
                    bank.browseAll = true
                    reload()
                } label: { menuLabel("All IB", on: bank.subject.isEmpty && bank.browseAll) }
                ForEach(subjectNames, id: \.self) { name in
                    Button {
                        bank.subject = name
                        bank.topic = ""
                        bank.noteKey = ""
                        reload()
                    } label: { menuLabel(Syllabus.shortSubject(name), on: Syllabus.sameSubject(bank.subject, name)) }
                }
            }
            Section("Show") {
                ForEach(statuses, id: \.0) { item in
                    Button {
                        bank.status = item.0
                        reload()
                    } label: { menuLabel(item.1, on: bank.status == item.0) }
                }
            }
            Section("Order") {
                ForEach(sorts, id: \.0) { item in
                    Button {
                        bank.sort = item.0
                        reload()
                    } label: { menuLabel(item.1, on: bank.sort == item.0) }
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(c.ink)
                .frame(width: 48, height: 48)
                .ppGlass(in: Circle(), interactive: true, fallback: c.paper, border: c.line)
                .contentShape(Circle())
        }
        .accessibilityLabel("Filters")
    }

    @ViewBuilder
    private func menuLabel(_ title: String, on: Bool) -> some View {
        if on {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private func packButton(_ q: Question) -> some View {
        let inPack = app.inPack(q)
        return Button {
            app.togglePack(q)
        } label: {
            Image(systemName: inPack ? "checkmark" : "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(inPack ? c.onPrimary : c.ink)
                .frame(width: 32, height: 32)
                .background(inPack ? c.primary : Color.clear, in: Circle())
                .ppGlass(in: Circle(), interactive: true, fallback: c.paper, border: c.line)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .padding(4)
        .accessibilityLabel(inPack ? "Remove from pack" : "Add to pack")
    }

    /// Pack count and "Start one at a time", floating over the list.
    private var startBar: some View {
        HStack(spacing: 10) {
            Button {
                app.practiceTab = 2
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "tray.full").font(.system(size: 15, weight: .medium))
                    Text("\(app.packItems.count)").font(PPFont.body(16, .semibold))
                }
                .foregroundStyle(c.ink)
                .padding(.horizontal, 16)
                .frame(height: 50)
                .ppGlass(in: Capsule(), interactive: true, fallback: c.paper, border: c.line)
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Pack, \(app.packItems.count) questions")
            PPButton("Start one at a time", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 50) {
                open(PagerRoute(title: "Questions", questions: bank.questions, start: 0, timed: false))
            }
        }
        .padding(.horizontal, layout.gutter)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: layout.wide ? 560 : .infinity)
        .frame(maxWidth: .infinity)
    }

    /// 15, 30 or 60 minutes of questions from the current list, about 90 s per mark.
    private func timed(_ minutes: Int, from pool: [Question]) {
        var picked: [Question] = []
        var seconds = 0
        for q in pool {
            if seconds >= minutes * 60 { break }
            picked.append(q)
            seconds += max(1, q.marks) * 90
        }
        if picked.isEmpty { return }
        open(PagerRoute(title: "\(minutes)-minute set", questions: picked, start: 0, timed: true))
    }

    private func timedChips(_ pool: [Question]) -> some View {
        HStack(spacing: 8) {
            MonoLabel("Timed practice")
            ForEach([15, 30, 60], id: \.self) { m in
                Button {
                    timed(m, from: pool)
                } label: {
                    Text("\(m) min")
                        .font(PPFont.body(13.5, .medium))
                        .foregroundStyle(c.ink)
                        .padding(.horizontal, 13)
                        .frame(height: 36)
                        .ppGlass(in: Capsule(), interactive: true, fallback: c.paper, border: c.line2)
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Timed practice, \(m) minutes")
            }
            Spacer(minLength: 0)
        }
        .disabled(pool.isEmpty)
    }

    /// iPad, under the subject cards: recently missed and timed sets, as on the website.
    private var wideSections: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Recently missed").font(PPFont.display(19, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                if recent.isEmpty {
                    Text("Nothing to redo. Questions you mark Partly or Review again show up here.")
                        .font(PPFont.body(13.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { index, q in
                        Button {
                            open(PagerRoute(title: "Recently missed", questions: recent, start: index, timed: false))
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(c.bad).frame(width: 7, height: 7)
                                Text([Syllabus.code(q.topic).isEmpty ? Syllabus.title(q.topic) : Syllabus.code(q.topic), q.paper, q.marks > 0 ? "\(q.marks) marks" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(PPFont.body(14)).foregroundStyle(c.ink).lineLimit(1)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(c.line2)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottom) { Rectangle().fill(c.line).frame(height: 1) }
                    }
                }
            }
            .padding(.top, 12)
            .overlay(alignment: .top) { Rectangle().fill(c.ink).frame(height: 1) }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                Text("Timed practice").font(PPFont.display(19, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                Text("A set under exam conditions from your subjects, about 90 seconds a mark.")
                    .font(PPFont.body(13.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                timedChips(bank.questions)
            }
            .padding(.top, 12)
            .overlay(alignment: .top) { Rectangle().fill(c.ink).frame(height: 1) }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 8)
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
                if !bank.status.isEmpty {
                    Chip(statuses.first(where: { $0.0 == bank.status })?.1 ?? bank.status, selected: true, icon: "xmark") {
                        bank.status = ""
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
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(bank.subject.isEmpty ? (bank.browseAll ? "All IB" : "My subjects") : Syllabus.shortSubject(bank.subject))
                    .font(PPFont.body(14, .medium))
                    .foregroundStyle(c.ink2)
                Spacer()
                Text(bank.loaded ? "\(bank.total) found" : "Loading")
                    .font(PPFont.body(14))
                    .foregroundStyle(c.muted)
            }
            timedChips(bank.questions)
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
                .overlay(alignment: .bottomTrailing) { packButton(q) }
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
        case "correct": return "Full marks"
        case "partial": return "Partly"
        case "wrong": return "Review it"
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                MonoLabel(question.sourceLine.isEmpty ? Syllabus.shortSubject(question.subject) : question.sourceLine)
                Spacer(minLength: 0)
                if question.bookmarked {
                    Image(systemName: "bookmark.fill").font(.system(size: 12)).foregroundStyle(c.accent)
                }
                // Neutral "Tried" so earlier right/wrong outcomes stay hidden on revisit.
                if tried {
                    Text("Tried")
                        .font(PPFont.body(11, .semibold))
                        .foregroundStyle(c.ink2)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(c.surface2, in: Capsule())
                }
            }
            Text(preview)
                .font(PPFont.serif(16.5))
                .foregroundStyle(c.ink)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Circle().fill(c.accent).frame(width: 6, height: 6)
                Text(meta)
                    .font(PPFont.body(12.5))
                    .foregroundStyle(c.muted)
                    .lineLimit(1)
            }
            .padding(.trailing, 40)
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.paper, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tried ? "Attempted" : "New"). \(question.sourceLine). \(preview). \(meta)")
    }
}
