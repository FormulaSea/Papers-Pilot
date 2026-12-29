import Foundation
import Security

/// Error from the server, with the `detail` message the website shows.
struct APIError: LocalizedError {
    let status: Int
    let message: String
    var offline: Bool = false
    /// 409 {"retry": true}: the same action is still being saved; try again later (any other 409 is final).
    var retryLater: Bool = false
    /// 409 {"superseded": true}: a newer version is already saved; set aside, never retried.
    var superseded: Bool = false

    var errorDescription: String? { message }
}

/// Stores the session cookie in the iPhone's Keychain.
enum Keychain {
    private static let service = "org.paperpilot.paperpilot"

    @discardableResult
    static func set(_ data: Data, for key: String) -> Bool {
        remove(key)
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: data,
        ]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func get(_ key: String) -> Data? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    static func remove(_ key: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(q as CFDictionary)
    }
}

/// Talks to the PaperPilot server the same way the website does: JSON in and out,
/// signed in with the session cookie that login sets.
final class API: NSObject, URLSessionTaskDelegate {
    static let shared = API()
    static let primaryServer = "https://www.paperpilot.page"
    static let fallbackServer = "https://ibpaperpilot.onrender.com"
    static var server: String { shared.currentServer }

    private static let cookieKey = "pp_cookies"
    private static let sameServiceHosts: Set<String> = [
        "studylantern.net",
        "www.studylantern.net",
        "www.paperpilot.page",
        "paperpilot.page",
        "ibpaperpilot.onrender.com",
    ]

    private var activeServer: String = API.primaryServer
    private var cookies: [String: String] = [:]
    private let lock = NSLock()
    private var session: URLSession!
    private var sessionEpoch = 0

    private var currentServer: String {
        lock.lock()
        defer { lock.unlock() }
        return activeServer
    }

    private static func isDnsOrTlsError(_ error: Error) -> Bool {
        guard let urlErr = error as? URLError else { return false }
        switch urlErr.code {
        case .cannotFindHost,
             .dnsLookupFailed,
             .secureConnectionFailed,
             .serverCertificateHasBadDate,
             .serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot,
             .serverCertificateNotYetValid:
            return true
        default:
            return false
        }
    }

    private func activateFallbackIfEligible(_ error: Error) -> Bool {
        guard API.isDnsOrTlsError(error) else { return false }
        lock.lock()
        defer { lock.unlock() }
        // Already switched (by this or a concurrent request): tell the caller to rebuild and retry on the fallback.
        if activeServer == API.fallbackServer { return true }
        guard activeServer == API.primaryServer else { return false }
        activeServer = API.fallbackServer
        return true
    }

    private func rewriteURLToCurrentServer(_ url: URL) -> URL {
        guard let base = URL(string: currentServer),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        comps.scheme = base.scheme
        comps.host = base.host
        comps.port = base.port
        return comps.url ?? url
    }

    func bumpSessionEpoch() {
        lock.lock()
        sessionEpoch += 1
        lock.unlock()
    }

    private var currentSessionEpoch: Int {
        lock.lock()
        defer { lock.unlock() }
        return sessionEpoch
    }

    /// Called when the server says the session is gone (401).
    var onUnauthorized: (() -> Void)?

    /// Sample data instead of the network (used for App Store style screenshots and previews).
    var demo = false

    private override init() {
        super.init()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = 75
        cfg.timeoutIntervalForResource = 180
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        if let data = Keychain.get(API.cookieKey),
           let obj = try? JSONSerialization.jsonObject(with: data),
           let saved = obj as? [String: String] {
            cookies = saved
        }
    }

    var hasSession: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !cookies.isEmpty
    }

    func clearSession() {
        lock.lock()
        cookies.removeAll()
        sessionEpoch += 1
        lock.unlock()
        Keychain.remove(API.cookieKey)
    }

    /// Snapshots the current session cookie, clears local credentials immediately, and revokes the server
    /// session in the background so sign-out never stalls on a cold or unreachable server.
    func logoutInBackground() {
        let header = cookieHeader()
        clearSession()
        let base = currentServer
        guard !demo, let header = header, let url = URL(string: base + "/api/auth/logout"), let urlSession = self.session else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.httpShouldHandleCookies = false
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(header, forHTTPHeaderField: "Cookie")
        req.httpBody = Data("{}".utf8)
        let request = req
        Task.detached { [weak self] in
            do {
                _ = try await urlSession.data(for: request)
            } catch {
                if let self = self, self.activateFallbackIfEligible(error),
                   let fallbackURL = URL(string: API.fallbackServer + "/api/auth/logout") {
                    var fallbackReq = request
                    fallbackReq.url = fallbackURL
                    _ = try? await urlSession.data(for: fallbackReq)
                }
            }
        }
    }

    private var host: String { URL(string: currentServer)?.host?.lowercased() ?? "" }

    private func sameOrigin(_ url: URL) -> Bool {
        guard url.scheme == "https", let h = url.host?.lowercased() else { return false }
        return h == host || API.sameServiceHosts.contains(h)
    }

    /// Absolute URL for a path or link the server returns.
    func absolute(_ pathOrURL: String) -> URL? {
        let s = pathOrURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("http://") || s.hasPrefix("https://") { return URL(string: s) }
        let base = currentServer
        if s.hasPrefix("/") { return URL(string: base + s) }
        return URL(string: base + "/" + s)
    }

    private func cookieHeader() -> String? {
        lock.lock()
        defer { lock.unlock() }
        if cookies.isEmpty { return nil }
        return cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    /// Ignores cookies from a response that arrived after the session changed (sign-out or account switch).
    private func storeCookies(_ resp: HTTPURLResponse, epoch: Int) {
        guard let url = resp.url, sameOrigin(url) else { return }
        var fields: [String: String] = [:]
        for (k, v) in resp.allHeaderFields {
            if let ks = k as? String, let vs = v as? String { fields[ks] = vs }
        }
        let list = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        if list.isEmpty { return }
        lock.lock()
        if sessionEpoch != epoch {
            lock.unlock()
            return
        }
        var changed = false
        for c in list {
            let expired = (c.expiresDate.map { $0 < Date() } ?? false) || c.value.isEmpty
            if expired {
                if cookies.removeValue(forKey: c.name) != nil { changed = true }
            } else if cookies[c.name] != c.value {
                cookies[c.name] = c.value
                changed = true
            }
        }
        let snapshot = cookies
        lock.unlock()
        if changed, let data = try? JSONSerialization.data(withJSONObject: snapshot) {
            Keychain.set(data, for: API.cookieKey)
        }
    }

    // Never send the session cookie to another host when a download redirects to file storage.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var next = request
        if let url = next.url, !sameOrigin(url) {
            next.setValue(nil, forHTTPHeaderField: "Cookie")
            next.setValue(nil, forHTTPHeaderField: "X-Requested-With")
        }
        completionHandler(next)
    }

    // MARK: JSON requests

    @discardableResult
    func get(_ path: String, query: [String: String] = [:]) async throws -> J {
        try await send("GET", path, query: query, body: nil)
    }

    @discardableResult
    func post(_ path: String, _ body: [String: Any]? = nil) async throws -> J {
        try await send("POST", path, query: [:], body: body ?? [:])
    }

    @discardableResult
    func put(_ path: String, _ body: [String: Any]) async throws -> J {
        try await send("PUT", path, query: [:], body: body)
    }

    @discardableResult
    func patch(_ path: String, _ body: [String: Any]) async throws -> J {
        try await send("PATCH", path, query: [:], body: body)
    }

    @discardableResult
    func delete(_ path: String) async throws -> J {
        try await send("DELETE", path, query: [:], body: nil)
    }

    /// Called on the main thread when the app starts or stops showing saved data.
    var onOffline: ((Bool) -> Void)?
    private var offlineNow = false
    private var flushing = false

    private func noteOffline(_ value: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let changed = offlineNow != value
        offlineNow = value
        return changed
    }

    private func setOffline(_ value: Bool) {
        if noteOffline(value) {
            let handler = onOffline
            DispatchQueue.main.async { handler?(value) }
        }
    }

    private func claimFlush() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if flushing { return false }
        flushing = true
        return true
    }

    private func releaseFlush() {
        lock.lock()
        flushing = false
        lock.unlock()
    }

    /// Writes that would count twice if repeated (an answer, a study session, a card review). Each one is sent with
    /// an Idempotency-Key made for that one action; the server stores its first answer and replays it for the same key.
    static func wantsIdempotency(_ method: String, _ path: String) -> Bool {
        guard method == "POST" else { return false }
        if path == "/api/sessions" { return true }
        if path.hasPrefix("/api/bank/question/") && path.hasSuffix("/attempt") { return true }
        if (path.hasPrefix("/api/concept-cards/") || path.hasPrefix("/api/exam-cards/")) && path.hasSuffix("/review") { return true }
        return false
    }

    private static func cacheKey(_ path: String, _ query: [String: String]) -> String {
        path + "?" + query.keys.sorted().map { "\($0)=\(query[$0] ?? "")" }.joined(separator: "&")
    }

    /// Reads fall back to the last saved answer without a connection; a few kinds of
    /// write (marking, notes, reading position, handwriting) wait in a queue instead of failing.
    private func send(_ method: String, _ path: String, query: [String: String], body: [String: Any]?) async throws -> J {
        if demo { return Demo.respond(method: method, path: path, query: query) }
        let secret = path.hasPrefix("/api/auth/zk") || path.hasPrefix("/api/auth/recovery") || path.hasPrefix("/api/coursework")
        let isAuthMutation = path.hasPrefix("/api/auth/") && method != "GET"
        let startEpoch = currentSessionEpoch
        let startUser = Offline.shared.userID
        // one key per call: every call is a separate action, so two identical answers are both counted
        let idem: String? = API.wantsIdempotency(method, path) ? UUID().uuidString : nil
        do {
            let (json, data) = try await sendLive(method, path, query: query, body: body, idem: idem)
            let sameSession = currentSessionEpoch == startEpoch && Offline.shared.userID == startUser
            if method == "GET" && !secret && sameSession && startUser > 0 {
                Offline.shared.storeResponse(API.cacheKey(path, query), data)
            }
            setOffline(false)
            // Only when something is ready and the session hasn't changed (never flush during auth mutations or /api/auth/me before user-switch verification).
            if !isAuthMutation && path != "/api/auth/me" && sameSession && startUser > 0 && Offline.shared.hasDue {
                Task { await self.flushOutbox() }
            }
            return json
        } catch let e as APIError where e.offline || e.status >= 500 || e.status == 408 || e.status == 429 || e.status == 401 || e.retryLater {
            let sameSession = currentSessionEpoch == startEpoch && Offline.shared.userID == startUser
            if (e.offline || e.status >= 500) && method == "GET" && !secret && sameSession && startUser > 0,
               let saved = Offline.shared.cachedResponse(API.cacheKey(path, query)) {
                setOffline(true)
                return J(saved)
            }
            let rule = Offline.queueRule(method, path)
            if rule.ok && sameSession && startUser > 0 {
                Offline.shared.enqueue(method: method, path: path, body: body, replace: rule.replace, forUser: startUser, idem: idem)
                setOffline(true)
                return J(["ok": true, "queued": true] as [String: Any])
            }
            throw e
        }
    }

    /// Sends the changes that were made without a connection, oldest first.
    /// Captures the session epoch & user ID so switching accounts mid-flush never replays across users.
    /// Going offline stops the flush without counting. Any other failure counts against that entry only: the
    /// entry (and later ones for the same request) is skipped and the rest continue. Permanent 4xx refusals
    /// dead-letter at once (kept, retryable); temporary ones only after 10 failures over 24 h; 404/410 only end a DELETE; PUT 409 retries
    /// once with `force_resolution: "merge"` before failing. `force` (Sync now) ignores the back-off wait.
    func flushOutbox(force: Bool = false) async {
        if demo { return }
        let startEpoch = currentSessionEpoch
        let startUser = Offline.shared.userID
        if startUser <= 0 { return }
        if !claimFlush() { return }
        defer { releaseFlush() }
        var skipped = Set<String>()
        for entry in Offline.shared.pending {
            if currentSessionEpoch != startEpoch || Offline.shared.userID != startUser { return }
            guard let id = entry["id"] as? String,
                  let method = entry["method"] as? String,
                  let path = entry["path"] as? String else { continue }
            // Skip stale snapshots superseded by a newer replace:true edit while this loop was running
            if !Offline.shared.pending.contains(where: { ($0["id"] as? String) == id }) { continue }
            let target = method + " " + path
            if skipped.contains(target) { continue }
            if !force && !Offline.isDue(entry) {
                skipped.insert(target)
                continue
            }
            let body = entry["body"] as? [String: Any]
            let idem = entry["idem"] as? String
            // How long ago the student made this change (relative, so a wrong clock cannot mislead): the server
            // never lets a late change overwrite newer work. Entries queued before this field have none.
            var age: Int? = nil
            if let at = (entry["at"] as? NSNumber)?.doubleValue {
                let ms = (Date().timeIntervalSince1970 - at) * 1000
                if ms >= 0 { age = Int(ms) }
            }
            do {
                _ = try await sendLive(method, path, query: [:], body: body, idem: idem, actionAgeMs: age)
                if currentSessionEpoch != startEpoch || Offline.shared.userID != startUser { return }
                Offline.shared.removePending(id: id, forUser: startUser)
            } catch let e as APIError {
                if e.offline || e.status == 401 { return }
                if currentSessionEpoch != startEpoch || Offline.shared.userID != startUser { return }
                if e.status == 409 && !e.superseded && !e.retryLater && method == "PUT", var mergeBody = body {
                    // Multi-device canvas/scratchpad conflict: retry once with server merge (matching Android).
                    mergeBody["force_resolution"] = "merge"
                    do {
                        _ = try await sendLive(method, path, query: [:], body: mergeBody)
                        if currentSessionEpoch != startEpoch || Offline.shared.userID != startUser { return }
                        Offline.shared.removePending(id: id, forUser: startUser)
                        continue
                    } catch let me as APIError {
                        if me.offline || me.status == 401 { return }
                        if currentSessionEpoch != startEpoch || Offline.shared.userID != startUser { return }
                        if me.superseded {
                            Offline.shared.setAsideSuperseded(id: id, forUser: startUser)
                            continue
                        }
                        let transient = me.status >= 500 || me.status == 408 || me.status == 429 || (me.status == 409 && me.retryLater)
                        Offline.shared.recordFailure(id: id, permanent: !transient, forUser: startUser)
                        skipped.insert(target)
                        continue
                    } catch {
                        return
                    }
                }
                if (e.status == 404 || e.status == 410) && method == "DELETE" {
                    // Deleting something that is already gone: done.
                    Offline.shared.removePending(id: id, forUser: startUser)
                    continue
                }
                // Any other refusal (a 404 too: it may be a server bug) goes to the kept dead-letter list, never deleted.
                if e.superseded {
                    Offline.shared.setAsideSuperseded(id: id, forUser: startUser)
                    continue
                }
                // 409 {"retry": true} means "the same action is still being saved": keep it and try again later.
                // Any other 409 (e.g. "superseded": a newer change exists) goes to the kept dead-letter list.
                let transient = e.status >= 500 || e.status == 408 || e.status == 429 || (e.status == 409 && e.retryLater)
                Offline.shared.recordFailure(id: id, permanent: !transient, forUser: startUser)
                skipped.insert(target)
            } catch {
                return
            }
        }
    }

    private func sendLive(_ method: String, _ path: String, query: [String: String], body: [String: Any]?, idem: String? = nil, actionAgeMs: Int? = nil) async throws -> (J, Data) {
        func buildRequest() throws -> URLRequest {
            guard var comps = URLComponents(string: currentServer + path) else {
                throw APIError(status: 0, message: "Bad address")
            }
            if !query.isEmpty {
                var items = comps.queryItems ?? []
                for key in query.keys.sorted() {
                    items.append(URLQueryItem(name: key, value: query[key]))
                }
                comps.queryItems = items
            }
            guard let url = comps.url else { throw APIError(status: 0, message: "Bad address") }
            var r = URLRequest(url: url)
            r.httpMethod = method
            r.setValue("application/json", forHTTPHeaderField: "Accept")
            r.setValue("PaperPilotApp", forHTTPHeaderField: "X-Requested-With")
            if let cookie = cookieHeader() { r.setValue(cookie, forHTTPHeaderField: "Cookie") }
            if let idem = idem { r.setValue(idem, forHTTPHeaderField: "Idempotency-Key") }
            if let age = actionAgeMs { r.setValue(String(age), forHTTPHeaderField: "X-PP-Action-Age") }
            if let body = body {
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            return r
        }

        let startEpoch = currentSessionEpoch
        var req = try buildRequest()

        // The free server sleeps when idle and can take up to a minute to wake, so
        // reads are retried; writes are sent once so nothing is saved twice.
        let attempts = method == "GET" ? 3 : 1
        var usedFallback = false
        var data = Data()
        var http: HTTPURLResponse?
        var attempt = 1
        while true {
            do {
                let (d, r) = try await session.data(for: req)
                guard let h = r as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                let retryable = h.statusCode == 429 || h.statusCode == 502 || h.statusCode == 503 || h.statusCode == 504
                if method == "GET" && retryable && attempt < attempts {
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
                    attempt += 1
                    continue
                }
                data = d
                http = h
                break
            } catch is CancellationError {
                throw CancellationError()
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch {
                if !usedFallback && activateFallbackIfEligible(error) {
                    usedFallback = true
                    req = try buildRequest()
                    attempt = 1
                    continue
                }
                if attempt >= attempts {
                    let timedOut = (error as? URLError)?.code == .timedOut
                    throw APIError(
                        status: 0,
                        message: timedOut ? "The server took too long. Please try again." : "No connection. Check your internet.",
                        offline: true
                    )
                }
                try await Task.sleep(nanoseconds: attempt == 1 ? 350_000_000 : 900_000_000)
                attempt += 1
            }
        }
        guard let resp = http else { throw APIError(status: 0, message: "No response") }
        storeCookies(resp, epoch: startEpoch)
        let obj = try? JSONSerialization.jsonObject(with: data)
        if resp.statusCode >= 200 && resp.statusCode < 300 {
            return (J(obj ?? [String: Any]()), data)
        }
        let detail = J(obj)["detail"].string("HTTP \(resp.statusCode)")
        if resp.statusCode == 401 && currentSessionEpoch == startEpoch {
            let handler = onUnauthorized
            DispatchQueue.main.async { handler?() }
        }
        let root = J(obj)
        let retryLater = resp.statusCode == 409 && (root["retry"].bool || root["detail"]["retry"].bool)
        let superseded = resp.statusCode == 409 && root["superseded"].bool
        throw APIError(status: resp.statusCode, message: detail, retryLater: retryLater, superseded: superseded)
    }

    // MARK: Files

    /// Downloads an image or file. The session cookie is sent only to the PaperPilot server.
    func data(_ pathOrURL: String) async throws -> Data {
        guard let url = absolute(pathOrURL) else { throw APIError(status: 0, message: "Bad address") }
        let startEpoch = currentSessionEpoch
        let originRequest = sameOrigin(url)
        var req = URLRequest(url: url)
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        if originRequest {
            req.setValue("PaperPilotApp", forHTTPHeaderField: "X-Requested-With")
            if let cookie = cookieHeader() { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        }
        let maxAttempts = 3
        var usedFallback = false
        var attempt = 1
        while true {
            do {
                let (d, r) = try await session.data(for: req)
                guard let h = r as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                let finalOrigin = h.url.map { sameOrigin($0) } ?? originRequest
                let retryable = h.statusCode == 429 || h.statusCode == 502 || h.statusCode == 503 || h.statusCode == 504
                if retryable && attempt < maxAttempts {
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 800_000_000)
                    attempt += 1
                    continue
                }
                if h.statusCode == 401 {
                    if originRequest && finalOrigin {
                        if currentSessionEpoch == startEpoch {
                            let handler = onUnauthorized
                            DispatchQueue.main.async { handler?() }
                        }
                        throw APIError(status: 401, message: "Session expired. Please sign in again.")
                    }
                    throw APIError(status: 401, message: "This file link expired. Please try again.")
                }
                if h.statusCode < 200 || h.statusCode >= 300 {
                    throw APIError(status: h.statusCode, message: "Couldn't download the file (\(h.statusCode)).")
                }
                return d
            } catch let e as APIError {
                throw e
            } catch is CancellationError {
                throw CancellationError()
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch {
                if !usedFallback && originRequest && activateFallbackIfEligible(error), let curURL = req.url {
                    usedFallback = true
                    req.url = rewriteURLToCurrentServer(curURL)
                    attempt = 1
                    continue
                }
                if attempt >= maxAttempts {
                    throw APIError(status: 0, message: "No connection. Check your internet.", offline: true)
                }
                try await Task.sleep(nanoseconds: attempt == 1 ? 350_000_000 : 900_000_000)
                attempt += 1
            }
        }
    }

    static func isPDF(_ data: Data) -> Bool {
        guard data.count >= 256 else { return false }
        let head = data.prefix(1024)
        guard head.range(of: Data("%PDF-".utf8)) != nil else { return false }
        let tail = data.suffix(2048)
        return tail.range(of: Data("%%EOF".utf8)) != nil
    }

    /// The PDF of a revision note. The server answers with the file, a redirect, or a link to it.
    /// When `expectedSHA256` is supplied, validates the cached copy's SHA-256 and refreshes it when stale
    /// (falling back to the cached copy if the device is currently offline).
    func notePDF(id: Int, expectedSHA256: String = "") async throws -> Data {
        if demo { return Demo.notePDF(id: id) }
        let exp = expectedSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var staleFallback: Data? = nil
        if let saved = Offline.shared.notePDF(id), API.isPDF(saved) {
            if exp.isEmpty { return saved }
            let savedSha: String
            if let meta = Offline.shared.notePDFSHA256(id) {
                savedSha = meta
            } else {
                // Backfill sidecar once for PDFs saved before SHA-256 tracking was added.
                savedSha = Offline.sha256Hex(saved)
                Offline.shared.storeNotePDFSHA256(id, savedSha)
            }
            if savedSha == exp { return saved }
            staleFallback = saved
        }
        let startEpoch = currentSessionEpoch
        let startUser = Offline.shared.userID
        do {
            let data = try await fetchNotePDF(id: id)
            if currentSessionEpoch == startEpoch && Offline.shared.userID == startUser && startUser > 0 {
                Offline.shared.storeNotePDF(id, data)
            }
            return data
        } catch let e as APIError where e.offline {
            if let fallback = staleFallback { return fallback }
            throw e
        }
    }

    /// An official data or formula booklet, kept on the phone once downloaded.
    func bookletPDF(id: String, version: String) async throws -> Data {
        if demo { return Demo.notePDF(id: 0) }
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        let name = "\(safe)-\(Offline.key(version)).pdf"
        if let saved = Offline.shared.read("booklets", name), API.isPDF(saved) { return saved }
        let path = "/api/data-booklets/\(safe)/pdf"
        let data: Data
        do {
            data = try await self.data(path + (version.isEmpty ? "" : "?v=\(version)"))
        } catch let e as APIError where e.status == 409 && !version.isEmpty {
            // Manifest version rolled on the server: fetch the current edition directly.
            data = try await self.data(path)
        }
        guard API.isPDF(data) else { throw APIError(status: 404, message: "The booklet isn't available right now.") }
        Offline.shared.write("booklets", name, data)
        return data
    }

    private func fetchNotePDF(id: Int) async throws -> Data {
        let first = try await data("/api/notes/\(id)/pdf?resolve=1")
        if API.isPDF(first) { return first }
        if let obj = try? JSONSerialization.jsonObject(with: first) {
            let link = J(obj)["url"].string
            if !link.isEmpty {
                let file = try await data(link)
                if API.isPDF(file) { return file }
            }
        }
        let direct = try await data("/api/notes/\(id)/pdf")
        if API.isPDF(direct) { return direct }
        throw APIError(status: 404, message: "The PDF isn't available for this note yet.")
    }
}
