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

/// The website's subject card: banner, name, one row per unit with a ten-part mastery bar, then Start and Browse all.
struct SubjectDirectoryCard: View {
    @Environment(\.pp) private var c
    let subject: DirSubject
    let level: String
    /// Every topic of the unit that was tapped.
    let onUnit: ([String]) -> Void
    let onOpen: () -> Void
    let onStart: () -> Void
    let onBrowse: () -> Void

    var body: some View {
        let name = Syllabus.shortSubject(subject.name)
        let units = subject.themes
        VStack(alignment: .leading, spacing: 0) {
            SubjectBanner(subject: subject.name, height: 98, fadeTo: c.paper)
            VStack(alignment: .leading, spacing: 0) {
                Button(action: onOpen) {
                    HStack(spacing: 14) {
                        SubjectIcon(subject: subject.name, size: 21)
                            .foregroundStyle(c.ink)
                            .frame(width: 44, height: 44)
                            .background(c.surface2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(name).font(PPFont.body(17, .semibold)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.8)
                                if !level.isEmpty { LevelTag(level: level) }
                            }
                            Text("\(subject.count.formatted()) question\(subject.count == 1 ? "" : "s")\(subject.triedCount > 0 ? " · \(subject.triedCount) tried" : "")")
                                .font(PPFont.body(13.5))
                                .foregroundStyle(c.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if let m = subject.mastery { V5Ring(value: m / 100, size: 46, line: 4) }
                    }
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens its topics")
                ForEach(Array(units.enumerated()), id: \.offset) { _, unit in
                    unitRow(unit.label.isEmpty ? name : unit.label, unit.topics)
                }
                HStack(spacing: 18) {
                    PPButton("Start \(name)", kind: .primary, trailingIcon: "arrow.right", action: onStart)
                    Button("Browse all \(subject.count)", action: onBrowse).buttonStyle(LinkStyle())
                    Spacer(minLength: 0)
                }
                .padding(.top, 14)
                .padding(.bottom, 18)
            }
            .padding(.horizontal, 20)
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    private func unitRow(_ label: String, _ topics: [DirSubject.Topic]) -> some View {
        let count = topics.reduce(0) { $0 + $1.count }
        let mastery = DirSubject.mastery(of: topics)
        let (code, title) = UnitName.split(label)
        return Button { onUnit(topics.map { $0.name }) } label: {
            HStack(spacing: 10) {
                TopicCover(subject: subject.name, title: title, code: code, tone: BannerArt.tone(subject.name, dark: c.dark))
                    .frame(width: 38, height: 30)
                Text(code.isEmpty ? title : "\(code) · \(title)")
                    .font(PPFont.body(14.5, .medium))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                MasteryTicks(value: mastery)
                    .frame(width: 76)
                Text("\(count)")
                    .font(PPFont.body(13, .medium))
                    .foregroundStyle(c.muted)
                    .frame(minWidth: 24, alignment: .trailing)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(code) \(title): \(Syllabus.bandLabel(mastery)), \(count) questions")
        .accessibilityAddTraits(.isButton)
    }
}

extension DirSubject {
    /// Mastery across some topics, weighted by how many questions were tried in each.
    static func mastery(of topics: [Topic]) -> Double? {
        var sum = 0.0
        var weight = 0
        for t in topics where t.attempted > 0 {
            sum += (t.mastery ?? 0) * Double(t.attempted)
            weight += t.attempted
        }
        return weight > 0 ? sum / Double(weight) : nil
    }
}

/// "Theme A: Space, time and motion" → ("A", "Space, time and motion"), as the website shows units.
enum UnitName {
    static func split(_ label: String) -> (code: String, title: String) {
        let clean = label.trimmingCharacters(in: .whitespaces)
        let pattern = "^(?:(Theme|Topic|Unit|Option|Structure|Reactivity)\\s+)?([A-Z]?\\d{0,2})\\s*[:.·–-]\\s*(.+)$"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = re.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)),
              let codeR = Range(m.range(at: 2), in: clean), let titleR = Range(m.range(at: 3), in: clean) else { return ("", clean) }
        var code = String(clean[codeR])
        if let wordR = Range(m.range(at: 1), in: clean), !code.isEmpty {
            let w = clean[wordR].lowercased()
            if w == "structure" || w == "reactivity" { code = String(w.prefix(1)).uppercased() + code }
        }
        return (code, String(clean[titleR]))
    }
}

/// The website's one green scale for how well something is known: dashed, pale, middle, full.
enum MapScale {
    static func fill(_ band: String, _ c: Palette) -> Color {
        switch band {
        case "weak": return c.ok.blended(over: c.paper, opacity: 0.24)
        case "building": return c.ok.blended(over: c.paper, opacity: 0.6)
        case "strong": return c.ok
        default: return .clear
        }
    }
}

/// One mark of the scale: a small rounded square, dashed when nothing has been tried.
struct MapMark: View {
    @Environment(\.pp) private var c
    let band: String
    var size: CGFloat = 14

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(MapScale.fill(band, c))
            .overlay {
                if band == "none" {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(c.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
            }
            .frame(width: size, height: size)
    }
}

/// "Not started  Weak  Building  Strong".
struct MapLegend: View {
    @Environment(\.pp) private var c
    var ranges = false

    var body: some View {
        FlowLayout(spacing: 14, lineSpacing: 6) {
            ForEach([("none", "Not started", ""), ("weak", "Weak", ", under 50%"), ("building", "Building", ", 50–74%"), ("strong", "Strong", ", 75%+")], id: \.0) { item in
                HStack(spacing: 7) {
                    MapMark(band: item.0)
                    Text(item.1 + (ranges ? item.2 : "")).font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Ten small parts, filled by mastery in the green scale.
struct MasteryTicks: View {
    @Environment(\.pp) private var c
    let value: Double?

    var body: some View {
        let on = Int(((value ?? 0) / 10).rounded())
        let band = Syllabus.band(value)
        HStack(spacing: 1.5) {
            ForEach(0..<10, id: \.self) { i in
                Rectangle().fill(i < max(value == nil ? 0 : 1, on) ? MapScale.fill(band, c) : c.surface2)
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
        .accessibilityHidden(true)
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
            V5BackBar("Questions", onBack: onBack)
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
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(c.muted.opacity(0.7))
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
