import SwiftUI

/// A language course the student takes: ui_prefs.lang_courses, the same list the website keeps.
struct LangCourse: Identifiable, Equatable {
    /// lit, langlit, b or abinitio.
    let course: String
    let language: String
    let level: String

    static let kinds: [(String, String)] = [
        ("lit", "Group 1 · A: Literature"), ("langlit", "Group 1 · A: Language and literature"),
        ("b", "Group 2 · Language B"), ("abinitio", "Group 2 · ab initio"),
    ]

    var isA: Bool { course == "lit" || course == "langlit" }
    /// The website's course id, used in the names of the saved documents.
    var id: String { "\(course)-\(slug)" }
    var slug: String {
        language.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
    }
    var short: String { isA ? "A" : (course == "b" ? "B" : "ab initio") }
    var name: String {
        switch course {
        case "lit": return "\(language) A: Literature"
        case "langlit": return "\(language) A: Language and literature"
        case "b": return "\(language) B"
        default: return "\(language) ab initio"
        }
    }
    var kicker: String {
        "\(isA ? "Group 1 · Language A" : (course == "abinitio" ? "Group 2 · ab initio" : "Group 2 · Language B")) · \(level)"
    }
    var payload: [String: Any] { ["course": course, "language": language, "level": level] }

    static func list(_ user: User?) -> [LangCourse] {
        (user?.uiPrefs["lang_courses"].list ?? []).map { LangCourse(course: $0["course"].string, language: $0["language"].string, level: $0["level"].string("SL")) }
            .filter { !$0.course.isEmpty && !$0.language.isEmpty }
    }
}

/// Course facts and practice material, the website's own (languages.js, exported to languages.json).
enum LangData {
    static let raw: J = {
        guard let url = Bundle.main.url(forResource: "languages", withExtension: "json"),
              let data = try? Data(contentsOf: url), let obj = try? JSONSerialization.jsonObject(with: data) else { return J(nil) }
        return J(obj)
    }()

    static let names: [String] = raw["langs"].list.map { $0["name"].string }

    static func info(_ language: String) -> J { raw["langs"].list.first(where: { $0["name"].string == language }) ?? J(nil) }

    static func code(_ language: String) -> String { info(language)["code"].string("en") }

    static func wash(_ language: String) -> [Color] {
        info(language)["g"].strings.map { Color(hex: UInt32($0.dropFirst(), radix: 16) ?? 0xEEEEEE) }
    }

    struct Pair { let key: String; let name: String }
    static let themes: [Pair] = raw["themes"].list.map { Pair(key: $0.list[0].string, name: $0.list[1].string) }
    static func theme(_ k: String) -> String { k == "terms" ? "Literary terms" : (themes.first(where: { $0.key == k })?.name ?? "") }

    static let types: [J] = raw["types"].list
    static func type(_ k: String) -> J { types.first(where: { $0["key"].string == k }) ?? J(nil) }

    static func texts(_ c: LangCourse) -> [J] { raw["texts"][c.slug].list.filter { $0["kind"].string == (c.course == "lit" ? "literary" : "non-literary") } }
    static func questions(_ c: LangCourse) -> [J] { raw["questions"][c.slug].list }
    static func reading(_ c: LangCourse) -> [J] { raw["reading"][c.slug].list }
    static func prompts(_ c: LangCourse) -> [J] { raw["prompts"][c.slug].list }

    static func weight(_ c: LangCourse, _ part: String) -> Int {
        (c.isA ? raw["weight"]["A"][c.level] : raw["weight"]["B"])[part].int
    }

    static func oralPlan(_ c: LangCourse) -> [(title: String, start: Int, hint: String)] {
        let k = c.isA ? "A" : (c.level == "HL" && c.course == "b" ? "lit" : "stim")
        return raw["oralPlan"][k].list.map { (title: $0.list[0].string, start: $0.list[1].int, hint: $0.list[2].string) }
    }

    static func oralQuestions(_ c: LangCourse) -> [String] {
        let k = c.isA ? "A" : "B"
        let own = raw["oralQuestions"][c.slug][k].strings
        return own.isEmpty ? raw["oralQuestions"]["english"][k].strings : own
    }

    static func oralCriteria(_ c: LangCourse) -> [(key: String, name: String, marks: Int, note: String)] {
        raw["oralCrit"][c.isA ? "A" : "B"].list.map { (key: $0.list[0].string, name: $0.list[1].string, marks: $0.list[2].int, note: $0.list[3].string) }
    }

    struct Word: Identifiable {
        let id: String
        let theme: String
        let word: String
        let meaning: String
        /// Leitner box (0 = never reviewed) and when it is due, in milliseconds.
        var box = 0
        var due = 0.0
        var builtIn = true
    }

    /// The course's own list: literary terms for Language A, phrases by theme for Language B.
    static func builtIns(_ c: LangCourse) -> [Word] {
        if c.isA {
            return raw["terms"][c.slug].list.enumerated().map { i, p in Word(id: "tm-\(c.slug)-\(i)", theme: "terms", word: p.list[0].string, meaning: p.list[1].string) }
        }
        return themes.flatMap { th in
            raw["phrases"][c.slug][th.key].list.enumerated().map { i, p in Word(id: "ph-\(c.slug)-\(th.key)-\(i)", theme: th.key, word: p.list[0].string, meaning: p.list[1].string) }
        }
    }
}

/// A course's saved work: works, word boxes, reading scores and the oral plan. The same versioned document the website
/// edits (`/api/languages/doc/<course>:core`): a clash is merged item by item, the newer edit of each item wins, and
/// what could not be sent waits on this device.
@MainActor
final class LangStore: ObservableObject {
    @Published private(set) var core: [String: Any] = [:]
    @Published private(set) var pieces: [J] = []
    @Published private(set) var status = ""
    @Published private(set) var loaded = false
    /// The saved work could not be read and there is no copy here. Editing now would later replace it, so the page
    /// asks to try again instead.
    @Published private(set) var failed = false

    private var course: LangCourse?
    private var user = 0
    private var version = 0
    private var dirty = false
    private var saving = false
    private var saveTask: Task<Void, Never>?

    private var key: String { "\(course?.id ?? ""):core" }
    private var localKey: String { "pp_lang_\(user)_\(key)" }
    static func now() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }

    static let empty: [String: Any] = [
        "v": 1, "works": [String: Any](), "vocab": [String: Any](), "reads": [String: Any](),
        "oral": ["u": 0, "issue": "", "lit": "", "nonlit": "", "outline": [String](), "runs": [Any]()] as [String: Any],
    ]

    func open(_ c: LangCourse, user id: Int) async {
        if course == c && user == id && loaded && !failed { return }
        await flush()
        course = c
        user = id
        loaded = false
        failed = false
        version = 0
        dirty = false
        pieces = []
        status = ""
        core = LangStore.empty
        let waiting = readLocal()
        if let w = waiting { core = w; dirty = true }
        do {
            let d = try await API.shared.get("/api/languages/doc/\(key)")
            guard course == c else { return }
            version = d["version"].int
            if d["exists"].bool {
                let theirs = d["doc"].dict
                core = waiting == nil ? LangStore.whole(theirs) : LangStore.merge(core, theirs)
            }
        } catch {
            status = "Not connected"
            failed = waiting == nil
        }
        loaded = true
        if failed { return }
        if let l = try? await API.shared.get("/api/languages/docs", query: ["prefix": "\(c.id):w:"]), course == c {
            pieces = l["docs"].list
        }
        if dirty { await save() }
    }

    // MARK: Reading the document

    var oral: J { J(core["oral"]) }
    var works: [J] { J(core["works"]).dict.values.map { J($0) }.filter { !$0["x"].bool }.sorted { $0["c"].int < $1["c"].int } }
    func read(_ id: String) -> J { J(core["reads"])[id] }

    func words(_ c: LangCourse, theme: String? = nil) -> [LangData.Word] {
        let saved = J(core["vocab"]).dict
        var out: [LangData.Word] = []
        var seen = Set<String>()
        for var w in LangData.builtIns(c) {
            seen.insert(w.id)
            let v = J(saved[w.id])
            if v["x"].bool { continue }
            w.box = v["b"].int
            w.due = v["due"].double ?? 0
            out.append(w)
        }
        if !c.isA {
            for (id, any) in saved where !seen.contains(id) {
                let v = J(any)
                if v["x"].bool || v["bi"].bool { continue }
                out.append(LangData.Word(id: id, theme: v["th"].string, word: v["w"].string, meaning: v["m"].string, box: max(1, v["b"].int), due: v["due"].double ?? 0, builtIn: false))
            }
        }
        return theme == nil ? out : out.filter { $0.theme == theme }
    }

    /// Up to 20 that are due again, then up to 10 new ones.
    func review(_ c: LangCourse, theme: String? = nil) -> [LangData.Word] {
        let all = words(c, theme: theme)
        let t = LangStore.now()
        return Array(all.filter { $0.box > 0 && $0.due <= t }.shuffled().prefix(20)) + Array(all.filter { $0.box == 0 }.prefix(10))
    }

    // MARK: Editing

    private func edit(_ map: String, _ id: String, _ change: (inout [String: Any]) -> Void) {
        var all = J(core[map]).dict
        var item = J(all[id]).dict
        change(&item)
        item["u"] = LangStore.now()
        all[id] = item
        core[map] = all
        touch()
    }

    func grade(_ w: LangData.Word, known: Bool) {
        let days: [Double] = [0, 1, 2, 4, 8, 16, 32]
        let box = known ? min(6, max(1, w.box) + 1) : 1
        edit("vocab", w.id) { v in
            if v["id"] == nil {
                v["id"] = w.id
                v["c"] = LangStore.now()
                v["th"] = w.theme
                v["w"] = w.word
                v["m"] = w.meaning
                v["bi"] = w.builtIn ? 1 : 0
            }
            v["b"] = box
            v["due"] = LangStore.now() + days[box] * 86_400_000
        }
    }

    func addWord(theme: String, word: String, meaning: String) {
        let id = String(Int(LangStore.now()), radix: 36) + String(Int.random(in: 1000...99999), radix: 36)
        edit("vocab", id) { v in
            v = ["id": id, "c": LangStore.now(), "th": theme, "w": word, "m": meaning, "b": 1, "due": 0]
        }
    }

    func saveRead(_ id: String, score: Int, of top: Int) {
        edit("reads", id) { r in
            r["id"] = id
            r["score"] = max(score, J(r["score"]).int)
            r["last"] = score
            r["max"] = top
            r["n"] = J(r["n"]).int + 1
            r["at"] = LangStore.now()
        }
    }

    func setOral(_ field: String, _ value: Any) {
        var o = oral.dict
        let now = LangStore.now()
        var t = J(o["t"]).dict
        if o["t"] == nil { o["tb"] = J(o["u"]).double ?? 0 }
        t[field] = now
        o[field] = value
        o["t"] = t
        o["u"] = now
        core["oral"] = o
        touch()
    }

    func setPoint(_ i: Int, _ text: String) {
        var o = oral.dict
        let now = LangStore.now()
        var t = J(o["t"]).dict
        if o["t"] == nil { o["tb"] = J(o["u"]).double ?? 0 }
        var list = (oral["outline"].value as? [Any] ?? []).map { J($0).string }
        while list.count <= i { list.append("") }
        list[i] = text
        while let last = list.last, last.trimmingCharacters(in: .whitespaces).isEmpty { list.removeLast() }
        t["o\(i)"] = now
        o["outline"] = Array(list.prefix(10))
        o["t"] = t
        o["u"] = now
        core["oral"] = o
        touch()
    }

    func point(_ i: Int) -> String {
        let list = oral["outline"].list
        return i < list.count ? list[i].string : ""
    }

    // MARK: Saving

    private func touch() {
        dirty = true
        status = "Saving…"
        writeLocal(core)
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            if Task.isCancelled { return }
            await self?.save()
        }
    }

    func flush() async {
        saveTask?.cancel()
        if dirty { await save() }
    }

    private func save() async {
        if saving || course == nil { return }
        saving = true
        defer { saving = false }
        let path = "/api/languages/doc/\(key)"
        let slot = localKey
        let mine = key
        for _ in 0..<4 {
            let sent = core
            dirty = false
            do {
                let r = try await API.shared.put(path, ["doc": sent, "expected_version": version])
                guard mine == key else { return }
                version = r["version"].int(version + 1)
                if dirty { continue } // edited while it was on its way
                UserDefaults.standard.removeObject(forKey: slot)
                status = "Saved"
                return
            } catch let e as APIError where e.status == 409 {
                guard mine == key else { return }
                dirty = true
                guard let d = try? await API.shared.get(path) else { break }
                version = d["version"].int
                core = LangStore.merge(core, d["doc"].dict)
                writeLocal(core)
            } catch {
                break
            }
        }
        dirty = true
        status = "Not saved yet: will retry"
    }

    private func readLocal() -> [String: Any]? {
        guard let data = UserDefaults.standard.data(forKey: localKey) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private func writeLocal(_ doc: [String: Any]) {
        if API.shared.demo { return }
        if JSONSerialization.isValidJSONObject(doc), let data = try? JSONSerialization.data(withJSONObject: doc) {
            UserDefaults.standard.set(data, forKey: localKey)
        }
    }

    // MARK: Merging, the website's mergeCore

    private static func whole(_ d: [String: Any]) -> [String: Any] {
        var out = empty
        for (k, v) in d { out[k] = v }
        return out
    }

    private static func mergeItems(_ a: J, _ b: J) -> [String: Any] {
        var out = a.dict
        for (id, item) in b.dict {
            if out[id] == nil || (J(item)["u"].double ?? 0) > (J(out[id])["u"].double ?? 0) { out[id] = item }
        }
        return out
    }

    private static func mergeOral(_ a: [String: Any], _ b: [String: Any]) -> [String: Any] {
        func when(_ o: [String: Any], _ name: String) -> Double {
            if o["t"] == nil { return J(o["u"]).double ?? 0 }
            let t = J(o["t"]).dict
            if let v = t[name] { return J(v).double ?? 0 }
            return J(o["tb"]).double ?? 0
        }
        func newer(_ name: String) -> [String: Any] {
            when(b, name) > when(a, name) ? b : a
        }
        var out = a
        for (k, v) in b { out[k] = v }
        var t: [String: Any] = [:]
        let skip: Set<String> = ["u", "t", "tb", "outline", "runs"]
        for k in Set(a.keys).union(b.keys) where !skip.contains(k) {
            let o = newer(k)
            t[k] = when(o, k)
            if let v = o[k] { out[k] = v } else { out.removeValue(forKey: k) }
        }
        var points: [String] = []
        for i in 0..<10 {
            let key = "o\(i)"
            let o = newer(key)
            let list = J(o["outline"]).list
            points.append(i < list.count ? list[i].string : "")
            t[key] = when(o, key)
        }
        while let last = points.last, last.trimmingCharacters(in: .whitespaces).isEmpty { points.removeLast() }
        out["outline"] = points
        out["t"] = t
        out["tb"] = 0
        out["u"] = max(J(a["u"]).double ?? 0, J(b["u"]).double ?? 0)
        return out
    }

    static func merge(_ mine: [String: Any], _ theirs: [String: Any]) -> [String: Any] {
        let a = J(mine), b = J(theirs)
        var out = whole(theirs)
        var works = mergeItems(a["works"], b["works"])
        for (id, w) in works {
            var item = J(w).dict
            item["quotes"] = mergeItems(a["works"][id]["quotes"], b["works"][id]["quotes"])
            works[id] = item
        }
        out["works"] = works
        out["vocab"] = mergeItems(a["vocab"], b["vocab"])
        out["reads"] = mergeItems(a["reads"], b["reads"])
        var oral = mergeOral(a["oral"].dict, b["oral"].dict)
        var runs: [Double: Any] = [:]
        for r in a["oral"]["runs"].list + b["oral"]["runs"].list { runs[r["at"].double ?? 0] = r.value }
        oral["runs"] = Array(runs.keys.sorted().suffix(30)).compactMap { runs[$0] }
        out["oral"] = oral
        return out
    }
}

/// A language's drawing on its own wash: a scene, a greeting, letters of the script, and a book (Language A) or a reply (B).
struct LanguageBanner: View {
    @Environment(\.pp) private var c
    let language: String
    /// "a", "b" or "n" (no course yet).
    let group: String
    var height: CGFloat = 110

    var body: some View {
        let g = LangData.wash(language).map { c.dark ? $0.blended(over: c.paper, opacity: 0.36) : $0 }
        LinearGradient(colors: g.isEmpty ? [c.surface2] : g, startPoint: .leading, endPoint: .trailing)
            .frame(height: height)
            .overlay {
                WebPicture("lang_\(LangData.code(language))_\(group)_\(c.dark ? "d" : "l")").padding(.vertical, 4)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [c.paper.opacity(0), c.paper], startPoint: .top, endPoint: .bottom).frame(height: height * 0.24)
            }
            .clipped()
            .accessibilityHidden(true)
    }
}
