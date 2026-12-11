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
                        // iPad: the website's layout. Next up, figures and subjects in the
                        // main column; plan, streak and getting started beside it.
                        PPColumns(rightWidth: layout.extraWide ? 380 : 330) {
                            nextUp
                            figures(h)
                            subjects(h).id("subjects")
                        } right: {
                            planCard
                            streakSection(h)
                            gettingStarted(h).id("started")
                        }
                    } else {
                        planCard
                        nextUp
                        gettingStarted(h).id("started")
                        quickStarts(h)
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
        if let p = try? await app.api.get("/api/study-plan") { plan = p }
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
                cardsDue: h["totals"]["cards_due"].int(h["cards_due"].int),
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

    private var header: some View {
        let f = DateFormatter()
        f.dateFormat = "EEE dd/MM"
        let streak = home?["streak"]["current"].int ?? 0
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    MonoLabel(f.string(from: Date()))
                    HStack(spacing: 5) {
                        Circle().fill(app.offline ? c.line2 : c.ok).frame(width: 7, height: 7)
                        Text(app.offline ? "Offline" : "Online").font(PPFont.mono(11)).foregroundStyle(c.ink)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .ppGlass(in: Capsule(), fallback: c.paper, border: c.line)
                    .accessibilityElement(children: .combine)
                }
                Text(greeting)
                    .font(PPFont.display(layout.wide ? 34 : 28, .semibold))
                    .foregroundStyle(c.ink)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 8)
            if home != nil {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill").foregroundStyle(streak > 0 ? c.accent : c.line2)
                    Text("\(streak)").font(PPFont.display(17, .bold)).foregroundStyle(c.ink)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .ppGlass(in: Capsule(), fallback: c.paper, border: c.line)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(streak) day streak")
            }
        }
    }

    // MARK: Today's plan

    @ViewBuilder
    private var planCard: some View {
        if !blocks.isEmpty {
            let done = blocks.filter { isDone($0) }.count
            PPCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        MonoLabel("Today's plan · \(done)/\(blocks.count)")
                        Spacer()
                        if let days = examDays {
                            HStack(spacing: 6) {
                                MonoLabel("Exams")
                                SplitFlap(text: String(format: "%3d", days))
                                MonoLabel("days")
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Exams in \(days) days")
                        }
                    }
                    FlightPath(stops: blocks.count, done: done)
                        .frame(height: 64)
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(Array(blocks.enumerated()), id: \.offset) { index, b in
                            let code = Syllabus.code(b["topic"].string)
                            Button {
                                launchPlanBlock(b)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(code.isEmpty ? Syllabus.shortSubject(b["subject"].string(b["subject_name"].string)) : code)
                                        .font(PPFont.body(12.5, .semibold))
                                        .foregroundStyle(c.ink)
                                        .lineLimit(1)
                                    ViewThatFits(in: .horizontal) {
                                        Text(index == done ? "\(b["allocated_minutes"].int)m · next" : "\(b["allocated_minutes"].int)m")
                                        Text(index == done ? "next" : "\(b["allocated_minutes"].int)m")
                                    }
                                    .font(PPFont.mono(10.5))
                                    .foregroundStyle(index == done ? c.accent : c.muted)
                                    .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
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
            app.practiceTab = 1
            app.tab = 1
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

    @ViewBuilder
    private var nextUp: some View {
        if let b = nextBlock {
            let subject = b["subject"].string(b["subject_name"].string)
            let topic = b["topic"].string
            let row = stats(for: subject, topic: topic)
            let attempted = row?["attempted"].int ?? 0
            let mastery: Double? = attempted > 0 ? row?["mastery_pct"].double : nil
            let done = blocks.filter { isDone($0) }.count
            let level = app.user?.subjects.first(where: { Syllabus.sameSubject($0.subject, subject) })?.level ?? ""
            BoardingPass(
                subject: subject,
                topic: topic,
                action: b["recommended_action"].string("Practice"),
                minutes: b["allocated_minutes"].int,
                mastery: mastery == nil ? "—" : "\(Int((mastery ?? 0).rounded()))%",
                tried: attempted,
                flight: "PP-\(101 + done)",
                level: level,
                sideways: layout.wide,
                onBoard: { launchPlanBlock(b) },
                onNotes: { app.openNotes(subject: subject) }
            )
        } else {
            PPCard {
                VStack(alignment: .leading, spacing: 10) {
                    MonoLabel(blocks.isEmpty ? "Next up" : "Today's plan done", color: c.accent)
                    Text(blocks.isEmpty ? "Practise your weakest topics" : "Plan finished. Keep going if you like.")
                        .font(PPFont.display(20, .semibold))
                        .foregroundStyle(c.ink)
                    PPButton("Start practising", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 48) {
                        app.openBank(BankRequest(sort: "weakest"))
                    }
                }
            }
        }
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
        let due = h["totals"]["cards_due"].int(h["cards_due"].int)
        let tried = h["totals"]["attempted"].int
        return HStack(spacing: 0) {
            figureCell("Mistakes to redo", "\(mistakes)", mistakes > 0 ? "Drill them" : "Nothing to redo", first: true) {
                app.openBank(BankRequest(status: "mistakes"))
            }
            figureCell("Cards to review", "\(due)", due > 0 ? "Review now" : "Learn new") {
                app.practiceTab = 1
                app.tab = 1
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
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Streak").font(PPFont.display(21, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(done ? "\(current) days · today counts" : "\(current) days · in progress")
                    .font(PPFont.body(11.5, .semibold))
                    .foregroundStyle(c.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(c.accentSoft, in: Capsule())
            }
            Text(done ? "Today counts · best \(st["best"].int)" : "\(today) of \(goal) today\(left > 0 ? " · \(left) more to keep it alive" : "")")
                .font(PPFont.body(13))
                .foregroundStyle(c.muted)
            if !days.isEmpty {
                WeekDots(days: days)
            }
        }
        .padding(.top, 12)
        .overlay(alignment: .top) { Rectangle().fill(c.ink).frame(height: 1) }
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
                                    .font(.system(size: 22))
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
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.muted)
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

    // MARK: Quick starts

    private func quickStarts(_ h: J) -> some View {
        let mistakes = h["totals"]["mistakes"].int
        let due = h["totals"]["cards_due"].int(h["cards_due"].int)
        return HStack(spacing: 10) {
            quick("arrow.counterclockwise", "Mistake drill", mistakes > 0 ? "\(mistakes) to redo" : "None to redo") {
                app.openBank(BankRequest(status: "mistakes"))
            }
            quick("rectangle.on.rectangle.angled", "Concept cards", due > 0 ? "\(due) due" : "Review") {
                app.practiceTab = 1
                app.tab = 1
            }
            quick("book", "Notes", "Open shelf") {
                app.openNotes(subject: nil)
            }
        }
    }

    private func quick(_ icon: String, _ title: String, _ sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(c.ink)
                Text(title).font(PPFont.body(13.5, .semibold)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.8)
                Text(sub).font(PPFont.body(12)).foregroundStyle(c.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
            .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(sub)")
    }

    // MARK: Your subjects

    @ViewBuilder
    private func subjects(_ h: J) -> some View {
        let cards = h["subject_cards"].list
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionHead("Your subjects", actionLabel: "Edit") { showSubjects = true }
                if layout.wide {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 12) {
                        ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                            PPCard(padding: 0) { subjectRow(card, first: true) }
                        }
                    }
                } else {
                    PPCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                                subjectRow(card, first: index == 0)
                            }
                        }
                    }
                }
            }
        }
    }

    private func subjectRow(_ card: J, first: Bool) -> some View {
        let subject = card["subject"].string(card["subject_name"].string)
        let level = card["level"].string
        let attempted = card["attempted"].int
        let total = card["total_questions"].int
        let mistakes = card["mistakes"].int
        let pct: Double? = attempted > 0 ? card["mastery_pct"].double : nil
        let focus = blocks.first(where: { !isDone($0) && Syllabus.sameSubject($0["subject"].string($0["subject_name"].string), subject) })?["topic"].string ?? ""
        let name = Syllabus.shortSubject(subject) + (level.isEmpty ? "" : " \(level)")
        var line = attempted == 0 ? "Not started" : "\(attempted)\(total > 0 ? " of \(total)" : "") tried"
        if attempted == 0 && total > 0 { line += " · \(total) questions" }
        if mistakes > 0 { line += " · \(mistakes) to redo" }
        return HStack(spacing: 12) {
            Button {
                app.openBank(BankRequest(subject: subject))
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        MasteryRing(value: pct.map { $0 / 100 }, size: 44, lineWidth: 3.5)
                        Image(systemName: Syllabus.symbol(subject)).font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 8) {
                            Text(name).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink).lineLimit(1)
                            Text(pct == nil ? "—" : "\(Int((pct ?? 0).rounded()))%")
                                .font(PPFont.body(14, .semibold))
                                .foregroundStyle(c.accent)
                        }
                        Text(line).font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(1)
                        if !focus.isEmpty {
                            Text("Today: \(focus)").font(PPFont.body(12.5)).foregroundStyle(c.ink2).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("\(name), \(pct == nil ? "not started" : "\(Int((pct ?? 0).rounded())) percent mastery"), \(line). Practise.")
            Button {
                app.openNotes(subject: subject)
            } label: {
                Image(systemName: "book")
                    .font(.system(size: 17))
                    .foregroundStyle(c.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Notes for \(Syllabus.shortSubject(subject))")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 64)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(c.line).frame(height: 1) }
        }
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
