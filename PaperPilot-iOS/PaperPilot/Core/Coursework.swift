import SwiftUI

// IA & EE: examiner-annotated coursework samples, the same file the website reads
// (/static/coursework_samples.json). A copy ships with the app, so the tab works offline
// and on a cold server; the live file replaces it whenever the app can reach the website.

struct CWCriterion: Identifiable {
    let k: String
    let name: String
    let max: Int
    let colour: Int
    let hint: String
    var id: String { k }
}

struct CWScheme {
    let label: String
    let max: Int
    let criteria: [CWCriterion]
}

struct CWNote: Identifiable {
    let n: Int
    let crit: String
    let lost: Bool
    let title: String
    let text: String
    var id: Int { n }
}

struct CWSample: Identifiable {
    let id: String
    let kind: String
    let subject: String
    let scheme: String
    let session: String
    let grade: String
    let words: Int
    let isLearnFrom: Bool
    let title: String
    let lede: String
    let scores: [String: Int]
    let summary: String
    /// Sections: a heading, then paragraphs that may hold `[[n|highlighted text]]`.
    let body: [(heading: String, paragraphs: [String])]
    let notes: [CWNote]

    init(_ j: J) {
        id = j["id"].string
        kind = j["kind"].string == "EE" ? "EE" : "IA"
        subject = j["subject"].string
        scheme = j["scheme"].string
        session = j["session"].string
        grade = j["grade"].string
        words = j["words"].int
        isLearnFrom = j["tag"].string == "learn"
        title = j["title"].string
        lede = j["lede"].string
        var sc: [String: Int] = [:]
        for (k, v) in j["scores"].dict { sc[k] = J(v).int }
        scores = sc
        summary = j["summary"].string
        body = j["body"].list.compactMap { (section: J) -> (heading: String, paragraphs: [String])? in
            let parts = section.strings
            guard let head = parts.first else { return nil }
            return (head, Array(parts.dropFirst()))
        }
        notes = j["notes"].list.map { n in
            CWNote(n: n["n"].int, crit: n["crit"].string, lost: n["impact"].string == "-", title: n["title"].string, text: n["text"].string)
        }
    }

    var total: Int { scores.values.reduce(0, +) }
    var kindLabel: String { kind == "EE" ? "Extended essay" : "Internal assessment" }

    /// Grade bands used by the grade filter, as on the website.
    var gradeBand: String {
        if kind == "EE" { return grade == "D" || grade == "E" ? "DE" : grade }
        return (Int(grade) ?? 0) <= 4 ? "low" : grade
    }
}

struct CWData {
    let placeholder: Bool
    let notice: String
    let schemes: [String: CWScheme]
    let samples: [CWSample]

    init?(_ j: J) {
        let list = j["samples"].list.map { CWSample($0) }.filter { !$0.id.isEmpty }
        if list.isEmpty { return nil }
        samples = list
        placeholder = j["placeholder"].bool
        notice = j["notice"].string
        var out: [String: CWScheme] = [:]
        for (key, value) in j["schemes"].dict {
            let s = J(value)
            out[key] = CWScheme(
                label: s["label"].string,
                max: s["max"].int,
                criteria: s["criteria"].list.map { CWCriterion(k: $0["k"].string, name: $0["name"].string, max: $0["max"].int, colour: $0["c"].int(1), hint: $0["hint"].string) }
            )
        }
        schemes = out
    }

    func scheme(_ s: CWSample) -> CWScheme {
        schemes[s.scheme] ?? CWScheme(label: "", max: 0, criteria: [])
    }

    func criterion(_ s: CWSample, _ k: String) -> CWCriterion {
        scheme(s).criteria.first(where: { $0.k == k }) ?? CWCriterion(k: k, name: k, max: 0, colour: 1, hint: "")
    }

    static func gradeOptions(_ kind: String) -> [(String, String)] {
        kind == "EE"
            ? [("", "All grades"), ("A", "A"), ("B", "B"), ("C", "C"), ("DE", "D – E")]
            : [("", "All grades"), ("7", "7"), ("6", "6"), ("5", "5"), ("low", "4 or below")]
    }
}

@MainActor
final class CourseworkStore: ObservableObject {
    static let shared = CourseworkStore()

    @Published var data: CWData?
    @Published var refreshing = false
    private var fetchedAt = Date.distantPast

    private var cacheURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("pp-coursework.json")
    }

    private static func decode(_ data: Data) -> CWData? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return CWData(J(obj))
    }

    /// Shows what is on the phone straight away, then fetches the website's copy.
    func load() async {
        if data == nil {
            if let url = cacheURL, let saved = try? Data(contentsOf: url), let d = CourseworkStore.decode(saved) {
                data = d
            } else if let url = Bundle.main.url(forResource: "coursework_samples", withExtension: "json"),
                      let bundled = try? Data(contentsOf: url) {
                data = CourseworkStore.decode(bundled)
            }
        }
        if API.shared.demo || refreshing || Date().timeIntervalSince(fetchedAt) < 600 { return }
        refreshing = true
        defer { refreshing = false }
        guard let url = URL(string: API.server + "/static/coursework_samples.json") else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 30)
        request.httpShouldHandleCookies = false
        guard let result = try? await URLSession.shared.data(for: request),
              let http = result.1 as? HTTPURLResponse, http.statusCode == 200,
              let fresh = CourseworkStore.decode(result.0) else { return }
        let body = result.0
        fetchedAt = Date()
        data = fresh
        if let file = cacheURL { try? body.write(to: file, options: .atomic) }
    }

    // MARK: Checklist ticks, kept on this phone per account

    private var checkKey: String { "pp_cw_check_v1_\(Offline.shared.userID)" }

    func checks() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: checkKey) ?? [])
    }

    func setCheck(_ key: String, _ on: Bool) {
        var all = checks()
        if on { all.insert(key) } else { all.remove(key) }
        UserDefaults.standard.set(Array(all), forKey: checkKey)
        objectWillChange.send()
    }
}

/// The five criterion colours and the examiner's pen, per theme.
enum CWLook {
    static func criterion(_ index: Int, dark: Bool) -> Color {
        let light: [UInt32] = [0x2F55C9, 0x0E8A69, 0x8A5A06, 0x7140D6, 0xB83A1F]
        let night: [UInt32] = [0x93ABF6, 0x5ECFAC, 0xE6B65C, 0xBBA2F6, 0xF08A72]
        let list = dark ? night : light
        return Color(hex: list[max(0, min(list.count - 1, index - 1))])
    }

    static func pen(dark: Bool) -> Color { Color(hex: dark ? 0xF59079 : 0xC23A1E) }

    static func paper(_ c: Palette, theme: PPTheme) -> Color {
        if c.dark { return Color.white.blended(over: c.paper, opacity: 0.04) }
        return Color(hex: theme == .ivory ? 0xFFFDF7 : 0xFFFEFB)
    }
}
