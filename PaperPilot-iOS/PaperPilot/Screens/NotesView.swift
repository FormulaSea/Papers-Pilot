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

/// Notes, as on the website: the library (one book per subject on a shelf, Up next, More in the library) and,
/// inside a book, that subject's units with their notebooks.
struct NotesView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var notes: [Note] = []
    @State private var loading = true
    @State private var error: String?
    @State private var subject = ""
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

    /// My subjects on the library's shelf; an opened book from "More in the library" is outside them.
    private var mySubjectsOnly: Bool {
        guard app.hasSubjects else { return false }
        return subject.isEmpty || isMine(subject)
    }

    private func isMine(_ s: String) -> Bool {
        (app.user?.subjects ?? []).contains { Syllabus.sameSubject($0.subject, s) }
    }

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
        for n in visibleNotes where n.hasPDF && (subject.isEmpty || Syllabus.sameSubject(n.subject, subject)) {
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
        PageScroll {
            LazyVStack(alignment: .leading, spacing: 18) {
                header
                if loading && notes.isEmpty {
                    LoadingView()
                } else if let error = error, notes.isEmpty {
                    MessageView(title: "Couldn't load notes", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                } else if visibleNotes.isEmpty && otherSubjects.isEmpty {
                    MessageView(title: "No notes yet", message: "Notes for your subjects will appear here.")
                } else if subject.isEmpty {
                    library
                } else {
                    openBook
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
            if (n.object as? Int) == 2 {
                // tapping Notes again goes back to the library, as on the website
                if showReader { showReader = false } else { closeBook() }
            }
        }
    }

    private func openShelf(_ s: String) {
        query = ""
        PPMotion.with(PPMotion.medium, reduced: reduceMotion) { subject = s }
    }

    private func closeBook() {
        query = ""
        PPMotion.with(PPMotion.medium, reduced: reduceMotion) { subject = "" }
    }

    private func takeSubject() {
        guard let s = app.notesSubject else { return }
        app.notesSubject = nil
        if let hit = subjects.first(where: { Syllabus.sameSubject($0, s) }) {
            subject = hit
            return
        }
        // Not one of my subjects: open it from the rest of the library.
        subject = otherSubjects.first(where: { Syllabus.sameSubject($0, s) }) ?? ""
    }

    private func demoJump() {
        if app.api.demo && Launch.screen == "notesbook" && subject.isEmpty { subject = subjects.first ?? "" }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            if subject.isEmpty {
                LargeTitle("Notes") {
                    Button { app.openSettings() } label: { V5Avatar() }.buttonStyle(PressStyle()).accessibilityLabel("Settings")
                }
                ShelfSwitch()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Button { closeBook() } label: {
                        Text("← Library").font(PPFont.body(14.5, .medium)).foregroundStyle(c.muted).frame(minHeight: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to the library")
                    LargeTitle(Syllabus.shortSubject(subject))
                }
            }
        }
    }

    // MARK: Library

    /// Subjects in the library that are not mine, for the spines on the lower shelf.
    private var otherSubjects: [String] {
        guard app.hasSubjects else { return [] }
        let raw = notes.map { $0.subject }.filter { !$0.isEmpty && !isMine($0) }
        return Syllabus.deduplicatedSubjects(raw).sorted { Syllabus.shortSubject($0) < Syllabus.shortSubject($1) }
    }

    private func levelOf(_ s: String) -> String {
        app.user?.subjects.first(where: { Syllabus.sameSubject($0.subject, s) })?.level ?? ""
    }

    private func isPartial(_ n: Note) -> Bool {
        let r = readState(n)
        let total = max(r["page_count"].int, n.pageCount)
        let last = r["last_page"].int
        return last > 0 && total > 0 && max(r["max_page"].int, last) < total
    }

    private func shelfHead(_ title: String, _ sub: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(PPFont.body(17, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
            Text(sub).font(PPFont.body(13.5)).foregroundStyle(c.muted).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 6)
    }

    private var plank: some View {
        Rectangle().fill(c.line2)
            .frame(height: 11)
            .overlay(alignment: .bottom) { Rectangle().fill(c.ink.opacity(0.08)).frame(height: 3) }
            .shadow(color: .black.opacity(c.dark ? 0.35 : 0.12), radius: 5, y: 5)
            .accessibilityHidden(true)
    }

    private var panelFill: LinearGradient {
        LinearGradient(colors: [c.line.blended(over: c.bg, opacity: 0.38), c.bg], startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder
    private var library: some View {
        let books = subjects
        let mine = visibleNotes
        let read = mine.filter { isOpened($0) }.count
        VStack(alignment: .leading, spacing: 13) {
            shelfHead("Your shelf", "\(books.count) book\(books.count == 1 ? "" : "s") · \(mine.count) notes · \(read) read")
            bookShelf(books)
        }
        if let n = resume { continueCard(n) }
        let next = upNext
        if !next.isEmpty {
            Color.clear.frame(height: 0).id("next")
            VStack(alignment: .leading, spacing: 13) {
                shelfHead("Up next", "From your books")
                notebookGrid(next, showSubject: true)
                    .padding(.horizontal, 12)
                    .padding(.top, 18)
                    .padding(.bottom, 16)
                    .background(panelFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            }
            .padding(.top, 8)
        }
        let more = otherSubjects
        if !more.isEmpty {
            Color.clear.frame(height: 0).id("more")
            VStack(alignment: .leading, spacing: 13) {
                shelfHead("More in the library", "\(more.count) more subject\(more.count == 1 ? "" : "s")")
                VStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .bottom, spacing: 6) {
                            ForEach(Array(more.enumerated()), id: \.element) { i, name in spine(name, short: CGFloat((i * 7) % 3) * 8) }
                        }
                        .padding(.horizontal, 8)
                    }
                    plank
                }
                .padding(.horizontal, 12)
                .padding(.top, 18)
                .padding(.bottom, 20)
                .background(panelFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            }
            .padding(.top, 8)
        }
    }

    private func bookShelf(_ books: [String]) -> some View {
        let columns = layout.extraWide ? 4 : (layout.wide ? 3 : 2)
        let rows = stride(from: 0, to: books.count, by: columns).map { Array(books[$0..<min($0 + columns, books.count)]) }
        return VStack(spacing: 22) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 8) {
                    VStack(spacing: 0) {
                        HStack(alignment: .bottom, spacing: 0) {
                            ForEach(0..<columns, id: \.self) { i in
                                Group {
                                    if i < row.count { subjectBook(row[i]) } else { Color.clear.frame(height: 1) }
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        plank
                    }
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<columns, id: \.self) { i in
                            Text(i < row.count ? bookCaption(row[i]) : "")
                                .font(PPFont.body(13.5))
                                .foregroundStyle(c.muted)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .padding(.top, 4)
                    .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .background(panelFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    private func notesOf(_ s: String) -> [Note] { visibleNotes.filter { Syllabus.sameSubject($0.subject, s) } }

    private func bookCaption(_ s: String) -> String {
        let list = notesOf(s)
        let partial = list.filter { isPartial($0) }.max { readState($0)["opened_at"].string < readState($1)["opened_at"].string }
        if let p = partial, !p.code.isEmpty { return "Continue \(p.code)" }
        let read = list.filter { isOpened($0) }.count
        return read == 0 ? "Not opened yet" : "\(read) of \(list.count) read"
    }

    /// One subject as a book standing on the shelf.
    private func subjectBook(_ s: String) -> some View {
        let list = notesOf(s)
        let read = list.filter { isOpened($0) }.count
        let level = levelOf(s)
        let tone = BannerArt.tone(s, dark: c.dark)
        let partial = list.contains { isPartial($0) }
        let shape = BookShape()
        return Button { openShelf(s) } label: {
            VStack(alignment: .leading, spacing: 0) {
                SubjectBanner(subject: s, height: 90, cover: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(level.isEmpty ? "IB" : "IB · \(level)").font(PPFont.body(11, .semibold)).tracking(0.6).foregroundStyle(tone)
                    Text(Syllabus.shortSubject(s))
                        .font(PPFont.display(20, .bold))
                        .foregroundStyle(c.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Text("\(list.count) note\(list.count == 1 ? "" : "s")").font(PPFont.body(12.5)).foregroundStyle(c.muted)
                    V5Bar(value: list.isEmpty ? 0 : Double(read) / Double(list.count), tint: tone, height: 4)
                        .padding(.top, 2)
                }
                .padding(EdgeInsets(top: 10, leading: 12, bottom: 13, trailing: 12))
            }
            .padding(.leading, 9)
            .frame(width: 142, height: 206, alignment: .topLeading)
            .background(c.paper)
            .overlay(alignment: .leading) {
                Rectangle().fill(tone).frame(width: 9)
                    .overlay(LinearGradient(colors: [.black.opacity(0.18), .clear], startPoint: .leading, endPoint: .trailing))
            }
            .clipShape(shape)
            .overlay(shape.stroke(tone.opacity(0.35), lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if partial { BookRibbon().fill(c.dark ? c.ink : Color(hex: 0x141414)).frame(width: 11, height: 32).padding(.trailing, 15) }
            }
            .shadow(color: .black.opacity(c.dark ? 0.35 : 0.10), radius: 7, x: 2, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Syllabus.shortSubject(s)) \(level): \(list.count) notes, \(read) read")
        .accessibilityHint(bookCaption(s))
        .accessibilityAddTraits(.isButton)
    }

    /// Another IB subject: a spine with its name.
    private func spine(_ s: String, short: CGFloat) -> some View {
        let tone = BannerArt.tone(s)
        let h = 142 - short
        return Button { openShelf(s) } label: {
            Text(Syllabus.shortSubject(s))
                .font(PPFont.body(13, .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: h - 34)
                .rotationEffect(.degrees(-90))
                .frame(width: 36, height: h)
                .background(tone.blended(over: .black, opacity: 0.86))
                .overlay(LinearGradient(
                    stops: [.init(color: .black.opacity(0.16), location: 0), .init(color: .clear, location: 0.3), .init(color: .white.opacity(0.14), location: 0.55), .init(color: .clear, location: 0.8)],
                    startPoint: .leading, endPoint: .trailing))
                .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.45)).frame(height: 2).padding(.horizontal, 6).padding(.top, 8) }
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.45)).frame(height: 2).padding(.horizontal, 6).padding(.bottom, 10) }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Syllabus.shortSubject(s))
        .accessibilityAddTraits(.isButton)
    }

    /// The unfinished note opened most recently, under the shelf.
    private func continueCard(_ note: Note) -> some View {
        let r = readState(note)
        let total = max(r["page_count"].int, note.pageCount)
        let last = r["last_page"].int
        let left = total > 0 ? max(1, (total - last) * 2 + 1) : 0
        let title = Syllabus.title(note.title).isEmpty ? note.title : Syllabus.title(note.title)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 13) {
                SubjectThumb(subject: note.subject, size: 44, radius: 12)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Continue reading").font(PPFont.body(12.5, .semibold)).foregroundStyle(BannerArt.tone(note.subject, dark: c.dark))
                    Text(note.code.isEmpty ? title : "\(note.code) \(title)").font(PPFont.body(16, .semibold)).foregroundStyle(c.ink).lineLimit(2)
                    Text("Page \(last)\(total > 0 ? " of \(total)" : "")\(left > 0 ? " · about \(left) min left" : "")").font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            PPButton("Continue", kind: .primary, trailingIcon: "arrow.right", expand: !layout.wide, height: 46) { open(note) }
        }
        .padding(16)
        .v5Card(c, radius: 16)
        .accessibilityElement(children: .contain)
    }

    /// Per book its weakest topic, then the next notes not opened, taking turns between the books.
    private var upNext: [Note] {
        var lists: [[Note]] = subjects.map { s in
            let pool = notesOf(s).filter { $0.hasPDF }
            let weakest = pool.compactMap { n -> (Note, Double)? in
                guard let m = masteryOf(n), m < 75 else { return nil }
                return (n, m)
            }.min { $0.1 < $1.1 }?.0
            let fresh = pool.filter { !isOpened($0) && $0.id != weakest?.id }.sorted { a, b in
                a.unitOrder != b.unitOrder ? a.unitOrder < b.unitOrder : Syllabus.compareCode(a.code, b.code)
            }
            return (weakest.map { [$0] } ?? []) + fresh.prefix(3)
        }
        var out: [Note] = []
        let limit = layout.wide ? 6 : 4
        while out.count < limit && lists.contains(where: { !$0.isEmpty }) {
            for i in lists.indices where !lists[i].isEmpty && out.count < limit { out.append(lists[i].removeFirst()) }
        }
        return out
    }

    // MARK: An open book

    @ViewBuilder
    private var openBook: some View {
        let list = notesOf(subject)
        searchField
        if query.isEmpty { bookTop(list) }
        legend.id("units")
        Rectangle().fill(c.line).frame(height: 1)
        if shelves.isEmpty {
            Text(query.isEmpty ? "No notes in this book yet." : "No topics match \"\(query)\".").font(PPFont.body(15)).foregroundStyle(c.muted)
        }
        ForEach(shelves) { shelf in shelfView(shelf) }
    }

    /// The subject's banner with how much is read, and what to read next, on frosted cards.
    private func bookTop(_ list: [Note]) -> some View {
        let read = list.filter { isOpened($0) }.count
        let level = levelOf(subject)
        let tone = BannerArt.tone(subject, dark: c.dark)
        let pool = list.filter { $0.hasPDF }
        let going = resume
        let weakest = pool.compactMap { n -> (Note, Double)? in
            guard n.id != going?.id, let m = masteryOf(n), m < 75 else { return nil }
            return (n, m)
        }.min { $0.1 < $1.1 }
        let unopened = pool.first { !isOpened($0) && $0.id != weakest?.0.id }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    SubjectIcon(subject: subject, size: 24).foregroundStyle(tone)
                    Text(Syllabus.shortSubject(subject)).font(PPFont.display(25, .medium)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.7)
                    if !level.isEmpty { LevelTag(level: level) }
                }
                Text("\(read) of \(list.count) read").font(PPFont.body(14)).foregroundStyle(c.muted)
                V5Bar(value: list.isEmpty ? 0 : Double(read) / Double(list.count), tint: tone)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(c.paper.opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityElement(children: .combine)
            if going != nil || weakest != nil || unopened != nil {
                Text("Read next")
                    .font(PPFont.body(14, .semibold))
                    .foregroundStyle(c.ink)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(c.paper.opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .padding(.top, 2)
                if let g = going {
                    nextRow(g, kicker: "Continue on page \(readState(g)["last_page"].int)")
                }
                if let w = weakest { nextRow(w.0, kicker: "Weakest · \(Int(w.1.rounded()))%") }
                if let u = unopened { nextRow(u, kicker: "Not opened yet") }
            }
        }
        .padding(12)
        .background {
            SubjectWash(subject: subject)
                .overlay {
                    if let img = WebArt.image(BannerArt.file(for: subject, dark: c.dark)) {
                        Image(uiImage: img).resizable().interpolation(.high).scaledToFit()
                    }
                }
                .overlay(LinearGradient(colors: [c.bg.opacity(0), c.bg.opacity(0.75)], startPoint: UnitPoint(x: 0.5, y: 0.7), endPoint: .bottom))
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func nextRow(_ n: Note, kicker: String) -> some View {
        let title = Syllabus.title(n.title).isEmpty ? n.title : Syllabus.title(n.title)
        return Button { open(n) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(kicker).font(PPFont.body(12.5, .semibold)).foregroundStyle(c.accent)
                    Text(n.code.isEmpty ? title : "\(n.code) \(title)")
                        .font(PPFont.display(18, .medium))
                        .foregroundStyle(c.ink)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.right").font(.subheadline.weight(.medium)).foregroundStyle(c.ink2)
            }
            .padding(16)
            .background(c.paper.opacity(0.95), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kicker). \(n.code) \(title)")
        .accessibilityAddTraits(.isButton)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(c.muted)
            TextField("Search topics or codes", text: $query)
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

    // MARK: Mastery

    private func masteryOf(_ n: Note) -> Double? {
        if n.code.isEmpty { return nil }
        return mastery[Syllabus.canonicalSubjectKey(n.subject) + "|" + n.code.uppercased()]
    }

    private func band(_ m: Double?) -> String {
        guard let m = m else { return "" }
        return m < 50 ? "weak" : (m < 75 ? "building" : "strong")
    }

    private static let green = Color(hex: 0x15803D)

    private var legend: some View {
        FlowLayout(spacing: 14, lineSpacing: 8) {
            legendItem(c.paper, border: c.line2, "No practice yet")
            legendItem(coverFill("weak"), "Weak")
            legendItem(coverFill("building"), "Building")
            legendItem(coverFill("strong"), "Strong")
            HStack(spacing: 6) {
                BookRibbon().fill(c.ink).frame(width: 8, height: 14)
                Text("Bookmark = partly read").font(PPFont.body(13)).foregroundStyle(c.muted)
            }
        }
        .accessibilityHidden(true)
    }

    private func legendItem(_ fill: Color, border: Color? = nil, _ label: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(fill).frame(width: 13, height: 13)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(border ?? .clear, lineWidth: 1))
            Text(label).font(PPFont.body(13)).foregroundStyle(c.muted)
        }
    }

    /// The small square on a notebook gets greener as you get better at its topic.
    private func coverFill(_ band: String) -> Color {
        switch band {
        case "weak": return Self.green.blended(over: c.paper, opacity: 0.16)
        case "building": return Self.green.blended(over: c.paper, opacity: 0.4)
        case "strong": return Self.green.blended(over: c.paper, opacity: 0.72)
        default: return c.paper
        }
    }

    // MARK: Units and notebooks

    /// "Structure 1: Models of …" → ("S1", "Models of …"); "Theme A: Space…" → ("A", "Space…").
    private func unitParts(_ u: String) -> (String, String) {
        guard let r = u.range(of: "^(Structure|Reactivity|Theme|Topic)\\s+[A-E0-9]+|^[A-E](?=[.:·\\s-])", options: [.regularExpression, .caseInsensitive]) else { return ("", u) }
        let head = String(u[r])
        let words = head.split(separator: " ")
        let mark = words.count > 1 ? String(words[1]) : head
        let first = words.first.map { String($0).lowercased() } ?? ""
        let code = first == "structure" ? "S" + mark : (first == "reactivity" ? "R" + mark : mark.uppercased())
        let rest = String(u[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " .:·-–—"))
        return rest.isEmpty ? ("", u) : (code, rest)
    }

    private func shelfView(_ shelf: SubjectShelf) -> some View {
        VStack(alignment: .leading, spacing: 30) {
            ForEach(shelf.units) { unit in
                let parts = unitParts(unit.unit)
                let read = unit.notes.filter { isOpened($0) }.count
                let tone = BannerArt.tone(shelf.subject, dark: c.dark)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        if !parts.0.isEmpty {
                            Text(parts.0)
                                .font(PPFont.mono(13, .semibold))
                                .foregroundStyle(c.dark ? c.bg : .white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(tone, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        Text(parts.1)
                            .font(PPFont.display(20, .semibold))
                            .foregroundStyle(c.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    HStack(spacing: 12) {
                        HStack(spacing: 4) {
                            ForEach(unit.notes) { n in
                                Capsule().fill(isOpened(n) ? tone : c.surface2).frame(maxWidth: 46).frame(height: 5)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(read) of \(unit.notes.count) read").font(PPFont.mono(12)).foregroundStyle(c.muted).fixedSize()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(read) of \(unit.notes.count) read")
                    notebookGrid(unit.notes, showSubject: false)
                }
            }
            offlineButton(shelf.subject)
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func offlineButton(_ s: String) -> some View {
        if downloading == s {
            HStack(spacing: 10) {
                LanternLoader(size: 26)
                Text("Saving \(downloadDone) of \(downloadTotal)").font(PPFont.body(14)).foregroundStyle(c.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
        } else {
            PPButton("Save this book for offline", icon: "arrow.down.circle", expand: true) { Task { await download(s) } }
                .disabled(!downloading.isEmpty)
        }
    }

    /// Notebooks standing on planks, two to a row on a phone.
    private func notebookGrid(_ list: [Note], showSubject: Bool) -> some View {
        let columns = layout.extraWide ? 5 : (layout.wide ? 3 : 2)
        let rows = stride(from: 0, to: list.count, by: columns).map { Array(list[$0..<min($0 + columns, list.count)]) }
        return LazyVStack(spacing: 16) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 14) {
                        ForEach(0..<columns, id: \.self) { i in
                            if i < row.count {
                                notebook(row[i], showSubject: showSubject)
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    RoundedRectangle(cornerRadius: 2).fill(c.line2)
                        .frame(height: 6)
                        .shadow(color: .black.opacity(c.dark ? 0.35 : 0.14), radius: 3, y: 3)
                        .accessibilityHidden(true)
                }
            }
        }
    }

    /// One note as a squared-paper notebook in the subject's colour with the topic's drawing.
    private func notebook(_ note: Note, showSubject: Bool) -> some View {
        let r = readState(note)
        let total = max(r["page_count"].int, note.pageCount)
        let last = r["last_page"].int
        let reached = max(r["max_page"].int, last)
        let finished = total > 0 && reached >= total
        let m = masteryOf(note)
        let title = Syllabus.title(note.title).isEmpty ? note.title : Syllabus.title(note.title)
        let tone = BannerArt.tone(note.subject, dark: c.dark)
        let shape = BookShape(spine: 3, corner: 9)
        var status = "not opened yet"
        if !note.hasPDF {
            status = "coming soon"
        } else if finished {
            status = "finished"
        } else if last > 0 {
            status = "page \(last)\(total > 0 ? " of \(total)" : "")"
        } else if let d = Dates.daysAgo(r["opened_at"].string) {
            status = "read \(Dates.agoText(d).lowercased())"
        }
        return Button { open(note) } label: {
            c.paper
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .overlay {
                    Canvas { ctx, size in
                        var grid = Path()
                        var x: CGFloat = 11
                        while x < size.width {
                            grid.move(to: CGPoint(x: x, y: 0))
                            grid.addLine(to: CGPoint(x: x, y: size.height))
                            x += 14
                        }
                        var y: CGFloat = 10
                        while y < size.height {
                            grid.move(to: CGPoint(x: 0, y: y))
                            grid.addLine(to: CGPoint(x: size.width, y: y))
                            y += 14
                        }
                        ctx.stroke(grid, with: .color(tone.opacity(0.16)), lineWidth: 0.7)
                    }
                }
                .overlay {
                    GeometryReader { geo in
                        TopicCover(subject: note.subject, title: title, code: note.code, tone: tone)
                            .frame(width: geo.size.width - 30, height: geo.size.height * 0.46)
                            .offset(x: 20, y: geo.size.height * 0.18)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        if showSubject {
                            Text(Syllabus.shortSubject(note.subject).uppercased()).font(PPFont.body(11, .semibold)).tracking(0.5).foregroundStyle(tone).lineLimit(1)
                        }
                        Text(title)
                            .font(PPFont.body(13, .semibold))
                            .foregroundStyle(note.hasPDF ? c.ink : c.muted)
                            .lineLimit(3)
                            .minimumScaleFactor(0.85)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(c.bg, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                    .padding(EdgeInsets(top: 0, leading: 19, bottom: 9, trailing: 8))
                }
                .overlay(alignment: .topLeading) {
                    Text(note.code.isEmpty ? "•" : note.code)
                        .font(PPFont.mono(12.5, .semibold))
                        .foregroundStyle(tone)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(tone, lineWidth: 1))
                        .padding(.leading, 19)
                        .padding(.top, 9)
                }
                .overlay(alignment: .leading) { Rectangle().fill(tone).frame(width: 11) }
                .clipShape(shape)
                .overlay(shape.stroke(c.line2.opacity(0.8), lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 5) {
                        if saved.contains(note.id) {
                            Image(systemName: "arrow.down.circle.fill").font(.footnote).foregroundStyle(c.muted)
                        }
                        if m != nil {
                            RoundedRectangle(cornerRadius: 3).fill(coverFill(band(m))).frame(width: 13, height: 13)
                        }
                        if finished {
                            Image(systemName: "checkmark.circle.fill").font(.body).foregroundStyle(c.ok)
                        }
                    }
                    .padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    if !finished && last > 0 {
                        BookRibbon().fill(c.dark ? c.ink : Color(hex: 0x141414)).frame(width: 11, height: 30).padding(.trailing, 9 + (saved.contains(note.id) ? 20 : 0) + (m != nil ? 19 : 0))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Syllabus.shortSubject(note.subject)), \(note.code) \(title), \(status)\(m == nil ? "" : ", \(band(m)), \(Int((m ?? 0).rounded())) percent")\(saved.contains(note.id) ? ", saved on this \(PPDevice.noun)" : "")")
        .accessibilityAddTraits(.isButton)
    }
}

/// A book or notebook standing up: tight corners at the spine, rounder ones at the open edge.
private struct BookShape: Shape {
    var spine: CGFloat = 4
    var corner: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = corner, l = spine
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
