import SwiftUI

/// The website's study plan calendar: a month with exam dates, the days you studied and the study days left, then
/// the chosen day: today's blocks, an exam, what you did, or how far the next exam is.
struct PlanCalendarView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.ppLayout) private var layout
    @Environment(\.dismiss) private var dismiss
    let onBlock: (J) -> Void
    @State private var plan: J
    @State private var days: [J]
    @State private var month = Calendar.current.startOfDay(for: Date())
    @State private var picked = Calendar.current.startOfDay(for: Date())
    @State private var showSettings = false

    init(plan: J, days: [J], onBlock: @escaping (J) -> Void) {
        _plan = State(initialValue: plan)
        _days = State(initialValue: days)
        self.onBlock = onBlock
    }

    private struct Exam: Identifiable {
        let id: Int
        let date: Date
        let subject: String
        let level: String
        let source: String
    }

    private var cal: Calendar { Calendar.current }
    private var today: Date { cal.startOfDay(for: Date()) }

    private var exams: [Exam] {
        plan["exam_calendar"].list.enumerated().compactMap { i, e in
            guard let d = Dates.parse(e["exam_date"].string) else { return nil }
            return Exam(id: i, date: cal.startOfDay(for: d), subject: e["subject"].string, level: e["level"].string, source: e["source"].string)
        }
        .sorted { $0.date < $1.date }
    }

    private var studied: [Date: Int] {
        var out: [Date: Int] = [:]
        for d in days { if let k = Dates.parse(d["date"].string) { out[cal.startOfDay(for: k)] = d["count"].int(d["attempts"].int) } }
        return out
    }

    private var minutes: Int { plan["effective_daily_minutes"].int(plan["daily_minutes_target"].int) }

    private static func format(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_GB")
        d.dateFormat = f
        return d
    }
    private static let monthName = format("MMMM yyyy")
    private static let dayName = format("EEEE d MMMM")
    private static let short = format("d MMM yyyy")

    private var first: Date { cal.date(from: cal.dateComponents([.year, .month], from: month)) ?? month }

    /// The month's days, with empty places before the first (weeks start on Monday).
    private var cells: [Date?] {
        let n = cal.range(of: .day, in: .month, for: first)?.count ?? 30
        let lead = (cal.component(.weekday, from: first) + 5) % 7
        return Array(repeating: nil, count: lead) + (0..<n).map { cal.date(byAdding: .day, value: $0, to: first) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                head
                if layout.wide {
                    HStack(alignment: .top, spacing: 24) {
                        grid.frame(maxWidth: .infinity)
                        day.frame(width: 320)
                    }
                } else {
                    grid
                    day
                }
            }
            .padding(layout.wide ? 28 : 18)
            .padding(.top, 6)
            .ppContentWidth(wide: 1000)
        }
        .background(ThemeBackdrop())
        .sheet(isPresented: $showSettings, onDismiss: { Task { await reload() } }) {
            StudyPlanSheet().environmentObject(app).environment(\.pp, c)
        }
    }

    private func reload() async {
        let tz = TimeZone.current.secondsFromGMT() / 60
        if let p = try? await app.api.get("/api/study-plan", query: ["tz_offset": "\(tz)"]) { plan = p }
    }

    private var head: some View {
        let next = exams.filter { $0.date >= today }
        let line = [next.isEmpty ? "No exam dates yet" : "\(next.count) exam\(next.count == 1 ? "" : "s")",
                    next.first.map { "first in \(Dates.daysUntil($0.date)) days" } ?? "", minutes > 0 ? "\(minutes) min a day" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Study plan").font(PPFont.display(24, .semibold)).foregroundStyle(c.ink).accessibilityAddTraits(.isHeader)
                Text(line).font(PPFont.body(14)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            PPButton("Plan settings", height: 42) { showSettings = true }
            V5IconButton(icon: "xmark", label: "Close the study plan", size: 42) { dismiss() }
        }
    }

    private func move(_ n: Int) {
        if let m = cal.date(byAdding: .month, value: n, to: first) { month = m }
    }

    private var grid: some View {
        let last = exams.last?.date
        let marks = studied
        let maxMonth = max(last ?? today, today)
        return VStack(spacing: 12) {
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .disabled(first <= (marks.keys.min() ?? today))
                    .accessibilityLabel("Previous month")
                Spacer()
                Text(Self.monthName.string(from: first)).font(PPFont.display(18, .semibold)).foregroundStyle(c.ink)
                Spacer()
                Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .disabled(cal.isDate(first, equalTo: maxMonth, toGranularity: .month) || first > maxMonth)
                    .accessibilityLabel("Next month")
                Button("Today") {
                    month = today
                    picked = today
                }
                .buttonStyle(LinkStyle(strong: false))
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(c.ink)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { d in
                    Text(d.uppercased()).font(PPFont.body(11, .semibold)).foregroundStyle(c.muted).lineLimit(1).minimumScaleFactor(0.7)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, d in
                    if let d = d { cell(d, exams: exams.filter { $0.date == d }, last: last, studied: marks[d] ?? 0) } else { Color.clear.frame(height: 50) }
                }
            }
            FlowLayout(spacing: 16, lineSpacing: 6) {
                legend("Exam") { RoundedRectangle(cornerRadius: 3).fill(c.accentSoft).overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(c.accent, lineWidth: 1)).frame(width: 13, height: 13) }
                legend("Study day") { Capsule().fill(c.accent.opacity(0.4)).frame(width: 14, height: 4) }
                legend("Studied") { Circle().fill(c.ok).frame(width: 8, height: 8) }
                legend("Today") { Circle().fill(c.primary).frame(width: 11, height: 11) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
        }
    }

    private func legend<Mark: View>(_ text: String, @ViewBuilder mark: () -> Mark) -> some View {
        HStack(spacing: 7) {
            mark()
            Text(text).font(PPFont.body(13)).foregroundStyle(c.muted)
        }
    }

    private func cell(_ d: Date, exams: [Exam], last: Date?, studied: Int) -> some View {
        let isToday = d == today, past = d < today
        let planned = !past && exams.isEmpty && last.map { d <= $0 } ?? false
        let on = d == picked
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button { picked = d } label: {
            VStack(spacing: 3) {
                Text("\(cal.component(.day, from: d))")
                    .font(PPFont.body(14, past ? .regular : .semibold))
                    .foregroundStyle(isToday ? c.onPrimary : (past ? c.muted : c.ink))
                    .frame(width: 25, height: 25)
                    .background { if isToday { Circle().fill(c.primary) } }
                Spacer(minLength: 0)
                if let e = exams.first {
                    SubjectIcon(subject: e.subject, size: 15).foregroundStyle(BannerArt.tone(e.subject, dark: c.dark))
                } else if planned {
                    Capsule().fill(c.accent.opacity(0.4)).frame(height: 4)
                } else if studied > 0 {
                    Circle().fill(c.ok).frame(width: 7, height: 7)
                }
            }
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50)
            .background(exams.isEmpty ? c.paper.opacity(past ? 0.4 : 1) : c.accentSoft, in: shape)
            .overlay(shape.strokeBorder(on ? c.primary : (exams.isEmpty ? c.line : c.accent), lineWidth: on ? 2 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel([Self.dayName.string(from: d), exams.isEmpty ? "" : "exam: " + exams.map { Syllabus.shortSubject($0.subject) }.joined(separator: ", "),
                             studied > 0 ? "\(studied) studied" : "", isToday ? "today" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: The chosen day

    private func kicker(_ t: String) -> some View { V5Caption(text: t).padding(.top, 4) }

    private var day: some View {
        let onDay = exams.filter { $0.date == picked }
        let upcoming = exams.filter { $0.date >= today }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(Self.dayName.string(from: picked)).font(PPFont.display(19, .semibold)).foregroundStyle(c.ink).lineLimit(1).minimumScaleFactor(0.8)
                if picked == today {
                    Text("Today").font(PPFont.body(12.5, .semibold)).foregroundStyle(c.onPrimary).padding(.horizontal, 9).padding(.vertical, 4).background(c.primary, in: Capsule())
                }
            }
            if !onDay.isEmpty {
                kicker(onDay.count == 1 ? "Exam" : "Exams")
                ForEach(onDay) { e in
                    HStack(spacing: 12) {
                        SubjectThumb(subject: e.subject, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Syllabus.shortSubject(e.subject))\(e.level.isEmpty ? "" : " \(e.level)")").font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink)
                            if !e.source.isEmpty { Text(e.source).font(PPFont.body(13)).foregroundStyle(c.muted) }
                        }
                        Spacer(minLength: 4)
                        if picked >= today {
                            PPButton("Practise", height: 42) {
                                dismiss()
                                app.openBank(BankRequest(subject: e.subject))
                            }
                        }
                    }
                }
            }
            if picked == today {
                let blocks = plan["today_schedule"].list
                kicker("Today's blocks")
                if blocks.isEmpty { note("Nothing planned for today.") }
                ForEach(Array(blocks.enumerated()), id: \.offset) { i, b in blockRow(b, last: i == blocks.count - 1) }
            } else if picked < today {
                let n = studied[picked]
                if let n = n, n > 0 {
                    kicker("You studied")
                    Text("\(n) question\(n == 1 ? "" : "s")").font(PPFont.body(15.5, .semibold)).foregroundStyle(c.ink)
                } else {
                    note(n == nil ? "Before your activity history starts." : "No practice that day.")
                }
            } else if onDay.isEmpty {
                if let next = exams.first(where: { $0.date >= picked }) {
                    let left = cal.dateComponents([.day], from: picked, to: next.date).day ?? 0
                    kicker("Study day")
                    Text("\(minutes > 0 ? "About \(minutes) min. " : "")\(left) day\(left == 1 ? "" : "s") before \(Syllabus.shortSubject(next.subject)).")
                        .font(PPFont.body(15.5)).foregroundStyle(c.ink)
                    note("Each day's blocks are picked that morning from how your practice is going.")
                } else {
                    note(exams.isEmpty ? "Add your exam dates in Plan settings to see the study days before them." : "After your last exam.")
                }
            }
            if !upcoming.isEmpty {
                kicker("Your exams")
                ForEach(upcoming) { e in
                    Button {
                        picked = e.date
                        month = e.date
                    } label: {
                        HStack(spacing: 9) {
                            SubjectIcon(subject: e.subject, size: 16).foregroundStyle(BannerArt.tone(e.subject, dark: c.dark))
                            Text("\(Syllabus.shortSubject(e.subject))\(e.level.isEmpty ? "" : " \(e.level)")").font(PPFont.body(15, e.date == picked ? .semibold : .medium)).foregroundStyle(c.ink)
                            Spacer()
                            Text(Self.short.string(from: e.date)).font(PPFont.body(13.5)).foregroundStyle(c.muted)
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .v5Card(c)
    }

    private func note(_ t: String) -> some View {
        Text(t).font(PPFont.body(14.5)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func blockRow(_ b: J, last: Bool) -> some View {
        let subject = b["subject"].string(b["subject_name"].string)
        let level = b["level"].string(app.user?.subjects.first(where: { Syllabus.sameSubject($0.subject, subject) })?.level ?? "")
        let done = b["done"].bool
        return Button {
            dismiss()
            onBlock(b)
        } label: {
            HStack(spacing: 14) {
                SubjectThumb(subject: subject, size: 44, radius: 11)
                VStack(alignment: .leading, spacing: 3) {
                    Text([Syllabus.code(b["topic"].string), Syllabus.title(b["topic"].string)].filter { !$0.isEmpty }.joined(separator: " "))
                        .font(PPFont.body(15.5, .semibold)).foregroundStyle(done ? c.muted : c.ink).lineLimit(2).multilineTextAlignment(.leading)
                    Text("\(Syllabus.shortSubject(subject))\(level.isEmpty ? "" : " \(level)") · \(b["allocated_minutes"].int(20)) min\(done ? " · done" : "")").font(PPFont.body(13.5)).foregroundStyle(c.muted)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.right").font(.subheadline).foregroundStyle(c.ink2)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(c.line).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }
}
