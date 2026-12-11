import SwiftUI
import UIKit

private struct ErrorBox: View {
    @Environment(\.pp) private var c
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(c.bad)
            Text(text).font(PPFont.body(14)).foregroundStyle(c.ink).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(c.badSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Change your password while signed in. If the account has a recovery key, the
/// key that protects your saved notes is re-wrapped under the new password first.
struct ChangePasswordSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    SecureField("Current password", text: $current)
                        .textContentType(.password)
                        .ppField(c)
                    SecureField("New password", text: $new)
                        .textContentType(.newPassword)
                        .ppField(c)
                    SecureField("New password again", text: $confirm)
                        .textContentType(.newPassword)
                        .ppField(c)
                    if let error = error { ErrorBox(text: error) }
                    PPButton("Change password", kind: .primary, expand: true, busy: busy, height: 50) {
                        Task { await submit() }
                    }
                    Text("This can take a few seconds while the phone prepares your key.")
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Change password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func submit() async {
        if busy { return }
        if current.isEmpty || new.isEmpty {
            error = "Enter your current password and a new one."
            return
        }
        if new != confirm {
            error = "The new passwords don't match."
            return
        }
        if new == current {
            error = "The new password is the same as the current one."
            return
        }
        if new.count < 8 {
            error = "Use a password with at least 8 characters."
            return
        }
        busy = true
        error = nil
        do {
            var body: [String: Any] = ["current_password": current, "new_password": new]
            if let rewrap = try await ZK.rewrap(api: app.api, username: app.user?.username ?? "", current: current, new: new) {
                body["zk_rewrap"] = rewrap
            }
            _ = try await app.api.post("/api/auth/password", body)
            app.show("Password changed")
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

/// Create the recovery key: the only way back in if the password is forgotten.
struct RecoveryKeySheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss

    @State private var enrolled: Bool?
    @State private var password = ""
    @State private var key: String?
    @State private var savedIt = false
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let key = key {
                        created(key)
                    } else if enrolled == nil {
                        if let error = error {
                            MessageView(title: "Couldn't check your recovery key", message: error, actionLabel: "Try again") {
                                Task { await check() }
                            }
                        } else {
                            LoadingView()
                        }
                    } else if enrolled == true {
                        active
                    } else {
                        setup
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Recovery key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if key == nil {
                        Button("Close") { dismiss() }.disabled(busy)
                    }
                }
            }
        }
        .interactiveDismissDisabled(key != nil || busy)
        .task { await check() }
    }

    private func check() async {
        error = nil
        if app.api.demo {
            enrolled = false
            return
        }
        do {
            enrolled = try await ZK.isEnrolled(app.api)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var active: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Your recovery key is set up", systemImage: "checkmark.shield.fill")
                .font(PPFont.body(16, .semibold))
                .foregroundStyle(c.ok)
            Text("If you forget your password, choose \"Forgot password?\" on the sign-in screen and enter the key you saved. The key can't be shown again, because it was never stored.")
                .font(PPFont.body(15))
                .foregroundStyle(c.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Rectangle().fill(c.line).frame(height: 1).padding(.vertical, 4)
            MonoLabel("Replace recovery key")
            Text("Lost your copy? Enter your current password to generate a new recovery key. Your old key will stop working immediately.")
                .font(PPFont.body(14))
                .foregroundStyle(c.muted)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Current password", text: $password)
                .textContentType(.password)
                .ppField(c)
            if let error = error { ErrorBox(text: error) }
            PPButton("Generate new recovery key", icon: "arrow.triangle.2.circlepath", expand: true, busy: busy, height: 48) {
                Task { await create() }
            }
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("A recovery key lets you set a new password yourself and keeps your saved notes readable only by you.")
                .font(PPFont.body(15))
                .foregroundStyle(c.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Text("It is shown once. Nobody, including your teachers, can recover it for you.")
                .font(PPFont.body(15, .semibold))
                .foregroundStyle(c.ink)
                .fixedSize(horizontal: false, vertical: true)
            SecureField("Your password", text: $password)
                .textContentType(.password)
                .ppField(c)
            if let error = error { ErrorBox(text: error) }
            PPButton("Create recovery key", kind: .primary, icon: "key", expand: true, busy: busy, height: 50) {
                Task { await create() }
            }
        }
    }

    private func created(_ key: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Save this key now", systemImage: "key.fill")
                .font(PPFont.body(16, .semibold))
                .foregroundStyle(c.ink)
            Text(key)
                .font(PPFont.mono(15, .semibold))
                .foregroundStyle(c.ink)
                .lineSpacing(6)
                .textSelection(.enabled)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(c.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("Recovery key")
                .accessibilityValue(key)
            HStack(spacing: 10) {
                PPButton("Copy", icon: "doc.on.doc", expand: true) {
                    UIPasteboard.general.string = key
                    app.show("Recovery key copied")
                }
                ShareLink(item: key) {
                    Label("Save or share", systemImage: "square.and.arrow.up")
                        .font(PPFont.body(15, .semibold))
                        .foregroundStyle(c.ink)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.line2, lineWidth: 1))
                }
            }
            Text("Keep it somewhere safe that isn't only this \(PPDevice.noun): a password manager, or written down at home. It won't be shown again.")
                .font(PPFont.body(14))
                .foregroundStyle(c.ink2)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $savedIt) {
                Text("I have saved my recovery key").font(PPFont.body(15)).foregroundStyle(c.ink)
            }
            .tint(c.accent)
            PPButton("Done", kind: .primary, expand: true, height: 50) { dismiss() }
                .disabled(!savedIt)
                .opacity(savedIt ? 1 : 0.4)
        }
    }

    private func create() async {
        if busy { return }
        if password.isEmpty {
            error = "Enter your password to create the key."
            return
        }
        busy = true
        error = nil
        do {
            let made = try await ZK.enroll(api: app.api, username: app.user?.username ?? "", password: password)
            password = ""
            key = made
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}

/// Forgot password: set a new one with the recovery key.
struct ResetPasswordSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.pp) private var c
    @Environment(\.dismiss) private var dismiss

    @State var username: String
    @State private var key = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Enter the recovery key you saved when you set it up. Your notes and progress stay as they are.")
                        .font(PPFont.body(15))
                        .foregroundStyle(c.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.username)
                        .ppField(c)
                    TextField("Recovery key", text: $key, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(PPFont.mono(14))
                        .foregroundStyle(c.ink)
                        .padding(14)
                        .background(c.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(c.line2, lineWidth: 1))
                    SecureField("New password", text: $new)
                        .textContentType(.newPassword)
                        .ppField(c)
                    SecureField("New password again", text: $confirm)
                        .textContentType(.newPassword)
                        .ppField(c)
                    if let error = error { ErrorBox(text: error) }
                    PPButton("Set new password", kind: .primary, expand: true, busy: busy, height: 50) {
                        Task { await submit() }
                    }
                    Text("No recovery key? Ask your teacher to reset your password.")
                        .font(PPFont.body(13))
                        .foregroundStyle(c.muted)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(c.bg.ignoresSafeArea())
            .navigationTitle("Forgot password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func submit() async {
        if busy { return }
        let name = ZK.normalizedUsername(username)
        if name.isEmpty || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || new.isEmpty {
            error = "Fill in your username, recovery key and a new password."
            return
        }
        if new != confirm {
            error = "The new passwords don't match."
            return
        }
        if new.count < 8 {
            error = "Use a password with at least 8 characters."
            return
        }
        busy = true
        error = nil
        do {
            try await ZK.reset(api: app.api, username: name, recoveryKey: key, newPassword: new)
            try await app.signIn(register: false, body: ["username": name, "password": new])
            app.show("Password changed. You're signed in.")
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
        busy = false
    }
}
