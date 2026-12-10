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
                Label("Offline. Showing what's saved on this phone.", systemImage: "wifi.slash")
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
        .task { await app.start() }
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
struct MainTabs: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c

    var body: some View {
        TabView(selection: $app.tab) {
            NavigationStack { TodayView() }
                .tabItem { Label("Today", systemImage: "house") }
                .tag(0)
            NavigationStack { PracticeView() }
                .tabItem { Label("Practice", systemImage: "square.and.pencil") }
                .tag(1)
            NavigationStack { NotesView() }
                .tabItem { Label("Notes", systemImage: "book") }
                .tag(2)
            NavigationStack { CourseworkView() }
                .tabItem { Label("IA & EE", systemImage: "doc.text.magnifyingglass") }
                .tag(4)
            NavigationStack { YouView() }
                .tabItem { Label("You", systemImage: "person.crop.circle") }
                .tag(3)
        }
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
