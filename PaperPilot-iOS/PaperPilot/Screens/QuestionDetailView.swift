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
                TimelineView(.periodic(from: started, by: 1)) { context in
                    FlightClock(departed: started, length: allowed, elapsed: context.date.timeIntervalSince(started))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(c.paper)
                .overlay(alignment: .bottom) { Rectangle().fill(c.line).frame(height: 1) }
            }
            TabView(selection: $index) {
                ForEach(Array(route.questions.enumerated()), id: \.offset) { i, q in
                    QuestionDetailView(question: q).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            bottomBar
        }
        .ppPage(c)
        .navigationTitle(count == 0 ? route.title : "\(index + 1) of \(count)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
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
    }

    private var bottomBar: some View {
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
            Spacer(minLength: 0)
            PPButton("Next", kind: .primary, trailingIcon: "chevron.right") {
                withAnimation { index = min(count - 1, index + 1) }
            }
            .disabled(index >= count - 1)
            .opacity(index >= count - 1 ? 0.4 : 1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(c.paper)
        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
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
    @ObservedObject var question: Question

    @State private var revealed = false
    @State private var pick: String?
    @State private var busy = false
    @State private var markedHere = false
    @State private var passID = ""
    @State private var opened = Date()
    @State private var note = ""
    @State private var noteLoaded = false
    @State private var showScratchpad = false
    @State private var sessionGrade = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                paper
                if question.isMCQ { options }
                PPButton("Scratchpad", icon: "scribble.variable", expand: true) { showScratchpad = true }
                if revealed {
                    markscheme
                    marking
                } else {
                    PPButton("Show markscheme", kind: .primary, icon: "eye", expand: true, height: 50) {
                        withAnimation(.easeOut(duration: 0.2)) { revealed = true }
                    }
                }
                noteBox
            }
            .padding(20)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showScratchpad) {
            ScratchpadSheet(question: question)
                .environmentObject(app)
                .environment(\.pp, c)
        }
        .task {
            if app.api.demo && Launch.screen == "scratchpad" { showScratchpad = true }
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                MonoLabel(question.sourceLine.isEmpty ? Syllabus.shortSubject(question.subject) : question.sourceLine)
                Spacer(minLength: 0)
                // An earlier result stays hidden until you mark it again, so a revisit is a fair attempt.
                if markedHere {
                    HStack(spacing: 5) {
                        Image(systemName: StatusLook.icon(sessionGrade)).font(.system(size: 13))
                        Text(StatusLook.label(sessionGrade)).font(PPFont.body(12.5, .medium))
                    }
                    .foregroundStyle(StatusLook.color(sessionGrade, c))
                }
            }
            Text(question.topic.isEmpty ? Syllabus.shortSubject(question.subject) : question.topic)
                .font(PPFont.display(19, .semibold))
                .foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(detailLine).font(PPFont.body(13)).foregroundStyle(c.muted)
        }
    }

    private var detailLine: String {
        var parts: [String] = [Syllabus.shortSubject(question.subject) + (question.level.isEmpty ? "" : " \(question.level)")]
        if question.marks > 0 { parts.append(question.marks == 1 ? "1 mark" : "\(question.marks) marks") }
        if !question.difficulty.isEmpty { parts.append(question.difficulty.capitalized) }
        return parts.joined(separator: " · ")
    }

    private var paper: some View {
        PPCard {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(question.questionImages, id: \.self) { url in
                    RemoteImage(url: url)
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
    }

    private var options: some View {
        HStack(spacing: 10) {
            ForEach(["A", "B", "C", "D"], id: \.self) { letter in
                optionButton(letter)
            }
        }
    }

    private func optionButton(_ letter: String) -> some View {
        let answer = question.mcqAnswer
        let chosen = pick == letter
        let right = revealed && !answer.isEmpty && letter == answer
        let wrong = revealed && chosen && !answer.isEmpty && letter != answer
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
        .disabled(busy)
        .accessibilityLabel("Option \(letter)\(right ? ", correct answer" : (wrong ? ", your answer, incorrect" : (chosen ? ", selected" : "")))")
    }

    private var markscheme: some View {
        PPCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    MonoLabel("Markscheme", color: c.accent)
                    Spacer()
                    if question.isMCQ && !question.mcqAnswer.isEmpty {
                        Text("Answer \(question.mcqAnswer)").font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                    }
                }
                ForEach(question.markschemeImages, id: \.self) { url in
                    RemoteImage(url: url)
                }
                if !MathMarkup.isEmpty(question.answer) {
                    MathBlock(text: question.answer, size: 16)
                }
                if question.markschemeImages.isEmpty && MathMarkup.isEmpty(question.answer) && !(question.isMCQ && !question.mcqAnswer.isEmpty) {
                    Text("No markscheme has been added for this question yet.").font(PPFont.body(14)).foregroundStyle(c.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var marking: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonoLabel("How did it go?")
            HStack(spacing: 8) {
                markButton("correct", "Got it", "checkmark")
                markButton("partial", "Partly", "circle.lefthalf.filled")
                markButton("wrong", "Missed", "xmark")
            }
            if markedHere && (sessionGrade == "wrong" || sessionGrade == "partial") {
                Text("Come back to this question later to earn full marks.")
                    .font(PPFont.body(13))
                    .foregroundStyle(c.muted)
            }
        }
    }

    private func markButton(_ status: String, _ title: String, _ icon: String) -> some View {
        let on = markedHere && sessionGrade == status
        // Once it is marked missed or partly right, it can't be upgraded in the same sitting.
        let locked = markedHere && (sessionGrade == "wrong" || sessionGrade == "partial") && status == "correct"
        let tone = StatusLook.color(status, c)
        return Button {
            Task { await mark(status) }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(title).font(PPFont.body(14, .semibold))
            }
            .foregroundStyle(on ? c.onPrimary : c.ink)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(on ? tone : c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Color.clear : tone, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(busy || locked)
        .opacity(locked ? 0.35 : 1)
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
        if busy || markedHere || (pick != nil && !question.mcqAnswer.isEmpty) { return }
        pick = letter
        let answer = question.mcqAnswer
        if answer.isEmpty { return }
        withAnimation(.easeOut(duration: 0.2)) { revealed = true }
        Task { await mark(letter == answer ? "correct" : "wrong") }
    }

    private func mark(_ status: String) async {
        if busy { return }
        if markedHere && (sessionGrade == "wrong" || sessionGrade == "partial") && status == "correct" { return }
        let previous = question.status
        let fresh = !markedHere
        if fresh {
            let micros = Int(Date().timeIntervalSince1970 * 1_000_000)
            passID = "app-" + String(micros, radix: 36) + "-\(question.id)"
        }
        var earned = 0
        if status == "correct" {
            earned = question.marks
        } else if status == "partial" {
            earned = (question.marks + 1) / 2
        }
        let body: [String: Any] = [
            "status": status,
            "error_tag": "",
            "marks_earned": earned,
            "duration_sec": max(0, Int(Date().timeIntervalSince(opened))),
            "pass_id": passID,
            "update_latest": !fresh,
        ]
        busy = true
        question.status = status
        do {
            let d = try await app.api.post("/api/bank/question/\(question.id)/attempt", body)
            if d["question"].exists { question.merge(d["question"]) }
            markedHere = true
            sessionGrade = status
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch {
            question.status = previous
            app.show(error.localizedDescription)
        }
        busy = false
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
