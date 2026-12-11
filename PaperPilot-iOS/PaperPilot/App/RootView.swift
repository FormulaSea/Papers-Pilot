import SwiftUI

struct RootView: View {
    @EnvironmentObject private var app: AppState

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
        .animation(.easeOut(duration: 0.2), value: app.offline)
        .animation(.easeOut(duration: 0.2), value: app.toast)
        .overlay {
            if app.showTour && app.auth == .signedIn {
                LiveTourOverlay { app.finishTour() }
                    .environmentObject(app)
                    .environment(\.pp, c)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: app.showTour)
        .task {
            Launch.fillScreenForShots()
            await app.start()
        }
    }
}

struct SplashView: View {
    @Environment(\.pp) private var c

    var body: some View {
        VStack(spacing: 16) {
            BrandMark(size: 64)
            ProgressView().tint(c.accent)
        }
    }
}

/// The tabs: Today, Practice, Notes, IA & EE, You. (IA & EE is tag 4 so the older tab numbers stay put.)
/// On a phone they are a tab bar; on an iPad, a rail down the left side.
struct MainTabs: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 390
    @State private var visited: Set<Int> = []

    private let items: [RailItem] = [
        RailItem(tag: 0, title: "Today", icon: "house"),
        RailItem(tag: 1, title: "Practice", icon: "square.and.pencil"),
        RailItem(tag: 2, title: "Notes", icon: "book"),
        RailItem(tag: 4, title: "IA & EE", icon: "doc.text.magnifyingglass"),
        RailItem(tag: 3, title: "You", icon: "person.crop.circle"),
    ]

    private var railMode: Bool { sizeClass == .regular && width >= 700 }

    @ViewBuilder
    private func root(_ tag: Int) -> some View {
        switch tag {
        case 0: NavigationStack { TodayView() }
        case 1: NavigationStack { PracticeView() }
        case 2: NavigationStack { NotesView() }
        case 4: NavigationStack { CourseworkView() }
        default: NavigationStack { YouView() }
        }
    }

    var body: some View {
        Group {
            if railMode {
                HStack(spacing: 0) {
                    SideRail(items: items)
                    ZStack {
                        ForEach(items) { item in
                            if visited.contains(item.tag) || app.tab == item.tag {
                                let on = app.tab == item.tag
                                root(item.tag)
                                    .opacity(on ? 1 : 0)
                                    .allowsHitTesting(on)
                                    .accessibilityHidden(!on)
                            }
                        }
                    }
                    .environment(\.ppLayout, PPLayout(width: width - 92))
                }
                .background(c.bg.ignoresSafeArea())
            } else {
                TabView(selection: $app.tab) {
                    ForEach(items) { item in
                        root(item.tag)
                            .tabItem { Label(item.title, systemImage: item.icon) }
                            .tag(item.tag)
                    }
                }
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
        .onChange(of: app.tab) { tab in visited.insert(tab) }
        .task { await app.pullPackDraft() }
        .onAppear {
            switch Launch.screen {
            case "tour": app.showTour = true
            case "questions", "questionlist", "banners", "question", "timed", "scratchpad", "booklet": app.tab = 1
            case "flashcards":
                app.practiceTab = 1
                app.tab = 1
            case "packs", "packpdf":
                app.practiceTab = 2
                app.tab = 1
            case "notes", "reader", "ink": app.tab = 2
            case "you", "settings", "topic": app.tab = 3
            case "coursework", "cwreader", "cwnotes", "cwcheck": app.tab = 4
            default: break
            }
        }
    }
}
