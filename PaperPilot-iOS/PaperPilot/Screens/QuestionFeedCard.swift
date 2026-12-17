import SwiftUI
import UIKit

/// The bank's three ways to show a page of questions, as on the website.
enum BankViewMode: String, CaseIterable {
    case one, scroll, list

    var title: String {
        switch self {
        case .one: return "One"
        case .scroll: return "Scroll"
        case .list: return "List"
        }
    }
}

/// One / Scroll / List.
struct BankViewSwitch: View {
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var mode: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(BankViewMode.allCases, id: \.rawValue) { m in
                let on = mode == m.rawValue
                Button {
                    PPMotion.with(PPMotion.short, reduced: reduceMotion) { mode = m.rawValue }
                } label: {
                    Text(m.title)
                        .font(PPFont.body(13.5, on ? .semibold : .medium))
                        .foregroundStyle(c.ink)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(on ? c.paper : Color.clear, in: Capsule())
                        .shadow(color: .black.opacity(on ? 0.10 : 0), radius: 3, y: 1)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(c.surface2, in: Capsule())
        .frame(maxWidth: 300)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("View")
    }
}

/// A full question in the Scroll feed: the paper, its markscheme opening in place,
/// and marking, like the website's question card.
struct QuestionFeedCard: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var question: Question
    let number: Int
    /// Opens the question one at a time (to write on it, see the data booklet...).
    let onOpen: () -> Void

    @State private var showMS = false
    @State private var busy = false
    @State private var graded = ""
    @State private var passID = ""
    @State private var opened = Date()

    private var tone: Color { BannerArt.tone(question.subject, dark: c.dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Button(action: onOpen) {
                paper
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this question one at a time")
            if showMS { markscheme }
            tools
            if showMS && !(question.isMCQ && !question.effectiveMcqAnswer.isEmpty) { marking }
        }
        .padding(12)
        .background(c.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(c.line, lineWidth: 1))
        .onAppear { opened = Date() }
    }

    private var header: some View {
        let diff = question.difficulty.lowercased()
        let dots = diff == "easy" ? 1 : (diff == "medium" ? 2 : (diff == "hard" ? 3 : 0))
        let diffColour = diff == "easy" ? c.ok : (diff == "hard" ? c.bad : c.warn)
        return HStack(alignment: .center, spacing: 7) {
            Text("Q\(number)")
                .font(PPFont.body(12, .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tone, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(question.sourceLine.isEmpty ? Syllabus.shortSubject(question.subject) : question.sourceLine)
                .font(PPFont.body(13, .semibold))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if !question.level.isEmpty { LevelTag(level: question.level) }
            if dots > 0 {
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { k in
                        Circle().fill(k < dots ? diffColour : c.line2).frame(width: 5, height: 5)
                    }
                }
                .accessibilityLabel(diff.capitalized)
            }
            if question.marks > 0 {
                Text("\(question.marks)m")
                    .font(PPFont.body(12, .semibold))
                    .foregroundStyle(c.ink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(c.surface2, in: Capsule())
                    .accessibilityLabel("\(question.marks) marks")
            }
            Spacer(minLength: 0)
            Button {
                question.bookmarked.toggle()
                let payload: [String: Any] = ["is_bookmarked": question.bookmarked, "user_notes": question.userNotes]
                let id = question.id
                Task { _ = try? await app.api.post("/api/bank/question/\(id)/user-state", payload) }
            } label: {
                Image(systemName: question.bookmarked ? "star.fill" : "star")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(question.bookmarked ? c.accent : c.ink)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(question.bookmarked ? "Unsave" : "Save")
        }
    }

    @ViewBuilder
    private var paper: some View {
        if !question.questionImages.isEmpty {
            ScanSheet(urls: question.questionImages, corner: 10)
                .padding(.horizontal, -6)
        }
        if !MathMarkup.isEmpty(question.text) {
            MathBlock(text: question.text, size: 16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        if question.questionImages.isEmpty && MathMarkup.isEmpty(question.text) {
            Text("This question has no text yet.").font(PPFont.body(14)).foregroundStyle(c.muted)
        }
    }

    private var markscheme: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("MARKSCHEME\(question.marks > 0 ? " · \(question.marks) MARK\(question.marks == 1 ? "" : "S")" : "")")
                    .font(PPFont.mono(10.5, .semibold))
                    .tracking(0.8)
                    .foregroundStyle(c.accent)
                Spacer()
                if question.isMCQ && !question.effectiveMcqAnswer.isEmpty {
                    Text("Answer \(question.effectiveMcqAnswer)").font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                }
            }
            if !question.markschemeImages.isEmpty {
                ScanSheet(urls: question.markschemeImages, corner: 10)
                    .padding(.horizontal, -6)
            }
            if !MathMarkup.isEmpty(question.answer) {
                MathBlock(text: question.answer, size: 15)
            }
            if question.markschemeImages.isEmpty && MathMarkup.isEmpty(question.answer) && !(question.isMCQ && !question.effectiveMcqAnswer.isEmpty) {
                Text("Official markscheme not synced for this question yet.").font(PPFont.body(14)).foregroundStyle(c.muted)
            }
        }
        .transition(.opacity)
    }

    private var tools: some View {
        HStack(spacing: 8) {
            toolButton(showMS ? "Hide markscheme" : "Markscheme", icon: "doc.text", on: showMS) {
                PPMotion.with(PPMotion.medium, reduced: reduceMotion) { showMS.toggle() }
            }
            toolButton("Write", icon: "pencil.tip", on: false, action: onOpen)
            Spacer(minLength: 0)
            Button {
                app.togglePack(question)
            } label: {
                Image(systemName: app.inPack(question) ? "checkmark" : "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(app.inPack(question) ? c.onPrimary : c.ink)
                    .frame(width: 40, height: 40)
                    .background(app.inPack(question) ? c.primary : c.paper, in: Circle())
                    .overlay(Circle().strokeBorder(app.inPack(question) ? Color.clear : c.line2, lineWidth: 1))
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(app.inPack(question) ? "Remove from pack" : "Add to pack")
        }
    }

    private func toolButton(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title).font(PPFont.body(13.5, .medium)).lineLimit(1)
            }
            .foregroundStyle(on ? c.onPrimary : c.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(on ? c.primary : c.paper, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? Color.clear : c.line2, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
    }

    private var marking: some View {
        HStack(spacing: 8) {
            markButton("correct", "Full marks", "checkmark")
            markButton("partial", "Partly", "equal")
            markButton("wrong", "Review it", "xmark")
        }
    }

    private func markButton(_ status: String, _ title: String, _ icon: String) -> some View {
        let on = graded == status
        let tone = StatusLook.color(status, c)
        // Same rules as the question page: no repeat, no downgrade from Full, no upgrade to Full.
        let locked = !graded.isEmpty && (graded == status || graded == "correct" || status == "correct")
        return Button {
            Task { await mark(status) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(tone)
                Text(title).font(PPFont.body(13, .semibold)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(on ? tone.opacity(0.12) : c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? tone : c.line, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(busy || locked)
        .opacity(locked && !on ? 0.4 : 1)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func mark(_ status: String) async {
        if busy { return }
        let fresh = graded.isEmpty
        if fresh {
            let micros = Int(Date().timeIntervalSince1970 * 1_000_000)
            passID = "app-" + String(micros, radix: 36) + "-\(question.id)"
        }
        let possible = max(1, question.marks)
        let earned = status == "correct" ? possible : (status == "partial" ? (possible + 1) / 2 : 0)
        let body: [String: Any] = [
            "status": status,
            "error_tag": "",
            "marks_earned": earned,
            "duration_sec": max(0, Int(Date().timeIntervalSince(opened))),
            "pass_id": passID,
            "update_latest": !fresh,
        ]
        busy = true
        let previous = question.status
        question.status = status
        do {
            let d = try await app.api.post("/api/bank/question/\(question.id)/attempt", body)
            if d["question"].exists { question.merge(d["question"]) }
            graded = status
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } catch {
            question.status = previous
            app.show(error.localizedDescription)
        }
        busy = false
    }
}
