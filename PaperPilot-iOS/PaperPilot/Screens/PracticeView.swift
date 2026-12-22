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
    /// One or more syllabus topics (the website lets you tick several).
    @Published var topics: [String] = []
    var topic: String {
        get { topics.first ?? "" }
        set { topics = newValue.isEmpty ? [] : [newValue] }
    }
    @Published var level = ""
    @Published var difficulty = ""
    @Published var yearMin: Int?
    @Published var yearMax: Int?
    @Published var marksMin: Int?
    @Published var marksMax: Int?
    /// Topics and exam years in the current subject, from the server's facets.
    @Published var facetTopics: [(name: String, count: Int)] = []
    @Published var facetYears: [Int] = []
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
    /// My subjects or All IB, for the subject cards.
    @Published var allIB = false
    @Published var totalMarks = 0
    @Published var poolCount = 0
    /// When a note's topic had no exact questions, the closest topic or unit the server used.
    @Published var matchedLabel = ""
    @Published var matchMode = ""
    /// Changes whenever the list shows different questions, to ease new cards in.
    @Published var contentKey = ""

    /// The directory shows when nothing narrows the bank yet, as on the website.
    var showsDirectory: Bool {
        subject.isEmpty && !narrowed && noteKey.isEmpty
            && search.trimmingCharacters(in: .whitespaces).isEmpty && !browseAll && !directory.isEmpty
    }

    /// Any filter beyond the subject that narrows the list.
    var narrowed: Bool {
        !topics.isEmpty || !status.isEmpty || !paper.isEmpty || !level.isEmpty || !difficulty.isEmpty
            || yearMin != nil || yearMax != nil || marksMin != nil || marksMax != nil
    }

    /// How many filters are on, for the badge on the filter button.
    var activeFilters: Int {
        [!subject.isEmpty || browseAll, !topics.isEmpty, !level.isEmpty, !paper.isEmpty, !difficulty.isEmpty,
         yearMin != nil || yearMax != nil, marksMin != nil || marksMax != nil, !status.isEmpty, sort != "year_desc"]
            .filter { $0 }.count
    }

    func clearFilters() {
        subject = ""; topics = []; noteKey = ""; browseAll = false
        level = ""; paper = ""; difficulty = ""; status = ""
        yearMin = nil; yearMax = nil; marksMin = nil; marksMax = nil
        sort = "year_desc"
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
        if subject.isEmpty && !browseAll && !allIB {
            q["my_subjects_only"] = "true"
        } else if !subject.isEmpty {
            q["subject"] = subject
        }
        if topics.count > 1 {
            q["topics"] = topics.joined(separator: "||")
        } else if let t = topics.first {
            q["topic"] = t
        }
        if !noteKey.isEmpty { q["note_key"] = noteKey }
        // Saved questions are a flag of their own on the server, not a status.
        if status == "bookmarked" {
            q["bookmarked"] = "true"
        } else if !status.isEmpty {
            q["status"] = status
        }
        if !paper.isEmpty { q["paper"] = paper }
        if !level.isEmpty { q["level"] = level }
        if !difficulty.isEmpty { q["difficulty"] = difficulty }
        if let v = yearMin { q["year_min"] = "\(v)" }
        if let v = yearMax { q["year_max"] = "\(v)" }
        if let v = marksMin { q["marks_min"] = "\(v)" }
        if let v = marksMax { q["marks_max"] = "\(v)" }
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
                let ts = d["facets"]["topics"].list.map { (name: $0["name"].string, count: $0["count"].int) }.filter { !$0.name.isEmpty }
                if !ts.isEmpty || !subject.isEmpty { facetTopics = ts }
                let ys = d["facets"]["years"].list.compactMap { y -> Int? in
                    let v = y["year"].exists ? y["year"].int : y.int
                    return v > 1990 ? v : nil
                }
                if !ys.isEmpty { facetYears = Array(Set(ys)).sorted() }
            }
            if reset {
                if subject.isEmpty && !narrowed && noteKey.isEmpty
                    && search.trimmingCharacters(in: .whitespaces).isEmpty {
                    let cards = DirSubject.list(from: d["facets"])
                    if !cards.isEmpty { directory = cards }
                    totalMarks = d["facets"]["total_marks"].int
                    poolCount = d["facets"]["total_questions"].int(total)
                }
                matchMode = d["topic_match_mode"].string
                matchedLabel = d["resolved_topic_label"].string
                contentKey = [subject, topics.joined(separator: ","), noteKey, status, paper, level, difficulty,
                              "\(yearMin ?? 0)-\(yearMax ?? 0)", "\(marksMin ?? -1)-\(marksMax ?? -1)", sort, search, browseAll ? "all" : ""].joined(separator: "|")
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

/// Practice: subjects → topics → questions, with practice modes up front.
/// The pack opens as a sheet; Cards has its own tab.
struct PracticeView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @StateObject private var bank = BankModel()
    @State private var route: PagerRoute?
    @State private var showPager = false

    /// practiceTab 2 used to be the Packs segment; it now opens the pack sheet.
    private var packsShown: Binding<Bool> {
        Binding(get: { app.practiceTab == 2 }, set: { if !$0 { app.practiceTab = 0 } })
    }

    var body: some View {
        QuestionsView(bank: bank, open: open)
            .ppPage(c)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showPager) {
                if let r = route {
                    QuestionPagerView(route: r)
                }
            }
            .sheet(isPresented: packsShown) {
                NavigationStack {
                    PacksView(open: { r in
                        app.practiceTab = 0
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { open(r) }
                    })
                    .padding(.top, 8)
                    .background(c.bg.ignoresSafeArea())
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { app.practiceTab = 0 }.fontWeight(.semibold)
                        }
                    }
                }
                .environmentObject(app)
                .environment(\.pp, c)
                .environment(\.ppLayout, layout)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var bank: BankModel
    let open: (PagerRoute) -> Void
    @State private var demoOpened = false
    @State private var recent: [Question] = []
    @State private var mistakeCount = 0
    @State private var setKind = "unseen"
    @State private var setMinutes = 25
    @State private var startingSet = false
    @State private var showFilters = false
    /// One, Scroll or List, remembered like the website's pp_bank_view.
    @AppStorage("pp_bank_view") private var viewMode = BankViewMode.one.rawValue
    /// The question shown in One.
    @State private var focus = 0
    /// A subject's own page (its topics), between Practice and a list of questions.
    @State private var subjectPage: DirSubject?

    private let statuses: [(String, String)] = [
        ("", "All"), ("unseen", "Unseen"), ("mistakes", "Mistakes"), ("correct", "Mastered"), ("bookmarked", "Saved"),
    ]
    private let sorts: [(String, String)] = [
        ("year_desc", "Newest paper"), ("year_asc", "Oldest paper"), ("difficulty_desc", "Hardest → Easiest"),
        ("difficulty_asc", "Easiest → Hardest"), ("topic", "Topic & marks"), ("marks_desc", "Most marks"),
        ("marks_asc", "Fewest marks"), ("weakest", "Weakest first"), ("newest", "Recently added"),
    ]

    private var subjectNames: [String] {
        let mine = app.user?.subjects.map { $0.subject } ?? []
        return Syllabus.deduplicatedSubjects(mine.isEmpty ? bank.facetSubjects : mine)
    }

    var body: some View {
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 14) {
                if app.api.demo && Launch.screen == "banners" {
                    bannerGallery
                } else if let s = subjectPage, bank.showsDirectory {
                    SubjectPage(
                        subject: s,
                        level: myLevels[Syllabus.canonicalSubjectKey(s.name)] ?? "",
                        onBack: { PPMotion.with(PPMotion.short, reduced: reduceMotion) { subjectPage = nil } },
                        onTopic: { topic, sort in
                            bank.clearFilters()
                            bank.subject = s.name
                            bank.topic = topic
                            if let sort = sort { bank.sort = sort }
                            reload()
                        },
                        onBrowse: { paper in
                            bank.clearFilters()
                            bank.subject = s.name
                            bank.paper = paper
                            reload()
                        }
                    )
                } else if bank.showsDirectory {
                    practiceHome
                } else {
                    resultsHeader
                    HStack(spacing: 10) {
                        searchField
                        filterMenu
                        practiceMenu
                    }
                    if bank.narrowed { topicRow }
                    if !bank.topic.isEmpty && (bank.matchMode == "unit" || bank.matchMode == "subtopic") && !bank.matchedLabel.isEmpty {
                        matchedNote
                    }
                    summary
                    content
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .ppContentWidth()
        }
        .sheet(isPresented: $showFilters) {
            filterSheet
                .environment(\.pp, c)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await bank.reload() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !bank.showsDirectory && !bank.questions.isEmpty && viewMode != BankViewMode.one.rawValue {
                startBar
            } else if bank.showsDirectory && subjectPage != nil && !app.packItems.isEmpty {
                packPill
            }
        }
        .onChange(of: bank.contentKey) { _ in focus = 0 }
        .task {
            // On the side: the page doesn't wait for it.
            if recent.isEmpty { Task { await loadMissed() } }
            if app.api.demo && !bank.loaded {
                switch Launch.screen {
                case "questionlist": bank.browseAll = true; viewMode = BankViewMode.one.rawValue
                case "questionscroll": bank.browseAll = true; viewMode = BankViewMode.scroll.rawValue
                case "questionrows": bank.browseAll = true; viewMode = BankViewMode.list.rawValue
                case "filters": bank.browseAll = true; showFilters = true
                default: break
                }
            }
            if takeRequest() || !bank.loaded { await bank.reload() }
            demoJump()
        }
        .onChange(of: app.bankRequest) { _ in
            if takeRequest() { Task { await bank.reload() } }
        }
    }

    private func loadMissed() async {
        guard let d = try? await app.api.get("/api/bank", query: ["status": "mistakes", "page_size": "4", "my_subjects_only": "true"]) else { return }
        recent = Array(d["questions"].list.map { Question($0) }.prefix(4))
        mistakeCount = d["total_matching"].int(d["total"].int(recent.count))
    }

    /// Filters handed over from another tab ("practise this topic").
    private func takeRequest() -> Bool {
        guard let r = app.bankRequest else { return false }
        app.bankRequest = nil
        bank.clearFilters()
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
        if app.api.demo && !demoOpened && Launch.screen == "subject", let first = directorySubjects.first {
            demoOpened = true
            subjectPage = first
            return
        }
        if !app.api.demo || demoOpened || bank.questions.isEmpty { return }
        let screen = Launch.screen
        if ["question", "timed", "scratchpad", "booklet", "msheet"].contains(screen) {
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
            TextField("Search questions, codes, equations…", text: $bank.search)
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
            Section("Timed session · questions that fit the minutes") {
                ForEach([15, 25, 45, 60], id: \.self) { m in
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
            if !bank.showsDirectory && !bank.questions.isEmpty {
                Section {
                    Button {
                        open(PagerRoute(title: "Questions", questions: bank.questions, start: 0, timed: true))
                    } label: { Label("Practice current page", systemImage: "timer") }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("Questions").font(PPFont.body(14, .semibold))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold))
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
    /// Filters open in a sheet with every choice visible, instead of a long menu.
    private var filterMenu: some View {
        let active = bank.activeFilters
        return Button {
            showFilters = true
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.body.weight(.semibold))
                .foregroundStyle(c.ink)
                .frame(width: 48, height: 48)
                .ppGlass(in: Circle(), interactive: true, fallback: c.paper, border: c.line)
                .overlay(alignment: .topTrailing) {
                    if active > 0 {
                        Text("\(active)")
                            .font(PPFont.body(11, .bold))
                            .foregroundStyle(c.onAccent)
                            .frame(width: 18, height: 18)
                            .background(c.accent, in: Circle())
                            .offset(x: 2, y: -2)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(active > 0 ? "Filters, \(active) on" : "Filters")
    }

    private var filterSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    filterGroup("Subject") {
                        FlowLayout(spacing: 8, lineSpacing: 8) {
                            filterChip("My subjects", on: bank.subject.isEmpty && !bank.browseAll) {
                                bank.subject = ""; bank.topics = []; bank.noteKey = ""; bank.browseAll = false
                            }
                            ForEach(subjectNames, id: \.self) { name in
                                filterChip(Syllabus.shortSubject(name), on: Syllabus.sameSubject(bank.subject, name), subject: name) {
                                    bank.subject = name; bank.topics = []; bank.noteKey = ""
                                }
                            }
                            filterChip("All IB", on: bank.subject.isEmpty && bank.browseAll) {
                                bank.subject = ""; bank.topics = []; bank.noteKey = ""; bank.browseAll = true
                            }
                        }
                    }
                    filterGroup("Syllabus topic") {
                        NavigationLink {
                            TopicPicker(bank: bank, onChange: reload)
                                .environment(\.pp, c)
                        } label: {
                            HStack {
                                Text(bank.topics.isEmpty ? "All syllabus topics" : (bank.topics.count == 1 ? bank.topics[0] : "\(bank.topics.count) topics selected"))
                                    .font(PPFont.body(15.5))
                                    .foregroundStyle(c.ink)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(c.muted)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                            .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                    filterGroup("Level") {
                        segmented([("", "HL + SL"), ("HL", "HL"), ("SL", "SL")], value: bank.level) { bank.level = $0 }
                    }
                    filterGroup("Paper") {
                        HStack(spacing: 8) {
                            ForEach([("", "All", "every"), ("Paper 1", "1", "MCQ"), ("Paper 2", "2", "written"), ("Paper 3", "3", "options")], id: \.0) { item in
                                tile(on: bank.paper == item.0, big: item.1, small: item.2) { bank.paper = item.0 }
                            }
                        }
                    }
                    filterGroup("Difficulty") {
                        HStack(spacing: 8) {
                            ForEach([("", "Any", 0), ("easy", "Easy", 1), ("medium", "Medium", 2), ("hard", "Hard", 3)], id: \.0) { item in
                                tile(on: bank.difficulty == item.0, big: item.1, small: item.2 == 0 ? "all" : String(repeating: "●", count: item.2)) { bank.difficulty = item.0 }
                            }
                        }
                    }
                    filterGroup("Exam years") {
                        rangeRow(
                            label: yearLabel,
                            options: bank.facetYears.isEmpty ? Array(1999...Calendar.current.component(.year, from: Date())) : bank.facetYears,
                            low: bank.yearMin, high: bank.yearMax,
                            setLow: { bank.yearMin = $0 }, setHigh: { bank.yearMax = $0 }
                        )
                    }
                    filterGroup("Marks per question") {
                        rangeRow(
                            label: marksLabel,
                            options: Array(0...25),
                            low: bank.marksMin, high: bank.marksMax,
                            setLow: { bank.marksMin = $0 }, setHigh: { bank.marksMax = $0 }
                        )
                    }
                    filterGroup("Study status") {
                        VStack(spacing: 0) {
                            ForEach(Array(statuses.enumerated()), id: \.element.0) { i, item in
                                checkRow(item.1, on: bank.status == item.0, icon: ["line.3.horizontal", "circle", "xmark", "checkmark", "star.fill"][i]) {
                                    bank.status = item.0
                                    reload()
                                }
                                if i < statuses.count - 1 { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 44) }
                            }
                        }
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                    }
                    filterGroup("Sort") {
                        VStack(spacing: 0) {
                            ForEach(Array(sorts.enumerated()), id: \.element.0) { i, item in
                                checkRow(item.1, on: bank.sort == item.0, icon: nil) {
                                    bank.sort = item.0
                                    reload()
                                }
                                if i < sorts.count - 1 { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 14) }
                            }
                        }
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                    }
                }
                .padding(20)
            }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle(bank.loaded ? "Filters · \(bank.total) questions" : "Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset all") {
                        bank.clearFilters()
                        reload()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showFilters = false }.fontWeight(.semibold)
                }
            }
        }
    }

    private var yearLabel: String {
        switch (bank.yearMin, bank.yearMax) {
        case (nil, nil): return "All years"
        case let (lo?, nil): return "\(lo) onwards"
        case let (nil, hi?): return "Up to \(hi)"
        case let (lo?, hi?): return lo == hi ? "\(lo)" : "\(lo)–\(hi)"
        }
    }

    private var marksLabel: String {
        switch (bank.marksMin, bank.marksMax) {
        case (nil, nil): return "Any"
        case let (lo?, nil): return "\(lo) or more"
        case let (nil, hi?): return "Up to \(hi)"
        case let (lo?, hi?): return lo == hi ? "\(lo)" : "\(lo)–\(hi)"
        }
    }

    /// From / to menus: simpler to hit than a two-handled slider, with the same result.
    private func rangeRow(label: String, options: [Int], low: Int?, high: Int?, setLow: @escaping (Int?) -> Void, setHigh: @escaping (Int?) -> Void) -> some View {
        HStack(spacing: 8) {
            rangeMenu("From", value: low, options: options.filter { high == nil || $0 <= high! }) { setLow($0); reload() }
            Text("to").font(PPFont.body(14)).foregroundStyle(c.muted)
            rangeMenu("To", value: high, options: options.filter { low == nil || $0 >= low! }) { setHigh($0); reload() }
            Spacer(minLength: 4)
            Text(label).font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(1)
            if low != nil || high != nil {
                Button("Clear") { setLow(nil); setHigh(nil); reload() }
                    .font(PPFont.body(13, .medium))
                    .frame(minHeight: 40)
            }
        }
    }

    private func rangeMenu(_ title: String, value: Int?, options: [Int], pick: @escaping (Int?) -> Void) -> some View {
        Menu {
            Button("Any") { pick(nil) }
            ForEach(options, id: \.self) { v in
                Button("\(v)") { pick(v) }
            }
        } label: {
            HStack(spacing: 5) {
                Text(value.map { "\($0)" } ?? title).font(PPFont.body(15, .medium)).foregroundStyle(c.ink)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(c.muted)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(c.paper, in: Capsule())
            .overlay(Capsule().strokeBorder(c.line2, lineWidth: 1))
        }
        .accessibilityLabel("\(title): \(value.map { "\($0)" } ?? "any")")
    }

    private func segmented(_ items: [(String, String)], value: String, pick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { item in
                let on = value == item.0
                Button {
                    pick(item.0)
                    reload()
                } label: {
                    Text(item.1)
                        .font(PPFont.body(14.5, on ? .semibold : .medium))
                        .foregroundStyle(on ? c.onPrimary : c.ink)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(on ? c.primary : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(c.paper, in: Capsule())
        .overlay(Capsule().strokeBorder(c.line, lineWidth: 1))
    }

    private func tile(on: Bool, big: String, small: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            reload()
        } label: {
            VStack(spacing: 2) {
                Text(big).font(PPFont.display(17, .bold))
                Text(small).font(PPFont.body(11)).opacity(0.75).lineLimit(1)
            }
            .foregroundStyle(on ? c.onPrimary : c.ink)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(on ? c.primary : c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Color.clear : c.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(big) \(small)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func checkRow(_ title: String, on: Bool, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon = icon {
                    Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(c.muted).frame(width: 20)
                }
                Text(title).font(PPFont.body(15.5)).foregroundStyle(c.ink)
                Spacer()
                if on {
                    Image(systemName: "checkmark").font(.subheadline.weight(.bold)).foregroundStyle(c.accent)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func filterGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MonoLabel(title)
            content()
        }
    }

    private func filterChip(_ title: String, on: Bool, subject: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            action()
            reload()
        } label: {
            HStack(spacing: 7) {
                if let subject = subject {
                    SubjectThumb(subject: subject, size: 26, radius: 13)
                }
                Text(title).font(PPFont.body(14.5, on ? .semibold : .medium)).lineLimit(1)
            }
            .foregroundStyle(on ? c.onPrimary : c.ink)
            .padding(.leading, subject == nil ? 14 : 5)
            .padding(.trailing, 14)
            .frame(minHeight: 40)
            .background(on ? c.primary : c.paper, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? Color.clear : c.line2, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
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
                .font(.subheadline.weight(.semibold))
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

    /// "Start" for the list on screen, and the pack once it has questions in it.
    private var startBar: some View {
        HStack(spacing: 10) {
            if !app.packItems.isEmpty {
                Button {
                    app.practiceTab = 2
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "tray.full").font(.subheadline.weight(.medium))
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
            }
            PPButton("Start", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 50) {
                open(PagerRoute(title: "Questions", questions: bank.questions, start: 0, timed: false))
            }
        }
        .padding(.horizontal, layout.gutter)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: layout.wide ? 440 : .infinity)
        .frame(maxWidth: .infinity)
    }

    /// 15, 30 or 60 minutes of questions from the current list, about 90 s per mark.
    /// Timed set from Practice home: from the loaded questions, or every question.
    private func timedFromHome(_ minutes: Int) {
        if !bank.questions.isEmpty {
            timed(minutes, from: bank.questions)
            return
        }
        Task {
            bank.browseAll = true
            await bank.reload()
            timed(minutes, from: bank.questions)
        }
    }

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

    /// The filters that are on, each with an × to take it off (the website's chip strip).
    private var topicRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(bank.topics, id: \.self) { t in
                    Chip(t, selected: true, icon: "xmark") {
                        bank.topics.removeAll { $0 == t }
                        bank.noteKey = ""
                        reload()
                    }
                }
                if !bank.level.isEmpty { offChip(bank.level) { bank.level = "" } }
                if !bank.paper.isEmpty { offChip(bank.paper) { bank.paper = "" } }
                if !bank.difficulty.isEmpty { offChip(bank.difficulty.capitalized) { bank.difficulty = "" } }
                if bank.yearMin != nil || bank.yearMax != nil { offChip(yearLabel) { bank.yearMin = nil; bank.yearMax = nil } }
                if bank.marksMin != nil || bank.marksMax != nil { offChip("\(marksLabel) marks") { bank.marksMin = nil; bank.marksMax = nil } }
                if !bank.status.isEmpty {
                    offChip(statuses.first(where: { $0.0 == bank.status })?.1 ?? bank.status) { bank.status = "" }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func offChip(_ title: String, clear: @escaping () -> Void) -> some View {
        Chip(title, selected: true, icon: "xmark") {
            clear()
            reload()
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
            if !bank.allIB && !mine.isEmpty && !mine.contains(where: { Syllabus.sameSubject($0, s.name) }) { continue }
            seen.insert(key)
            out.append(s)
        }
        return out.isEmpty ? bank.directory : out
    }

    // MARK: Practice home (the website's Questions page)

    private var practiceHome: some View {
        let list = directorySubjects
        let count = bank.poolCount > 0 ? bank.poolCount : list.reduce(0) { $0 + $1.count }
        let tried = list.reduce(0) { $0 + $1.triedCount }
        let facts = ["\(count.formatted()) questions", bank.totalMarks > 0 ? "\(bank.totalMarks.formatted()) marks" : "",
                     tried > 0 ? "\(tried) tried" : "No attempts yet"].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                LargeTitle("Questions") {
                    Button { app.openSettings() } label: { V5Avatar() }.buttonStyle(PressStyle()).accessibilityLabel("Settings")
                }
                Text(facts).font(PPFont.body(13.5)).foregroundStyle(c.muted)
                Button("Browse all questions →") {
                    bank.clearFilters()
                    bank.browseAll = true
                    reload()
                }
                .buttonStyle(LinkStyle())
                .padding(.top, 4)
            }
            if app.hasSubjects {
                Segmented(options: [(false, "My subjects"), (true, "All IB")], value: $bank.allIB)
                    .frame(width: 200)
                    .onChange(of: bank.allIB) { _ in reload() }
            }
            searchField
            homeTools
            startSet(unseen: max(0, count - tried))
            MapLegend().padding(.top, 8)
            if list.isEmpty {
                if bank.loading { LoadingView().frame(height: 160) }
            } else {
                LazyVGrid(columns: ppGridColumns(layout, minimum: 380), alignment: .leading, spacing: 16) {
                    ForEach(list) { s in
                        SubjectDirectoryCard(
                            subject: s,
                            level: myLevels[Syllabus.canonicalSubjectKey(s.name)] ?? "",
                            onUnit: { topics in show(subject: s.name, topics: topics) },
                            onOpen: { PPMotion.with(PPMotion.short, reduced: reduceMotion) { subjectPage = s } },
                            onStart: { startUnseen(subject: s.name) },
                            onBrowse: { show(subject: s.name, topics: []) }
                        )
                        .id("subject-\(s.name)")
                    }
                }
            }
            recentlyMissed.id("missed")
        }
    }

    private func show(subject: String, topics: [String]) {
        bank.clearFilters()
        bank.subject = subject
        bank.topics = topics
        reload()
    }

    /// Filters, Pack and the order, in one row.
    private var homeTools: some View {
        // One row where it fits; with large text the order goes under the buttons.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                filterAndPack
                orderMenu
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { filterAndPack }
                orderMenu
            }
        }
    }

    @ViewBuilder
    private var filterAndPack: some View {
        PPButton("Filters", icon: "line.3.horizontal.decrease") { showFilters = true }
        PPButton(app.packItems.isEmpty ? "Pack" : "Pack · \(app.packItems.count)", kind: .primary, icon: "square.on.square") { app.practiceTab = 2 }
    }

    private var orderMenu: some View {
            Menu {
                ForEach(sorts, id: \.0) { item in
                    Button(item.1) {
                        bank.clearFilters()
                        bank.browseAll = true
                        bank.sort = item.0
                        reload()
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text((sorts.first(where: { $0.0 == bank.sort })?.1 ?? "Newest").replacingOccurrences(of: " paper", with: "")).font(PPFont.body(14, .medium)).lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(c.ink)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(c.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(c.line2, lineWidth: 1))
            }
            .accessibilityLabel("Order")
    }

    // MARK: Start a set

    private func startSet(unseen: Int) -> some View {
        let kinds = [("unseen", "Unseen"), ("mistakes", "Mistakes"), ("timed", "Timed")]
        let hint: String = {
            if setKind == "timed" { return "Questions that fit \(setMinutes) minutes" }
            if setKind == "mistakes" { return mistakeCount > 0 ? "Up to 10 you missed or got partly, \(mistakeCount) in all" : "Nothing to redo. Questions you miss come back here" }
            return unseen > 0 ? "Up to 10 you haven't tried, \(unseen.formatted()) left" : "Up to 10 you haven't tried"
        }()
        return VStack(alignment: .leading, spacing: 12) {
            Text("Start a set").font(PPFont.body(16, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
            HStack(spacing: 3) {
                ForEach(kinds, id: \.0) { k in
                    let on = setKind == k.0
                    Button {
                        PPMotion.with(PPMotion.short, reduced: reduceMotion) { setKind = k.0 }
                    } label: {
                        HStack(spacing: 6) {
                            WebPicture("set_\(k.0)_\(c.dark ? "d" : "l")").frame(width: 24, height: 22)
                            Text(k.1).font(PPFont.body(14, on ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(on ? c.ink : c.muted)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background { if on { RoundedRectangle(cornerRadius: 9, style: .continuous).fill(c.paper) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .background(c.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if setKind == "timed" {
                Segmented(options: [(15, "15"), (25, "25"), (45, "45"), (60, "60 min")], value: $setMinutes)
            }
            HStack(spacing: 12) {
                Text(hint).font(PPFont.body(14)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                PPButton("Start", kind: .primary, busy: startingSet) {
                    if setKind == "timed" {
                        timedFromHome(setMinutes)
                    } else if setKind == "mistakes" {
                        startSet(status: "mistakes", subject: "", title: "Redo mistakes")
                    } else {
                        startUnseen(subject: "")
                    }
                }
                .disabled(setKind == "mistakes" && mistakeCount == 0)
                .opacity(setKind == "mistakes" && mistakeCount == 0 ? 0.5 : 1)
            }
        }
        .padding(16)
        .v5Card(c)
    }

    private func startUnseen(subject: String) {
        startSet(status: "unseen", subject: subject, title: subject.isEmpty ? "Unseen set" : Syllabus.shortSubject(subject))
    }

    /// Up to ten questions, straight into the viewer.
    private func startSet(status: String, subject: String, title: String) {
        if startingSet { return }
        startingSet = true
        Task {
            defer { startingSet = false }
            var q = ["status": status, "page_size": "10", "sort": status == "mistakes" ? "weakest" : "year_desc"]
            if !subject.isEmpty { q["subject"] = subject } else if !bank.allIB { q["my_subjects_only"] = "true" }
            do {
                let d = try await app.api.get("/api/bank", query: q)
                let set = Array(d["questions"].list.map { Question($0) }.prefix(10))
                if !set.isEmpty {
                    open(PagerRoute(title: title, questions: set, start: 0, timed: false))
                } else if !subject.isEmpty {
                    show(subject: subject, topics: [])
                } else {
                    app.show(status == "unseen" ? "You've tried every question here" : "Nothing to redo")
                }
            } catch {
                app.show(error.localizedDescription)
            }
        }
    }

    private var recentlyMissed: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recently missed").font(PPFont.display(22, .medium)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
            if recent.isEmpty {
                Text("Nothing to redo. Questions you mark Partly or Missed show up here.")
                    .font(PPFont.body(14)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            ForEach(Array(recent.enumerated()), id: \.element.id) { index, q in
                Button {
                    open(PagerRoute(title: "Recently missed", questions: recent, start: index, timed: false))
                } label: {
                    HStack(spacing: 12) {
                        SubjectThumb(subject: q.subject, size: 38, radius: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text([Syllabus.code(q.topic), Syllabus.title(q.topic)].filter { !$0.isEmpty }.joined(separator: " "))
                                .font(PPFont.body(15, .medium)).foregroundStyle(c.ink).lineLimit(1)
                            Text([Syllabus.shortSubject(q.subject), q.paper, q.marks > 0 ? "\(q.marks) marks" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.right").font(.subheadline).foregroundStyle(c.ink2)
                    }
                    .frame(minHeight: 58)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .overlay(alignment: .bottom) { if index < recent.count - 1 { Rectangle().fill(c.line).frame(height: 1) } }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
        .padding(.top, 6)
    }

    /// Back to Practice (or the subject), with what this list is.
    private var resultsHeader: some View {
        let s = directorySubjects.first { Syllabus.sameSubject($0.name, bank.subject) } ?? bank.directory.first { Syllabus.sameSubject($0.name, bank.subject) }
        let backToSubject = !bank.subject.isEmpty && !bank.topics.isEmpty && s != nil
        let title: String = {
            if let t = bank.topics.first, bank.topics.count == 1 {
                let code = Syllabus.code(t), name = Syllabus.title(t)
                return code.isEmpty ? t : "\(code) \(name)"
            }
            if bank.topics.count > 1 { return "\(bank.topics.count) topics" }
            if !bank.subject.isEmpty { return Syllabus.shortSubject(bank.subject) }
            if bank.status == "mistakes" { return "Redo mistakes" }
            if bank.status == "unseen" { return "Unseen set" }
            if bank.paper == "Paper 1" { return "Paper 1" }
            return bank.browseAll ? "All IB questions" : "Questions"
        }()
        return V5BackBar(backToSubject ? Syllabus.shortSubject(bank.subject) : "Questions", title: title,
                         subtitle: bank.loaded ? "\(bank.total) question\(bank.total == 1 ? "" : "s")" : "") {
            let target = backToSubject ? s : nil
            bank.clearFilters()
            bank.search = ""
            subjectPage = target
            reload()
        } trailing: {
            V5IconButton(icon: "tray.full", label: "Your pack", badge: app.packItems.count) { app.practiceTab = 2 }
        }
    }

    /// Your pack, floating above the tab bar until you open it.
    private var packPill: some View {
        let marks = app.packItems.reduce(0) { $0 + max(0, $1.marks) }
        return Button {
            app.practiceTab = 2
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "tray.full").font(.body.weight(.semibold))
                (Text("Pack · \(app.packItems.count) question\(app.packItems.count == 1 ? "" : "s")").font(PPFont.body(15, .semibold))
                 + Text(marks > 0 ? " · \(marks) marks" : "").font(PPFont.body(15)).foregroundColor(c.muted))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("Open")
                    .font(PPFont.body(14, .semibold))
                    .foregroundStyle(c.onPrimary)
                    .padding(.horizontal, 16)
                    .frame(height: 38)
                    .background(c.primary, in: Capsule())
            }
            .foregroundStyle(c.ink)
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .frame(height: 54)
            .ppGlass(in: Capsule(), interactive: true, fallback: c.paper, border: c.line)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .padding(.horizontal, layout.gutter)
        .padding(.bottom, 8)
        .frame(maxWidth: layout.wide ? 520 : .infinity)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Your pack, \(app.packItems.count) questions. Open")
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

    /// When a note's topic has no questions of its own, say which related ones are shown.
    private var matchedNote: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
                .font(.caption.weight(.semibold))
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
        let scope = bank.subject.isEmpty ? (bank.browseAll ? "All IB" : "My subjects") : Syllabus.shortSubject(bank.subject)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(bank.loaded ? "\(bank.total) question\(bank.total == 1 ? "" : "s")" : "Loading")
                    .font(PPFont.display(20, .bold))
                    .foregroundStyle(c.ink)
                Text(scope).font(PPFont.body(14)).foregroundStyle(c.muted)
                Spacer()
                Text(sortName).font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(1)
            }
            BankViewSwitch(mode: $viewMode)
        }
        .padding(.top, 4)
    }

    private var sortName: String { sorts.first(where: { $0.0 == bank.sort })?.1 ?? "" }

    @ViewBuilder
    private var content: some View {
        if bank.questions.isEmpty {
            if bank.loading || !bank.loaded && bank.error == nil {
                LoadingView()
            } else if let error = bank.error {
                MessageView(title: "Couldn't load questions", message: error, actionLabel: "Try again") { reload() }
            } else {
                MessageView(title: "No questions match", message: "Try fewer filters or another subject.", actionLabel: "Clear filters") {
                    bank.clearFilters()
                    bank.search = ""
                    reload()
                }
            }
        } else if viewMode == BankViewMode.one.rawValue {
            oneAtATime
        } else if viewMode == BankViewMode.scroll.rawValue {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(bank.questions.enumerated()), id: \.element.id) { index, q in
                    QuestionFeedCard(question: q, number: index + 1) {
                        open(PagerRoute(title: "Questions", questions: bank.questions, start: index, timed: false))
                    }
                    .onAppear {
                        if index >= bank.questions.count - 2 { Task { await bank.loadMore() } }
                    }
                }
            }
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
            moreFooter
        } else {
            LazyVGrid(columns: ppGridColumns(layout, minimum: 420, spacing: 10), alignment: .leading, spacing: 10) {
            ForEach(Array(bank.questions.enumerated()), id: \.element.id) { index, q in
                Button {
                    open(PagerRoute(title: "Questions", questions: bank.questions, start: index, timed: false))
                } label: {
                    QuestionRow(question: q, showsTopic: bank.topics.isEmpty)
                }
                .buttonStyle(PressStyle())
                .overlay(alignment: .trailing) { packButton(q) }
                .staggerIn(index, key: bank.contentKey)
                .onAppear {
                    if index >= bank.questions.count - 3 { Task { await bank.loadMore() } }
                }
            }
            }
            moreFooter
        }
    }

    @ViewBuilder
    private var moreFooter: some View {
        if bank.loading {
            ProgressView().tint(c.accent).frame(maxWidth: .infinity, minHeight: 56)
        } else if let error = bank.error {
            MessageView(title: "Couldn't load more", message: error, actionLabel: "Try again") {
                Task { await bank.loadMore() }
            }
        }
    }

    /// One question at a time, in place, with Previous and Next (the website's default view).
    private var oneAtATime: some View {
        let n = bank.questions.count
        let i = min(max(0, focus), n - 1)
        let q = bank.questions[i]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Question \(i + 1) of \(bank.total)").font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                Spacer()
                Button {
                    open(PagerRoute(title: "Questions", questions: bank.questions, start: i, timed: false))
                } label: {
                    Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(PPFont.body(13, .medium))
                        .foregroundStyle(c.ink)
                        .frame(minHeight: 40)
                }
                .buttonStyle(.plain)
            }
            // Progress through the loaded page, coloured by how each went.
            HStack(spacing: 3) {
                ForEach(0..<n, id: \.self) { k in
                    let st = bank.questions[k].status
                    RoundedRectangle(cornerRadius: 2)
                        .fill(k == i ? c.ink : (st == "correct" ? c.ok : (st == "partial" ? c.warn : (st == "wrong" ? c.bad : c.line2))))
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)
            QuestionFeedCard(question: q, number: i + 1) {
                open(PagerRoute(title: "Questions", questions: bank.questions, start: i, timed: false))
            }
            .id(q.id)
            .transition(.opacity)
            HStack(spacing: 10) {
                PPButton("Previous", icon: "chevron.left") {
                    PPMotion.with(PPMotion.short, reduced: reduceMotion) { focus = max(0, i - 1) }
                }
                .disabled(i == 0)
                .opacity(i == 0 ? 0.4 : 1)
                Spacer(minLength: 0)
                PPButton(i == n - 1 ? (bank.hasMore ? "Load more" : "Last question") : "Next question", kind: .primary, trailingIcon: "chevron.right") {
                    if i < n - 1 {
                        PPMotion.with(PPMotion.short, reduced: reduceMotion) { focus = i + 1 }
                    } else if bank.hasMore {
                        Task {
                            await bank.loadMore()
                            if bank.questions.count > n { focus = n }
                        }
                    }
                }
                .disabled(i == n - 1 && !bank.hasMore)
                .opacity(i == n - 1 && !bank.hasMore ? 0.4 : 1)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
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
                Image(systemName: icon).font(.caption2.weight(.semibold))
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

/// One question in a list: where it is from, how many marks, and a glimpse of the paper.
struct QuestionRow: View {
    @Environment(\.pp) private var c
    @ObservedObject var question: Question
    /// Leave the topic out when the list is already one topic.
    var showsTopic = true

    private var text: String { Syllabus.plain(question.text) }

    private var source: String {
        var parts: [String] = []
        let line = question.sourceLine
        if !line.isEmpty { parts.append(line) } else { parts.append(Syllabus.shortSubject(question.subject)) }
        return parts.joined(separator: " · ")
    }

    private var topicLine: String {
        let code = Syllabus.code(question.topic)
        let title = Syllabus.title(question.topic)
        if !code.isEmpty && !title.isEmpty && title != code { return "\(code) \(title)" }
        return code.isEmpty ? title : code
    }

    private var tried: Bool {
        question.attempts > 0 || (!question.status.isEmpty && question.status != "unseen")
    }

    var body: some View {
        let diff = question.difficulty.lowercased()
        let dots = diff == "easy" ? 1 : (diff == "medium" ? 2 : (diff == "hard" ? 3 : 0))
        let diffColour = diff == "easy" ? c.ok : (diff == "hard" ? c.bad : c.warn)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(source)
                    .font(PPFont.mono(11, .medium))
                    .tracking(0.4)
                    .foregroundStyle(c.ink2)
                    .lineLimit(1)
                if !text.isEmpty {
                    Text(text)
                        .font(PPFont.serif(15.5))
                        .foregroundStyle(c.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                } else if showsTopic && !topicLine.isEmpty {
                    Text(topicLine)
                        .font(PPFont.body(15, .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(2)
                }
                HStack(spacing: 8) {
                    if question.marks > 0 {
                        Text(question.marks == 1 ? "1 mark" : "\(question.marks) marks")
                            .font(PPFont.body(12, .semibold))
                            .foregroundStyle(c.ink)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(c.surface2, in: Capsule())
                    }
                    if dots > 0 {
                        HStack(spacing: 2) {
                            ForEach(0..<3, id: \.self) { k in
                                Circle().fill(k < dots ? diffColour : c.line2).frame(width: 5, height: 5)
                            }
                        }
                        .accessibilityHidden(true)
                    }
                    if question.bookmarked {
                        Image(systemName: "bookmark.fill").font(.caption2).foregroundStyle(c.accent)
                    }
                    // Neutral "Tried" so earlier right/wrong outcomes stay hidden on revisit.
                    if tried {
                        Text("Tried").font(PPFont.body(11.5, .medium)).foregroundStyle(c.muted)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if text.isEmpty, let url = question.questionImages.first {
                ScanThumb(url: url)
            }
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 56))
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background(c.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(tried ? "Attempted" : "New"). \(source). \(text.isEmpty ? topicLine : text). \(question.marks) marks")
    }
}

/// The top of a scanned question, small, so a list of scans can be told apart.
struct ScanThumb: View {
    @Environment(\.pp) private var c
    let url: String
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .top) {
            Color.white
            if let img = image ?? ImageStore.shared.cached(url) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 92, height: 60, alignment: .top)
            } else {
                Image(systemName: "doc.text").font(.body).foregroundStyle(c.muted.opacity(0.45)).padding(.top, 20)
            }
        }
        .frame(width: 92, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .task(id: url) {
            if ImageStore.shared.cached(url) != nil { return }
            image = await ImageStore.shared.load(url)
        }
        .accessibilityHidden(true)
    }
}


/// Syllabus topics for the filter, with a search box; tick one or several.
struct TopicPicker: View {
    @Environment(\.pp) private var c
    @ObservedObject var bank: BankModel
    let onChange: () -> Void
    @State private var query = ""

    private var shown: [(name: String, count: Int)] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? bank.facetTopics : bank.facetTopics.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        List {
            Button {
                bank.topics = []
                bank.noteKey = ""
                onChange()
            } label: {
                row("All syllabus topics", count: nil, on: bank.topics.isEmpty)
            }
            ForEach(shown, id: \.name) { t in
                Button {
                    if let i = bank.topics.firstIndex(of: t.name) {
                        bank.topics.remove(at: i)
                    } else {
                        bank.topics.append(t.name)
                    }
                    bank.noteKey = ""
                    onChange()
                } label: {
                    row(t.name, count: t.count, on: bank.topics.contains(t.name))
                }
            }
            if bank.facetTopics.isEmpty {
                Text("Pick a subject first to see its topics.").font(PPFont.body(14)).foregroundStyle(c.muted)
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "Filter topics")
        .navigationTitle("Syllabus topic")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ name: String, count: Int?, on: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: on ? "checkmark.square.fill" : "square")
                .font(.title3)
                .foregroundStyle(on ? c.accent : c.muted)
            Text(name).font(PPFont.body(15)).foregroundStyle(c.ink).multilineTextAlignment(.leading)
            Spacer()
            if let count = count {
                Text("\(count)").font(PPFont.mono(12)).foregroundStyle(c.muted)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
