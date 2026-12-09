import SwiftUI

/// Settings: Appearance, Study, Account.
struct SettingsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c

    @State private var showSubjects = false
    @State private var confirmSignOut = false
    @State private var displayName = ""
    @State private var savingName = false
    @State private var signingOut = false
    @State private var remindersOn = Reminders.isOn
    @State private var reminderTime = Reminders.time
    @State private var usage: (bytes: Int, notes: Int) = (0, 0)
    @State private var pendingChanges = 0
    @State private var showPassword = false
    @State private var showRecovery = false
    @State private var confirmRemove = false

    private var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 22) {
                appearance
                study.id("study")
                offlineSection.id("offline")
                account.id("account")
                about
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .ppPage(c)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            displayName = app.user?.displayName ?? ""
            refreshUsage()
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
                Offline.shared.removeDownloads()
                refreshUsage()
                app.show("Downloads removed")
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
        .confirmationDialog("Sign out of PaperPilot?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) {
                signingOut = true
                Task { await app.signOut() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingChanges > 0
                ? "\(pendingChanges) changes made offline haven't synced yet and will be lost. Downloads on this phone are removed too."
                : "Downloads on this phone are removed. Your progress stays in your account.")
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
                        HStack(spacing: 6) {
                            ForEach(Accents.options(for: app.theme)) { option in
                                accentDot(option)
                            }
                            Spacer(minLength: 0)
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
            withAnimation(.easeOut(duration: 0.2)) { app.setTheme(theme) }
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
            .frame(width: 46, height: 46)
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
                        Image(systemName: "books.vertical").font(.system(size: 17)).foregroundStyle(c.ink).frame(width: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Subjects").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                            Text(subjectSummary).font(PPFont.body(12.5)).foregroundStyle(c.muted).lineLimit(2).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.muted)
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
                        Image(systemName: "map").font(.system(size: 17)).foregroundStyle(c.ink).frame(width: 28)
                        Text("Show the tour again").font(PPFont.body(15, .semibold)).foregroundStyle(c.ink)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.muted)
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
        usage = Offline.shared.usage()
        pendingChanges = Offline.shared.pending.count
    }

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(usage.bytes), countStyle: .file)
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
                app.show("Notifications are off for PaperPilot. Turn them on in the Settings app.")
            }
        }
    }

    private var offlineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHead("Offline")
            PPCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Saved on this phone").font(PPFont.body(15)).foregroundStyle(c.ink)
                        Spacer()
                        Text(usage.notes == 0 ? sizeText : "\(usage.notes) notes · \(sizeText)")
                            .font(PPFont.body(14))
                            .foregroundStyle(c.muted)
                    }
                    if pendingChanges > 0 {
                        HStack {
                            Text("Waiting to sync").font(PPFont.body(15)).foregroundStyle(c.ink)
                            Spacer()
                            Text("\(pendingChanges) changes").font(PPFont.body(14)).foregroundStyle(c.warn)
                        }
                        PPButton("Sync now", icon: "arrow.triangle.2.circlepath", expand: true) {
                            Task {
                                await app.api.flushOutbox()
                                refreshUsage()
                                app.show(pendingChanges == 0 ? "Everything is synced" : "Still offline. It will sync when you're connected.")
                            }
                        }
                    }
                    Text("Anything you've opened stays readable without a connection, and marking you do offline is sent when you're back online. Save whole subjects from the Notes tab.")
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if usage.bytes > 0 {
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
                        PPButton("Change password", icon: "lock.rotation", expand: true) { showPassword = true }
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
                                Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(c.muted)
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
        var picked: [String: String] = [:]
        for s in app.user?.subjects ?? [] {
            picked[s.subject] = s.level.isEmpty ? "HL" : s.level
        }
        levels = picked
        var names: [String] = []
        if let d = try? await app.api.get("/api/bootstrap") {
            names = d["subject_choices"].strings
            if names.isEmpty {
                names = d["facets"]["subjects"].list.map { $0["name"].string }.filter { !$0.isEmpty }
            }
        }
        for name in picked.keys where !names.contains(name) { names.append(name) }
        choices = names.sorted()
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
                        .font(.system(size: 22))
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
