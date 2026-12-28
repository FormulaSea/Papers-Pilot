import SwiftUI
import UIKit

/// Works through a set of questions: swipe or use the bar at the bottom.
struct QuestionPagerView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let route: PagerRoute
    @State private var index: Int
    @State private var started = Date()
    @State private var booklets: [Booklet] = []
    @State private var openBooklet: Booklet?
    @State private var sessionGrades: [Int: (status: String, earned: Int, possible: Int)] = [:]
    @State private var handedIn = false
    @State private var handingIn = false
    @StateObject private var tools = QuestionTools()

    /// The official booklet allowed for the question on screen, if any.
    private var booklet: Booklet? {
        guard index < count else { return nil }
        let q = route.questions[index]
        return booklets.first(where: { $0.matches(subject: q.subject, paper: q.paper, year: q.year) })
    }

    init(route: PagerRoute) {
        self.route = route
        _index = State(initialValue: min(max(0, route.start), max(0, route.questions.count - 1)))
    }

    private var count: Int { route.questions.count }

    /// IB papers allow roughly a minute and a half per mark.
    private var allowed: TimeInterval {
        let marks = route.questions.reduce(0) { $0 + max(1, $1.marks) }
        return max(300, Double(marks) * 90)
    }

    var body: some View {
        VStack(spacing: 0) {
            if route.timed {
                HStack(spacing: 10) {
                    TimelineView(.periodic(from: started, by: 1)) { context in
                        IncenseClock(started: started, length: allowed, elapsed: context.date.timeIntervalSince(started))
                    }
                    if !sessionGrades.isEmpty {
                        Button {
                            Task { await handIn() }
                        } label: {
                            Text(handedIn ? "Saved" : (handingIn ? "Saving..." : "Hand in"))
                                .font(PPFont.body(13, .semibold))
                                .foregroundStyle(handedIn ? c.ok : c.onPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(handedIn ? c.okSoft : c.accent, in: Capsule())
                        }
                        .buttonStyle(PressStyle())
                        .disabled(handedIn || handingIn)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(c.paper)
                .overlay(alignment: .bottom) { Rectangle().fill(c.line).frame(height: 1) }
            }
            if count > 1 { progress }
            TabView(selection: $index) {
                ForEach(Array(route.questions.enumerated()), id: \.offset) { i, q in
                    QuestionDetailView(question: q, onGraded: { qid, status, earned, possible in
                        sessionGrades[qid] = (status, earned, possible)
                    }, number: i + 1, tools: tools)
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ppBottomBar { bottomBar }
            .onAppear { if index < count { tools.reset(for: route.questions[index].id) } }
            .onChange(of: index) { i in
                if i < count { tools.reset(for: route.questions[i].id) }
            }
        }
        .ppPage(c)
        .navigationTitle(count == 0 ? route.title : "\(index + 1) of \(count)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(topicTitle)
                        .font(PPFont.body(16, .semibold))
                        .foregroundStyle(c.ink)
                        .lineLimit(1)
                    if count > 0 {
                        Text("\(index + 1) of \(count)")
                            .font(PPFont.mono(10.5))
                            .foregroundStyle(c.muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if let b = booklet {
                    Button {
                        openBooklet = b
                    } label: {
                        Image(systemName: "book.closed")
                    }
                    .accessibilityLabel(b.shortLabel)
                }
                if index < count {
                    PagerActions(question: route.questions[index])
                }
            }
        }
        .sheet(item: $openBooklet) { b in
            BookletSheet(booklet: b)
                .environmentObject(app)
                .environment(\.pp, c)
        }
        .task {
            booklets = await Booklets.all(app.api)
            if app.api.demo && Launch.screen == "booklet" { openBooklet = booklet }
        }
        .onDisappear {
            if route.timed && !handedIn && !sessionGrades.isEmpty {
                Task { await handIn(silent: true) }
            }
        }
    }

    private var topicTitle: String {
        guard index < count else { return route.title }
        let t = Syllabus.title(route.questions[index].topic)
        return t.isEmpty ? route.title : t
    }

    /// One segment per question, coloured by how it went (as on the website); the current one is outlined.
    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            if count <= 20 {
                HStack(spacing: 4) {
                    ForEach(0..<count, id: \.self) { i in
                        let q = route.questions[i]
                        let st = sessionGrades[q.id]?.status ?? q.status
                        Capsule()
                            .fill(i == index ? c.paper : segment(st))
                            .overlay(Capsule().strokeBorder(i == index ? c.ink : Color.clear, lineWidth: 2))
                            .frame(height: 7)
                    }
                }
                HStack(spacing: 12) {
                    legend(c.ok, "Full")
                    legend(c.warn, "Partly")
                    legend(c.bad, "Missed")
                    legend(c.line, "Not yet")
                }
            } else {
                AccentBar(value: Double(index + 1) / Double(max(1, count)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .ppGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), fallback: c.paper, border: c.line)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(alignment: .top) {
            if index < count {
                SubjectBanner(subject: route.questions[index].subject, height: 110)
                    .opacity(0.35)
                    .allowsHitTesting(false)
            }
        }
        .animation(PPMotion.anim(PPMotion.medium, reduced: reduceMotion), value: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Question \(index + 1) of \(count)")
    }

    private func segment(_ status: String) -> Color {
        switch status {
        case "correct": return c.ok
        case "partial": return c.warn
        case "wrong": return c.bad
        default: return c.line
        }
    }

    private func legend(_ colour: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3).fill(colour).frame(width: 9, height: 9)
            Text(title).font(PPFont.body(11)).foregroundStyle(c.muted)
        }
    }

    private func handIn(silent: Bool = false) async {
        if handedIn || handingIn || sessionGrades.isEmpty { return }
        handingIn = true
        let vals = Array(sessionGrades.values)
        let correct = vals.filter { $0.status == "correct" }.count
        let partial = vals.filter { $0.status == "partial" }.count
        let wrong = vals.filter { $0.status == "wrong" }.count
        let earned = vals.reduce(0) { $0 + $1.earned }
        let possible = vals.reduce(0) { $0 + $1.possible }
        let elapsed = max(1, Int(Date().timeIntervalSince(started)))
        let subjectName = route.questions.first?.subject ?? ""
        let body: [String: Any] = [
            "pack_title": route.title,
            "subject_name": subjectName,
            "mode": route.timed ? "timed" : "practice",
            "question_count": vals.count,
            "correct_count": correct,
            "partial_count": partial,
            "wrong_count": wrong,
            "marks_earned": earned,
            "marks_possible": possible,
            "total_marks": possible,
            "duration_sec": elapsed,
        ]
        do {
            _ = try await app.api.post("/api/sessions", body)
            handedIn = true
            if !silent {
                app.show("Session saved: \(correct) right, \(partial) partly, \(wrong) missed")
            }
        } catch {
            if !silent { app.show(error.localizedDescription) }
        }
        handingIn = false
    }

    /// One bar for everything: Previous, the question's tools, Next (the website's card footer).
    private var bottomBar: some View {
        HStack(spacing: 8) {
            roundButton("chevron.left", "Previous question", enabled: index > 0) {
                PPMotion.with(PPMotion.medium, reduced: reduceMotion) { index = max(0, index - 1) }
            }
            PPGlassGroup {
                HStack(spacing: 2) {
                    toolButton("doc.text", "Markscheme", on: tools.showMS) { tools.showMS.toggle() }
                    toolButton("pencil.tip", "Write", on: tools.writing) { tools.writing.toggle() }
                    toolButton("square.split.1x2", "Space", on: tools.space) { tools.space.toggle() }
                    toolButton("note.text", "Note", on: tools.note) { tools.note.toggle() }
                }
                .padding(3)
                .ppGlass(in: Capsule(), interactive: true, fallback: c.paper, border: c.line)
            }
            roundButton("chevron.right", "Next question", enabled: index < count - 1, primary: true) {
                PPMotion.with(PPMotion.medium, reduced: reduceMotion) { index = min(count - 1, index + 1) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            if !PPGlass.isOn {
                c.bg.overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
            }
        }
    }

    private func toolButton(_ icon: String, _ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            PPMotion.with(PPMotion.short, reduced: reduceMotion) { action() }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: icon).font(.body.weight(.semibold))
                Text(title).font(PPFont.body(10.5, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? c.onPrimary : c.ink)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(on ? c.primary : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func roundButton(_ icon: String, _ label: String, enabled: Bool, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if primary {
                    // The one dark button on the screen: Next.
                    Image(systemName: icon)
                        .font(.body.weight(.bold))
                        .foregroundStyle(c.onPrimary)
                        .frame(width: 54, height: 54)
                        .background(c.primary, in: Circle())
                } else {
                    Image(systemName: icon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(c.ink)
                        .frame(width: 54, height: 54)
                        .ppGlass(in: Circle(), interactive: true, fallback: c.paper, border: c.line)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

/// What the bottom bar has switched on for the question on screen.
@MainActor
final class QuestionTools: ObservableObject {
    @Published var current = 0
    @Published var showMS = false
    @Published var writing = false
    @Published var space = false
    @Published var note = false

    func reset(for id: Int) {
        if current == id { return }
        current = id
        showMS = false
        writing = false
        space = false
        note = false
        PencilPicker.shared.hideActive()
    }
}

/// Bookmark and add-to-pack buttons for the question on screen.
private struct PagerActions: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @ObservedObject var question: Question

    var body: some View {
        Button {
            question.bookmarked.toggle()
            let payload: [String: Any] = ["is_bookmarked": question.bookmarked, "user_notes": question.userNotes]
            let id = question.id
            Task { _ = try? await app.api.post("/api/bank/question/\(id)/user-state", payload) }
        } label: {
            Image(systemName: question.bookmarked ? "bookmark.fill" : "bookmark")
        }
        .accessibilityLabel(question.bookmarked ? "Remove bookmark" : "Bookmark")
        Button {
            app.togglePack(question)
        } label: {
            Image(systemName: app.inPack(question) ? "text.badge.checkmark" : "text.badge.plus")
        }
        .accessibilityLabel(app.inPack(question) ? "Remove from pack" : "Add to pack")
    }
}

/// One question: the paper, your answer, the markscheme, and how it went.
struct QuestionDetailView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var question: Question
    var onGraded: ((Int, String, Int, Int) -> Void)? = nil
    /// Position in the set, shown as "Q3" in the subject's colour.
    var number: Int? = nil
    /// The pager's bottom bar (Markscheme, Write, Space, Note).
    @ObservedObject var tools: QuestionTools

    @State private var revealed = false
    @State private var zoomed = false
    @State private var pick: String?
    @State private var busy = false
    @State private var markedHere = false
    @State private var passID = ""
    @State private var opened = Date()
    @State private var note = ""
    @State private var noteLoaded = false
    private var isCurrent: Bool { tools.current == question.id }
    /// A finger writes on the question and the working space (Apple Pencil always does).
    private var writing: Bool { isCurrent && tools.writing }
    /// The working space shows when asked for, or when it already holds writing.
    private var showSpace: Bool { (isCurrent && tools.space) || !workPencil.empty || webInkLoaded }
    private var showNote: Bool { (isCurrent && tools.note) || !question.userNotes.isEmpty }
    /// The markscheme opens as a sheet, except on a landscape iPad where it sits beside the question.
    private var msSheet: Binding<Bool> {
        Binding(
            get: { isCurrent && tools.showMS && !layout.extraWide },
            set: { if !$0 { tools.showMS = false } }
        )
    }
    @StateObject private var paperPencil = PencilController()
    @StateObject private var workPencil = PencilController()
    @StateObject private var inkTools = InkTools()
    @State private var webInk = InkDoc()
    @State private var webInkRevision = 0
    @State private var webInkLoaded = false
    @State private var extraRoom: CGFloat = 0
    @State private var confirmClear = false
    @State private var sessionGrade = ""
    @State private var errorTag = ""

    private let mistakeTags = ["Concept gap", "Calculation slip", "Misread question", "Units / sig figs", "Algebra / Sign", "Time Pressure"]

    private var hasKeyedMCQ: Bool {
        question.isMCQ && !question.effectiveMcqAnswer.isEmpty
    }

    /// The question and how you answer it.
    @ViewBuilder
    private var questionPart: some View {
        header
        if writing { writeBar }
        paper
        if question.isMCQ { options }
        if showSpace { workingSpace }
        if showNote && !layout.extraWide { noteBox }
    }

    /// The markscheme, marking and your note.
    /// Landscape iPad: the markscheme column, like the website's split.
    @ViewBuilder
    private var answerPart: some View {
        if revealed || (isCurrent && tools.showMS) {
            markschemeAndMarking
        } else if hasKeyedMCQ {
            Text("Pick A, B, C, or D to check your answer.")
                .font(PPFont.body(13.5))
                .foregroundStyle(c.muted)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
        } else {
            PPButton("Show markscheme", kind: .primary, icon: "eye", expand: true, height: 50) {
                tools.showMS = true
            }
        }
        if showNote { noteBox }
    }

    @ViewBuilder
    private var markschemeAndMarking: some View {
        markscheme
        if !hasKeyedMCQ {
            marking
        } else if markedHere && (sessionGrade == "wrong" || sessionGrade == "partial") {
            mistakeTagRow
        }
    }

    /// The markscheme over the bottom half: the question stays readable above it.
    private var markschemeSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                markschemeAndMarking
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .background(c.bg.ignoresSafeArea())
        .environmentObject(app)
        .environment(\.pp, c)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .modifier(SheetKeepsPageLive())
    }

    var body: some View {
        ScrollView {
            Group {
                if layout.extraWide {
                    // Landscape iPad: question on the left, answer on the right.
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 16) { questionPart }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        VStack(alignment: .leading, spacing: 16) { answerPart }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        questionPart
                        if hasKeyedMCQ && revealed { markschemeAndMarking }
                    }
                }
            }
            .padding(layout.wide ? 28 : 20)
            .ppContentWidth(wide: layout.extraWide ? 1240 : 820)
        }
        .scrollDismissesKeyboard(.interactively)
        .confirmationDialog("Clear your writing on this question?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                paperPencil.clear()
                workPencil.clear()
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: msSheet) { markschemeSheet }
        .fullScreenCover(isPresented: $zoomed) {
            ScanZoomView(urls: question.questionImages) { zoomed = false }
        }
        .onChange(of: tools.showMS) { on in
            if on && isCurrent { revealed = true }
        }
        .task {
            if app.api.demo && Launch.screen == "scratchpad" && isCurrent { tools.writing = true }
            if app.api.demo && Launch.screen == "msheet" && isCurrent {
                try? await Task.sleep(nanoseconds: 600_000_000)
                tools.showMS = true
            }
            await loadWebInk()
        }
        .onAppear {
            opened = Date()
            if !noteLoaded {
                note = question.userNotes
                noteLoaded = true
            }
        }
    }

    // MARK: Parts

    private var header: some View {
        let tone = BannerArt.tone(question.subject, dark: c.dark)
        let diff = question.difficulty.lowercased()
        let dots = diff == "easy" ? 1 : (diff == "medium" ? 2 : (diff == "hard" ? 3 : 0))
        let diffColour = diff == "easy" ? c.ok : (diff == "hard" ? c.bad : c.warn)
        let paperName = question.paper.isEmpty ? "" : (question.paper.lowercased().hasPrefix("paper") ? question.paper : "Paper \(question.paper)")
        return VStack(alignment: .leading, spacing: 8) {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                Text(number.map { "Q\($0)" } ?? Syllabus.shortSubject(question.subject))
                    .font(PPFont.body(12, .bold))
                    .foregroundStyle(c.dark ? c.bg : .white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(tone, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                if !paperName.isEmpty {
                    Text(paperName).font(PPFont.body(13, .semibold)).foregroundStyle(c.ink)
                }
                if !question.level.isEmpty { LevelTag(level: question.level) }
                if dots > 0 {
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { k in
                            Circle().fill(k < dots ? diffColour : c.line2).frame(width: 6, height: 6)
                        }
                        Text(question.difficulty.capitalized).font(PPFont.body(12, .semibold)).foregroundStyle(diffColour).padding(.leading, 3)
                    }
                }
                if question.marks > 0 {
                    Text(question.marks == 1 ? "1 mark" : "\(question.marks) marks")
                        .font(PPFont.body(12, .semibold))
                        .foregroundStyle(c.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(c.surface2, in: Capsule())
                }
                // An earlier result stays hidden until you mark it again, so a revisit is a fair attempt.
                if markedHere {
                    HStack(spacing: 5) {
                        Image(systemName: StatusLook.icon(sessionGrade)).font(.footnote)
                        Text(StatusLook.label(sessionGrade)).font(PPFont.body(12.5, .medium))
                    }
                    .foregroundStyle(StatusLook.color(sessionGrade, c))
                }
            }
            MonoLabel(question.sourceLine.isEmpty ? Syllabus.shortSubject(question.subject) : question.sourceLine)
            Text(question.topic.isEmpty ? Syllabus.shortSubject(question.subject) : question.topic)
                .font(PPFont.display(19, .semibold))
                .foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var detailLine: String {
        var parts: [String] = [Syllabus.shortSubject(question.subject) + (question.level.isEmpty ? "" : " \(question.level)")]
        if question.marks > 0 { parts.append(question.marks == 1 ? "1 mark" : "\(question.marks) marks") }
        if !question.difficulty.isEmpty { parts.append(question.difficulty.capitalized) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var paper: some View {
        if !question.questionImages.isEmpty && MathMarkup.isEmpty(question.text) {
            // A scan: edge to edge, slices joined, so it reads as one sheet at a useful size.
            ScanSheet(urls: question.questionImages)
                .padding(.horizontal, layout.wide ? 0 : -12)
                .overlay(alignment: .topTrailing) {
                    Button {
                        zoomed = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(c.ink.opacity(0.8))
                            .frame(width: 44, height: 44)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .zIndex(2)
                    .accessibilityLabel("Zoom the question")
                }
                .overlay {
                    PencilSurface(key: "qp-\(question.id)", dark: false, controller: paperPencil, writing: writing, showsPalette: true)
                }
                .overlay {
                    if writing {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(c.accent, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            textPaper
        }
    }

    private var textPaper: some View {
        PPCard {
            VStack(alignment: .leading, spacing: 12) {
                if !question.questionImages.isEmpty {
                    ScanSheet(urls: question.questionImages, corner: 8)
                }
                if !MathMarkup.isEmpty(question.text) {
                    MathBlock(text: question.text, size: 17)
                }
                if question.questionImages.isEmpty && MathMarkup.isEmpty(question.text) {
                    Text("This question has no text yet.").font(PPFont.body(14)).foregroundStyle(c.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Write straight on the question, as on paper.
        .overlay {
            PencilSurface(key: "qp-\(question.id)", dark: c.dark, controller: paperPencil, writing: writing, showsPalette: true)
        }
        .overlay {
            if writing {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(c.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Write mode: a finger writes too and the page holds still. Apple Pencil always writes.
    private var writeBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil.tip").foregroundStyle(c.accent)
            Text("Finger and Pencil write").font(PPFont.body(13.5, .medium)).foregroundStyle(c.ink)
            Spacer(minLength: 4)
            Button { PencilPicker.shared.undo() } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Undo")
            Button { PencilPicker.shared.redo() } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Redo")
            if !(paperPencil.empty && workPencil.empty) {
                Button("Clear") { confirmClear = true }
                    .font(PPFont.body(13.5, .medium))
                    .foregroundStyle(c.muted)
                    .frame(minHeight: 44)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(c.ink)
        .padding(.horizontal, 12)
        .background(c.accent.opacity(0.08), in: Capsule())
    }

    /// Room to work the answer out, right under the question. Handwriting from the
    /// website or Android shows underneath, read-only; yours stays on this device.
    private var workingSpace: some View {
        let base: CGFloat = layout.wide ? 460 : 340
        let paperColour = c.paper
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                MonoLabel("Working")
                Spacer()
                Text(writing ? "Finger and Pencil write" : "Apple Pencil writes · tap Write to use a finger")
                    .font(PPFont.body(11.5))
                    .foregroundStyle(c.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            ZStack {
                paperColour
                Canvas { ctx, size in
                    var y: CGFloat = 32
                    while y < size.height {
                        ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(c.ink.opacity(0.06)))
                        y += 32
                    }
                }
                .allowsHitTesting(false)
                if webInkLoaded {
                    InkSurface(doc: webInk, tools: inkTools, invertDark: c.dark, revision: webInkRevision, editable: false) {}
                        .allowsHitTesting(false)
                }
                PencilSurface(key: "q-\(question.id)", dark: c.dark, controller: workPencil, writing: writing)
            }
            .frame(height: base + extraRoom)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(writing ? c.accent : c.line2, lineWidth: writing ? 2 : 1))
            HStack {
                Text("Saved on this \(PPDevice.noun)").font(PPFont.body(12)).foregroundStyle(c.muted)
                Spacer()
                Button {
                    PPMotion.with(PPMotion.medium, reduced: reduceMotion) { extraRoom += layout.wide ? 360 : 280 }
                } label: {
                    Label("More room", systemImage: "plus").font(PPFont.body(13.5, .medium)).foregroundStyle(c.ink)
                        .frame(minHeight: 40)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func loadWebInk() async {
        if webInkLoaded { return }
        let path = "/api/bank/question/\(question.id)/scratchpad"
        if let d = try? await app.api.get(path) {
            webInk.objects = d["objects"].list.map { $0.dict }
            webInk.updatedAt = d["updated_at"].string
        }
        webInk.applyOfflinePending(path: path)
        webInkLoaded = !webInk.objects.isEmpty
        webInkRevision += 1
    }

    private var options: some View {
        HStack(spacing: 10) {
            ForEach(["A", "B", "C", "D"], id: \.self) { letter in
                optionButton(letter)
            }
        }
    }

    private func optionButton(_ letter: String) -> some View {
        let answer = question.effectiveMcqAnswer
        let chosen = pick == letter
        let right = revealed && !answer.isEmpty && letter == answer
        let wrong = revealed && chosen && !answer.isEmpty && letter != answer
        let locked = busy || markedHere || revealed || (pick != nil && !answer.isEmpty)
        let fill: Color = right ? c.okSoft : (wrong ? c.badSoft : (chosen ? c.accentSoft : c.paper))
        let edge: Color = right ? c.ok : (wrong ? c.bad : (chosen ? c.accent : c.line2))
        return Button {
            choose(letter)
        } label: {
            Text(letter)
                .font(PPFont.display(18, .semibold))
                .foregroundStyle(c.ink)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(edge, lineWidth: chosen || right ? 2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(locked)
        .accessibilityLabel("Option \(letter)\(right ? ", correct answer" : (wrong ? ", your answer, incorrect" : (chosen ? ", selected" : "")))")
    }

    /// The markscheme as a ruled slip, as on the website.
    private var markscheme: some View {
        let cream = c.dark ? c.surface2 : Color(hex: 0xFBF4E6)
        let rule = c.dark ? c.line : Color(hex: 0xB97828).opacity(0.18)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "pencil").font(.caption.weight(.semibold)).foregroundStyle(c.accent)
                Text("MARKSCHEME\(question.marks > 0 ? " · \(question.marks) MARK\(question.marks == 1 ? "" : "S")" : "")")
                    .font(PPFont.mono(10.5, .semibold))
                    .tracking(0.8)
                    .foregroundStyle(c.accent)
                Spacer()
                if question.isMCQ && !question.effectiveMcqAnswer.isEmpty {
                    Text("Answer \(question.effectiveMcqAnswer)").font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                }
                Button {
                    PPMotion.with(PPMotion.medium, reduced: reduceMotion) {
                        revealed = false
                        tools.showMS = false
                    }
                } label: {
                    Text("Hide").font(PPFont.body(13, .medium)).underline().foregroundStyle(c.ink)
                }
                .frame(minHeight: 36)
            }
            if !question.markschemeImages.isEmpty {
                ScanSheet(urls: question.markschemeImages, corner: 8)
            }
            if !MathMarkup.isEmpty(question.answer) {
                MathBlock(text: question.answer, size: 16)
            }
            if question.markschemeImages.isEmpty && MathMarkup.isEmpty(question.answer) && !(question.isMCQ && !question.effectiveMcqAnswer.isEmpty) {
                Text("Official markscheme not synced for this question yet.").font(PPFont.body(14)).foregroundStyle(c.muted)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                cream
                Canvas { ctx, size in
                    var y: CGFloat = 44
                    while y < size.height {
                        ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(rule))
                        y += 28
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(c.dark ? c.line : Color(hex: 0xEFDDBB), lineWidth: 1))
    }

    private var marking: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How did it go?").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                markButton("correct", "Full marks", question.marks > 0 ? "\(question.marks) / \(question.marks)" : "All of it", "checkmark")
                markButton("partial", "Partly", "Some marks", "equal")
                markButton("wrong", "Review it", "Missed it", "xmark")
            }
            if markedHere && (sessionGrade == "wrong" || sessionGrade == "partial") {
                mistakeTagRow
            }
        }
    }

    private var mistakeTagRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What slipped? Tags feed your mistake patterns.").font(PPFont.body(12.5)).foregroundStyle(c.muted)
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(mistakeTags, id: \.self) { tag in
                    Chip(tag, selected: errorTag == tag) {
                        let previous = errorTag
                        let next = (errorTag == tag) ? "" : tag
                        errorTag = next
                        Task { await updateErrorTag(next, previous: previous) }
                    }
                }
            }
        }
    }

    private func markButton(_ status: String, _ title: String, _ sub: String, _ icon: String) -> some View {
        let on = markedHere && sessionGrade == status
        // Once graded in this sitting, lock same-status repeat taps, lock downgrades from correct, and lock upgrades to correct.
        let locked = markedHere && (
            sessionGrade == status ||
            sessionGrade == "correct" ||
            ((sessionGrade == "wrong" || sessionGrade == "partial") && status == "correct")
        )
        let tone = StatusLook.color(status, c)
        return Button {
            Task { await mark(status) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tone)
                    .frame(width: 28, height: 28)
                    .background(tone.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title).font(PPFont.body(13.5, .semibold)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.8)
                Text(sub).font(PPFont.body(11)).foregroundStyle(c.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 78)
            .background(on ? tone.opacity(0.12) : c.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? tone : c.line, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(busy || locked)
        .opacity(locked && !on ? 0.4 : 1)
        .accessibilityLabel("\(title), \(sub)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var noteBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonoLabel("My note")
            TextField("What to remember next time", text: $note, axis: .vertical)
                .lineLimit(1...5)
                .font(PPFont.body(15))
                .foregroundStyle(c.ink)
                .padding(12)
                .background(c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.line2, lineWidth: 1))
            if note != question.userNotes {
                PPButton("Save note", icon: "square.and.arrow.down") { saveNote() }
            }
        }
    }

    // MARK: Actions

    private func choose(_ letter: String) {
        let answer = question.effectiveMcqAnswer
        if busy || markedHere || revealed || (pick != nil && !answer.isEmpty) { return }
        pick = letter
        if answer.isEmpty { return }
        PPMotion.with(PPMotion.medium, reduced: reduceMotion) { revealed = true }
        Task { await mark(letter == answer ? "correct" : "wrong", mcqLetter: letter) }
    }

    private func mark(_ status: String, mcqLetter: String? = nil) async {
        if busy { return }
        if markedHere {
            if sessionGrade == status || sessionGrade == "correct" { return }
            if (sessionGrade == "wrong" || sessionGrade == "partial") && status == "correct" { return }
        }
        let previous = question.status
        let fresh = !markedHere
        if fresh {
            let micros = Int(Date().timeIntervalSince1970 * 1_000_000)
            passID = "app-" + String(micros, radix: 36) + "-\(question.id)"
        }
        let possible = max(1, question.marks)
        var earned = 0
        if status == "correct" {
            earned = possible
        } else if status == "partial" {
            earned = (possible + 1) / 2
        }
        var body: [String: Any] = [
            "status": status,
            "error_tag": errorTag,
            "marks_earned": earned,
            "duration_sec": max(0, Int(Date().timeIntervalSince(opened))),
            "pass_id": passID,
            "update_latest": !fresh,
        ]
        if let letter = mcqLetter {
            body["notes"] = "MCQ:\(letter)"
        }
        busy = true
        question.status = status
        do {
            let d = try await app.api.post("/api/bank/question/\(question.id)/attempt", body)
            if d["question"].exists { question.merge(d["question"]) }
            markedHere = true
            sessionGrade = status
            onGraded?(question.id, status, earned, possible)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch {
            question.status = previous
            app.show(error.localizedDescription)
        }
        busy = false
    }

    private func updateErrorTag(_ tag: String, previous: String) async {
        guard markedHere, !passID.isEmpty, !sessionGrade.isEmpty else { return }
        let possible = max(1, question.marks)
        let earned = sessionGrade == "partial" ? (possible + 1) / 2 : 0
        var body: [String: Any] = [
            "status": sessionGrade,
            "error_tag": tag,
            "marks_earned": earned,
            "duration_sec": max(0, Int(Date().timeIntervalSince(opened))),
            "pass_id": passID,
            "update_latest": true,
        ]
        if tag.isEmpty { body["clear_error_tag"] = true }
        if let letter = pick { body["notes"] = "MCQ:\(letter)" }
        do {
            _ = try await app.api.post("/api/bank/question/\(question.id)/attempt", body)
        } catch let e as APIError where !e.offline {
            if errorTag == tag { errorTag = previous }
            app.show(e.localizedDescription)
        } catch {
            // Offline or cancelled: leave optimistic UI state
        }
    }

    private func saveNote() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        question.userNotes = text
        note = text
        let payload: [String: Any] = ["is_bookmarked": question.bookmarked, "user_notes": text]
        let id = question.id
        Task {
            do {
                _ = try await app.api.post("/api/bank/question/\(id)/user-state", payload)
                app.show("Note saved")
            } catch {
                app.show(error.localizedDescription)
            }
        }
    }
}


/// On iOS 16.4 and later the question stays usable behind a half-height markscheme.
private struct SheetKeepsPageLive: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationContentInteraction(.scrolls)
        } else {
            content
        }
    }
}

/// A scanned question full screen: pinch to zoom, double-tap to zoom in or fit the width.
struct ScanZoomView: View {
    let urls: [String]
    let onClose: () -> Void
    @State private var images: [UIImage] = []

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if images.isEmpty {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZoomableImage(image: ScanZoomView.stitch(images))
                    .ignoresSafeArea()
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding(16)
            .accessibilityLabel("Close")
        }
        .task {
            var out: [UIImage] = []
            for u in urls {
                if let img = await ImageStore.shared.load(u) { out.append(img) }
            }
            images = out
        }
    }

    /// The slices drawn one under the other at the widest slice's width.
    static func stitch(_ parts: [UIImage]) -> UIImage {
        guard parts.count > 1 else { return parts.first ?? UIImage() }
        let width = parts.map { $0.size.width }.max() ?? 1
        let heights = parts.map { $0.size.height * width / max(1, $0.size.width) }
        let size = CGSize(width: width, height: heights.reduce(0, +))
        let r = UIGraphicsImageRenderer(size: size)
        return r.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            var y: CGFloat = 0
            for (img, h) in zip(parts, heights) {
                img.draw(in: CGRect(x: 0, y: y, width: width, height: h))
                y += h
            }
        }
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> UIScrollView {
        let sv = UIScrollView()
        sv.backgroundColor = .black
        sv.delegate = context.coordinator
        sv.maximumZoomScale = 5
        sv.showsHorizontalScrollIndicator = false
        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.backgroundColor = .white
        sv.addSubview(iv)
        context.coordinator.imageView = iv
        context.coordinator.scroll = sv
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        sv.addGestureRecognizer(tap)
        return sv
    }

    func updateUIView(_ sv: UIScrollView, context: Context) {
        DispatchQueue.main.async { context.coordinator.fit() }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        weak var scroll: UIScrollView?
        private var fitted = CGSize.zero

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        /// Fit the width; tall scans scroll down.
        func fit() {
            guard let sv = scroll, let iv = imageView, let img = iv.image, sv.bounds.width > 0 else { return }
            if fitted == sv.bounds.size { return }
            fitted = sv.bounds.size
            let w = sv.bounds.width
            let h = img.size.height * w / max(1, img.size.width)
            sv.zoomScale = 1
            iv.frame = CGRect(x: 0, y: 0, width: w, height: h)
            sv.contentSize = iv.frame.size
            sv.minimumZoomScale = min(1, sv.bounds.height / max(1, h))
            center()
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }

        private func center() {
            guard let sv = scroll, let iv = imageView else { return }
            let dx = max(0, (sv.bounds.width - iv.frame.width) / 2)
            let dy = max(0, (sv.bounds.height - iv.frame.height) / 2)
            sv.contentInset = UIEdgeInsets(top: dy, left: dx, bottom: dy, right: dx)
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let sv = scroll else { return }
            if sv.zoomScale > 1.01 {
                sv.setZoomScale(1, animated: true)
            } else {
                let p = g.location(in: imageView)
                let size = CGSize(width: sv.bounds.width / 2.5, height: sv.bounds.height / 2.5)
                sv.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}
