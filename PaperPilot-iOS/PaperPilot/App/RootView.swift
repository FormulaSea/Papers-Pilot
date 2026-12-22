import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let c = app.palette
        ZStack {
            c.bg.ignoresSafeArea()
            switch app.auth {
            case .unknown:
                SplashView()
            case .signedOut:
                LoginView()
            case .signedIn:
                MainTabs()
            }
        }
        .environment(\.pp, c)
        .preferredColorScheme(c.dark ? .dark : .light)
        .tint(c.accent)
        .overlay(alignment: .bottom) {
            if let text = app.toast {
                ToastView(text: text)
                    .environment(\.pp, c)
                    .padding(.bottom, 70)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) {
            if app.offline && app.auth == .signedIn {
                Label("Offline. Showing what's saved on this \(PPDevice.noun).", systemImage: "wifi.slash")
                    .font(PPFont.body(12.5, .medium))
                    .foregroundStyle(c.onPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(c.primary.opacity(0.92), in: Capsule())
                    .padding(.top, 2)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(PPMotion.anim(PPMotion.medium, reduced: reduceMotion), value: app.offline)
        .animation(PPMotion.anim(PPMotion.medium, reduced: reduceMotion), value: app.toast)
        .overlay {
            if app.showTour && app.auth == .signedIn {
                LiveTourOverlay { app.finishTour() }
                    .environmentObject(app)
                    .environment(\.pp, c)
                    .transition(.opacity)
            }
        }
        .animation(PPMotion.anim(PPMotion.medium, reduced: reduceMotion), value: app.showTour)
        .task {
            await app.start()
        }
    }
}

struct SplashView: View {
    var body: some View {
        VStack(spacing: 18) {
            BrandMark(size: 68)
            LanternLoader()
        }
    }
}

/// iPhone: five tabs, with the website's names and icons (Today, Questions, Cards, Notes, Progress); search lives inside Practice and Notes.
/// IA & EE lives in Notes as a second shelf.
/// iPad: a rail down the left side with every section, like the website.
struct MainTabs: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 390
    @State private var visited: Set<Int> = [0]

    /// Five tabs. Cards has tag 5 so older links to Notes (2) and You (3) still work.
    private let phoneTabs: [RailItem] = [
        RailItem(id: "today", tag: 0, title: "Today", icon: "nav-home"),
        RailItem(id: "practice", tag: 1, title: "Questions", icon: "nav-bank"),
        RailItem(id: "cards", tag: 5, title: "Cards", icon: "nav-cards"),
        RailItem(id: "notes", tag: 2, title: "Notes", icon: "nav-notes"),
        RailItem(id: "you", tag: 3, title: "Progress", icon: "nav-progress"),
    ]

    private let railItems: [RailItem] = [
        RailItem(id: "today", tag: 0, title: "Today", icon: "nav-home"),
        RailItem(id: "questions", tag: 1, title: "Questions", icon: "nav-bank"),
        RailItem(id: "cards", tag: 5, title: "Cards", icon: "nav-cards"),
        RailItem(id: "notes", tag: 2, title: "Notes", icon: "nav-notes", shelf: 0),
        RailItem(id: "iaee", tag: 2, title: "IA & EE", icon: "doc.text.magnifyingglass", shelf: 1),
        RailItem(id: "languages", tag: 2, title: "Languages", icon: "character.bubble", shelf: 2),
    ]

    private var railMode: Bool { sizeClass == .regular && width >= 700 }

    @ViewBuilder
    private func root(_ tag: Int) -> some View {
        switch tag {
        case 0: NavigationStack { TodayView() }
        case 1: NavigationStack { PracticeView() }
        case 5: NavigationStack { FlashcardsView().ppPage(c).toolbar(.hidden, for: .navigationBar) }
        case 2: NavigationStack { NotesRoot() }
        default: NavigationStack { YouView() }
        }
    }

    @ViewBuilder
    private var phoneTabView: some View {
        if #available(iOS 18.0, *) {
            TabView(selection: $app.tab) {
                ForEach(phoneTabs) { item in
                    Tab(value: item.tag) {
                        root(item.tag)
                    } label: {
                        Label { Text(item.title) } icon: { Image(item.icon) }
                    }
                }
            }
        } else {
            TabView(selection: $app.tab) {
                ForEach(phoneTabs) { item in
                    root(item.tag)
                        .tabItem { Label { Text(item.title) } icon: { Image(item.icon) } }
                        .tag(item.tag)
                }
            }
        }
    }

    var body: some View {
        Group {
            if railMode {
                HStack(spacing: 0) {
                    SideRail(items: railItems)
                    ZStack {
                        ForEach([0, 1, 5, 2, 3], id: \.self) { tag in
                            if visited.contains(tag) || app.tab == tag {
                                let on = app.tab == tag
                                root(tag)
                                    .opacity(on ? 1 : 0)
                                    .allowsHitTesting(on)
                                    .accessibilityHidden(!on)
                            }
                        }
                    }
                    .environment(\.ppLayout, PPLayout(width: width - SideRail.width))
                }
                .background(c.bg.ignoresSafeArea())
            } else {
                phoneTabView
                    .ppTabBarMinimizes()
                    .environment(\.ppLayout, PPLayout(width: width))
            }
        }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { width = geo.size.width }
                    .onChange(of: geo.size.width) { w in width = w }
            }
        )
        .onChange(of: app.tab) { tab in
            // Older links (and the tour) used tab 4 for IA & EE; it now lives in Notes.
            if tab == 4 {
                app.openCoursework()
                return
            }
            // Cards used to be a segment of Practice; it is its own tab now.
            if tab == 1 && app.practiceTab == 1 {
                app.practiceTab = 0
                app.tab = 5
                return
            }
            visited.insert(tab)
        }
        .onChange(of: app.practiceTab) { p in
            if p == 1 {
                app.practiceTab = 0
                app.tab = 5
            }
        }
        .task { await app.pullPackDraft() }
        .onAppear {
            switch Launch.screen {
            case "tour": app.showTour = true
            case "questions", "questionlist", "questionscroll", "questionrows", "filters", "msheet", "banners", "question", "timed", "scratchpad", "booklet", "subject": app.tab = 1
            case "flashcards", "cardslist", "cardsstudy", "cardsflip":
                app.tab = 5
            case "packs", "packpdf":
                app.practiceTab = 2
                app.tab = 1
            case "notes", "notesbook", "reader", "ink": app.tab = 2
            case "search": app.tab = 1
            case "you", "youtable", "topic", "settings", "setappearance", "setsubjects", "setprofile", "setsecurity", "setoffline", "setplan": app.tab = 3
            case "languages", "langread", "langterms", "langoral": app.notesShelf = 2; app.tab = 2
            case "plancal": app.tab = 0
            case "coursework", "cwreader", "cwnotes", "cwcheck": app.openCoursework()
            default: break
            }
        }
    }
}

/// Notes tab: the notes shelf, or IA & EE samples, switched at the top of either page.
struct NotesRoot: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        if app.notesShelf == 1 {
            CourseworkView()
        } else if app.notesShelf == 2 {
            LanguagesView()
        } else {
            NotesView()
        }
    }
}

/// "Notes | IA & EE | Languages" switch shown at the top of each shelf.
struct ShelfSwitch: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Segmented(options: [(0, "Notes"), (1, "IA & EE"), (2, "Languages")], value: $app.notesShelf)
            .frame(maxWidth: 360)
            .accessibilityLabel("Shelf")
    }
}
