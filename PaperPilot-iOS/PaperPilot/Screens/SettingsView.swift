import SwiftUI
import UIKit

/// The pages of Settings, named so other screens can open one directly.
enum SettingsSection: String, Identifiable {
    case subjects, plan, activity, reminders, offline, appearance, profile, security
    var id: String { rawValue }

    var title: String {
        switch self {
        case .subjects: return "Subjects"
        case .plan: return "Exam study plan"
        case .activity: return "Study activity"
        case .reminders: return "Reminders"
        case .offline: return "Offline downloads"
        case .appearance: return "Appearance"
        case .profile: return "Profile"
        case .security: return "Security"
        }
    }

    var note: String {
        switch self {
        case .subjects: return "What Questions, Notes, Cards and Today show you"
        case .plan: return "Exam dates, minutes a day and pace"
        case .activity: return "Days you practised"
        case .reminders: return "One nudge a day with what's due"
        case .offline: return "Questions, notes and cards without a connection"
        case .appearance: return "Colours of the whole app"
        case .profile: return "How you appear in the header and on your packs"
        case .security: return "Sign-in and getting back in"
        }
    }

    var icon: String {
        switch self {
        case .subjects: return "book.closed"
        case .plan: return "calendar"
        case .activity: return "square.grid.3x3"
        case .reminders: return "bell"
        case .offline: return "arrow.down.circle"
        case .appearance: return "paintpalette"
        case .profile: return "person"
        case .security: return "lock"
        }
    }
}

/// Settings, as on the website: who you are, then one row per page.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var initialSection: SettingsSection? = nil

    @State private var page: SettingsSection = .appearance
    @State private var showPage = false
    @State private var opened = false
    @State private var find = ""
    @State private var calendar: [J] = []
    @State private var savingAvatar = ""
    @State private var showSubjects = false
    @State private var showStudyPlan = false
    @State private var confirmSignOut = false
    @State private var displayName = ""
    @State private var savingName = false
    @State private var signingOut = false
    @State private var remindersOn = Reminders.isOn
    @State private var reminderTime = Reminders.time
    @State private var usage: (bytes: Int, notes: Int) = (0, 0)
    @State private var pendingChanges = 0
    @State private var failedChanges = 0
    @State private var estimate: J?
    @State private var loadingEstimate = false
    @State private var downloadingAll = false
    @State private var downloadStage = ""
    @State private var downloadProgress: Double = 0
    @State private var downloadedBytes: Int = 0
    @State private var downloadTask: Task<Void, Never>?
    @State private var showPassword = false
    @State private var showRecovery = false
    @State private var confirmRemove = false

    private var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LargeTitle("Settings")
                meCard
                searchBox
                ForEach(Array(groups.enumerated()), id: \.offset) { _, list in
                    if !list.isEmpty {
                        V5List {
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                                row(item.title, icon: item.icon, value: value(item), last: i == list.count - 1) { open(item) }
                            }
                        }
                    }
                }
                if find.isEmpty {
                    V5List {
                        row("Site tour", icon: "safari", value: "") { app.showTour = true }
                        if let url = URL(string: API.server) {
                            Link(destination: url) { rowLabel("Open the website", icon: "arrow.up.right.square", value: "", last: true) }
                        }
                    }
                    Button { confirmSignOut = true } label: {
                        HStack(spacing: 8) {
                            if signingOut { ProgressView() } else { Image(systemName: "rectangle.portrait.and.arrow.right") }
                            Text("Log out")
                        }
                        .font(PPFont.body(15.5, .semibold))
                        .foregroundStyle(c.bad)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .disabled(signingOut)
                    Text("Version \(version) · Maths is typeset with KaTeX (MIT licence)")
                        .font(PPFont.body(12.5)).foregroundStyle(c.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .ppContentWidth(wide: 640)
        }
        .scrollDismissesKeyboard(.interactively)
        .ppPage(c)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(isPresented: $showPage) { pageView }
        .onAppear {
            displayName = app.user?.displayName ?? ""
            refreshUsage()
            if estimate == nil { Task { await loadEstimate() } }
            if calendar.isEmpty { Task { await loadCalendar() } }
            if opened { return }
            opened = true
            let demo: [String: SettingsSection] = ["setappearance": .appearance, "setprofile": .profile, "setsecurity": .security, "setoffline": .offline, "setsubjects": .subjects, "setplan": .plan]
            if let target = initialSection ?? (app.api.demo ? demo[Launch.screen] : nil) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { open(target) }
            }
        }
        .sheet(isPresented: $showStudyPlan) {
            StudyPlanSheet()
                .environmentObject(app)
                .environment(\.pp, c)
        }
        .sheet(isPresented: $showPassword) {
            ChangePasswordSheet()
                .environmentObject(app)
                .environment(\.pp, c)
        }
        .sheet(isPresented: $showRecovery) {
            RecoveryKeySheet()
                .environmentObject(app)
                .environment(\.pp, c)
        }
        .confirmationDialog("Remove everything saved for offline use?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove downloads", role: .destructive) {
                Task {
                    await Task.detached(priority: .userInitiated) {
                        Offline.shared.removeDownloads()
                    }.value
                    refreshUsage()
                    app.show("Downloads removed")
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Notes and pages can be downloaded again. Changes waiting to sync are kept.")
        }
        .sheet(isPresented: $showSubjects) {
            SubjectsEditor()
                .environmentObject(app)
                .environment(\.pp, c)
        }
        .confirmationDialog("Log out of Studylantern?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Log out", role: .destructive) {
                signingOut = true
                Task { await app.signOut() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingChanges + failedChanges > 0
                ? "\(pendingChanges + failedChanges) changes made offline haven't synced yet and will be lost. Downloads on this \(PPDevice.noun) are removed too."
                : "Downloads on this \(PPDevice.noun) are removed. Your progress stays in your account.")
        }
    }

    // MARK: The list

    private var groups: [[SettingsSection]] {
        let all: [[SettingsSection]] = [[.subjects, .plan, .activity, .reminders], [.appearance, .offline], [.profile, .security]]
        let q = find.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return all }
        let more: [SettingsSection: String] = [.appearance: "theme dark accent colour", .security: "password recovery key", .profile: "name picture avatar username", .plan: "exam dates minutes pace", .offline: "download storage sync", .subjects: "language level hl sl"]
        return [all.flatMap { $0 }.filter { "\($0.title) \($0.note) \(more[$0] ?? "")".lowercased().contains(q) }]
    }

    private func open(_ s: SettingsSection) {
        switch s {
        case .subjects: showSubjects = true
        case .plan: showStudyPlan = true
        default:
            page = s
            showPage = true
        }
    }

    private func value(_ s: SettingsSection) -> String {
        switch s {
        case .subjects: return app.hasSubjects ? "\(app.user?.subjects.count ?? 0)" : "None yet"
        case .reminders: return remindersOn ? String(format: "%02d:%02d", Reminders.hour, Reminders.minute) : "Off"
        case .appearance: return app.theme.label
        case .offline: return usage.notes > 0 ? "\(usage.notes) notes" : ""
        default: return ""
        }
    }

    private func row(_ title: String, icon: String, value: String, last: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { rowLabel(title, icon: icon, value: value, last: last) }
            .buttonStyle(PressStyle())
    }

    private func rowLabel(_ title: String, icon: String, value: String, last: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(c.ink2).frame(width: 24)
            Text(title).font(PPFont.body(16, .medium)).foregroundStyle(c.ink)
            Spacer(minLength: 4)
            if !value.isEmpty { Text(value).font(PPFont.body(14)).foregroundStyle(c.muted).lineLimit(1) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(c.muted)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(c.line).frame(height: 1) } }
    }

    private var meCard: some View {
        let subjects = app.user?.subjects ?? []
        return Button { open(.profile) } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    V5Avatar(size: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.user?.name ?? "You").font(PPFont.body(17, .semibold)).foregroundStyle(c.ink).lineLimit(1)
                        Text("@\(app.user?.username ?? "")").font(PPFont.body(14)).foregroundStyle(c.muted).lineLimit(1)
                        HStack(spacing: 7) {
                            Circle().fill(app.offline ? c.line2 : c.ok).frame(width: 7, height: 7)
                            Text(app.offline ? "Offline" : (pendingChanges > 0 ? "\(pendingChanges) waiting to sync" : "Synced")).font(PPFont.body(13.5)).foregroundStyle(c.muted)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if !subjects.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(subjects.enumerated()), id: \.offset) { _, s in SubjectThumb(subject: s.subject, size: 28, radius: 7) }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v5Card(c)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens your profile")
    }

    private var searchBox: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(c.muted)
            TextField("Search settings", text: $find).autocorrectionDisabled().submitLabel(.search)
        }
        .ppField(c)
    }

    // MARK: Pages

    private var pageView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(page.title).font(PPFont.display(28, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                    Text(page.note).font(PPFont.body(15)).foregroundStyle(c.muted)
                }
                switch page {
                case .appearance: appearance
                case .profile: profile
                case .security: security
                case .reminders: reminders
                case .offline: offlineSection
                case .activity: activityPage
                default: EmptyView()
                }
            }
            .padding(.horizontal, layout.gutter)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .ppContentWidth(wide: 640)
        }
        .scrollDismissesKeyboard(.interactively)
        .ppPage(c)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    // MARK: Appearance

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 14) {
                ForEach(PPTheme.standard) { themeTile($0, height: 104) }
            }
            if !app.theme.isExperimental {
                HStack(spacing: 2) {
                    (Text("Accent  ").font(PPFont.body(14)).foregroundColor(c.muted)
                        + Text(Accents.option(for: app.theme, id: app.accentID).label).font(PPFont.body(14, .semibold)).foregroundColor(c.ink))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    ForEach(Accents.options(for: app.theme)) { accentDot($0) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Image(systemName: "flask").font(.footnote.weight(.semibold))
                    Text("Experimental").font(PPFont.body(15.5, .semibold))
                }
                .foregroundStyle(c.ink)
                Text("May look rough in places. Switch back any time. These stay on this \(PPDevice.noun); your main theme follows you to the website.")
                    .font(PPFont.body(14)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 14) {
                ForEach(PPTheme.experimental) { themeTile($0, height: 70) }
            }
        }
    }

    /// A theme as a small picture of the site: a rail, a title and two cards.
    private func themeTile(_ theme: PPTheme, height: CGFloat) -> some View {
        let p = Palette.build(theme, accent: Accents.option(for: theme, id: app.accentIDs[theme.rawValue]).color)
        let on = app.theme == theme
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let k = height / 104
        return Button {
            PPMotion.with(PPMotion.medium, reduced: reduceMotion) { app.setTheme(theme) }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 0) {
                    p.surface2.opacity(theme.isExperimental ? 0.6 : 1).frame(width: 20 * k)
                    VStack(alignment: .leading, spacing: 14 * k) {
                        Capsule().fill(p.ink).frame(width: 58 * k, height: 6 * k)
                        HStack(spacing: 7 * k) {
                            VStack(alignment: .leading, spacing: 8 * k) {
                                Capsule().fill(p.ink.opacity(0.75)).frame(width: 52 * k, height: 5 * k)
                                RoundedRectangle(cornerRadius: 3 * k).fill(theme.isExperimental ? p.primary : p.accent).frame(width: 30 * k, height: 11 * k)
                            }
                            .padding(9 * k)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .background(p.paper, in: RoundedRectangle(cornerRadius: 6 * k))
                            .overlay(RoundedRectangle(cornerRadius: 6 * k).strokeBorder(p.line2, lineWidth: 1))
                            RoundedRectangle(cornerRadius: 2 * k).fill(p.accent).frame(width: 14 * k, height: 9 * k)
                                .padding(6 * k)
                                .frame(maxHeight: .infinity)
                                .background(p.paper, in: RoundedRectangle(cornerRadius: 6 * k))
                                .overlay(RoundedRectangle(cornerRadius: 6 * k).strokeBorder(p.line2, lineWidth: 1))
                        }
                    }
                    .padding(EdgeInsets(top: 14 * k, leading: 11 * k, bottom: 11 * k, trailing: 10 * k))
                }
                .frame(height: height)
                .background {
                    if let img = p.backdrop.isEmpty ? nil : WebArt.image(p.backdrop) {
                        Image(uiImage: img).resizable().scaledToFill().frame(height: height, alignment: .top).clipped()
                    } else {
                        p.bg
                    }
                }
                .clipShape(shape)
                .overlay(shape.strokeBorder(p.line2, lineWidth: 1))
                .padding(3)
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(on ? c.primary : .clear, lineWidth: 2))
                Text(theme.label)
                    .font(PPFont.body(theme.isExperimental ? 13 : 14.5, on ? .bold : .medium))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.leading, 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(theme.label) theme")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func accentDot(_ option: AccentOption) -> some View {
        let on = app.accentID == option.id
        return Button {
            app.setAccent(option.id)
        } label: {
            ZStack {
                Circle().fill(option.color).frame(width: 25, height: 25)
                if on { Circle().strokeBorder(option.color, lineWidth: 2).frame(width: 34, height: 34) }
            }
            .frame(width: 37, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(option.label) accent")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Profile

    private var profile: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Profile icon").font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
                Text("Shown on your profile badge on every device.").font(PPFont.body(14)).foregroundStyle(c.muted)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 12) {
                avatarButton("", label: "Your initial")
                ForEach(WebArtData.avatars, id: \.id) { avatarButton($0.id, label: $0.label) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Display name").font(PPFont.body(14)).foregroundStyle(c.muted)
                HStack(spacing: 10) {
                    TextField("Your name", text: $displayName)
                        .textContentType(.name)
                        .submitLabel(.done)
                        .onSubmit { Task { await saveName() } }
                        .ppField(c)
                    if displayName.trimmingCharacters(in: .whitespaces) != (app.user?.displayName ?? "") {
                        PPButton("Save", kind: .primary, busy: savingName, height: 50) { Task { await saveName() } }
                    }
                }
            }
            .padding(.top, 8)
            HStack {
                Text("Username").font(PPFont.body(15)).foregroundStyle(c.muted)
                Spacer()
                Text("@\(app.user?.username ?? "")").font(PPFont.body(15, .medium)).foregroundStyle(c.ink)
            }
            .frame(minHeight: 44)
        }
    }

    private func avatarButton(_ id: String, label: String) -> some View {
        let on = (app.user?.avatar ?? "") == id
        return Button { Task { await saveAvatar(id) } } label: {
            ZStack {
                if id.isEmpty {
                    Text("Aa").font(PPFont.display(17, .semibold)).foregroundStyle(c.onPrimary).frame(width: 48, height: 48).background(c.primary, in: Circle())
                } else {
                    WebPicture("avatar_\(id)").frame(width: 48, height: 48).clipShape(Circle())
                }
                if on { Circle().strokeBorder(c.primary, lineWidth: 2).frame(width: 58, height: 58) }
                if savingAvatar == (id.isEmpty ? "initial" : id) { ProgressView() }
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func saveAvatar(_ id: String) async {
        if !savingAvatar.isEmpty || (app.user?.avatar ?? "") == id { return }
        savingAvatar = id.isEmpty ? "initial" : id
        defer { savingAvatar = "" }
        do {
            let d = try await app.api.patch("/api/auth/profile", ["avatar": id])
            if d["user"].exists { app.applyUser(User(d["user"])) } else { await app.refreshMe() }
        } catch {
            app.show(error.localizedDescription)
        }
    }

    // MARK: Security, activity, reminders

    private var security: some View {
        VStack(alignment: .leading, spacing: 12) {
            securityCard("Change password", "At least 8 characters.", "Change password") { showPassword = true }
            securityCard("Recovery key", "An offline key lets you reset your password yourself, without email or a teacher.", "Create recovery key") { showRecovery = true }
        }
    }

    private func securityCard(_ title: String, _ text: String, _ action: String, run: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(PPFont.body(16, .semibold)).foregroundStyle(c.ink)
            Text(text).font(PPFont.body(14.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
            PPButton(action, kind: .primary, action: run)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }

    private func loadCalendar() async {
        let tz = TimeZone.current.secondsFromGMT() / 60
        if let h = try? await app.api.get("/api/home", query: ["tz_offset": "\(tz)"]) { calendar = h["calendar"].list }
    }

    private var activityPage: some View {
        let days = Array(calendar.suffix(91))
        let active = days.filter { $0["count"].int($0["attempts"].int) > 0 }.count
        return VStack(alignment: .leading, spacing: 12) {
            Text("\(active) active day\(active == 1 ? "" : "s") in the last \(days.count)").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 13), spacing: 5) {
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    let n = day["count"].int(day["attempts"].int)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(n == 0 ? c.surface2 : c.accent.opacity(n >= 12 ? 1 : (n >= 5 ? 0.7 : 0.4)))
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(18)
        .v5Card(c)
    }

    private var reminders: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $remindersOn) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Daily reminder").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                    Text("One nudge a day with what's due").font(PPFont.body(13.5)).foregroundStyle(c.muted)
                }
            }
            .tint(c.accent)
            .onChange(of: remindersOn) { on in setReminders(on) }
            if remindersOn {
                DatePicker(selection: $reminderTime, displayedComponents: .hourAndMinute) {
                    Text("Time").font(PPFont.body(15)).foregroundStyle(c.ink)
                }
                .onChange(of: reminderTime) { time in Reminders.setTime(time) }
            }
        }
        .padding(18)
        .v5Card(c)
    }

    // MARK: Reminders and offline

    private func refreshUsage() {
        Task {
            let result = await Task.detached(priority: .utility) {
                (Offline.shared.usage(), Offline.shared.pending.count, Offline.shared.deadLetters.count)
            }.value
            usage = result.0
            pendingChanges = result.1
            failedChanges = result.2
        }
    }

    private func loadEstimate() async {
        if loadingEstimate { return }
        loadingEstimate = true
        let q: [String: String] = [
            "my_subjects_only": app.hasSubjects ? "true" : "false",
            "include_images": "true",
            "include_note_pdfs": "true",
        ]
        if let d = try? await app.api.get("/api/offline/estimate", query: q) {
            estimate = d
        }
        loadingEstimate = false
    }

    private func startOfflineDownload() {
        if downloadingAll { return }
        downloadingAll = true
        downloadProgress = 0
        downloadedBytes = 0
        downloadStage = "Preparing offline bundle..."
        downloadTask = Task {
            var bgID: UIBackgroundTaskIdentifier = .invalid
            bgID = UIApplication.shared.beginBackgroundTask(withName: "PaperPilotOfflineDownload") {
                downloadTask?.cancel()
                if bgID != .invalid {
                    UIApplication.shared.endBackgroundTask(bgID)
                    bgID = .invalid
                }
            }
            defer {
                if bgID != .invalid {
                    UIApplication.shared.endBackgroundTask(bgID)
                    bgID = .invalid
                }
                downloadingAll = false
                downloadStage = ""
                refreshUsage()
            }
            let estTotal = max(1, estimate?["total_bytes"].int ?? 1)
            let tz = TimeZone.current.secondsFromGMT() / 60
            // 1. Core JSON endpoints
            downloadStage = "Caching dashboard & plan..."
            _ = try? await app.api.get("/api/home", query: ["tz_offset": "\(tz)"])
            _ = try? await app.api.get("/api/study-plan", query: ["tz_offset": "\(tz)"])
            _ = try? await app.api.get("/api/analytics", query: ["my_subjects_only": "true"])
            _ = try? await app.api.get("/api/concept-cards", query: ["due_only": "true", "my_subjects_only": "true"])
            if Task.isCancelled { return }
            downloadProgress = 0.1

            // 2. Bank pages + images for user's subjects
            var imageURLs: [String] = []
            var seenImgs = Set<String>()
            var page = 1
            var totalPages = 1
            while page <= min(totalPages, 25) {
                if Task.isCancelled { return }
                downloadStage = "Questions page \(page) of \(totalPages)..."
                var query: [String: String] = ["page": "\(page)", "page_size": "15", "sort": "year_desc", "include_facets": "1"]
                if app.hasSubjects { query["my_subjects_only"] = "true" }
                guard let d = try? await app.api.get("/api/bank", query: query) else { break }
                totalPages = max(1, d["total_pages"].int(1))
                for qj in d["questions"].list {
                    let q = Question(qj)
                    for u in q.questionImages + q.markschemeImages where seenImgs.insert(u).inserted {
                        imageURLs.append(u)
                    }
                }
                downloadedBytes += 35_000
                downloadProgress = min(0.35, 0.1 + 0.25 * Double(page) / Double(max(1, min(totalPages, 25))))
                page += 1
            }

            // 3. Question/markscheme images
            let maxImgs = min(imageURLs.count, 350)
            for idx in 0..<maxImgs {
                if Task.isCancelled { return }
                let u = imageURLs[idx]
                if Offline.shared.image(u) == nil {
                    if let data = try? await app.api.data(u) {
                        Offline.shared.storeImage(u, data)
                        downloadedBytes += data.count
                    }
                }
                if idx % 5 == 0 || idx == maxImgs - 1 {
                    downloadStage = "Diagrams \(idx + 1)/\(maxImgs)..."
                    downloadProgress = min(0.65, 0.35 + 0.30 * Double(idx + 1) / Double(max(1, maxImgs)))
                }
            }

            // 4. Revision notes PDFs for user's subjects
            if let notesResp = try? await app.api.get("/api/notes", query: ["source": "library"]) {
                let prefs = app.user?.subjects ?? []
                let allNotes = notesResp["notes"].list.map { Note($0) }.filter { note in
                    guard note.hasPDF else { return false }
                    if prefs.isEmpty { return true }
                    guard let pref = prefs.first(where: { Syllabus.sameSubject($0.subject, note.subject) }) else { return false }
                    return !(pref.level.uppercased() == "SL" && note.isHLOnly)
                }
                for (idx, note) in allNotes.enumerated() {
                    if Task.isCancelled { return }
                    downloadStage = "Note PDFs \(idx + 1)/\(allNotes.count)..."
                    if !Offline.shared.hasNotePDF(note.id, expectedSHA256: note.pdfSHA256) {
                        if let pdf = try? await app.api.notePDF(id: note.id, expectedSHA256: note.pdfSHA256) {
                            downloadedBytes += pdf.count
                        }
                    }
                    downloadProgress = min(1.0, 0.65 + 0.35 * Double(idx + 1) / Double(max(1, allNotes.count)))
                }
            }
            if !Task.isCancelled {
                downloadProgress = 1.0
                let sizeLabel = ByteCountFormatter.string(fromByteCount: Int64(max(downloadedBytes, estTotal)), countStyle: .file)
                app.show("Offline pack ready (\(sizeLabel))")
            }
        }
    }

    private func formatBytes(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(max(0, bytes)), countStyle: .file)
    }

    private var sizeText: String {
        formatBytes(usage.bytes)
    }

    private func setReminders(_ on: Bool) {
        if !on {
            Reminders.turnOff()
            return
        }
        Task {
            let allowed = await Reminders.turnOn(at: reminderTime)
            if !allowed {
                remindersOn = false
                app.show("Notifications are off for Studylantern. Turn them on in the Settings app.")
            }
        }
    }

    private var offlineSection: some View {
        let estBytes = estimate?["total_bytes"].int ?? 0
        let estQs = estimate?["question_count"].int ?? 0
        let estPdfs = estimate?["pdf_count"].int ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            PPCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Saved on this \(PPDevice.noun)").font(PPFont.body(15)).foregroundStyle(c.ink)
                        Spacer()
                        Text(usage.notes == 0 ? sizeText : "\(usage.notes) notes · \(sizeText)")
                            .font(PPFont.body(14))
                            .foregroundStyle(c.muted)
                    }
                    if estBytes > 0 {
                        HStack {
                            Text("Estimated pack size").font(PPFont.body(14)).foregroundStyle(c.muted)
                            Spacer()
                            Text("\(formatBytes(estBytes)) (\(estQs) Qs · \(estPdfs) PDFs)")
                                .font(PPFont.mono(11.5))
                                .foregroundStyle(c.muted)
                        }
                    }
                    if downloadingAll {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(downloadStage).font(PPFont.body(13.5, .medium)).foregroundStyle(c.ink).lineLimit(1)
                                Spacer()
                                Text(downloadedBytes > 0 ? formatBytes(downloadedBytes) : "\(Int((downloadProgress * 100).rounded()))%")
                                    .font(PPFont.mono(11.5))
                                    .foregroundStyle(c.accent)
                            }
                            ProgressView(value: downloadProgress).tint(c.accent)
                            PPButton("Cancel download", kind: .secondary, icon: "xmark", expand: true) {
                                downloadTask?.cancel()
                            }
                        }
                    } else {
                        PPButton(estBytes > 0 ? "Download for offline (\(formatBytes(estBytes)))" : "Download for offline", kind: .primary, icon: "arrow.down.circle", expand: true) {
                            startOfflineDownload()
                        }
                    }
                    if pendingChanges > 0 {
                        HStack {
                            Text("Waiting to sync").font(PPFont.body(15)).foregroundStyle(c.ink)
                            Spacer()
                            Text("\(pendingChanges) changes").font(PPFont.body(14)).foregroundStyle(c.warn)
                        }
                        PPButton("Sync now", icon: "arrow.triangle.2.circlepath", expand: true) {
                            Task {
                                await app.api.flushOutbox(force: true)
                                refreshUsage()
                                app.show(Offline.shared.pending.isEmpty ? "Everything is synced" : "Still offline. It will sync when you're connected.")
                            }
                        }
                    }
                    if failedChanges > 0 {
                        HStack {
                            Text("Couldn't sync").font(PPFont.body(15)).foregroundStyle(c.ink)
                            Spacer()
                            Text("\(failedChanges) changes").font(PPFont.body(14)).foregroundStyle(c.warn)
                        }
                        PPButton("Retry", icon: "arrow.clockwise", expand: true) {
                            Task {
                                Offline.shared.retryDeadLetters()
                                await app.api.flushOutbox(force: true)
                                refreshUsage()
                                app.show(Offline.shared.pending.isEmpty ? "Everything is synced" : "Some changes still couldn't sync.")
                            }
                        }
                    }
                    Text("Download questions, diagrams, flashcards, and notes for your subjects. Offline attempts sync automatically when you reconnect.")
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if usage.bytes > 0 && !downloadingAll {
                        PPButton("Remove downloads", kind: .danger, icon: "trash", expand: true) { confirmRemove = true }
                    }
                }
            }
        }
    }

    private func saveName() async {
        let name = displayName.trimmingCharacters(in: .whitespaces)
        if name.isEmpty || savingName { return }
        savingName = true
        do {
            let d = try await app.api.patch("/api/auth/profile", ["display_name": name])
            if d["user"].exists {
                app.applyUser(User(d["user"]))
            } else {
                await app.refreshMe()
            }
            app.show("Name saved")
        } catch {
            app.show(error.localizedDescription)
        }
        savingName = false
    }
}

// MARK: Subjects

/// Pick the subjects you take and their level, then your language courses: cards with each subject's banner,
/// as on the website.
struct SubjectsEditor: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.dismiss) private var dismiss
    @State private var choices: [String] = []
    @State private var levels: [String: String] = [:]
    @State private var languages: [LangCourse] = []
    @State private var find = ""
    @State private var loading = true
    @State private var saving = false

    private let families: [(String, Set<String>)] = [
        ("Sciences", ["physics", "chemistry", "biology", "sehs", "cs", "ess"]),
        ("Mathematics", ["math"]),
        ("Individuals and societies", ["economics", "business", "politics", "psychology", "history", "geography", "humanities"]),
        ("The arts", ["music", "arts"]),
    ]

    private var shown: [String] {
        let q = find.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? choices : choices.filter { Syllabus.shortSubject($0).lowercased().contains(q) }
    }

    private var shownLanguages: [String] {
        let q = find.trimmingCharacters(in: .whitespaces).lowercased()
        return LangData.names.filter { q.isEmpty || $0.lowercased().contains(q) }
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: layout.wide ? 3 : 2)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("What Questions, Notes, Cards and Today show you").font(PPFont.body(15)).foregroundStyle(c.muted)
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(c.muted)
                        TextField("Find a subject", text: $find).autocorrectionDisabled().submitLabel(.search)
                    }
                    .ppField(c)
                    if loading {
                        LoadingView()
                    } else if choices.isEmpty {
                        MessageView(title: "Couldn't load subjects", message: "Check your connection and try again.", actionLabel: "Try again") {
                            Task { await load() }
                        }
                    } else {
                        ForEach(families, id: \.0) { family in
                            let list = shown.filter { family.1.contains(BannerArt.key(for: $0)) }
                            if !list.isEmpty { section(family.0, list) }
                        }
                        let known = families.reduce(into: Set<String>()) { $0.formUnion($1.1) }
                        let rest = shown.filter { !known.contains(BannerArt.key(for: $0)) }
                        if !rest.isEmpty { section("Other IB subjects", rest) }
                    }
                    if !loading && !shownLanguages.isEmpty {
                        V5Caption(text: "Languages · Group 1 and 2").padding(.top, 6)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(shownLanguages, id: \.self) { languageCard($0) }
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(ThemeBackdrop())
            .navigationTitle("Subjects")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
            }
        }
        .task { await load() }
    }

    private var footer: some View {
        let hl = levels.values.filter { $0 == "HL" }.count
        return HStack(spacing: 10) {
            (Text("\(levels.count) subject\(levels.count == 1 ? "" : "s")").font(PPFont.body(14.5, .semibold))
                + Text(" · \(hl) HL, \(levels.count - hl) SL\(languages.isEmpty ? "" : " · \(languages.count) language\(languages.count == 1 ? "" : "s")")").font(PPFont.body(14)))
                .foregroundStyle(c.ink)
                .lineLimit(2)
            Spacer(minLength: 4)
            PPButton("Save subjects", kind: .primary, busy: saving) { Task { await save() } }
                .disabled(saving || loading || choices.isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(c.paper.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
    }

    private func section(_ title: String, _ list: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            V5Caption(text: title)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(list, id: \.self) { card($0) }
            }
        }
    }

    private func card(_ name: String) -> some View {
        let on = levels[name] != nil
        return VStack(spacing: 0) {
            Button { levels[name] = on ? nil : "HL" } label: {
                VStack(alignment: .leading, spacing: 0) {
                    SubjectBanner(subject: name, height: 56, fadeTo: c.paper)
                        .opacity(on ? 1 : 0.6)
                        .overlay(alignment: .topTrailing) { tick(on) }
                    HStack(spacing: 8) {
                        SubjectIcon(subject: name, size: 17).foregroundStyle(BannerArt.tone(name, dark: c.dark))
                        Text(Syllabus.shortSubject(name)).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 46)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("\(Syllabus.shortSubject(name)), \(on ? "selected" : "not selected")")
            if on {
                Segmented(options: [("HL", "HL"), ("SL", "SL")], value: Binding(get: { levels[name] ?? "HL" }, set: { levels[name] = $0 }))
                    .padding([.horizontal, .bottom], 10)
            }
        }
        .modifier(PickedCard(on: on))
    }

    private func tick(_ on: Bool) -> some View {
        ZStack {
            Circle().fill(on ? c.primary : c.paper.opacity(0.75)).frame(width: 24, height: 24)
            if on { Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(c.onPrimary) }
        }
        .padding(7)
    }

    /// A language card opens a menu with the courses it can be taken as.
    private func languageCard(_ name: String) -> some View {
        let mine = languages.filter { $0.language == name }
        let on = !mine.isEmpty
        return Menu {
            ForEach(LangCourse.kinds, id: \.0) { kind in
                Section(kind.1) {
                    ForEach(kind.0 == "abinitio" ? ["SL"] : ["SL", "HL"], id: \.self) { lv in
                        let course = LangCourse(course: kind.0, language: name, level: lv)
                        Button {
                            languages.removeAll { $0.course == kind.0 && $0.language == name }
                            languages.append(course)
                        } label: {
                            if languages.contains(course) { Label(lv, systemImage: "checkmark") } else { Text(lv) }
                        }
                    }
                }
            }
            if on {
                Button("Remove \(name)", role: .destructive) { languages.removeAll { $0.language == name } }
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                LanguageBanner(language: name, group: mine.first.map { $0.isA ? "a" : "b" } ?? "n", height: 56)
                    .opacity(on ? 1 : 0.6)
                    .overlay(alignment: .topTrailing) { tick(on) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                    Text(on ? mine.map { "\($0.short) \($0.level)" }.joined(separator: ", ") : "Group 1 or 2").font(PPFont.body(13)).foregroundStyle(c.muted).lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(PickedCard(on: on))
        }
        .accessibilityLabel("\(name), \(on ? mine.map { "\($0.short) \($0.level)" }.joined(separator: ", ") : "not selected")")
    }

    private func load() async {
        loading = true
        var rawNames: [String] = []
        if let d = try? await app.api.get("/api/bootstrap") {
            rawNames = d["subject_choices"].strings
            if rawNames.isEmpty {
                rawNames = d["facets"]["subjects"].list.map { $0["name"].string }.filter { !$0.isEmpty }
            }
        }
        let userSubjects = app.user?.subjects ?? []
        for s in userSubjects { rawNames.append(s.subject) }
        let deduped = Syllabus.deduplicatedSubjects(rawNames).sorted { Syllabus.shortSubject($0) < Syllabus.shortSubject($1) }
        var picked: [String: String] = [:]
        for s in userSubjects {
            if let canonical = deduped.first(where: { Syllabus.sameSubject($0, s.subject) }) {
                let lv = s.level.isEmpty ? "HL" : s.level
                // If both HL and SL legacy duplicates existed, prefer HL.
                if picked[canonical] != "HL" { picked[canonical] = lv }
            }
        }
        levels = picked
        languages = LangCourse.list(app.user)
        choices = deduped
        loading = false
    }

    private func save() async {
        if saving { return }
        saving = true
        let payload: [[String: Any]] = choices.compactMap { name in
            guard let level = levels[name] else { return nil }
            return ["subject": name, "level": level]
        }
        do {
            let d = try await app.api.patch("/api/auth/subjects", ["subjects": payload])
            if d["user"].exists {
                app.applyUser(User(d["user"]))
            } else {
                await app.refreshMe()
            }
            if languages != LangCourse.list(app.user) {
                let r = try await app.api.patch("/api/auth/profile", ["ui_prefs": ["lang_courses": languages.map { $0.payload }]])
                if r["user"].exists { app.applyUser(User(r["user"])) } else { await app.refreshMe() }
            }
            app.show("Subjects saved")
            dismiss()
        } catch {
            app.show(error.localizedDescription)
        }
        saving = false
    }
}

/// A white card that gets a dark edge once picked.
private struct PickedCard: ViewModifier {
    @Environment(\.pp) private var c
    let on: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content
            .background(c.paper)
            .clipShape(shape)
            .overlay(shape.strokeBorder(on ? c.primary : c.line, lineWidth: on ? 2 : 1))
    }
}

// MARK: Study Plan

/// Configure daily study minutes, pace, curriculum mode, and per-subject exam dates.
struct StudyPlanSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss

    @State private var enabled = true
    @State private var dailyMinutes = 45
    @State private var pace = "steady"
    @State private var curriculumMode = "ib"
    @State private var examDates: [String: Date] = [:]
    @State private var loading = true
    @State private var saving = false

    private var subjects: [String] {
        Syllabus.deduplicatedSubjects(app.user?.subjects.map { $0.subject } ?? [])
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if loading {
                        LoadingView()
                    } else {
                        PPCard {
                            VStack(alignment: .leading, spacing: 14) {
                                Toggle(isOn: $enabled) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("Daily study plan").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                                        Text("Schedules topics each day before your exams").font(PPFont.body(12.5)).foregroundStyle(c.muted)
                                    }
                                }
                                .tint(c.accent)
                                if enabled {
                                    Stepper(value: $dailyMinutes, in: 15...240, step: 15) {
                                        Text("Daily target: \(dailyMinutes) min").font(PPFont.body(15)).foregroundStyle(c.ink)
                                    }
                                    VStack(alignment: .leading, spacing: 6) {
                                        MonoLabel("Pace")
                                        Segmented(options: [("steady", "Steady"), ("intensive", "Intensive")], value: $pace)
                                    }
                                    VStack(alignment: .leading, spacing: 6) {
                                        MonoLabel("Exam schedule")
                                        Segmented(options: [("ib", "IB Exams"), ("meb_ib", "School Mocks")], value: $curriculumMode)
                                    }
                                }
                            }
                        }
                        if enabled && !subjects.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                MonoLabel("Exam dates")
                                PPCard(padding: 0) {
                                    VStack(spacing: 0) {
                                        ForEach(Array(subjects.enumerated()), id: \.element) { index, subj in
                                            examDateRow(subj, first: index == 0)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Study plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving" : "Save") { Task { await save() } }
                        .disabled(saving || loading)
                }
            }
        }
        .task { await load() }
    }

    private func examDateRow(_ subj: String, first: Bool) -> some View {
        let hasDate = examDates[subj] != nil
        return HStack(spacing: 10) {
            Text(Syllabus.shortSubject(subj))
                .font(PPFont.body(15, .medium))
                .foregroundStyle(c.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            if hasDate {
                DatePicker("", selection: Binding(
                    get: { examDates[subj] ?? Date() },
                    set: { examDates[subj] = $0 }
                ), displayedComponents: .date)
                .labelsHidden()
                Button {
                    examDates[subj] = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(c.muted)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear exam date for \(Syllabus.shortSubject(subj))")
            } else {
                Button("Set date") {
                    examDates[subj] = Calendar.current.date(byAdding: .day, value: 90, to: Date()) ?? Date()
                }
                .font(PPFont.body(14, .semibold))
                .foregroundStyle(c.accent)
                .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(c.line).frame(height: 1) }
        }
    }

    private func load() async {
        loading = true
        let tz = TimeZone.current.secondsFromGMT() / 60
        if let p = try? await app.api.get("/api/study-plan", query: ["tz_offset": "\(tz)"]) {
            if p["enabled"].exists { enabled = p["enabled"].bool }
            let mins = p["effective_daily_minutes"].int(p["daily_minutes"].int(45))
            if mins >= 15 { dailyMinutes = min(240, max(15, (mins / 15) * 15)) }
            let m = p["mode"].string.lowercased()
            if m == "intensive" || m == "steady" { pace = m } else if m == "balanced" { pace = "steady" }
            let cm = p["curriculum_mode"].string.lowercased()
            if cm == "meb_ib" || cm == "mocks" || cm == "ib_mocks" { curriculumMode = "meb_ib" }
            var loadedDates: [String: Date] = [:]
            for item in p["exam_calendar"].list {
                let s = item["subject"].string
                let ds = item["exam_date"].string
                if let d = Dates.parse(ds),
                   let matched = subjects.first(where: { Syllabus.sameSubject($0, s) }) {
                    loadedDates[matched] = d
                }
            }
            examDates = loadedDates
        }
        loading = false
    }

    private func save() async {
        if saving { return }
        saving = true
        var datesDict: [String: Any] = [:]
        for subj in subjects {
            if let d = examDates[subj] {
                datesDict[subj] = StudyPlanSheet.dayFormatter.string(from: d)
            } else {
                datesDict[subj] = ""
            }
        }
        let tz = TimeZone.current.secondsFromGMT() / 60
        let body: [String: Any] = [
            "enabled": enabled,
            "daily_minutes": dailyMinutes,
            "mode": pace,
            "curriculum_mode": curriculumMode,
            "exam_dates": datesDict,
            "tz_offset": tz,
        ]
        do {
            _ = try await app.api.put("/api/study-plan/config", body)
            app.show("Study plan updated")
            dismiss()
        } catch {
            app.show(error.localizedDescription)
        }
        saving = false
    }
}
