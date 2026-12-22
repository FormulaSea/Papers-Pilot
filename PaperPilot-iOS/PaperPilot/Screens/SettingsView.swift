import SwiftUI
import UIKit

/// Named anchor sections inside `SettingsView` for deep-linking from `YouView`.
enum SettingsSection: String, Identifiable {
    case appearance, study, offline, account
    var id: String { rawValue }
}

/// Settings: Appearance, Study, Account.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var initialSection: SettingsSection? = nil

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
        ScrollViewReader { proxy in
            PageScroll {
                VStack(alignment: .leading, spacing: 22) {
                    appearance.id(SettingsSection.appearance.rawValue)
                    study.id(SettingsSection.study.rawValue)
                    offlineSection.id(SettingsSection.offline.rawValue)
                    account.id(SettingsSection.account.rawValue)
                    about
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .ppContentWidth(wide: 760)
            }
            .onAppear {
                displayName = app.user?.displayName ?? ""
                refreshUsage()
                if estimate == nil { Task { await loadEstimate() } }
                if let target = initialSection {
                    DispatchQueue.main.async {
                        PPMotion.with(PPMotion.medium, reduced: reduceMotion) {
                            proxy.scrollTo(target.rawValue, anchor: .top)
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .ppPage(c)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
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
        .confirmationDialog("Sign out of Studylantern?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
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

    // MARK: Appearance

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHead("Appearance")
            PPCard {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        MonoLabel("Theme")
                        HStack(spacing: 8) {
                            ForEach(PPTheme.allCases) { theme in
                                themeTile(theme)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        MonoLabel("Accent colour")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(Accents.options(for: app.theme)) { option in
                                accentDot(option)
                            }
                        }
                    }
                    Text("Your theme follows you to the website.")
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                }
            }
        }
    }

    private func themeTile(_ theme: PPTheme) -> some View {
        let p = Palette.build(theme, accent: Accents.option(for: theme, id: app.accentIDs[theme.rawValue]).color)
        let on = app.theme == theme
        return Button {
            PPMotion.with(PPMotion.medium, reduced: reduceMotion) { app.setTheme(theme) }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.bg)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(p.paper)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(p.line, lineWidth: 1))
                        .padding(7)
                    Circle().fill(p.accent).frame(width: 12, height: 12).padding(11)
                }
                .frame(height: 52)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(on ? c.accent : c.line2, lineWidth: on ? 2.5 : 1))
                Text(theme.label)
                    .font(PPFont.body(12.5, on ? .semibold : .regular))
                    .foregroundStyle(on ? c.ink : c.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(theme.label) theme")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func accentDot(_ option: AccentOption) -> some View {
        let on = app.accentID == option.id
        return Button {
            app.setAccent(option.id)
        } label: {
            ZStack {
                Circle().fill(option.color).frame(width: 30, height: 30)
                if on {
                    Circle().strokeBorder(c.ink, lineWidth: 2).frame(width: 40, height: 40)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(option.label) accent")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Study

    private var study: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHead("Study")
            PPCard(padding: 0) {
                Button {
                    showSubjects = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "books.vertical").font(.body).foregroundStyle(c.ink).frame(width: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Subjects").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                            Text(subjectSummary).font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(c.muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 60)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
            PPCard(padding: 0) {
                Button {
                    showStudyPlan = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "calendar.badge.clock").font(.body).foregroundStyle(c.ink).frame(width: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Study plan").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                            Text("Daily minutes, pace, and exam dates").font(PPFont.body(12.5)).foregroundStyle(c.muted)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(c.muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(minHeight: 60)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
            PPCard {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: $remindersOn) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Daily reminder").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                            Text("One nudge a day with what's due").font(PPFont.body(12.5)).foregroundStyle(c.muted)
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
            }
            PPCard(padding: 0) {
                Button {
                    app.showTour = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "map").font(.body).foregroundStyle(c.ink).frame(width: 28)
                        Text("Tour").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(c.muted)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
    }

    private var subjectSummary: String {
        let list = app.user?.subjects ?? []
        if list.isEmpty { return "Pick the subjects you take" }
        return list.map { Syllabus.shortSubject($0.subject) + ($0.level.isEmpty ? "" : " \($0.level)") }.joined(separator: ", ")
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
            SectionHead("Offline")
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

    // MARK: Account

    private var account: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHead("Account")
            PPCard {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        MonoLabel("Name")
                        HStack(spacing: 10) {
                            TextField("Your name", text: $displayName)
                                .textContentType(.name)
                                .submitLabel(.done)
                                .ppField(c)
                            if displayName.trimmingCharacters(in: .whitespaces) != (app.user?.displayName ?? "") {
                                PPButton("Save", busy: savingName, height: 50) {
                                    Task { await saveName() }
                                }
                            }
                        }
                    }
                    HStack {
                        Text("Username").font(PPFont.body(15)).foregroundStyle(c.ink)
                        Spacer()
                        Text(app.user?.username ?? "").font(PPFont.body(15)).foregroundStyle(c.muted)
                    }
                    HStack(spacing: 10) {
                        PPButton("Password", icon: "lock.rotation", expand: true) { showPassword = true }
                        PPButton("Recovery key", icon: "key", expand: true) { showRecovery = true }
                    }
                    PPButton("Sign out", kind: .danger, icon: "rectangle.portrait.and.arrow.right", expand: true, busy: signingOut, height: 48) {
                        confirmSignOut = true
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

    // MARK: About

    private var about: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHead("About")
            PPCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Version").font(PPFont.body(15)).foregroundStyle(c.ink)
                        Spacer()
                        Text(version).font(PPFont.mono(12)).foregroundStyle(c.muted)
                    }
                    if let url = URL(string: API.server) {
                        Link(destination: url) {
                            HStack {
                                Text("Open the website").font(PPFont.body(15)).foregroundStyle(c.ink)
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(c.muted)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                    Text("Maths is typeset with KaTeX (MIT licence).")
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                }
            }
        }
    }
}

// MARK: Subjects

/// Pick the subjects you take and their level.
struct SubjectsEditor: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss

    @State private var choices: [String] = []
    @State private var levels: [String: String] = [:]
    @State private var loading = true
    @State private var saving = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Questions, notes and your plan follow these.")
                        .font(PPFont.body(14))
                        .foregroundStyle(c.muted)
                    if loading {
                        LoadingView()
                    } else if choices.isEmpty {
                        MessageView(title: "Couldn't load subjects", message: "Check your connection and try again.", actionLabel: "Try again") {
                            Task { await load() }
                        }
                    } else {
                        PPCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(choices.enumerated()), id: \.element) { index, name in
                                    row(name, first: index == 0)
                                }
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Your subjects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving" : "Save") { Task { await save() } }
                        .disabled(saving || loading || choices.isEmpty)
                }
            }
        }
        .task { await load() }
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
        choices = deduped
        loading = false
    }

    private func row(_ name: String, first: Bool) -> some View {
        let on = levels[name] != nil
        return HStack(spacing: 10) {
            Button {
                if on {
                    levels[name] = nil
                } else {
                    levels[name] = "HL"
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(on ? c.accent : c.line2)
                    Text(Syllabus.shortSubject(name))
                        .font(PPFont.body(15, on ? .semibold : .regular))
                        .foregroundStyle(c.ink)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("\(Syllabus.shortSubject(name)), \(on ? "selected" : "not selected")")
            if on {
                Segmented(options: [("SL", "SL"), ("HL", "HL")], value: Binding(
                    get: { levels[name] ?? "HL" },
                    set: { levels[name] = $0 }
                ))
                .frame(width: 112)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(c.line).frame(height: 1) }
        }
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
            app.show("Subjects saved")
            dismiss()
        } catch {
            app.show(error.localizedDescription)
        }
        saving = false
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
