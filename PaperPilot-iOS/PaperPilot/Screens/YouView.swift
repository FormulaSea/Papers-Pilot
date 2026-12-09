import SwiftUI

/// One topic's numbers, as shown in the topic map and its sheet.
struct TopicStat: Identifiable {
    let subject: String
    let topic: String
    let total: Int
    let attempted: Int
    let correct: Int
    let partial: Int
    let wrong: Int
    let mastery: Double?

    var id: String { subject + "|" + topic }

    init(_ j: J) {
        subject = j["subject_name"].string
        topic = j["topic"].string
        total = j["total_questions"].int
        attempted = j["attempted"].int
        correct = j["correct"].int
        partial = j["partial"].int
        wrong = j["wrong"].int
        // Not started is different from 0%.
        mastery = j["attempted"].int > 0 ? j["mastery_pct"].double : nil
    }
}

private struct TopicGroup: Identifiable {
    let id: String
    let label: String
    let topics: [TopicStat]
}

/// You: overall progress, what to work on next, and every topic at a glance.
struct YouView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c

    @State private var home: J?
    @State private var stats: [TopicStat] = []
    @State private var focus: [TopicStat] = []
    @State private var error: String?
    @State private var loading = false
    @State private var selected: TopicStat?
    @State private var showSettings = false
    @State private var demoOpened = false

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let h = home {
                    overview(h)
                    activity(h)
                    if !focus.isEmpty { focusNext.id("focus") }
                    topicMap.id("map")
                } else if let error = error {
                    MessageView(title: "Couldn't load your progress", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                } else {
                    LoadingView()
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await load() }
        .ppPage(c)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showSettings) { SettingsView() }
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
        let tz = TimeZone.current.secondsFromGMT() / 60
        do {
            home = try await app.api.get("/api/home", query: ["tz_offset": "\(tz)"])
            error = nil
        } catch {
            if home == nil { self.error = error.localizedDescription }
        }
        if let a = try? await app.api.get("/api/analytics", query: ["my_subjects_only": "true"]) {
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
        HStack(spacing: 12) {
            Text(app.user?.initial ?? "U")
                .font(PPFont.display(20, .bold))
                .foregroundStyle(c.onAccent)
                .frame(width: 48, height: 48)
                .background(c.accent, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.user?.name ?? "You")
                    .font(PPFont.display(24, .semibold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                Text(subjectLine).font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 19))
                    .foregroundStyle(c.ink)
                    .frame(width: 44, height: 44)
                    .background(c.paper, in: Circle())
                    .overlay(Circle().strokeBorder(c.line, lineWidth: 1))
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Settings")
        }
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
        return PPCard {
            HStack(spacing: 16) {
                MasteryRing(value: overall.map { $0 / 100 }, size: 88, lineWidth: 7, showLabel: true)
                VStack(alignment: .leading, spacing: 10) {
                    MonoLabel("Overall mastery")
                    HStack(alignment: .top, spacing: 0) {
                        figure("\(attempted)", "tried")
                        figure("\(h["totals"]["mistakes"].int)", "to redo")
                        figure("\(streak)", "day streak")
                    }
                    if best > streak {
                        Text("Best streak: \(best) days").font(PPFont.body(12)).foregroundStyle(c.muted)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Overall mastery \(overall == nil ? "not started" : "\(Int((overall ?? 0).rounded())) percent"). \(attempted) questions tried, \(h["totals"]["mistakes"].int) to redo, \(streak) day streak.")
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(PPFont.display(20, .semibold)).foregroundStyle(c.ink)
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
            SectionHead("Focus next")
            PPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(focus.enumerated()), id: \.element.id) { index, t in
                        Button {
                            app.openBank(BankRequest(subject: t.subject, topic: t.topic, sort: "weakest"))
                        } label: {
                            HStack(spacing: 12) {
                                MasteryRing(value: t.mastery.map { $0 / 100 }, size: 40, lineWidth: 3.5, showLabel: true)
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
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.muted)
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

    // MARK: Topic map

    private var subjectNames: [String] {
        var seen: [String] = []
        for s in stats where !seen.contains(s.subject) { seen.append(s.subject) }
        return seen
    }

    private func groups(for subject: String) -> [TopicGroup] {
        var labels: [String: String] = [:]
        var buckets: [String: [TopicStat]] = [:]
        for s in stats where s.subject == subject {
            let g = Syllabus.group(s.topic)
            labels[g.key] = g.label
            buckets[g.key, default: []].append(s)
        }
        return buckets.keys.sorted().map { key in
            let rows = (buckets[key] ?? []).sorted { a, b in
                Syllabus.code(a.topic).compare(Syllabus.code(b.topic), options: .numeric) == .orderedAscending
            }
            return TopicGroup(id: subject + "|" + key, label: labels[key] ?? "", topics: rows)
        }
    }

    @ViewBuilder
    private var topicMap: some View {
        if !stats.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                SectionHead("Topic map")
                legend
                ForEach(subjectNames, id: \.self) { subject in
                    PPCard {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: Syllabus.symbol(subject)).font(.system(size: 14, weight: .medium)).foregroundStyle(c.ink)
                                Text(Syllabus.shortSubject(subject)).font(PPFont.display(17, .semibold)).foregroundStyle(c.ink)
                            }
                            ForEach(groups(for: subject)) { group in
                                VStack(alignment: .leading, spacing: 6) {
                                    MonoLabel(group.label)
                                    FlowLayout(spacing: 6, lineSpacing: 6) {
                                        ForEach(group.topics) { t in
                                            topicCell(t)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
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
        let code = Syllabus.code(t.topic)
        let title = Syllabus.title(t.topic).isEmpty ? t.topic : Syllabus.title(t.topic)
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
                        MonoLabel("\(Syllabus.shortSubject(topic.subject)) · \(Syllabus.code(topic.topic))", color: c.accent)
                        Text(Syllabus.title(topic.topic).isEmpty ? topic.topic : Syllabus.title(topic.topic))
                            .font(PPFont.display(22, .semibold))
                            .foregroundStyle(c.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Syllabus.bandLabel(topic.mastery)).font(PPFont.body(14)).foregroundStyle(c.muted)
                    }
                }
                HStack(alignment: .top, spacing: 0) {
                    cell("\(topic.attempted)/\(topic.total)", "tried")
                    cell("\(topic.correct)", "correct")
                    cell("\(topic.partial)", "partly")
                    cell("\(topic.wrong)", "missed")
                }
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
            Text(value).font(PPFont.display(18, .semibold)).foregroundStyle(c.ink)
            Text(label).font(PPFont.body(12)).foregroundStyle(c.muted)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
