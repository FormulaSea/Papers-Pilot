import SwiftUI

private struct UnitShelf: Identifiable {
    let id: String
    let unit: String
    let notes: [Note]
}

private struct SubjectShelf: Identifiable {
    let id: String
    let subject: String
    let units: [UnitShelf]
}

/// The revision notes shelf, grouped by subject and unit, with where you left off.
struct NotesView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout

    @State private var notes: [Note] = []
    @State private var loading = true
    @State private var error: String?
    @State private var subject = ""
    @State private var mySubjectsOnly = true
    @State private var reading: Note?
    @State private var showReader = false
    @State private var demoOpened = false
    @State private var saved: Set<Int> = []
    @State private var downloading = ""
    @State private var downloadDone = 0
    @State private var downloadTotal = 0
    @State private var query = ""
    /// Mastery per note, keyed by subject and syllabus code, from /api/analytics.
    @State private var mastery: [String: Double] = [:]

    private func refreshSaved() {
        saved = Set(notes.filter { Offline.shared.hasNotePDF($0.id, expectedSHA256: $0.pdfSHA256) }.map { $0.id })
    }

    /// Saves every note of a subject on the phone, one at a time.
    private func download(_ subject: String) async {
        if !downloading.isEmpty { return }
        let wanted = visibleNotes.filter { Syllabus.sameSubject($0.subject, subject) && $0.hasPDF && !saved.contains($0.id) }
        if wanted.isEmpty {
            app.show("These notes are already saved on this \(PPDevice.noun).")
            return
        }
        downloading = subject
        downloadDone = 0
        downloadTotal = wanted.count
        var failed = 0
        for note in wanted {
            if Task.isCancelled { break }
            do {
                _ = try await app.api.notePDF(id: note.id, expectedSHA256: note.pdfSHA256)
                saved.insert(note.id)
            } catch {
                failed += 1
                if let e = error as? APIError, e.offline { break }
            }
            downloadDone += 1
        }
        downloading = ""
        app.show(failed == 0 ? "Saved \(wanted.count) notes for offline reading" : "Some notes couldn't be saved. Try again when you're online.")
    }

    /// Notes strictly filtered to the student's enrolled subjects & level when "My subjects" is active,
    /// deduplicating SL/HL sibling notes so HL students see one clean entry per topic.
    private var visibleNotes: [Note] {
        let prefs = app.user?.subjects ?? []
        var filtered: [Note]
        if mySubjectsOnly && !prefs.isEmpty {
            filtered = notes.filter { note in
                guard let matchedPref = prefs.first(where: { Syllabus.sameSubject($0.subject, note.subject) }) else {
                    return false
                }
                if matchedPref.level.uppercased() == "SL" && note.isHLOnly {
                    return false
                }
                return true
            }
        } else {
            filtered = notes
        }
        // Collapse duplicate SL/HL copies of the exact same note title within a subject (prefer HL for HL students)
        var byKey: [String: Note] = [:]
        var orderedKeys: [String] = []
        for note in filtered {
            let cleanTitle = note.title
                .replacingOccurrences(of: "\\s*\\[(?:SL|HL|AHL)\\]\\s*$", with: "", options: [.regularExpression, .caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let key = "\(Syllabus.canonicalSubjectKey(note.subject))::\(note.unit.lowercased())::\(cleanTitle)"
            if let existing = byKey[key] {
                if !existing.isHLOnly && note.isHLOnly {
                    byKey[key] = note
                }
            } else {
                byKey[key] = note
                orderedKeys.append(key)
            }
        }
        return orderedKeys.compactMap { byKey[$0] }
    }

    private var subjects: [String] {
        let raw = visibleNotes.map { $0.subject }.filter { !$0.isEmpty }
        return Syllabus.deduplicatedSubjects(raw).sorted { Syllabus.shortSubject($0) < Syllabus.shortSubject($1) }
    }

    private var shelves: [SubjectShelf] {
        var out: [SubjectShelf] = []
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let pool = q.isEmpty ? visibleNotes : visibleNotes.filter {
            "\($0.code) \($0.title) \($0.unit)".lowercased().contains(q)
        }
        for name in subjects where subject.isEmpty || Syllabus.sameSubject(subject, name) {
            let mine = pool.filter { Syllabus.sameSubject($0.subject, name) }
            var unitNames: [String] = []
            var order: [String: Int] = [:]
            for n in mine {
                if order[n.unit] == nil {
                    unitNames.append(n.unit)
                    order[n.unit] = n.unitOrder
                } else {
                    order[n.unit] = min(order[n.unit] ?? n.unitOrder, n.unitOrder)
                }
            }
            unitNames.sort { (order[$0] ?? 999, $0) < (order[$1] ?? 999, $1) }
            var units: [UnitShelf] = []
            for u in unitNames {
                let rows = mine.filter { $0.unit == u }.sorted { a, b in
                    if a.code != b.code { return Syllabus.compareCode(a.code, b.code) }
                    return a.title.localizedStandardCompare(b.title) == .orderedAscending
                }
                units.append(UnitShelf(id: name + "|" + u, unit: u, notes: rows))
            }
            if !units.isEmpty { out.append(SubjectShelf(id: name, subject: name, units: units)) }
        }
        return out
    }

    private func readState(_ note: Note) -> J {
        if let local = app.noteReads[note.id] { return J(local) }
        return note.read
    }

    /// The unfinished note opened most recently.
    private var resume: Note? {
        var best: Note?
        var bestDate = Date.distantPast
        for n in visibleNotes where n.hasPDF {
            let r = readState(n)
            let last = r["last_page"].int
            let reached = max(r["max_page"].int, last)
            let total = max(r["page_count"].int, n.pageCount)
            if last < 1 || (total > 0 && reached >= total) { continue }
            guard let opened = Dates.parse(r["opened_at"].string) else { continue }
            if opened > bestDate {
                bestDate = opened
                best = n
            }
        }
        return best
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header
                if loading && notes.isEmpty {
                    LoadingView()
                } else if let error = error, notes.isEmpty {
                    MessageView(title: "Couldn't load notes", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                } else if visibleNotes.isEmpty {
                    MessageView(
                        title: "No notes for these subjects",
                        message: mySubjectsOnly && app.hasSubjects ? "Switch to All IB to browse the full library." : "Notes for your subjects will appear here.",
                        actionLabel: mySubjectsOnly && app.hasSubjects ? "Show all IB" : nil,
                        action: mySubjectsOnly && app.hasSubjects ? { mySubjectsOnly = false } : nil
                    )
                } else {
                    searchField
                    subjectChips
                    if query.isEmpty { shelfTop }
                    legend
                    ForEach(shelves) { shelf in
                        shelfView(shelf)
                    }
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
        .navigationDestination(isPresented: $showReader) {
            if let n = reading {
                NoteReaderView(note: n, startPage: startPage(n))
            }
        }
        .task {
            if notes.isEmpty { await load() }
            takeSubject()
            demoJump()
        }
        .onChange(of: app.notesSubject) { _ in takeSubject() }
        .onChange(of: showReader) { open in
            if !open { refreshSaved() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ppTabReselected)) { n in
            if (n.object as? Int) == 2 { showReader = false }
        }
    }

    private func takeSubject() {
        guard let s = app.notesSubject else { return }
        app.notesSubject = nil
        if let hit = subjects.first(where: { Syllabus.sameSubject($0, s) }) {
            subject = hit
            return
        }
        // If the requested subject isn't in My subjects, expand to All IB and select it if present.
        if mySubjectsOnly {
            mySubjectsOnly = false
            let allSubjects = Syllabus.deduplicatedSubjects(notes.map { $0.subject }.filter { !$0.isEmpty })
            if let hit = allSubjects.first(where: { Syllabus.sameSubject($0, s) }) {
                subject = hit
                return
            }
        }
        subject = ""
    }

    private func demoJump() {
        if !app.api.demo || demoOpened || !["reader", "ink"].contains(Launch.screen) { return }
        if let first = notes.first(where: { $0.hasPDF }) {
            demoOpened = true
            open(first)
        }
    }

    private func load() async {
        do {
            let d = try await app.api.get("/api/notes", query: ["source": "library"])
            notes = d["notes"].list.map { Note($0) }
            error = nil
            refreshSaved()
            if let a = try? await app.api.get("/api/analytics", query: ["my_subjects_only": "false"]) {
                var m: [String: Double] = [:]
                for row in a["analytics"].list where row["attempted"].int > 0 {
                    let subj = row["subject_name"].string(row["subject"].string)
                    let code = row["syllabus_code"].string(Syllabus.code(row["topic"].string))
                    if code.isEmpty { continue }
                    m[Syllabus.canonicalSubjectKey(subj) + "|" + code.uppercased()] = row["mastery_pct"].double
                }
                mastery = m
            }
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func startPage(_ note: Note) -> Int {
        let r = readState(note)
        let last = r["last_page"].int
        let total = max(r["page_count"].int, note.pageCount)
        if last < 1 || (total > 0 && last >= total) { return 1 }
        return last
    }

    private func open(_ note: Note) {
        if !note.hasPDF {
            app.show("This note isn't ready yet.")
            return
        }
        reading = note
        showReader = true
    }

    // MARK: Parts

    // MARK: Header

    private var openedCount: Int {
        visibleNotes.filter { isOpened($0) }.count
    }

    private func isOpened(_ n: Note) -> Bool {
        let r = readState(n)
        return r["last_page"].int > 0 || !r["opened_at"].string.isEmpty
    }

    private var shelfTitle: String {
        if !subject.isEmpty { return "\(Syllabus.shortSubject(subject)) shelf" }
        return mySubjectsOnly && app.hasSubjects ? "Your shelf" : "IB shelf"
    }

    private var header: some View {
        let focus = subject.isEmpty ? (mySubjectsOnly && app.hasSubjects ? "Your shelf" : "IB shelf") : "Your \(Syllabus.shortSubject(subject)) shelf"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 10) {
                Text((notes.isEmpty ? "Revision notes" : "\(focus) · \(visibleNotes.count) notebooks").uppercased())
                    .font(PPFont.mono(10.5, .medium))
                    .tracking(0.8)
                    .foregroundStyle(c.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                ShelfSwitch()
            }
            Text("Revision notes")
                .font(PPFont.display(layout.wide ? 34 : 31, .bold))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The website's shelf top: the subject's banner behind a short summary, then
    /// "Pick up where you left off" and "Read next" on top of it.
    private var shelfTop: some View {
        let focus = subject.isEmpty ? (shelves.first?.subject ?? "") : subject
        let list = focus.isEmpty ? visibleNotes : visibleNotes.filter { Syllabus.sameSubject($0.subject, focus) }
        let read = list.filter { isOpened($0) }.count
        let partial = list.filter { n in
            let r = readState(n)
            let total = max(r["page_count"].int, n.pageCount)
            let last = r["last_page"].int
            return last > 0 && (total == 0 || max(r["max_page"].int, last) < total)
        }.count
        let level = app.user?.subjects.first(where: { Syllabus.sameSubject($0.subject, focus) })?.level ?? ""
        let tone = BannerArt.tone(focus, dark: c.dark)
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: Syllabus.symbol(focus)).font(.system(size: 17, weight: .semibold)).foregroundStyle(tone)
                    Text(focus.isEmpty ? "Your shelf" : Syllabus.shortSubject(focus)).font(PPFont.display(20, .bold)).foregroundStyle(c.ink).lineLimit(1)
                    if !level.isEmpty { LevelTag(level: level) }
                    Spacer(minLength: 0)
                }
                Text("\(read) of \(list.count) read\(partial > 0 ? " · \(partial) in progress" : "")")
                    .font(PPFont.body(13))
                    .foregroundStyle(c.muted)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(c.line)
                        Capsule().fill(tone).frame(width: g.size.width * CGFloat(list.isEmpty ? 0 : Double(read) / Double(list.count)))
                    }
                }
                .frame(height: 5)
            }
            .padding(14)
            .background(c.paper.opacity(0.92), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if let n = resume { resumeCard(n) }
            readNext
        }
        .padding(12)
        .background(alignment: .top) {
            SubjectBanner(subject: focus.isEmpty ? "default" : focus, height: 170)
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(c.muted)
            TextField("Search notes", text: $query)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(c.muted).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .ppField(c)
    }

    private var subjectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if app.hasSubjects {
                    Chip("My subjects", selected: mySubjectsOnly && subject.isEmpty) {
                        mySubjectsOnly = true
                        subject = ""
                    }
                }
                ForEach(subjects, id: \.self) { name in
                    let on = Syllabus.sameSubject(subject, name)
                    Button { subject = name } label: {
                        HStack(spacing: 7) {
                            SubjectThumb(subject: name, size: 30, radius: 15)
                            Text(Syllabus.shortSubject(name)).font(PPFont.body(14, on ? .semibold : .medium)).foregroundStyle(c.ink)
                        }
                        .padding(.leading, 5)
                        .padding(.trailing, 14)
                        .frame(minHeight: 44)
                        .background(c.paper, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? c.ink : c.line, lineWidth: on ? 2 : 1))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(Syllabus.shortSubject(name))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
                Chip("All IB", selected: !mySubjectsOnly && subject.isEmpty) {
                    mySubjectsOnly = false
                    subject = ""
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: Pick up where you left off (a notebook page)

    private func resumeCard(_ note: Note) -> some View {
        let r = readState(note)
        let total = max(r["page_count"].int, note.pageCount)
        let last = r["last_page"].int
        let left = total > 0 ? max(1, (total - last) * 2 + 1) : 0
        return VStack(alignment: .leading, spacing: 0) {
            Text("Pick up where you left off · page \(last)\(total > 0 ? " of \(total)" : "")")
                .font(PPFont.mono(10.5))
                .tracking(1.2)
                .textCase(.uppercase)
                .foregroundStyle(c.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(height: 30, alignment: .bottomLeading)
            Text(Syllabus.title(note.title).isEmpty ? note.title : "\(note.code) \(Syllabus.title(note.title))")
                .font(PPFont.display(21, .semibold))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 34, alignment: .leading)
            Text("Opened \(Dates.agoText(Dates.daysAgo(r["opened_at"].string)).lowercased())\(left > 0 ? " · about \(left) minutes left" : "")")
                .font(PPFont.body(14))
                .foregroundStyle(c.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 34, alignment: .leading)
            HStack(spacing: 14) {
                PPButton("Continue reading", kind: .primary, trailingIcon: "arrow.right", height: 44) { open(note) }
                    .fixedSize()
                    .layoutPriority(1)
                if total > 0 { AccentBar(value: Double(last) / Double(total)).frame(minWidth: 40, maxWidth: 180) }
            }
            .padding(.vertical, 6)
        }
        .padding(.leading, 58)
        .padding(.trailing, 16)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            Canvas { ctx, size in
                var y: CGFloat = 36
                while y < size.height {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(line, with: .color(c.line), lineWidth: 1)
                    y += 34
                }
                var margin = Path()
                margin.move(to: CGPoint(x: 44, y: 0))
                margin.addLine(to: CGPoint(x: 44, y: size.height))
                ctx.stroke(margin, with: .color(c.bad.opacity(0.35)), lineWidth: 1)
                for hole in stride(from: CGFloat(28), to: size.height - 10, by: 52) {
                    ctx.fill(Path(ellipseIn: CGRect(x: 16, y: hole, width: 12, height: 12)), with: .color(c.surface2))
                }
            }
            .background(c.paper)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    // MARK: Read next

    private func masteryOf(_ n: Note) -> Double? {
        if n.code.isEmpty { return nil }
        return mastery[Syllabus.canonicalSubjectKey(n.subject) + "|" + n.code.uppercased()]
    }

    private func band(_ m: Double?) -> String {
        guard let m = m else { return "" }
        return m < 50 ? "weak" : (m < 75 ? "building" : "strong")
    }

    private var scopedNotes: [Note] {
        subject.isEmpty ? visibleNotes : visibleNotes.filter { Syllabus.sameSubject($0.subject, subject) }
    }

    @ViewBuilder
    private var readNext: some View {
        let pool = scopedNotes.filter { $0.hasPDF }
        let weakest = pool.compactMap { n -> (Note, Double)? in
            guard let m = masteryOf(n), m < 75 else { return nil }
            return (n, m)
        }.min { $0.1 < $1.1 }
        let unopened = pool.first { !isOpened($0) && $0.id != weakest?.0.id }
        if weakest != nil || unopened != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Read next").font(PPFont.display(19, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: 10) {
                    if let w = weakest { nextCard(w.0, kicker: "Weakest · \(Int(w.1.rounded()))%") }
                    if let u = unopened { nextCard(u, kicker: "Not opened yet") }
                }
            }
        }
    }

    private func nextCard(_ n: Note, kicker: String) -> some View {
        Button {
            open(n)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                MonoLabel(kicker)
                Text("\(n.code) \(Syllabus.title(n.title).isEmpty ? n.title : Syllabus.title(n.title))")
                    .font(PPFont.body(15.5, .semibold))
                    .foregroundStyle(c.ink)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                HStack { Spacer(); Image(systemName: "arrow.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(c.ink) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .background(c.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kicker). \(n.code) \(n.title)")
        .accessibilityAddTraits(.isButton)
    }

    private var legend: some View {
        HStack(spacing: 12) {
            legendItem(c.paper, border: c.line2, "No practice")
            legendItem(spineFill("weak"), "Weak")
            legendItem(spineFill("building"), "Building")
            legendItem(spineFill("strong"), "Strong")
            HStack(spacing: 5) {
                Rectangle().fill(c.ink).frame(width: 5, height: 12)
                Text("Partly read").font(PPFont.body(12)).foregroundStyle(c.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityHidden(true)
    }

    private func legendItem(_ fill: Color, border: Color? = nil, _ label: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3).fill(fill).frame(width: 13, height: 13)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(border ?? .clear, lineWidth: 1))
            Text(label).font(PPFont.body(12)).foregroundStyle(c.muted)
        }
    }

    private func spineFill(_ band: String) -> Color {
        switch band {
        case "weak": return c.accent.opacity(0.2)
        case "building": return c.accent.opacity(0.45)
        case "strong": return c.accent
        default: return c.paper
        }
    }

    // MARK: Shelves of books

    private func shelfView(_ shelf: SubjectShelf) -> some View {
        VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: Syllabus.symbol(shelf.subject)).font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink)
                        Text(Syllabus.shortSubject(shelf.subject)).font(PPFont.display(19, .semibold)).foregroundStyle(c.ink)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    if downloading == shelf.subject {
                        HStack(spacing: 6) {
                            ProgressView().tint(c.accent)
                            Text("\(downloadDone)/\(downloadTotal)").font(PPFont.mono(11)).foregroundStyle(c.muted)
                        }
                        .frame(minHeight: 44)
                    } else {
                        Button {
                            Task { await download(shelf.subject) }
                        } label: {
                            Label("Save offline", systemImage: "arrow.down.circle")
                                .font(PPFont.body(13.5))
                                .foregroundStyle(c.muted)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!downloading.isEmpty)
                    }
                }
            ForEach(shelf.units) { unit in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(unit.unit)
                            .font(PPFont.display(16.5, .semibold))
                            .foregroundStyle(c.ink)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        Text("\(unit.notes.filter { isOpened($0) }.count) of \(unit.notes.count) opened")
                            .font(PPFont.body(12.5))
                            .foregroundStyle(c.muted)
                            .lineLimit(1)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(unit.notes) { note in
                                book(note)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
    }

    private func book(_ note: Note) -> some View {
        let r = readState(note)
        let total = max(r["page_count"].int, note.pageCount)
        let last = r["last_page"].int
        let reached = max(r["max_page"].int, last)
        let finished = total > 0 && reached >= total
        let m = masteryOf(note)
        let b = band(m)
        let title = Syllabus.title(note.title).isEmpty ? note.title : Syllabus.title(note.title)
        let tone = BannerArt.tone(note.subject, dark: c.dark)
        let cover = c.dark ? c.surface2 : Color(hex: 0xFFFDF8)
        var status = "not opened"
        if !note.hasPDF {
            status = "coming soon"
        } else if finished {
            status = "finished"
        } else if last > 0 {
            status = "p. \(last)\(total > 0 ? " of \(total)" : "")"
        } else if let d = Dates.daysAgo(r["opened_at"].string) {
            status = "read \(Dates.agoText(d).lowercased())"
        }
        let level = m == nil ? "No practice" : "\(b.capitalized) \(Int((m ?? 0).rounded()))%"
        return Button {
            open(note)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    // A paper notebook in the subject's colour with the topic's drawing, as on the website.
                    UnevenNotebookShape()
                        .fill(cover)
                        .overlay {
                            Canvas { ctx, size in
                                var y: CGFloat = 14
                                while y < size.height {
                                    ctx.fill(Path(CGRect(x: 10, y: y, width: size.width - 10, height: 1)), with: .color(c.ink.opacity(0.05)))
                                    y += 14
                                }
                            }
                        }
                        .overlay(alignment: .leading) { Rectangle().fill(tone).frame(width: 10) }
                        .clipShape(UnevenNotebookShape())
                        .overlay(UnevenNotebookShape().stroke(c.line, lineWidth: 1))
                        .shadow(color: .black.opacity(c.dark ? 0.35 : 0.10), radius: 8, y: 4)
                    TopicCover(subject: note.subject, title: title, code: note.code, tone: tone)
                        .frame(width: 112 - 26, height: 148 * 0.42)
                        .padding(.leading, 20)
                        .padding(.top, 34)
                    Text(note.code.isEmpty ? "·" : note.code)
                        .font(PPFont.mono(10, .semibold))
                        .foregroundStyle(tone)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(c.line, lineWidth: 1))
                        .padding(.leading, 18)
                        .padding(.top, 9)
                    if finished {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(c.dark ? c.bg : .white)
                            .frame(width: 20, height: 20)
                            .background(c.ok, in: Circle())
                            .offset(x: 112 - 28, y: 8)
                    } else if last > 0 {
                        BookRibbon()
                            .fill(c.dark ? c.ink : Color(hex: 0x141414))
                            .frame(width: 11, height: 24)
                            .offset(x: 112 - 26, y: -1)
                    }
                    Text(title)
                        .font(PPFont.body(11.5, .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .frame(width: 112 - 22, alignment: .leading)
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                        .frame(maxHeight: .infinity, alignment: .bottomLeading)
                        .padding(.leading, 16)
                        .padding(.bottom, 8)
                }
                .frame(width: 112, height: 148)
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(spineFill(b)).frame(width: 9, height: 9)
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(c.line2, lineWidth: 1))
                    Text(status).font(PPFont.body(12)).foregroundStyle(c.ink2).lineLimit(1)
                }
                Text(level).font(PPFont.body(12)).foregroundStyle(c.muted).lineLimit(1)
            }
            .frame(width: 112, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .topTrailing) {
            if saved.contains(note.id) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(c.accent)
                    .padding(8)
                    .padding(.top, 108)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(note.code) \(title), \(status), \(level)\(saved.contains(note.id) ? ", saved on this \(PPDevice.noun)" : "")")
        .accessibilityAddTraits(.isButton)
    }
}

/// A notebook: square spine edge on the left, rounded on the right.
private struct UnevenNotebookShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r: CGFloat = 10, l: CGFloat = 4
        p.move(to: CGPoint(x: rect.minX + l, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - l), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + l))
        p.addQuadCurve(to: CGPoint(x: rect.minX + l, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

/// The bookmark ribbon on a partly read book.
private struct BookRibbon: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.width * 0.5))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
