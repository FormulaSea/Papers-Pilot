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

    private static let levelSuffixRegex = try? NSRegularExpression(pattern: "\\s*\\[(?:SL|HL|AHL)\\]\\s*$", options: [.caseInsensitive])
    private static let cleanTitleLock = NSLock()
    private static var cleanTitleCache: [String: String] = [:]

    private static func normalizedTitle(_ title: String) -> String {
        cleanTitleLock.lock()
        if let cached = cleanTitleCache[title] {
            cleanTitleLock.unlock()
            return cached
        }
        cleanTitleLock.unlock()
        let cleaned: String
        if let re = levelSuffixRegex {
            let range = NSRange(title.startIndex..<title.endIndex, in: title)
            cleaned = re.stringByReplacingMatches(in: title, options: [], range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
        } else {
            cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        cleanTitleLock.lock()
        cleanTitleCache[title] = cleaned
        cleanTitleLock.unlock()
        return cleaned
    }

    private func refreshSaved() {
        let items = notes.map { ($0.id, $0.pdfSHA256) }
        Task {
            let ids = await Task.detached(priority: .userInitiated) {
                Set(items.filter { Offline.shared.hasNotePDF($0.0, expectedSHA256: $0.1) }.map { $0.0 })
            }.value
            saved = ids
        }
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
            let cleanTitle = Self.normalizedTitle(note.title)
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
        let focus = subject.isEmpty ? (mySubjectsOnly && app.hasSubjects ? "Your shelf" : "IB shelf") : Syllabus.shortSubject(subject)
        return VStack(alignment: .leading, spacing: 12) {
            LargeTitle("Notes", subtitle: notes.isEmpty ? "Revision notes" : "\(focus) · \(visibleNotes.count) notebooks")
            ShelfSwitch()
        }
    }

    /// Where you are on this shelf: read so far, where you left off, and what to read next.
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
            if let n = resume { resumeCard(n) }
            HStack(spacing: 12) {
                V5SubjectIcon(subject: focus.isEmpty ? "default" : focus, size: 40)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(focus.isEmpty ? "Your shelf" : Syllabus.shortSubject(focus)).font(PPFont.body(16, .bold)).foregroundStyle(c.ink).lineLimit(1)
                        if !level.isEmpty { LevelTag(level: level) }
                        Spacer(minLength: 4)
                        Text("\(read)/\(list.count) read").font(PPFont.body(13, .semibold)).foregroundStyle(c.ink2)
                    }
                    V5Bar(value: list.isEmpty ? 0 : Double(read) / Double(list.count), tint: tone)
                    if partial > 0 {
                        Text("\(partial) in progress").font(PPFont.body(12)).foregroundStyle(c.muted)
                    }
                }
            }
            .padding(14)
            .v5Card(c)
            .accessibilityElement(children: .combine)
            readNext
        }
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
                            Circle().fill(on ? c.onPrimary : BannerArt.tone(name, dark: c.dark)).frame(width: 8, height: 8)
                            Text(Syllabus.shortSubject(name)).font(PPFont.body(14, .semibold)).foregroundStyle(on ? c.onPrimary : c.ink)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(on ? c.primary : c.paper, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? Color.clear : c.line2, lineWidth: 1))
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
        let tone = BannerArt.tone(note.subject, dark: c.dark)
        return VStack(alignment: .leading, spacing: 10) {
            Text("CONTINUE READING · PAGE \(last)\(total > 0 ? " OF \(total)" : "")")
                .font(PPFont.mono(10, .semibold))
                .tracking(0.8)
                .foregroundStyle(c.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(Syllabus.title(note.title).isEmpty ? note.title : "\(note.code) \(Syllabus.title(note.title))")
                .font(PPFont.display(21, .bold))
                .foregroundStyle(c.ink)
                .lineLimit(2)
            Text("\(Syllabus.shortSubject(note.subject)) · opened \(Dates.agoText(Dates.daysAgo(r["opened_at"].string)).lowercased())\(left > 0 ? " · about \(left) min left" : "")")
                .font(PPFont.body(13.5))
                .foregroundStyle(c.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if total > 0 { V5Bar(value: Double(last) / Double(total), tint: tone) }
            PPButton("Continue reading", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 50) { open(note) }
                .padding(.top, 2)
        }
        .padding(18)
        .background(alignment: .topTrailing) {
            SubjectBanner(subject: note.subject, height: 120)
                .frame(width: 200)
                .opacity(0.3)
                .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing))
                .allowsHitTesting(false)
        }
        .background(c.paper)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(c.line, lineWidth: 1))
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
                V5Section(title: "Read next")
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
                HStack { Spacer(); Image(systemName: "arrow.right").font(.subheadline.weight(.semibold)).foregroundStyle(c.ink) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
            .v5Card(c, radius: 18)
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
                        V5SubjectIcon(subject: shelf.subject, size: 32)
                        Text(Syllabus.shortSubject(shelf.subject)).font(PPFont.display(20, .bold)).foregroundStyle(c.ink)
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
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        V5Caption(text: unit.unit)
                        Spacer(minLength: 8)
                        Text("\(unit.notes.filter { isOpened($0) }.count)/\(unit.notes.count) opened")
                            .font(PPFont.body(12))
                            .foregroundStyle(c.muted)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 4)
                    V5List {
                        ForEach(Array(unit.notes.enumerated()), id: \.element.id) { k, note in
                            noteRow(note, last: k == unit.notes.count - 1)
                        }
                    }
                }
            }
        }
    }

    /// One notebook as a row: code, title, how far you've read, how you're doing.
    private func noteRow(_ note: Note, last: Bool) -> some View {
        let r = readState(note)
        let total = max(r["page_count"].int, note.pageCount)
        let lastPage = r["last_page"].int
        let reached = max(r["max_page"].int, lastPage)
        let finished = total > 0 && reached >= total
        let m = masteryOf(note)
        let title = Syllabus.title(note.title).isEmpty ? note.title : Syllabus.title(note.title)
        let tone = BannerArt.tone(note.subject, dark: c.dark)
        var status = "Not opened"
        if !note.hasPDF {
            status = "Coming soon"
        } else if finished {
            status = "Finished"
        } else if lastPage > 0 {
            status = "Page \(lastPage)\(total > 0 ? " of \(total)" : "")"
        } else if let d = Dates.daysAgo(r["opened_at"].string) {
            status = "Read \(Dates.agoText(d).lowercased())"
        }
        let progress = finished ? 1 : (total > 0 ? Double(reached) / Double(total) : 0)
        return Button {
            open(note)
        } label: {
            HStack(spacing: 12) {
                Text(note.code.isEmpty ? "·" : note.code)
                    .font(PPFont.mono(12, .semibold))
                    .foregroundStyle(tone)
                    .frame(width: 44, height: 44)
                    .background(tone.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(PPFont.body(15, .semibold)).foregroundStyle(note.hasPDF ? c.ink : c.muted).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        if finished {
                            Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(c.ok)
                        }
                        Text(status).font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(1)
                        if saved.contains(note.id) {
                            Image(systemName: "arrow.down.circle.fill").font(.caption).foregroundStyle(c.accent)
                        }
                        if progress > 0 && !finished {
                            V5Bar(value: progress, tint: tone, height: 4).frame(maxWidth: 70)
                        }
                    }
                }
                Spacer(minLength: 4)
                if let m = m {
                    Text("\(Int(m.rounded()))%")
                        .font(PPFont.body(12.5, .bold))
                        .foregroundStyle(V5.masteryTint(m / 100, c))
                        .padding(.horizontal, 7)
                        .frame(minHeight: 22)
                        .background(V5.masteryTint(m / 100, c).opacity(0.12), in: Capsule())
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(c.muted.opacity(0.7))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 70) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(note.code) \(title), \(status)\(m == nil ? "" : ", \(Int((m ?? 0).rounded())) percent")\(saved.contains(note.id) ? ", saved on this \(PPDevice.noun)" : "")")
        .accessibilityAddTraits(.isButton)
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
                            .font(.caption2.weight(.heavy))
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
                    .font(.footnote)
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
