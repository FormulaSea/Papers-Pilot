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

    private func refreshSaved() {
        saved = Set(notes.filter { Offline.shared.hasNotePDF($0.id) }.map { $0.id })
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
                _ = try await app.api.notePDF(id: note.id)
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
        let pool = visibleNotes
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
            out.append(SubjectShelf(id: name, subject: name, units: units))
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
            let total = max(r["page_count"].int, n.pageCount)
            if last < 1 || (total > 0 && last >= total) { continue }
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
                HStack(alignment: .center, spacing: 10) {
                    Text("Notes")
                        .font(PPFont.display(layout.wide ? 30 : 28, .semibold))
                        .foregroundStyle(c.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    if app.hasSubjects {
                        Segmented(options: [(true, "My subjects"), (false, "All IB")], value: $mySubjectsOnly)
                            .frame(width: 196)
                            .onChange(of: mySubjectsOnly) { _ in
                                if !subject.isEmpty && !subjects.contains(where: { Syllabus.sameSubject($0, subject) }) {
                                    subject = ""
                                }
                            }
                    }
                }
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
                    if subjects.count > 1 { subjectChips }
                    if let n = resume { resumeCard(n) }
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

    private var subjectChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip("All", selected: subject.isEmpty) { subject = "" }
                ForEach(subjects, id: \.self) { name in
                    Chip(Syllabus.shortSubject(name), selected: Syllabus.sameSubject(subject, name), icon: Syllabus.symbol(name)) { subject = name }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func resumeCard(_ note: Note) -> some View {
        let r = readState(note)
        let total = max(r["page_count"].int, note.pageCount)
        let last = r["last_page"].int
        return PPCard {
            VStack(alignment: .leading, spacing: 10) {
                MonoLabel("Continue reading", color: c.accent)
                Text(Syllabus.title(note.title).isEmpty ? note.title : Syllabus.title(note.title))
                    .font(PPFont.display(20, .semibold))
                    .foregroundStyle(c.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(Syllabus.shortSubject(note.subject)) · page \(last)\(total > 0 ? " of \(total)" : "") · \(Dates.agoText(Dates.daysAgo(r["opened_at"].string)))")
                    .font(PPFont.body(13))
                    .foregroundStyle(c.muted)
                if total > 0 { AccentBar(value: Double(last) / Double(total)) }
                PPButton("Continue", kind: .primary, trailingIcon: "arrow.right", expand: true, height: 48) { open(note) }
            }
        }
    }

    private func shelfView(_ shelf: SubjectShelf) -> some View {
        VStack(alignment: .leading, spacing: 10) {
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
            LazyVGrid(columns: shelf.units.count > 1 ? ppGridColumns(layout, minimum: 360) : [GridItem(.flexible())], alignment: .leading, spacing: 14) {
            ForEach(shelf.units) { unit in
                VStack(alignment: .leading, spacing: 6) {
                    MonoLabel(unit.unit)
                    PPCard(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(unit.notes.enumerated()), id: \.element.id) { index, note in
                                noteRow(note, first: index == 0)
                            }
                        }
                    }
                }
            }
            }
        }
    }

    private func noteRow(_ note: Note, first: Bool) -> some View {
        let r = readState(note)
        let total = max(r["page_count"].int, note.pageCount)
        let last = r["last_page"].int
        let reached = max(r["max_page"].int, last)
        let finished = total > 0 && reached >= total
        let title = Syllabus.title(note.title).isEmpty ? note.title : Syllabus.title(note.title)
        var sub = total > 0 ? "\(total) pages" : "PDF"
        if !note.hasPDF { sub = "Coming soon" }
        if note.marginNotes > 0 { sub += " · \(note.marginNotes) margin notes" }
        var state = "not started"
        if finished {
            state = "finished"
        } else if last > 0 {
            state = "on page \(last)"
        }
        return Button {
            open(note)
        } label: {
            HStack(spacing: 12) {
                Text(note.code.isEmpty ? "·" : note.code)
                    .font(PPFont.mono(11.5, .semibold))
                    .foregroundStyle(c.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(PPFont.body(15, .medium))
                        .foregroundStyle(note.hasPDF ? c.ink : c.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(sub).font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                if saved.contains(note.id) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(c.muted)
                        .accessibilityLabel("Saved on this \(PPDevice.noun)")
                }
                if finished {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(c.ok)
                } else if last > 0 && total > 0 {
                    Text("\(last)/\(total)").font(PPFont.mono(11)).foregroundStyle(c.muted)
                } else {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.line2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(c.line).frame(height: 1) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(note.code) \(title), \(sub), \(state)")
        .accessibilityAddTraits(.isButton)
    }
}
