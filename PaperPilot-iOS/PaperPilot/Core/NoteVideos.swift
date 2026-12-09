import Foundation

struct NoteVideo: Identifiable {
    let id: String
    let title: String
    let secs: Int
    let hl: Bool

    var durationLabel: String {
        let m = secs / 60
        let s = secs % 60
        return String(format: "%d:%02d", m, s)
    }
}

/// Fetches and caches `/static/note_videos.json` (Sirius Revision catalogue) and
/// matches lessons to a `Note` using the exact same rules as Web & Android.
@MainActor
enum NoteVideoCatalog {
    private static var cached: J?
    private static let seenKey = "pp_note_vid_seen_v1"

    static func family(for subject: String) -> String? {
        let s = subject.lowercased()
        if s.contains("physics") { return "physics" }
        if s.contains("chem") { return "chemistry" }
        if s.contains("biolog") { return "biology" }
        if s.contains("math") && (s.contains("analysis") || s.range(of: "\\baa\\b", options: .regularExpression) != nil) {
            return "math"
        }
        return nil
    }

    static func load(_ api: API) async -> J? {
        if let c = cached { return c }
        if api.demo { return nil }
        guard let j = try? await api.get("/static/note_videos.json"), !j.dict.isEmpty else { return nil }
        cached = j
        return j
    }

    private static func normCode(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: "^(Structure|Reactivity)\\s+(\\d\\.\\d+)", options: [.regularExpression, .caseInsensitive]) {
            let head = String(t[r])
            let digits = head.split(separator: " ").last.map(String.init) ?? ""
            t = String(head.prefix(1)).uppercased() + digits
        }
        let pat = "^([A-E]\\d?\\.\\d+|[SR]\\d\\.\\d+|T\\.\\d+)(?=\\s|$|[:\\-–·])"
        if let r = t.range(of: pat, options: [.regularExpression, .caseInsensitive]) {
            return String(t[r]).uppercased()
        }
        return ""
    }

    static func match(note: Note, catalog: J?) -> [NoteVideo] {
        guard let fam = family(for: note.subject), let data = catalog else { return [] }
        var rows: [[J]] = []
        if fam == "math" {
            let base = (note.title.isEmpty ? note.topic : note.title).lowercased()
            let t = base
                .replacingOccurrences(of: "^\\s*(?:(?:sl|ahl|hl)\\s*)?\\d+(?:\\.\\d+)?\\.?\\s*", with: "", options: .regularExpression)
                .replacingOccurrences(of: "&", with: "and")
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var seen = Set<String>()
            for bucket in data["math"].list {
                let pat = bucket["m"].string
                if pat.isEmpty { continue }
                guard t.range(of: pat, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
                for item in bucket["v"].list {
                    let cols = item.list
                    if cols.count >= 4 {
                        let vid = cols[0].string
                        if !vid.isEmpty && seen.insert(vid).inserted {
                            rows.append(cols)
                        }
                    }
                }
            }
        } else {
            let code = (note.code.isEmpty ? normCode(note.title) : note.code).uppercased()
            if code.isEmpty { return [] }
            for item in data[fam][code].list {
                let cols = item.list
                if cols.count >= 4 { rows.append(cols) }
            }
        }

        let isSL = note.level.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "SL"
        var out: [NoteVideo] = []
        for cols in rows {
            let hl = cols[3].int != 0 || cols[3].bool
            if isSL && hl { continue }
            let vid = cols[0].string
            if vid.isEmpty { continue }
            out.append(NoteVideo(id: vid, title: cols[1].string, secs: cols[2].int, hl: hl))
        }
        return out
    }

    nonisolated static func seenIDs() -> Set<String> {
        let arr = UserDefaults.standard.stringArray(forKey: seenKey) ?? []
        return Set(arr)
    }

    nonisolated static func markSeen(_ id: String) {
        var arr = UserDefaults.standard.stringArray(forKey: seenKey) ?? []
        if !arr.contains(id) {
            arr.append(id)
            if arr.count > 800 { arr = Array(arr.suffix(800)) }
            UserDefaults.standard.set(arr, forKey: seenKey)
        }
    }
}
