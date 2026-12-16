import SwiftUI
import UIKit

/// Sign-in in the v5 language: a large title, a boarding pass that turns over when you
/// switch between signing in and joining a class (its back shows the class code as you
/// type it), and the form as one grouped list with one dark button under it.
struct LoginView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Field: Hashable { case invite, name, username, password, password2 }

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
    @State private var shake: CGFloat = 0
    @FocusState private var focus: Field?

    /// Large text: each label goes above its field instead of beside it.
    private var bigText: Bool { typeSize >= .xxLarge }

    /// The fields in the order Next walks through them.
    private var order: [Field] {
        register ? [.invite, .name, .username, .password, .password2] : [.username, .password]
    }

    var body: some View {
        ZStack {
            NavChartBackground()
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        LargeTitle(register ? "Join your class" : "Welcome back", subtitle: "PaperPilot") {
                            BrandMark(size: 36)
                        }
                        // On a short phone the pass stays small so the form is reachable. The screen's
                        // height, not this view's: the keyboard would shrink the view and make it jump.
                        pass(compact: UIScreen.main.bounds.height < 720 || bigText)
                        Segmented(options: [(false, "Sign in"), (true, "Join with invite")], value: modeBinding)
                        form
                        if let error = error {
                            Text(error)
                                .font(PPFont.body(14))
                                .foregroundStyle(c.bad)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(c.badSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .modifier(Shake(travel: shake))
                                .transition(.opacity)
                        }
                        PPButton(register ? "Join PaperPilot" : "Sign in", kind: .primary, expand: true, busy: busy, height: 52) { submit() }
                        if busy && app.serverWaking {
                            Text("Waking up the server. This can take up to a minute the first time.")
                                .font(PPFont.body(13))
                                .foregroundStyle(c.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !register {
                            Button("Forgot password?") { showReset = true }
                                .font(PPFont.body(14, .medium))
                                .foregroundStyle(c.muted)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                    }
                    .frame(maxWidth: 460)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 20)
                    // Centred on tall screens (iPad); scrolls on phones.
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

    /// Switching mode clears an old error and gives a small tick.
    private var modeBinding: Binding<Bool> {
        Binding(
            get: { register },
            set: { new in
                guard new != register else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                error = nil
                register = new
            }
        )
    }

    // MARK: The pass

    private func pass(compact: Bool) -> some View {
        FlipCard(flipped: register) {
            face(compact: compact) {
                HStack {
                    MonoLabel("Boarding pass · IB Diploma", color: c.accent)
                    Spacer()
                    Text("PP 2027").font(PPFont.mono(11)).foregroundStyle(c.muted)
                }
                RouteArc(from: "STUCK", fromSub: "the topic you keep missing", to: "SURE", toSub: "a 7 on exam day")
                    .padding(.top, 14)
            }
        } back: {
            face(compact: compact) {
                HStack {
                    MonoLabel("New passenger · Join", color: c.accent)
                    Spacer()
                    Text("SEAT 7A").font(PPFont.mono(11)).foregroundStyle(c.muted)
                }
                Text("CLASS CODE")
                    .font(PPFont.mono(10.5))
                    .foregroundStyle(c.muted)
                    .padding(.top, 14)
                Text(invite.isEmpty ? "· · · · · ·" : invite.uppercased())
                    .font(PPFont.mono(28, .semibold))
                    .foregroundStyle(invite.isEmpty ? c.muted : c.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .animation(.easeOut(duration: 0.15), value: invite)
                Text("From your teacher. It puts you in their class.")
                    .font(PPFont.body(13))
                    .foregroundStyle(c.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            .accessibilityElement(children: .combine)
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : Flip.turn, value: register)
    }

    /// One side of the pass: the v5 card, with a barcode at the foot when there is room.
    private func face<Content: View>(compact: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
            if !compact {
                Spacer(minLength: 14)
                Barcode(height: 26).accessibilityHidden(true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .v5Card(c)
    }

    // MARK: The form

    private var form: some View {
        V5List {
            if register {
                row("Class code", .invite) {
                    TextField("From your teacher", text: $invite)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .modifier(NextField(focus: $focus, field: .invite, last: order.last == .invite) { advance(from: .invite) })
                }
                row("Name", .name) {
                    TextField("Shown to your teacher", text: $displayName)
                        .textContentType(.name)
                        .modifier(NextField(focus: $focus, field: .name, last: order.last == .name) { advance(from: .name) })
                }
            }
            row("Username", .username) {
                TextField("Username", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .modifier(NextField(focus: $focus, field: .username, last: order.last == .username) { advance(from: .username) })
            }
            row("Password", .password, last: !register) {
                HStack(spacing: 4) {
                    secret(register ? "At least 8 characters" : "Password", text: $password, field: .password)
                    Button {
                        let wasHere = focus
                        showPassword.toggle()
                        // the field is swapped for its twin; keep the cursor in it
                        if let wasHere = wasHere { DispatchQueue.main.async { focus = wasHere } }
                    } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(c.muted)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showPassword ? "Hide password" : "Show password")
                }
            }
            if register {
                row("Confirm", .password2, last: true) {
                    secret("Same password again", text: $password2, field: .password2)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: register)
    }

    /// A password field that the eye button can show as plain text.
    @ViewBuilder
    private func secret(_ placeholder: String, text: Binding<String>, field: Field) -> some View {
        Group {
            if showPassword {
                TextField(placeholder, text: text)
            } else {
                SecureField(placeholder, text: text)
            }
        }
        .textContentType(register ? .newPassword : .password)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .modifier(NextField(focus: $focus, field: field, last: order.last == field) { advance(from: field) })
    }

    /// A row of the grouped list: the label beside the field, or above it with large text.
    private func row<Content: View>(_ label: String, _ field: Field, last: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
        let layout = bigText ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(label)
                .font(PPFont.body(15, .medium))
                .foregroundStyle(c.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: bigText ? nil : 96, alignment: .leading)
                // tapping the label also puts the cursor in the field
                .contentShape(Rectangle())
                .onTapGesture { focus = field }
            content()
                .font(PPFont.body(16))
                .foregroundStyle(c.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, bigText ? 10 : 0)
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(c.line).frame(height: 1).padding(.leading, 16) }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func advance(from field: Field) {
        if let i = order.firstIndex(of: field), i + 1 < order.count {
            focus = order[i + 1]
        } else {
            submit()
        }
    }

    // MARK: Submitting

    private func fail(_ message: String) {
        error = message
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        UIAccessibility.post(notification: .announcement, argument: message)
        if !reduceMotion {
            // after the message is on screen, so the first one shakes too
            DispatchQueue.main.async { withAnimation(.linear(duration: 0.4)) { shake += 1 } }
        }
    }

    private func submit() {
        guard !busy else { return }
        let user = username.trimmingCharacters(in: .whitespaces)
        if user.isEmpty || password.isEmpty {
            fail("Enter your username and password.")
            return
        }
        var body: [String: Any] = ["username": user, "password": password]
        if register {
            if password.count < 8 {
                fail("Use a password with at least 8 characters.")
                return
            }
            if password != password2 {
                fail("The two passwords don't match.")
                return
            }
            body["invite_code"] = invite.trimmingCharacters(in: .whitespaces).uppercased()
            body["display_name"] = displayName.trimmingCharacters(in: .whitespaces)
        }
        error = nil
        focus = nil
        busy = true
        let isRegister = register
        Task {
            do {
                try await app.signIn(register: isRegister, body: body)
            } catch {
                fail(error.localizedDescription)
            }
            busy = false
        }
    }
}

/// A field's place in the Next order: it takes the focus for its case, and Return moves on
/// (or signs in from the last one).
private struct NextField<F: Hashable>: ViewModifier {
    var focus: FocusState<F?>.Binding
    let field: F
    let last: Bool
    let onNext: () -> Void

    func body(content: Content) -> some View {
        content
            .focused(focus, equals: field)
            .submitLabel(last ? .go : .next)
            .onSubmit(onNext)
    }
}

/// A short side-to-side shake that ends where it started (sin of a whole number of turns).
private struct Shake: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 6 * sin(travel * .pi * 4), y: 0))
    }
}
