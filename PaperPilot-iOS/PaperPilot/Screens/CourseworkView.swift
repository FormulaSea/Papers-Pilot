import SwiftUI

// MARK: Library

/// Coursework, as on the website: a checklist for each piece of work, then examiner-marked samples and how it is marked.
struct CourseworkView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @ObservedObject private var store = CourseworkStore.shared

    @State private var kind = "IA"
    @State private var subject = ""
    @State private var grade = ""
    @State private var piece = ""
    @State private var query = ""
    @State private var openSample: CWSample?
    @State private var showReader = false
    @State private var demoOpened = false

    private func filtered(_ d: CWData) -> [CWSample] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return d.samples.filter { s in
            s.kind == kind
                && (subject.isEmpty || s.subject == subject)
                && (grade.isEmpty || s.gradeBand == grade)
                && (q.isEmpty || "\(s.title) \(s.subject) \(s.lede)".lowercased().contains(q))
        }
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                LargeTitle("Coursework") {
                    Button { app.openSettings() } label: { V5Avatar() }.buttonStyle(PressStyle()).accessibilityLabel("Settings")
                }
                ShelfSwitch()
                Segmented(options: [("IA", "IA"), ("EE", "EE"), ("TOK", "TOK")], value: $kind)
                    .frame(maxWidth: layout.wide ? 460 : .infinity, alignment: .leading)
                checklist
                Text("Marked samples")
                    .font(PPFont.display(20, .semibold)).foregroundStyle(c.ink)
                    .padding(.top, 10)
                    .accessibilityAddTraits(.isHeader)
                    .id("samples")
                if let d = store.data {
                    library(d)
                } else {
                    LoadingView()
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, layout.wide ? 20 : 8)
            .padding(.bottom, 28)
            .ppContentWidth()
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.load(force: true) }
        .ppPage(c)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showReader) {
            if let s = openSample, let d = store.data {
                CourseworkReaderView(sample: s, data: d)
            }
        }
        .onChange(of: kind) { _ in
            subject = ""
            grade = ""
        }
        .onReceive(NotificationCenter.default.publisher(for: .ppTabReselected)) { n in
            if (n.object as? Int) == 2 { showReader = false }
        }
        .task {
            await store.load()
            demoJump()
        }
    }

    private func demoJump() {
        guard app.api.demo, !demoOpened, ["cwreader", "cwnotes", "cwcheck"].contains(Launch.screen),
              let first = store.data?.samples.first else { return }
        demoOpened = true
        openSample = first
        showReader = true
    }

    /// The checklist for one piece of work, picked from your subjects.
    @ViewBuilder
    private var checklist: some View {
        let docs = CWSteps.docs(kind: kind, mine: app.user?.subjects.map { $0.subject } ?? [])
        if docs.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(docs) { d in
                        SubjectChip(title: d.short, subject: d.subject, selected: d.key == (docs.first(where: { $0.key == piece }) ?? docs[0]).key) { piece = d.key }
                    }
                }
                .padding(.horizontal, layout.gutter)
                .padding(.vertical, 2)
            }
            .padding(.horizontal, -layout.gutter)
        }
        if let d = docs.first(where: { $0.key == piece }) ?? docs.first {
            CourseworkStepCard(doc: d)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("No checklist for your subjects yet").font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
                Text("There are checklists for the sciences, maths, economics, business management and history.")
                    .font(PPFont.body(14)).foregroundStyle(c.muted)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v5Card(c)
        }
    }

    @ViewBuilder
    private func library(_ d: CWData) -> some View {
        if layout.wide {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) { libraryMain(d) }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                markingGuide(d)
                    .frame(width: layout.extraWide ? 320 : 280)
            }
        } else {
            libraryMain(d)
            markingGuide(d)
        }
    }

    @ViewBuilder
    private func libraryMain(_ d: CWData) -> some View {
        let list = filtered(d)
        let kindSamples = d.samples.filter { $0.kind == kind }
        let subjects = Array(Set(kindSamples.map { $0.subject })).sorted()
        let hasGrades = kindSamples.contains { !$0.grade.isEmpty }
        if d.placeholder {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(c.warn).padding(.top, 1)
                (Text("Placeholder samples. ").bold() + Text(d.notice))
                    .font(PPFont.body(13.5))
                    .foregroundStyle(c.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(c.warnSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
        }
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(c.muted)
                TextField("Search questions, subjects…", text: $query)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
            }
            .ppField(c)
            if hasGrades {
                Menu {
                    ForEach(CWData.gradeOptions(kind), id: \.0) { option in
                        Button {
                            grade = option.0
                        } label: {
                            if grade == option.0 {
                                Label(option.1, systemImage: "checkmark")
                            } else {
                                Text(option.1)
                            }
                        }
                    }
                } label: {
                    ChipLabel(title: grade.isEmpty ? "Grade" : (CWData.gradeOptions(kind).first(where: { $0.0 == grade })?.1 ?? grade), icon: "chevron.down", selected: !grade.isEmpty)
                }
                .accessibilityLabel("Grade filter")
            }
        }
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip("All subjects", selected: subject.isEmpty) { subject = "" }
                ForEach(subjects, id: \.self) { name in
                    Chip(name, selected: subject == name) { subject = name }
                }
            }
            .padding(.vertical, 2)
        }
        MonoLabel("\(list.count) \(list.count == 1 ? "sample" : "samples")")
        if list.isEmpty {
            MessageView(title: "No samples match these filters", message: "Try another subject or grade.", actionLabel: "Clear filters") {
                subject = ""
                grade = ""
                query = ""
            }
        } else {
            let filterKey = [kind, subject, grade, query].joined(separator: "|")
            // Two columns of cards once the main column itself is wide (landscape iPad).
            let columns = layout.extraWide
                ? [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)]
                : [GridItem(.flexible(), alignment: .top)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, s in
                Button {
                    openSample = s
                    showReader = true
                } label: {
                    CWCard(sample: s, data: d)
                }
                .buttonStyle(PressStyle())
                .staggerIn(index, key: "cw|" + filterKey)
            }
            }
        }
    }

    private func markingGuide(_ d: CWData) -> some View {
        let defaults: [String] = kind == "EE" ? ["ee"] : (kind == "TOK" ? ["tok_essay", "tok_exh"] : ["sci", "math"])
        var keys = defaults
        for s in d.samples where s.kind == kind && !keys.contains(s.scheme) && d.schemes[s.scheme] != nil {
            keys.append(s.scheme)
        }
        return VStack(alignment: .leading, spacing: 12) {
            PPCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("How it\u{2019}s marked").font(PPFont.display(16, .semibold)).foregroundStyle(c.ink)
                    ForEach(keys, id: \.self) { key in
                        if let sch = d.schemes[key] {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    MonoLabel(sch.label)
                                    Spacer()
                                    MonoLabel("\(sch.max) marks")
                                }
                                ForEach(sch.criteria) { crit in
                                    HStack(spacing: 8) {
                                        Circle().fill(CWLook.criterion(crit.colour, dark: c.dark)).frame(width: 8, height: 8)
                                        Text(crit.name).font(PPFont.body(13.5)).foregroundStyle(c.ink2)
                                        Spacer()
                                        Text("\(crit.max)").font(PPFont.mono(12)).foregroundStyle(c.muted)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                    Text((kind == "EE" || kind == "TOK") ? "Marks become a grade from A to E. Boundaries are set each session." : "Marks become a grade from 1 to 7. Boundaries are set each session.")
                        .font(PPFont.body(12.5))
                        .foregroundStyle(c.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            PPCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Using a sample").font(PPFont.display(16, .semibold)).foregroundStyle(c.ink)
                    ForEach(Array(["Read the examiner's summary first.", "Filter by one criterion and follow its notes.", "Switch on Use as checklist and tick it off against your own draft."].enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(i + 1).").font(PPFont.mono(12, .semibold)).foregroundStyle(c.accent)
                            Text(step).font(PPFont.body(13.5)).foregroundStyle(c.ink2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.shield").foregroundStyle(c.muted)
                Text("Samples show how marks are awarded. Don't reuse their wording or structure: your coursework must be your own.")
                    .font(PPFont.body(12.5))
                    .foregroundStyle(c.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 2)
        }
        .padding(.top, layout.wide ? 0 : 8)
    }
}

// MARK: Pieces

/// The round grade stamp, pressed onto the sample.
struct CWStamp: View {
    @Environment(\.pp) private var c
    let sample: CWSample
    var size: CGFloat = 56

    var body: some View {
        let pen = sample.isLearnFrom ? c.warn : CWLook.pen(dark: c.dark)
        let small = size * 0.115
        VStack(spacing: 0) {
            Text("\(sample.kind) GRADE")
                .font(.custom("JetBrainsMono-SemiBold", fixedSize: small))
            Text(sample.grade)
                .font(.custom("InterTight-Bold", fixedSize: size * 0.4))
                .padding(.vertical, -size * 0.02)
            Text(sample.session.uppercased())
                .font(.custom("JetBrainsMono-SemiBold", fixedSize: small))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(pen)
        .frame(width: size * 0.82)
        .frame(width: size, height: size)
        .background(Circle().fill(c.paper.opacity(0.88)))
        .overlay(Circle().strokeBorder(pen, lineWidth: 2))
        .overlay(Circle().inset(by: 4).strokeBorder(pen.opacity(0.7), lineWidth: 1))
        .rotationEffect(.degrees(-9))
        .accessibilityHidden(true)
    }
}

/// Marks per criterion as one segmented bar.
struct CWBars: View {
    @Environment(\.pp) private var c
    let sample: CWSample
    let scheme: CWScheme

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 3
            let total = CGFloat(max(1, scheme.criteria.reduce(0) { $0 + $1.max }))
            let usable = geo.size.width - gap * CGFloat(max(0, scheme.criteria.count - 1))
            HStack(spacing: gap) {
                ForEach(scheme.criteria) { crit in
                    let v = CGFloat(sample.scores[crit.k] ?? 0)
                    let w = usable * CGFloat(crit.max) / total
                    ZStack(alignment: .leading) {
                        Capsule().fill(c.surface2)
                        Capsule()
                            .fill(CWLook.criterion(crit.colour, dark: c.dark))
                            .frame(width: crit.max > 0 ? w * v / CGFloat(crit.max) : 0)
                    }
                    .frame(width: w)
                }
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(scheme.criteria.map { "\($0.name) \(sample.scores[$0.k] ?? 0) of \($0.max)" }.joined(separator: ", "))
    }
}

struct CWTag: View {
    @Environment(\.pp) private var c
    let learn: Bool

    var body: some View {
        Text(learn ? "LEARN FROM" : "EXEMPLAR")
            .font(PPFont.mono(10, .semibold))
            .foregroundStyle(learn ? c.warn.blended(over: c.ink, opacity: 0.74) : c.ok.blended(over: c.ink, opacity: 0.78))
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(learn ? c.warnSoft : c.okSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// A sample in the library: a miniature of the marked page, and its marks.
struct CWCard: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    let sample: CWSample
    let data: CWData

    var body: some View {
        let sch = data.scheme(sample)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 14) {
                thumb
                VStack(alignment: .leading, spacing: 6) {
                    Text([sample.subject, sample.kind, sample.session].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(PPFont.mono(11))
                        .foregroundStyle(c.muted)
                        .lineLimit(2)
                    Text(sample.title)
                        .font(PPFont.body(15, .semibold))
                        .foregroundStyle(c.ink)
                        .multilineTextAlignment(.leading)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        CWTag(learn: sample.isLearnFrom)
                        if sample.official {
                            Text("Official IB sample")
                                .font(PPFont.mono(10, .semibold))
                                .foregroundStyle(c.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(c.accentSoft, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                    }
                }
            }
            Text(sample.lede)
                .font(PPFont.body(13.5))
                .foregroundStyle(c.muted)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            CWBars(sample: sample, scheme: sch)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                (Text("\(sample.total)").font(PPFont.display(17, .semibold)) + Text("/\(sch.max)").font(PPFont.body(12)))
                    .foregroundStyle(c.ink)
                Text("\(sample.notes.count) \(sample.notes.count == 1 ? "note" : "notes") · \(sample.words.formatted()) words")
                    .font(PPFont.body(12.5))
                    .foregroundStyle(c.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sample.title). \(sample.subject) \(sample.kindLabel)\(sample.session.isEmpty ? "" : ", \(sample.session)")\(sample.grade.isEmpty ? "" : ", grade \(sample.grade)"), \(sample.total) of \(sch.max) marks, \(sample.isLearnFrom ? "learn from" : "exemplar"). \(sample.notes.count) examiner notes.")
        .accessibilityAddTraits(.isButton)
    }

    private var thumb: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(CWLook.paper(c, theme: app.theme))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                GeometryReader { geo in
                    ForEach(Array(sample.notes.prefix(6).enumerated()), id: \.offset) { i, note in
                        let crit = data.criterion(sample, note.crit)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(CWLook.criterion(crit.colour, dark: c.dark).opacity(0.35))
                            .frame(width: geo.size.width * CGFloat(42 + (i * 23) % 40) / 100 * 0.84, height: 5)
                            .offset(x: geo.size.width * 0.08, y: geo.size.height * CGFloat(18 + i * 13) / 100)
                    }
                }
            }
            .frame(width: 70, height: 100)
            .padding(.trailing, 8)
            if !sample.grade.isEmpty {
                CWStamp(sample: sample, size: 48)
                    .offset(x: 2, y: -4)
            }
        }
        .frame(width: 78, height: 104)
    }
}

// MARK: Reader

/// One sample with the examiner's highlights and notes.
struct CourseworkReaderView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var store = CourseworkStore.shared
    let sample: CWSample
    let data: CWData

    @State private var crit = ""
    @State private var impact = ""
    @State private var active = 1
    @State private var checklist = false
    @State private var showNotes = false
    @State private var stamped = false
    @State private var scrollTarget: String?

    private var visible: [Int] {
        sample.notes.filter { n in
            (crit.isEmpty || n.crit == crit) && (impact.isEmpty || (impact == "lost") == n.lost)
        }
        .map { $0.n }
    }

    /// The marks, the filters, the summary and the annotated text.
    private var mainColumn: some View {
        let sch = data.scheme(sample)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    scoreCard(sch)
                    criteriaFilter(sch)
                    Segmented(options: [("", "All"), ("earned", "Earned"), ("lost", "Lost")], value: $impact)
                        .frame(maxWidth: layout.wide ? 420 : .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 6) {
                        MonoLabel("Examiner's summary")
                        Text(sample.summary)
                            .font(PPFont.body(15))
                            .foregroundStyle(c.ink2)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    paper
                }
                .padding(.horizontal, layout.gutter)
                .padding(.top, layout.wide ? 16 : 8)
                .padding(.bottom, layout.wide ? 32 : 96)
                .ppContentWidth(wide: 860)
            }
            .onChange(of: scrollTarget) { target in
                guard let id = target else { return }
                PPMotion.with(PPMotion.easeInOut, reduced: reduceMotion) { proxy.scrollTo(id, anchor: .center) }
                scrollTarget = nil
            }
        }
    }

    /// On an iPad the examiner's notes (or the checklist) sit in a column beside the text.
    private var sideRail: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(checklist ? "Checklist for your draft" : "Examiner notes")
                    .font(PPFont.display(16, .semibold))
                    .foregroundStyle(c.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !checklist && visible.count > 1 {
                    Button { step(-1) } label: {
                        Image(systemName: "chevron.left").frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("Previous note")
                    Text("\((visible.firstIndex(of: active) ?? 0) + 1) / \(visible.count)")
                        .font(PPFont.mono(12))
                        .foregroundStyle(c.muted)
                    Button { step(1) } label: {
                        Image(systemName: "chevron.right").frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("Next note")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .overlay(alignment: .bottom) { Rectangle().fill(c.line).frame(height: 1) }
            CWRailList(sample: sample, data: data, visible: visible, checklist: checklist, active: $active) { n in
                active = n
                scrollTarget = paragraphID(for: n)
            }
        }
        .background(c.surface2.opacity(0.5))
        .overlay(alignment: .leading) { Rectangle().fill(c.line).frame(width: 1) }
    }

    private func step(_ d: Int) {
        guard !visible.isEmpty else { return }
        let i = visible.firstIndex(of: active) ?? 0
        let next = visible[(i + d + visible.count) % visible.count]
        active = next
        scrollTarget = paragraphID(for: next)
    }

    var body: some View {
        Group {
            if layout.wide {
                HStack(spacing: 0) {
                    mainColumn.frame(maxWidth: .infinity)
                    sideRail.frame(width: layout.extraWide ? 380 : 320)
                }
            } else {
                mainColumn
                    .overlay(alignment: .bottom) {
                        PPButton(checklist ? "Checklist for your draft" : "Examiner notes (\(sample.notes.count))", kind: .primary, icon: checklist ? "checklist" : "text.bubble") {
                            showNotes = true
                        }
                        .ppFloatShadow()
                        .padding(.bottom, 14)
                    }
            }
        }
        .ppPage(c)
        .navigationTitle("\(sample.subject) · \(sample.kind)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    checklist.toggle()
                    if checklist && !layout.wide { showNotes = true }
                } label: {
                    Image(systemName: checklist ? "checklist.checked" : "checklist")
                }
                .accessibilityLabel(checklist ? "Show examiner notes" : "Use as checklist")
            }
        }
        .sheet(isPresented: Binding(get: { showNotes && !layout.wide }, set: { showNotes = $0 })) {
            CWNotesSheet(
                sample: sample, data: data, visible: visible, checklist: checklist, active: $active,
                onPick: { n in
                    active = n
                    scrollTarget = paragraphID(for: n)
                }
            )
            .environmentObject(app)
            .environment(\.pp, c)
            .presentationDetents([.fraction(0.45), .large])
        }
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "ppnote", let n = Int(url.host ?? "") {
                focus(n)
                return .handled
            }
            return .systemAction
        })
        .onAppear {
            active = sample.notes.first?.n ?? 1
            if app.api.demo {
                if Launch.screen == "cwnotes" { showNotes = true }
                if Launch.screen == "cwcheck" {
                    checklist = true
                    showNotes = true
                }
            }
            PPMotion.with(PPMotion.spring.delay(0.16), reduced: reduceMotion) { stamped = true }
        }
        .onChange(of: crit) { _ in keepActiveVisible() }
        .onChange(of: impact) { _ in keepActiveVisible() }
    }

    private func keepActiveVisible() {
        if let first = visible.first, !visible.contains(active) { active = first }
    }

    /// A pin in the text: show its note, clearing filters that would hide it.
    private func focus(_ n: Int) {
        if checklist { checklist = false }
        if !visible.contains(n) {
            crit = ""
            impact = ""
        }
        active = n
        if layout.wide {
            scrollTarget = paragraphID(for: n)
        } else {
            showNotes = true
        }
    }

    private func paragraphID(for n: Int) -> String? {
        for (si, section) in sample.body.enumerated() {
            for (pi, p) in section.paragraphs.enumerated() where p.contains("[[\(n)|") {
                return "p-\(si)-\(pi)"
            }
        }
        return nil
    }

    // MARK: Parts

    private func scoreCard(_ sch: CWScheme) -> some View {
        HStack(spacing: 16) {
            if !sample.grade.isEmpty {
                CWStamp(sample: sample, size: 76)
                    .scaleEffect(stamped ? 1 : 1.5)
                    .rotationEffect(.degrees(stamped ? 0 : -5))
                    .opacity(stamped ? 1 : 0)
            }
            VStack(alignment: .leading, spacing: 4) {
                (Text("\(sample.total)").font(PPFont.display(30, .semibold)) + Text("/\(sch.max)").font(PPFont.body(15)))
                    .foregroundStyle(c.ink)
                Text(sch.label).font(PPFont.body(13.5)).foregroundStyle(c.muted)
                HStack(spacing: 6) {
                    CWTag(learn: sample.isLearnFrom)
                    if sample.official {
                        Text("OFFICIAL IB")
                            .font(PPFont.mono(10, .semibold))
                            .foregroundStyle(c.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(c.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    if data.placeholder {
                        Text("PLACEHOLDER")
                            .font(PPFont.mono(10, .semibold))
                            .foregroundStyle(c.muted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(c.line2, lineWidth: 1))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(c.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sample.grade.isEmpty ? "" : "Grade \(sample.grade), ")\(sample.total) of \(sch.max) marks, \(sch.label)\(sample.session.isEmpty ? "" : ", \(sample.session)"). \(sample.isLearnFrom ? "Learn from" : "Exemplar").")
    }

    private func criteriaFilter(_ sch: CWScheme) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                critButton(key: "", name: "All criteria", score: "\(sample.notes.count)", suffix: sample.notes.count == 1 ? " note" : " notes", colour: c.ink2, fraction: nil, count: nil)
                ForEach(sch.criteria) { k in
                    let v = sample.scores[k.k] ?? 0
                    critButton(
                        key: k.k, name: k.name, score: "\(v)", suffix: "/\(k.max)",
                        colour: CWLook.criterion(k.colour, dark: c.dark),
                        fraction: k.max > 0 ? Double(v) / Double(k.max) : 0,
                        count: sample.notes.filter { $0.crit == k.k }.count
                    )
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func critButton(key: String, name: String, score: String, suffix: String, colour: Color, fraction: Double?, count: Int?) -> some View {
        let on = crit == key
        return Button {
            PPMotion.with(PPMotion.medium, reduced: reduceMotion) { crit = (crit == key && !key.isEmpty) ? "" : key }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if fraction != nil { Circle().fill(colour).frame(width: 8, height: 8) }
                    Text(name)
                        .font(PPFont.body(13, .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                (Text(score).font(PPFont.body(14, .semibold)) + Text(suffix).font(PPFont.body(11.5)))
                    .foregroundStyle(c.ink2)
                if let f = fraction {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(c.surface2)
                            Capsule().fill(colour).frame(width: geo.size.width * CGFloat(f))
                        }
                    }
                    .frame(height: 4)
                }
                if let n = count {
                    Text("\(n) \(n == 1 ? "note" : "notes")").font(PPFont.body(11.5)).foregroundStyle(c.muted)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(width: 150, alignment: .topLeading)
            .frame(minHeight: 44, alignment: .topLeading)
            .background(on ? colour.opacity(0.1) : c.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(on ? colour : c.line, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var paper: some View {
        let sheet = CWLook.paper(c, theme: app.theme)
        return VStack(alignment: .leading, spacing: 12) {
            MonoLabel("Research question · excerpt")
            Text(sample.title)
                .font(PPFont.serif(20, .semibold))
                .foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(sample.body.enumerated()), id: \.offset) { si, section in
                Text(section.heading)
                    .font(PPFont.body(15, .semibold))
                    .foregroundStyle(c.ink)
                    .padding(.top, 6)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(section.paragraphs.enumerated()), id: \.offset) { pi, p in
                    Text(attributed(p))
                        .font(PPFont.serif(16.5))
                        .lineSpacing(5)
                        .tint(c.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .id("p-\(si)-\(pi)")
                }
            }
            Text("\(sample.words.formatted()) words in the full piece · excerpt shown")
                .font(PPFont.mono(11))
                .foregroundStyle(c.muted)
                .padding(.top, 6)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(sheet, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    /// Paragraph text with the examiner's highlights and numbered pins. Pins and highlights
    /// are links that open the note; highlights outside the current filter fade back.
    private func attributed(_ text: String) -> AttributedString {
        var out = AttributedString()
        var rest = Substring(text)
        let vis = Set(visible)
        while let open = rest.range(of: "[[") {
            out += plain(String(rest[rest.startIndex..<open.lowerBound]))
            let after = rest[open.upperBound...]
            guard let bar = after.firstIndex(of: "|"), let close = after.range(of: "]]"), bar < close.lowerBound,
                  let n = Int(after[after.startIndex..<bar]) else {
                out += plain(String(rest[open.lowerBound...]))
                return out
            }
            let body = String(after[after.index(after: bar)..<close.lowerBound])
            let note = sample.notes.first(where: { $0.n == n })
            let colour = CWLook.criterion(note.map { data.criterion(sample, $0.crit).colour } ?? 1, dark: c.dark)
            let shown = vis.contains(n)
            let on = shown && n == active
            var mark = AttributedString(body)
            mark.foregroundColor = shown ? c.ink : c.ink.opacity(0.45)
            if shown {
                mark.backgroundColor = colour.opacity(on ? 0.32 : (note?.lost == true ? 0.13 : 0.2))
            }
            mark.link = URL(string: "ppnote://\(n)")
            out += mark
            var pin = AttributedString("\u{2009}\(n)\(note?.lost == true ? "−" : "+")\u{2009}")
            pin.font = PPFont.body(11.5, .bold)
            pin.backgroundColor = shown ? colour.opacity(on ? 0.6 : 0.35) : c.line2
            pin.link = URL(string: "ppnote://\(n)")
            out += AttributedString(" ") + pin
            rest = after[close.upperBound...]
        }
        out += plain(String(rest))
        return out
    }

    private func plain(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        a.foregroundColor = c.ink
        return a
    }
}

/// The examiner's notes for a sample, or the checklist made from them, as a sheet (phones).
struct CWNotesSheet: View {
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss
    let sample: CWSample
    let data: CWData
    let visible: [Int]
    let checklist: Bool
    @Binding var active: Int
    let onPick: (Int) -> Void

    var body: some View {
        NavigationStack {
            CWRailList(sample: sample, data: data, visible: visible, checklist: checklist, active: $active, onPick: onPick)
                .background(c.bg.ignoresSafeArea())
                .navigationTitle(checklist ? "Checklist for your draft" : "Examiner notes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                    if !checklist && visible.count > 1 {
                        ToolbarItemGroup(placement: .bottomBar) {
                            Button {
                                step(-1)
                            } label: {
                                Label("Previous note", systemImage: "chevron.left")
                            }
                            Spacer()
                            Text(visible.isEmpty ? "0 / 0" : "\((visible.firstIndex(of: active) ?? 0) + 1) / \(visible.count)")
                                .font(PPFont.mono(12))
                                .foregroundStyle(c.muted)
                            Spacer()
                            Button {
                                step(1)
                            } label: {
                                Label("Next note", systemImage: "chevron.right")
                            }
                        }
                    }
                }
        }
    }

    private func step(_ d: Int) {
        guard !visible.isEmpty else { return }
        let i = visible.firstIndex(of: active) ?? 0
        let next = visible[(i + d + visible.count) % visible.count]
        onPick(next)
    }
}

/// The list of examiner notes, or the checklist, that the sheet and the iPad column share.
struct CWRailList: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var store = CourseworkStore.shared
    let sample: CWSample
    let data: CWData
    let visible: [Int]
    let checklist: Bool
    @Binding var active: Int
    let onPick: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if checklist {
                        checklistView
                    } else {
                        notesView
                    }
                }
                .padding(16)
            }
            .onAppear {
                if !checklist { proxy.scrollTo("n-\(active)", anchor: .top) }
            }
            .onChange(of: active) { n in
                PPMotion.with(PPMotion.easeInOut, reduced: reduceMotion) { proxy.scrollTo("n-\(n)", anchor: .top) }
            }
        }
    }

    @ViewBuilder
    private var notesView: some View {
        let notes = sample.notes.filter { visible.contains($0.n) }
        if notes.isEmpty {
            Text("No notes for this filter.").font(PPFont.body(14)).foregroundStyle(c.muted)
        }
        let holistic = data.scheme(sample).criteria.count <= 1
        ForEach(notes) { note in
            let crit = data.criterion(sample, note.crit)
            let colour = CWLook.criterion(crit.colour, dark: c.dark)
            let on = note.n == active
            let badgeText = holistic ? (note.lost ? "− Weakness" : "+ Strength") : (note.lost ? "− Mark lost" : "+ Mark earned")
            Button {
                onPick(note.n)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("\(note.n)")
                            .font(PPFont.body(12, .bold))
                            .foregroundStyle(c.ink)
                            .frame(minWidth: 22, minHeight: 22)
                            .background(colour.opacity(0.35), in: Capsule())
                        Text(note.src == "on-script annotation" ? "Margin comment" : crit.name).font(PPFont.body(12.5, .semibold)).foregroundStyle(colour).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(badgeText)
                            .font(PPFont.mono(10.5, .semibold))
                            .foregroundStyle(note.lost ? c.bad : c.ok)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(note.lost ? c.badSoft : c.okSoft, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    Text(note.title).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink).multilineTextAlignment(.leading)
                    Text(note.text).font(PPFont.body(14)).foregroundStyle(c.ink2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .leading) {
                    Rectangle().fill(colour).frame(width: 3).padding(.vertical, 10)
                }
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? colour : c.line, lineWidth: on ? 1.5 : 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .id("n-\(note.n)")
            .accessibilityLabel("Note \(note.n), \(crit.name), \(note.lost ? "mark lost" : "mark earned"). \(note.title). \(note.text)")
            .accessibilityHint("Shows it in the text")
        }
    }

    @ViewBuilder
    private var checklistView: some View {
        let ticks = store.checks()
        let done = sample.notes.filter { ticks.contains("\(sample.id):\($0.n)") }.count
        Text("\(done) of \(sample.notes.count) checked against your draft")
            .font(PPFont.body(13.5))
            .foregroundStyle(c.muted)
        ForEach(data.scheme(sample).criteria) { crit in
            let notes = sample.notes.filter { $0.crit == crit.k }
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Circle().fill(CWLook.criterion(crit.colour, dark: c.dark)).frame(width: 8, height: 8)
                        Text(crit.name).font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                    }
                    if !crit.hint.isEmpty {
                        Text(crit.hint).font(PPFont.body(12.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(notes) { note in
                        let key = "\(sample.id):\(note.n)"
                        let on = ticks.contains(key)
                        Button {
                            store.setCheck(key, !on)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: on ? "checkmark.square.fill" : "square")
                                    .font(.title3)
                                    .foregroundStyle(on ? c.accent : c.line2)
                                Text(note.lost ? "Avoid: \(note.title)" : "Do: \(note.title)")
                                    .font(PPFont.body(14.5))
                                    .foregroundStyle(on ? c.muted : c.ink)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            }
        }
        Text("Ticks are kept on this \(PPDevice.noun).").font(PPFont.body(12)).foregroundStyle(c.muted)
    }
}
