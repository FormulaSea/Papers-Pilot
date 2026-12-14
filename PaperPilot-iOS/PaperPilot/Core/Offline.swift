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

    func notePDF(_ id: Int) -> Data? { read("notes", "\(id).pdf") }
    func storeNotePDF(_ id: Int, _ data: Data) { write("notes", "\(id).pdf", data) }
    func hasNotePDF(_ id: Int) -> Bool { has("notes", "\(id).pdf") }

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

    func enqueue(method: String, path: String, body: [String: Any]?, replace: Bool) {
        if userID <= 0 { return }
        lock.lock()
        defer { lock.unlock() }
        var list = loadOutbox()
        if replace {
            list.removeAll(where: { ($0["method"] as? String) == method && ($0["path"] as? String) == path })
        }
        var entry: [String: Any] = ["id": UUID().uuidString, "method": method, "path": path]
        if let body = body { entry["body"] = body }
        list.append(entry)
        if list.count > 400 { list.removeFirst(list.count - 400) }
        saveOutbox(list)
    }

    var pending: [[String: Any]] {
        if userID <= 0 { return [] }
        lock.lock()
        defer { lock.unlock() }
        return loadOutbox()
    }

    func removePending(id: String) {
        lock.lock()
        defer { lock.unlock() }
        var list = loadOutbox()
        list.removeAll(where: { ($0["id"] as? String) == id })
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
        guard let at = entry["retry_at"] as? Double else { return true }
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
        if userID <= 0 { return [] }
        lock.lock()
        defer { lock.unlock() }
        return loadDead()
    }

    /// Counts a failed send on one entry and returns true if it moved to the dead-letter list.
    /// `permanent` (the server refused it for good) dead-letters at once. A temporary failure only does so after
    /// `maxAttempts` tries AND once the first failure is at least a day old, so a long outage never dead-letters everything.
    @discardableResult
    func recordFailure(id: String, permanent: Bool = false) -> Bool {
        if userID <= 0 { return false }
        lock.lock()
        defer { lock.unlock() }
        var list = loadOutbox()
        guard let index = list.firstIndex(where: { ($0["id"] as? String) == id }) else { return false }
        var entry = list[index]
        let now = Date().timeIntervalSince1970
        let attempts = ((entry["attempts"] as? Int) ?? 0) + 1
        let first = (entry["first_failed_at"] as? Double) ?? now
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
        if userID <= 0 { return }
        lock.lock()
        defer { lock.unlock() }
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
        if userID <= 0 { return nil }
        lock.lock()
        defer { lock.unlock() }
        return loadOutbox().last(where: { ($0["method"] as? String) == method && ($0["path"] as? String) == path })
    }

    /// Returns all queued offline writes whose path starts with `prefix` (e.g. `/api/notes/5/canvas/`).
    func pendingEntries(method: String, pathPrefix: String) -> [[String: Any]] {
        if userID <= 0 { return [] }
        lock.lock()
        defer { lock.unlock() }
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
        for name in ["api", "notes", "booklets", "vault"] {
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
        store.storeNotePDF(7, Data(repeating: 1, count: 2048))
        let used = store.usage()
        lines.append("usage \(used.notes == 1 && used.bytes >= 2048)")
        store.removeDownloads()
        lines.append("removeKeepsQueue \(store.pending.count == 2 && !store.hasNotePDF(7) && store.cachedResponse("/api/home?") == nil)")
        store.purgeUser()
        lines.append("purged \(store.pending.isEmpty && store.usage().bytes == 0)")
        let rules = [
            queueRule("POST", "/api/bank/question/9/attempt").ok,
            queueRule("PUT", "/api/notes/4/canvas/2").replace,
            !queueRule("POST", "/api/auth/login").ok,
            !queueRule("DELETE", "/api/bank/question/9/attempt").ok,
            !queueRule("POST", "/api/packs/save").ok,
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

    func image(_ url: String) -> Data? {
        guard let file = imageURL(url) else { return nil }
        return try? Data(contentsOf: file)
    }

    func storeImage(_ url: String, _ data: Data) {
        guard let file = imageURL(url) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
