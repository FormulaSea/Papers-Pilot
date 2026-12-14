import SwiftUI
import UIKit

/// Works through a set of questions: swipe or use the bar at the bottom.
struct QuestionPagerView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    let route: PagerRoute
    @State private var index: Int
    @State private var started = Date()
    @State private var booklets: [Booklet] = []
    @State private var openBooklet: Booklet?
    @State private var sessionGrades: [Int: (status: String, earned: Int, possible: Int)] = [:]
    @State private var handedIn = false
    @State private var handingIn = false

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
                        FlightClock(departed: started, length: allowed, elapsed: context.date.timeIntervalSince(started))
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
                    }, number: i + 1)
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ppBottomBar { bottomBar }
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
                    legend(c.bad, "Review")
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
                    .opacity(0.8)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: index)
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

    private var bottomBar: some View {
        PPGlassGroup {
        HStack(spacing: 12) {
            PPButton("Back", icon: "chevron.left") {
                withAnimation { index = max(0, index - 1) }
            }
            .disabled(index == 0)
            .opacity(index == 0 ? 0.4 : 1)
            Spacer(minLength: 0)
            Text(count == 0 ? "" : "\(index + 1) / \(count)")
                .font(PPFont.mono(12))
                .foregroundStyle(c.muted)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .ppGlass(in: Capsule(), fallback: .clear)
            Spacer(minLength: 0)
            PPButton("Next", kind: .primary, trailingIcon: "chevron.right") {
                withAnimation { index = min(count - 1, index + 1) }
            }
            .disabled(index >= count - 1)
            .opacity(index >= count - 1 ? 0.4 : 1)
        }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background {
            // iOS 26 floats the buttons in glass over the page; before that
            // they sit on a paper strip.
            if !PPGlass.isOn {
                c.paper.overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
            }
        }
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
    @ObservedObject var question: Question
    var onGraded: ((Int, String, Int, Int) -> Void)? = nil
    /// Position in the set, shown as "Q3" in the subject's colour.
    var number: Int? = nil

    @State private var revealed = false
    @State private var pick: String?
    @State private var busy = false
    @State private var markedHere = false
    @State private var passID = ""
    @State private var opened = Date()
    @State private var note = ""
    @State private var noteLoaded = false
    /// A finger writes on the question and the working space (Apple Pencil always does).
    @State private var writing = false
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

    private let mistakeTags = ["Concept gap", "Algebra / Calc", "Misread", "Time / Careless", "GDC / Method"]

    private var hasKeyedMCQ: Bool {
        question.isMCQ && !question.effectiveMcqAnswer.isEmpty
    }

    /// The question and how you answer it.
    @ViewBuilder
    private var questionPart: some View {
        header
        writeBar
        paper
        if question.isMCQ { options }
        workingSpace
    }

    /// The markscheme, marking and your note.
    @ViewBuilder
    private var answerPart: some View {
        if revealed {
            markscheme
            if !hasKeyedMCQ {
                marking
            } else if markedHere && (sessionGrade == "wrong" || sessionGrade == "partial") {
                mistakeTagRow
            }
        } else if hasKeyedMCQ {
            Text("Pick A, B, C, or D above to check your answer.")
                .font(PPFont.body(13.5))
                .foregroundStyle(c.muted)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
        } else {
            PPButton("Show markscheme", kind: .primary, icon: "eye", expand: true, height: 50) {
                withAnimation(.easeOut(duration: 0.2)) { revealed = true }
            }
        }
        noteBox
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
                        answerPart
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
        .task {
            if app.api.demo && Launch.screen == "scratchpad" { writing = true }
            await loadWebInk()
        }
        .onDisappear { writing = false }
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
                        Image(systemName: StatusLook.icon(sessionGrade)).font(.system(size: 13))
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
            Button {
                withAnimation(.easeOut(duration: 0.15)) { writing.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: writing ? "checkmark" : "pencil.tip")
                        .font(.system(size: 13, weight: .semibold))
                    Text(writing ? "Done writing" : "Write")
                        .font(PPFont.body(14, .semibold))
                }
                .foregroundStyle(writing ? c.onAccent : c.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(writing ? c.accent : c.paper, in: Capsule())
                .overlay(Capsule().strokeBorder(writing ? Color.clear : c.line2, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(writing ? "Stop writing" : "Write on the question")
            if writing {
                Button { PencilPicker.shared.undo() } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 40)
                }
                .accessibilityLabel("Undo")
                Button { PencilPicker.shared.redo() } label: {
                    Image(systemName: "arrow.uturn.forward").frame(width: 40, height: 40)
                }
                .accessibilityLabel("Redo")
            }
            Spacer(minLength: 4)
            if !(paperPencil.empty && workPencil.empty) {
                Button("Clear") { confirmClear = true }
                    .font(PPFont.body(13.5, .medium))
                    .foregroundStyle(c.muted)
                    .frame(minHeight: 40)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(c.ink)
    }

    /// Room to work the answer out, right under the question. Handwriting from the
    /// website or Android shows underneath, read-only; yours stays on this device.
    private var workingSpace: some View {
        let base: CGFloat = layout.wide ? 460 : 340
        let paperColour = c.dark ? c.paper : Color.white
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
                    withAnimation(.easeOut(duration: 0.2)) { extraRoom += layout.wide ? 360 : 280 }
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
                Image(systemName: "pencil").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.accent)
                Text("MARKSCHEME\(question.marks > 0 ? " · \(question.marks) MARK\(question.marks == 1 ? "" : "S")" : "")")
                    .font(PPFont.mono(10.5, .semibold))
                    .tracking(0.8)
                    .foregroundStyle(c.accent)
                Spacer()
                if question.isMCQ && !question.effectiveMcqAnswer.isEmpty {
                    Text("Answer \(question.effectiveMcqAnswer)").font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                }
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { revealed = false }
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
                        let next = (errorTag == tag) ? "" : tag
                        errorTag = next
                        Task { await updateErrorTag(next) }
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
                    .font(.system(size: 14, weight: .bold))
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
        withAnimation(.easeOut(duration: 0.2)) { revealed = true }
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

    private func updateErrorTag(_ tag: String) async {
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
        if let letter = pick { body["notes"] = "MCQ:\(letter)" }
        _ = try? await app.api.post("/api/bank/question/\(question.id)/attempt", body)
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
