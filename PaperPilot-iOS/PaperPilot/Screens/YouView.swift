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

/// Progress, as on the website: what to work on next, how much of the syllabus is covered, and every topic at a glance.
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
    @State private var subject = ""
    @State private var mapTable = false
    @State private var openSubjects: Set<String> = []
    @State private var mapReady = false

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let h = home {
                    scopeRow
                    if subjectChoices.count > 1 { subjectChips }
                    PPColumns {
                        overview(h)
                        if layout.wide { focusList.id("focus") }
                    } right: {
                        if layout.wide {
                            streakCard(h)
                            activity(h)
                            if !mistakePatterns.isEmpty { mistakePatternsCard }
                        }
                    }
                    topicMap.id("map")
                    if !layout.wide {
                        focusList.id("focus")
                        streakCard(h).id("streak")
                        activity(h)
                        if !mistakePatterns.isEmpty { mistakePatternsCard }
                    }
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
            takeSettingsRequest()
            if home == nil { await load() }
            demoJump()
        }
        .onChange(of: app.settingsRequest) { _ in takeSettingsRequest() }
        .onChange(of: app.tab) { tab in
            if tab == 3 { Task { await load() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ppTabReselected)) { n in
            if (n.object as? Int) == 3 { showSettings = false }
        }
    }

    private func takeSettingsRequest() {
        guard let r = app.settingsRequest else { return }
        app.settingsRequest = nil
        settingsSection = r.section
        showSettings = true
    }

    private func demoJump() {
        if !app.api.demo || demoOpened { return }
        if ["settings", "setappearance", "setsubjects", "setprofile", "setsecurity", "setoffline", "setplan"].contains(Launch.screen) {
            demoOpened = true
            showSettings = true
        } else if Launch.screen == "topic", let first = stats.first(where: { $0.attempted > 0 }) {
            demoOpened = true
            selected = first
        } else if Launch.screen == "youtable" {
            mapTable = true
        }
    }

    private func load() async {
        if loading { return }
        loading = true
        defer { loading = false }
        let tz = TimeZone.current.secondsFromGMT() / 60
        // Shown together with the topics, so the page never opens on empty numbers.
        var fresh: J?
        do {
            fresh = try await app.api.get("/api/home", query: ["tz_offset": "\(tz)"])
            error = nil
        } catch {
            if home == nil { self.error = error.localizedDescription }
        }
        if let a = try? await app.api.get("/api/analytics", query: ["my_subjects_only": mySubjectsOnly ? "true" : "false"]) {
            stats = a["analytics"].list.map { TopicStat($0) }.filter { !$0.topic.isEmpty }
            let recs = a["recommendations"].list.map { TopicStat($0) }.filter { !$0.topic.isEmpty }
            if recs.isEmpty {
                let tried = stats.filter { $0.mastery != nil }.sorted { ($0.mastery ?? 0) < ($1.mastery ?? 0) }
                focus = Array(tried.prefix(12))
            } else {
                focus = recs
            }
        }
        if let h = fresh { home = h }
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
                focus = Array(tried.prefix(12))
            } else {
                focus = recs
            }
        }
    }

    // MARK: Header

    private var header: some View {
        LargeTitle("Progress") {
            Button { app.openSettings() } label: { V5Avatar() }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Settings")
        }
    }

    private var scopeRow: some View {
        HStack {
            if app.hasSubjects {
                Segmented(options: [(true, "My subjects"), (false, "All IB")], value: $mySubjectsOnly)
                    .frame(width: 200)
                    .onChange(of: mySubjectsOnly) { _ in
                        subject = ""
                        Task { await reloadAnalytics() }
                    }
            }
            Spacer(minLength: 0)
        }
    }

    private var subjectChoices: [String] { Syllabus.deduplicatedSubjects(stats.map { $0.subject }) }

    /// The numbers for the chosen subject, or all of them.
    private var shown: [TopicStat] { subject.isEmpty ? stats : stats.filter { Syllabus.sameSubject($0.subject, subject) } }

    private var shownFocus: [TopicStat] { subject.isEmpty ? focus : focus.filter { Syllabus.sameSubject($0.subject, subject) } }

    private func level(of name: String) -> String {
        app.user?.subjects.first(where: { Syllabus.sameSubject($0.subject, name) })?.level ?? ""
    }

    private var subjectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                SubjectChip(title: mySubjectsOnly && app.hasSubjects ? "All my subjects" : "All subjects", selected: subject.isEmpty) { subject = "" }
                ForEach(subjectChoices, id: \.self) { name in
                    let total = stats.filter { Syllabus.sameSubject($0.subject, name) }.reduce(0) { $0 + $1.total }
                    SubjectChip(title: Syllabus.shortSubject(name), subject: name, level: level(of: name), count: total, selected: subject == name) { subject = name }
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.vertical, 2)
        }
        .padding(.horizontal, -layout.gutter)
    }

    // MARK: Focus next and readiness

    private func name(_ t: TopicStat) -> String {
        let n = Syllabus.title(t.topic, code: t.resolvedUnit.code)
        return n.isEmpty ? t.topic : n
    }

    private func overview(_ h: J) -> some View {
        let list = shown
        let tried = list.reduce(0) { $0 + $1.attempted }
        let weighted = list.reduce(0.0) { $0 + ($1.mastery ?? 0) * Double($1.attempted) }
        let overall: Double? = tried == 0 ? nil : (subject.isEmpty ? (h["totals"]["overall_mastery_pct"].double ?? weighted / Double(tried)) : weighted / Double(tried))
        let seen = list.filter { $0.attempted > 0 }.count
        let unseen = list.count - seen
        let coveredPct = list.isEmpty ? 0 : Int((Double(seen) / Double(list.count) * 100).rounded())
        let mistakes = subject.isEmpty ? h["totals"]["mistakes"].int : list.reduce(0) { $0 + $1.wrong + $1.partial }
        let week = Array(h["calendar"].list.suffix(7)).map { $0["attempts"].int($0["count"].int) }
        let n = subjectChoices.count
        return VStack(alignment: .leading, spacing: 0) {
            if let t = shownFocus.first ?? list.first { focusCard(t) }
            VStack(alignment: .leading, spacing: 12) {
                Text(subject.isEmpty ? "IB Readiness · \(n) subject\(n == 1 ? "" : "s")" : "IB Readiness · \(Syllabus.shortSubject(subject))")
                    .font(PPFont.body(13.5, .semibold))
                    .foregroundStyle(c.accent)
                HStack(spacing: 20) {
                    V5Ring(value: overall.map { $0 / 100 }, size: 78, line: 7)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(list.isEmpty ? "Syllabus readiness" : "\(seen) of \(list.count) syllabus topics practised")
                            .font(PPFont.display(20, .semibold))
                            .foregroundStyle(c.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(overall == nil ? "\(list.count) syllabus topics ready" : "Weighted accuracy across \(tried) attempted question\(tried == 1 ? "" : "s")")
                            .font(PPFont.body(14))
                            .foregroundStyle(c.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.bottom, 6)
                .accessibilityElement(children: .combine)
                figure("This week", "\(week.reduce(0, +))", unit: "Qs", sub: "Today: \(week.last ?? 0) so far") { bars(week) }
                figure("Syllabus covered", "\(coveredPct)%", sub: list.isEmpty ? "No topics yet" : unseen == 0 ? "Every topic tried" : "\(unseen) topic\(unseen == 1 ? "" : "s") still unseen") { coverage(coveredPct) }
                Button {
                    app.openBank(BankRequest(subject: subject, status: "mistakes", sort: "weakest"))
                } label: {
                    figure("Mistakes to review", "\(mistakes)", tint: c.accent, sub: mistakes == 0 ? "Nothing to redo" : "Missed or partly right") {
                        WebPicture("set_mistakes_\(c.dark ? "d" : "l")").frame(width: 36, height: 32)
                    }
                }
                .buttonStyle(PressStyle())
                .disabled(mistakes == 0)
            }
            .padding(EdgeInsets(top: 18, leading: 18, bottom: 18, trailing: 18))
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    /// The next topic on a sheet of paper, lying on its subject's banner.
    private func focusCard(_ t: TopicStat) -> some View {
        let code = t.resolvedUnit.code
        let lv = level(of: t.subject)
        return VStack(alignment: .leading, spacing: 9) {
            Text("Focus next · \(Syllabus.shortSubject(t.subject))\(lv.isEmpty ? "" : " \(lv)")")
                .font(PPFont.body(13.5, .semibold)).foregroundStyle(c.accent)
            Text(name(t))
                .font(PPFont.display(19, .semibold)).foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                BandPill(value: t.mastery)
                Text("\(t.total) question\(t.total == 1 ? "" : "s") in bank").font(PPFont.body(13.5)).foregroundStyle(c.muted)
            }
            FlowLayout(spacing: 18, lineSpacing: 4) {
                PPButton(t.attempted > 0 ? "Practise\(code.isEmpty ? "" : " \(code)")" : "Start\(code.isEmpty ? "" : " \(code)")", kind: .primary, trailingIcon: "arrow.right") {
                    app.openBank(BankRequest(subject: t.subject, topic: t.topic, sort: "weakest"))
                }
                Button("Revise topic") { app.openNotes(subject: t.subject) }.buttonStyle(LinkStyle(strong: false))
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.paper.opacity(0.7)).rotationEffect(.degrees(3)).offset(x: 5, y: 5)
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.paper).shadow(color: .black.opacity(0.12), radius: 12, y: 6)
            }
        }
        .rotationEffect(.degrees(-1))
        .padding(EdgeInsets(top: 18, leading: 24, bottom: 18, trailing: 28))
        .background {
            SubjectWash(subject: t.subject)
                .overlay(LinearGradient(colors: [c.paper.opacity(0), c.paper], startPoint: UnitPoint(x: 0.5, y: 0.6), endPoint: .bottom))
        }
        .clipped()
    }

    private func figure<Art: View>(_ label: String, _ value: String, unit: String = "", tint: Color? = nil, sub: String, @ViewBuilder art: () -> Art) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(PPFont.body(13.5)).foregroundStyle(c.muted)
                (Text(value).font(PPFont.display(22, .semibold)).foregroundColor(tint ?? c.ink)
                    + Text(unit.isEmpty ? "" : " \(unit)").font(PPFont.body(14)).foregroundColor(c.muted))
                Text(sub).font(PPFont.body(13.5)).foregroundStyle(c.muted)
            }
            Spacer(minLength: 8)
            art().accessibilityHidden(true)
        }
        .padding(14)
        .background(c.surface2.opacity(0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func bars(_ week: [Int]) -> some View {
        let top = max(1, week.max() ?? 1)
        return HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(week.enumerated()), id: \.offset) { i, v in
                Capsule()
                    .fill(v == 0 ? c.line2 : (i == week.count - 1 ? c.accent : c.accent.opacity(0.45)))
                    .frame(width: 7, height: v == 0 ? 3 : max(5, 32 * CGFloat(v) / CGFloat(top)))
            }
        }
        .frame(height: 34, alignment: .bottom)
    }

    private func coverage(_ pct: Int) -> some View {
        let on = Int((Double(pct) / 100 * 16).rounded())
        return VStack(spacing: 2.5) {
            ForEach(0..<4, id: \.self) { r in
                HStack(spacing: 2.5) {
                    ForEach(0..<4, id: \.self) { k in
                        RoundedRectangle(cornerRadius: 2).fill(r * 4 + k < on ? c.ok : c.line).frame(width: 8, height: 7)
                    }
                }
            }
        }
    }

    // MARK: Streak

    private func streakCard(_ h: J) -> some View {
        let st = h["streak"]
        let current = st["current"].int
        let done = st["today_done"].bool
        let days = Array(h["calendar"].list.suffix(7))
        return VStack(alignment: .leading, spacing: 14) {
            Text("Streak").font(PPFont.display(22, .medium)).foregroundStyle(c.ink)
            HStack(spacing: 16) {
                StreakFlame(value: StreakRule(st).value)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(current) day\(current == 1 ? "" : "s")").font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
                    Text(done ? "Today counts · best \(st["best"].int)" : StreakRule(st).need)
                        .font(PPFont.body(13.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !days.isEmpty { WeekDots(days: days) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
        .accessibilityElement(children: .combine)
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

    private var focusList: some View {
        let list = Array(shownFocus.prefix(5))
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Focus next").font(PPFont.display(22, .medium)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Lowest mastery first").font(PPFont.body(13.5)).foregroundStyle(c.muted)
            }
            if list.isEmpty {
                Text("Answer a few questions and your weakest topics show up here.")
                    .font(PPFont.body(14)).foregroundStyle(c.muted).padding(.vertical, 8)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { index, t in
                let code = t.resolvedUnit.code
                HStack(alignment: .top, spacing: 14) {
                    SubjectThumb(subject: t.subject, size: 44, radius: 11)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(code.isEmpty ? "" : code + " ")\(name(t))")
                            .font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink).lineLimit(2)
                        Text("\(Syllabus.shortSubject(t.subject)) · \(Syllabus.bandLabel(t.mastery))")
                            .font(PPFont.body(13.5)).foregroundStyle(c.muted).lineLimit(1)
                        HStack(spacing: 18) {
                            Button("Revise") { app.openNotes(subject: t.subject) }.buttonStyle(LinkStyle())
                            Button("Questions") { app.openBank(BankRequest(subject: t.subject, topic: t.topic, sort: "weakest")) }.buttonStyle(LinkStyle(strong: false))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 14)
                .padding(.bottom, 4)
                .overlay(alignment: .bottom) { if index < list.count - 1 { Rectangle().fill(c.line).frame(height: 1) } }
            }
        }
        .padding(20)
        .v5Card(c)
    }

    // MARK: Mistake patterns

    private var mistakePatterns: [MistakeTagCount] {
        var counts: [String: Int] = [:]
        for s in shown {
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
        Syllabus.deduplicatedSubjects(shown.map { $0.subject })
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

    private var topicMap: some View {
        let names = subjectNames
        let allOpen = !names.isEmpty && names.allSatisfy { openSubjects.contains($0) }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Topic map").font(PPFont.display(22, .medium)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !mapTable && !names.isEmpty {
                    Button(allOpen ? "Close all" : "Expand all") {
                        PPMotion.with(PPMotion.easeInOut, reduced: reduceMotion) { openSubjects = allOpen ? [] : Set(names) }
                    }
                    .buttonStyle(LinkStyle(strong: false))
                }
                Segmented(options: [(false, "Grid"), (true, "Table")], value: $mapTable).frame(width: 128)
            }
            MapLegend(ranges: true)
            if mapTable {
                table
            } else {
                LazyVGrid(columns: ppGridColumns(layout, minimum: 380), alignment: .leading, spacing: 12) {
                    ForEach(names, id: \.self) { subjectBox($0) }
                }
            }
        }
        .padding(16)
        .v5Card(c)
        .onChange(of: names) { _ in openFirst() }
        .onAppear { openFirst() }
    }

    /// The first two subjects start open, like the website.
    private func openFirst() {
        if mapReady || subjectNames.isEmpty { return }
        mapReady = true
        openSubjects = Set(subjectNames.prefix(2))
    }

    private func subjectBox(_ name: String) -> some View {
        let open = openSubjects.contains(name) || !subject.isEmpty
        let units = groups(for: name)
        let topics = units.flatMap { $0.topics }
        let lv = level(of: name)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                PPMotion.with(PPMotion.easeInOut, reduced: reduceMotion) {
                    if open { openSubjects.remove(name) } else { openSubjects.insert(name) }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(c.muted).frame(width: 14)
                    SubjectThumb(subject: name, size: 36, radius: 9)
                    Text(Syllabus.shortSubject(name)).font(PPFont.body(16, .semibold)).foregroundStyle(c.ink).lineLimit(1)
                    if !lv.isEmpty { LevelTag(level: lv) }
                    Spacer(minLength: 4)
                    Text("\(topics.filter { $0.attempted > 0 }.count)/\(topics.count)").font(PPFont.mono(12)).foregroundStyle(c.muted)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "open" : "closed")
            if open {
                ForEach(units) { unit in unitBox(unit, subject: name) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    private func unitBox(_ unit: TopicGroup, subject name: String) -> some View {
        let closed = expandedUnits.contains(unit.id)
        let (code, title) = UnitName.split(unit.label)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                PPMotion.with(PPMotion.easeInOut, reduced: reduceMotion) {
                    if closed { expandedUnits.remove(unit.id) } else { expandedUnits.insert(unit.id) }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: closed ? "chevron.right" : "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(c.muted).frame(width: 12)
                    Text(code.isEmpty ? (title.isEmpty ? Syllabus.shortSubject(name) : title) : "\(code) · \(title)")
                        .font(PPFont.body(14.5, .semibold)).foregroundStyle(c.ink).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(unit.topics.filter { $0.attempted > 0 }.count)/\(unit.topics.count)").font(PPFont.mono(12)).foregroundStyle(c.muted)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(closed ? "closed" : "open")
            if !closed {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .top), GridItem(.flexible(), spacing: 8, alignment: .top)], alignment: .leading, spacing: 8) {
                    ForEach(unit.topics) { topicTile($0) }
                }
                .padding(.bottom, 12)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
    }

    private func topicTile(_ t: TopicStat) -> some View {
        let band = Syllabus.band(t.mastery)
        let code = t.resolvedUnit.code
        let ink = band == "strong" ? c.paper : c.ink
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { selected = t } label: {
            VStack(alignment: .leading, spacing: 5) {
                if !code.isEmpty { Text(code).font(PPFont.mono(11.5, .medium)).opacity(0.8) }
                Text(name(t)).font(PPFont.body(13.5, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                Text(t.mastery.map { "\(Int($0.rounded()))% · \(t.attempted)/\(t.total)" } ?? "Not started").font(PPFont.mono(11, .medium)).opacity(0.8)
            }
            .foregroundStyle(ink)
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 78, maxHeight: .infinity, alignment: .topLeading)
            .background(MapScale.fill(band, c), in: shape)
            .overlay {
                if band == "none" { shape.strokeBorder(c.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
            }
            .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(code) \(name(t)), \(Syllabus.bandLabel(t.mastery))")
    }

    /// The same topics as rows.
    private var table: some View {
        LazyVStack(spacing: 0) {
            ForEach(subjectNames, id: \.self) { subj in
                ForEach(groups(for: subj).flatMap { $0.topics }) { t in
                    Button { selected = t } label: {
                        HStack(spacing: 10) {
                            SubjectIcon(subject: t.subject, size: 16).foregroundStyle(BannerArt.tone(t.subject, dark: c.dark))
                            Text("\(t.resolvedUnit.code.isEmpty ? "" : t.resolvedUnit.code + " ")\(name(t))")
                                .font(PPFont.body(14)).foregroundStyle(c.ink).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(t.attempted)/\(t.total)").font(PPFont.mono(11.5)).foregroundStyle(c.muted)
                            HStack(spacing: 6) {
                                MapMark(band: Syllabus.band(t.mastery), size: 12)
                                Text(t.mastery.map { "\(Int($0.rounded()))%" } ?? "–").font(PPFont.mono(11.5, .medium)).foregroundStyle(c.ink)
                            }
                            .frame(width: 58, alignment: .leading)
                        }
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .overlay(alignment: .bottom) { Rectangle().fill(c.line).frame(height: 1) }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// "Not started", "Weak 40%" as a small grey pill.
struct BandPill: View {
    @Environment(\.pp) private var c
    let value: Double?

    var body: some View {
        let band = Syllabus.band(value)
        Text(value.map { "\(["weak": "Weak", "building": "Building", "strong": "Strong"][band] ?? "") \(Int($0.rounded()))%" } ?? "Not started")
            .font(PPFont.body(12.5, .semibold))
            .foregroundStyle(band == "weak" ? c.bad : (band == "building" ? c.warn : (band == "strong" ? c.ok : c.ink)))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(c.surface2, in: Capsule())
    }
}

/// The website's subject chip: a small banner, the name, its level and how many. The chosen one has a dark edge.
struct SubjectChip: View {
    @Environment(\.pp) private var c
    let title: String
    var subject = ""
    var level = ""
    var count = 0
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                if !subject.isEmpty { SubjectThumb(subject: subject, size: 34, radius: 8) }
                Text(title).font(PPFont.body(14.5, .medium)).foregroundStyle(c.ink).lineLimit(1)
                if !level.isEmpty { LevelTag(level: level) }
                if count > 0 { Text("\(count)").font(PPFont.body(12.5)).foregroundStyle(c.muted) }
            }
            .padding(.leading, subject.isEmpty ? 14 : 6)
            .padding(.trailing, 14)
            .frame(minHeight: 46)
            .background(c.paper, in: shape)
            .overlay(shape.strokeBorder(selected ? c.primary : c.line2, lineWidth: selected ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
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
