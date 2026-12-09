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
        .animation(.easeOut(duration: 0.2), value: app.toast)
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

/// The four tabs: Today, Practice, Notes, You.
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
            NavigationStack { YouView() }
                .tabItem { Label("You", systemImage: "person.crop.circle") }
                .tag(3)
        }
        .task { await app.pullPackDraft() }
        .onAppear {
            switch Launch.screen {
            case "questions", "question", "timed": app.tab = 1
            case "flashcards":
                app.practiceTab = 1
                app.tab = 1
            case "packs":
                app.practiceTab = 2
                app.tab = 1
            case "notes", "reader": app.tab = 2
            case "you", "settings", "topic": app.tab = 3
            default: break
            }
        }
    }
}
