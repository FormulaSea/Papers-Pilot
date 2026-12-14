import SwiftUI
import UIKit

/// Concept cards due today, reviewed with spaced repetition.
struct FlashcardsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c

    @State private var cards: [ConceptCard] = []
    @State private var subject = ""
    @State private var requeuedIDs: Set<String> = []
    @State private var index = 0
    @State private var flipped = false
    @State private var loading = true
    @State private var error: String?
    @State private var reviewed = 0
    @State private var busy = false

    private let ratings: [(String, String)] = [("again", "Again"), ("hard", "Hard"), ("good", "Good"), ("easy", "Easy")]

    private var subjectNames: [String] {
        Syllabus.deduplicatedSubjects(app.user?.subjects.map { $0.subject } ?? [])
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
                if loading {
                    LoadingView()
                } else if let error = error {
                    MessageView(title: "Couldn't load cards", message: error, actionLabel: "Try again") {
                        Task { await load() }
                    }
                } else if index >= cards.count {
                    finished
                } else {
                    progress
                    card(cards[index])
                    controls(cards[index])
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .ppContentWidth(wide: 680)
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func deck(_ name: String, index i: Int) -> some View {
        let on = name.isEmpty ? subject.isEmpty : Syllabus.sameSubject(subject, name)
        let tone = name.isEmpty ? c.ink : BannerArt.tone(name, dark: c.dark)
        return Button {
            subject = on && !name.isEmpty ? "" : name
            Task { await load() }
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
        var query: [String: String] = ["due_only": "true"]
        if subject.isEmpty {
            query["my_subjects_only"] = "true"
        } else {
            query["subject"] = subject
        }
        do {
            let d = try await app.api.get("/api/concept-cards", query: query)
            cards = d["cards"].list.map { ConceptCard($0) }.filter { !$0.id.isEmpty }
            requeuedIDs = []
            index = 0
            flipped = false
            reviewed = 0
            error = nil
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            MonoLabel("Card \(index + 1) of \(cards.count)")
            AccentBar(value: cards.isEmpty ? 0 : Double(index) / Double(cards.count))
        }
    }

    private func card(_ card: ConceptCard) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { flipped.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                MonoLabel(label(card), color: c.accent)
                MathBlock(text: card.front, size: 20, weight: .semibold)
                    .allowsHitTesting(false)
                if flipped {
                    Rectangle().fill(c.line).frame(height: 1)
                    MathBlock(text: card.back, size: 17, color: c.ink2)
                        .allowsHitTesting(false)
                } else {
                    Spacer(minLength: 24)
                    Text("Tap to see the answer").font(PPFont.body(13)).foregroundStyle(c.muted)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
            .background(c.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(c.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(flipped ? "Answer: \(Syllabus.plain(card.back))" : "Question: \(Syllabus.plain(card.front)). Double tap to see the answer.")
    }

    private func label(_ card: ConceptCard) -> String {
        let code = Syllabus.code(card.topic)
        let subject = Syllabus.shortSubject(card.subject)
        return code.isEmpty ? subject : "\(subject) · \(code)"
    }

    @ViewBuilder
    private func controls(_ card: ConceptCard) -> some View {
        if flipped {
            HStack(spacing: 8) {
                ForEach(ratings, id: \.0) { item in
                    Button {
                        Task { await rate(card, item.0) }
                    } label: {
                        VStack(spacing: 2) {
                            Text(item.1).font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                            Text(card.interval(item.0).isEmpty ? " " : card.interval(item.0))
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
                    .accessibilityLabel("\(item.1)\(card.interval(item.0).isEmpty ? "" : ", next in \(card.interval(item.0))")")
                }
            }
        } else {
            PPButton("Show answer", kind: .primary, expand: true, height: 50) {
                withAnimation(.easeOut(duration: 0.2)) { flipped = true }
            }
        }
    }

    private func rate(_ card: ConceptCard, _ rating: String) async {
        if busy { return }
        busy = true
        let id = card.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? card.id
        do {
            _ = try await app.api.post("/api/concept-cards/\(id)/review", ["rating": rating])
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            reviewed += 1
            // A card you missed comes back at most once at the end of this session (no infinite loop).
            if rating == "again" && requeuedIDs.insert(card.id).inserted {
                cards.append(card)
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
            Text(reviewed > 0 ? "Deck cleared" : "Nothing due right now")
                .font(PPFont.display(22, .semibold))
                .foregroundStyle(c.ink)
            Text(reviewed > 0 ? "\(reviewed) reviewed. The next cards come back when they are due." : "Cards come back here when it is time to review them.")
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
