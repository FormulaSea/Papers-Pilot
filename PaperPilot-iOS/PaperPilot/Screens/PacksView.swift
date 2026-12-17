import SwiftUI

/// Practice packs: build one from filters, work through it, and keep it for later.
struct PacksView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    let open: (PagerRoute) -> Void

    @State private var saved: [Pack] = []
    @State private var facetSubjects: [String] = []
    @State private var subject = ""
    @State private var status = ""
    @State private var count = 10
    @State private var matching: Int?
    @State private var previewGen = 0
    @State private var previewTask: Task<Void, Never>?
    @State private var filling = false
    @State private var saving = false
    @State private var name = ""
    @State private var loadingSaved = true
    @State private var deleteTarget: Pack?
    @State private var confirmDelete = false
    @State private var confirmClear = false
    @State private var workingSpace = true
    @State private var withMarkscheme = true
    @State private var makingPDF = false
    @State private var pdf: Data?
    @State private var showPDF = false

    private var subjectNames: [String] {
        let mine = app.user?.subjects.map { $0.subject } ?? []
        return Syllabus.deduplicatedSubjects(mine.isEmpty ? facetSubjects : mine)
    }

    private var packMarks: Int { app.packItems.reduce(0) { $0 + $1.marks } }

    var body: some View {
        PageScroll {
            PPColumns(rightWidth: layout.extraWide ? 420 : nil) {
                if !app.packItems.isEmpty { current }
                builder.id("builder")
            } right: {
                savedList.id("saved")
                Text("Packs you save here also show up on the website.")
                    .font(PPFont.body(13))
                    .foregroundStyle(c.muted)
            }
            .padding(.horizontal, layout.gutter)
            .padding(.bottom, 24)
            .ppContentWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await load() }
        .task {
            await load()
            await preview()
            if app.api.demo && Launch.screen == "packpdf" && pdf == nil { await makePDF() }
        }
        .navigationDestination(isPresented: $showPDF) {
            if let data = pdf {
                PackPDFView(title: packTitle, data: data)
            }
        }
        .onChange(of: app.practiceTab) { _ in showPDF = false }
        .onReceive(NotificationCenter.default.publisher(for: .ppTabReselected)) { n in
            if (n.object as? Int) == 1 { showPDF = false }
        }
        .confirmationDialog("Delete this saved pack?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let p = deleteTarget { Task { await delete(p) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The questions stay in the bank.")
        }
        .confirmationDialog("Clear the pack you're building?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear pack", role: .destructive) { app.setPack([]) }
            Button("Cancel", role: .cancel) {}
        }
        .onDisappear {
            previewTask?.cancel()
            previewTask = nil
        }
    }

    // MARK: Data

    private func load() async {
        if let d = try? await app.api.get("/api/bootstrap") {
            saved = d["packs"].list.map { Pack($0) }
            facetSubjects = d["facets"]["subjects"].list.map { $0["name"].string }.filter { !$0.isEmpty }
        }
        loadingSaved = false
        await app.pullPackDraft()
    }

    private func requestBody() -> [String: Any] {
        let useMine = subject.isEmpty && app.hasSubjects
        return [
            "subject": useMine ? "" : subject,
            "my_subjects_only": useMine,
            "topic": "",
            "topics": [String](),
            "paper": "",
            "level": "",
            "difficulty": "",
            "year_min": NSNull(),
            "year_max": NSNull(),
            "marks_min": NSNull(),
            "marks_max": NSNull(),
            "status": status,
            "extension_filter": "",
            "max_marks": 0,
            "max_questions": count,
            "fill_all": false,
            "exclude_ids": [Int](),
            "randomize": true,
        ]
    }

    private func preview() async {
        previewGen += 1
        let myGen = previewGen
        guard let d = try? await app.api.post("/api/packs/autofill-preview", requestBody()) else {
            if myGen == previewGen && !Task.isCancelled { matching = nil }
            return
        }
        guard myGen == previewGen && !Task.isCancelled else { return }
        matching = d["matched_count"].int(d["total_matching"].int)
    }

    private func refreshPreview() {
        previewTask?.cancel()
        previewTask = Task { await preview() }
    }

    private func build() async {
        if filling { return }
        filling = true
        do {
            let d = try await app.api.post("/api/packs/autofill", requestBody())
            let found = d["questions"].list.map { Question($0) }
            if found.isEmpty {
                app.show("No questions match. Try fewer filters.")
            } else {
                app.setPack(found)
                app.show("Pack ready: \(found.count) questions")
            }
        } catch {
            app.show(error.localizedDescription)
        }
        filling = false
    }

    private func save() async {
        if saving || app.packItems.isEmpty { return }
        saving = true
        let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Practice pack" : name.trimmingCharacters(in: .whitespaces)
        let meta: [String: Any] = [
            "pack_title": title,
            "pack_subtitle": "Past-Paper Practice Pack",
            "subject_header": subject.isEmpty ? (app.packItems.first?.subject ?? "IB Practice Pack") : subject,
        ]
        let body: [String: Any] = [
            "name": title,
            "question_ids": app.packItems.map { $0.id },
            "meta": meta,
        ]
        do {
            let d = try await app.api.post("/api/packs/save", body)
            if d["packs"].exists { saved = d["packs"].list.map { Pack($0) } }
            app.setOnboarding(["pack": true])
            app.show("Saved \"\(title)\"")
        } catch {
            app.show(error.localizedDescription)
        }
        saving = false
    }

    private func openSaved(_ pack: Pack) async {
        do {
            let d = try await app.api.get("/api/packs/\(pack.id)")
            let found = d["questions"].list.map { Question($0) }
            if found.isEmpty {
                app.show("This pack has no questions.")
                return
            }
            app.setPack(found)
            name = pack.name
            app.show("Opened \"\(pack.name)\"")
        } catch {
            app.show(error.localizedDescription)
        }
    }

    private func delete(_ pack: Pack) async {
        do {
            let d = try await app.api.delete("/api/packs/\(pack.id)")
            if d["packs"].exists {
                saved = d["packs"].list.map { Pack($0) }
            } else {
                saved.removeAll(where: { $0.id == pack.id })
            }
        } catch {
            app.show(error.localizedDescription)
        }
    }

    private var packTitle: String {
        let typed = name.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? "Practice pack" : typed
    }

    private func makePDF() async {
        if makingPDF || app.packItems.isEmpty { return }
        makingPDF = true
        var options = PackPDFOptions()
        options.title = packTitle
        options.student = app.user?.name ?? ""
        options.workingSpace = workingSpace
        options.markscheme = withMarkscheme
        do {
            let builder = PackPDFBuilder()
            pdf = try await builder.build(questions: app.packItems, options: options)
            showPDF = true
            app.setOnboarding(["pack": true])
        } catch {
            app.show(error.localizedDescription)
        }
        makingPDF = false
    }

    // MARK: Current pack

    private var current: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHead("Your pack", actionLabel: "Clear") { confirmClear = true }
            PPCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Image(systemName: "tray.full")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(c.ink)
                            .frame(width: 40, height: 40)
                            .background(c.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(app.packItems.count) questions").font(PPFont.display(18, .semibold)).foregroundStyle(c.ink)
                            Text("\(packMarks) marks · about \(max(1, packMarks * 3 / 2)) min").font(PPFont.body(13)).foregroundStyle(c.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    ForEach(app.packItems.prefix(6)) { q in
                        packRow(q)
                    }
                    if app.packItems.count > 6 {
                        Text("and \(app.packItems.count - 6) more")
                            .font(PPFont.body(13))
                            .foregroundStyle(c.muted)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
                    }
                }
            }
            HStack(spacing: 10) {
                PPButton("Start", kind: .primary, icon: "play.fill", expand: true, height: 48) {
                    open(PagerRoute(title: "Pack", questions: app.packItems, start: 0, timed: false))
                }
                PPButton("Timed", icon: "timer", expand: true, height: 48) {
                    open(PagerRoute(title: "Timed pack", questions: app.packItems, start: 0, timed: true))
                }
            }
            HStack(spacing: 10) {
                TextField("Name this pack", text: $name)
                    .submitLabel(.done)
                    .ppField(c)
                PPButton("Save", icon: "square.and.arrow.down", busy: saving, height: 50) {
                    Task { await save() }
                }
            }
            PPCard {
                VStack(alignment: .leading, spacing: 10) {
                    MonoLabel("Print or share")
                    Toggle(isOn: $workingSpace) {
                        Text("Leave space for working").font(PPFont.body(15)).foregroundStyle(c.ink)
                    }
                    .tint(c.accent)
                    Toggle(isOn: $withMarkscheme) {
                        Text("Markscheme at the end").font(PPFont.body(15)).foregroundStyle(c.ink)
                    }
                    .tint(c.accent)
                    PPButton(makingPDF ? "Making the PDF" : "Make PDF", icon: "doc.richtext", expand: true, busy: makingPDF, height: 48) {
                        Task { await makePDF() }
                    }
                }
            }
        }
    }

    private func packRow(_ q: Question) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Syllabus.title(q.topic).isEmpty ? Syllabus.shortSubject(q.subject) : Syllabus.title(q.topic))
                    .font(PPFont.body(14, .medium))
                    .foregroundStyle(c.ink)
                    .lineLimit(1)
                Text("\(q.sourceLine)\(q.marks > 0 ? " · \(q.marks) marks" : "")")
                    .font(PPFont.body(12.5))
                    .foregroundStyle(c.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                app.removeFromPack(q)
            } label: {
                Image(systemName: "minus.circle")
                    .font(.title3)
                    .foregroundStyle(c.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove from pack")
        }
        .padding(.leading, 14)
        .padding(.trailing, 2)
        .frame(minHeight: 52)
        .overlay(alignment: .top) { Rectangle().fill(c.line).frame(height: 1) }
    }

    // MARK: Builder

    private var builder: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHead("Build a pack")
            PPCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Subject").font(PPFont.body(15)).foregroundStyle(c.ink)
                        Spacer()
                        Menu {
                            Button("All my subjects") {
                                subject = ""
                                refreshPreview()
                            }
                            ForEach(subjectNames, id: \.self) { item in
                                Button(Syllabus.shortSubject(item)) {
                                    subject = item
                                    refreshPreview()
                                }
                            }
                        } label: {
                            ChipLabel(title: subject.isEmpty ? "All my subjects" : Syllabus.shortSubject(subject), icon: "chevron.down", selected: false)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Which questions").font(PPFont.body(15)).foregroundStyle(c.ink)
                        Segmented(options: [("", "Any"), ("unseen", "New"), ("mistakes", "Mistakes")], value: $status)
                    }
                    Stepper(value: $count, in: 5...40, step: 5) {
                        Text("\(count) questions").font(PPFont.body(15)).foregroundStyle(c.ink)
                    }
                    if let n = matching {
                        Text(n == 0 ? "Nothing matches these filters." : "\(n) questions match.")
                            .font(PPFont.body(13))
                            .foregroundStyle(c.muted)
                    }
                    PPButton(app.packItems.isEmpty ? "Build pack" : "Build a new pack", kind: app.packItems.isEmpty ? .primary : .secondary, icon: "wand.and.stars", expand: true, busy: filling, height: 48) {
                        Task { await build() }
                    }
                }
            }
        }
        .onChange(of: status) { _ in refreshPreview() }
    }

    // MARK: Saved

    @ViewBuilder
    private var savedList: some View {
        SectionHead("Saved packs")
        if loadingSaved {
            LoadingView()
        } else if saved.isEmpty {
            Text("Packs you save appear here and on the website.")
                .font(PPFont.body(14))
                .foregroundStyle(c.muted)
        } else {
            PPCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(saved.enumerated()), id: \.element.id) { index, pack in
                        savedRow(pack, first: index == 0)
                    }
                }
            }
        }
    }

    private func savedRow(_ pack: Pack, first: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await openSaved(pack) }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pack.name).font(PPFont.body(15, .semibold)).foregroundStyle(c.ink).lineLimit(1)
                        Text("\(pack.count) questions\(pack.marks > 0 ? " · \(pack.marks) marks" : "")")
                            .font(PPFont.body(12.5))
                            .foregroundStyle(c.muted)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("\(pack.name), \(pack.count) questions. Open.")
            Menu {
                Button("Open") { Task { await openSaved(pack) } }
                Button("Delete", role: .destructive) {
                    deleteTarget = pack
                    confirmDelete = true
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body)
                    .foregroundStyle(c.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More for \(pack.name)")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 60)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(c.line).frame(height: 1) }
        }
    }
}
