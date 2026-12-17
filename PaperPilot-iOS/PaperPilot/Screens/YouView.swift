import SwiftUI

/// One topic's numbers, as shown in the topic map and its sheet.
struct TopicStat: Identifiable {
    let subject: String
    let topic: String
    let unitKey: String
    let unitLabel: String
    let unitOrder: Int?
    let syllabusCode: String
    let total: Int
    let attempted: Int
    let correct: Int
    let partial: Int
    let wrong: Int
    let mastery: Double?
    let topErrorTags: [(tag: String, count: Int)]

    var id: String { subject + "|" + topic }

    var resolvedUnit: Syllabus.ResolvedUnit {
        Syllabus.resolveUnit(
            subject: subject,
            topic: topic,
            backendKey: unitKey,
            backendLabel: unitLabel,
            backendOrder: unitOrder,
            backendCode: syllabusCode
        )
    }

    init(_ j: J) {
        subject = j["subject_name"].string(j["subject"].string)
        topic = j["topic"].string
        unitKey = j["unit_key"].string
        unitLabel = j["unit_label"].string
        unitOrder = j["unit_order"].exists ? j["unit_order"].int : nil
        syllabusCode = j["syllabus_code"].string
        total = j["total_questions"].int
        attempted = j["attempted"].int
        correct = j["correct"].int
        partial = j["partial"].int
        wrong = j["wrong"].int
        // Not started is different from 0%.
        mastery = j["attempted"].int > 0 ? j["mastery_pct"].double : nil
        var parsedTags: [(tag: String, count: Int)] = []
        for entry in j["top_error_tags"].list {
            let pair = entry.list
            if pair.count >= 2 {
                let tag = pair[0].string.trimmingCharacters(in: .whitespaces)
                let cnt = pair[1].int
                if !tag.isEmpty && cnt > 0 { parsedTags.append((tag, cnt)) }
            }
        }
        topErrorTags = parsedTags
    }
}

private struct TopicGroup: Identifiable {
    let id: String
    let label: String
    let order: Int
    let topics: [TopicStat]
}

private struct MistakeTagCount: Identifiable {
    let tag: String
    let count: Int
    var id: String { tag }
}

/// You: overall progress, what to work on next, and every topic at a glance.
struct YouView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var home: J?
    @State private var stats: [TopicStat] = []
    @State private var focus: [TopicStat] = []
    @State private var error: String?
    @State private var loading = false
    @State private var selected: TopicStat?
    @State private var showSettings = false
    @State private var settingsSection: SettingsSection? = nil
    @State private var demoOpened = false
    @State private var mySubjectsOnly = true
    @State private var analyticsGen = 0
    @State private var expandedUnits: Set<String> = []
    @State private var savedNotesCount = 0
    @State private var plan: J?

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let h = home {
                    PPColumns {
                        profileCard
                        planCard
                        figures(h)
                        streakCard(h)
                        if layout.wide { activity(h) }
                    } right: {
                        if !focus.isEmpty { focusNext.id("focus") }
                        if !mistakePatterns.isEmpty { mistakePatternsCard }
                        if layout.wide { settingsList }
                    }
                    if !layout.wide { activity(h) }
                    topicMap.id("map")
                    if !layout.wide { settingsList }
                } else if let error = error {
                    MessageView(title: "Couldn't load your progress", message: error, actionLabel: "Try again") {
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
        .navigationDestination(isPresented: $showSettings) { SettingsView(initialSection: settingsSection) }
        .sheet(item: $selected) { topic in
            TopicSheet(topic: topic)
                .environmentObject(app)
                .environment(\.pp, c)
                .presentationDetents([.medium, .large])
        }
        .task {
            if home == nil { await load() }
            demoJump()
        }
        .onChange(of: app.tab) { tab in
            if tab == 3 { Task { await load() } }
        }
        .onChange(of: showSettings) { open in
            if !open {
                Task { savedNotesCount = await Task.detached { Offline.shared.usage().notes }.value }
            }
        }
    }

    private func demoJump() {
        if !app.api.demo || demoOpened { return }
        if Launch.screen == "settings" {
            demoOpened = true
            showSettings = true
        } else if Launch.screen == "topic", let first = stats.first(where: { $0.attempted > 0 }) {
            demoOpened = true
            selected = first
        }
    }

    private func load() async {
        if loading { return }
        loading = true
        defer { loading = false }
        Task {
            savedNotesCount = await Task.detached { Offline.shared.usage().notes }.value
        }
        let tz = TimeZone.current.secondsFromGMT() / 60
        do {
            home = try await app.api.get("/api/home", query: ["tz_offset": "\(tz)"])
            error = nil
        } catch {
            if home == nil { self.error = error.localizedDescription }
        }
        if let a = try? await app.api.get("/api/analytics", query: ["my_subjects_only": mySubjectsOnly ? "true" : "false"]) {
            stats = a["analytics"].list.map { TopicStat($0) }.filter { !$0.topic.isEmpty }
            let recs = a["recommendations"].list.map { TopicStat($0) }.filter { !$0.topic.isEmpty }
            if recs.isEmpty {
                let tried = stats.filter { $0.mastery != nil }.sorted { ($0.mastery ?? 0) < ($1.mastery ?? 0) }
                focus = Array(tried.prefix(3))
            } else {
                focus = Array(recs.prefix(3))
            }
        }
        if let p = try? await app.api.get("/api/study-plan", query: ["tz_offset": "\(tz)"]) { plan = p }
    }

    /// Days to the nearest exam in your study plan, when you've set dates.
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

    private func reloadAnalytics() async {
        analyticsGen += 1
        let myGen = analyticsGen
        if let a = try? await app.api.get("/api/analytics", query: ["my_subjects_only": mySubjectsOnly ? "true" : "false"]) {
            guard myGen == analyticsGen, !Task.isCancelled else { return }
            stats = a["analytics"].list.map { TopicStat($0) }.filter { !$0.topic.isEmpty }
            let recs = a["recommendations"].list.map { TopicStat($0) }.filter { !$0.topic.isEmpty }
            if recs.isEmpty {
                let tried = stats.filter { $0.mastery != nil }.sorted { ($0.mastery ?? 0) < ($1.mastery ?? 0) }
                focus = Array(tried.prefix(3))
            } else {
                focus = Array(recs.prefix(3))
            }
        }
    }

    // MARK: Header

    private var header: some View {
        LargeTitle("You", subtitle: "Progress and settings") {
            V5IconButton(icon: "gearshape", label: "Settings") {
                settingsSection = nil
                showSettings = true
            }
        }
    }

    private var profileCard: some View {
        HStack(spacing: 14) {
            V5Avatar(size: 58)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.user?.name ?? "You")
                    .font(PPFont.display(22, .bold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("@\(app.user?.username ?? "you") · \(app.offline ? "Offline" : "Synced")")
                    .font(PPFont.body(13.5))
                    .foregroundStyle(c.muted)
                    .lineLimit(1)
                Text(subjectLine)
                    .font(PPFont.body(12.5, .medium))
                    .foregroundStyle(c.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .v5Card(c)
        .accessibilityElement(children: .combine)
    }

    /// Settings as a grouped list, as in iOS Settings.
    private var settingsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            V5Section(title: "Settings")
            V5List {
                settingsRow("Offline downloads", savedNotesCount > 0 ? "\(savedNotesCount) note\(savedNotesCount == 1 ? "" : "s") saved" : "Not downloaded", icon: "arrow.down.circle", tint: c.accent, section: .offline)
                settingsRow("Reminders", Reminders.isOn ? "Daily · \(String(format: "%02d:%02d", Reminders.hour, Reminders.minute))" : "Off", icon: "bell", tint: c.tintOrange, section: .study)
                settingsRow("Subjects and exams", "Levels, exam dates, study plan", icon: "calendar", tint: c.tintBlue, section: .study)
                settingsRow("Appearance", "Theme and accent colour", icon: "paintpalette", tint: c.tintViolet, section: .appearance)
                settingsRow("Account", "Password, sign out", icon: "person.crop.circle", tint: c.ink2, section: .account, last: true)
            }
        }
    }

    private func settingsRow(_ title: String, _ sub: String, icon: String, tint: Color, section: SettingsSection, last: Bool = false) -> some View {
        Button {
            settingsSection = section
            showSettings = true
        } label: {
            HStack(spacing: 12) {
                V5LeadIcon(icon: icon, tint: tint, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                    Text(sub).font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(c.muted.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 58) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens settings")
    }

    private func streakCard(_ h: J) -> some View {
        let st = h["streak"]
        let current = st["current"].int
        let goal = max(1, st["daily_goal_questions"].int(5))
        let today = st["today_distinct_questions"].int(st["today_attempts"].int)
        let done = st["today_done"].bool
        let left = max(0, goal - today)
        let days = Array(h["calendar"].list.suffix(7))
        return VStack {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "flame.fill").font(.title2).foregroundStyle(current > 0 ? c.accent : c.line2)
                    Text("\(current)-day streak").font(PPFont.display(21, .semibold)).foregroundStyle(c.ink)
                    Text(done ? "Done today" : "In progress")
                        .font(PPFont.mono(10))
                        .foregroundStyle(c.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(c.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Spacer(minLength: 0)
                }
                Text(done ? "Today counts · best \(st["best"].int)" : "\(today) of \(goal) today\(left > 0 ? " · \(left) more to keep it alive" : "")")
                    .font(PPFont.body(13.5))
                    .foregroundStyle(c.muted)
                if !days.isEmpty { WeekDots(days: days, size: 28) }
            }
        }
        .padding(16)
        .v5Card(c)
        .accessibilityElement(children: .combine)
    }

    private func figures(_ h: J) -> some View {
        let attempted = h["totals"]["attempted"].int
        let overall: Double? = attempted > 0 ? h["totals"]["overall_mastery_pct"].double : nil
        let week = Array(h["calendar"].list.suffix(7)).map { $0["attempts"].int($0["count"].int) }
        let weekTotal = week.reduce(0, +)
        let covered = stats.filter { $0.attempted > 0 }.count
        let coveredPct: Int? = stats.isEmpty ? nil : Int((Double(covered) / Double(stats.count) * 100).rounded())
        let mistakes = h["totals"]["mistakes"].int
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 12) {
            figureCell("Mastery", overall == nil ? "—" : "\(Int((overall ?? 0).rounded()))%", art: "target", tint: c.accent)
            figureCell("This week", "\(weekTotal)", bars: week, art: "chart.bar", tint: c.tintBlue)
            figureCell("Syllabus covered", coveredPct == nil ? "—" : "\(coveredPct ?? 0)%", art: "map", tint: c.ok)
            figureCell("To review", "\(mistakes)", color: mistakes > 0 ? c.bad : nil, art: "arrow.uturn.backward", tint: c.bad)
        }
    }

    /// A stat card: icon, big number, label (and this week's bars).
    private func figureCell(_ label: String, _ value: String, bars: [Int] = [], color: Color? = nil, art: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            V5LeadIcon(icon: art, tint: tint, size: 30)
            HStack(alignment: .bottom, spacing: 10) {
                Text(value).font(PPFont.display(26, .bold)).foregroundStyle(color ?? c.ink).lineLimit(1).minimumScaleFactor(0.7)
                if !bars.isEmpty {
                    let top = max(1, bars.max() ?? 1)
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(bars.enumerated()), id: \.offset) { i, v in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(v == 0 ? c.line : (i == bars.count - 1 ? tint : tint.opacity(0.4)))
                                .frame(width: 6, height: max(3, 20 * CGFloat(v) / CGFloat(top)))
                        }
                    }
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
                }
            }
            Text(label).font(PPFont.body(12.5, .medium)).foregroundStyle(c.muted).lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .v5Card(c, radius: 18)
        .accessibilityElement(children: .combine)
    }

    /// The dark card: days to your exams, or a nudge to set the dates.
    private var planCard: some View {
        let days = examDays
        return Button {
            settingsSection = .study
            showSettings = true
        } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(days == nil ? "EXAM COUNTDOWN" : "YOUR EXAMS")
                        .font(PPFont.mono(10, .semibold))
                        .tracking(0.8)
                        .opacity(0.65)
                    Text(days.map { "\($0) days to go" } ?? "Set your exam dates")
                        .font(PPFont.display(22, .bold))
                    Text(days == nil ? "A daily plan for your weakest topics" : "Your plan follows your weakest topics")
                        .font(PPFont.body(13))
                        .opacity(0.75)
                }
                Spacer(minLength: 4)
                if let d = days {
                    Text("\(d)")
                        .font(PPFont.display(40, .bold))
                        .foregroundStyle(c.accent)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                } else {
                    Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
                }
            }
            .foregroundStyle(c.onPrimary)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(c.primary, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(days.map { "Exams in \($0) days. Opens settings." } ?? "Set your exam dates. Opens settings.")
    }

    private var subjectLine: String {
        let list = app.user?.subjects ?? []
        if list.isEmpty { return "No subjects picked yet" }
        return list.map { Syllabus.shortSubject($0.subject) + ($0.level.isEmpty ? "" : " \($0.level)") }.joined(separator: " · ")
    }

    // MARK: Overview

    private func overview(_ h: J) -> some View {
        let attempted = h["totals"]["attempted"].int
        let overall: Double? = attempted > 0 ? h["totals"]["overall_mastery_pct"].double : nil
        let streak = h["streak"]["current"].int
        let best = h["streak"]["best"].int
        let last7 = Array(h["calendar"].list.suffix(7))
        return PPCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    MasteryRing(value: overall.map { $0 / 100 }, size: 88, lineWidth: 7, showLabel: true)
                    VStack(alignment: .leading, spacing: 10) {
                        MonoLabel("Overall mastery")
                        HStack(alignment: .top, spacing: 10) {
                            figure("\(attempted)", "tried")
                            figure("\(h["totals"]["mistakes"].int)", "to redo")
                            figure("\(streak)", "day streak")
                        }
                        if best > streak {
                            Text("Best streak: \(best) days").font(PPFont.body(12)).foregroundStyle(c.muted)
                        }
                    }
                }
                if !last7.isEmpty {
                    weekStrip(last7)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Overall mastery \(overall == nil ? "not started" : "\(Int((overall ?? 0).rounded())) percent"). \(attempted) questions tried, \(h["totals"]["mistakes"].int) to redo, \(streak) day streak.")
    }

    private func weekStrip(_ days: [J]) -> some View {
        let letters = ["S", "M", "T", "W", "T", "F", "S"]
        let alphas: [Double] = [0.0, 0.26, 0.52, 0.78, 1.0]
        return HStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.offset) { idx, day in
                let count = day["attempts"].int(day["count"].int)
                let wp = day["weighted_points"].int(count)
                let rawLvl = day["level"].exists ? day["level"].int : (wp <= 0 ? 0 : (wp < 5 ? 1 : (wp < 12 ? 2 : (wp < 24 ? 3 : 4))))
                let lvl = min(4, max(count > 0 ? 1 : 0, rawLvl))
                let isToday = day["is_today"].bool || idx == days.count - 1
                let wd: String = {
                    guard let dt = Dates.parse(day["date"].string) else { return "" }
                    let w = Calendar.current.component(.weekday, from: dt) - 1
                    return (w >= 0 && w < letters.count) ? letters[w] : ""
                }()
                VStack(spacing: 5) {
                    Circle()
                        .fill(lvl == 0 ? c.paper : c.accent.opacity(alphas[lvl]))
                        .frame(width: 20, height: 20)
                        .overlay(
                            Circle().strokeBorder(
                                isToday ? c.ink : (lvl == 0 ? c.line2 : c.accent.opacity(min(1.0, alphas[lvl] + 0.18))),
                                lineWidth: isToday ? 1.8 : 1.4
                            )
                        )
                        .shadow(color: lvl >= 4 ? c.accent.opacity(0.42) : .clear, radius: 5)
                    Text(wd)
                        .font(PPFont.body(10.5, isToday ? .semibold : .regular))
                        .foregroundStyle(isToday ? c.ink : c.muted)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(PPFont.display(20, .semibold))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label).font(PPFont.body(12)).foregroundStyle(c.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Activity

    @ViewBuilder
    private func activity(_ h: J) -> some View {
        let days = Array(h["calendar"].list.suffix(28))
        if !days.isEmpty {
            let active = days.filter { $0["count"].int($0["attempts"].int) > 0 }.count
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionHead("Last 4 weeks")
                    Spacer()
                    Text("\(active) active days").font(PPFont.body(13)).foregroundStyle(c.muted)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 14), spacing: 5) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                        let n = day["count"].int(day["attempts"].int)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(n == 0 ? c.surface2 : c.accent.opacity(n >= 6 ? 1 : (n >= 3 ? 0.7 : 0.4)))
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(active) active days in the last \(days.count) days")
            }
        }
    }

    // MARK: Focus next

    private var focusNext: some View {
        VStack(alignment: .leading, spacing: 10) {
            V5Section(title: "Focus next")
            V5List {
                VStack(spacing: 0) {
                    ForEach(Array(focus.enumerated()), id: \.element.id) { index, t in
                        Button {
                            app.openBank(BankRequest(subject: t.subject, topic: t.topic, sort: "weakest"))
                        } label: {
                            HStack(spacing: 12) {
                                V5Ring(value: t.mastery.map { $0 / 100 }, size: 42, line: 4)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(Syllabus.title(t.topic).isEmpty ? t.topic : Syllabus.title(t.topic))
                                        .font(PPFont.body(15, .semibold))
                                        .foregroundStyle(c.ink)
                                        .lineLimit(1)
                                    Text("\(Syllabus.shortSubject(t.subject)) · \(t.wrong + t.partial) to redo · \(t.attempted) of \(t.total) tried")
                                        .font(PPFont.body(12.5))
                                        .foregroundStyle(c.muted)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(c.muted)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 62)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .overlay(alignment: .top) {
                            if index > 0 { Rectangle().fill(c.line).frame(height: 1) }
                        }
                    }
                }
            }
        }
    }

    // MARK: Mistake patterns

    private var mistakePatterns: [MistakeTagCount] {
        var counts: [String: Int] = [:]
        for s in stats {
            for entry in s.topErrorTags {
                counts[entry.tag, default: 0] += entry.count
            }
        }
        return counts.map { MistakeTagCount(tag: $0.key, count: $0.value) }.sorted { a, b in
            if a.count != b.count { return a.count > b.count }
            return a.tag < b.tag
        }.prefix(5).map { $0 }
    }

    private var mistakePatternsCard: some View {
        let totalTags = max(1, mistakePatterns.reduce(0) { $0 + $1.count })
        return VStack(alignment: .leading, spacing: 10) {
            SectionHead("Mistake patterns", actionLabel: "Drill mistakes") {
                app.openBank(BankRequest(status: "mistakes", sort: "weakest"))
            }
            PPCard {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(mistakePatterns) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(item.tag).font(PPFont.body(14, .medium)).foregroundStyle(c.ink)
                                Spacer()
                                Text("\(item.count)").font(PPFont.mono(12, .semibold)).foregroundStyle(c.muted)
                            }
                            AccentBar(value: Double(item.count) / Double(totalTags), height: 4, color: c.bad)
                        }
                    }
                }
            }
        }
    }

    // MARK: Topic map

    private var subjectNames: [String] {
        Syllabus.deduplicatedSubjects(stats.map { $0.subject })
    }

    private func groups(for subject: String) -> [TopicGroup] {
        var labels: [String: String] = [:]
        var orders: [String: Int] = [:]
        var buckets: [String: [TopicStat]] = [:]
        for s in stats where Syllabus.sameSubject(s.subject, subject) {
            let u = s.resolvedUnit
            labels[u.key] = u.label
            orders[u.key] = min(orders[u.key] ?? u.order, u.order)
            buckets[u.key, default: []].append(s)
        }
        let sortedKeys = buckets.keys.sorted { a, b in
            let oa = orders[a] ?? 999
            let ob = orders[b] ?? 999
            if oa != ob { return oa < ob }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        return sortedKeys.map { key in
            let rows = (buckets[key] ?? []).sorted { a, b in
                let ca = a.resolvedUnit.code
                let cb = b.resolvedUnit.code
                if ca != cb { return Syllabus.compareCode(ca, cb) }
                return a.topic.localizedStandardCompare(b.topic) == .orderedAscending
            }
            return TopicGroup(id: subject + "|" + key, label: labels[key] ?? "", order: orders[key] ?? 999, topics: rows)
        }
    }

    @ViewBuilder
    private var topicMap: some View {
        if !stats.isEmpty || app.hasSubjects {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 8) {
                    SectionHead("Topic map")
                    if app.hasSubjects {
                        Segmented(options: [(true, "My subjects"), (false, "All IB")], value: $mySubjectsOnly)
                            .frame(width: 196)
                            .onChange(of: mySubjectsOnly) { _ in
                                Task { await reloadAnalytics() }
                            }
                    }
                }
                legend
                LazyVGrid(columns: ppGridColumns(layout, minimum: 380), alignment: .leading, spacing: 14) {
                ForEach(subjectNames, id: \.self) { subject in
                    let subjectGroups = groups(for: subject)
                    let allKeys = subjectGroups.map { "\(subject)::\($0.id)" }
                    let allOpen = !allKeys.isEmpty && allKeys.allSatisfy { expandedUnits.contains($0) }
                    PPCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Image(systemName: Syllabus.symbol(subject)).font(.subheadline.weight(.medium)).foregroundStyle(c.ink)
                                Text(Syllabus.shortSubject(subject)).font(PPFont.display(17, .semibold)).foregroundStyle(c.ink)
                                Spacer()
                                if subjectGroups.count > 1 {
                                    Button(allOpen ? "Collapse all" : "Expand all") {
                                        PPMotion.with(PPMotion.easeInOut, reduced: reduceMotion) {
                                            if allOpen {
                                                for k in allKeys { expandedUnits.remove(k) }
                                            } else {
                                                for k in allKeys { expandedUnits.insert(k) }
                                            }
                                        }
                                    }
                                    .font(PPFont.mono(11, .semibold))
                                    .foregroundStyle(c.accent)
                                    .buttonStyle(.plain)
                                }
                            }
                            ForEach(subjectGroups) { group in
                                let unitKey = "\(subject)::\(group.id)"
                                let isOpen = subjectGroups.count <= 1 || expandedUnits.contains(unitKey)
                                let tried = group.topics.filter { $0.attempted > 0 }
                                let avgPct: Int? = tried.isEmpty ? nil : Int((tried.compactMap { $0.mastery }.reduce(0, +) / Double(max(1, tried.count))).rounded())
                                VStack(alignment: .leading, spacing: 8) {
                                    Button {
                                        PPMotion.with(PPMotion.easeInOut, reduced: reduceMotion) {
                                            if expandedUnits.contains(unitKey) {
                                                expandedUnits.remove(unitKey)
                                            } else {
                                                expandedUnits.insert(unitKey)
                                            }
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            HStack(spacing: 8) {
                                                Text(group.label)
                                                    .font(PPFont.body(14, .semibold))
                                                    .foregroundStyle(c.ink)
                                                    .lineLimit(1)
                                                Spacer(minLength: 4)
                                                Text(avgPct == nil ? "\(tried.count)/\(group.topics.count)" : "\(tried.count)/\(group.topics.count) · \(avgPct ?? 0)%")
                                                    .font(PPFont.mono(11))
                                                    .foregroundStyle(c.muted)
                                                if subjectGroups.count > 1 {
                                                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(c.muted)
                                                }
                                            }
                                            HStack(spacing: 3) {
                                                ForEach(group.topics.prefix(16)) { t in
                                                    let b = Syllabus.band(t.mastery)
                                                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                                                        .fill(b == "none" ? c.surface2 : TopicLook.edge(b, c))
                                                        .frame(width: 14, height: 5)
                                                }
                                            }
                                        }
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    if isOpen {
                                        FlowLayout(spacing: 6, lineSpacing: 6) {
                                            ForEach(group.topics) { t in
                                                topicCell(t)
                                            }
                                        }
                                        .padding(.bottom, 4)
                                    }
                                }
                                .padding(.top, 4)
                                .overlay(alignment: .top) {
                                    Rectangle().fill(c.line.opacity(0.6)).frame(height: 1)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                }
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            legendItem("Weak", TopicLook.fill("weak", c), TopicLook.edge("weak", c))
            legendItem("Building", TopicLook.fill("building", c), TopicLook.edge("building", c))
            legendItem("Strong", TopicLook.fill("strong", c), TopicLook.edge("strong", c))
            legendItem("Not started", TopicLook.fill("none", c), TopicLook.edge("none", c))
        }
        .accessibilityHidden(true)
    }

    private func legendItem(_ text: String, _ fill: Color, _ edge: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(fill).frame(width: 12, height: 12)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(edge, lineWidth: 1))
            Text(text).font(PPFont.body(12)).foregroundStyle(c.muted).lineLimit(1)
        }
    }

    private func topicCell(_ t: TopicStat) -> some View {
        let band = Syllabus.band(t.mastery)
        let code = t.resolvedUnit.code
        let title = Syllabus.title(t.topic, code: code).isEmpty ? t.topic : Syllabus.title(t.topic, code: code)
        return Button {
            selected = t
        } label: {
            Text(code.isEmpty ? String(title.prefix(10)) : code)
                .font(PPFont.mono(12, .semibold))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minWidth: 52, minHeight: 44)
                .background(TopicLook.fill(band, c), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(TopicLook.edge(band, c), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(code) \(title), \(Syllabus.bandLabel(t.mastery))")
    }
}

enum TopicLook {
    static func fill(_ band: String, _ c: Palette) -> Color {
        switch band {
        case "weak": return c.badSoft
        case "building": return c.warnSoft
        case "strong": return c.okSoft
        default: return c.surface2
        }
    }

    static func edge(_ band: String, _ c: Palette) -> Color {
        switch band {
        case "weak": return c.bad
        case "building": return c.warn
        case "strong": return c.ok
        default: return c.line2
        }
    }
}

/// What you know about one topic, and the two things to do about it.
struct TopicSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss
    let topic: TopicStat

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    MasteryRing(value: topic.mastery.map { $0 / 100 }, size: 64, lineWidth: 5, showLabel: true)
                    VStack(alignment: .leading, spacing: 3) {
                        let code = topic.resolvedUnit.code
                        let cleanTitle = Syllabus.title(topic.topic, code: code)
                        MonoLabel("\(Syllabus.shortSubject(topic.subject)) · \(code.isEmpty ? topic.resolvedUnit.label : code)", color: c.accent)
                        Text(cleanTitle.isEmpty ? topic.topic : cleanTitle)
                            .font(PPFont.display(22, .semibold))
                            .foregroundStyle(c.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Syllabus.bandLabel(topic.mastery)).font(PPFont.body(14)).foregroundStyle(c.muted)
                    }
                }
                HStack(alignment: .top, spacing: 8) {
                    cell("\(topic.attempted)/\(topic.total)", "tried")
                    cell("\(topic.correct)", "correct")
                    cell("\(topic.partial)", "partly")
                    cell("\(topic.wrong)", "missed")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
                .background(c.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                PPButton("Practise this topic", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 50) {
                    dismiss()
                    app.openBank(BankRequest(subject: topic.subject, topic: topic.topic, sort: "weakest"))
                }
                if topic.wrong + topic.partial > 0 {
                    PPButton("Redo \(topic.wrong + topic.partial) mistakes", icon: "arrow.counterclockwise", expand: true, height: 48) {
                        dismiss()
                        app.openBank(BankRequest(subject: topic.subject, topic: topic.topic, status: "mistakes"))
                    }
                }
                PPButton("Read the notes", icon: "book", expand: true, height: 48) {
                    dismiss()
                    app.openNotes(subject: topic.subject)
                }
            }
            .padding(20)
        }
        .background(c.bg.ignoresSafeArea())
    }

    private func cell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(PPFont.display(18, .semibold))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(PPFont.body(12))
                .foregroundStyle(c.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
