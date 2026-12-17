import Foundation

// MARK: Exam essentials cards (same as the website's Cards tab)
//
// Content: /static/exam_cards.json (built on the server by scripts/build_exam_cards.py).
// Review state: GET /api/exam-cards/reviews, POST /api/exam-cards/{id}/review (FSRS).
// The old note-generated concept cards (/api/concept-cards) are no longer shown.

struct ExamCard: Identifiable, Hashable {
    let id: String
    let subjectKey: String
    let cat: String
    let code: String
    let theme: String
    let question: String
    let answer: String
    let slip: String
    let also: String
    let weight: Int
    let hl: Bool
    /// "Write it" is offered for this card (its mark points can be checked).
    let write: Bool
    let points: [Point]

    /// A mark point: its label, and the phrasings that count for it.
    struct Point: Hashable {
        let label: String
        let matches: [String]
    }

    init(_ j: J, subjectKey: String) {
        id = j["id"].string
        self.subjectKey = subjectKey
        cat = j["cat"].string
        code = j["code"].string
        theme = j["t"].string
        question = j["q"].string
        answer = j["a"].string
        slip = j["slip"].string
        also = j["also"].string
        weight = j["w"].int(1)
        hl = j["hl"].bool
        write = j["write"].bool
        points = j["p"].list.map { Point(label: $0["k"].string, matches: $0["m"].strings) }
    }
}

struct ExamCardSubject: Identifiable {
    struct Named: Hashable {
        let key: String
        let name: String
    }

    let key: String
    let name: String
    let cats: [Named]
    let themes: [Named]
    /// The subject's own cards, then the shared command terms it uses.
    let cards: [ExamCard]

    var id: String { key }

    func catName(_ k: String) -> String { cats.first(where: { $0.key == k })?.name ?? k }
    func themeName(_ k: String) -> String { themes.first(where: { $0.key == k })?.name ?? "" }

    /// "D.1 Fields", or "Command term" for shared cards.
    func codeLabel(_ card: ExamCard) -> String {
        if card.code.isEmpty { return "Command term" }
        let name = themeName(card.theme)
        if name.isEmpty { return card.code }
        return card.code == card.theme ? name : "\(card.code) \(name)"
    }
}

struct ExamCardReview {
    let dueAt: String
    let reps: Int
    let lastRating: String
    let intervals: [String: String]

    init(_ j: J) {
        dueAt = j["due_at"].string
        reps = j["reps"].int
        lastRating = j["last_rating"].string
        var iv: [String: String] = [:]
        for k in ["again", "hard", "good", "easy"] { iv[k] = j["next_intervals"][k].string }
        intervals = iv
    }
}

enum ExamCards {
    /// New cards added to each day's pile, as on the website.
    static let newPerDay = 10

    static func parse(_ d: J) -> [ExamCardSubject] {
        let shared = d["shared"]
        return d["subjects"].list.map { s in
            let key = s["key"].string
            var cards = s["cards"].list.map { ExamCard($0, subjectKey: key) }
            let set = s["shared"].string
            if !set.isEmpty {
                cards += shared[set].list.map { ExamCard($0, subjectKey: key) }
            }
            return ExamCardSubject(
                key: key,
                name: s["name"].string,
                cats: s["cats"].list.map { ExamCardSubject.Named(key: $0["k"].string, name: $0["name"].string) },
                themes: s["themes"].list.map { ExamCardSubject.Named(key: $0["k"].string, name: $0["name"].string) },
                cards: cards.filter { !$0.id.isEmpty }
            )
        }
    }

    /// The card deck for an IB subject name ("Mathematics: Analysis and Approaches" → maths).
    static func key(for subject: String) -> String? {
        let m = subject.lowercased()
        let rules: [(String, [String])] = [
            ("physics", ["physics"]), ("chemistry", ["chemistry"]), ("biology", ["biology"]),
            ("maths", ["math", "analysis"]), ("politics", ["politic"]), ("economics", ["econom"]),
            ("business", ["business"]), ("psychology", ["psycholog"]),
        ]
        return rules.first(where: { $0.1.contains(where: { m.contains($0) }) })?.0
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func iso(_ date: Date = Date()) -> String {
        isoFormatter.string(from: date)
    }

    enum State { case new, due, learning, known }

    static func state(_ r: ExamCardReview?, now: String) -> State {
        guard let r = r, r.reps > 0 || !r.lastRating.isEmpty else { return .new }
        if !r.dueAt.isEmpty && r.dueAt <= now { return .due }
        return (r.lastRating == "good" || r.lastRating == "easy") ? .known : .learning
    }

    /// Which pile a card is in: Today (due or new), Learning, Known (three weeks or more away).
    static func pile(_ r: ExamCardReview?, now: Date = Date()) -> String {
        let st = state(r, now: iso(now))
        if st == .new || st == .due { return "today" }
        if let r = r, let due = isoFormatter.date(from: r.dueAt), due.timeIntervalSince(now) >= 21 * 86400 { return "known" }
        return "learning"
    }
}

extension ExamCards {
    /// Due first (oldest first), then new cards by how often they are examined, then the rest by due date.
    static func order(_ cards: [ExamCard], reviews: [String: ExamCardReview]) -> [ExamCard] {
        let now = iso()
        func rank(_ c: ExamCard) -> (Int, String) {
            guard let r = reviews[c.id], r.reps > 0 || !r.lastRating.isEmpty else { return (1, String(9 - c.weight)) }
            if !r.dueAt.isEmpty && r.dueAt <= now { return (0, r.dueAt) }
            return (2, r.dueAt)
        }
        return cards.enumerated().sorted { a, b in
            let x = rank(a.element), y = rank(b.element)
            if x.0 != y.0 { return x.0 < y.0 }
            if x.1 != y.1 { return x.1 < y.1 }
            return a.offset < b.offset
        }.map { $0.element }
    }

    /// Text folded the website's way before checking mark points.
    static func norm(_ s: String) -> String {
        let sup: [Character: Character] = ["⁰": "0", "¹": "1", "²": "2", "³": "3", "⁴": "4", "⁵": "5", "⁶": "6", "⁷": "7", "⁸": "8", "⁹": "9", "⁻": "-",
                                           "₀": "0", "₁": "1", "₂": "2", "₃": "3", "₄": "4"]
        var t = String(s.lowercased().map { sup[$0] ?? $0 })
        t = t.replacingOccurrences(of: "[’']", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "colour", with: "color")
        t = t.replacingOccurrences(of: "ise\\b", with: "ize", options: .regularExpression)
        t = t.replacingOccurrences(of: "[^a-z0-9α-ωδπ+=<>≤≥≠±≪|/().\\- ]+", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// Does the typed answer contain this mark point (every word of one of its phrasings)?
    static func hit(_ text: String, _ point: ExamCard.Point) -> Bool {
        let t = " " + norm(text) + " "
        return point.matches.contains { alt in
            let words = norm(alt).split(separator: " ").map(String.init)
            return !words.isEmpty && words.allSatisfy { t.contains($0) }
        }
    }

    /// Which pile a rating's next interval sends the card to ("15m", "12h", "4d", "3w", "2mo", "1y").
    static func pile(forInterval iv: String) -> String {
        guard let m = iv.range(of: "[\\d.]+\\s*(mo|y|w|d|h|m|s)", options: [.regularExpression, .caseInsensitive]) else { return "learning" }
        let part = String(iv[m])
        let num = Double(part.prefix { $0.isNumber || $0 == "." }) ?? 0
        let unit = part.drop { $0.isNumber || $0 == "." || $0 == " " }.lowercased()
        let perDay: [String: Double] = ["s": 1.0 / 86400, "m": 1.0 / 1440, "h": 1.0 / 24, "d": 1, "w": 7, "mo": 30, "y": 365]
        let days = num * (perDay[unit] ?? 1)
        return days < 1 ? "today" : (days < 21 ? "learning" : "known")
    }
}

/// Decks you collect cards into (kept on this device per account, like the website's).
struct ExamDeck: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var subj: String
    var ids: [String]
}

enum ExamDecks {
    private static func key(_ user: Int) -> String { "pp_ex_decks_v1_\(user)" }

    static func all(user: Int) -> [ExamDeck] {
        guard let data = UserDefaults.standard.data(forKey: key(user)),
              let decks = try? JSONDecoder().decode([ExamDeck].self, from: data) else { return [] }
        return decks
    }

    static func save(_ decks: [ExamDeck], user: Int) {
        if let data = try? JSONEncoder().encode(Array(decks.prefix(30))) {
            UserDefaults.standard.set(data, forKey: key(user))
        }
    }
}
