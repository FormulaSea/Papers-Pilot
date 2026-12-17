import SwiftUI

/// One subject in the Questions directory, from the bank's facets.
struct DirSubject: Identifiable {
    struct Topic: Identifiable {
        let name: String
        let count: Int
        let attempted: Int
        let mastery: Double?
        var id: String { name }
    }

    let name: String
    let group: String
    let count: Int
    let attempted: Int
    let topics: [Topic]
    var id: String { name }

    init(_ j: J, group: String) {
        name = j["name"].string
        self.group = group
        count = j["count"].int
        attempted = j["attempted"].int
        topics = j["topics"].list.map { t in
            let tried = t["attempted"].int
            return Topic(name: t["name"].string, count: t["count"].int, attempted: tried, mastery: tried > 0 ? t["mastery_pct"].double : nil)
        }
        .filter { !$0.name.isEmpty }
    }

    /// Mastery across the subject, weighted by how many questions were tried in each topic.
    var mastery: Double? {
        var sum = 0.0
        var weight = 0
        for t in topics where t.attempted > 0 {
            sum += (t.mastery ?? 0) * Double(t.attempted)
            weight += t.attempted
        }
        return weight > 0 ? sum / Double(weight) : nil
    }

    var triedCount: Int { topics.reduce(0) { $0 + $1.attempted } }

    var weakest: Topic? {
        topics.filter { $0.attempted > 0 && $0.mastery != nil }.min { ($0.mastery ?? 0) < ($1.mastery ?? 0) }
    }

    /// Topics grouped by syllabus theme, in syllabus order.
    var themes: [(label: String, topics: [Topic])] {
        var labels: [String: String] = [:]
        var orders: [String: Int] = [:]
        var buckets: [String: [Topic]] = [:]
        for t in topics {
            let u = Syllabus.resolveUnit(subject: name, topic: t.name)
            labels[u.key] = u.label
            orders[u.key] = min(orders[u.key] ?? u.order, u.order)
            buckets[u.key, default: []].append(t)
        }
        let keys = buckets.keys.sorted { a, b in
            let oa = orders[a] ?? 999, ob = orders[b] ?? 999
            if oa != ob { return oa < ob }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
        return keys.map { key in
            let rows = (buckets[key] ?? []).sorted { a, b in
                let ca = Syllabus.code(a.name), cb = Syllabus.code(b.name)
                if ca != cb { return Syllabus.compareCode(ca, cb) }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return (labels[key] ?? "", rows)
        }
    }

    static func list(from facets: J) -> [DirSubject] {
        var out: [DirSubject] = []
        for g in facets["subject_groups"].list {
            let label = g["group"].string
            for s in g["subjects"].list {
                let item = DirSubject(s, group: label)
                if !item.name.isEmpty { out.append(item) }
            }
        }
        return out
    }
}

/// A subject card: its banner, how well you know it, its topics, and where to start.
struct SubjectDirectoryCard: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let subject: DirSubject
    let level: String
    let onTopic: (String) -> Void
    let onBrowse: () -> Void
    @State private var showAll = false

    private let previewRows = 5

    var body: some View {
        let mastery = subject.mastery
        let themes = subject.themes
        let rowsShown = showAll ? Int.max : previewRows
        VStack(alignment: .leading, spacing: 0) {
            SubjectBanner(subject: subject.name, height: 98)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: Syllabus.symbol(subject.name))
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(c.ink)
                        .frame(width: 42, height: 42)
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                    VStack(alignment: .leading, spacing: 2) {
                        // Kept even when empty so every card's header is the same height.
                        MonoLabel(subject.group.isEmpty ? " " : subject.group)
                        HStack(spacing: 6) {
                            Text(Syllabus.shortSubject(subject.name))
                                .font(PPFont.display(18, .semibold))
                                .foregroundStyle(c.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            if !level.isEmpty { LevelTag(level: level) }
                        }
                        Text("\(subject.count) questions\(subject.triedCount > 0 ? " · \(subject.triedCount) attempted" : "")")
                            .font(PPFont.body(12.5))
                            .foregroundStyle(c.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    MasteryRing(value: mastery.map { $0 / 100 }, size: 46, lineWidth: 4, showLabel: true)
                }
                .padding(.top, -26)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(subject.name)\(level.isEmpty ? "" : " \(level)"), \(subject.count) questions, \(mastery == nil ? "not started" : "\(Int((mastery ?? 0).rounded())) percent mastery")")

                // Every card shows the same number of rows at the same height, so cards
                // side by side line up; "Show all" opens the rest with their themes.
                VStack(alignment: .leading, spacing: 4) {
                    let flat = themes.flatMap { theme in theme.topics.map { (theme.label, $0) } }
                    if showAll {
                        ForEach(Array(flat.enumerated()), id: \.offset) { index, pair in
                            if themes.count > 1 && (index == 0 || flat[index - 1].0 != pair.0) {
                                MonoLabel(pair.0)
                                    .padding(.top, index == 0 ? 0 : 8)
                                    .padding(.bottom, 2)
                            }
                            topicRow(pair.1)
                        }
                    } else {
                        ForEach(Array(flat.prefix(previewRows).enumerated()), id: \.offset) { _, pair in
                            topicRow(pair.1)
                        }
                        if flat.count < previewRows {
                            ForEach(0..<(previewRows - flat.count), id: \.self) { _ in
                                Color.clear.frame(height: 36)
                            }
                        }
                    }
                    Button {
                        PPMotion.with(PPMotion.medium, reduced: reduceMotion) { showAll.toggle() }
                    } label: {
                        Text(showAll ? "Show fewer topics" : "Show all \(flat.count) topics")
                            .font(PPFont.body(13.5, .medium))
                            .foregroundStyle(c.accent)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(flat.count > previewRows ? 1 : 0)
                    .disabled(flat.count <= previewRows)
                    .accessibilityHidden(flat.count <= previewRows)
                }

                HStack(spacing: 10) {
                    if let weak = subject.weakest {
                        let code = Syllabus.code(weak.name)
                        PPButton("Weakest: \(code.isEmpty ? Syllabus.title(weak.name) : code)", kind: .primary, trailingIcon: "arrow.right", expand: true) {
                            app.openBank(BankRequest(subject: subject.name, topic: weak.name, sort: "weakest"))
                        }
                    } else {
                        PPButton("Start", kind: .primary, trailingIcon: "arrow.right", expand: true) { onBrowse() }
                    }
                    PPButton("All \(subject.count)", expand: true) { onBrowse() }
                        .accessibilityLabel("Browse all \(subject.count) questions")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    private func topicRow(_ t: DirSubject.Topic) -> some View {
        let band = Syllabus.band(t.mastery)
        let code = Syllabus.code(t.name)
        let title = Syllabus.title(t.name).isEmpty ? t.name : Syllabus.title(t.name)
        return Button {
            onTopic(t.name)
        } label: {
            HStack(spacing: 10) {
                Text(code.isEmpty ? title : "\(code) \(title)")
                    .font(PPFont.body(13.5))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(c.surface2)
                        Capsule()
                            .fill(band == "none" ? c.line2.opacity(0.6) : TopicLook.edge(band, c))
                            .frame(width: geo.size.width * CGFloat(t.mastery == nil ? 1 : max(0.06, (t.mastery ?? 0) / 100)))
                    }
                }
                .frame(width: 56, height: 5)
                Text("\(t.count)")
                    .font(PPFont.mono(11))
                    .foregroundStyle(c.muted)
                    .frame(minWidth: 26, alignment: .trailing)
            }
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(code) \(title): \(Syllabus.bandLabel(t.mastery)), \(t.count) questions")
    }
}

// MARK: Ease-in motion

/// Cards slide up and fade in, one after another, when the content they show changes.
/// Nothing moves with Reduce Motion on.
struct StaggerIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let index: Int
    let key: String
    @State private var shown = false
    @State private var lastKey = ""

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 10)
            .onAppear { reveal() }
            .onChange(of: key) { _ in reveal() }
    }

    private func reveal() {
        // Only right after the content changed: rows scrolled back into view stay put.
        if reduceMotion || (lastKey == key && shown) || index > 10 || !StaggerClock.isFresh(key) {
            shown = true
            lastKey = key
            return
        }
        lastKey = key
        shown = false
        PPMotion.with(PPMotion.medium.delay(Double(index) * 0.04), reduced: reduceMotion) { shown = true }
    }
}

/// Remembers when each piece of content first appeared.
enum StaggerClock {
    private static var firstSeen: [String: Date] = [:]

    static func isFresh(_ key: String) -> Bool {
        let now = Date()
        if let seen = firstSeen[key] { return now.timeIntervalSince(seen) < 1.2 }
        if firstSeen.count > 200 { firstSeen.removeAll() }
        firstSeen[key] = now
        return true
    }
}

extension View {
    func staggerIn(_ index: Int, key: String) -> some View {
        modifier(StaggerIn(index: index, key: key))
    }
}

/// A subject's own page: how you are doing, one big button, then its topics by theme.
struct SubjectPage: View {
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    let subject: DirSubject
    let level: String
    let onBack: () -> Void
    /// A topic, with "weakest" as the order when started from the big button.
    let onTopic: (String, String?) -> Void
    /// Every question, or one paper ("Paper 1"...).
    let onBrowse: (String) -> Void

    var body: some View {
        let m = subject.mastery.map { $0 / 100 }
        let tone = BannerArt.tone(subject.name, dark: c.dark)
        VStack(alignment: .leading, spacing: 16) {
            V5BackBar("Practice", onBack: onBack)
            HStack(spacing: 12) {
                V5SubjectIcon(subject: subject.name, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Syllabus.shortSubject(subject.name))
                        .font(PPFont.display(28, .bold))
                        .foregroundStyle(c.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text([level, "\(subject.count.formatted()) questions", "\(subject.topics.count) topics"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(PPFont.body(14, .medium))
                        .foregroundStyle(c.muted)
                }
            }
            .padding(.vertical, 4)
            .background(alignment: .topTrailing) {
                SubjectBanner(subject: subject.name, height: 110)
                    .frame(width: 180)
                    .opacity(0.18)
                    .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing))
                    .allowsHitTesting(false)
            }
            HStack(spacing: 10) {
                V5Stat(value: m == nil ? "—" : "\(Int(((m ?? 0) * 100).rounded()))%", label: "mastery", tint: m == nil ? nil : V5.masteryTint(m, c))
                V5Stat(value: "\(subject.triedCount)", label: "tried")
                V5Stat(value: "\(subject.topics.filter { $0.attempted > 0 }.count)/\(subject.topics.count)", label: "topics started")
            }
            if let weak = subject.weakest {
                let code = Syllabus.code(weak.name)
                PPButton("Practise weakest: \(code.isEmpty ? Syllabus.title(weak.name) : "\(code) \(Syllabus.title(weak.name))")", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 52) {
                    onTopic(weak.name, "weakest")
                }
            } else {
                PPButton("Start \(Syllabus.shortSubject(subject.name))", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 52) {
                    onBrowse("")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Chip("All questions", selected: false) { onBrowse("") }
                    ForEach(["Paper 1", "Paper 2", "Paper 3"], id: \.self) { p in
                        Chip(p, selected: false) { onBrowse(p) }
                    }
                }
                .padding(.vertical, 2)
            }
            ForEach(Array(subject.themes.enumerated()), id: \.offset) { _, theme in
                VStack(alignment: .leading, spacing: 8) {
                    if !theme.label.isEmpty { V5Caption(text: theme.label).padding(.horizontal, 4) }
                    V5List {
                        ForEach(Array(theme.topics.enumerated()), id: \.element.id) { i, t in
                            Button {
                                onTopic(t.name, nil)
                            } label: {
                                topicRow(t, tone: tone, last: i == theme.topics.count - 1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func topicRow(_ t: DirSubject.Topic, tone: Color, last: Bool) -> some View {
        let code = Syllabus.code(t.name)
        let title = Syllabus.title(t.name).isEmpty ? t.name : Syllabus.title(t.name)
        let m = t.mastery.map { $0 / 100 }
        let weakest = subject.weakest?.name == t.name
        return HStack(spacing: 12) {
            Text(code.isEmpty ? "·" : code)
                .font(PPFont.mono(12.5, .semibold))
                .foregroundStyle(tone)
                .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(title).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink).lineLimit(2).multilineTextAlignment(.leading)
                    if weakest {
                        Text("Weakest")
                            .font(PPFont.body(10.5, .bold))
                            .foregroundStyle(c.bad)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(c.badSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                HStack(spacing: 8) {
                    V5Bar(value: m ?? 0, tint: V5.masteryTint(m, c), height: 5)
                    Text("\(t.count) Qs").font(PPFont.body(12, .medium)).foregroundStyle(c.muted).frame(width: 60, alignment: .trailing)
                }
            }
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(c.muted.opacity(0.7))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 16) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(code) \(title)\(weakest ? ", your weakest" : ""), \(m == nil ? "not practised" : "\(Int(((m ?? 0) * 100).rounded())) percent"), \(t.count) questions")
    }
}
