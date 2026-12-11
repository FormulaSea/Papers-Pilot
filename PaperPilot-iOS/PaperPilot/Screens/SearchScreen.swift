import SwiftUI

/// Search across questions and notes. On iPhone (iOS 18+) it is the tab bar's search
/// tab, which iOS 26 draws as its own glass button; on iPad it is a rail item.
struct SearchScreen: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @StateObject private var bank = BankModel()

    @State private var query = ""
    @State private var notes: [Note] = []
    @State private var notesLoaded = false
    @State private var route: PagerRoute?
    @State private var showPager = false
    @State private var reading: Note?
    @State private var showReader = false
    @State private var searched = ""

    private var noteHits: [Note] {
        let q = searched.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return [] }
        return Array(notes.filter { n in
            "\(n.code) \(n.title) \(n.subject) \(n.unit)".lowercased().contains(q)
        }.prefix(8))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Text("Search")
                    .font(PPFont.display(layout.wide ? 32 : 30, .semibold))
                    .foregroundStyle(c.ink)
                    .accessibilityAddTraits(.isHeader)
                if searched.isEmpty {
                    hint
                } else {
                    if !noteHits.isEmpty {
                        MonoLabel("Notes")
                        PPCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(noteHits.enumerated()), id: \.element.id) { index, n in
                                    noteRow(n, first: index == 0)
                                }
                            }
                        }
                    }
                    HStack {
                        MonoLabel(bank.loading && bank.questions.isEmpty ? "Questions · searching" : "Questions · \(bank.total)")
                        Spacer()
                    }
                    if bank.questions.isEmpty && !bank.loading {
                        Text("No questions match “\(searched)”.")
                            .font(PPFont.body(14))
                            .foregroundStyle(c.muted)
                    }
                    LazyVGrid(columns: ppGridColumns(layout, minimum: 380, spacing: 10), alignment: .leading, spacing: 10) {
                        ForEach(Array(bank.questions.enumerated()), id: \.element.id) { index, q in
                            Button {
                                route = PagerRoute(title: "Search", questions: bank.questions, start: index, timed: false)
                                showPager = true
                            } label: {
                                QuestionRow(question: q)
                            }
                            .buttonStyle(PressStyle())
                            .onAppear {
                                if index >= bank.questions.count - 3 { Task { await bank.loadMore() } }
                            }
                        }
                    }
                    if bank.loading { ProgressView().tint(c.accent).frame(maxWidth: .infinity, minHeight: 56) }
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, layout.wide ? 20 : 8)
            .padding(.bottom, 28)
            .ppContentWidth()
        }
        .scrollDismissesKeyboard(.immediately)
        .ppPage(c)
        .searchable(text: $query, prompt: "Questions, topics, notes")
        .onSubmit(of: .search) { run() }
        .onChange(of: query) { q in
            if q.trimmingCharacters(in: .whitespaces).isEmpty {
                searched = ""
                bank.questions = []
            }
        }
        .navigationDestination(isPresented: $showPager) {
            if let r = route { QuestionPagerView(route: r) }
        }
        .navigationDestination(isPresented: $showReader) {
            if let n = reading { NoteReaderView(note: n, startPage: 1) }
        }
        .task {
            if app.api.demo && Launch.screen == "search" && searched.isEmpty {
                query = "kinematics"
                run()
            }
        }
    }

    private func run() {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return }
        searched = q
        bank.browseAll = true
        bank.search = q
        Task { await bank.reload() }
        if !notesLoaded {
            Task {
                if let d = try? await app.api.get("/api/notes", query: ["source": "library"]) {
                    notes = d["notes"].list.map { Note($0) }
                    notesLoaded = true
                }
            }
        }
    }

    private var hint: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Search past-paper questions by words, codes or equations, and revision notes by topic.")
                .font(PPFont.body(15))
                .foregroundStyle(c.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(["Kinematics", "Ionic model", "Integration"], id: \.self) { s in
                    Chip(s, selected: false) {
                        query = s
                        run()
                    }
                }
            }
        }
    }

    private func noteRow(_ n: Note, first: Bool) -> some View {
        Button {
            if n.hasPDF {
                reading = n
                showReader = true
            } else {
                app.show("This note isn't ready yet.")
            }
        } label: {
            HStack(spacing: 12) {
                Text(n.code.isEmpty ? "·" : n.code)
                    .font(PPFont.mono(11.5, .semibold))
                    .foregroundStyle(c.accent)
                    .frame(width: 52, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Syllabus.title(n.title).isEmpty ? n.title : Syllabus.title(n.title))
                        .font(PPFont.body(15, .medium))
                        .foregroundStyle(c.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(Syllabus.shortSubject(n.subject)).font(PPFont.body(12.5)).foregroundStyle(c.muted)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.line2)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(c.line).frame(height: 1) }
        }
    }
}
