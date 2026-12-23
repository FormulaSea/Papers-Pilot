import Foundation
import UIKit

/// Sample data in the same shape as the server's answers. Launching the app with
/// `-PPDemo YES` shows every screen filled in without an account, which is how the
/// screenshots are made and how the app can be tried in the simulator.
enum Demo {
    static let subjects: [[String: Any]] = [
        ["subject": "Physics", "level": "HL"],
        ["subject": "Chemistry", "level": "HL"],
        ["subject": "Mathematics: Analysis and Approaches", "level": "HL"],
    ]

    static let topics: [(subject: String, unit: String, names: [String])] = [
        ("Physics", "Theme A: Space, time and motion",
         ["A.1 Kinematics", "A.2 Forces and momentum", "B.1 Thermal energy transfers", "D.2 Electric and magnetic fields", "E.3 Radioactive decay"]),
        ("Chemistry", "Structure 1: Models of the particulate nature of matter",
         ["Structure 1.4 Counting particles by mass", "Structure 2.1 The ionic model", "Reactivity 2.2 How fast? The rate of chemical change", "Reactivity 3.1 Proton transfer reactions"]),
        ("Mathematics: Analysis and Approaches", "Topic 5: Calculus",
         ["SL 5.5 Integration", "SL 2.11 Transformations of graphs", "SL 4.9 The normal distribution", "SL 1.2 Arithmetic sequences"]),
    ]

    private static let stems: [String: String] = [
        "Physics": "A ball is thrown vertically upwards from the edge of a cliff with an initial speed of $12\\,\\mathrm{m\\,s^{-1}}$. Air resistance is negligible.\n\n(a) Show that the maximum height reached above the cliff is given by\n$$h = \\frac{u^2}{2g}$$\n(b) Determine the time taken to return to the launch point.",
        "Chemistry": "Calcium carbonate reacts with dilute hydrochloric acid. Explain, with reference to collision theory, why increasing the concentration of the acid increases the rate of reaction.",
        "Mathematics: Analysis and Approaches": "Let $f(x) = 3x^2 - 4x + 1$. Find the area of the region enclosed by the graph of $f$ and the $x$-axis between $x = 0$ and $x = 2$, and evaluate $\\int_0^2 f(x)\\,\\mathrm{d}x$.",
    ]

    private static var seed: UInt64 = 7

    private static func next(_ n: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int((seed >> 33) % UInt64(n))
    }

    static let questions: [[String: Any]] = {
        seed = 7
        let statuses = ["correct", "correct", "partial", "wrong", "unseen", "unseen", "correct"]
        let papers = ["1A", "1B", "2"]
        let diffs = ["easy", "medium", "hard"]
        var out: [[String: Any]] = []
        var id = 1000
        for group in topics {
            for topic in group.names {
                for _ in 0..<4 {
                    id += 1
                    let q: [String: Any] = [
                        "id": id,
                        "db_id": id,
                        "subject_name": group.subject,
                        "level": "HL",
                        "topic": topic,
                        "paper": papers[next(3)],
                        "year": 2019 + next(6),
                        "session": next(2) == 0 ? "May" : "November",
                        "tz": "TZ\(1 + next(2))",
                        "marks": 2 + next(7),
                        "difficulty": diffs[next(3)],
                        "question_text": stems[group.subject] ?? "",
                        "answer_text": "Use $v^2 = u^2 - 2gh$ with $v = 0$ at the top, so $h = \\dfrac{u^2}{2g} = \\dfrac{12^2}{2 \\times 9.81} \\approx 7.3\\,\\mathrm{m}$ ✓\nTime up $= \\dfrac{u}{g} \\approx 1.22\\,\\mathrm{s}$, so the total time is $\\approx 2.4\\,\\mathrm{s}$ ✓",
                        "mastery_status": statuses[next(statuses.count)],
                        "is_bookmarked": next(5) == 0,
                        "attempts_count": next(4),
                        "wrong_count": next(2),
                    ]
                    out.append(q)
                }
            }
        }
        return out
    }()

    private static var userJSON: [String: Any] {
        [
            "id": 42,
            "username": "kerem",
            "display_name": "Kerem",
            "role": "student",
            "my_subjects": subjects,
            "ui_prefs": [
                "onboarding": ["note": false, "pack": false],
                "coursework": ["ia_physics": ["done": ["q0", "q1", "q2", "m0"], "due": examDate(days: 54)] as [String: Any]],
                "lang_courses": [["course": "lit", "language": "Turkish", "level": "HL"], ["course": "b", "language": "English", "level": "HL"]],
            ] as [String: Any],
        ]
    }

    /// One row per topic: totals, marks split and mastery.
    static var analytics: [[String: Any]] {
        var rows: [[String: Any]] = []
        for group in topics {
            for topic in group.names {
                let qs = questions.filter { ($0["topic"] as? String) == topic }
                let correct = qs.filter { ($0["mastery_status"] as? String) == "correct" }.count
                let partial = qs.filter { ($0["mastery_status"] as? String) == "partial" }.count
                let wrong = qs.filter { ($0["mastery_status"] as? String) == "wrong" }.count
                let attempted = correct + partial + wrong
                var row: [String: Any] = [
                    "topic": topic,
                    "subject_name": group.subject,
                    "total_questions": qs.count,
                    "attempted": attempted,
                    "correct": correct,
                    "partial": partial,
                    "wrong": wrong,
                ]
                if attempted > 0 {
                    row["mastery_pct"] = (100.0 * (Double(correct) + 0.5 * Double(partial)) / Double(attempted)).rounded()
                }
                rows.append(row)
            }
        }
        return rows
    }

    private static var subjectCards: [[String: Any]] {
        var cards: [[String: Any]] = []
        for s in subjects {
            let name = (s["subject"] as? String) ?? ""
            let rows = analytics.filter { ($0["subject_name"] as? String) == name }
            let attempted = rows.reduce(0) { $0 + J($1)["attempted"].int }
            let correct = rows.reduce(0) { $0 + J($1)["correct"].int }
            let partial = rows.reduce(0) { $0 + J($1)["partial"].int }
            let wrong = rows.reduce(0) { $0 + J($1)["wrong"].int }
            let total = rows.reduce(0) { $0 + J($1)["total_questions"].int }
            var card: [String: Any] = [
                "subject": name,
                "level": "HL",
                "attempted": attempted,
                "total_questions": total,
                "mistakes": partial + wrong,
            ]
            if attempted > 0 {
                card["mastery_pct"] = (100.0 * (Double(correct) + 0.5 * Double(partial)) / Double(attempted)).rounded()
            }
            cards.append(card)
        }
        return cards
    }

    private static var calendar: [[String: Any]] {
        seed = 3
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        var out: [[String: Any]] = []
        for d in stride(from: 27, through: 0, by: -1) {
            let date = Calendar.current.date(byAdding: .day, value: -d, to: Date()) ?? Date()
            let skip = d > 0 && next(5) == 0
            let n = skip ? 0 : (d == 0 ? 3 : 1 + next(9))
            out.append(["date": f.string(from: date), "attempts": n, "count": n])
        }
        return out
    }

    private static var schedule: [[String: Any]] {
        let picks: [(String, String, Int)] = [
            ("Chemistry", "Structure 2.1 The ionic model", 3),
            ("Physics", "E.3 Radioactive decay", 2),
            ("Mathematics: Analysis and Approaches", "SL 1.2 Arithmetic sequences", 0),
            ("Mathematics: Analysis and Approaches", "SL 5.5 Integration", 0),
        ]
        return picks.map { p in
            [
                "subject": p.0,
                "subject_name": p.0,
                "topic": p.1,
                "allocated_minutes": 11,
                "target_questions": 4,
                "done_questions": 0,
                "done": false,
                "recommended_action": p.2 > 0 ? "Drill \(p.2) mistakes" : "Practice unseen questions",
            ] as [String: Any]
        }
    }

    private static func notes() -> [[String: Any]] {
        var out: [[String: Any]] = []
        var id = 1
        var order = 0
        let now = Date()
        for group in topics {
            order += 1
            for topic in group.names {
                var n: [String: Any] = [
                    "id": id,
                    "subject_name": group.subject,
                    "level": "HL",
                    "unit_name": group.unit,
                    "unit_display": group.unit,
                    "unit_order": order,
                    "syllabus_code": Syllabus.code(topic),
                    "title": topic,
                    "topic": topic,
                    "has_pdf": true,
                    "page_count": 11,
                    "annotation_count": id % 4 == 0 ? 2 : 0,
                ]
                if id % 3 == 1 {
                    let opened = now.addingTimeInterval(-3600 * Double(id))
                    n["read"] = ["last_page": 4, "max_page": 4, "page_count": 11, "opened_at": ISO8601DateFormatter().string(from: opened)] as [String: Any]
                } else if id % 3 == 2 {
                    let opened = now.addingTimeInterval(-86400 * 20)
                    n["read"] = ["last_page": 9, "max_page": 9, "page_count": 9, "opened_at": ISO8601DateFormatter().string(from: opened)] as [String: Any]
                }
                out.append(n)
                id += 1
            }
        }
        // Books outside my subjects, for "More in the library".
        for name in ["Biology", "Economics", "History", "English A: Literature", "Computer Science"] {
            out.append(["id": id, "subject_name": name, "level": "SL", "unit_name": "Unit 1", "unit_display": "Unit 1", "unit_order": 1,
                        "syllabus_code": "1.1", "title": "1.1 Introduction", "topic": "1.1 Introduction", "has_pdf": true, "page_count": 6])
            id += 1
        }
        return out
    }

    private static var facets: [String: Any] {
        let subs: [[String: Any]] = subjects.map { s in
            let name = (s["subject"] as? String) ?? ""
            return ["name": name, "count": questions.filter { ($0["subject_name"] as? String) == name }.count]
        }
        // Subject cards for the Questions directory, grouped as the server groups them.
        let groupOf: [String: String] = [
            "Physics": "Group 4 · Sciences", "Chemistry": "Group 4 · Sciences",
            "Mathematics: Analysis and Approaches": "Group 5 · Mathematics",
        ]
        let rows = analytics
        var groups: [String: [[String: Any]]] = [:]
        for s in subjects {
            let name = (s["subject"] as? String) ?? ""
            let mine = rows.filter { ($0["subject_name"] as? String) == name }
            let topicsOut: [[String: Any]] = mine.map { r in
                var t: [String: Any] = ["name": r["topic"] ?? "", "count": r["total_questions"] ?? 0, "attempted": r["attempted"] ?? 0]
                if let m = r["mastery_pct"] { t["mastery_pct"] = m }
                return t
            }
            let count = questions.filter { ($0["subject_name"] as? String) == name }.count
            let entry: [String: Any] = ["name": name, "count": count, "group": groupOf[name] ?? "", "topics": topicsOut]
            groups[groupOf[name] ?? "Other", default: []].append(entry)
        }
        let order = ["Group 4 · Sciences", "Group 5 · Mathematics"]
        let subjectGroups: [[String: Any]] = order.compactMap { g in
            guard let list = groups[g] else { return nil }
            return ["group": g, "subjects": list]
        }
        return ["subjects": subs, "subject_groups": subjectGroups]
    }

    private static func examDate(days: Int = 146) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let d = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        return f.string(from: d)
    }

    static func respond(method: String, path: String, query: [String: String]) -> J {
        // Build the sample questions before anything else draws from the same sequence.
        _ = questions
        if method != "GET" {
            if path == "/api/packs/autofill" {
                return J(["questions": Array(questions.prefix(10))] as [String: Any])
            }
            if path == "/api/packs/autofill-preview" {
                return J(["matched_count": 24, "total_matching": 24] as [String: Any])
            }
            return J(["ok": true] as [String: Any])
        }
        if path.hasSuffix("/canvas") {
            return J(["pages": ["4": inkSample(top: 0.18)], "page_updated_at": ["4": "2026-12-01T10:00:00.000000Z"]] as [String: Any])
        }
        if path.hasSuffix("/scratchpad") {
            return J(["objects": inkSample(top: 0.12), "updated_at": ""] as [String: Any])
        }
        switch path {
        case "/api/auth/me":
            return J(["user": userJSON] as [String: Any])
        case "/api/home":
            let home: [String: Any] = [
                "streak": ["current": 6, "best": 14, "today_done": false, "daily_goal_questions": 8, "today_distinct_questions": 2, "today_weighted_points": 4] as [String: Any],
                "calendar": calendar,
                "subject_cards": subjectCards,
                "totals": ["attempted": 37, "mistakes": 15, "pool_questions": questions.count, "overall_mastery_pct": 71.0, "cards_due": 6] as [String: Any],
                "cards_due": 6,
            ]
            return J(home)
        case "/api/analytics":
            let rows = analytics
            let recs = rows
                .filter { J($0)["attempted"].int > 0 }
                .sorted { (J($0)["mastery_pct"].double ?? 0) < (J($1)["mastery_pct"].double ?? 0) }
            return J(["analytics": rows, "recommendations": Array(recs.prefix(6))] as [String: Any])
        case "/api/study-plan":
            let plan: [String: Any] = [
                "enabled": true,
                "effective_daily_minutes": 45,
                "today_schedule": schedule,
                "exam_calendar": [["exam_date": examDate(), "subject": "Physics", "level": "HL"] as [String: Any],
                                  ["exam_date": examDate(days: 153), "subject": "Chemistry", "level": "HL"] as [String: Any]],
            ]
            return J(plan)
        case "/api/bank":
            var list = questions
            if let s = query["subject"], !s.isEmpty { list = list.filter { ($0["subject_name"] as? String) == s } }
            if let t = query["topic"], !t.isEmpty { list = list.filter { ($0["topic"] as? String) == t } }
            if let st = query["status"], !st.isEmpty {
                if st == "mistakes" {
                    list = list.filter { ["wrong", "partial"].contains(($0["mastery_status"] as? String) ?? "") }
                } else if st == "bookmarked" {
                    list = list.filter { J($0)["is_bookmarked"].bool }
                } else {
                    list = list.filter { ($0["mastery_status"] as? String) == st }
                }
            }
            let page = Int(query["page"] ?? "1") ?? 1
            let size = Int(query["page_size"] ?? "15") ?? 15
            let start = min(list.count, (page - 1) * size)
            let slice = Array(list[start..<min(list.count, start + size)])
            let pages = max(1, Int((Double(list.count) / Double(size)).rounded(.up)))
            return J(["questions": slice, "total": slice.count, "total_matching": list.count, "total_pages": pages, "page": page, "facets": facets] as [String: Any])
        case "/static/exam_cards.json":
            func card(_ id: String, _ cat: String, _ code: String, _ t: String, _ q: String, _ a: String, _ slip: String) -> [String: Any] {
                ["id": id, "cat": cat, "code": code, "t": t, "q": q, "a": a, "slip": slip, "also": "", "w": 2, "hl": false,
                 "write": id == "phy-def-g",
                 "p": id == "phy-def-g"
                    ? ([["k": "force per unit mass", "m": ["force per unit mass", "force per mass"]] as [String: Any],
                        ["k": "small (point) test mass", "m": ["small mass", "test mass", "point mass"]] as [String: Any]] as [Any])
                    : ([] as [Any])]
            }
            let physics: [String: Any] = [
                "key": "physics", "name": "Physics", "group": "sci", "shared": "sci",
                "cats": [["k": "def", "name": "Definitions"], ["k": "law", "name": "Laws & principles"], ["k": "graph", "name": "Graphs & diagrams"], ["k": "cmd", "name": "Command terms"]],
                "themes": [["k": "A", "name": "Space, time and motion"], ["k": "D", "name": "Fields"]],
                "cards": [
                    card("phy-def-g", "def", "D.1", "D", "Define gravitational field strength at a point.", "The **force per unit mass** experienced by a **small test mass** placed at that point.", "Writing “the acceleration due to gravity”. It has the same value, but it is not the definition, so it scores nothing."),
                    card("phy-graph-vt", "graph", "A.1", "A", "What does the gradient of a velocity–time graph represent?", "The **acceleration** of the object.", "Saying “speed”: that is the gradient of a distance–time graph."),
                    card("phy-law-n1", "law", "A.2", "A", "State Newton's first law of motion.", "An object stays **at rest or moves with constant velocity** unless a **resultant external force** acts on it.", ""),
                ],
            ]
            let chemistry: [String: Any] = [
                "key": "chemistry", "name": "Chemistry", "group": "sci", "shared": "sci",
                "cats": [["k": "def", "name": "Definitions"]],
                "themes": [["k": "R2", "name": "How much, how fast and how far?"]],
                "cards": [card("chem-def-ea", "def", "R2.2", "R2", "Define activation energy.", "The **minimum energy** colliding particles need for a **successful collision**.", "")],
            ]
            let shared: [String: Any] = ["sci": [card("cmd-define", "cmd", "", "", "What does “define” ask for?", "The **precise meaning** of a word, phrase, concept or physical quantity.", "Giving an example instead of the meaning.")], "hum": [] as [Any]]
            return J(["v": 2, "subjects": [physics, chemistry], "shared": shared] as [String: Any])
        case "/api/exam-cards/reviews":
            return J(["reviews": [String: Any](), "new_intervals": ["again": "15m", "hard": "12h", "good": "1d", "easy": "4d"]] as [String: Any])
        case "/api/concept-cards":
            var cards: [[String: Any]] = []
            for i in 0..<6 {
                let even = i % 2 == 0
                cards.append([
                    "card_id": "c\(i)",
                    "subject_name": even ? "Physics" : "Chemistry",
                    "topic": even ? "A.1 Kinematics" : "Reactivity 2.2 How fast? The rate of chemical change",
                    "front_text": even ? "What does the gradient of a velocity–time graph represent?" : "Define activation energy.",
                    "back_text": even ? "Acceleration: $a = \\dfrac{\\Delta v}{\\Delta t}$" : "The minimum energy colliding particles need for a reaction to occur.",
                    "next_intervals": ["again": "1m", "hard": "6m", "good": "1d", "easy": "4d"],
                ])
            }
            return J(["cards": cards, "due_count": cards.count, "total": cards.count] as [String: Any])
        case "/api/notes":
            let topicRows: [[String: Any]] = analytics.map { r in
                var t: [String: Any] = ["name": J(r)["topic"].string, "attempted": J(r)["attempted"].int]
                if let m = J(r)["mastery_pct"].double { t["mastery_pct"] = m }
                return t
            }
            return J(["notes": notes(), "topics": topicRows] as [String: Any])
        case "/api/bootstrap":
            let packs: [[String: Any]] = [
                ["id": 1, "pack_title": "Kinematics mistakes", "question_count": 12, "total_marks": 58],
                ["id": 2, "pack_title": "Rates of reaction — P2", "question_count": 8, "total_marks": 47],
            ]
            let choices = ["IB Biology", "IB Chemistry", "IB Economics", "IB Mathematics: Analysis and Approaches", "IB Physics"]
            return J(["facets": facets, "packs": packs, "subject_choices": choices] as [String: Any])
        case "/api/topics":
            let names = topics.first(where: { $0.subject == (query["subject"] ?? "") })?.names ?? []
            return J(["topics": names.map { ["name": $0] }] as [String: Any])
        case "/api/announcements":
            let item: [String: Any] = [
                "id": "a1",
                "title": "Mock exams start on 18 January. The timetable is on the notice board.",
                "body": "Paper 1 and Paper 2 for every subject run from 18 to 29 January. Bring your calculator and the data booklet. Ask your teacher if you have a clash.",
                "active": true,
            ]
            return J(["announcements": [item]] as [String: Any])
        case "/api/data-booklets/manifest":
            let physics: [String: Any] = [
                "id": "physics", "title": "Physics data booklet", "short_label": "Data booklet", "pages": 11, "default_page": 2,
                "v": "demo", "subject_keywords": ["physics"], "exclude_keywords": [String](), "allowed_papers": [String](),
                "sections": [
                    ["label": "Contents", "page": 1],
                    ["label": "Equations & Constants", "page": 2],
                    ["label": "A. Space, Time & Motion", "page": 4],
                ] as [[String: Any]],
            ]
            return J(["version": "demo", "booklets": ["physics": physics]] as [String: Any])
        case "/api/offline/estimate":
            return J([
                "question_count": questions.count,
                "note_count": topics.reduce(0) { $0 + $1.names.count },
                "pdf_count": topics.reduce(0) { $0 + $1.names.count },
                "media_count": 24,
                "total_bytes": 18_400_000,
            ] as [String: Any])
        case "/api/auth/zk/status":
            return J(["enrolled": false] as [String: Any])
        default:
            if path.hasPrefix("/api/packs/") {
                return J(["pack": ["id": 1, "pack_title": "Kinematics mistakes"] as [String: Any], "questions": Array(questions.prefix(12))] as [String: Any])
            }
            return J([String: Any]())
        }
    }

    /// A few strokes in the website's handwriting format: an underline, a ring and a highlight.
    private static func inkSample(top: Double) -> [[String: Any]] {
        var wave: [[Double]] = []
        var ring: [[Double]] = []
        for i in 0...40 {
            let t = Double(i) / 40
            wave.append([0.12 + 0.5 * t, top + 0.012 * sin(t * 6 * Double.pi)])
            ring.append([0.74 + 0.09 * cos(t * 2 * Double.pi), top + 0.16 + 0.035 * sin(t * 2 * Double.pi)])
        }
        return [
            ["id": "d1", "type": "highlighter", "color": "#facc15", "width": 0.018, "opacity": 0.32, "points": [[0.1, top + 0.085], [0.62, top + 0.085]]],
            ["id": "d2", "type": "pen", "color": "#1d4ed8", "width": 0.0042, "opacity": 1.0, "points": wave],
            ["id": "d3", "type": "pen", "color": "#dc2626", "width": 0.0042, "opacity": 1.0, "points": ring],
        ]
    }

    /// A small stand-in PDF so the note reader can be shown without the server.
    static func notePDF(id: Int) -> Data {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { ctx in
            for n in 1...11 {
                ctx.beginPage()
                let title = "Revision note · page \(n)"
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 26, weight: .semibold),
                    .foregroundColor: UIColor.black,
                ]
                (title as NSString).draw(at: CGPoint(x: 56, y: 64), withAttributes: attrs)
                let body = "Kinematics describes motion with displacement, velocity and acceleration. For constant acceleration: v = u + at, s = ut + ½at², v² = u² + 2as. The gradient of a displacement–time graph is velocity; the gradient of a velocity–time graph is acceleration, and the area under it is displacement."
                let para: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 15),
                    .foregroundColor: UIColor.darkGray,
                ]
                (body as NSString).draw(in: CGRect(x: 56, y: 120, width: 483, height: 400), withAttributes: para)
            }
        }
    }
}
