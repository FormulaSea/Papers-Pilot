import Foundation
import CryptoKit

/// What is kept on this phone for one student: the last answer to each read,
/// downloaded PDFs, and changes waiting to be sent. Everything lives in a folder
/// named after the account and is deleted on sign-out.
final class Offline {
    static let shared = Offline()

    private let fm = FileManager.default
    // Recursive: the queue helpers read files, and finding the folder asks for the user again.
    private let lock = NSRecursiveLock()
    private var currentUser = 0
    private var outbox: [[String: Any]]?

    var userID: Int {
        get {
            lock.lock()
            defer { lock.unlock() }
            return currentUser
        }
        set {
            lock.lock()
            if currentUser != newValue {
                currentUser = newValue
                outbox = nil
            }
            lock.unlock()
        }
    }

    static func key(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(40).description
    }

    // MARK: Folders

    private func userRoot() -> URL? {
        let id = userID
        if id <= 0 { return nil }
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("PaperPilot", isDirectory: true).appendingPathComponent("u\(id)", isDirectory: true)
    }

    private func folder(_ name: String) -> URL? {
        guard let root = userRoot() else { return nil }
        let url = root.appendingPathComponent(name, isDirectory: true)
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var copy = root
            try? copy.setResourceValues(values)
        }
        return url
    }

    // MARK: Files

    func read(_ folderName: String, _ name: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let url = folder(folderName)?.appendingPathComponent(name) else { return nil }
        return try? Data(contentsOf: url)
    }

    func write(_ folderName: String, _ name: String, _ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard let url = folder(folderName)?.appendingPathComponent(name) else { return }
        try? data.write(to: url, options: .atomic)
    }

    func has(_ folderName: String, _ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let url = folder(folderName)?.appendingPathComponent(name) else { return false }
        return fm.fileExists(atPath: url.path)
    }

    func remove(_ folderName: String, _ name: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let url = folder(folderName)?.appendingPathComponent(name) else { return }
        try? fm.removeItem(at: url)
    }

    // MARK: Reads

    func storeResponse(_ key: String, _ data: Data) {
        write("api", Offline.key(key) + ".json", data)
    }

    func cachedResponse(_ key: String) -> Any? {
        guard let data = read("api", Offline.key(key) + ".json") else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    // MARK: Notes

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func notePDF(_ id: Int) -> Data? { read("notes", "\(id).pdf") }
    func notePDFSHA256(_ id: Int) -> String? {
        guard let data = read("notes_meta", "\(id).sha256"),
              let text = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }
    func storeNotePDF(_ id: Int, _ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        write("notes", "\(id).pdf", data)
        write("notes_meta", "\(id).sha256", Data(Offline.sha256Hex(data).utf8))
    }
    func storeNotePDFSHA256(_ id: Int, _ hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmed.isEmpty {
            write("notes_meta", "\(id).sha256", Data(trimmed.utf8))
        }
    }
    func hasNotePDF(_ id: Int, expectedSHA256: String = "") -> Bool {
        guard has("notes", "\(id).pdf") else { return false }
        let exp = expectedSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if exp.isEmpty { return true }
        return notePDFSHA256(id) == exp
    }

    // MARK: Changes waiting to be sent

    /// Whether a write may wait for a connection, and whether a newer one replaces an older one.
    static func queueRule(_ method: String, _ path: String) -> (ok: Bool, replace: Bool) {
        if method == "POST" && path.hasPrefix("/api/bank/question/") && path.hasSuffix("/attempt") { return (true, false) }
        if method == "POST" && path.hasPrefix("/api/bank/question/") && path.hasSuffix("/user-state") { return (true, true) }
        if method == "POST" && path.hasPrefix("/api/concept-cards/") && path.hasSuffix("/review") { return (true, false) }
        if method == "POST" && path.hasPrefix("/api/exam-cards/") && path.hasSuffix("/review") { return (true, false) }
        if method == "POST" && path.hasPrefix("/api/notes/") && path.hasSuffix("/read") { return (true, true) }
        if method == "PUT" && path.hasPrefix("/api/notes/") && path.contains("/canvas/") { return (true, true) }
        if method == "PUT" && path.hasPrefix("/api/bank/question/") && path.hasSuffix("/scratchpad") { return (true, true) }
        if method == "POST" && path == "/api/sessions" { return (true, false) }
        if method == "PUT" && path == "/api/packs/draft" { return (true, true) }
        if method == "PATCH" && path == "/api/auth/profile" { return (true, false) }
        return (false, false)
    }

    private func loadOutbox() -> [[String: Any]] {
        if let have = outbox { return have }
        var list: [[String: Any]] = []
        if let data = read("state", "outbox.json"),
           let obj = try? JSONSerialization.jsonObject(with: data),
           let saved = obj as? [[String: Any]] {
            list = saved
        }
        outbox = list
        return list
    }

    private func saveOutbox(_ list: [[String: Any]]) {
        outbox = list
        if let data = try? JSONSerialization.data(withJSONObject: list) {
            write("state", "outbox.json", data)
        }
    }

    /// `idem` is the request's Idempotency-Key: made once per student action and sent again on every replay,
    /// so the server writes the action once even if an earlier try reached it before the connection dropped.
    func enqueue(method: String, path: String, body: [String: Any]?, replace: Bool, forUser: Int? = nil, idem: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return }
        if let expected = forUser, expected != userID { return }
        var list = loadOutbox()
        // Fold `update_latest: true` re-marks / error tags directly into an already-queued fresh /attempt
        // for the same question (and same pass_id if present), preserving original duration_sec & update_latest.
        if !replace,
           method == "POST",
           path.hasPrefix("/api/bank/question/"),
           path.hasSuffix("/attempt"),
           let patch = body,
           (patch["update_latest"] as? Bool) == true {
            let patchPass = (patch["pass_id"] as? String) ?? ""
            if let idx = list.lastIndex(where: { item in
                // An entry with a key may already have reached the server; its replay returns the first answer,
                // so a re-mark folded into it would be lost. Such a re-mark is queued on its own instead.
                guard item["idem"] == nil,
                      (item["method"] as? String) == method,
                      (item["path"] as? String) == path,
                      let ib = item["body"] as? [String: Any] else { return false }
                let itemPass = (ib["pass_id"] as? String) ?? ""
                return patchPass.isEmpty || itemPass.isEmpty || patchPass == itemPass
            }) {
                var merged = (list[idx]["body"] as? [String: Any]) ?? [:]
                let keepDuration = merged["duration_sec"]
                let keepUpdateLatest = merged["update_latest"]
                for (k, v) in patch {
                    if k == "update_latest" { continue }
                    if k == "duration_sec", let kd = keepDuration as? NSNumber, kd.intValue > 0 { continue }
                    merged[k] = v
                }
                if let kul = keepUpdateLatest { merged["update_latest"] = kul }
                list[idx]["body"] = merged
                saveOutbox(list)
                return
            }
        }
        if replace {
            list.removeAll(where: { ($0["method"] as? String) == method && ($0["path"] as? String) == path })
        }
        // "at": when the student made the change (seconds since 1970), so a late replay can say how old it is.
        var entry: [String: Any] = ["id": UUID().uuidString, "method": method, "path": path, "at": Date().timeIntervalSince1970]
        if let body = body { entry["body"] = body }
        if let idem = idem, !idem.isEmpty { entry["idem"] = idem }
        list.append(entry)
        // No size limit: a queued change leaves only when the server accepts it (or it moves to the kept
        // dead-letter list). Entries are small and notes/canvas entries replace each other. (A limit of 400 used to
        // drop the oldest answers silently.)
        saveOutbox(list)
    }

    var pending: [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return [] }
        return loadOutbox()
    }

    func removePending(id: String, forUser: Int? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return }
        if let expected = forUser, expected != userID { return }
        var list = loadOutbox()
        list.removeAll(where: { ($0["id"] as? String) == id })
        saveOutbox(list)
    }

    /// A newer version of this change is already saved (409 superseded): moves it out of the queue into a kept
    /// "superseded" list (not retried, not shown as a failed change). Written first, so a crash duplicates, never loses.
    func setAsideSuperseded(id: String, forUser: Int? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return }
        if let expected = forUser, expected != userID { return }
        var list = loadOutbox()
        guard let index = list.firstIndex(where: { ($0["id"] as? String) == id }) else { return }
        var kept: [[String: Any]] = []
        if let data = read("state", "superseded.json"),
           let obj = try? JSONSerialization.jsonObject(with: data),
           let saved = obj as? [[String: Any]] {
            kept = saved
        }
        kept.append(list[index])
        if let data = try? JSONSerialization.data(withJSONObject: kept) {
            write("state", "superseded.json", data)
        } else {
            return // could not keep it: leave it queued rather than lose it
        }
        list.remove(at: index)
        saveOutbox(list)
    }

    // MARK: Failed changes

    /// Failed sends before a change moves to the dead-letter list.
    static let maxAttempts = 10
    /// Seconds a change must have been failing before temporary failures can dead-letter it (24 h).
    static let deadAfter: TimeInterval = 24 * 60 * 60

    /// Seconds to wait before an entry that failed `attempts` times is tried again (5 s, doubling, capped at 15 min).
    private static func backoff(_ attempts: Int) -> TimeInterval {
        min(900, 5 * pow(2, Double(max(0, attempts - 1))))
    }

    /// Whether an entry may be sent now (it has not failed recently).
    static func isDue(_ entry: [String: Any], now: Date = Date()) -> Bool {
        guard let at = (entry["retry_at"] as? NSNumber)?.doubleValue else { return true }
        return at <= now.timeIntervalSince1970
    }

    /// Whether any queued change is ready to send (respecting per-target ordering).
    /// Used so a backed-off entry ahead of another entry for the same target cannot spin-trigger flushes.
    var hasDue: Bool {
        let now = Date()
        var blockedTargets = Set<String>()
        for entry in pending {
            let target = "\(entry["method"] as? String ?? "") \(entry["path"] as? String ?? "")"
            if blockedTargets.contains(target) { continue }
            if Offline.isDue(entry, now: now) { return true }
            blockedTargets.insert(target)
        }
        return false
    }

    private func loadDead() -> [[String: Any]] {
        if let data = read("state", "deadletter.json"),
           let obj = try? JSONSerialization.jsonObject(with: data),
           let saved = obj as? [[String: Any]] {
            return saved
        }
        return []
    }

    private func saveDead(_ list: [[String: Any]]) {
        if let data = try? JSONSerialization.data(withJSONObject: list) {
            write("state", "deadletter.json", data)
        }
    }

    /// Changes the server kept refusing. They stay on the phone until retried.
    var deadLetters: [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return [] }
        return loadDead()
    }

    /// Counts a failed send on one entry and returns true if it moved to the dead-letter list.
    /// `permanent` (the server refused it for good) dead-letters at once. A temporary failure only does so after
    /// `maxAttempts` tries AND once the first failure is at least a day old, so a long outage never dead-letters everything.
    @discardableResult
    func recordFailure(id: String, permanent: Bool = false, forUser: Int? = nil) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return false }
        if let expected = forUser, expected != userID { return false }
        var list = loadOutbox()
        guard let index = list.firstIndex(where: { ($0["id"] as? String) == id }) else { return false }
        var entry = list[index]
        let now = Date().timeIntervalSince1970
        let attempts = ((entry["attempts"] as? NSNumber)?.intValue ?? 0) + 1
        let first = (entry["first_failed_at"] as? NSNumber)?.doubleValue ?? now
        entry["attempts"] = attempts
        entry["first_failed_at"] = first
        if permanent || (attempts >= Offline.maxAttempts && now - first >= Offline.deadAfter) {
            list.remove(at: index)
            saveOutbox(list)
            var dead = loadDead()
            dead.append(entry)
            saveDead(dead)
            return true
        }
        entry["retry_at"] = now + Offline.backoff(attempts)
        list[index] = entry
        saveOutbox(list)
        return false
    }

    /// Puts every dead-letter change back in the queue with a fresh attempt count.
    func retryDeadLetters() {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return }
        let dead = loadDead()
        if dead.isEmpty { return }
        var list = loadOutbox()
        for var entry in dead {
            entry["attempts"] = nil
            entry["retry_at"] = nil
            entry["first_failed_at"] = nil
            list.append(entry)
        }
        saveOutbox(list)
        saveDead([])
    }

    /// Returns the newest queued offline write matching method + path (e.g. unsynced ink canvas).
    func pendingEntry(method: String, path: String) -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return nil }
        return loadOutbox().last(where: { ($0["method"] as? String) == method && ($0["path"] as? String) == path })
    }

    /// Returns all queued offline writes whose path starts with `prefix` (e.g. `/api/notes/5/canvas/`).
    func pendingEntries(method: String, pathPrefix: String) -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        if userID <= 0 { return [] }
        return loadOutbox().filter {
            ($0["method"] as? String) == method && (($0["path"] as? String) ?? "").hasPrefix(pathPrefix)
        }
    }

    // MARK: Housekeeping

    private func size(of url: URL) -> (bytes: Int, files: Int) {
        guard let walker = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return (0, 0) }
        var bytes = 0
        var files = 0
        for case let file as URL in walker {
            if let n = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                bytes += n
                files += 1
            }
        }
        return (bytes, files)
    }

    /// Bytes used by removable downloads (API cache, notes, booklets, offline vault), and saved note count.
    func usage() -> (bytes: Int, notes: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let root = userRoot() else { return (0, 0) }
        var bytes = 0
        for name in ["api", "notes", "booklets", "vault"] {
            bytes += size(of: root.appendingPathComponent(name, isDirectory: true)).bytes
        }
        let notes = size(of: root.appendingPathComponent("notes", isDirectory: true))
        return (bytes, notes.files)
    }

    /// Frees space while keeping the sync queue and cached `/api/auth/me` so offline sign-in keeps working.
    func removeDownloads() {
        lock.lock()
        defer { lock.unlock() }
        guard let root = userRoot() else { return }
        let meKey = Offline.key("/api/auth/me?") + ".json"
        let savedMe = read("api", meKey)
        for name in ["api", "notes", "notes_meta", "booklets", "vault"] {
            try? fm.removeItem(at: root.appendingPathComponent(name, isDirectory: true))
        }
        if let me = savedMe {
            write("api", meKey, me)
        }
    }

    /// Deletes everything saved for the signed-in student.
    func purgeUser() {
        lock.lock()
        defer { lock.unlock() }
        guard let root = userRoot() else { return }
        outbox = nil
        try? fm.removeItem(at: root)
    }

    #if DEBUG
    /// Exercises saving, the queue and clean-up on a throwaway account (build check).
    static func selfTest() -> [String] {
        let store = Offline()
        store.userID = 999_999
        store.purgeUser()
        var lines: [String] = []
        store.storeResponse("/api/home?", Data("{\"a\":1}".utf8))
        lines.append("cache \(J(store.cachedResponse("/api/home?"))["a"].int == 1)")
        store.enqueue(method: "POST", path: "/api/bank/question/1/attempt", body: ["status": "correct"], replace: false)
        store.enqueue(method: "POST", path: "/api/bank/question/1/attempt", body: ["status": "wrong"], replace: false)
        store.enqueue(method: "POST", path: "/api/notes/3/read", body: ["page": 2], replace: true)
        store.enqueue(method: "POST", path: "/api/notes/3/read", body: ["page": 5], replace: true)
        let waiting = store.pending
        lines.append("queue \(waiting.count == 3) lastPage \(J(waiting.last)["body"]["page"].int == 5)")
        if let first = waiting.first?["id"] as? String { store.removePending(id: first) }
        let reread = Offline()
        reread.userID = 999_999
        lines.append("persisted \(reread.pending.count == 2)")
        let pdfBytes = Data(repeating: 1, count: 2048)
        let pdfSha = Offline.sha256Hex(pdfBytes)
        store.storeNotePDF(7, pdfBytes)
        let used = store.usage()
        lines.append("usage \(used.notes == 1 && used.bytes >= 2048)")
        lines.append("pdfSha \(store.hasNotePDF(7, expectedSHA256: pdfSha) && !store.hasNotePDF(7, expectedSHA256: String(repeating: "0", count: 64)))")
        store.enqueue(method: "POST", path: "/api/bank/question/55/attempt", body: ["status": "wrong", "duration_sec": 42, "pass_id": "p1", "update_latest": false], replace: false)
        store.enqueue(method: "POST", path: "/api/bank/question/55/attempt", body: ["status": "wrong", "error_tag": "concept", "duration_sec": 0, "pass_id": "p1", "update_latest": true], replace: false)
        let folded = store.pending.filter { ($0["path"] as? String) == "/api/bank/question/55/attempt" }
        let fb = folded.first?["body"] as? [String: Any]
        lines.append("foldAttempt \(folded.count == 1 && (fb?["error_tag"] as? String) == "concept" && (fb?["duration_sec"] as? NSNumber)?.intValue == 42 && (fb?["update_latest"] as? Bool) == false)")
        if let fid = folded.first?["id"] as? String {
            store.removePending(id: fid, forUser: 123_456) // wrong user must not mutate
            let stillThere = store.pending.contains(where: { ($0["id"] as? String) == fid })
            store.removePending(id: fid, forUser: 999_999)
            lines.append("userGuard \(stillThere && !store.pending.contains(where: { ($0["id"] as? String) == fid }))")
        } else {
            lines.append("userGuard false")
        }
        store.removeDownloads()
        lines.append("removeKeepsQueue \(store.pending.count == 2 && !store.hasNotePDF(7) && store.cachedResponse("/api/home?") == nil)")
        // Keyed answers: two identical answers stay two actions with their own keys, and a re-mark is never folded
        // into an entry that may already have reached the server.
        store.enqueue(method: "POST", path: "/api/bank/question/77/attempt", body: ["status": "wrong", "pass_id": "p2", "update_latest": false], replace: false, idem: "k-one")
        store.enqueue(method: "POST", path: "/api/bank/question/77/attempt", body: ["status": "wrong", "pass_id": "p2", "update_latest": false], replace: false, idem: "k-two")
        store.enqueue(method: "POST", path: "/api/bank/question/77/attempt", body: ["status": "wrong", "error_tag": "concept", "pass_id": "p2", "update_latest": true], replace: false, idem: "k-three")
        let keyed = store.pending.filter { ($0["path"] as? String) == "/api/bank/question/77/attempt" }
        lines.append("idemKept \(keyed.count == 3 && keyed.compactMap { $0["idem"] as? String } == ["k-one", "k-two", "k-three"])")
        store.purgeUser()
        lines.append("purged \(store.pending.isEmpty && store.usage().bytes == 0)")
        let rules = [
            queueRule("POST", "/api/bank/question/9/attempt").ok,
            queueRule("PUT", "/api/notes/4/canvas/2").replace,
            !queueRule("POST", "/api/auth/login").ok,
            !queueRule("DELETE", "/api/bank/question/9/attempt").ok,
            !queueRule("POST", "/api/packs/save").ok,
            API.wantsIdempotency("POST", "/api/bank/question/9/attempt"),
            API.wantsIdempotency("POST", "/api/sessions"),
            API.wantsIdempotency("POST", "/api/concept-cards/4/review"),
            !API.wantsIdempotency("POST", "/api/notes/3/read"),
            !API.wantsIdempotency("PUT", "/api/notes/4/canvas/2"),
        ]
        lines.append("rules \(!rules.contains(false))")
        return lines
    }
    #endif

    // MARK: Pictures (not personal, shared between accounts)

    private func imageURL(_ key: String) -> URL? {
        guard let base = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("pp-img", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent(Offline.key(key))
    }

    private static func imageKeyCandidates(_ url: String) -> [String] {
        var out = [url]
        guard var comps = URLComponents(string: url),
              let host = comps.host?.lowercased() else { return out }
        let known = ["studylantern.net", "www.studylantern.net", "www.paperpilot.page", "paperpilot.page", "ibpaperpilot.onrender.com"]
        guard known.contains(host) else { return out }
        for alt in known where alt != host {
            comps.host = alt
            if let s = comps.string, !out.contains(s) { out.append(s) }
        }
        return out
    }

    func image(_ url: String) -> Data? {
        for candidate in Self.imageKeyCandidates(url) {
            if let file = imageURL(candidate), let data = try? Data(contentsOf: file) {
                return data
            }
        }
        return nil
    }

    func storeImage(_ url: String, _ data: Data) {
        guard let file = imageURL(url) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
