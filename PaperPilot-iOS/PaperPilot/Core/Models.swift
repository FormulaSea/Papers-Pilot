import Foundation
import Combine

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
    /// Chosen profile picture. A saved "plane" (before the lanterns) is the lantern now, as on the website.
    var avatar: String? {
        let a = J(raw)["avatar"].string
        if a.isEmpty { return nil }
        return a == "plane" ? "lantern" : a
    }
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
    var topic: String {
        let rawT = j["topic"].string
        return rawT
            .replacingOccurrences(of: "(\\s*\\[(?:SL|HL|AHL)\\])(?:\\s*\\[(?:SL|HL|AHL)\\])+", with: "$1", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var isMCQ: Bool { j["is_mcq"].bool }
    var mcqAnswer: String { j["mcq_answer"].string.trimmingCharacters(in: .whitespaces).uppercased() }
    /// Recovers standalone A/B/C/D from answer_text if mcq_answer wasn't populated.
    var effectiveMcqAnswer: String {
        let direct = mcqAnswer
        if ["A", "B", "C", "D"].contains(direct) { return direct }
        let ans = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = ans.range(of: "^(?:(?:answer|correct\\s+answer|key)\\s*[:\\-–]?\\s*)?([A-D])(?:\\s*[\\.\\)]?\\s*)$", options: [.regularExpression, .caseInsensitive]) {
            let matched = String(ans[r]).uppercased()
            if let lastLetter = matched.last(where: { "ABCD".contains($0) }) {
                return String(lastLetter)
            }
        }
        return ""
    }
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
    var source: String { j["source"].string }
    var subject: String { j["subject_name"].string }
    var level: String { j["level"].string }
    var unit: String { j["unit_display"].string(j["unit_name"].string("General")) }
    var unitOrder: Int { j["unit_order"].int(999) }
    var code: String { j["syllabus_code"].string }
    var title: String { j["title"].string(j["topic"].string) }
    var topic: String {
        let rawT = j["topic"].string
        return rawT
            .replacingOccurrences(of: "(\\s*\\[(?:SL|HL|AHL)\\])(?:\\s*\\[(?:SL|HL|AHL)\\])+", with: "$1", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var hasPDF: Bool { j["has_pdf"].bool }
    var pdfSHA256: String { j["pdf_sha256"].string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    var pageCount: Int { j["page_count"].int }
    var pdfSizeBytes: Int { j["pdf_size_bytes"].int }
    var marginNotes: Int { j["annotation_count"].int }
    var read: J { j["read"] }

    /// True when this note is explicitly marked HL-only (hidden for SL students when filtering).
    var isHLOnly: Bool {
        let lv = level.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if lv == "HL" || lv == "AHL" { return true }
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if c.hasPrefix("AHL") || c.hasPrefix("HL") { return true }
        let t = title.lowercased()
        if t.contains("(hl only)") || t.contains("[hl only]") || t.contains(" hl only") { return true }
        return false
    }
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
    var topic: String {
        let rawT = j["topic"].string
        return rawT
            .replacingOccurrences(of: "(\\s*\\[(?:SL|HL|AHL)\\])(?:\\s*\\[(?:SL|HL|AHL)\\])+", with: "$1", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var front: String { j["front_text"].string(j["front"].string) }
    var back: String { j["back_text"].string(j["back"].string) }

    func interval(_ rating: String) -> String { j["next_intervals"][rating].string }
}

/// Subject and syllabus naming rules shared by every screen (same as the website & Android).
enum Syllabus {
    struct ResolvedUnit {
        let key: String
        let label: String
        let order: Int
        let code: String
    }

    static func shortSubject(_ s: String) -> String {
        var clean = s.trimmingCharacters(in: .whitespaces)
        clean = clean.replacingOccurrences(of: "^IB\\s+", with: "", options: [.regularExpression, .caseInsensitive])
        clean = clean.replacingOccurrences(of: "\\s*\\(First Assessment \\d{4}\\)\\s*$", with: "", options: [.regularExpression, .caseInsensitive])
        clean = clean.replacingOccurrences(of: "\\s+(?:HL|SL|SL/HL)\\s*$", with: "", options: [.regularExpression, .caseInsensitive])
        let low = clean.lowercased()
        if low.hasPrefix("mathematics: analysis") || low.hasPrefix("math aa") || low.hasPrefix("maths aa") || low == "mathematics aa" { return "Maths AA" }
        if low.hasPrefix("mathematics: applications") || low.hasPrefix("math ai") || low.hasPrefix("maths ai") || low == "mathematics ai" { return "Maths AI" }
        return clean
    }

    /// Canonical normalized subject key so "IB Chemistry (First Assessment 2025)" and "Chemistry HL" match.
    static func canonicalSubjectKey(_ s: String) -> String {
        let short = shortSubject(s).lowercased()
            .replacingOccurrences(of: "&", with: "and")
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if short == "math aa" || short == "maths aa" || short.hasPrefix("mathematics analysis") { return "math aa" }
        if short == "math ai" || short == "maths ai" || short.hasPrefix("mathematics applications") { return "math ai" }
        if short == "ess" || short.contains("environmental systems") { return "environmental systems and societies" }
        if short == "cs" || short.contains("computer science") { return "computer science" }
        return short
    }

    static func sameSubject(_ a: String, _ b: String) -> Bool {
        let ka = canonicalSubjectKey(a)
        let kb = canonicalSubjectKey(b)
        if ka.isEmpty || kb.isEmpty { return false }
        if ka == kb { return true }
        // Handle generic "Mathematics" matching Math AA/AI only when exact canonical failed and one is generic "mathematics".
        if (ka == "mathematics" && (kb == "math aa" || kb == "math ai")) ||
           (kb == "mathematics" && (ka == "math aa" || ka == "math ai")) {
            return true
        }
        return false
    }

    /// Deduplicates subject names by canonical key, preferring clean "IB ..." names over legacy suffixes.
    static func deduplicatedSubjects(_ names: [String]) -> [String] {
        var order: [String] = []
        var best: [String: String] = [:]
        for raw in names {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            let key = canonicalSubjectKey(trimmed)
            if let existing = best[key] {
                let existingHasLegacy = existing.lowercased().contains("first assessment") ||
                    existing.range(of: "\\s+(?:HL|SL|SL/HL)$", options: [.regularExpression, .caseInsensitive]) != nil
                let nextHasLegacy = trimmed.lowercased().contains("first assessment") ||
                    trimmed.range(of: "\\s+(?:HL|SL|SL/HL)$", options: [.regularExpression, .caseInsensitive]) != nil
                if existingHasLegacy && !nextHasLegacy {
                    best[key] = trimmed
                }
            } else {
                order.append(key)
                best[key] = trimmed
            }
        }
        return order.compactMap { best[$0] }
    }

    /// Three-letter code for the boarding pass, e.g. "PHY".
    static func airportCode(_ subject: String) -> String {
        let short = shortSubject(subject)
        if short == "Maths AA" { return "MAA" }
        if short == "Maths AI" { return "MAI" }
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

    /// "A.2 Forces and momentum" → "A.2"; "Structure 1.4 …" → "S1.4"; "T.1 ..." → "T.1".
    static func code(_ rawTopic: String) -> String {
        var t = rawTopic.replacingOccurrences(of: "^\\s*theme\\s+[a-e]\\s*[:\\-–·]\\s*", with: "", options: [.regularExpression, .caseInsensitive])
        t = t.trimmingCharacters(in: .whitespaces)
        if let r = t.range(of: "^(Structure|Reactivity)\\s+(\\d\\.\\d+)", options: [.regularExpression, .caseInsensitive]) {
            let head = String(t[r])
            let digits = head.split(separator: " ").last.map(String.init) ?? ""
            return String(head.prefix(1)).uppercased() + digits
        }
        let pattern = "^((?:SL|AHL|HL)\\s*\\d+\\.\\d+|[A-E]\\d?\\.\\d+|[SR]\\d\\.\\d+|T\\.\\d+|\\d+\\.\\d+)(?=\\s|$|[:\\-–·])"
        if let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
            return String(t[r]).replacingOccurrences(of: "\\s+", with: "", options: .regularExpression).uppercased()
        }
        return ""
    }

    /// Topic name without its code: "A.2 Forces and momentum" → "Forces and momentum",
    /// and "1. Algebra" with code "1" → "Algebra".
    static func title(_ rawTopic: String, code forcedCode: String = "") -> String {
        let c = forcedCode.isEmpty ? code(rawTopic) : forcedCode
        if c.isEmpty { return rawTopic }
        var t = rawTopic.replacingOccurrences(of: "^\\s*theme\\s+[a-e]\\s*[:\\-–·]\\s*", with: "", options: [.regularExpression, .caseInsensitive])
        t = t.trimmingCharacters(in: .whitespaces)
        let long = "^(?:Structure|Reactivity)\\s+\\d+(?:\\.\\d+)?\\s*[:\\-–·]?\\s*"
        let lvlCode = "^(?:SL|AHL|HL)\\s*\\d+\\.\\d+\\s*[:\\-–·]?\\s*"
        let escaped = NSRegularExpression.escapedPattern(for: c)
        let singleNum = "^\(escaped)\\s*[:.\\-–·]\\s*"
        var out = t
        if t.range(of: long, options: [.regularExpression, .caseInsensitive]) != nil {
            out = t.replacingOccurrences(of: long, with: "", options: [.regularExpression, .caseInsensitive])
        } else if t.range(of: lvlCode, options: [.regularExpression, .caseInsensitive]) != nil {
            out = t.replacingOccurrences(of: lvlCode, with: "", options: [.regularExpression, .caseInsensitive])
        } else if t.range(of: singleNum, options: [.regularExpression, .caseInsensitive]) != nil {
            out = t.replacingOccurrences(of: singleNum, with: "", options: [.regularExpression, .caseInsensitive])
        } else if !code(rawTopic).isEmpty {
            out = t.replacingOccurrences(of: "^\\S+\\s*[:\\-–·]?\\s*", with: "", options: .regularExpression)
        }
        out = out.trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? rawTopic : out
    }

    /// Natural syllabus code comparator: umbrella (0) before leaf .1, .2, ..., .10; SL before HL/AHL.
    static func compareCode(_ rawA: String, _ rawB: String) -> Bool {
        func parse(_ raw: String) -> (Int, String, Int, Int, Int, String) {
            let up = raw.trimmingCharacters(in: .whitespaces).uppercased()
            if up.isEmpty { return (0, "", 0, 0, 0, "") }
            var lvl = 0
            var s = up
            if s.hasPrefix("AHL") {
                lvl = 2
                s = String(s.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            } else if s.hasPrefix("HL") {
                lvl = 2
                s = String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if s.hasPrefix("SL") {
                lvl = 1
                s = String(s.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            let prefix = String(s.prefix(while: { $0.isLetter }))
            let rest = String(s.dropFirst(prefix.count))
            let parts = rest.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
            let majStr = parts.first.map { String($0.prefix(while: { $0.isNumber })) } ?? ""
            let maj = Int(majStr) ?? (prefix.isEmpty ? 999 : 0)
            let hasMinor = parts.count > 1
            let minorStr = hasMinor ? String(parts[1].prefix(while: { $0.isNumber })) : ""
            let minor = Int(minorStr) ?? 0
            return (hasMinor ? 1 : 0, prefix, maj, minor, lvl, up)
        }
        let a = parse(rawA)
        let b = parse(rawB)
        if a.0 != b.0 { return a.0 < b.0 }
        if a.1 != b.1 { return a.1 < b.1 }
        if a.2 != b.2 { return a.2 < b.2 }
        if a.3 != b.3 { return a.3 < b.3 }
        if a.4 != b.4 { return a.4 < b.4 }
        return a.5.localizedStandardCompare(b.5) == .orderedAscending
    }

    private static let physicsThemes: [String: (Int, String)] = [
        "A": (1, "A · Space, Time & Motion"),
        "B": (2, "B · Particulate Nature of Matter"),
        "C": (3, "C · Wave Behaviour"),
        "D": (4, "D · Fields"),
        "E": (5, "E · Nuclear & Quantum Physics"),
        "T": (6, "Tools · Experimental Skills"),
    ]

    private static let chemThemes: [String: (Int, String)] = [
        "S1": (1, "Structure 1 · Particulate Nature"),
        "S2": (2, "Structure 2 · Bonding & Structure"),
        "S3": (3, "Structure 3 · Classification of Matter"),
        "R1": (4, "Reactivity 1 · Energetics & Entropy"),
        "R2": (5, "Reactivity 2 · Kinetics & Equilibrium"),
        "R3": (6, "Reactivity 3 · Mechanisms of Change"),
        "T": (7, "Tools · Experimental Skills"),
    ]

    private static let bioThemes: [String: (Int, String)] = [
        "A": (1, "A · Unity & Diversity"),
        "B": (2, "B · Form & Function"),
        "C": (3, "C · Interaction & Interdependence"),
        "D": (4, "D · Continuity & Change"),
        "T": (5, "Tools · Practical Skills"),
    ]

    private static let mathThemes: [String: (Int, String)] = [
        "T1": (1, "1 · Number & Algebra"),
        "T2": (2, "2 · Functions"),
        "T3": (3, "3 · Geometry & Trigonometry"),
        "T4": (4, "4 · Statistics & Probability"),
        "T5": (5, "5 · Calculus"),
        "T6": (6, "Options & Discrete"),
    ]

    private static let chemSubtopics: [(String, String, String)] = [
        ("introduction to the particulate", "S1", "S1.1"),
        ("nuclear atom", "S1", "S1.2"),
        ("electronic configurations", "S1", "S1.3"),
        ("electron configurations", "S1", "S1.3"),
        ("counting particles by mass", "S1", "S1.4"),
        ("ideal gases", "S1", "S1.5"),
        ("ionic model", "S2", "S2.1"),
        ("covalent model", "S2", "S2.2"),
        ("metallic model", "S2", "S2.3"),
        ("from models to materials", "S2", "S2.4"),
        ("periodic table", "S3", "S3.1"),
        ("functional groups", "S3", "S3.2"),
        ("measuring enthalpy", "R1", "R1.1"),
        ("energy cycles", "R1", "R1.2"),
        ("energy from fuels", "R1", "R1.3"),
        ("entropy spontaneity", "R1", "R1.4"),
        ("how much", "R2", "R2.1"),
        ("how fast", "R2", "R2.2"),
        ("how far", "R2", "R2.3"),
        ("proton transfer", "R3", "R3.1"),
        ("electron transfer", "R3", "R3.2"),
        ("electron sharing", "R3", "R3.3"),
        ("electron pair sharing", "R3", "R3.4"),
    ]

    private static let physSubtopics: [(String, String, String)] = [
        ("kinematics", "A", "A.1"),
        ("forces momentum", "A", "A.2"),
        ("work energy power", "A", "A.3"),
        ("rigid body mechanics", "A", "A.4"),
        ("galilean special relativity", "A", "A.5"),
        ("thermal energy transfers", "B", "B.1"),
        ("greenhouse effect", "B", "B.2"),
        ("gas laws", "B", "B.3"),
        ("thermodynamics", "B", "B.4"),
        ("current circuits", "B", "B.5"),
        ("simple harmonic motion", "C", "C.1"),
        ("wave model", "C", "C.2"),
        ("wave phenomena", "C", "C.3"),
        ("standing waves resonance", "C", "C.4"),
        ("doppler effect", "C", "C.5"),
        ("gravitational fields", "D", "D.1"),
        ("electric magnetic fields", "D", "D.2"),
        ("motion in electromagnetic fields", "D", "D.3"),
        ("induction", "D", "D.4"),
        ("structure of the atom", "E", "E.1"),
        ("quantum physics", "E", "E.2"),
        ("radioactive decay", "E", "E.3"),
        ("fission", "E", "E.4"),
        ("fusion stars", "E", "E.5"),
        ("measurements in physics", "T", "T.1"),
        ("processing uncertainties", "T", "T.2"),
        ("scalars vectors", "T", "T.3"),
    ]

    private static func normWords(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\band\\b", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Resolves any topic to its canonical IB syllabus unit, display label, sort order, and code.
    /// Prefers backend `unit_key`/`unit_label`/`unit_order` when provided, with full IB 2025 fallback.
    static func resolveUnit(
        subject: String,
        topic: String,
        backendKey: String = "",
        backendLabel: String = "",
        backendOrder: Int? = nil,
        backendCode: String = ""
    ) -> ResolvedUnit {
        let bk = backendKey.trimmingCharacters(in: .whitespaces)
        let bl = backendLabel.trimmingCharacters(in: .whitespaces)
        let bc = backendCode.trimmingCharacters(in: .whitespaces)
        if !bk.isEmpty && !bl.isEmpty && bk != "zz" {
            return ResolvedUnit(key: bk, label: bl, order: backendOrder ?? 50, code: bc.isEmpty ? code(topic) : bc)
        }
        let sl = subject.lowercased()
        let raw = topic.trimmingCharacters(in: .whitespaces)
        let tmatch = normWords(raw)
        let family: String
        if sl.contains("chem") { family = "chemistry" }
        else if sl.contains("phys") { family = "physics" }
        else if sl.contains("biolog") { family = "biology" }
        else if sl.contains("math") { family = "math" }
        else if sl.contains("econ") { family = "economics" }
        else if sl.contains("politic") { family = "politics" }
        else if sl.contains("psych") { family = "psychology" }
        else if sl.contains("philosoph") { family = "philosophy" }
        else if sl.contains("business") { family = "business" }
        else if sl.contains("computer") { family = "cs" }
        else if sl.contains("geograph") { family = "geography" }
        else if sl.contains("history") { family = "history" }
        else if sl.contains("environment") { family = "ess" }
        else { family = "" }

        let c = bc.isEmpty ? code(raw) : bc
        if !c.isEmpty {
            if let first = c.first, (first == "S" || first == "R"), !c.hasPrefix("SL"),
               let d = c.dropFirst().first, d.isNumber {
                let uk = "\(first)\(d)"
                let meta = chemThemes[uk] ?? (10, "\(first == "S" ? "Structure" : "Reactivity") \(d)")
                return ResolvedUnit(key: uk, label: meta.1, order: meta.0, code: c)
            }
            if let first = c.first, "ABCDE".contains(first), c.contains("."), !c.hasPrefix("AHL") {
                let uk = String(first)
                let table = family == "biology" ? bioThemes : physicsThemes
                let ordFallback = Int(first.asciiValue ?? 65) - 64
                let meta = table[uk] ?? (ordFallback, "Theme \(uk)")
                return ResolvedUnit(key: uk, label: meta.1, order: meta.0, code: c)
            }
            if c.hasPrefix("T.") {
                let tMeta: (Int, String)
                if family == "chemistry" { tMeta = chemThemes["T"] ?? (7, "Tools · Experimental Skills") }
                else if family == "biology" { tMeta = bioThemes["T"] ?? (5, "Tools · Practical Skills") }
                else { tMeta = physicsThemes["T"] ?? (6, "Tools · Experimental Skills") }
                return ResolvedUnit(key: "T", label: tMeta.1, order: tMeta.0, code: c)
            }
            let digits = String(c.drop(while: { !$0.isNumber }).prefix(while: { $0.isNumber }))
            if let n = Int(digits) {
                if family == "math" {
                    let eff = (n == 6 && tmatch.range(of: "calc|diff|integ|kinematic|limit|maclaurin|series", options: .regularExpression) != nil) ? 5 : n
                    let uk = "T\(eff)"
                    let meta = mathThemes[uk] ?? (eff, "Topic \(eff)")
                    return ResolvedUnit(key: uk, label: meta.1, order: meta.0, code: c)
                }
                if family != "chemistry" && family != "physics" && family != "biology" {
                    let padded = n < 10 ? "0\(n)" : "\(n)"
                    return ResolvedUnit(key: "T\(padded)", label: "Topic \(n)", order: n, code: c)
                }
            }
        }

        // Embedded Math SME codes like "Statistics · 4.6 Normal Distribution"
        if family == "math",
           let r = raw.range(of: "[·:\\-–]\\s*(?:(?:SL|AHL|HL)\\s*)?(\\d+)\\.(\\d+)(?=\\s|$)", options: [.regularExpression, .caseInsensitive]) {
            let sub = String(raw[r])
            let nums = sub.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
            if nums.count >= 2, let n = Int(nums[0]) {
                let eff = (n == 6 && tmatch.range(of: "calc|diff|integ|kinematic|limit|maclaurin|series", options: .regularExpression) != nil) ? 5 : n
                let uk = "T\(eff)"
                let meta = mathThemes[uk] ?? (eff, "Topic \(eff)")
                return ResolvedUnit(key: uk, label: meta.1, order: meta.0, code: "\(nums[0]).\(nums[1])")
            }
        }

        // Exact IB 2025 unnumbered subtopic match for Chemistry & Physics
        if family == "chemistry" && !tmatch.isEmpty {
            var best: (String, String)?
            var bestLen = 0
            for (pat, uk, subCode) in chemSubtopics where tmatch.contains(pat) && pat.count > bestLen {
                best = (uk, subCode)
                bestLen = pat.count
            }
            if let hit = best, let meta = chemThemes[hit.0] {
                return ResolvedUnit(key: hit.0, label: meta.1, order: meta.0, code: hit.1)
            }
            if tmatch.range(of: "ionic|covalent|metallic|vsepr|hybrid|intermolecular|bond|lewis|material|polymer|alloy", options: .regularExpression) != nil {
                return ResolvedUnit(key: "S2", label: chemThemes["S2"]?.1 ?? "Structure 2", order: 2, code: c)
            }
            if tmatch.range(of: "periodic|functional group|organic|isomer|iupac|spectroscop|transition|nmr|mass spec", options: .regularExpression) != nil {
                return ResolvedUnit(key: "S3", label: chemThemes["S3"]?.1 ?? "Structure 3", order: 3, code: c)
            }
            if tmatch.range(of: "enthalpy|hess|born haber|fuel|combustion|entropy|gibbs|energetics|calorimet", options: .regularExpression) != nil {
                return ResolvedUnit(key: "R1", label: chemThemes["R1"]?.1 ?? "Reactivity 1", order: 4, code: c)
            }
            if tmatch.range(of: "rate|kinetic|collision|activation|catalyst|equilibrium|le chatelier|yield|stoichiometr", options: .regularExpression) != nil {
                return ResolvedUnit(key: "R2", label: chemThemes["R2"]?.1 ?? "Reactivity 2", order: 5, code: c)
            }
            if tmatch.range(of: "acid|base|ph|buffer|titration|redox|electrochem|voltaic|electroly|radical|nucleophil|electrophil|mechanism", options: .regularExpression) != nil {
                return ResolvedUnit(key: "R3", label: chemThemes["R3"]?.1 ?? "Reactivity 3", order: 6, code: c)
            }
            if tmatch.range(of: "mole|atom|isotope|electron|orbital|gas|particulate|empirical|solution", options: .regularExpression) != nil {
                return ResolvedUnit(key: "S1", label: chemThemes["S1"]?.1 ?? "Structure 1", order: 1, code: c)
            }
        }

        if family == "physics" && !tmatch.isEmpty {
            var best: (String, String)?
            var bestLen = 0
            for (pat, uk, subCode) in physSubtopics where tmatch.contains(pat) && pat.count > bestLen {
                best = (uk, subCode)
                bestLen = pat.count
            }
            if let hit = best, let meta = physicsThemes[hit.0] {
                return ResolvedUnit(key: hit.0, label: meta.1, order: meta.0, code: hit.1)
            }
        }

        // Single leading number like "1. Microeconomics" or "2. Power and Sovereignty"
        if let r = raw.range(of: "^\\s*(\\d+)\\.\\s+", options: .regularExpression) {
            let numStr = String(raw[r]).filter { $0.isNumber }
            if let n = Int(numStr) {
                let padded = n < 10 ? "0\(n)" : "\(n)"
                return ResolvedUnit(key: "T\(padded)", label: "Topic \(n)", order: n, code: "\(n)")
            }
        }

        // Fallback for Chemistry/Physics/Biology legacy numbered topics
        if !c.isEmpty {
            let digits = String(c.drop(while: { !$0.isNumber }).prefix(while: { $0.isNumber }))
            if let n = Int(digits) {
                let padded = n < 10 ? "0\(n)" : "\(n)"
                return ResolvedUnit(key: "T\(padded)", label: "Topic \(n)", order: 20 + n, code: c)
            }
        }

        return ResolvedUnit(key: "zz", label: "Other topics", order: 999, code: c)
    }

    /// Theme / Structure / Topic group for a topic (preserved helper for compatibility).
    static func group(_ rawTopic: String, subject: String = "") -> (key: String, label: String) {
        let u = resolveUnit(subject: subject, topic: rawTopic)
        return (u.key, u.label)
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

/// What today still needs for the streak, by the website's rule: 3 different questions worth 5 points,
/// where a Paper 1 question is 1 point and a Paper 2 or 3 question is 3.
struct StreakRule {
    let questions: Int
    /// 0…1 of today's goal.
    let value: Double
    let need: String

    init(_ st: J) {
        let minQ = max(1, st["streak_min_distinct"].int(3))
        let minP = max(1, st["streak_min_weighted"].int(5))
        let q = st["today_distinct_questions"].int(st["today_attempts"].int)
        let points = st["today_weighted_points"].int(q)
        questions = q
        if st["today_done"].bool {
            value = 1
            need = "Today counts. Nice work."
            return
        }
        value = max(0, min(1, min(Double(q) / Double(minQ), Double(points) / Double(minP))))
        let needQ = max(0, minQ - q)
        let needP = max(0, minP - points)
        let p2 = max(needQ, (needP + 2) / 3)
        let p1 = max(needQ, needP)
        need = p2 == p1 ? "\(p2) more question\(p2 == 1 ? "" : "s") today" : "\(p2) more Paper 2 question\(p2 == 1 ? "" : "s") or \(p1) Paper 1 MCQs"
    }
}
