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
        }
    }
}

/// Launch options used with demo mode: `-PPScreen notes -PPTheme plum`.
enum Launch {
    static var screen: String { UserDefaults.standard.string(forKey: "PPScreen") ?? "" }
    static var theme: String? { UserDefaults.standard.string(forKey: "PPTheme") }
    static var anchor: String? { UserDefaults.standard.string(forKey: "PPAnchor") }

    /// `-PPOrient landscape` turns an iPad sideways for screenshots (sample data only).
    @MainActor
    static func applyOrientation() {
        guard API.shared.demo, UserDefaults.standard.string(forKey: "PPOrient") == "landscape",
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
    }
}
