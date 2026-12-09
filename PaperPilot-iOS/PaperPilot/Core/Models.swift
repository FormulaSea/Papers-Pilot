import Foundation

struct SubjectPref: Hashable {
    var subject: String
    var level: String
}

struct User {
    var raw: [String: Any]

    init(_ j: J) { raw = j.dict }

    var id: Int { J(raw)["id"].int }
    var username: String { J(raw)["username"].string }
    var displayName: String { J(raw)["display_name"].string }
    var role: String { J(raw)["role"].string("student") }
    var name: String { displayName.isEmpty ? username : displayName }
    var firstName: String { name.split(separator: " ").first.map(String.init) ?? name }
    var initial: String { name.first.map { String($0).uppercased() } ?? "U" }
    var isAdmin: Bool { role == "admin" || J(raw)["is_root_owner"].bool }
    var uiPrefs: J { J(raw)["ui_prefs"] }

    var subjects: [SubjectPref] {
        J(raw)["my_subjects"].list
            .map { SubjectPref(subject: $0["subject"].string, level: $0["level"].string("HL")) }
            .filter { !$0.subject.isEmpty }
    }
}

/// One past-paper question as the bank returns it.
final class Question: ObservableObject, Identifiable {
    @Published var raw: [String: Any]

    init(_ j: J) { raw = j.dict }

    private var j: J { J(raw) }

    var id: Int { j["db_id"].int(j["id"].int) }
    var subject: String { j["subject_name"].string }
    var level: String { j["level"].string }
    var paper: String { j["paper"].string }
    var session: String { j["session"].string }
    var tz: String { j["tz"].string }
    var year: Int { j["year"].int }
    var marks: Int { j["marks"].int }
    var difficulty: String { j["difficulty"].string }
    var topic: String { j["topic"].string }
    var isMCQ: Bool { j["is_mcq"].bool }
    var mcqAnswer: String { j["mcq_answer"].string.trimmingCharacters(in: .whitespaces).uppercased() }
    var text: String { j["question_text"].string(j["reconstructed_text"].string) }
    var answer: String { j["answer_text"].string }
    var questionImages: [String] { j["question_urls"].strings }
    var markschemeImages: [String] { j["markscheme_urls"].strings }
    var attempts: Int { j["attempts_count"].int }
    var wrongCount: Int { j["wrong_count"].int }

    var status: String {
        get { j["mastery_status"].string }
        set { raw["mastery_status"] = newValue }
    }

    var bookmarked: Bool {
        get { j["is_bookmarked"].bool }
        set { raw["is_bookmarked"] = newValue }
    }

    var userNotes: String {
        get { j["user_notes"].string }
        set { raw["user_notes"] = newValue }
    }

    func merge(_ other: J) {
        var next = raw
        for (k, v) in other.dict { next[k] = v }
        raw = next
    }

    /// "May 2025 · Paper 1 · TZ2"
    var sourceLine: String {
        var parts: [String] = []
        if !session.isEmpty {
            parts.append(year > 0 && !session.contains("\(year)") ? "\(session) \(year)" : session)
        } else if year > 0 {
            parts.append("\(year)")
        }
        if !paper.isEmpty { parts.append(paper.count <= 2 ? "Paper \(paper)" : paper) }
        if !tz.isEmpty { parts.append(tz) }
        return parts.joined(separator: " · ")
    }
}

struct Note: Identifiable {
    let raw: [String: Any]

    init(_ j: J) { raw = j.dict }

    private var j: J { J(raw) }

    var id: Int { j["id"].int }
    var subject: String { j["subject_name"].string }
    var level: String { j["level"].string }
    var unit: String { j["unit_display"].string(j["unit_name"].string("General")) }
    var unitOrder: Int { j["unit_order"].int(999) }
    var code: String { j["syllabus_code"].string }
    var title: String { j["title"].string(j["topic"].string) }
    var topic: String { j["topic"].string }
    var hasPDF: Bool { j["has_pdf"].bool }
    var pageCount: Int { j["page_count"].int }
    var marginNotes: Int { j["annotation_count"].int }
    var read: J { j["read"] }
}

struct Pack: Identifiable {
    let raw: [String: Any]

    init(_ j: J) { raw = j.dict }

    private var j: J { J(raw) }

    var id: Int { j["id"].int }
    var name: String { j["pack_title"].string(j["name"].string("Practice pack")) }
    var count: Int { j["question_count"].int(j["q_count"].int) }
    var marks: Int { j["total_marks"].int }
    var questionIDs: [Int] { j["question_ids"].list.map { $0.int } }
}

struct ConceptCard: Identifiable {
    let raw: [String: Any]

    init(_ j: J) { raw = j.dict }

    private var j: J { J(raw) }

    var id: String { j["card_id"].string(j["id"].string) }
    var subject: String { j["subject_name"].string(j["subject"].string) }
    var topic: String { j["topic"].string }
    var front: String { j["front_text"].string(j["front"].string) }
    var back: String { j["back_text"].string(j["back"].string) }

    func interval(_ rating: String) -> String { j["next_intervals"][rating].string }
}

/// Subject and syllabus naming rules shared by every screen (same as the website).
enum Syllabus {
    static func shortSubject(_ s: String) -> String {
        var clean = s.trimmingCharacters(in: .whitespaces)
        clean = clean.replacingOccurrences(of: "^IB\\s+", with: "", options: [.regularExpression, .caseInsensitive])
        clean = clean.replacingOccurrences(of: "\\s*\\(First Assessment \\d{4}\\)\\s*$", with: "", options: [.regularExpression, .caseInsensitive])
        clean = clean.replacingOccurrences(of: "\\s+(?:HL|SL|SL/HL)\\s*$", with: "", options: [.regularExpression, .caseInsensitive])
        let low = clean.lowercased()
        if low.hasPrefix("mathematics: analysis") { return "Math AA" }
        if low.hasPrefix("mathematics: applications") { return "Math AI" }
        return clean
    }

    /// Three-letter code for the boarding pass, e.g. "PHY".
    static func airportCode(_ subject: String) -> String {
        let short = shortSubject(subject)
        if short == "Math AA" { return "MAA" }
        if short == "Math AI" { return "MAI" }
        let letters = short.uppercased().filter { $0.isLetter }
        let consonants = letters.dropFirst().filter { !"AEIOU".contains($0) }
        let code = String(letters.prefix(1)) + String(consonants.prefix(2))
        return code.count == 3 ? code : String(letters.prefix(3))
    }

    static func symbol(_ subject: String) -> String {
        let low = subject.lowercased()
        if low.contains("physic") { return "atom" }
        if low.contains("chem") { return "flask" }
        if low.contains("bio") { return "leaf" }
        if low.contains("math") { return "function" }
        if low.contains("econ") || low.contains("business") { return "chart.line.uptrend.xyaxis" }
        if low.contains("computer") { return "chevron.left.forwardslash.chevron.right" }
        if low.contains("psych") { return "brain.head.profile" }
        if low.contains("geo") || low.contains("environment") { return "globe.europe.africa" }
        if low.contains("hist") || low.contains("politic") { return "building.columns" }
        return "book.closed"
    }

    /// "A.2 Forces and momentum" → "A.2"; "Structure 1.4 …" → "S1.4".
    static func code(_ rawTopic: String) -> String {
        var t = rawTopic.replacingOccurrences(of: "^\\s*theme\\s+[a-e]\\s*[:\\-–·]\\s*", with: "", options: [.regularExpression, .caseInsensitive])
        t = t.trimmingCharacters(in: .whitespaces)
        if let r = t.range(of: "^(Structure|Reactivity)\\s+(\\d\\.\\d+)", options: [.regularExpression, .caseInsensitive]) {
            let head = String(t[r])
            let digits = head.split(separator: " ").last.map(String.init) ?? ""
            return String(head.prefix(1)).uppercased() + digits
        }
        let pattern = "^((?:SL|AHL|HL)\\s*\\d+\\.\\d+|[A-E]\\d?\\.\\d+|[SR]\\d\\.\\d+|\\d+\\.\\d+)(?=\\s|$|[:\\-–·])"
        if let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            return String(t[r]).replacingOccurrences(of: " ", with: "").uppercased()
        }
        return ""
    }

    /// Topic name without its code: "A.2 Forces and momentum" → "Forces and momentum".
    static func title(_ rawTopic: String) -> String {
        let c = code(rawTopic)
        if c.isEmpty { return rawTopic }
        var t = rawTopic.replacingOccurrences(of: "^\\s*theme\\s+[a-e]\\s*[:\\-–·]\\s*", with: "", options: [.regularExpression, .caseInsensitive])
        t = t.trimmingCharacters(in: .whitespaces)
        let long = "^(?:Structure|Reactivity)\\s+\\d\\.\\d+\\s*[:\\-–·]?\\s*"
        var out = t
        if t.range(of: long, options: [.regularExpression, .caseInsensitive]) != nil {
            out = t.replacingOccurrences(of: long, with: "", options: [.regularExpression, .caseInsensitive])
        } else {
            out = t.replacingOccurrences(of: "^\\S+\\s*[:\\-–·]?\\s*", with: "", options: .regularExpression)
        }
        out = out.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? rawTopic : out
    }

    /// Theme / Structure / Topic group for a topic, used to group the topic map.
    static func group(_ rawTopic: String) -> (key: String, label: String) {
        let c = code(rawTopic)
        guard let first = c.first else { return ("zz", "Other topics") }
        let rest = c.dropFirst()
        if "ABCDE".contains(first) && c.contains(".") && !c.hasPrefix("AHL") {
            return (String(first), "Theme \(first)")
        }
        if (first == "S" || first == "R") && !c.hasPrefix("SL"), let d = rest.first, d.isNumber {
            return ("\(first)\(d)", "\(first == "S" ? "Structure" : "Reactivity") \(d)")
        }
        let digits = String(c.drop(while: { !$0.isNumber }).prefix(while: { $0.isNumber }))
        if !digits.isEmpty {
            let padded = digits.count < 2 ? "0" + digits : digits
            return ("T" + padded, "Topic " + digits)
        }
        return ("zz", "Other topics")
    }

    static func band(_ pct: Double?) -> String {
        guard let p = pct else { return "none" }
        if p < 50 { return "weak" }
        if p < 75 { return "building" }
        return "strong"
    }

    static func bandLabel(_ pct: Double?) -> String {
        guard let p = pct else { return "Not started" }
        let n = Int(p.rounded())
        if p < 50 { return "Weak \(n)%" }
        if p < 75 { return "Building \(n)%" }
        return "Strong \(n)%"
    }

    /// Readable one-line text from a question's LaTeX, for list previews.
    static func plain(_ latex: String) -> String {
        var s = latex
        let symbols: [(String, String)] = [
            ("\\rightleftharpoons", "⇌"), ("\\rightarrow", "→"), ("\\Rightarrow", "⇒"), ("\\to", "→"),
            ("\\Delta", "Δ"), ("\\delta", "δ"), ("\\theta", "θ"), ("\\lambda", "λ"), ("\\omega", "ω"),
            ("\\Omega", "Ω"), ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\mu", "μ"),
            ("\\sigma", "σ"), ("\\pi", "π"), ("\\rho", "ρ"), ("\\phi", "φ"), ("\\epsilon", "ε"),
            ("\\infty", "∞"), ("\\pm", "±"), ("\\times", "×"), ("\\cdot", "·"), ("\\leq", "≤"),
            ("\\geq", "≥"), ("\\neq", "≠"), ("\\approx", "≈"), ("\\circ", "°"), ("\\int", "∫"),
        ]
        for (k, v) in symbols { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "\\\\(?:frac|dfrac)\\{([^{}]*)\\}\\{([^{}]*)\\}", with: "($1)/($2)", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\\\sqrt\\{([^{}]*)\\}", with: "√($1)", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\\\(?:text|mathrm|mathbf|textbf)\\{([^{}]*)\\}", with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\[\\[IMG:[^\\]]+\\]\\]", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\\\[a-zA-Z]+", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "[${}]", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\\\[()\\[\\],;!]", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespaces)
    }
}
