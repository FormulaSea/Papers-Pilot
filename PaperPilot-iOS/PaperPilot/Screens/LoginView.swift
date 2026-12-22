import SwiftUI

/// Sign-in, laid out like the website's front page on a phone: the seal and name, the one-line promise with a
/// sky lantern beside it, then the sign-in card.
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
    @State private var showPassword = false

    var body: some View {
        ZStack {
            GridBackground()
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 11) {
                            BrandMark(size: 38)
                            Wordmark(size: 22)
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 14)
                        if !register { promise }
                        form.padding(.top, register ? 22 : 26)
                    }
                    .frame(maxWidth: 460)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                    // Centred on tall screens (iPad); starts at the top on phones.
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: widthClass == .regular ? .center : .top)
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

    private var promise: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("For IB Diploma students")
                .font(PPFont.body(14, .semibold))
                .foregroundStyle(c.accent)
            Text("Every past paper, sorted by the topic you're stuck on.")
                .font(PPFont.display(typeSize < .xxLarge ? 35 : 26, .semibold))
                .foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            if widthClass == .regular {
                Text("Practise real IB questions, read notes that remember your page, and see which topics are slipping before the exam does.")
                    .font(PPFont.body(16))
                    .foregroundStyle(c.ink2)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
        }
        .padding(.top, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topTrailing) {
            SkyLantern(width: 74).offset(x: 6, y: -34).allowsHitTesting(false)
        }
    }

    private func labelled<F: View>(_ label: String, @ViewBuilder _ field: () -> F) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(PPFont.body(14, .medium)).foregroundStyle(c.muted).accessibilityHidden(true)
            field()
        }
    }

    private var passwordField: some View {
        HStack(spacing: 0) {
            Group {
                if showPassword {
                    TextField("Enter your password", text: $password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("Enter your password", text: $password)
                }
            }
            .textContentType(register ? .newPassword : .password)
            .submitLabel(register ? .next : .go)
            .onSubmit { if !register { submit() } }
            .accessibilityLabel("Password")
            Button { showPassword.toggle() } label: {
                Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(c.muted).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showPassword ? "Hide password" : "Show password")
        }
        .ppField(c)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 13) {
                BrandMark(size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Wordmark(size: 23)
                    Text(register ? "Join your class with the invite code from your teacher." : "Welcome back. Sign in to pick up where you left off.")
                        .font(PPFont.body(14))
                        .foregroundStyle(c.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Segmented(options: [(false, "Sign in"), (true, "Join with invite")], value: $register, solid: true)
            if register {
                labelled("Invite code") {
                    TextField("Invite code", text: $invite)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .ppField(c)
                }
                labelled("Display name") {
                    TextField("Your name", text: $displayName)
                        .textContentType(.name)
                        .ppField(c)
                        .accessibilityLabel("Display name")
                }
            }
            labelled("Username") {
                TextField("username", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .ppField(c)
                    .accessibilityLabel("Username")
            }
            labelled(register ? "Password (at least 8 characters)" : "Password") { passwordField }
            if register {
                labelled("Confirm password") {
                    SecureField("Enter it again", text: $password2)
                        .textContentType(.newPassword)
                        .ppField(c)
                        .accessibilityLabel("Confirm password")
                }
            }
            if let error = error {
                Text(error)
                    .font(PPFont.body(14))
                    .foregroundStyle(c.bad)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(c.badSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            PPButton(register ? "Join Studylantern" : "Sign in", kind: .primary, expand: true, busy: busy, height: 50) { submit() }
            if busy && app.serverWaking {
                Text("Waking up the server. This can take up to a minute the first time.")
                    .font(PPFont.body(13))
                    .foregroundStyle(c.muted)
            }
            if !register {
                Button("Forgot password?") { showReset = true }
                    .font(PPFont.body(14.5))
                    .foregroundStyle(c.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .padding(EdgeInsets(top: 24, leading: 22, bottom: register ? 22 : 10, trailing: 22))
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(c.paper)
                .shadow(color: Color.black.opacity(c.dark ? 0.4 : 0.07), radius: 20, y: 8)
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(c.line, lineWidth: 1))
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
