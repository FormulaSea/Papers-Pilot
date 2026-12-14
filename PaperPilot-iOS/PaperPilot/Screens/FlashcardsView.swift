import SwiftUI
import UIKit

/// Exam essentials cards, as on the website: markscheme wording for definitions, laws,
/// equations and command terms, reviewed with spaced repetition (FSRS on the server).
struct FlashcardsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c

    @State private var subjects: [ExamCardSubject] = []
    @State private var reviews: [String: ExamCardReview] = [:]
    @State private var newIntervals: [String: String] = ["again": "15m", "hard": "12h", "good": "1d", "easy": "4d"]
    /// The IB subject name of the chosen deck ("" = all of mine).
    @State private var subject = ""
    @State private var cat = ""
    @State private var queue: [ExamCard] = []
    @State private var requeuedIDs: Set<String> = []
    @State private var index = 0
    @State private var flipped = false
    @State private var loading = true
    @State private var error: String?
    @State private var reviewed = 0
    @State private var busy = false

    private let ratings: [(String, String)] = [("again", "Again"), ("hard", "Hard"), ("good", "Good"), ("easy", "Easy")]

    /// My subjects that have a card deck.
    private var subjectNames: [String] {
        Syllabus.deduplicatedSubjects(app.user?.subjects.map { $0.subject } ?? []).filter { ExamCards.key(for: $0) != nil }
    }

    /// The decks in play: the chosen one, or all of mine (all decks if I have none).
    private var inPlay: [ExamCardSubject] {
        if !subject.isEmpty, let k = ExamCards.key(for: subject) { return subjects.filter { $0.key == k } }
        let mine = Set(subjectNames.compactMap { ExamCards.key(for: $0) })
        return mine.isEmpty ? subjects : subjects.filter { mine.contains($0.key) }
    }

    private var allCards: [ExamCard] {
        var seen = Set<String>()
        return inPlay.flatMap { $0.cards }.filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if subjectNames.count > 1 {
                    // The website's decks: one per subject with its banner; the chosen one lifts.
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            deck("", index: 0)
                            ForEach(Array(subjectNames.enumerated()), id: \.element) { i, name in
                                deck(name, index: i + 1)
                            }
                        }
                        .padding(.horizontal, 2)
                        .padding(.top, 12)
                        .padding(.bottom, 6)
                    }
                }
                if loading && subjects.isEmpty {
                    LoadingView()
                } else if let error = error, subjects.isEmpty {
                    MessageView(title: "Couldn't load cards", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                } else {
                    piles
                    if inPlay.count == 1 { kinds }
                    if index >= queue.count {
                        finished
                    } else {
                        progress
                        card(queue[index])
                        controls(queue[index])
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .ppContentWidth(wide: 680)
        }
        .refreshable { await load() }
        .task { if subjects.isEmpty { await load() } }
    }

    private func deck(_ name: String, index i: Int) -> some View {
        let on = name.isEmpty ? subject.isEmpty : Syllabus.sameSubject(subject, name)
        let tone = name.isEmpty ? c.ink : BannerArt.tone(name, dark: c.dark)
        return Button {
            subject = on && !name.isEmpty ? "" : name
            cat = ""
            buildQueue()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                SubjectBanner(subject: name.isEmpty ? "default" : name, height: 52)
                Rectangle().fill(tone).frame(height: 3)
                Text(name.isEmpty ? "All subjects" : Syllabus.shortSubject(name))
                    .font(PPFont.body(13.5, .bold))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            .frame(width: 116)
            .background(c.paper)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? tone : c.line, lineWidth: on ? 2.2 : 1))
            .shadow(color: .black.opacity(on ? 0.18 : 0.05), radius: on ? 10 : 3, y: on ? 8 : 2)
            .rotationEffect(.degrees(on ? -1.5 : (i % 2 == 0 ? 1.2 : -0.8)))
            .offset(y: on ? -6 : 0)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(name.isEmpty ? "All subjects deck" : "\(Syllabus.shortSubject(name)) deck")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() async {
        loading = true
        do {
            let d = try await app.api.get("/static/exam_cards.json")
            subjects = ExamCards.parse(d)
            if let r = try? await app.api.get("/api/exam-cards/reviews") {
                var out: [String: ExamCardReview] = [:]
                for (k, v) in r["reviews"].dict { out[k] = ExamCardReview(J(v)) }
                reviews = out
                for k in ["again", "hard", "good", "easy"] where !r["new_intervals"][k].string.isEmpty {
                    newIntervals[k] = r["new_intervals"][k].string
                }
            }
            error = subjects.isEmpty ? "No cards yet." : nil
            buildQueue()
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    /// Today's pile: cards due now (oldest first), then up to ten new ones, most examined first.
    private func buildQueue() {
        let now = ExamCards.iso()
        let pool = allCards.filter { cat.isEmpty || $0.cat == cat }
        let due = pool.filter { ExamCards.state(reviews[$0.id], now: now) == .due }
            .sorted { (reviews[$0.id]?.dueAt ?? "") < (reviews[$1.id]?.dueAt ?? "") }
        let fresh = pool.filter { ExamCards.state(reviews[$0.id], now: now) == .new }
            .enumerated().sorted { $0.element.weight != $1.element.weight ? $0.element.weight > $1.element.weight : $0.offset < $1.offset }
            .map { $0.element }
        queue = due + Array(fresh.prefix(ExamCards.newPerDay))
        requeuedIDs = []
        index = 0
        flipped = false
        reviewed = 0
    }

    private var piles: some View {
        let now = Date()
        let cards = allCards
        var counts = ["today": 0, "learning": 0, "known": 0]
        var fresh = 0
        let nowIso = ExamCards.iso(now)
        for card in cards {
            let r = reviews[card.id]
            if ExamCards.state(r, now: nowIso) == .new { fresh += 1; continue }
            counts[ExamCards.pile(r, now: now), default: 0] += 1
        }
        let today = (counts["today"] ?? 0) + min(fresh, ExamCards.newPerDay)
        return HStack(spacing: 10) {
            pileTile("Today", today, c.accent)
            pileTile("Learning", counts["learning"] ?? 0, c.warn)
            pileTile("Known", counts["known"] ?? 0, c.ok)
        }
        .accessibilityElement(children: .combine)
    }

    private func pileTile(_ title: String, _ n: Int, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(title).font(PPFont.body(12.5, .medium)).foregroundStyle(c.muted)
            }
            Text("\(n)").font(PPFont.display(22, .bold)).foregroundStyle(c.ink)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
    }

    /// Definitions, laws, equations... for one subject.
    private var kinds: some View {
        let s = inPlay[0]
        let present = s.cats.filter { k in s.cards.contains { $0.cat == k.key } }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip("All kinds", selected: cat.isEmpty) {
                    cat = ""
                    buildQueue()
                }
                ForEach(present, id: \.key) { k in
                    Chip(k.name, selected: cat == k.key) {
                        cat = k.key
                        buildQueue()
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            MonoLabel("Card \(index + 1) of \(queue.count)")
            AccentBar(value: queue.isEmpty ? 0 : Double(index) / Double(queue.count))
        }
    }

    private func subjectOf(_ card: ExamCard) -> ExamCardSubject? { subjects.first { $0.key == card.subjectKey } }

    private func card(_ card: ExamCard) -> some View {
        let s = subjectOf(card)
        let kicker = [s?.name ?? "", s?.codeLabel(card) ?? card.code].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button {
            withAnimation(.easeOut(duration: 0.2)) { flipped.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    MonoLabel(kicker.uppercased(), color: c.accent)
                    Spacer(minLength: 6)
                    if let s = s, !card.cat.isEmpty {
                        Text(s.catName(card.cat))
                            .font(PPFont.body(11.5, .semibold))
                            .foregroundStyle(c.ink2)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(c.surface2, in: Capsule())
                            .lineLimit(1)
                    }
                }
                Text(card.question)
                    .font(PPFont.serif(21, .semibold))
                    .foregroundStyle(c.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                if flipped {
                    Rectangle().fill(c.line).frame(height: 1)
                    Text(marked(card.answer))
                        .font(PPFont.body(17))
                        .foregroundStyle(c.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                    if !card.slip.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("COMMON SLIP").font(PPFont.mono(10, .semibold)).tracking(0.8).foregroundStyle(c.bad)
                            Text(card.slip).font(PPFont.body(14)).foregroundStyle(c.ink2).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(c.badSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if !card.also.isEmpty {
                        Text("Also asked as: \(card.also)")
                            .font(PPFont.body(13))
                            .foregroundStyle(c.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Spacer(minLength: 24)
                    Text("Say it in markscheme words, then tap to check").font(PPFont.body(13)).foregroundStyle(c.muted)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
            .background(c.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(flipped ? "Answer: \(card.answer.replacingOccurrences(of: "**", with: ""))" : "Question: \(card.question). Double tap to see the answer.")
    }

    /// **words** earn the mark: shown bold in the accent colour.
    private func marked(_ text: String) -> AttributedString {
        var out = AttributedString()
        let parts = text.components(separatedBy: "**")
        for (i, part) in parts.enumerated() {
            var a = AttributedString(part)
            if i % 2 == 1 {
                a.font = PPFont.body(17, .bold)
                a.foregroundColor = c.accent
            }
            out.append(a)
        }
        return out
    }

    private func interval(_ card: ExamCard, _ rating: String) -> String {
        if let r = reviews[card.id], let v = r.intervals[rating], !v.isEmpty { return v }
        return newIntervals[rating] ?? ""
    }

    @ViewBuilder
    private func controls(_ card: ExamCard) -> some View {
        if flipped {
            HStack(spacing: 8) {
                ForEach(ratings, id: \.0) { item in
                    let iv = interval(card, item.0)
                    Button {
                        Task { await rate(card, item.0) }
                    } label: {
                        VStack(spacing: 2) {
                            Text(item.1).font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                            Text(iv.isEmpty ? " " : iv)
                                .font(PPFont.mono(10.5))
                                .foregroundStyle(c.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(item.0 == "good" ? c.accent : c.line2, lineWidth: item.0 == "good" ? 2 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(busy)
                    .accessibilityLabel("\(item.1)\(iv.isEmpty ? "" : ", next in \(iv)")")
                }
            }
        } else {
            PPButton("Show answer", kind: .primary, expand: true, height: 50) {
                withAnimation(.easeOut(duration: 0.2)) { flipped = true }
            }
        }
    }

    private func rate(_ card: ExamCard, _ rating: String) async {
        if busy { return }
        busy = true
        let id = card.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? card.id
        do {
            let r = try await app.api.post("/api/exam-cards/\(id)/review", ["rating": rating])
            if r["review"].dict.isEmpty == false { reviews[card.id] = ExamCardReview(r["review"]) }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            reviewed += 1
            // A card you missed comes back at most once at the end of this session (no infinite loop).
            if rating == "again" && requeuedIDs.insert(card.id).inserted {
                queue.append(card)
            }
            flipped = false
            index += 1
        } catch {
            app.show(error.localizedDescription)
        }
        busy = false
    }

    private var finished: some View {
        VStack(spacing: 12) {
            HoldingPattern(height: 120)
            Text(reviewed > 0 ? "Today's pile is done" : "Nothing due right now")
                .font(PPFont.display(22, .semibold))
                .foregroundStyle(c.ink)
            Text(reviewed > 0 ? "\(reviewed) reviewed. Cards come back when they are due." : "Cards come back here when it is time to review them.")
                .font(PPFont.body(14))
                .foregroundStyle(c.muted)
                .multilineTextAlignment(.center)
            PPButton("Practise questions", kind: .primary, trailingIcon: "arrow.right") {
                app.practiceTab = 0
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }
}
