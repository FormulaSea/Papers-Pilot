import SwiftUI

@main
struct PaperPilotApp: App {
    @StateObject private var app = AppState()

    init() {
        PPFont.register()
        // `-PPDemo YES` fills the app with sample data (screenshots, trying it in the simulator).
        if UserDefaults.standard.bool(forKey: "PPDemo") {
            API.shared.demo = true
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
        }
    }
}

/// Launch options used with demo mode: `-PPScreen notes -PPTheme plum`.
enum Launch {
    static var screen: String { UserDefaults.standard.string(forKey: "PPScreen") ?? "" }
    static var theme: String? { UserDefaults.standard.string(forKey: "PPTheme") }
    static var anchor: String? { UserDefaults.standard.string(forKey: "PPAnchor") }
}
