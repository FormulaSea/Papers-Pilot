import SwiftUI

/// Today: the plan for the day, the next topic to practise, first steps, and your subjects.
struct TodayView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout

    @State private var home: J?
    @State private var plan: J?
    @State private var topics: [J] = []
    @State private var error: String?
    @State private var loading = false
    @State private var showSubjects = false
    @State private var announcements: [Announcement] = []
    @State private var dismissed: Set<String> = []
    @State private var reading: Announcement?
    @State private var showSearch = false

    private var dismissedKey: String { "pp_ann_dismissed_\(app.user?.id ?? 0)" }

    private var blocks: [J] {
        let raw = plan?["today_schedule"].list ?? []
        let doneBlocks = raw.filter { isDone($0) }
        let todoBlocks = raw.filter { !isDone($0) }
        return doneBlocks + todoBlocks
    }

    private func isDone(_ b: J) -> Bool { b["done"].bool || b["completed"].bool || b["status"].string == "done" }

    private var nextBlock: J? { blocks.first(where: { !isDone($0) }) }

    private var examDays: Int? {
        guard let p = plan, p["enabled"].bool else { return nil }
        var best: Int?
        for e in p["exam_calendar"].list {
            guard let d = Dates.parse(e["exam_date"].string) else { continue }
            let n = Dates.daysUntil(d)
            if n < 0 { continue }
            if best == nil || n < (best ?? 0) { best = n }
        }
        return best
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let h = home {
                    if let item = announcements.first(where: { !dismissed.contains($0.id) }) {
                        AnnouncementCard(item: item, onOpen: { reading = item }) {
                            dismissed.insert(item.id)
                            UserDefaults.standard.set(Array(dismissed), forKey: dismissedKey)
                        }
                    }
                    if layout.wide {
                        // iPad: Continue, the plan and subjects in the main column;
                        // streak and getting started beside it.
                        PPColumns(rightWidth: layout.extraWide ? 340 : 300) {
                            nextUp
                            todayList(h)
                            subjects(h).id("subjects")
                        } right: {
                            streakSection(h)
                            gettingStarted(h).id("started")
                        }
                    } else {
                        nextUp
                        todayList(h)
                        streakSection(h)
                        gettingStarted(h).id("started")
                        subjects(h).id("subjects")
                    }
                } else if let error = error {
                    MessageView(title: "Couldn't load Today", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                } else {
                    LoadingView()
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, layout.wide ? 20 : 8)
            .padding(.bottom, 28)
            .ppContentWidth()
        }
        .refreshable { await load() }
        .ppPage(c)
        .toolbar(.hidden, for: .navigationBar)
        .task { if home == nil { await load() } }
        .onChange(of: app.tab) { tab in
            if tab == 0 { Task { await load() } }
        }
        .sheet(item: $reading) { item in
            AnnouncementSheet(item: item)
                .environment(\.pp, c)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showSearch) {
            NavigationStack {
                SearchScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showSearch = false }.fontWeight(.semibold)
                        }
                    }
            }
            .environmentObject(app)
            .environment(\.pp, c)
            .environment(\.ppLayout, layout)
        }
        .sheet(isPresented: $showSubjects) {
            SubjectsEditor()
                .environmentObject(app)
                .environment(\.pp, c)
        }
    }

    private func load() async {
        if loading { return }
        loading = true
        defer { loading = false }
        let tz = TimeZone.current.secondsFromGMT() / 60
        do {
            let h = try await app.api.get("/api/home", query: ["tz_offset": "\(tz)"])
            home = h
            error = nil
        } catch {
            if home == nil { self.error = error.localizedDescription }
        }
        if let p = try? await app.api.get("/api/study-plan", query: ["tz_offset": "\(tz)"]) { plan = p }
        if let a = try? await app.api.get("/api/analytics", query: ["my_subjects_only": "true"]) {
            topics = a["analytics"].list
        }
        if let a = try? await app.api.get("/api/announcements") {
            dismissed = Set(UserDefaults.standard.stringArray(forKey: dismissedKey) ?? [])
            announcements = a["announcements"].list
                .filter { !$0["active"].exists || $0["active"].bool }
                .map { Announcement($0) }
                .filter { !$0.id.isEmpty && !$0.title.isEmpty }
        }
        if let h = home {
            Reminders.update(
                mistakes: h["totals"]["mistakes"].int,
                cardsDue: h["totals"]["exam_cards_due"].int(h["totals"]["cards_due"].int(h["cards_due"].int)),
                nextTopic: Syllabus.title(nextBlock?["topic"].string ?? "")
            )
        }
    }

    // MARK: Header

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let part = hour < 12 ? "Good morning" : (hour < 18 ? "Good afternoon" : "Good evening")
        let name = app.user?.firstName ?? ""
        return name.isEmpty ? part : "\(part), \(name)"
    }

    private static let headerDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEE d MMMM"
        return f
    }()

    private var header: some View {
        let dateStr = Self.headerDateFormatter.string(from: Date())
        let name = app.user?.firstName ?? ""
        return LargeTitle("Today", subtitle: name.isEmpty ? dateStr : "\(dateStr) · Hi, \(name)") {
            V5IconButton(icon: "magnifyingglass", label: "Search questions and notes") { showSearch = true }
            Button { app.tab = 3 } label: { V5Avatar() }
                .buttonStyle(PressStyle())
                .accessibilityLabel(app.offline ? "You, offline" : "You")
        }
    }

    // MARK: Today's plan: a checklist

    private func todayList(_ h: J) -> some View {
        let mistakes = h["totals"]["mistakes"].int
        let due = h["totals"]["exam_cards_due"].int(h["totals"]["cards_due"].int(h["cards_due"].int))
        let opened = app.noteReads.count
        let planBlocks = blocks
        let doneN = planBlocks.filter { isDone($0) }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Today's plan").font(PPFont.display(20, .bold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                if !planBlocks.isEmpty {
                    Text("\(doneN) of \(planBlocks.count)").font(PPFont.body(14, .medium)).foregroundStyle(c.muted)
                }
                Spacer()
                if let days = examDays {
                    Text("Exams in \(days) days")
                        .font(PPFont.body(12, .bold))
                        .foregroundStyle(c.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(c.accentSoft, in: Capsule())
                }
            }
            .padding(.horizontal, 4)
            V5List {
                ForEach(Array(planBlocks.enumerated()), id: \.offset) { _, b in
                    let code = Syllabus.code(b["topic"].string)
                    let subject = Syllabus.shortSubject(b["subject"].string(b["subject_name"].string))
                    let title = Syllabus.title(b["topic"].string)
                    todoRow(icon: nil, tint: c.accent,
                            title: title.isEmpty ? subject : "\(code.isEmpty ? "" : code + " ")\(title)",
                            sub: [subject, b["allocated_minutes"].int > 0 ? "\(b["allocated_minutes"].int) min" : ""].filter { !$0.isEmpty }.joined(separator: " · "),
                            trail: "", done: isDone(b), last: false) { launchPlanBlock(b) }
                }
                todoRow(icon: "arrow.counterclockwise", tint: c.bad, title: "Redo mistakes",
                        sub: mistakes > 0 ? "Questions you got wrong or partly right" : "Nothing to redo yet",
                        trail: mistakes > 0 ? "\(mistakes)" : "", done: false, last: false) {
                    app.openBank(BankRequest(status: "mistakes"))
                }
                todoRow(icon: "rectangle.on.rectangle.angled", tint: c.tintViolet, title: due > 0 ? "Review cards" : "Learn new cards",
                        sub: due > 0 ? "Due today, in markscheme wording" : "A few new cards a day",
                        trail: due > 0 ? "\(due)" : "", done: false, last: false) {
                    app.tab = 5
                }
                todoRow(icon: "book.closed", tint: c.tintOrange, title: opened > 0 ? "Keep reading" : "Read a note",
                        sub: opened > 0 ? "\(opened) note\(opened == 1 ? "" : "s") opened" : "Start with your weakest topic",
                        trail: "", done: false, last: true) {
                    app.openNotes(subject: nil)
                }
            }
        }
    }

    private func todoRow(icon: String?, tint: Color, title: String, sub: String, trail: String, done: Bool, last: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon = icon {
                    V5LeadIcon(icon: icon, tint: tint, size: 34)
                } else {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(done ? c.ok : c.line2)
                        .frame(width: 34)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(PPFont.body(15, .semibold))
                        .foregroundStyle(done ? c.muted : c.ink)
                        .strikethrough(done, color: c.muted)
                        .lineLimit(2)
                    if !sub.isEmpty {
                        Text(sub).font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if !trail.isEmpty {
                    Text(trail)
                        .font(PPFont.body(13, .bold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 26, minHeight: 24)
                        .background(tint.opacity(0.12), in: Capsule())
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(c.muted.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 60) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "done" : (trail.isEmpty ? "" : trail))
    }

    // MARK: Next up (boarding pass)

    private func launchPlanBlock(_ b: J) {
        let subject = b["subject"].string(b["subject_name"].string)
        let topic = b["topic"].string
        let actionType = b["action_type"].string.lowercased()
        let actionText = b["recommended_action"].string.lowercased()
        if actionType == "notes" || actionType == "read_notes" || actionType == "review_notes" {
            app.openNotes(subject: subject.isEmpty ? nil : subject)
            return
        }
        if actionType == "flashcards" || actionType == "concept_cards" {
            app.tab = 5
            return
        }
        var status = ""
        var paper = ""
        if actionType.contains("mistake") || actionText.contains("mistake") || actionText.contains("redo") {
            status = "mistakes"
        } else if actionType.contains("unseen") || actionType.contains("new") || actionText.contains("unseen") {
            status = "unseen"
        }
        if actionType.contains("paper_1") || actionType == "p1" || actionText.contains("paper 1") {
            paper = "Paper 1"
        } else if actionType.contains("paper_2") || actionType == "p2" || actionText.contains("paper 2") {
            paper = "Paper 2"
        }
        app.openBank(BankRequest(subject: subject, topic: topic, status: status, paper: paper, sort: "weakest"))
    }

    private func stats(for subject: String, topic: String) -> J? {
        topics.first(where: { $0["topic"].string == topic && Syllabus.sameSubject($0["subject_name"].string, subject) })
    }

    /// The website's Next up: the subject's banner with a small stack of paper, then the topic and Start.
    private var nextUp: some View {
        let b = nextBlock
        let subject = b?["subject"].string(b?["subject_name"].string ?? "") ?? (app.user?.subjects.first?.subject ?? "")
        let topic = b?["topic"].string ?? ""
        let minutes = b?["allocated_minutes"].int ?? 0
        let name = subject.isEmpty ? "" : Syllabus.shortSubject(subject)
        let reason = b?["recommended_action"].string ?? ""
        let kicker = (["Continue", name, minutes > 0 ? "\(minutes) min" : ""].filter { !$0.isEmpty }).joined(separator: " · ").uppercased()
        let title = topic.isEmpty ? "A fresh set of unseen questions" : Syllabus.title(topic)
        let line = reason.isEmpty
            ? (topic.isEmpty ? "Picked from your subjects. Finishing a pack of 3 or more keeps your streak alive." : "Your next topic. A pack of 3 keeps the streak alive.")
            : reason
        let art = ZStack {
            SubjectBanner(subject: subject.isEmpty ? "default" : subject, height: layout.extraWide ? 270 : (layout.wide ? 170 : 128), animated: true)
                .opacity(0.9)
            PaperStack(subject: subject, label: name.isEmpty ? "Your subjects" : name)
        }
        let text = VStack(alignment: .leading, spacing: 8) {
            Text(kicker).font(PPFont.mono(10.5, .medium)).tracking(0.8).foregroundStyle(c.accent).lineLimit(1)
            Text(title)
                .font(PPFont.display(layout.wide ? 27 : 23, .bold))
                .foregroundStyle(c.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(line).font(PPFont.body(14)).foregroundStyle(c.muted).lineLimit(3)
            HStack(spacing: 10) {
                PPButton("Start", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 50) {
                    if let b = b { launchPlanBlock(b) } else { app.openBank(BankRequest(status: "unseen", sort: "weakest")) }
                }
                PPButton("Notes", icon: "book.closed", height: 50) {
                    if topic.isEmpty { app.openNotes(subject: nil) } else { app.openNotes(subject: subject) }
                }
                .fixedSize()
                .accessibilityLabel("Revision notes")
            }
            .padding(.top, 4)
        }
        return Group {
            // Side by side only where the main column is wide enough (iPad landscape);
            // iPad portrait stacks it like the phone so nothing is pushed off screen.
            if layout.extraWide {
                HStack(spacing: 0) {
                    text.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                    art.frame(width: 280).frame(maxHeight: .infinity)
                }
                .frame(minHeight: 270)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    art
                    text.padding(EdgeInsets(top: 2, leading: 18, bottom: 18, trailing: 18))
                }
            }
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .shadow(color: .black.opacity(c.dark ? 0.25 : 0.05), radius: 12, y: 6)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            MonoLabel(label)
            Text(value).font(PPFont.display(18, .semibold)).foregroundStyle(c.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: iPad: figures in columns, and the streak (as on the website)

    private func figures(_ h: J) -> some View {
        let mistakes = h["totals"]["mistakes"].int
        let due = h["totals"]["exam_cards_due"].int(h["totals"]["cards_due"].int(h["cards_due"].int))
        let tried = h["totals"]["attempted"].int
        return HStack(spacing: 0) {
            figureCell("Mistakes to redo", "\(mistakes)", mistakes > 0 ? "Drill them" : "Nothing to redo", first: true) {
                app.openBank(BankRequest(status: "mistakes"))
            }
            figureCell("Cards to review", "\(due)", due > 0 ? "Review now" : "Learn new") {
                app.tab = 5
            }
            figureCell("Questions tried", "\(tried)", "See progress") {
                app.tab = 3
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(c.ink).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(c.line).frame(height: 1) }
    }

    private func figureCell(_ label: String, _ value: String, _ link: String, first: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(PPFont.body(13)).foregroundStyle(c.muted)
                Text(value).font(PPFont.display(30, .semibold)).foregroundStyle(c.ink)
                Label(link, systemImage: "arrow.right")
                    .labelStyle(TrailingIconLabel())
                    .font(PPFont.body(13.5, .semibold))
                    .foregroundStyle(c.ink)
            }
            .padding(.vertical, 14)
            .padding(.leading, first ? 0 : 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if !first { Rectangle().fill(c.line).frame(width: 1) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value). \(link)")
        .accessibilityAddTraits(.isButton)
    }

    private func streakSection(_ h: J) -> some View {
        let st = h["streak"]
        let current = st["current"].int
        let goal = max(1, st["daily_goal_questions"].int(5))
        let today = st["today_distinct_questions"].int(st["today_attempts"].int)
        let done = st["today_done"].bool
        let left = max(0, goal - today)
        let days = Array(h["calendar"].list.suffix(7))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "flame.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(current > 0 ? c.accent : c.line2)
                    .frame(width: 40, height: 40)
                    .background((current > 0 ? c.accent : c.line2).opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(current) day streak").font(PPFont.body(16, .bold)).foregroundStyle(c.ink)
                    Text(done ? "Today counts · best \(st["best"].int)" : "\(today) of \(goal) today\(left > 0 ? " · \(left) more to keep it" : "")")
                        .font(PPFont.body(12.5))
                        .foregroundStyle(c.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                V5Ring(value: min(1, Double(today) / Double(goal)), size: 40, line: 4, tint: done ? c.ok : c.accent, label: false)
            }
            if !days.isEmpty {
                WeekDots(days: days)
            }
        }
        .padding(16)
        .v5Card(c)
        .accessibilityElement(children: .combine)
    }

    // MARK: Getting started

    private struct StartTask: Identifiable {
        let id: Int
        let title: String
        let sub: String
        let time: String
        let done: Bool
        let action: () -> Void
    }

    @ViewBuilder
    private func gettingStarted(_ h: J) -> some View {
        let flags = app.onboarding
        let attempted = h["totals"]["attempted"].int
        let tasks: [StartTask] = [
            StartTask(id: 0, title: "Pick your subjects", sub: "So questions and notes match your syllabus", time: "1 min", done: app.hasSubjects) { showSubjects = true },
            StartTask(id: 1, title: "Answer 3 questions", sub: "And mark them with the markscheme", time: "10 min", done: attempted >= 3) { app.openBank(BankRequest()) },
            StartTask(id: 2, title: "Read one note", sub: "Start with your weakest topic", time: "8 min", done: flags["note"].bool) { app.openNotes(subject: nil) },
            StartTask(id: 3, title: "Make your first pack", sub: "Print it or do it on screen", time: "3 min", done: flags["pack"].bool) {
                app.practiceTab = 2
                app.tab = 1
            },
        ]
        let done = tasks.filter { $0.done }.count
        if !flags["hidden"].bool && done < tasks.count {
            PPCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            MonoLabel("Getting started · \(done) of \(tasks.count)")
                            Text("Your first ten minutes").font(PPFont.display(18, .semibold)).foregroundStyle(c.ink)
                        }
                        Spacer()
                        Button("Hide") { app.setOnboarding(["hidden": true]) }
                            .font(PPFont.body(14))
                            .foregroundStyle(c.muted)
                            .frame(minWidth: 48, minHeight: 44)
                    }
                    .padding(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 8))
                    RunwayProgress(done: done, total: tasks.count)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                    ForEach(tasks) { task in
                        Button(action: task.action) {
                            HStack(spacing: 12) {
                                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                                    .font(.title2)
                                    .foregroundStyle(task.done ? c.ok : c.line2)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(task.title)
                                        .font(PPFont.body(15, .semibold))
                                        .foregroundStyle(task.done ? c.muted : c.ink)
                                    if !task.done {
                                        Text(task.sub).font(PPFont.body(13)).foregroundStyle(c.muted)
                                    }
                                }
                                Spacer(minLength: 4)
                                if !task.done {
                                    Text(task.time).font(PPFont.mono(11)).foregroundStyle(c.muted)
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(c.muted)
                                }
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .disabled(task.done)
                        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
                        .accessibilityLabel("\(task.title), \(task.done ? "done" : "to do, about \(task.time)")")
                    }
                }
            }
        }
    }

    // MARK: Your subjects

    @ViewBuilder
    private func subjects(_ h: J) -> some View {
        let cards = h["subject_cards"].list
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                V5Section(title: "Your subjects", action: "Edit") { showSubjects = true }
                if layout.wide {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: layout.extraWide ? 3 : 2), alignment: .leading, spacing: 12) {
                        ForEach(Array(cards.enumerated()), id: \.offset) { _, card in subjectTile(card) }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                                subjectTile(card).frame(width: 156)
                            }
                        }
                        .padding(.horizontal, layout.gutter)
                        .padding(.vertical, 2)
                    }
                    .padding(.horizontal, -layout.gutter)
                }
            }
        }
    }

    private func subjectTile(_ card: J) -> some View {
        let subject = card["subject"].string(card["subject_name"].string)
        let level = card["level"].string
        let attempted = card["attempted"].int
        let total = card["total_questions"].int
        let pct: Double? = attempted > 0 ? (card["mastery_pct"].double ?? 0) / 100 : nil
        return Button {
            app.openBank(BankRequest(subject: subject))
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    V5SubjectIcon(subject: subject, size: 38)
                    Spacer()
                    V5Ring(value: pct, size: 42, line: 4)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(Syllabus.shortSubject(subject)).font(PPFont.body(15, .bold)).foregroundStyle(c.ink).lineLimit(1)
                        if !level.isEmpty { LevelTag(level: level) }
                    }
                    Text(attempted == 0 ? (total > 0 ? "Not started · \(total) Qs" : "Not started") : "\(attempted) of \(total) tried")
                        .font(PPFont.body(12))
                        .foregroundStyle(c.muted)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v5Card(c)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(Syllabus.shortSubject(subject)) \(level), \(pct == nil ? "not started" : "\(Int(((pct ?? 0) * 100).rounded())) percent mastery"). Practise.")
    }
}

/// A small stack of paper on the Next up banner, with the subject on top.
struct PaperStack: View {
    @Environment(\.pp) private var c
    let subject: String
    let label: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(c.paper.opacity(0.7))
                .frame(width: 150, height: 96)
                .rotationEffect(.degrees(7))
                .offset(x: 8, y: 6)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    if !subject.isEmpty {
                        Image(systemName: Syllabus.symbol(subject)).font(.caption2.weight(.semibold)).foregroundStyle(BannerArt.tone(subject, dark: c.dark))
                    }
                    Text(label).font(PPFont.body(11, .semibold)).foregroundStyle(c.ink).lineLimit(1)
                }
                ForEach([0.88, 0.7, 0.8], id: \.self) { w in
                    Capsule().fill(c.line).frame(width: 128 * w, height: 6)
                }
            }
            .padding(14)
            .frame(width: 156, height: 100, alignment: .topLeading)
            .background(c.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: 14, y: 10)
            .rotationEffect(.degrees(-4))
        }
        .accessibilityHidden(true)
    }
}

/// The day's stops as a rising dashed route, with the plane at the next stop.
struct FlightPath: View {
    @Environment(\.pp) private var c
    let stops: Int
    let done: Int

    var body: some View {
        Canvas { ctx, size in
            guard stops > 0 else { return }
            func point(_ i: Int) -> CGPoint {
                let t = stops == 1 ? 0 : CGFloat(i) / CGFloat(stops - 1)
                return CGPoint(x: 14 + (size.width - 28) * t, y: size.height - 14 - (size.height - 28) * t * 0.8)
            }
            if stops > 1 {
                var route = Path()
                route.move(to: point(0))
                for i in 1..<stops { route.addLine(to: point(i)) }
                ctx.stroke(route, with: .color(c.line2), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                if done > 0 {
                    var flown = Path()
                    flown.move(to: point(0))
                    for i in 1...min(done, stops - 1) { flown.addLine(to: point(i)) }
                    ctx.stroke(flown, with: .color(c.accent), lineWidth: 2)
                }
            }
            for i in 0..<stops {
                let p = point(i)
                let ring = Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
                ctx.fill(ring, with: .color(i < done ? c.accent : c.paper))
                ctx.stroke(ring, with: .color(i < done ? c.accent : c.line2), lineWidth: 1.6)
            }
            let here = point(min(done, stops - 1))
            let next = point(min(done + 1, stops - 1))
            let angle = stops > 1 && done < stops - 1 ? atan2(next.y - here.y, next.x - here.x) : 0
            PlaneDrawing.draw(ctx, at: here, angle: angle, body: c.ink, wing: c.accent)
        }
        .accessibilityHidden(true)
    }
}
