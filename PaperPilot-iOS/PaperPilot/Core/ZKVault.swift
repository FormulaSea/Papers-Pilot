import Foundation
import CryptoKit
import CommonCrypto

/// The recovery-key vault, byte-for-byte compatible with the website
/// (`zk_crypto.js`) and the Android app: PBKDF2-SHA256 then HKDF for the password
/// key, AES-256-GCM to wrap the vault key, Ed25519 to prove you hold the recovery key.
/// Nothing secret is stored or logged; keys live only for the length of one call.
enum ZK {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    static var defaultKDF: [String: Any] { ["alg": "PBKDF2-SHA256", "iterations": 600000, "dkLen": 32] }

    static func random(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return Data(bytes)
    }

    // MARK: Recovery key text (Crockford base32 in groups of four)

    static func formatRecoveryKey(_ data: Data) -> String {
        var bits = 0
        var value: UInt32 = 0
        var raw = ""
        for byte in data {
            value = ((value << 8) | UInt32(byte)) & 0xFFFFFF
            bits += 8
            while bits >= 5 {
                bits -= 5
                raw.append(alphabet[Int((value >> UInt32(bits)) & 31)])
            }
        }
        if bits > 0 {
            raw.append(alphabet[Int((value << UInt32(5 - bits)) & 31)])
        }
        var groups: [String] = []
        var rest = Substring(raw)
        while !rest.isEmpty {
            groups.append(String(rest.prefix(4)))
            rest = rest.dropFirst(4)
        }
        return groups.joined(separator: "-")
    }

    static func parseRecoveryKey(_ input: String) throws -> Data {
        var clean = ""
        for ch in input.uppercased() {
            guard ch.isASCII, ch.isLetter || ch.isNumber else { continue }
            if ch == "O" {
                clean.append("0")
            } else if ch == "I" || ch == "L" {
                clean.append("1")
            } else {
                clean.append(ch)
            }
        }
        var bits = 0
        var value: UInt32 = 0
        var out: [UInt8] = []
        for ch in clean {
            guard let index = alphabet.firstIndex(of: ch) else {
                throw Failure(message: "That recovery key has a character that isn't allowed.")
            }
            value = ((value << 5) | UInt32(index)) & 0xFFFFFF
            bits += 5
            while bits >= 8 {
                bits -= 8
                out.append(UInt8((value >> UInt32(bits)) & 255))
            }
        }
        if out.count < 32 {
            throw Failure(message: "That recovery key is too short. Check that you typed all of it.")
        }
        return Data(out.prefix(32))
    }

    // MARK: Building blocks

    private static func quoted(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    /// JSON with sorted keys and no spaces, the form the server signs over.
    static func canonicalJSON(_ value: Any) -> String {
        if let dict = value as? [String: Any] {
            let parts = dict.keys.sorted().map { quoted($0) + ":" + canonicalJSON(dict[$0] as Any) }
            return "{" + parts.joined(separator: ",") + "}"
        }
        if let list = value as? [Any] {
            return "[" + list.map { canonicalJSON($0) }.joined(separator: ",") + "]"
        }
        if let text = value as? String { return quoted(text) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            if number.doubleValue == Double(number.int64Value) { return "\(number.int64Value)" }
            return "\(number.doubleValue)"
        }
        return "null"
    }

    static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func hkdf(_ ikm: Data, info: String, salt: Data? = nil) -> Data {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: salt ?? Data(repeating: 0, count: 32),
            info: Data(info.utf8),
            outputByteCount: 32
        )
        return key.withUnsafeBytes { Data($0) }
    }

    static func pbkdf2(_ password: String, salt: Data, iterations: Int) -> Data? {
        let pass = Array(password.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { (saltPtr: UnsafeRawBufferPointer) -> Int32 in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                pass.map { Int8(bitPattern: $0) },
                pass.count,
                saltPtr.bindMemory(to: UInt8.self).baseAddress,
                salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                UInt32(max(1, iterations)),
                &out,
                out.count
            )
        }
        return status == kCCSuccess ? Data(out) : nil
    }

    static func passwordKey(_ password: String, salt: Data, params: J) throws -> Data {
        let iterations = params["iterations"].int(600000)
        guard let seed = pbkdf2(password, salt: salt, iterations: iterations) else {
            throw Failure(message: "Couldn't prepare the password key on this device.")
        }
        return hkdf(seed, info: "pp-kek-pw-v1", salt: salt)
    }

    static func recoveryKeys(_ seed: Data) throws -> (wrapKey: Data, signer: Curve25519.Signing.PrivateKey) {
        let wrapKey = hkdf(seed, info: "pp-kek-rk-v1")
        let signer = try Curve25519.Signing.PrivateKey(rawRepresentation: hkdf(seed, info: "pp-ed25519-rec-v1"))
        return (wrapKey, signer)
    }

    /// AES-256-GCM in the website's wire format: base64 IV, and ciphertext followed by the 16-byte tag.
    static func seal(_ key: Data, _ plaintext: Data, aad: String, epoch: Int) throws -> [String: Any] {
        let nonce = try AES.GCM.Nonce(data: random(12))
        let box = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key), nonce: nonce, authenticating: Data(aad.utf8))
        let iv = nonce.withUnsafeBytes { Data($0) }
        return [
            "e2ee": 1,
            "alg": "A256GCM",
            "kid": epoch,
            "iv": iv.base64EncodedString(),
            "ct": (box.ciphertext + box.tag).base64EncodedString(),
        ]
    }

    static func open(_ key: Data, _ envelope: J, aad: String) throws -> Data {
        guard let iv = Data(base64Encoded: envelope["iv"].string),
              let combined = Data(base64Encoded: envelope["ct"].string),
              combined.count >= 16 else {
            throw Failure(message: "The saved key is damaged.")
        }
        let box = try AES.GCM.SealedBox(
            nonce: AES.GCM.Nonce(data: iv),
            ciphertext: combined.prefix(combined.count - 16),
            tag: combined.suffix(16)
        )
        return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Data(aad.utf8))
    }

    // MARK: What the app does with it

    static func normalizedUsername(_ username: String) -> String {
        var s = username.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix("@") { s.removeFirst() }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func isEnrolled(_ api: API) async throws -> Bool {
        try await api.get("/api/auth/zk/status")["enrolled"].bool
    }

    /// For a password change: the vault key re-wrapped under the new password.
    /// Returns nil when the account has no recovery key. Throws, and so stops the
    /// change, if the vault can't be opened with the current password.
    static func rewrap(api: API, username: String, current: String, new: String) async throws -> [String: Any]? {
        let name = normalizedUsername(username)
        let status = try await api.get("/api/auth/zk/status")
        if !status["enrolled"].bool { return nil }
        let vault = status["vault"]
        guard let salt = Data(base64Encoded: vault["kdf_salt_b64"].string) else {
            throw Failure(message: "Your recovery setup couldn't be read. Change your password on the website instead.")
        }
        let epoch = vault["key_epoch"].int(1)
        return try await Task.detached(priority: .userInitiated) { () throws -> [String: Any] in
            let oldKey = try passwordKey(current, salt: salt, params: vault["kdf_params"])
            let vaultKey: Data
            do {
                vaultKey = try open(oldKey, vault["wrapped_vmk_pw"], aad: "pp-vmk-pw-v1|\(name)")
            } catch {
                throw Failure(message: "Your current password is not correct.")
            }
            let newSalt = random(16)
            let newKey = try passwordKey(new, salt: newSalt, params: J(defaultKDF))
            let wrapped = try seal(newKey, vaultKey, aad: "pp-vmk-pw-v1|\(name)", epoch: epoch)
            // Prove the new wrapper opens before anything is sent.
            let check = try open(newKey, J(wrapped), aad: "pp-vmk-pw-v1|\(name)")
            if check != vaultKey { throw Failure(message: "Couldn't prepare the new key. Nothing was changed.") }
            return ["kdf_salt_b64": newSalt.base64EncodedString(), "kdf_params": defaultKDF, "wrapped_vmk_pw": wrapped]
        }.value
    }

    /// Creates (or rotates) the recovery key and returns it once. Never stored locally.
    /// When rotating an already-enrolled vault, preserves the existing VMK so encrypted containers stay readable.
    static func enroll(api: API, username: String, password: String) async throws -> String {
        let name = normalizedUsername(username)
        // A failed status read must abort: treating it as "not enrolled" would replace an existing vault key.
        let status = try await api.get("/api/auth/zk/status")
        if !status["enrolled"].exists {
            throw Failure(message: "Couldn't check your recovery key status. Nothing was changed. Please try again.")
        }
        let enrolled = status["enrolled"].bool
        if enrolled && !status["vault"].exists {
            throw Failure(message: "Couldn't read your saved key. Nothing was changed. Please try again.")
        }
        let existingVault: J? = enrolled ? status["vault"] : nil
        let prepared = try await Task.detached(priority: .userInitiated) { () throws -> (String, [String: Any]) in
            var vaultKey = random(32)
            var nextEpoch = 1
            if let vault = existingVault {
                // Enrolled but unreadable: never fall back to a fresh random key.
                guard let oldSalt = Data(base64Encoded: vault["kdf_salt_b64"].string), !oldSalt.isEmpty else {
                    throw Failure(message: "Couldn't read your saved key. Nothing was changed. Please try again.")
                }
                let oldKey = try passwordKey(password, salt: oldSalt, params: vault["kdf_params"])
                do {
                    vaultKey = try open(oldKey, vault["wrapped_vmk_pw"], aad: "pp-vmk-pw-v1|\(name)")
                    nextEpoch = max(1, vault["key_epoch"].int(1) + 1)
                } catch {
                    throw Failure(message: "Your current password is not correct.")
                }
            }
            let seed = random(32)
            let salt = random(16)
            let passKey = try passwordKey(password, salt: salt, params: J(defaultKDF))
            let rec = try recoveryKeys(seed)
            let wrappedPw = try seal(passKey, vaultKey, aad: "pp-vmk-pw-v1|\(name)", epoch: nextEpoch)
            let wrappedRk = try seal(rec.wrapKey, vaultKey, aad: "pp-vmk-rk-v1|\(name)", epoch: nextEpoch)
            let text = formatRecoveryKey(seed)
            // The printed key must read back to the same bytes and open the vault.
            let back = try recoveryKeys(try parseRecoveryKey(text))
            let check = try open(back.wrapKey, J(wrappedRk), aad: "pp-vmk-rk-v1|\(name)")
            if check != vaultKey { throw Failure(message: "Couldn't create a working recovery key. Nothing was changed.") }
            let body: [String: Any] = [
                "current_password": password,
                "kdf_salt_b64": salt.base64EncodedString(),
                "kdf_params": defaultKDF,
                "recovery_pub_b64": rec.signer.publicKey.rawRepresentation.base64EncodedString(),
                "wrapped_vmk_pw": wrappedPw,
                "wrapped_vmk_rk": wrappedRk,
                "e2ee_enabled": true,
            ]
            return (text, body)
        }.value
        _ = try await api.post("/api/auth/zk/setup", prepared.1)
        return prepared.0
    }

    /// Sets a new password using the recovery key, without being signed in.
    static func reset(api: API, username: String, recoveryKey: String, newPassword: String) async throws {
        let name = normalizedUsername(username)
        let seed = try parseRecoveryKey(recoveryKey)
        let challenge = try await api.post("/api/auth/recovery/challenge", ["username": name])
        let nonce = challenge["nonce"].string
        let epoch = challenge["key_epoch"].int(1)
        if nonce.isEmpty { throw Failure(message: "This account has no recovery key set up.") }
        let body = try await Task.detached(priority: .userInitiated) { () throws -> [String: Any] in
            let rec = try recoveryKeys(seed)
            let vaultKey: Data
            do {
                vaultKey = try open(rec.wrapKey, challenge["wrapped_vmk_rk"], aad: "pp-vmk-rk-v1|\(name)")
            } catch {
                throw Failure(message: "That recovery key doesn't match this account.")
            }
            let newSalt = random(16)
            let newKey = try passwordKey(newPassword, salt: newSalt, params: J(defaultKDF))
            let wrapped = try seal(newKey, vaultKey, aad: "pp-vmk-pw-v1|\(name)", epoch: epoch + 1)
            let message = "PP-RESET-v1|\(name)|\(nonce.trimmingCharacters(in: .whitespaces))|\(epoch)|\(sha256Hex(newPassword))|\(sha256Hex(canonicalJSON(wrapped)))"
            let signature = try rec.signer.signature(for: Data(message.utf8))
            return [
                "username": name,
                "nonce": nonce,
                "key_epoch": epoch,
                "new_password": newPassword,
                "new_kdf_salt_b64": newSalt.base64EncodedString(),
                "new_kdf_params": defaultKDF,
                "new_wrapped_vmk_pw": wrapped,
                "sig_b64": signature.base64EncodedString(),
            ]
        }.value
        _ = try await api.post("/api/auth/recovery/complete", body)
    }

    #if DEBUG
    /// Fixed inputs with known answers (computed with Python's `cryptography`), printed by the build check.
    static func selfTest() -> [String] {
        var lines: [String] = []
        let salt = Data((0..<16).map { UInt8($0) })
        let seed = Data((0..<32).map { UInt8($0) })
        do {
            let kek = try passwordKey("correct horse", salt: salt, params: J(defaultKDF))
            lines.append("kek " + kek.map { String(format: "%02x", $0) }.joined())
            let rec = try recoveryKeys(seed)
            lines.append("recKek " + rec.wrapKey.map { String(format: "%02x", $0) }.joined())
            lines.append("edPub " + rec.signer.publicKey.rawRepresentation.map { String(format: "%02x", $0) }.joined())
            lines.append("rk " + formatRecoveryKey(seed))
            lines.append("rkRoundTrip \(try parseRecoveryKey(formatRecoveryKey(seed)) == seed)")
            let envelope: [String: Any] = ["e2ee": 1, "alg": "A256GCM", "kid": 1, "iv": "ZGVmZ2hpamtsbW5v", "ct": "nondxfPIt9dsbpgzovVYDADvQnqRprwcgq1IeG7qdFMFYkAGh/KvtjZtOyUA333z"]
            let opened = try open(rec.wrapKey, J(envelope), aad: "pp-vmk-rk-v1|kerem")
            lines.append("openPython \(opened == Data(repeating: 0xAB, count: 32))")
            let sealed = try seal(kek, Data(repeating: 0xCD, count: 32), aad: "pp-vmk-pw-v1|kerem", epoch: 3)
            lines.append("sealed " + canonicalJSON(sealed))
            let signature = try rec.signer.signature(for: Data("PP-RESET-v1|kerem|test".utf8))
            lines.append("sig " + signature.base64EncodedString())
        } catch {
            lines.append("error \(error)")
        }
        return lines
    }
    #endif
}
