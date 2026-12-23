import SwiftUI

/// Languages, as on the website: a course's papers and what each is worth, practice material for each paper, word
/// review and the individual oral. Works, word boxes, reading scores and the oral plan are the account's own and
/// sync with the website; full essays are written there.
struct LanguagesView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @StateObject private var store = LangStore()
    @AppStorage("pp_lang_course") private var chosen = ""
    @State private var library = ""
    @State private var showSubjects = false
    @State private var route: Route?
    @State private var showRoute = false
    @State private var demoOpened = false

    enum Route {
        case text(J)
        case question(J)
        case reading(J)
        case prompt(J)
        case type(J)
        case words(String?)
        case oral
    }

    private var courses: [LangCourse] { LangCourse.list(app.user) }
    private var course: LangCourse? { courses.first(where: { $0.id == chosen }) ?? courses.first }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                LargeTitle("Languages") {
                    Button { app.openSettings() } label: { V5Avatar() }.buttonStyle(PressStyle()).accessibilityLabel("Settings")
                }
                ShelfSwitch()
                if let course = course {
                    if store.failed {
                        MessageView(title: "Couldn't load your languages", message: "Check your connection and try again. Your saved work is safe on the website.", actionLabel: "Try again") {
                            Task { await store.open(course, user: app.user?.id ?? 0) }
                        }
                    } else if store.loaded {
                        home(course)
                    } else {
                        LoadingView()
                    }
                } else {
                    empty
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, layout.wide ? 20 : 8)
            .padding(.bottom, 28)
            .ppContentWidth(wide: 900)
        }
        .refreshable { await store.flush() }
        .ppPage(c)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showRoute) {
            if let r = route, let course = course { LanguagePage(route: r, course: course, store: store) }
        }
        .sheet(isPresented: $showSubjects) {
            SubjectsEditor().environmentObject(app).environment(\.pp, c).environment(\.ppLayout, layout)
        }
        .task(id: course?.id ?? "") {
            if let course = course { await store.open(course, user: app.user?.id ?? 0) }
            demoJump()
        }
        .onDisappear { Task { await store.flush() } }
        .onReceive(NotificationCenter.default.publisher(for: .ppTabReselected)) { n in
            if (n.object as? Int) == 2 { showRoute = false }
        }
    }

    private func demoJump() {
        guard app.api.demo, !demoOpened, let course = course else { return }
        if Launch.screen == "langread" && LangData.reading(course).isEmpty, let other = courses.first(where: { !LangData.reading($0).isEmpty }) {
            chosen = other.id // the task runs again for that course
            return
        }
        demoOpened = true
        if Launch.screen == "langread", let t = LangData.reading(course).first { go(.reading(t)) }
        if Launch.screen == "langterms" { go(.words(nil)) }
        if Launch.screen == "langoral" { go(.oral) }
    }

    private func go(_ r: Route) {
        route = r
        showRoute = true
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            LanguageBanner(language: "English", group: "n").clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("Pick your Group 1 and Group 2 language courses with your other subjects. The page then shows the right papers, criteria and timings for each.")
                .font(PPFont.body(15)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
            PPButton("Choose your languages", kind: .primary) { showSubjects = true }
        }
        .padding(18)
        .v5Card(c)
    }

    // MARK: Course home

    private func home(_ k: LangCourse) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(courses) { x in
                        SubjectChip(title: x.isA ? "\(x.language) A" : x.name, level: x.level, selected: x.id == k.id) {
                            chosen = x.id
                            library = ""
                        }
                    }
                    V5IconButton(icon: "pencil", label: "Change your language courses", size: 44) { showSubjects = true }
                }
                .padding(.vertical, 2)
            }
            next(k)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: layout.wide ? 3 : 1), spacing: 12) {
                parts(k)
            }
            practice(k).id("practice")
            words(k).id("words")
            if k.isA { works } else { typesCard }
            Text(store.status.isEmpty ? "Practice texts are written for Studylantern." : "\(store.status) · Practice texts are written for Studylantern.")
                .font(PPFont.body(13)).foregroundStyle(c.muted)
        }
    }

    private func outlineCount() -> Int { store.oral["outline"].strings.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count }

    private var oralDays: Int? { Dates.parse(store.oral["date"].string).map { Dates.daysUntil($0) }.flatMap { $0 >= 0 ? $0 : nil } }

    /// What to do next, on the language's banner.
    private func next(_ k: LangCourse) -> some View {
        let plan = LangData.oralPlan(k)
        let n = outlineCount()
        let review = store.review(k).count
        let reading = LangData.reading(k).first(where: { !store.read($0["id"].string).exists })
        let text = LangData.texts(k).first
        let step: (title: String, why: String, mins: Int, route: Route) = {
            if let d = oralDays, d <= 45, n < plan.count {
                return ("Write your oral plan", "Your oral is in \(d) day\(d == 1 ? "" : "s"). Each point already says what goes there; a line or two is enough.", 15, .oral)
            }
            if let r = reading {
                return ("Reading: “\(r["title"].string)”", "Paper 2 is half your \(k.language) grade. One text, \(r["qs"].list.count) questions, answers checked at the end.", r["mins"].int(20), .reading(r))
            }
            if k.isA && review >= 5 {
                return ("Review \(review) literary terms", "Short and often: the terms you use in Paper 1 and the oral.", 5, .words(nil))
            }
            if let t = text {
                return ("Plan a Paper 1 answer: “\(t["title"].string)”", "A thesis and three points is enough for today.", 20, .text(t))
            }
            return ("Start your oral plan", "Each point already says what goes there; a line or two is enough.", 15, .oral)
        }()
        return VStack(alignment: .leading, spacing: 0) {
            LanguageBanner(language: k.language, group: k.isA ? "a" : "b", height: 104)
            VStack(alignment: .leading, spacing: 8) {
                Text(k.kicker).font(PPFont.body(13.5)).foregroundStyle(c.muted)
                Text(k.name).font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink)
                Text("Next · \(step.mins) min").font(PPFont.body(13.5, .semibold)).foregroundStyle(c.accent).padding(.top, 6)
                Text(step.title).font(PPFont.display(21, .semibold)).foregroundStyle(c.ink).fixedSize(horizontal: false, vertical: true)
                Text(step.why).font(PPFont.body(14.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 18) {
                    PPButton("Start", kind: .primary, trailingIcon: "arrow.right") { go(step.route) }
                    Button(oralDays.map { "Oral in \($0) day\($0 == 1 ? "" : "s")" } ?? "Set your oral date") { go(.oral) }.buttonStyle(LinkStyle(strong: false))
                }
                .padding(.top, 6)
            }
            .padding(EdgeInsets(top: 10, leading: 18, bottom: 18, trailing: 18))
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    @ViewBuilder
    private func parts(_ k: LangCourse) -> some View {
        let plan = LangData.oralPlan(k)
        let n = outlineCount()
        if k.isA {
            part("Paper 1", LangData.weight(k, "p1"), k.course == "lit" ? "Guided literary analysis" : "Guided textual analysis",
                 k.level == "HL" ? "2 texts, 2h 15m" : "1 text, 1h 15m", "\(pieceCount("p1")) practised") { library = "p1" }
            part("Paper 2", LangData.weight(k, "p2"), "Comparative essay", "Compare 2 works · 1h 45m",
                 "\(store.works.count) work\(store.works.count == 1 ? "" : "s") · \(pieceCount("p2")) essays") { library = "p2" }
            part("Oral", LangData.weight(k, "io"), "Individual oral", "10 min + 5 min questions", "Outline \(n) of \(plan.count)", bar: Double(n) / Double(max(1, plan.count))) { go(.oral) }
            if k.level == "HL" {
                part("HL essay", LangData.weight(k, "hl"), "Higher level essay", "1,200–1,500 words", "\(pieceCount("hl")) drafts · written on the website") { openWebsite() }
            }
        } else {
            let reads = LangData.reading(k)
            let done = reads.filter { store.read($0["id"].string).exists }.count
            part("Paper 1", LangData.weight(k, "p1"), "Writing",
                 k.course == "abinitio" ? "1 task · 70–150 words · 1h" : (k.level == "HL" ? "1 task · 450–600 words · 1h 30m" : "1 task · 250–400 words · 1h 15m"),
                 "\(pieceCount("w")) written") { library = "write" }
            part("Paper 2", LangData.weight(k, "p2"), "Listening and reading", "Listening \(k.level == "HL" ? "1h" : "45m") · Reading 1h",
                 reads.isEmpty ? "No reading texts in \(k.language) yet" : "Reading \(done) of \(reads.count)", bar: reads.isEmpty ? nil : Double(done) / Double(reads.count)) { library = "read" }
            part("Oral", LangData.weight(k, "io"), "Individual oral",
                 k.course == "abinitio" ? "Visual stimulus · 7–10 min" : (k.level == "HL" ? "Literary extract · 12–15 min" : "Visual stimulus · 12–15 min"),
                 "Outline \(n) of \(plan.count)", bar: Double(n) / Double(max(1, plan.count))) { go(.oral) }
        }
    }

    private func pieceCount(_ kind: String) -> Int { store.pieces.filter { $0["meta"]["kind"].string == kind }.count }

    private func part(_ k: String, _ weight: Int, _ title: String, _ meta: String, _ status: String, bar: Double? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(k).font(PPFont.body(13.5, .semibold)).foregroundStyle(c.accent)
                    Spacer()
                    if weight > 0 { Text("\(weight)%").font(PPFont.mono(12.5, .medium)).foregroundStyle(c.muted) }
                }
                Text(title).font(PPFont.body(16.5, .semibold)).foregroundStyle(c.ink)
                Text(meta).font(PPFont.body(14)).foregroundStyle(c.muted)
                Text(status).font(PPFont.body(14)).foregroundStyle(c.ink2)
                if let b = bar { V5Bar(value: b, tint: c.accent, height: 5).padding(.top, 4) }
            }
            .multilineTextAlignment(.leading)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v5Card(c, radius: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Practice library

    private func practice(_ k: LangCourse) -> some View {
        var tabs: [(String, String)] = []
        if k.isA {
            tabs = [("p1", "Paper 1 texts · \(LangData.texts(k).count)"), ("p2", "Paper 2 questions · \(LangData.questions(k).count)")]
        } else {
            if !LangData.reading(k).isEmpty { tabs.append(("read", "Reading · \(LangData.reading(k).count)")) }
            tabs.append(("write", "Writing tasks · \(LangData.prompts(k).count)"))
        }
        if !store.pieces.isEmpty { tabs.append(("mine", "Your writing · \(store.pieces.count)")) }
        let cur = tabs.contains(where: { $0.0 == library }) ? library : tabs[0].0
        return VStack(alignment: .leading, spacing: 6) {
            Text("Practice").font(PPFont.display(20, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { ForEach(tabs, id: \.0) { t in Chip(t.1, selected: t.0 == cur) { library = t.0 } } }.padding(.vertical, 4)
            }
            switch cur {
            case "p1":
                rows(LangData.texts(k), none: "No Paper 1 texts in \(k.language) yet. The ones your teacher gives you work the same way.") { t in
                    (t["title"].string, "\(t["body"].string.split(whereSeparator: { $0.isWhitespace }).count) words", "", .text(t))
                }
            case "p2":
                rows(LangData.questions(k), none: "No Paper 2 questions in \(k.language) yet.") { q in (q.list[1].string, q.list[2].string, "", .question(q)) }
            case "read":
                rows(LangData.reading(k), none: "") { t in
                    let r = store.read(t["id"].string)
                    return (t["title"].string, "\(t["type"].string) · \(t["qs"].list.count) questions · \(t["mins"].int) min", r.exists ? "\(r["score"].int)/\(r["max"].int)" : "New", .reading(t))
                }
            case "write":
                rows(LangData.prompts(k), none: "No writing tasks in \(k.language) yet. The text types below show what each one needs.") { p in
                    ("\(LangData.type(p["type"].string)["name"].string) · \(LangData.theme(p["theme"].string))", p["text"].string, "", .prompt(p))
                }
            default:
                ForEach(Array(store.pieces.enumerated()), id: \.offset) { _, p in
                    let m = p["meta"]
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m["title"].string("Untitled")).font(PPFont.body(15, .medium)).foregroundStyle(c.ink).lineLimit(2)
                            Text([m["words"].int > 0 ? "\(m["words"].int) words" : "", m["score"].string].filter { !$0.isEmpty }.joined(separator: " · ")).font(PPFont.body(13)).foregroundStyle(c.muted)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 11)
                    .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
                }
                PPButton("Open on the website", trailingIcon: "arrow.up.right", action: openWebsite).padding(.top, 6)
            }
        }
        .padding(18)
        .v5Card(c)
    }

    @ViewBuilder
    private func rows(_ list: [J], none: String, _ make: @escaping (J) -> (String, String, String, Route)) -> some View {
        if list.isEmpty {
            Text(none).font(PPFont.body(14.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8)
        }
        ForEach(Array(list.enumerated()), id: \.offset) { _, item in
            let r = make(item)
            Button { go(r.3) } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.0).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink).multilineTextAlignment(.leading)
                        Text(r.1).font(PPFont.body(13.5)).foregroundStyle(c.muted).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 4)
                    if !r.2.isEmpty { Text(r.2).font(PPFont.body(13, .semibold)).foregroundStyle(r.2 == "New" ? c.accent : c.ok) }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(c.muted)
                }
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
            .accessibilityElement(children: .combine)
        }
    }

    private func openWebsite() {
        if let url = URL(string: API.server) { openURL(url) }
    }

    // MARK: Words, works, text types

    private func cardHead(_ title: String, _ action: String, run: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(PPFont.display(20, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            if !action.isEmpty { Button(action, action: run).buttonStyle(LinkStyle(strong: false)) }
        }
    }

    private func words(_ k: LangCourse) -> some View {
        let all = store.words(k)
        let now = LangStore.now()
        let review = min(20, all.filter { $0.box > 0 && $0.due <= now }.count) + min(10, all.filter { $0.box == 0 }.count)
        return VStack(alignment: .leading, spacing: 8) {
            cardHead(k.isA ? "Literary terms" : "Words by theme", all.isEmpty && k.isA ? "" : "See all") { go(.words(nil)) }
            if k.isA {
                Text(all.isEmpty ? "No list of terms in \(k.language) yet." : "\(all.count) terms with what each means: \(all.prefix(4).map { $0.word.components(separatedBy: " (")[0].lowercased() }.joined(separator: ", "))…")
                    .font(PPFont.body(14.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(LangData.themes, id: \.key) { th in
                    let list = all.filter { $0.theme == th.key }
                    let due = list.filter { $0.box > 0 && $0.due <= now }.count
                    Button { go(.words(th.key)) } label: {
                        HStack {
                            Text(th.name).font(PPFont.body(15, .medium)).foregroundStyle(c.ink)
                            Spacer()
                            Text("\(list.count) phrase\(list.count == 1 ? "" : "s")\(due > 0 ? " · \(due) due" : "")").font(PPFont.body(13.5)).foregroundStyle(c.muted)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
                }
            }
            if review > 0 { PPButton("Review \(review)", kind: .primary) { go(.words(nil)) } }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }

    private var works: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHead("Your works", "") {}
            if store.works.isEmpty {
                Text("The works you study, with their global issues and quotes, show up here once you add them on the website. Paper 2 and the oral use them.")
                    .font(PPFont.body(14.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                PPButton("Open the website", trailingIcon: "arrow.up.right", action: openWebsite)
            }
            ForEach(Array(store.works.enumerated()), id: \.offset) { _, w in
                let quotes = w["quotes"].dict.values.map { J($0) }.filter { !$0["x"].bool }
                VStack(alignment: .leading, spacing: 4) {
                    Text(w["title"].string).font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink)
                    Text([w["author"].string, w["form"].string, "\(quotes.count) quote\(quotes.count == 1 ? "" : "s")"].filter { !$0.isEmpty }.joined(separator: " · ")).font(PPFont.body(13.5)).foregroundStyle(c.muted)
                    if let issue = w["issues"].strings.first { Text("Global issue: \(issue)").font(PPFont.body(13.5)).foregroundStyle(c.ink2) }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }

    private var typesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHead("Text types", "") {}
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(Array(LangData.types.enumerated()), id: \.offset) { _, t in Chip(t["name"].string) { go(.type(t)) } }
            }
            Text("Each has a checklist of what the examiner looks for.").font(PPFont.body(13.5)).foregroundStyle(c.muted)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }
}

/// One page inside a course: a text, a question, a reading paper, a writing task, the word list or the oral.
struct LanguagePage: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let route: LanguagesView.Route
    let course: LangCourse
    @ObservedObject var store: LangStore

    @State private var answers: [Int: String] = [:]
    @State private var reasons: [Int: String] = [:]
    @State private var checked = false
    @State private var session: [LangData.Word] = []
    @State private var at = 0
    @State private var known = 0
    @State private var turned = false
    @State private var newWord = ""
    @State private var newMeaning = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(.horizontal, layout.gutter)
                .padding(.top, 4)
                .padding(.bottom, 32)
                .ppContentWidth(wide: 760)
        }
        .scrollDismissesKeyboard(.interactively)
        .ppPage(c)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onDisappear { Task { await store.flush() } }
    }

    @ViewBuilder
    private var content: some View {
        switch route {
        case .text(let t):
            title(t["title"].string, "Paper 1 · \(t["kind"].string == "literary" ? "Literary" : "Non-literary")")
            passage(t["body"].string.components(separatedBy: "\n\n"), numbered: false)
            card("Guiding question", t["question"].string)
            checklist("What to have ready", ["A thesis: one sentence that answers the question", "Three points, each with a technique and its effect", "A short quote for each point", "A closing line on what the text does as a whole"])
        case .question(let q):
            title(q.list[1].string, "Paper 2 · compare two works")
            card("Question", q.list[2].string)
            checklist("Plan it", ["Two works chosen that both answer the question", "A thesis that says how they differ, not only that they do", "Three comparisons, each with evidence from both works"])
            if !store.works.isEmpty { checklist("Your works", store.works.map { [$0["title"].string, $0["author"].string].filter { !$0.isEmpty }.joined(separator: ", ") }) }
        case .prompt(let p):
            let ty = LangData.type(p["type"].string)
            title("\(ty["name"].string) · \(LangData.theme(p["theme"].string))", "Paper 1 · writing")
            card("Task", p["text"].string)
            checklist("A good \(ty["name"].string.lowercased()) has", ty["list"].strings)
        case .type(let t):
            title(t["name"].string, "Text type")
            checklist("What the examiner looks for", t["list"].strings)
        case .reading(let t): reading(t)
        case .words(let theme): words(theme)
        case .oral: oral
        }
    }

    private func title(_ text: String, _ kicker: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(kicker).font(PPFont.body(13.5, .semibold)).foregroundStyle(c.accent)
            Text(text).font(PPFont.display(26, .semibold)).foregroundStyle(c.ink).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        }
    }

    private func card(_ head: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(head).font(PPFont.body(13.5, .semibold)).foregroundStyle(c.muted)
            Text(text).font(PPFont.body(16)).foregroundStyle(c.ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }

    private func checklist(_ head: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(head).font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(c.accent).frame(width: 6, height: 6).offset(y: -3)
                    Text(item).font(PPFont.body(15)).foregroundStyle(c.ink2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }

    private func passage(_ paras: [String], numbered: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(paras.enumerated()), id: \.offset) { i, p in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if numbered { Text("\(i + 1)").font(PPFont.mono(12, .medium)).foregroundStyle(c.muted) }
                    Text(p).font(PPFont.serif(17)).foregroundStyle(c.ink).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }

    // MARK: Reading, marked like the paper

    private static func norm(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "[’‘]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "[“”\"]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[^\\p{L}\\p{N}%' ]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private func right(_ i: Int, _ q: J) -> Bool {
        let v = answers[i] ?? ""
        if v.isEmpty { return false }
        let n = Self.norm(v)
        switch q["t"].string {
        case "mc": return Int(v) == q["a"].int
        case "tf":
            let reason = Self.norm(reasons[i] ?? "")
            return (v == "t") == q["a"].bool && q["j"].strings.allSatisfy { reason.contains(Self.norm($0)) }
        case "word": return q["a"].strings.contains { Self.norm($0) == n }
        default: return !n.isEmpty && q["a"].strings.contains { n.contains(Self.norm($0)) }
        }
    }

    @ViewBuilder
    private func reading(_ t: J) -> some View {
        let qs = t["qs"].list
        title(t["title"].string, "Text · \(t["type"].string) · \(t["mins"].int) min")
        if !t["sub"].string.isEmpty { Text(t["sub"].string).font(PPFont.serif(17)).italic().foregroundStyle(c.muted) }
        passage(t["paras"].strings, numbered: true)
        HStack {
            Text("Questions 1–\(qs.count)").font(PPFont.display(20, .semibold)).foregroundStyle(c.ink)
            Spacer()
            if checked { Text("\(qs.indices.filter { right($0, qs[$0]) }.count) / \(qs.count)").font(PPFont.display(20, .bold)).foregroundStyle(c.ink) }
        }
        ForEach(Array(qs.enumerated()), id: \.offset) { i, q in question(i, q) }
        if checked {
            PPButton("Try again", expand: true) {
                answers = [:]
                reasons = [:]
                checked = false
            }
        } else {
            PPButton("Check answers", kind: .primary, expand: true) {
                PPMotion.with(PPMotion.short, reduced: reduceMotion) { checked = true }
                store.saveRead(t["id"].string, score: qs.indices.filter { right($0, qs[$0]) }.count, of: qs.count)
            }
            Text("Marked like the paper; a true or false needs the right words to count.").font(PPFont.body(13.5)).foregroundStyle(c.muted)
        }
    }

    private func question(_ i: Int, _ q: J) -> some View {
        let kind = q["t"].string
        let ok = checked && right(i, q)
        let text = Binding(get: { answers[i] ?? "" }, set: { answers[i] = $0 })
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(i + 1)").font(PPFont.mono(13, .semibold)).foregroundStyle(checked ? (ok ? c.ok : c.bad) : c.muted)
                Text(kind == "tf" ? "True or false? Justify with words from the text." : q["q"].string)
                    .font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink).fixedSize(horizontal: false, vertical: true)
            }
            switch kind {
            case "mc":
                ForEach(Array(q["o"].strings.enumerated()), id: \.offset) { j, o in option(o, on: answers[i] == "\(j)", right: checked && j == q["a"].int) { answers[i] = "\(j)" } }
            case "tf":
                Text(q["s"].string).font(PPFont.serif(16.5)).foregroundStyle(c.ink).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    option("True", on: answers[i] == "t", right: checked && q["a"].bool) { answers[i] = "t" }
                    option("False", on: answers[i] == "f", right: checked && !q["a"].bool) { answers[i] = "f" }
                }
                TextField("Words from the text", text: Binding(get: { reasons[i] ?? "" }, set: { reasons[i] = $0 })).autocorrectionDisabled().ppField(c)
            default:
                TextField(kind == "word" ? "One word or phrase" : "Your answer", text: text).autocorrectionDisabled().ppField(c)
            }
            if checked {
                let model: String = {
                    if kind == "mc" { return ok ? "" : "Answer: \(q["o"].strings[min(q["a"].int, max(0, q["o"].strings.count - 1))])" }
                    if kind == "tf" { return "\(q["a"].bool ? "True" : "False"): \(q["m"].string)" }
                    if kind == "word" { return ok ? "" : "Answer: \(q["a"].strings.first ?? "")" }
                    return q["m"].string
                }()
                Text("\(ok ? "✓ Right." : "✗") \(model)").font(PPFont.body(14)).foregroundStyle(ok ? c.ok : c.bad).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c, radius: 16)
        .allowsHitTesting(!checked)
    }

    private func option(_ text: String, on: Bool, right: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? c.accent : c.muted)
                Text(text).font(PPFont.body(15)).foregroundStyle(c.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(right ? c.okSoft : c.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(right ? c.ok : (on ? c.accent : c.line2), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Words

    @ViewBuilder
    private func words(_ theme: String?) -> some View {
        let name = theme.map { LangData.theme($0) } ?? (course.isA ? "Literary terms" : "Words by theme")
        title(name, course.name)
        if !session.isEmpty {
            review(theme)
        } else {
            let due = store.review(course, theme: theme).count
            if due > 0 {
                PPButton("Review \(due)", kind: .primary, trailingIcon: "arrow.right") { start(theme) }
            } else {
                Text("All reviewed for now.").font(PPFont.body(15)).foregroundStyle(c.muted)
            }
            if !course.isA, let th = theme { adder(th) }
            let list = store.words(course, theme: theme)
            ForEach(course.isA ? [LangData.Pair(key: "terms", name: "")] : LangData.themes.filter { theme == nil || $0.key == theme }, id: \.key) { th in
                let mine = list.filter { $0.theme == th.key }
                if !mine.isEmpty {
                    if theme == nil && !th.name.isEmpty { V5Caption(text: th.name) }
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(mine) { w in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(w.word).font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink)
                                    Text(w.meaning).font(PPFont.body(14)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 4)
                                HStack(spacing: 2) {
                                    ForEach(0..<6, id: \.self) { k in Circle().fill(k < w.box ? c.ok : c.line).frame(width: 5, height: 5) }
                                }
                                .accessibilityLabel(w.box == 0 ? "Not reviewed yet" : "Box \(w.box) of 6")
                            }
                            .padding(.vertical, 11)
                            .overlay(alignment: .bottom) { Rectangle().fill(c.line).frame(height: 1) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .v5Card(c)
                }
            }
        }
    }

    private func start(_ theme: String?) {
        at = 0
        known = 0
        turned = false
        session = store.review(course, theme: theme)
    }

    private func adder(_ theme: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add your own").font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink)
            TextField("Word or phrase", text: $newWord).autocorrectionDisabled().ppField(c)
            TextField("Meaning", text: $newMeaning).ppField(c)
            PPButton("Add") {
                let w = newWord.trimmingCharacters(in: .whitespaces), m = newMeaning.trimmingCharacters(in: .whitespaces)
                if w.isEmpty || m.isEmpty { return }
                store.addWord(theme: theme, word: w, meaning: m)
                newWord = ""
                newMeaning = ""
            }
        }
        .padding(16)
        .v5Card(c)
    }

    @ViewBuilder
    private func review(_ theme: String?) -> some View {
        if at >= session.count {
            VStack(alignment: .leading, spacing: 12) {
                Text("Done").font(PPFont.display(24, .semibold)).foregroundStyle(c.ink)
                Text("\(known) of \(session.count) known.").font(PPFont.body(16)).foregroundStyle(c.muted)
                PPButton("Back to the list", kind: .primary) { session = [] }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v5Card(c)
        } else {
            let w = session[at]
            Text("\(at + 1) of \(session.count) · \(LangData.theme(w.theme))\(w.box == 0 ? " · new" : "")").font(PPFont.body(14)).foregroundStyle(c.muted)
            FlipCard(flipped: turned) {
                wordFace { Text(w.word).font(PPFont.display(27, .semibold)).foregroundStyle(c.ink) }
            } back: {
                wordFace {
                    Text(w.word).font(PPFont.body(15, .semibold)).foregroundStyle(c.muted)
                    Text(w.meaning).font(PPFont.body(19)).foregroundStyle(c.ink)
                }
            }
            .id(w.id)
            .onTapGesture { PPMotion.with(Flip.turn, reduced: reduceMotion) { turned.toggle() } }
            .accessibilityAddTraits(.isButton)
            if turned {
                HStack(spacing: 10) {
                    PPButton("Again", expand: true, height: 50) { grade(w, false) }
                    PPButton("Knew it", kind: .primary, expand: true, height: 50) { grade(w, true) }
                }
            } else {
                PPButton("Show meaning", kind: .primary, expand: true, height: 50) { PPMotion.with(Flip.turn, reduced: reduceMotion) { turned = true } }
            }
        }
    }

    private func wordFace<Content: View>(@ViewBuilder _ inner: () -> Content) -> some View {
        VStack(spacing: 10) { inner() }
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
            .v5Card(c)
    }

    private func grade(_ w: LangData.Word, _ ok: Bool) {
        store.grade(w, known: ok)
        if ok { known += 1 }
        turned = false
        at += 1
    }

    // MARK: Oral

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    @ViewBuilder
    private var oral: some View {
        let plan = LangData.oralPlan(course)
        let date = Dates.parse(store.oral["date"].string)
        title("Individual oral", course.name)
        VStack(alignment: .leading, spacing: 12) {
            Text(course.isA ? "Global issue" : (course.level == "HL" && course.course == "b" ? "Literary extract: work and passage" : "Visual stimulus: theme and what it shows"))
                .font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink)
            TextField(course.isA ? "How technology changes who gets to belong" : "Theme, and what it shows", text: Binding(get: { store.oral["issue"].string }, set: { store.setOral("issue", $0) }), axis: .vertical)
                .ppField(c)
            HStack {
                Text("Oral date").font(PPFont.body(15)).foregroundStyle(c.ink)
                Spacer()
                if let d = date {
                    DatePicker("", selection: Binding(get: { d }, set: { store.setOral("date", Self.day.string(from: $0)) }), displayedComponents: .date).labelsHidden().tint(c.accent)
                } else {
                    PPButton("Set a date", icon: "calendar", height: 42) {
                        store.setOral("date", Self.day.string(from: Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()))
                    }
                }
            }
        }
        .padding(18)
        .v5Card(c)
        VStack(alignment: .leading, spacing: 14) {
            Text("Your \(plan.count) points").font(PPFont.display(20, .semibold)).foregroundStyle(c.ink)
            Text(course.isA ? "Up to 10 points on one page. Each starts at the time shown, so the talk lasts 10 minutes." : "Notes for the presentation. Keep each to a few words: you will speak, not read.")
                .font(PPFont.body(14)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(plan.enumerated()), id: \.offset) { i, p in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(i + 1)  \(p.title)").font(PPFont.body(14.5, .semibold)).foregroundStyle(c.ink)
                        Spacer()
                        Text(String(format: "%d:%02d", p.start / 60, p.start % 60)).font(PPFont.mono(12)).foregroundStyle(c.muted)
                    }
                    TextField(p.hint, text: Binding(get: { store.point(i) }, set: { store.setPoint(i, $0) }), axis: .vertical).ppField(c)
                }
            }
        }
        .padding(18)
        .v5Card(c)
        checklist("Questions to expect", LangData.oralQuestions(course))
        VStack(alignment: .leading, spacing: 12) {
            Text("What the marks ask for").font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
            ForEach(LangData.oralCriteria(course), id: \.key) { k in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(k.key) · \(k.name) /\(k.marks)").font(PPFont.body(14.5, .semibold)).foregroundStyle(c.ink)
                    Text(k.note).font(PPFont.body(14)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }
}
