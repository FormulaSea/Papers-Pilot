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

    static func iso(_ date: Date = Date()) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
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
        if let r = r, let due = ISO8601DateFormatter().date(from: r.dueAt), due.timeIntervalSince(now) >= 21 * 86400 { return "known" }
        return "learning"
    }
}
