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
        #if DEBUG
        // `-PPCryptoTest YES` prints the recovery-key maths for fixed inputs, to compare with known answers.
        if UserDefaults.standard.bool(forKey: "PPCryptoTest") {
            for line in ZK.selfTest() { print("PPCrypto: " + line) }
            for line in Offline.selfTest() { print("PPOffline: " + line) }
            print("PPCrypto: done")
            exit(0)
        }
        // `-PPProbe YES` asks the real server who is signed in (nobody) and prints the
        // answer, so the build check can confirm the app reaches PaperPilot.
        if UserDefaults.standard.bool(forKey: "PPProbe") {
            Task {
                do {
                    let d = try await API.shared.get("/api/auth/me")
                    print("PPProbe: ok user=\(d["user"].exists)")
                } catch let e as APIError {
                    print("PPProbe: status=\(e.status) offline=\(e.offline) message=\(e.message)")
                } catch {
                    print("PPProbe: error=\(error)")
                }
                exit(0)
            }
        }
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .modifier(DemoLandscape())
        }
    }
}

/// Launch options used with demo mode: `-PPScreen notes -PPTheme plum`.
enum Launch {
    static var screen: String { UserDefaults.standard.string(forKey: "PPScreen") ?? "" }
    static var theme: String? { UserDefaults.standard.string(forKey: "PPTheme") }
    static var anchor: String? { UserDefaults.standard.string(forKey: "PPAnchor") }

    /// `-PPOrient landscape` turns an iPad sideways for screenshots (sample data only).
    /// Screenshot runs only: iPadOS 26 may open the app as a smaller,
    /// resizable window. Ask for a window the size of the screen so the
    /// review shots show the full-size layout. Users' windows are untouched.
    @MainActor
    static func fillScreenForShots() {
        guard UserDefaults.standard.bool(forKey: "PPDemo"),
              UIDevice.current.userInterfaceIdiom == .pad else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = scene.screen.bounds.size
        }
    }

    @MainActor
    /// Screenshot runs only: iPads ignore an app's own rotation request, so
    /// `-PPOrient landscape` draws the app at the landscape size, turned a
    /// quarter, and CI turns the picture back.
    static var landscapePreview: Bool {
        UserDefaults.standard.bool(forKey: "PPDemo")
            && UserDefaults.standard.string(forKey: "PPOrient") == "landscape"
    }
}

/// Lays the app out at the landscape size inside an upright window (demo only).
struct DemoLandscape: ViewModifier {
    func body(content: Content) -> some View {
        if Launch.landscapePreview {
            GeometryReader { g in
                content
                    .ignoresSafeArea()
                    .frame(width: g.size.height, height: g.size.width)
                    .rotationEffect(.degrees(90))
                    .position(x: g.size.width / 2, y: g.size.height / 2)
            }
            .ignoresSafeArea()
        } else {
            content
        }
    }
}
