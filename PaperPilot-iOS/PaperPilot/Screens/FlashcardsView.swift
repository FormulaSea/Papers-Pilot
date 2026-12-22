import SwiftUI
import UIKit

/// Exam essentials cards, as on the website: markscheme wording for definitions, laws,
/// equations and command terms, reviewed with spaced repetition (FSRS on the server).
/// Home (piles, kinds or topics, your decks) → a list → a study session.
struct FlashcardsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var subjects: [ExamCardSubject] = []
    @State private var cardByID: [String: ExamCard] = [:]
    @State private var reviews: [String: ExamCardReview] = [:]
    @State private var newIntervals: [String: String] = ["again": "15m", "hard": "12h", "good": "1d", "easy": "4d"]
    @State private var loading = true
    @State private var error: String?
    @State private var reviewsFailed = false

    /// The chosen deck's key (physics, chemistry...).
    @AppStorage("pp_ex_subj") private var subj = ""
    @AppStorage("pp_ex_group") private var group = "kind"
    @AppStorage("pp_ex_all") private var allIB = false
    @AppStorage("pp_ex_mode") private var studyMode = "flip"
    @State private var tab = ""
    @State private var query = ""

    @State private var screen: Screen = .home
    @State private var listSel = Selection()
    @State private var listFilter = ""
    @State private var hideAnswers = false
    @State private var shown: Set<String> = []
    @State private var picks: Set<String> = []
    @State private var decks: [ExamDeck] = []
    @State private var askDeckName = false
    @State private var deckName = "Mock revision"
    @State private var session: Session?
    /// The next card on the Today's review stack, turned over to peek at its answer.
    @State private var heroFlipped = false

    enum Screen { case home, list, study }

    /// What a list or session holds.
    struct Selection: Equatable {
        var today = false
        var pile = ""
        var cat = ""
        var theme = ""
        var deck = ""
        var all = false
    }

    struct Session {
        var ids: [String]
        var i = 0
        var revealed = false
        var typed = ""
        var checked = false
        var rated: [String: Int] = ["again": 0, "hard": 0, "good": 0, "easy": 0]
        var missed: [String] = []
        var from: Selection?
        var done: Bool { i >= ids.count }
    }

    private let ratings: [(String, String)] = [("again", "Again"), ("hard", "Hard"), ("good", "Good"), ("easy", "Easy")]
    private let pileName = ["today": "Today", "learning": "Learning", "known": "Known"]

    private var userID: Int { app.user?.id ?? 0 }
    private var byID: [String: ExamCard] { cardByID }

    /// My subjects' decks first, then the rest.
    private var orderedSubjects: [ExamCardSubject] {
        let mine = (app.user?.subjects.map { $0.subject } ?? []).compactMap { ExamCards.key(for: $0) }
        return subjects.sorted { a, b in
            let x = mine.firstIndex(of: a.key) ?? 99, y = mine.firstIndex(of: b.key) ?? 99
            return x < y
        }
    }

    private var current: ExamCardSubject? {
        subjects.first(where: { $0.key == subj }) ?? orderedSubjects.first
    }

    private var cards: [ExamCard] { current?.cards ?? [] }
    private var nowIso: String { ExamCards.iso() }

    private func state(_ card: ExamCard) -> ExamCards.State { ExamCards.state(reviews[card.id], now: nowIso) }

    var body: some View {
        Group {
            if loading && subjects.isEmpty {
                LoadingView()
            } else if let error = error, subjects.isEmpty {
                MessageView(title: "Couldn't load cards", message: error, actionLabel: "Try again") {
                    Task { await load() }
                }
            } else {
                switch screen {
                case .home: home
                case .list: list
                case .study: study
                }
            }
        }
        .task {
            if subjects.isEmpty { await load() }
            if app.api.demo {
                if Launch.screen == "cardslist" { openList(Selection(all: true)) }
                if Launch.screen == "cardsstudy" { startSession(listCards(Selection(today: true)), from: nil); studyMode = "write" }
                if Launch.screen == "cardsflip" {
                    studyMode = "flip"
                    startSession(listCards(Selection(today: true)), from: nil)
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    PPMotion.with(Flip.turn, reduced: reduceMotion) { session?.revealed = true }
                }
            }
        }
        .onAppear { decks = ExamDecks.all(user: userID) }
        .alert("Name this deck", isPresented: $askDeckName) {
            TextField("Deck name", text: $deckName)
            Button("Save") { saveDeck() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Loading

    private func load() async {
        loading = true
        do {
            let d = try await app.api.get("/static/exam_cards.json")
            let parsed = ExamCards.parse(d)
            subjects = parsed
            var index: [String: ExamCard] = [:]
            for s in parsed {
                for card in s.cards where index[card.id] == nil { index[card.id] = card }
            }
            cardByID = index
            if subjects.first(where: { $0.key == subj }) == nil { subj = orderedSubjects.first?.key ?? "" }
            do {
                let r = try await app.api.get("/api/exam-cards/reviews")
                var out: [String: ExamCardReview] = [:]
                for (k, v) in r["reviews"].dict { out[k] = ExamCardReview(J(v)) }
                reviews = out
                for k in ["again", "hard", "good", "easy"] where !r["new_intervals"][k].string.isEmpty {
                    newIntervals[k] = r["new_intervals"][k].string
                }
                reviewsFailed = false
            } catch {
                reviewsFailed = true
            }
            error = subjects.isEmpty ? "No cards yet." : nil
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    // MARK: Piles and lists

    private struct Counts {
        var due = 0, fresh = 0, learning = 0, known = 0
        var today: Int { due + min(fresh, ExamCards.newPerDay) }
    }

    private func counts(_ list: [ExamCard]) -> Counts {
        var o = Counts()
        for card in list {
            switch state(card) {
            case .due: o.due += 1
            case .new: o.fresh += 1
            default:
                if ExamCards.pile(reviews[card.id]) == "known" { o.known += 1 } else { o.learning += 1 }
            }
        }
        return o
    }

    private func listCards(_ sel: Selection) -> [ExamCard] {
        if !sel.deck.isEmpty {
            let ids = decks.first(where: { $0.id == sel.deck })?.ids ?? []
            let map = byID
            return ids.compactMap { map[$0] }
        }
        if sel.today {
            let ord = ExamCards.order(cards, reviews: reviews)
            return ord.filter { state($0) == .due } + ord.filter { state($0) == .new }.prefix(ExamCards.newPerDay)
        }
        if !sel.pile.isEmpty {
            return cards.filter { state($0) != .new && state($0) != .due && ExamCards.pile(reviews[$0.id]) == sel.pile }
        }
        return cards.filter { (sel.cat.isEmpty || $0.cat == sel.cat) && (sel.theme.isEmpty || $0.theme == sel.theme) }
    }

    private func listTitle(_ sel: Selection) -> String {
        if !sel.deck.isEmpty { return decks.first(where: { $0.id == sel.deck })?.name ?? "Deck" }
        if sel.today { return "Today's cards" }
        if !sel.pile.isEmpty { return pileName[sel.pile] ?? "Cards" }
        if !sel.cat.isEmpty { return current?.catName(sel.cat) ?? sel.cat }
        if !sel.theme.isEmpty { return "\(sel.theme) · \(current?.themeName(sel.theme) ?? "")" }
        return "All \(current?.name ?? "") cards"
    }

    private func tabSel(_ k: String) -> Selection {
        var s = Selection()
        if k.isEmpty { s.all = true } else if group == "topic" { s.theme = k } else { s.cat = k }
        return s
    }

    private func openList(_ sel: Selection) {
        listSel = sel
        listFilter = ""
        shown = []
        PPMotion.with(PPMotion.short, reduced: reduceMotion) { screen = .list }
    }

    // MARK: Home (the website's Cards page)

    private var tone: Color { BannerArt.tone(current?.name ?? "", dark: c.dark) }

    /// The decks on the shelf: yours, or every one.
    private var shelf: [ExamCardSubject] {
        let mine = (app.user?.subjects.map { $0.subject } ?? []).compactMap { ExamCards.key(for: $0) }
        let own = orderedSubjects.filter { mine.contains($0.key) }
        return allIB || own.isEmpty ? orderedSubjects : own
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                LargeTitle("Cards") {
                    Button { app.openSettings() } label: { V5Avatar() }.buttonStyle(PressStyle()).accessibilityLabel("Settings")
                }
                search
                if app.hasSubjects {
                    Segmented(options: [(false, "My subjects"), (true, "All IB")], value: $allIB).frame(width: 200)
                }
                subjectDecks
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    let q = ExamCards.norm(query)
                    let hits = cards.filter { ExamCards.norm($0.question + " " + $0.answer.replacingOccurrences(of: "**", with: "") + " " + $0.code).contains(q) }
                    Text("\(hits.count) card\(hits.count == 1 ? "" : "s") match").font(PPFont.body(13)).foregroundStyle(c.muted)
                    rows(hits)
                } else {
                    panel
                    Text("Wording follows IB markschemes. Highlighted words are the ones that earn the mark.")
                        .font(PPFont.body(13.5))
                        .foregroundStyle(c.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .ppContentWidth(wide: 1000)
        }
        .refreshable { await load() }
        .scrollDismissesKeyboard(.immediately)
    }

    /// The shelf: one card per deck, with its drawing. The chosen one stands a little higher.
    private var subjectDecks: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(shelf, id: \.key) { s in
                        deckCard(s).id(s.key)
                    }
                }
                .padding(.horizontal, layout.gutter)
                .padding(.top, 14)
                .padding(.bottom, 12)
            }
            .padding(.horizontal, -layout.gutter)
            .onAppear { proxy.scrollTo(current?.key, anchor: .center) }
        }
    }

    private func deckCard(_ s: ExamCardSubject) -> some View {
        let on = s.key == current?.key
        let name = s.name.replacingOccurrences(of: "Business Management", with: "Business")
        let tone = BannerArt.tone(name, dark: c.dark)
        let pc = counts(s.cards)
        let known = s.cards.isEmpty ? 0 : Double(pc.known) / Double(s.cards.count)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            PPMotion.with(PPMotion.short, reduced: reduceMotion) {
                subj = s.key
                tab = ""
                heroFlipped = false
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    tone.blended(over: c.paper, opacity: c.dark ? 0.2 : 0.12)
                    WebPicture("deck_\(s.key)_\(c.dark ? "d" : "l")").padding(.vertical, 6)
                }
                .frame(height: 100)
                Rectangle().fill(tone).frame(height: 4)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(PPFont.body(16, .semibold)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.8)
                    Text("\(s.cards.count) cards").font(PPFont.body(13.5)).foregroundStyle(c.muted).lineLimit(1)
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        V5Bar(value: known, tint: tone, height: 4)
                        Text(pc.due > 0 ? "\(pc.due) due" : "\(Int((known * 100).rounded()))% known")
                            .font(PPFont.mono(10.5, .medium))
                            .foregroundStyle(pc.due > 0 ? c.accent : c.muted)
                            .fixedSize()
                    }
                }
                .padding(12)
                .frame(height: 96, alignment: .topLeading)
            }
            .frame(width: 142)
            .background(c.paper)
            .clipShape(shape)
            .overlay(shape.strokeBorder(on ? tone : c.line, lineWidth: on ? 2 : 1))
            .background(shape.fill(c.paper).shadow(color: .black.opacity(c.dark ? 0.35 : 0.1), radius: on ? 10 : 4, y: on ? 6 : 2))
            .offset(y: on ? -8 : 0)
            .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(name): \(s.cards.count) cards\(pc.due > 0 ? ", \(pc.due) due" : "")")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(c.muted)
            TextField("Search \(current?.name ?? "") cards…", text: $query)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(c.muted) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .ppField(c)
    }

    /// The deck's own sheet, in its colour, with the subject's name on the tab.
    private var panel: some View {
        let tint = tone.blended(over: c.bg, opacity: c.dark ? 0.16 : 0.1)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Circle().fill(tone).frame(width: 9, height: 9)
                Text((current?.name ?? "").replacingOccurrences(of: "Business Management", with: "Business"))
                    .font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
            }
            .padding(.horizontal, 18)
            .frame(height: 40)
            .background(tint, in: UnevenRoundedRectangleShape(top: 14))
            .accessibilityAddTraits(.isHeader)
            Group {
                if layout.wide {
                    HStack(alignment: .top, spacing: 24) {
                        piles.frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 20) { kinds; myDecks }.frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 22) {
                        piles
                        kinds
                        myDecks
                    }
                }
            }
            .padding(16)
            .padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint, in: UnevenRoundedRectangleShape(top: 0, bottom: 20, trailingTop: 20))
        }
    }

    private var piles: some View {
        let pc = counts(cards)
        let today = listCards(Selection(today: true))
        return VStack(alignment: .leading, spacing: 16) {
            topCard(today, count: pc.today)
            VStack(alignment: .leading, spacing: 2) {
                Text("Today").font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
                Text(pc.today > 0 ? "\(pc.due) due · \(min(pc.fresh, ExamCards.newPerDay)) new" : "All caught up")
                    .font(PPFont.body(13.5)).foregroundStyle(c.muted)
            }
            HStack(alignment: .top, spacing: 10) {
                pileBox("learning", "Learning", pc.learning, "Back within three weeks")
                pileBox("known", "Known", pc.known, "Checked about monthly")
            }
            PPButton(pc.today > 0 ? "Study today's \(pc.today) card\(pc.today == 1 ? "" : "s")" : "Nothing to study today", kind: .primary, expand: true) {
                heroFlipped = false
                startSession(today, from: nil)
            }
            .disabled(pc.today == 0)
            .opacity(pc.today == 0 ? 0.5 : 1)
            if reviewsFailed {
                Text("You're offline: piles update when you reconnect.").font(PPFont.body(12.5)).foregroundStyle(c.muted)
            }
        }
    }

    /// The top card of today's pile, slightly turned, with how many are under it. Tap it to turn it over.
    @ViewBuilder
    private func topCard(_ today: [ExamCard], count: Int) -> some View {
        if let card = today.first {
            ZStack {
                if today.count > 2 { paperCard(c.line).rotationEffect(.degrees(1.8)).offset(y: 5) }
                if today.count > 1 { paperCard(c.line2).rotationEffect(.degrees(0.6)).offset(y: 2) }
                FlipCard(flipped: heroFlipped) {
                    face {
                        HStack(alignment: .bottom, spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(card.code.isEmpty ? (current?.catName(card.cat) ?? "") : card.code)
                                    .font(PPFont.mono(12, .medium)).foregroundStyle(c.muted)
                                Text(card.question)
                                    .font(PPFont.body(16)).foregroundStyle(c.ink)
                                    .lineLimit(4)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Text("\(count)")
                                .font(PPFont.display(36, .bold)).foregroundStyle(c.ink)
                                .accessibilityLabel("\(count) cards today")
                        }
                    }
                } back: {
                    face {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Markscheme wording").font(PPFont.mono(12, .medium)).foregroundStyle(tone)
                            Text(marked(card.answer, size: 15))
                                .font(PPFont.body(15)).foregroundStyle(c.ink)
                                .lineLimit(6)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .rotationEffect(.degrees(-1))
                .contentShape(Rectangle())
                .onTapGesture {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    PPMotion.with(Flip.turn, reduced: reduceMotion) { heroFlipped.toggle() }
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(heroFlipped ? "Shows the question" : "Shows the answer")
            }
            .padding(.vertical, 8)
        }
    }

    private func paperCard(_ edge: Color) -> some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.paper)
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(edge, lineWidth: 1))
    }

    private func face<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 128, maxHeight: .infinity, alignment: .bottomLeading)
            .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tone, lineWidth: 2))
    }

    /// Learning and Known: a dashed place on the table until there is a pile on it.
    private func pileBox(_ k: String, _ title: String, _ n: Int, _ sub: String) -> some View {
        Button { openList(Selection(pile: k)) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomTrailing) {
                    if n > 0 {
                        if n > 1 { paperCard(c.line2).rotationEffect(.degrees(2)) }
                        paperCard(c.line2)
                        Text("\(n)").font(PPFont.display(28, .bold)).foregroundStyle(c.ink).padding(12)
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(c.muted.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                .frame(height: 88)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(PPFont.body(15.5, .semibold)).foregroundStyle(n > 0 ? c.ink : c.muted)
                    Text(sub).font(PPFont.body(13.5)).foregroundStyle(c.muted).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(n == 0)
        .accessibilityLabel("Browse \(title): \(n) cards")
    }

    /// Kinds (or topics) as folder tabs over a short list of the most examined cards.
    private var kinds: some View {
        let all = cards
        let groups: [(k: String, name: String, n: Int)] = group == "topic"
            ? (current?.themes ?? []).map { t in (t.key, t.key, all.filter { $0.theme == t.key }.count) }
            : (current?.cats ?? []).map { k in (k.key, k.name, all.filter { $0.cat == k.key }.count) }
        let tabs = [(k: "", name: "All", n: all.count)] + groups.filter { $0.n > 0 }
        let picked = tabs.contains(where: { $0.k == tab }) ? tab : ""
        let sel = tabSel(picked)
        let selCards = listCards(sel).sorted { $0.weight > $1.weight }
        return VStack(alignment: .leading, spacing: 0) {
            Segmented(options: [("kind", "By kind"), ("topic", "By topic")], value: $group)
                .frame(width: 190)
                .onChange(of: group) { _ in tab = "" }
                .padding(.bottom, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(tabs, id: \.k) { t in
                        let on = t.k == picked
                        Button { tab = t.k } label: {
                            HStack(spacing: 6) {
                                Text(t.name).font(PPFont.body(14, on ? .semibold : .medium)).foregroundStyle(c.ink)
                                Text("\(t.n)").font(PPFont.body(12.5)).foregroundStyle(c.muted)
                            }
                            .padding(.horizontal, 13)
                            .frame(height: on ? 44 : 40)
                            .background(on ? c.paper : c.paper.opacity(0.55), in: UnevenRoundedRectangleShape(top: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(selCards.prefix(6).enumerated()), id: \.element.id) { i, card in
                    HStack(spacing: 10) {
                        Text(card.question).font(PPFont.body(15)).foregroundStyle(c.ink).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        if card.hl { LevelTag(level: "HL") }
                        Spacer(minLength: 4)
                        pileChip(card)
                    }
                    .padding(.vertical, 12)
                    .frame(minHeight: 50)
                    .overlay(alignment: .bottom) { Rectangle().fill(c.line).frame(height: 1) }
                    .accessibilityElement(children: .combine)
                }
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    Text(selCards.count > 6 ? "Most examined 6 of \(selCards.count)" : "\(selCards.count) card\(selCards.count == 1 ? "" : "s")")
                        .font(PPFont.body(13.5))
                        .foregroundStyle(c.muted)
                        .frame(minHeight: 42)
                    PPButton("Browse all", height: 42) { openList(sel) }
                    PPButton("Study these", kind: .primary, height: 42) { startSession(Array(ExamCards.order(selCards, reviews: reviews).prefix(20)), from: sel) }
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .background(c.paper, in: UnevenRoundedRectangleShape(top: 0, bottom: 12, trailingTop: 12))
        }
    }

    private func pileChip(_ card: ExamCard) -> some View {
        let pl = state(card) == .new || state(card) == .due ? "today" : ExamCards.pile(reviews[card.id])
        let tint = pl == "today" ? tone : (pl == "known" ? c.ok : c.warn)
        return Text(pileName[pl] ?? "")
            .font(PPFont.body(12.5, .semibold))
            .foregroundStyle(pl == "today" ? c.ink : tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.16), in: Capsule())
    }

    private var myDecks: some View {
        let mine = decks.filter { $0.subj == current?.key || $0.subj.isEmpty }
        return VStack(alignment: .leading, spacing: 10) {
            Text("My decks").font(PPFont.body(16, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
            if mine.isEmpty {
                Text("While browsing, tap + on any card to collect it into a deck, for example before a mock.")
                    .font(PPFont.body(14.5))
                    .foregroundStyle(c.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                V5List {
                    ForEach(Array(mine.enumerated()), id: \.element.id) { i, d in
                        HStack(spacing: 12) {
                            Button {
                                openList(Selection(deck: d.id))
                            } label: {
                                HStack(spacing: 12) {
                                    V5LeadIcon(icon: "rectangle.stack", tint: c.ink2, size: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(d.name).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                                        Text("\(d.ids.count) cards").font(PPFont.body(12.5)).foregroundStyle(c.muted)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            PPButton("Study", height: 36) { startSession(listCards(Selection(deck: d.id)), from: nil) }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .overlay(alignment: .bottom) {
                            if i < mine.count - 1 { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 14) }
                        }
                    }
                }
            }
        }
    }

    // MARK: List

    private var list: some View {
        var all = listCards(listSel)
        var chips: [(String, String)] = []
        if !listSel.cat.isEmpty, let s = current {
            let ths = s.themes.filter { t in all.contains { $0.theme == t.key } }
            if ths.count > 1 { chips = [("", "All")] + ths.map { ($0.key, "\($0.key) \($0.name)") } }
            if !listFilter.isEmpty { all = all.filter { $0.theme == listFilter } }
        } else if !listSel.theme.isEmpty, let s = current {
            let ks = s.cats.filter { k in all.contains { $0.cat == k.key } }
            if ks.count > 1 { chips = [("", "All")] + ks.map { ($0.key, $0.name) } }
            if !listFilter.isEmpty { all = all.filter { $0.cat == listFilter } }
        }
        let shownCards = listSel.deck.isEmpty ? all.sorted { $0.weight > $1.weight } : all
        let known = shownCards.filter { state($0) == .known }.count
        let due = shownCards.filter { state($0) == .due }.count
        let pct = shownCards.isEmpty ? 0 : Int((Double(known) / Double(shownCards.count) * 100).rounded())
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                backRow("Cards") { PPMotion.with(PPMotion.short, reduced: reduceMotion) { screen = .home } }
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(shownCards.count) cards · \(pct)% known\(due > 0 ? " · \(due) due" : "")".uppercased())
                        .font(PPFont.mono(10.5, .medium))
                        .tracking(0.8)
                        .foregroundStyle(c.accent)
                    Text(listTitle(listSel)).font(PPFont.display(26, .bold)).foregroundStyle(c.ink)
                    Text("Highlighted words are the ones that earn the mark.").font(PPFont.body(13)).foregroundStyle(c.muted)
                }
                HStack(spacing: 10) {
                    PPButton("Study all \(shownCards.count)", kind: .primary, trailingIcon: "arrow.right") {
                        startSession(ExamCards.order(shownCards, reviews: reviews), from: listSel)
                    }
                    .disabled(shownCards.isEmpty)
                    if !listSel.deck.isEmpty {
                        PPButton("Delete deck") { deleteDeck(listSel.deck) }
                    }
                    Spacer()
                    Toggle("Hide answers", isOn: $hideAnswers)
                        .toggleStyle(.switch)
                        .font(PPFont.body(13.5, .medium))
                        .fixedSize()
                        .tint(c.accent)
                        .onChange(of: hideAnswers) { _ in shown = [] }
                }
                if !chips.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(chips, id: \.0) { item in
                                Chip(item.1, selected: listFilter == item.0) { listFilter = item.0 }
                            }
                        }
                    }
                }
                rows(shownCards)
            }
            .padding(.horizontal, layout.gutter)
            .padding(.bottom, picks.isEmpty ? 28 : 110)
            .ppContentWidth(wide: 900)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !picks.isEmpty { pickBar }
        }
    }

    private func rows(_ list: [ExamCard]) -> some View {
        LazyVStack(spacing: 8) {
            if list.isEmpty {
                Text("No cards here yet.").font(PPFont.body(14)).foregroundStyle(c.muted).padding(.vertical, 20)
            }
            ForEach(list) { card in
                let st = state(card)
                let picked = picks.contains(card.id)
                let open = !hideAnswers || shown.contains(card.id)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(st == .known ? c.ok : (st == .due ? c.accent : (st == .learning ? c.warn : c.line2)))
                            .frame(width: 8, height: 8)
                            .accessibilityLabel(["new": "Not studied yet", "due": "Due", "learning": "Learning", "known": "Known"][String(describing: st)] ?? "")
                        Text(card.code.isEmpty ? "—" : card.code).font(PPFont.mono(11, .semibold)).foregroundStyle(c.muted)
                        if card.hl { LevelTag(level: "HL") }
                        Spacer()
                        HStack(spacing: 2) {
                            ForEach(0..<3, id: \.self) { k in
                                RoundedRectangle(cornerRadius: 1).fill(k < (card.weight >= 2 ? 3 : 2) ? c.ink2 : c.line2).frame(width: 3, height: 8 + CGFloat(k) * 2)
                            }
                            Text(card.weight >= 2 ? "Often" : "Sometimes").font(PPFont.body(11)).foregroundStyle(c.muted).padding(.leading, 3)
                        }
                        .accessibilityLabel(card.weight >= 2 ? "Examined often" : "Examined sometimes")
                        Button {
                            if picked { picks.remove(card.id) } else { picks.insert(card.id) }
                        } label: {
                            Image(systemName: picked ? "checkmark" : "plus")
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(picked ? c.onPrimary : c.ink)
                                .frame(width: 34, height: 34)
                                .background(picked ? c.primary : c.paper, in: Circle())
                                .overlay(Circle().strokeBorder(picked ? Color.clear : c.line2, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(picked ? "Remove from deck picks" : "Add to a deck")
                    }
                    Text(card.question).font(PPFont.serif(16, .semibold)).foregroundStyle(c.ink).fixedSize(horizontal: false, vertical: true)
                    if hideAnswers {
                        // The answer turns over, like the card in a session.
                        FlipCard(flipped: open, vertical: false) {
                            HStack(spacing: 6) {
                                Image(systemName: "hand.tap").font(.caption.weight(.semibold))
                                Text("Say it, then tap to flip").font(PPFont.body(13.5, .medium))
                            }
                            .foregroundStyle(c.accent)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(c.accentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } back: {
                            Text(marked(card.answer, size: 14.5))
                                .font(PPFont.body(14.5))
                                .foregroundStyle(c.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(c.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            PPMotion.with(Flip.turn, reduced: reduceMotion) {
                                if open { shown.remove(card.id) } else { shown.insert(card.id) }
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint(open ? "Hides the answer" : "Shows the answer")
                    } else {
                        Text(marked(card.answer, size: 14.5)).font(PPFont.body(14.5)).foregroundStyle(c.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(picked ? c.accent : c.line, lineWidth: picked ? 2 : 1))
            }
        }
    }

    private var pickBar: some View {
        HStack(spacing: 10) {
            Text("\(picks.count) card\(picks.count == 1 ? "" : "s") picked").font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
            Spacer(minLength: 4)
            PPButton("Save as deck") { deckName = "Mock revision"; askDeckName = true }
            PPButton("Study", kind: .primary) {
                let map = byID
                startSession(ExamCards.order(picks.compactMap { map[$0] }, reviews: reviews), from: screen == .list ? listSel : nil)
            }
            Button { picks = [] } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(c.ink).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Clear picks")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .ppGlass(in: Capsule(), fallback: c.paper, border: c.line)
        .padding(.horizontal, layout.gutter)
        .padding(.bottom, 10)
    }

    private func saveDeck() {
        let name = deckName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !picks.isEmpty else { return }
        let d = ExamDeck(id: "d" + String(Int(Date().timeIntervalSince1970), radix: 36), name: String(name.prefix(60)), subj: current?.key ?? "", ids: Array(picks))
        decks.insert(d, at: 0)
        ExamDecks.save(decks, user: userID)
        picks = []
        app.show("Saved “\(d.name)”")
    }

    private func deleteDeck(_ id: String) {
        decks.removeAll { $0.id == id }
        ExamDecks.save(decks, user: userID)
        PPMotion.with(PPMotion.medium, reduced: reduceMotion) { screen = .home }
    }

    private func backRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 2) {
                Image(systemName: "chevron.left").font(.body.weight(.semibold))
                Text(title).font(PPFont.body(15, .semibold)).lineLimit(1)
            }
            .foregroundStyle(c.ink)
            .padding(.leading, 8)
            .padding(.trailing, 14)
            .frame(height: 40)
            .ppGlass(in: Capsule(), interactive: true, fallback: c.paper, border: c.line)
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Back to \(title)")
        .padding(.top, 8)
    }

    // MARK: Study

    private func startSession(_ list: [ExamCard], from: Selection?) {
        let ids = list.map { $0.id }
        if ids.isEmpty {
            app.show("No cards to study here yet.")
            return
        }
        session = Session(ids: ids, from: from)
        PPMotion.with(PPMotion.short, reduced: reduceMotion) { screen = .study }
    }

    private func leaveStudy() {
        PPMotion.with(PPMotion.short, reduced: reduceMotion) {
            if let from = session?.from {
                listSel = from
                screen = .list
            } else {
                screen = .home
            }
            session = nil
        }
    }

    @ViewBuilder
    private var study: some View {
        if let s = session {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if s.done {
                        done(s)
                    } else if let card = byID[s.ids[s.i]] {
                        studyTop(s)
                        studyCard(card, s)
                        studyControls(card, s)
                    }
                }
                .padding(.horizontal, layout.gutter)
                .padding(.bottom, 28)
                .ppContentWidth(wide: 720)
            }
        } else {
            Color.clear.onAppear { screen = .home }
        }
    }

    private func studyTop(_ s: Session) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                backRow(s.from.map { listTitle($0) } ?? "Cards") { leaveStudy() }
                Spacer()
                HStack(spacing: 2) {
                    ForEach([("flip", "Flip"), ("write", "Write it")], id: \.0) { item in
                        let on = studyMode == item.0
                        Button {
                            studyMode = item.0
                            session?.revealed = false
                            session?.checked = false
                        } label: {
                            Text(item.1)
                                .font(PPFont.body(12.5, on ? .semibold : .medium))
                                .foregroundStyle(c.ink)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 32)
                                .background(on ? c.paper : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(c.surface2, in: Capsule())
            }
            HStack(spacing: 10) {
                AccentBar(value: Double(s.i) / Double(max(1, s.ids.count)))
                Text("\(s.i + 1) / \(s.ids.count)").font(PPFont.mono(11)).foregroundStyle(c.muted)
            }
            HStack(spacing: 14) {
                sessionStat("\(s.ids.count - s.i)", "left")
                sessionStat("\(s.rated["again"] ?? 0)", "again")
                sessionStat("\(s.i)", "done")
            }
        }
    }

    private func sessionStat(_ n: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(n).font(PPFont.body(13, .bold)).foregroundStyle(c.ink)
            Text(label).font(PPFont.body(12)).foregroundStyle(c.muted)
        }
    }

    private func studyCard(_ card: ExamCard, _ s: Session) -> some View {
        let write = studyMode == "write" && card.write
        let revealed = write ? s.checked : s.revealed
        return FlipCard(flipped: revealed) {
            cardFront(card, s, write: write)
        } back: {
            cardBack(card, s, write: write)
        }
        .id(card.id)
        .transition(.asymmetric(
            insertion: .move(edge: .trailing).combined(with: .opacity),
            removal: .move(edge: .leading).combined(with: .opacity)
        ))
        .contentShape(Rectangle())
        .gesture(TapGesture().onEnded { flip() }, including: write ? .subviews : .all)
        .accessibilityAction(named: revealed ? "Show question" : "Show answer") {
            if !write { flip() }
        }
    }

    /// Turn the card over.
    private func flip() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        PPMotion.with(Flip.turn, reduced: reduceMotion) { session?.revealed.toggle() }
    }

    private func cardHeader(_ card: ExamCard) -> some View {
        let subject = subjects.first { $0.key == card.subjectKey }
        let tone = BannerArt.tone(subject?.name ?? "", dark: c.dark)
        return HStack(alignment: .center, spacing: 8) {
            Circle().fill(tone).frame(width: 8, height: 8)
            Text("\(subject?.name.replacingOccurrences(of: "Business Management", with: "Business") ?? "") · \(subject?.catName(card.cat) ?? "")")
                .font(PPFont.body(12.5, .semibold))
                .foregroundStyle(c.ink2)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text("\(subject?.codeLabel(card) ?? card.code)\(card.hl ? " · HL" : "")")
                .font(PPFont.mono(11, .medium))
                .foregroundStyle(c.muted)
                .lineLimit(1)
        }
    }

    private func cardFace<Content: View>(back: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) { content() }
            .padding(22)
            .frame(maxWidth: .infinity, minHeight: 340, maxHeight: .infinity, alignment: .topLeading)
            .background(c.paper, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(back ? c.accent.opacity(0.35) : c.line, lineWidth: back ? 1.5 : 1)
            )
            .shadow(color: .black.opacity(c.dark ? 0.3 : 0.07), radius: 14, y: 8)
    }

    private func cardFront(_ card: ExamCard, _ s: Session, write: Bool) -> some View {
        cardFace(back: false) {
            cardHeader(card)
            Text(card.question)
                .font(PPFont.serif(23, .semibold))
                .foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
            if write {
                TextField("Write your answer as you would in the exam", text: Binding(
                    get: { session?.typed ?? "" },
                    set: { session?.typed = $0 }
                ), axis: .vertical)
                    .lineLimit(3...8)
                    .font(PPFont.body(16))
                    .foregroundStyle(c.ink)
                    .padding(12)
                    .background(c.bg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line2, lineWidth: 1))
            } else if studyMode == "write" {
                Text("This one is quicker to flip: just say it, then check.").font(PPFont.body(13)).foregroundStyle(c.muted)
            }
            Spacer(minLength: 16)
            if !write {
                HStack(spacing: 6) {
                    Image(systemName: "hand.tap").font(.footnote.weight(.semibold))
                    Text("Say the answer, then tap to flip")
                        .font(PPFont.body(13, .medium))
                }
                .foregroundStyle(c.muted)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func cardBack(_ card: ExamCard, _ s: Session, write: Bool) -> some View {
        let hits = write && s.checked ? card.points.map { ExamCards.hit(s.typed, $0) } : nil
        let nHit = hits?.filter { $0 }.count ?? 0
        return cardFace(back: true) {
            cardHeader(card)
            Text(card.question)
                .font(PPFont.body(14, .medium))
                .foregroundStyle(c.muted)
                .lineLimit(3)
            if write && !s.typed.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("YOUR ANSWER").font(PPFont.mono(10, .semibold)).tracking(0.8).foregroundStyle(c.muted)
                    Text(s.typed).font(PPFont.body(15)).foregroundStyle(c.ink2).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(c.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Rectangle().fill(c.line).frame(height: 1)
            Text("MARKSCHEME WORDING").font(PPFont.mono(10, .semibold)).tracking(0.8).foregroundStyle(c.accent)
            Text(marked(card.answer, size: 18))
                .font(PPFont.body(18))
                .foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !card.points.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(hits != nil ? "\(nHit) of \(card.points.count) mark points in your answer:" : "Must include:")
                        .font(PPFont.body(12.5, .medium))
                        .foregroundStyle(c.muted)
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(Array(card.points.enumerated()), id: \.offset) { j, p in
                            let hit = hits?[j]
                            HStack(spacing: 4) {
                                if let hit = hit {
                                    Image(systemName: hit ? "checkmark" : "xmark").font(.caption2.weight(.bold))
                                }
                                Text(p.label).font(PPFont.body(12.5, .medium))
                            }
                            .foregroundStyle(hit == nil ? c.ink : (hit! ? c.ok : c.bad))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background((hit == nil ? c.surface2 : (hit! ? c.okSoft : c.badSoft)), in: Capsule())
                            .accessibilityLabel("\(hit == nil ? "" : (hit! ? "In your answer: " : "Missing: "))\(p.label)")
                        }
                    }
                }
            }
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
                Text("Also asked as: \(card.also)").font(PPFont.body(13)).italic().foregroundStyle(c.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func interval(_ card: ExamCard, _ rating: String) -> String {
        if let r = reviews[card.id], let v = r.intervals[rating], !v.isEmpty { return v }
        return newIntervals[rating] ?? ""
    }

    @ViewBuilder
    private func studyControls(_ card: ExamCard, _ s: Session) -> some View {
        let write = studyMode == "write" && card.write
        let revealed = write ? s.checked : s.revealed
        if revealed {
            let hits = write ? card.points.filter { ExamCards.hit(s.typed, $0) }.count : -1
            let suggest = !write || card.points.isEmpty ? "" : (hits == card.points.count ? "good" : (hits == 0 ? "again" : "hard"))
            HStack(spacing: 8) {
                ForEach(ratings, id: \.0) { item in
                    let iv = interval(card, item.0)
                    let sug = suggest == item.0
                    Button {
                        rate(card, item.0)
                    } label: {
                        VStack(spacing: 2) {
                            Text(item.1).font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
                            Text(iv.isEmpty ? " " : iv).font(PPFont.mono(10.5)).foregroundStyle(c.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(sug ? c.accent.opacity(0.10) : c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(sug ? c.accent : c.line2, lineWidth: sug ? 2 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("\(item.1)\(iv.isEmpty ? "" : ", next in \(iv)")\(sug ? ", suggested" : "")")
                }
            }
            HStack {
                if !write {
                    Button("Flip back") { flip() }
                        .font(PPFont.body(13.5, .medium))
                        .foregroundStyle(c.ink)
                        .frame(minHeight: 40)
                }
                Spacer()
                pickInStudy(card)
            }
        } else if write {
            HStack {
                pickInStudy(card)
                Spacer()
                PPButton("Check my wording", kind: .primary) {
                    if (session?.typed ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        app.show("Write your answer first.")
                    } else {
                        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                        PPMotion.with(Flip.turn, reduced: reduceMotion) { session?.checked = true }
                    }
                }
            }
        } else {
            PPButton("Show answer", kind: .primary, icon: "arrow.triangle.2.circlepath", expand: true, height: 52) {
                flip()
            }
            HStack {
                Spacer()
                pickInStudy(card)
            }
        }
    }

    private func pickInStudy(_ card: ExamCard) -> some View {
        let on = picks.contains(card.id)
        return Button {
            if on { picks.remove(card.id) } else { picks.insert(card.id) }
        } label: {
            Text(on ? "✓ Picked for a deck" : "+ Pick for a deck").font(PPFont.body(13, .medium)).foregroundStyle(c.ink).frame(minHeight: 40)
        }
        .buttonStyle(.plain)
    }

    private func rate(_ card: ExamCard, _ rating: String) {
        guard var s = session else { return }
        s.rated[rating, default: 0] += 1
        if rating == "again" { s.missed.append(card.id) }
        s.i += 1
        s.revealed = false
        s.checked = false
        s.typed = ""
        PPMotion.with(PPMotion.long, reduced: reduceMotion) { session = s }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // Move on at once; save in the background (queued if offline).
        let id = card.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? card.id
        Task {
            do {
                let r = try await app.api.post("/api/exam-cards/\(id)/review", ["rating": rating])
                if !r["review"].dict.isEmpty { reviews[card.id] = ExamCardReview(r["review"]) }
            } catch {
                // Keep it out of "due" on this device until the review syncs.
                let later = Date().addingTimeInterval(rating == "again" ? 15 * 60 : 24 * 3600)
                let prev = reviews[card.id]
                reviews[card.id] = ExamCardReview(J([
                    "due_at": ExamCards.iso(later),
                    "last_rating": rating,
                    "reps": (prev?.reps ?? 0) + 1,
                ] as [String: Any]))
            }
        }
    }

    private func done(_ s: Session) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            backRow(s.from.map { listTitle($0) } ?? "Cards") { leaveStudy() }
            MonoLabel("Session complete", color: c.accent)
            Text("\(s.ids.count) card\(s.ids.count == 1 ? "" : "s") done").font(PPFont.display(26, .bold)).foregroundStyle(c.ink)
            HStack(spacing: 10) {
                ForEach(ratings, id: \.0) { item in
                    VStack(spacing: 2) {
                        Text("\(s.rated[item.0] ?? 0)").font(PPFont.display(22, .bold)).foregroundStyle(c.ink)
                        Text(item.1).font(PPFont.body(12)).foregroundStyle(c.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background(c.paper, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                }
            }
            Text("Cards you rated Again come back in a few minutes; the rest when they are due.")
                .font(PPFont.body(13))
                .foregroundStyle(c.muted)
            HStack(spacing: 10) {
                PPButton("Back to cards", kind: .primary) { leaveStudy() }
                if !s.missed.isEmpty {
                    let missed = s.missed.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                    PPButton("Go over the \(missed.count) again") {
                        session = Session(ids: missed, from: s.from)
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    /// **words** earn the mark: shown bold in the accent colour.
    private func marked(_ text: String, size: CGFloat) -> AttributedString {
        var out = AttributedString()
        for (i, part) in text.components(separatedBy: "**").enumerated() {
            var a = AttributedString(part)
            if i % 2 == 1 {
                a.font = PPFont.body(size, .bold)
                a.foregroundColor = c.accent
            }
            out.append(a)
        }
        return out
    }
}
