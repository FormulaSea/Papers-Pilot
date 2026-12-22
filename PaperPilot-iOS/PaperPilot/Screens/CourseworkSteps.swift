import SwiftUI

/// Coursework checklists, the website's own (13-coursework-steps.js, exported to coursework_steps.json).
/// Ticks and the draft date live in ui_prefs.coursework, so they follow the account.
enum CWSteps {
    struct Step: Identifiable {
        let id: String
        let title: String
        let sub: String
        /// Index of the criterion this step earns marks for.
        let crit: Int?
        let items: [String]
    }

    struct Doc: Identifiable {
        let key: String
        let name: String
        let short: String
        let subject: String
        let facts: String
        let note: String
        let crit: [(name: String, marks: Int)]
        let steps: [Step]
        var id: String { key }
        var count: Int { steps.reduce(0) { $0 + $1.items.count } }
    }

    static let raw: J = {
        guard let url = Bundle.main.url(forResource: "coursework_steps", withExtension: "json"),
              let data = try? Data(contentsOf: url), let obj = try? JSONSerialization.jsonObject(with: data) else { return J(nil) }
        return J(obj)
    }()

    private static let subjects: [(key: String, match: String, scheme: String)] = [
        ("physics", "physics", "sci"), ("chemistry", "chem", "sci"), ("biology", "biolog", "sci"), ("maths", "math", "math"),
        ("economics", "econom", "econ"), ("business", "business", "bus"), ("history", "history", "hist"),
    ]

    private static func doc(key: String, scheme: String, name: String, short: String, subject: String = "") -> Doc {
        let d = raw[scheme]
        let steps = d["steps"].list.map { s -> Step in
            let p = s.list
            return Step(id: p[0].string, title: p[1].string, sub: p[2].string, crit: p[3].exists ? p[3].int : nil, items: p[4].strings)
        }
        return Doc(key: key, name: name, short: short, subject: subject, facts: d["facts"].string, note: d["note"].string,
                   crit: d["crit"].list.map { (name: $0.list[0].string, marks: $0.list[1].int) }, steps: steps)
    }

    static func docs(kind: String, mine: [String]) -> [Doc] {
        if kind == "EE" { return [doc(key: "ee", scheme: "ee", name: "Extended essay", short: "Extended essay")] }
        if kind == "TOK" {
            return [doc(key: "tok_essay", scheme: "tok_essay", name: "TOK essay", short: "Essay"),
                    doc(key: "tok_exh", scheme: "tok_exh", name: "TOK exhibition", short: "Exhibition")]
        }
        let pool = mine.isEmpty ? ["IB Physics", "IB Chemistry", "IB Biology", "IB Mathematics AA", "IB Economics"] : mine
        var out: [Doc] = []
        for s in pool {
            guard let hit = subjects.first(where: { s.lowercased().contains($0.match) }), !out.contains(where: { $0.key == "ia_\(hit.key)" }) else { continue }
            let short = Syllabus.shortSubject(s)
            out.append(doc(key: "ia_\(hit.key)", scheme: hit.scheme, name: hit.key == "maths" ? "Maths exploration" : "\(short) IA", short: short, subject: s))
        }
        return out
    }
}

/// One piece of work: its banner, the draft date, how far you are, and the numbered steps to tick off.
struct CourseworkStepCard: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let doc: CWSteps.Doc
    @State private var openStep: String?
    @State private var dueDraft = Date()

    private var saved: J { app.user?.uiPrefs["coursework"][doc.key] ?? J(nil) }
    private var ticks: Set<String> { Set(saved["done"].strings) }
    private var due: Date? { Dates.parse(saved["due"].string) }

    private func done(_ s: CWSteps.Step) -> Int {
        let t = ticks
        return s.items.indices.filter { t.contains("\(s.id)\($0)") }.count
    }

    private var openID: String {
        openStep ?? doc.steps.first(where: { done($0) < $0.items.count })?.id ?? ""
    }

    private static let iso: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        let total = doc.steps.reduce(0) { $0 + done($1) }
        VStack(alignment: .leading, spacing: 0) {
            if !doc.subject.isEmpty { SubjectBanner(subject: doc.subject, height: 92, fadeTo: c.paper) }
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(doc.name).font(PPFont.display(22, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                    Text(doc.facts).font(PPFont.body(14)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                    if !doc.note.isEmpty { Text(doc.note).font(PPFont.body(13)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true) }
                }
                dueRow
                HStack(spacing: 12) {
                    V5Bar(value: doc.count == 0 ? 0 : Double(total) / Double(doc.count), tint: c.ok, height: 6)
                    Text("\(total) of \(doc.count)").font(PPFont.body(14)).foregroundStyle(c.ink).fixedSize()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Steps done: \(total) of \(doc.count)")
                VStack(spacing: 0) {
                    ForEach(Array(doc.steps.enumerated()), id: \.element.id) { i, s in stepRow(i, s) }
                }
                Text("A guide to the task, not the official text. Your teacher's deadlines and advice come first.")
                    .font(PPFont.body(13.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: doc.subject.isEmpty ? 20 : 12, leading: 18, bottom: 20, trailing: 18))
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .id(doc.key)
    }

    private var dueRow: some View {
        HStack(spacing: 10) {
            Text("Draft due").font(PPFont.body(14.5)).foregroundStyle(c.ink).fixedSize()
            if let d = due {
                DatePicker("", selection: Binding(get: { d }, set: { app.saveCoursework(doc.key, due: Self.iso.string(from: $0)) }), displayedComponents: .date)
                    .labelsHidden()
                    .tint(c.accent)
                // Left out rather than cut off when the text is large.
                ViewThatFits(in: .horizontal) {
                    Text(dueText(d)).font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(1)
                    Color.clear.frame(width: 1, height: 1)
                }
                Spacer(minLength: 0)
                Button { app.saveCoursework(doc.key, due: "") } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(c.muted).frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove the draft date")
            } else {
                PPButton("Set a date", icon: "calendar", height: 42) {
                    let d = Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()
                    app.saveCoursework(doc.key, due: Self.iso.string(from: d))
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func dueText(_ d: Date) -> String {
        let n = Dates.daysUntil(d)
        if n == 0 { return "due today" }
        return n > 0 ? "\(n) day\(n == 1 ? "" : "s") left" : "\(-n) day\(n == -1 ? "" : "s") ago"
    }

    private func stepRow(_ i: Int, _ s: CWSteps.Step) -> some View {
        let n = done(s)
        let full = n == s.items.count
        let open = s.id == openID
        let tint = s.crit.map { CWLook.criterion($0 % 5 + 1, dark: c.dark) } ?? c.muted
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                PPMotion.with(PPMotion.easeInOut, reduced: reduceMotion) { openStep = open ? "" : s.id }
            } label: {
                HStack(alignment: .top, spacing: 14) {
                    ZStack {
                        if full {
                            Circle().fill(c.ok)
                            Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(c.paper)
                        } else {
                            Circle().strokeBorder(s.crit == nil ? c.line2 : tint, lineWidth: 1.5)
                            Text("\(i + 1)").font(PPFont.body(14, .semibold)).foregroundStyle(s.crit == nil ? c.ink : tint)
                        }
                    }
                    .frame(width: 30, height: 30)
                    .padding(.top, 6)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
                        Text(s.sub).font(PPFont.body(14)).foregroundStyle(c.muted)
                        if let k = s.crit, doc.crit.count > 1, k < doc.crit.count {
                            Text(doc.crit[k].name).font(PPFont.body(13.5, .semibold)).foregroundStyle(tint)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Text("\(n) of \(s.items.count)").font(PPFont.body(13.5)).foregroundStyle(c.muted).padding(.top, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open ? "open" : "closed")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(s.items.enumerated()), id: \.offset) { j, text in
                        let key = "\(s.id)\(j)"
                        let on = ticks.contains(key)
                        Button {
                            openStep = s.id
                            app.saveCoursework(doc.key, tick: key, on: !on)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: on ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(on ? tint : c.muted)
                                Text(text)
                                    .font(PPFont.body(15)).foregroundStyle(on ? c.muted : c.ink)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 10)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background((s.crit == nil ? c.surface2 : tint.blended(over: c.paper, opacity: 0.08)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
    }
}
