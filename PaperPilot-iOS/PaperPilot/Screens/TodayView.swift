import SwiftUI

/// Today, in the website's order: exam countdown, next up, first steps, streak, quick starts, today's plan, subjects.
struct TodayView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout

    @State private var home: J?
    @State private var plan: J?
    @State private var error: String?
    @State private var loading = false
    @State private var showSubjects = false
    @State private var announcements: [Announcement] = []
    @State private var dismissed: Set<String> = []
    @State private var reading: Announcement?
    @State private var showSearch = false
    @State private var showCalendar = false

    private var dismissedKey: String { "pp_ann_dismissed_\(app.user?.id ?? 0)" }

    private var blocks: [J] {
        let raw = plan?["today_schedule"].list ?? []
        let doneBlocks = raw.filter { isDone($0) }
        let todoBlocks = raw.filter { !isDone($0) }
        return doneBlocks + todoBlocks
    }

    private func isDone(_ b: J) -> Bool { b["done"].bool || b["completed"].bool || b["status"].string == "done" }

    private var nextBlock: J? { blocks.first(where: { !isDone($0) }) }

    private struct Exam {
        let days: Int
        let subject: String
        let date: Date
    }

    /// The nearest exam in the study plan.
    private var nextExam: Exam? {
        guard let p = plan, p["enabled"].bool else { return nil }
        var best: Exam?
        for e in p["exam_calendar"].list {
            guard let d = Dates.parse(e["exam_date"].string) else { continue }
            let n = Dates.daysUntil(d)
            if n < 0 { continue }
            if best == nil || n < (best?.days ?? 0) { best = Exam(days: n, subject: e["subject"].string, date: d) }
        }
        return best
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let h = home {
                    if let item = announcements.first(where: { !dismissed.contains($0.id) }) {
                        AnnouncementCard(item: item, onOpen: { reading = item }) {
                            dismissed.insert(item.id)
                            UserDefaults.standard.set(Array(dismissed), forKey: dismissedKey)
                        }
                    }
                    if layout.wide {
                        // iPad: the website's desktop layout, your week beside the main column.
                        PPColumns(rightWidth: layout.extraWide ? 340 : 300) {
                            nextUp
                            todayList
                            quickStarts(h)
                            subjects(h).id("subjects")
                        } right: {
                            examCard
                            streakSection(h)
                            gettingStarted(h).id("started")
                        }
                    } else {
                        examCard
                        nextUp
                        gettingStarted(h).id("started")
                        streakSection(h)
                        quickStarts(h)
                        todayList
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
        .task {
            if home == nil { await load() }
            if app.api.demo && Launch.screen == "plancal" { showCalendar = true }
        }
        .sheet(isPresented: $showCalendar) {
            PlanCalendarView(plan: plan ?? J(nil), days: home?["calendar"].list ?? []) { b in launchPlanBlock(b) }
                .environmentObject(app)
                .environment(\.pp, c)
                .environment(\.ppLayout, layout)
        }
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

    private func cardsDueCount(_ h: J) -> Int {
        let allIB = UserDefaults.standard.bool(forKey: "pp_ex_all")
        if !allIB && h["totals"]["exam_cards_due_mine"].exists {
            return h["totals"]["exam_cards_due_mine"].int
        }
        return h["totals"]["exam_cards_due"].int(h["totals"]["cards_due"].int(h["cards_due"].int))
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
                cardsDue: cardsDueCount(h),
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
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEEE d MMMM"
        return f
    }()

    private static let examDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMMM yyyy"
        return f
    }()

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    if !layout.wide {
                        BrandMark(size: 24)
                        Text("Studylantern").font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                        Circle().fill(c.line2).frame(width: 4, height: 4)
                    }
                    Text(Self.headerDateFormatter.string(from: Date())).font(PPFont.body(14)).foregroundStyle(c.muted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                Text(greeting)
                    .font(PPFont.display(layout.wide ? 34 : 27, .semibold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 4)
            V5IconButton(icon: "magnifyingglass", label: "Search questions and notes") { showSearch = true }
            Button { app.openSettings() } label: { V5Avatar() }
                .buttonStyle(PressStyle())
                .accessibilityLabel(app.offline ? "Settings, offline" : "Settings")
        }
    }

    private func cardTitle(_ text: String) -> some View {
        Text(text)
            .font(PPFont.display(22, .medium))
            .foregroundStyle(c.ink)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Exams in N days

    @ViewBuilder
    private var examCard: some View {
        if let e = nextExam {
            let tubes = NixieDays(days: e.days)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 14) {
                    Text("Exams in").font(PPFont.body(13.5, .semibold)).foregroundStyle(c.accent)
                    tubes
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    SubjectIcon(subject: e.subject, size: 15)
                    Text("\(Syllabus.shortSubject(e.subject)) · \(Self.examDateFormatter.string(from: e.date))").font(PPFont.body(14))
                }
                .foregroundStyle(c.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Button("See the calendar") { showCalendar = true }.buttonStyle(LinkStyle())
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v5Card(c)
        }
    }

    // MARK: Quick starts

    private func quickStarts(_ h: J) -> some View {
        let mistakes = h["totals"]["mistakes"].int
        let due = cardsDueCount(h)
        let opened = app.noteReads.count
        let cards = Group {
            quickCard("quick_mistakes", "Mistakes to redo", mistakes > 0 ? "\(mistakes)" : "", mistakes > 0 ? "Redo mistakes" : "Nothing to redo yet", enabled: mistakes > 0) {
                app.openBank(BankRequest(status: "mistakes"))
            }
            quickCard("quick_cards", "Cards to review", due > 0 ? "\(due)" : "", due > 0 ? "Review cards" : "Learn new cards", enabled: true) { app.tab = 5 }
            quickCard("quick_notes", "Revision notes", opened > 0 ? "\(opened) read" : "", "Open notes", enabled: true) { app.openNotes(subject: nil) }
        }
        return Group {
            if layout.extraWide {
                HStack(alignment: .top, spacing: 12) { cards }
            } else {
                VStack(spacing: 10) { cards }
            }
        }
    }

    private func quickCard(_ art: String, _ label: String, _ number: String, _ go: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                WebPicture("\(art)_\(c.dark ? "d" : "l")").frame(width: 62, height: 58).opacity(enabled ? 1 : 0.55)
                VStack(alignment: .leading, spacing: 3) {
                    Text(label).font(PPFont.body(14)).foregroundStyle(c.muted)
                    if !number.isEmpty {
                        Text(number).font(PPFont.display(24, .medium)).foregroundStyle(c.ink)
                    }
                    HStack(spacing: 5) {
                        Text(go)
                        if enabled { Text("→") }
                    }
                    .font(PPFont.body(14, enabled ? .semibold : .regular))
                    .foregroundStyle(enabled ? c.ink : c.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            .v5Card(c)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label)\(number.isEmpty ? "" : ": \(number)"). \(go)")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Today, 44 min

    @ViewBuilder
    private var todayList: some View {
        let list = blocks
        if !list.isEmpty {
            let minutes = list.filter { !isDone($0) }.reduce(0) { $0 + $1["allocated_minutes"].int }
            VStack(alignment: .leading, spacing: 4) {
                cardTitle(minutes > 0 ? "Today, \(minutes) min" : "Today")
                    .padding(.bottom, 4)
                ForEach(Array(list.enumerated()), id: \.offset) { i, b in
                    blockRow(b, last: i == list.count - 1)
                }
                Button("Open the calendar") { showCalendar = true }.buttonStyle(LinkStyle(strong: false))
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 10, trailing: 20))
            .v5Card(c)
        }
    }

    private func blockRow(_ b: J, last: Bool) -> some View {
        let done = isDone(b)
        let raw = b["subject"].string(b["subject_name"].string)
        let subject = Syllabus.shortSubject(raw)
        let level = b["level"].string(app.user?.subjects.first(where: { Syllabus.sameSubject($0.subject, raw) })?.level ?? "")
        let code = Syllabus.code(b["topic"].string)
        let title = Syllabus.title(b["topic"].string)
        let minutes = b["allocated_minutes"].int
        let meta = [level.isEmpty ? subject : "\(subject) \(level)", minutes > 0 ? "\(minutes) min" : "", done ? "Done" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button { launchPlanBlock(b) } label: {
            HStack(spacing: 14) {
                SubjectThumb(subject: raw, size: 44, radius: 11)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title.isEmpty ? subject : "\(code.isEmpty ? "" : code + " ")\(title)")
                        .font(PPFont.body(15.5, .semibold))
                        .foregroundStyle(done ? c.muted : c.ink)
                        .strikethrough(done, color: c.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(meta).font(PPFont.body(13.5)).foregroundStyle(c.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                if done {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(c.ok)
                } else {
                    Image(systemName: "arrow.right").font(.subheadline.weight(.medium)).foregroundStyle(c.ink2)
                }
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(c.line).frame(height: 1) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(done ? "done" : "")
    }

    // MARK: Next up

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

    /// The website's Next up: the subject's banner with a small stack of paper, then the topic and Start.
    private var nextUp: some View {
        let b = nextBlock
        let subject = b?["subject"].string(b?["subject_name"].string ?? "") ?? (app.user?.subjects.first?.subject ?? "")
        let topic = b?["topic"].string ?? ""
        let minutes = b?["allocated_minutes"].int ?? 0
        let name = subject.isEmpty ? "" : Syllabus.shortSubject(subject)
        let reason = b?["recommended_action"].string ?? ""
        let title = topic.isEmpty ? "A fresh set of unseen questions" : [Syllabus.code(topic), Syllabus.title(topic)].filter { !$0.isEmpty }.joined(separator: " ")
        let line = [topic.isEmpty ? "" : name, topic.isEmpty ? "" : reason, minutes > 0 ? "\(minutes) min" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        let artHeight: CGFloat = layout.extraWide ? 270 : (layout.wide ? 180 : 156)
        let art = SubjectBanner(subject: subject.isEmpty ? "default" : subject, height: artHeight)
            .overlay(alignment: .top) {
                PaperStack(subject: subject, label: name.isEmpty ? "Your subjects" : name)
                    .padding(.top, layout.extraWide ? 60 : 12)
            }
            .clipped()
        let text = VStack(alignment: .leading, spacing: 0) {
            Text("Next up").font(PPFont.body(13.5, .semibold)).foregroundStyle(c.accent)
            Text(title)
                .font(PPFont.display(layout.wide ? 29 : 25, .medium))
                .foregroundStyle(c.ink)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            if !line.isEmpty {
                Text(line).font(PPFont.body(14.5)).foregroundStyle(c.muted).lineLimit(2).padding(.top, 6)
            }
            HStack(spacing: 18) {
                PPButton("Start", kind: .primary, trailingIcon: "arrow.right", height: 48) {
                    if let b = b { launchPlanBlock(b) } else { app.openBank(BankRequest(status: "unseen", sort: "weakest")) }
                }
                Button(topic.isEmpty ? "Browse revision notes" : "Read the note first") {
                    if topic.isEmpty { app.openNotes(subject: nil) } else { app.openNotes(subject: subject) }
                }
                .buttonStyle(LinkStyle())
            }
            .padding(.top, 18)
            Button("Pick something else") { app.openBank(BankRequest()) }
                .buttonStyle(LinkStyle(strong: false))
                .padding(.top, 6)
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
                    text.padding(EdgeInsets(top: 16, leading: 20, bottom: 14, trailing: 20)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    // MARK: Streak

    private func streakSection(_ h: J) -> some View {
        let st = h["streak"]
        let current = st["current"].int
        let done = st["today_done"].bool
        let rule = StreakRule(st)
        let days = Array(h["calendar"].list.suffix(7))
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                cardTitle("Streak")
                Spacer()
                let tint = done ? c.ok : c.warn
                Text(done ? "Done today ✓" : (st["flame_state"].string == "warning" ? "Keep it alive" : (rule.questions > 0 ? "In progress" : "Not started")))
                    .font(PPFont.body(12.5, .bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .overlay(Capsule().strokeBorder(tint, lineWidth: 1.2))
            }
            HStack(spacing: 16) {
                StreakFlame(value: rule.value)
                VStack(alignment: .leading, spacing: 4) {
                    Text(rule.need).font(PPFont.body(16, .semibold)).foregroundStyle(c.ink).fixedSize(horizontal: false, vertical: true)
                    if current > 0 {
                        Text("\(current) day\(current == 1 ? "" : "s") · best \(st["best"].int) days").font(PPFont.body(13.5)).foregroundStyle(c.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            if !days.isEmpty { WeekDots(days: days) }
        }
        .padding(20)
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
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    cardTitle("Getting started")
                    Spacer()
                    Text("\(done) of \(tasks.count)").font(PPFont.body(13.5)).foregroundStyle(c.muted)
                    Button("Hide") { app.setOnboarding(["hidden": true]) }.buttonStyle(LinkStyle())
                }
                RunwayProgress(done: done, total: tasks.count)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                ForEach(tasks) { task in
                    Button(action: task.action) {
                        HStack(spacing: 12) {
                            Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                                .font(.title2.weight(.light))
                                .foregroundStyle(task.done ? c.ok : c.line2)
                            Text(task.title)
                                .font(PPFont.body(15.5, .semibold))
                                .foregroundStyle(task.done ? c.muted : c.ink)
                                .strikethrough(task.done, color: c.muted)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Text(task.done ? "Done" : task.time).font(PPFont.body(13.5)).foregroundStyle(c.muted)
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(task.done)
                    .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
                    .accessibilityLabel("\(task.title), \(task.done ? "done" : "to do, about \(task.time)")")
                }
            }
            .padding(EdgeInsets(top: 14, leading: 20, bottom: 8, trailing: 20))
            .v5Card(c)
        }
    }

    // MARK: Your subjects

    @ViewBuilder
    private func subjects(_ h: J) -> some View {
        let cards = h["subject_cards"].list
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                V5Section(title: "Your subjects", action: "Edit subjects") { showSubjects = true }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: layout.extraWide ? 3 : 2), alignment: .leading, spacing: 12) {
                    ForEach(Array(cards.enumerated()), id: \.offset) { _, card in subjectTile(card) }
                }
            }
        }
    }

    private func subjectTile(_ card: J) -> some View {
        let subject = card["subject"].string(card["subject_name"].string)
        let level = card["level"].string
        let attempted = card["attempted"].int
        let total = card["total_questions"].int
        let name = Syllabus.shortSubject(subject)
        return VStack(alignment: .leading, spacing: 0) {
            Button { app.openBank(BankRequest(subject: subject)) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    SubjectBanner(subject: subject, height: 76)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            SubjectIcon(subject: subject, size: 17).foregroundStyle(c.ink)
                            Text(name).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.75)
                            if !level.isEmpty { LevelTag(level: level) }
                        }
                        Text("\(attempted) / \(total) attempted").font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(1)
                        V5Bar(value: total > 0 ? Double(attempted) / Double(total) : 0, tint: BannerArt.tone(subject, dark: c.dark), height: 5)
                            .padding(.top, 3)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name) \(level), \(attempted) of \(total) attempted. Practise.")
            .accessibilityAddTraits(.isButton)
            HStack(spacing: 14) {
                Button { app.openBank(BankRequest(subject: subject)) } label: {
                    Text("Practise →").font(PPFont.body(13.5, .semibold)).foregroundStyle(c.ink).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
                Button("Notes") { app.openNotes(subject: subject) }
                    .buttonStyle(LinkStyle())
                    .accessibilityLabel("\(name) notes")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .v5Card(c, radius: 18)
    }
}

/// A small stack of paper on the Next up banner, with the subject on top.
struct PaperStack: View {
    @Environment(\.pp) private var c
    let subject: String
    let label: String

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(c.paper.opacity(0.72))
                .frame(width: 222, height: 150)
                .rotationEffect(.degrees(5))
                .offset(x: 14, y: 4)
            VStack(alignment: .leading, spacing: 13) {
                HStack(spacing: 8) {
                    if !subject.isEmpty { SubjectIcon(subject: subject, size: 16).foregroundStyle(c.ink) }
                    Text(label).font(PPFont.body(14, .semibold)).foregroundStyle(c.ink).lineLimit(1)
                }
                ForEach([1.0, 0.85, 0.6], id: \.self) { w in
                    Capsule().fill(c.surface2).frame(width: 190 * w, height: 7)
                }
            }
            .padding(18)
            .frame(width: 230, height: 152, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.paper)
                    .shadow(color: .black.opacity(0.14), radius: 14, y: 8)
            }
            .rotationEffect(.degrees(-3))
        }
        .accessibilityHidden(true)
    }
}
