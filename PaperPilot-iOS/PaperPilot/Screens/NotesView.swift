import SwiftUI
import PDFKit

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

    @State private var notes: [Note] = []
    @State private var loading = true
    @State private var error: String?
    @State private var subject = ""
    @State private var reading: Note?
    @State private var showReader = false
    @State private var demoOpened = false

    private var subjects: [String] {
        var seen: [String] = []
        for n in notes where !n.subject.isEmpty && !seen.contains(n.subject) { seen.append(n.subject) }
        return seen.sorted()
    }

    private var shelves: [SubjectShelf] {
        var out: [SubjectShelf] = []
        for name in subjects where subject.isEmpty || subject == name {
            let mine = notes.filter { $0.subject == name }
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
                    a.code.compare(b.code, options: .numeric) == .orderedAscending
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
        for n in notes where n.hasPDF {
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
                Text("Notes")
                    .font(PPFont.display(28, .semibold))
                    .foregroundStyle(c.ink)
                    .accessibilityAddTraits(.isHeader)
                if loading && notes.isEmpty {
                    LoadingView()
                } else if let error = error, notes.isEmpty {
                    MessageView(title: "Couldn't load notes", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                } else if notes.isEmpty {
                    MessageView(title: "No notes yet", message: "Notes for your subjects will appear here.")
                } else {
                    if subjects.count > 1 { subjectChips }
                    if let n = resume { resumeCard(n) }
                    ForEach(shelves) { shelf in
                        shelfView(shelf)
                    }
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
    }

    private func takeSubject() {
        guard let s = app.notesSubject else { return }
        app.notesSubject = nil
        subject = subjects.contains(s) ? s : ""
    }

    private func demoJump() {
        if !app.api.demo || demoOpened || Launch.screen != "reader" { return }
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
                    Chip(Syllabus.shortSubject(name), selected: subject == name, icon: Syllabus.symbol(name)) { subject = name }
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
                Image(systemName: Syllabus.symbol(shelf.subject)).font(.system(size: 15, weight: .medium)).foregroundStyle(c.ink)
                Text(Syllabus.shortSubject(shelf.subject)).font(PPFont.display(19, .semibold)).foregroundStyle(c.ink)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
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

// MARK: Reader

/// Reads a note's PDF and remembers the page, here and on the website.
struct NoteReaderView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    let note: Note
    let startPage: Int

    @State private var document: PDFDocument?
    @State private var error: String?
    @State private var page = 1
    @State private var pages = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            if let doc = document {
                PDFKitView(document: doc, startPage: startPage, background: UIColor(c.surface2)) { current, total in
                    if current != page || total != pages {
                        page = current
                        pages = total
                        app.rememberRead(noteID: note.id, page: current, pageCount: total)
                    }
                }
                .ignoresSafeArea(edges: .bottom)
                Text("\(page) / \(pages)")
                    .font(PPFont.mono(12, .semibold))
                    .foregroundStyle(c.onPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(c.primary.opacity(0.9), in: Capsule())
                    .padding(.bottom, 14)
                    .accessibilityLabel("Page \(page) of \(pages)")
            } else if let error = error {
                MessageView(title: "Couldn't open this note", message: error, actionLabel: "Try again") {
                    Task { await load() }
                }
                .frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 12) {
                    ProgressView().tint(c.accent)
                    Text("Opening the note").font(PPFont.body(14)).foregroundStyle(c.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ppPage(c)
        .navigationTitle(note.code.isEmpty ? Syllabus.shortSubject(note.subject) : note.code)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !note.topic.isEmpty {
                    Button("Practise") {
                        app.openBank(BankRequest(subject: note.subject, topic: note.topic))
                    }
                }
            }
        }
        .task { if document == nil { await load() } }
    }

    private func load() async {
        error = nil
        do {
            let data = try await app.api.notePDF(id: note.id)
            guard let doc = PDFDocument(data: data), doc.pageCount > 0 else {
                error = "The PDF couldn't be read."
                return
            }
            pages = doc.pageCount
            page = min(max(1, startPage), doc.pageCount)
            document = doc
            app.rememberRead(noteID: note.id, page: page, pageCount: doc.pageCount)
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let startPage: Int
    let background: UIColor
    let onPage: (Int, Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPage: onPage) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = background
        view.document = document
        NotificationCenter.default.addObserver(
            context.coordinator,
            selector: #selector(Coordinator.pageChanged(_:)),
            name: .PDFViewPageChanged,
            object: view
        )
        if startPage > 1, let target = document.page(at: startPage - 1) {
            DispatchQueue.main.async { view.go(to: target) }
        }
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        view.backgroundColor = background
        context.coordinator.onPage = onPage
    }

    static func dismantleUIView(_ view: PDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    final class Coordinator: NSObject {
        var onPage: (Int, Int) -> Void

        init(onPage: @escaping (Int, Int) -> Void) {
            self.onPage = onPage
        }

        @objc func pageChanged(_ notification: Notification) {
            guard let view = notification.object as? PDFView,
                  let doc = view.document,
                  let current = view.currentPage else { return }
            onPage(doc.index(for: current) + 1, doc.pageCount)
        }
    }
}
