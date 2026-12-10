import SwiftUI

/// Sign-in as a boarding pass, like the website: the pass on top, the check-in stub
/// with the form under the tear line.
struct LoginView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var register = false
    @State private var username = ""
    @State private var password = ""
    @State private var password2 = ""
    @State private var invite = ""
    @State private var displayName = ""
    @State private var error: String?
    @State private var busy = false
    @State private var showReset = false

    var body: some View {
        ZStack {
            NavChartBackground()
            GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    pass
                    Perforation(notch: c.bg)
                    stub
                }
                .background(c.paper, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(c.line, lineWidth: 1))
                .shadow(color: Color.black.opacity(c.dark ? 0.4 : 0.08), radius: 24, y: 10)
                .frame(maxWidth: 460)
                .padding(.horizontal, 14)
                .padding(.vertical, 18)
                // Centred on tall screens (iPad); scrolls as before on phones.
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollDismissesKeyboard(.interactively)
            }
        }
        .sheet(isPresented: $showReset) {
            ResetPasswordSheet(username: username)
                .environmentObject(app)
                .environment(\.pp, c)
        }
        .task {
            if app.api.demo && Launch.screen == "reset" { showReset = true }
        }
    }

    private var pass: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                MonoLabel("Boarding pass · IB Diploma", color: c.accent)
                Spacer()
                Text("PP 2027").font(PPFont.mono(11)).foregroundStyle(c.muted)
            }
            RouteArc(from: "STUCK", fromSub: "the topic you keep missing", to: "SURE", toSub: "a 7 on exam day")
                .padding(.top, 16)
            Text("Every past paper, sorted by the topic you're stuck on.")
                .font(PPFont.display(21, .semibold))
                .foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 18)
            if !register && widthClass == .regular {
                Text("Practise real IB questions, read notes that remember your page, and see which topics are slipping before the exam does.")
                    .font(PPFont.body(14))
                    .foregroundStyle(c.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            // On a phone the form has to be reachable without scrolling, so the
            // extras step aside when joining or when the text is set large.
            if widthClass == .regular || (!register && typeSize < .xxLarge) {
                Rectangle().fill(c.line).frame(height: 1).padding(.top, 16)
                HStack(alignment: .top, spacing: 12) {
                    field("Gate", "Real papers", "with markschemes")
                    field("Seat", "Your notes", "pick up your page")
                    field("Class", "Progress", "by syllabus topic")
                }
                .padding(.top, 12)
                Barcode().padding(.top, 16)
            }
        }
        .padding(EdgeInsets(top: 20, leading: 22, bottom: 14, trailing: 22))
    }

    private func field(_ key: String, _ value: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key.uppercased()).font(PPFont.mono(10.5)).foregroundStyle(c.muted)
            Text(value).font(PPFont.body(14, .semibold)).foregroundStyle(c.ink)
            Text(sub).font(PPFont.body(12)).foregroundStyle(c.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var stub: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("CHECK-IN").font(PPFont.mono(11)).foregroundStyle(c.muted)
                Spacer()
                Text("SEAT 7A").font(PPFont.mono(11)).foregroundStyle(c.muted)
            }
            HStack(spacing: 12) {
                BrandMark(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    (Text("Paper").foregroundColor(c.ink) + Text("Pilot").foregroundColor(c.accent))
                        .font(PPFont.display(24, .semibold))
                    Text(register ? "Join your class with the invite code from your teacher." : "Welcome back. Sign in to pick up where you left off.")
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Segmented(options: [(false, "Sign in"), (true, "Join with invite")], value: $register)
                .padding(.top, 4)
            if register {
                TextField("Invite code", text: $invite)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .ppField(c)
                TextField("Display name", text: $displayName)
                    .textContentType(.name)
                    .ppField(c)
            }
            TextField("Username", text: $username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .ppField(c)
            SecureField(register ? "Password (at least 8 characters)" : "Password", text: $password)
                .textContentType(register ? .newPassword : .password)
                .submitLabel(register ? .next : .go)
                .onSubmit { if !register { submit() } }
                .ppField(c)
            if register {
                SecureField("Confirm password", text: $password2)
                    .textContentType(.newPassword)
                    .ppField(c)
            }
            if let error = error {
                Text(error)
                    .font(PPFont.body(14))
                    .foregroundStyle(c.bad)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(c.badSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            PPButton(register ? "Join PaperPilot" : "Sign in", kind: .primary, expand: true, busy: busy, height: 50) { submit() }
                .padding(.top, 4)
            if busy && app.serverWaking {
                Text("Waking up the server. This can take up to a minute the first time.")
                    .font(PPFont.body(13))
                    .foregroundStyle(c.muted)
            }
            if !register {
                Button("Forgot password?") { showReset = true }
                    .font(PPFont.body(14))
                    .foregroundStyle(c.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 22, bottom: 22, trailing: 22))
    }

    private func submit() {
        let user = username.trimmingCharacters(in: .whitespaces)
        if user.isEmpty || password.isEmpty {
            error = "Enter your username and password."
            return
        }
        var body: [String: Any] = ["username": user, "password": password]
        if register {
            if password.count < 8 {
                error = "Use a password with at least 8 characters."
                return
            }
            if password != password2 {
                error = "The two passwords don't match."
                return
            }
            body["invite_code"] = invite.trimmingCharacters(in: .whitespaces).uppercased()
            body["display_name"] = displayName.trimmingCharacters(in: .whitespaces)
        }
        error = nil
        busy = true
        let isRegister = register
        Task {
            do {
                try await app.signIn(register: isRegister, body: body)
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
