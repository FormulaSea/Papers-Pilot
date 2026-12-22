import SwiftUI

enum AuthStatus {
    case unknown, signedOut, signedIn
}

/// A one-shot request to open the question bank with filters (from Today, Notes or You).
struct BankRequest: Equatable {
    var subject: String = ""
    var topic: String = ""
    var noteKey: String = ""
    var status: String = ""
    var paper: String = ""
    var sort: String = "year_desc"
}

/// Everything shared between screens: who is signed in, appearance, the pack being
/// built, and where the tab bar should go next.
@MainActor
final class AppState: ObservableObject {
    @Published var auth: AuthStatus = .unknown
    @Published var user: User?
    @Published var settingsRequest: SettingsRequest?
    @Published var theme: PPTheme {
        didSet { PPFont.titles = theme.titles }
    }
    @Published var accentIDs: [String: String]
    @Published var packItems: [Question] = []
    @Published var noteReads: [Int: [String: Any]] = [:]
    @Published var tab: Int = 0
    @Published var practiceTab: Int = 0
    /// Notes tab: 0 = the notes shelf, 1 = IA & EE samples.
    @Published var notesShelf: Int = 0
    @Published var bankRequest: BankRequest?
    @Published var notesSubject: String?
    @Published var toast: String?
    @Published var serverWaking = false
    /// True while screens are showing data saved on the phone instead of fresh answers.
    @Published var offline = false
    @Published var showTour = false

    let api = API.shared
    private let defaults = UserDefaults.standard
    private var toastTask: Task<Void, Never>?
    private var readTask: Task<Void, Never>?
    private var packTask: Task<Void, Never>?

    init() {
        theme = PPTheme.named(UserDefaults.standard.string(forKey: "pp_theme"))
        accentIDs = (UserDefaults.standard.dictionary(forKey: "pp_accents") as? [String: String]) ?? [:]
        if let extra = UserDefaults.standard.string(forKey: "pp_xtheme"), !extra.isEmpty { theme = PPTheme.named(extra) }
        if API.shared.demo, let forced = Launch.theme {
            theme = PPTheme.named(forced)
        }
        PPFont.titles = theme.titles
        api.onUnauthorized = { [weak self] in
            Task { @MainActor in self?.sessionExpired() }
        }
        api.onOffline = { [weak self] value in
            Task { @MainActor in self?.offline = value }
        }
        if api.hasSession {
            let lastUser = UserDefaults.standard.integer(forKey: "pp_last_user")
            Offline.shared.userID = lastUser
            PencilStore.userID = lastUser
        }
    }

    var palette: Palette {
        Palette.build(theme, accent: Accents.option(for: theme, id: accentIDs[theme.rawValue]).color)
    }

    var accentID: String { Accents.option(for: theme, id: accentIDs[theme.rawValue]).id }

    var hasSubjects: Bool { !(user?.subjects.isEmpty ?? true) }

    // MARK: Session

    /// Called at launch: uses the saved session if there is one.
    func start() async {
        if api.demo {
            if Launch.screen == "login" || Launch.screen == "reset" {
                auth = .signedOut
            } else {
                await refreshMe()
            }
            return
        }
        if !api.hasSession {
            auth = .signedOut
            return
        }
        if let saved = Offline.shared.cachedResponse("/api/auth/me?") {
            let d = J(saved)
            if d["user"].exists {
                applyUser(User(d["user"]))
                auth = .signedIn
            }
        }
        await refreshMe()
    }

    private func purgePreviousIfSwitched(to next: User) {
        let previous = defaults.integer(forKey: "pp_last_user")
        if previous != 0 && previous != next.id {
            clearLocalState()
            Offline.shared.userID = previous
            Offline.shared.purgeUser()
            PencilStore.purgeUser(previous)
            Reminders.reset()
        }
    }

    func refreshMe() async {
        do {
            let d = try await api.get("/api/auth/me")
            if d["user"].exists {
                let next = User(d["user"])
                purgePreviousIfSwitched(to: next)
                applyUser(next)
                auth = .signedIn
                if Offline.shared.hasDue {
                    Task { await self.api.flushOutbox() }
                }
            } else {
                api.clearSession()
                clearLocalState()
                Offline.shared.userID = 0
                PencilStore.userID = 0
                user = nil
                auth = .signedOut
            }
        } catch let e as APIError {
            if e.status == 401 {
                api.clearSession()
                clearLocalState()
                Offline.shared.userID = 0
                PencilStore.userID = 0
                offline = false
                user = nil
                auth = .signedOut
            } else if auth == .unknown {
                if api.hasSession {
                    restoreOfflineSession(message: e.message)
                } else {
                    auth = .signedOut
                    show(e.message)
                }
            } else if e.offline || e.status >= 500 || e.status == 429 {
                offline = true
            }
        } catch {
            if error is CancellationError { return }
            if auth == .unknown {
                if api.hasSession {
                    restoreOfflineSession()
                } else {
                    auth = .signedOut
                }
            } else {
                offline = true
            }
        }
    }

    private func restoreOfflineSession(message: String? = nil) {
        if user == nil, let saved = Offline.shared.cachedResponse("/api/auth/me?") {
            let d = J(saved)
            if d["user"].exists {
                applyUser(User(d["user"]))
            }
        }
        offline = true
        auth = .signedIn
        if let message = message, !message.isEmpty {
            show(message)
        }
    }

    func signIn(register: Bool, body: [String: Any]) async throws {
        let waking = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { self?.serverWaking = true }
        }
        defer {
            waking.cancel()
            serverWaking = false
        }
        // Detach any prior user scope and bump epoch BEFORE sending login/register so API.send
        // can never flush a previous student's outbox under the incoming student's session cookie.
        api.bumpSessionEpoch()
        Offline.shared.userID = 0
        PencilStore.userID = 0
        let d = try await api.post(register ? "/api/auth/register" : "/api/auth/login", body)
        api.bumpSessionEpoch()
        Booklets.invalidate()
        if d["user"].exists {
            let next = User(d["user"])
            purgePreviousIfSwitched(to: next)
            applyUser(next)
            auth = .signedIn
            if Offline.shared.hasDue {
                Task { await self.api.flushOutbox() }
            }
        } else {
            await refreshMe()
        }
    }

    func signOut() async {
        api.logoutInBackground()
        clearLocalState()
        Booklets.invalidate()
        Offline.shared.purgeUser()
        Offline.shared.userID = 0
        PencilStore.purgeUser(PencilStore.userID)
        PencilStore.userID = 0
        Reminders.reset()
        defaults.removeObject(forKey: "pp_last_user")
        offline = false
        user = nil
        auth = .signedOut
        tab = 0
    }

    private func sessionExpired() {
        guard auth == .signedIn else { return }
        api.clearSession()
        clearLocalState()
        Booklets.invalidate()
        Offline.shared.userID = 0
        PencilStore.userID = 0
        offline = false
        user = nil
        auth = .signedOut
        show("Your session ended. Please sign in again.")
    }

    /// Forgets everything tied to the signed-in student, so nothing leaks into the next account.
    private func clearLocalState() {
        packItems = []
        noteReads = [:]
        readTask?.cancel()
        packTask?.cancel()
        bankRequest = nil
        notesSubject = nil
        notesShelf = 0
        practiceTab = 0
        showTour = false
        CourseworkStore.shared.reset()
    }

    func applyUser(_ u: User) {
        Offline.shared.userID = u.id
        PencilStore.userID = u.id
        defaults.set(u.id, forKey: "pp_last_user")
        let payload: [String: Any] = ["user": u.raw]
        if !api.demo && !offline && JSONSerialization.isValidJSONObject(payload),
           let data = try? JSONSerialization.data(withJSONObject: payload) {
            Offline.shared.storeResponse("/api/auth/me?", data)
        }
        if packItems.isEmpty, let data = Offline.shared.read("state", "pack.json"),
           let obj = try? JSONSerialization.jsonObject(with: data), let saved = obj as? [[String: Any]] {
            packItems = saved.map { Question(J($0)) }
        }
        let ob = u.uiPrefs["onboarding"]
        let isReturning = ob["welcome_seen"].bool || ob["hidden"].bool || ob["note"].bool || ob["pack"].bool || !u.subjects.isEmpty
        if auth != .signedIn && !api.demo && !isReturning {
            showTour = true
        }
        user = u
        let serverTheme = u.uiPrefs["theme"].string
        // An experimental theme belongs to this device; the account keeps the ordinary one under it.
        if !serverTheme.isEmpty && !theme.isExperimental {
            theme = PPTheme.named(serverTheme)
            defaults.set(theme.rawValue, forKey: "pp_theme")
        }
        let acc = u.uiPrefs["accent"].dict
        if !acc.isEmpty {
            var next = accentIDs
            for (k, v) in acc {
                if let id = v as? String { next[k] = id }
            }
            accentIDs = next
            defaults.set(next, forKey: "pp_accents")
        }
    }

    // MARK: Appearance

    func setTheme(_ t: PPTheme) {
        if theme == t { return }
        theme = t
        if t.isExperimental {
            defaults.set(t.rawValue, forKey: "pp_xtheme")
            return
        }
        defaults.removeObject(forKey: "pp_xtheme")
        defaults.set(t.rawValue, forKey: "pp_theme")
        syncAppearance()
    }

    func setAccent(_ id: String) {
        if theme.isExperimental { return }
        accentIDs[theme.rawValue] = id
        defaults.set(accentIDs, forKey: "pp_accents")
        syncAppearance()
    }

    private func syncAppearance() {
        guard auth == .signedIn else { return }
        var map: [String: String] = [:]
        for t in PPTheme.standard {
            map[t.rawValue] = Accents.option(for: t, id: accentIDs[t.rawValue]).id
        }
        let payload: [String: Any] = ["theme": theme.rawValue, "accent": map]
        mergeUIPrefs(payload)
        Task { _ = try? await api.patch("/api/auth/profile", ["ui_prefs": payload]) }
    }

    private func mergeUIPrefs(_ patch: [String: Any]) {
        guard var u = user else { return }
        var prefs = u.uiPrefs.dict
        for (k, v) in patch { prefs[k] = v }
        u.raw["ui_prefs"] = prefs
        user = u
    }

    // MARK: First-visit flags (shared with the website through ui_prefs.onboarding)

    var onboarding: J { user?.uiPrefs["onboarding"] ?? J(nil) }

    func setOnboarding(_ patch: [String: Bool]) {
        guard user != nil else { return }
        var cur = onboarding.dict
        var changed = false
        for (k, v) in patch {
            if J(cur[k]).bool != v {
                cur[k] = v
                changed = true
            }
        }
        if !changed { return }
        mergeUIPrefs(["onboarding": cur])
        Task { _ = try? await api.patch("/api/auth/profile", ["ui_prefs": ["onboarding": patch]]) }
    }

    // MARK: Coursework checklist

    /// One tick or the draft date ("" takes it off). The server merges ticks one by one; without a connection the
    /// change waits in the outbox.
    func saveCoursework(_ key: String, tick: String? = nil, on: Bool = false, due: String? = nil) {
        guard let u = user else { return }
        var all = u.uiPrefs["coursework"].dict
        var entry = J(all[key]).dict
        var patch: [String: Any] = [:]
        if let t = tick {
            var done = Set(J(entry["done"]).strings)
            if on { done.insert(t) } else { done.remove(t) }
            entry["done"] = done.sorted()
            patch["set"] = [t: on]
        }
        if let d = due {
            entry["due"] = d
            patch["due"] = d.isEmpty ? (NSNull() as Any) : (d as Any)
        }
        all[key] = entry
        mergeUIPrefs(["coursework": all])
        Task {
            do {
                try await api.patch("/api/auth/profile", ["ui_prefs": ["coursework": [key: patch]]])
            } catch {
                show(error.localizedDescription)
            }
        }
    }

    // MARK: Reading progress

    /// Remembers the page of a note here and on the server, so web and phone resume together.
    func rememberRead(noteID: Int, page: Int, pageCount: Int) {
        let prev = J(noteReads[noteID])
        let entry: [String: Any] = [
            "last_page": page,
            "max_page": max(page, prev["max_page"].int),
            "page_count": pageCount,
            "opened_at": Dates.nowISO(),
        ]
        noteReads[noteID] = entry
        readTask?.cancel()
        readTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return }
            guard let self = self else { return }
            _ = try? await self.api.post("/api/notes/\(noteID)/read", ["page": page])
            self.setOnboarding(["note": true])
        }
    }

    // MARK: Pack being built

    func inPack(_ q: Question) -> Bool { packItems.contains(where: { $0.id == q.id }) }

    func togglePack(_ q: Question) {
        if let i = packItems.firstIndex(where: { $0.id == q.id }) {
            packItems.remove(at: i)
            show("Removed from pack")
        } else {
            packItems.append(q)
            show("Added to pack (\(packItems.count))")
        }
        syncPackDraft()
    }

    func setPack(_ questions: [Question]) {
        packItems = questions
        syncPackDraft()
    }

    func removeFromPack(_ q: Question) {
        packItems.removeAll(where: { $0.id == q.id })
        syncPackDraft()
    }

    /// Keeps the pack being built in step with the website.
    private func syncPackDraft() {
        guard auth == .signedIn else { return }
        let ids = packItems.map { $0.id }.filter { $0 > 0 }
        if let data = try? JSONSerialization.data(withJSONObject: packItems.map { $0.raw }) {
            Offline.shared.write("state", "pack.json", data)
        }
        packTask?.cancel()
        packTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 900_000_000)
            if Task.isCancelled { return }
            guard let self = self else { return }
            _ = try? await self.api.put("/api/packs/draft", ["question_ids": ids])
        }
    }

    /// Picks up a pack started on the website, if nothing is being built here.
    func pullPackDraft() async {
        guard auth == .signedIn, packItems.isEmpty else { return }
        guard let d = try? await api.get("/api/packs/draft") else { return }
        let found = d["questions"].list.map { Question($0) }
        if !found.isEmpty && packItems.isEmpty { packItems = found }
    }

    // MARK: Navigation helpers

    func openBank(_ request: BankRequest) {
        bankRequest = request
        practiceTab = 0
        tab = 1
    }

    func openNotes(subject: String?) {
        notesSubject = subject
        notesShelf = 0
        tab = 2
    }

    /// The profile picture on every page opens Settings, as on the website.
    func openSettings(_ section: SettingsSection? = nil) {
        settingsRequest = SettingsRequest(section: section)
        tab = 3
    }

    /// IA & EE lives inside Notes as its second shelf.
    func openCoursework() {
        notesShelf = 1
        tab = 2
    }

    // MARK: Tour

    func finishTour() {
        showTour = false
        setOnboarding(["welcome_seen": true])
    }

    // MARK: Toast

    func show(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}

/// One tap on a profile picture (or a "Plan settings" link): which part of Settings to open.
struct SettingsRequest: Equatable {
    let id = UUID()
    let section: SettingsSection?
}
