import Foundation
import CEngine

/// In-process wrapper around the embedded ipatool engine (Go c-archive + the
/// Unicorn x86 interpreter). Everything runs inside the app sandbox — no helper
/// process, no server.
///
/// On top of the raw bridge this adds *session recovery*: when a store call
/// fails with "not signed in" (Apple expired the ipatool session) and the user
/// has opted in to saved credentials, the engine re-authenticates silently with
/// the stored email/password and retries the call once. The only time the user
/// is asked for anything is a fresh 2FA code, which cannot be stored.
final class StoreEngine: @unchecked Sendable {
    static let shared = StoreEngine()

    private let queue = DispatchQueue(label: "com.gremlin247.snooppeel.engine", qos: .userInitiated)
    private let keychainPassphrase = "snooppeel-local-ipatool-v1"
    private let outputCapacity = 8 << 20

    /// Called when a silent re-login needs a 2FA code it cannot supply, so the
    /// UI can prompt. Returns the recovery outcome for diagnostics.
    var onSessionExpired: (@Sendable () -> Void)?

    static let engineHomeURL: URL = {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        let home = base.appendingPathComponent("SnoopPeelEngine", isDirectory: true)
        try? manager.createDirectory(at: home, withIntermediateDirectories: true)
        return home
    }()

    private init() {
        let home = Self.engineHomeURL
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("HOME", home.path, 1)
        unsetenv("XDG_STATE_HOME")
        unsetenv("XDG_DATA_HOME")
        try? FileManager.default.createDirectory(
            at: home.appendingPathComponent(".ipatool", isDirectory: true),
            withIntermediateDirectories: true)
    }

    struct RawResult { let code: Int32; let output: String }

    private struct EngineLog: Decodable {
        let level: String?
        let message: String?
        let error: String?
        let success: Bool?
        let email: String?
        let name: String?
        let output: String?
        let apps: [StoreApp]?
    }

    // MARK: - Raw bridge

    private func runSync(_ extraArgs: [String]) -> RawResult {
        let args = ["--non-interactive", "--format", "json",
                    "--keychain-passphrase=\(keychainPassphrase)"] + extraArgs
        let payload: [String: Any] = ["home": Self.engineHomeURL.path, "args": args]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: jsonData, encoding: .utf8) else {
            return RawResult(code: 2, output: "")
        }
        var buffer = [CChar](repeating: 0, count: outputCapacity)
        let code = json.withCString { pointer in
            HeyDecryptRun(UnsafeMutablePointer(mutating: pointer), &buffer, Int32(buffer.count))
        }
        return RawResult(code: code, output: String(cString: buffer))
    }

    private func run(_ extraArgs: [String]) async -> RawResult {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.runSync(extraArgs)) }
        }
    }

    // MARK: - Parsing

    private func parseLogs(_ output: String) -> [EngineLog] {
        let decoder = JSONDecoder()
        var logs: [EngineLog] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.hasPrefix("{"), let data = text.data(using: .utf8) else { continue }
            if let entry = try? decoder.decode(EngineLog.self, from: data) { logs.append(entry) }
        }
        return logs
    }

    private func accountFrom(_ logs: [EngineLog]) -> StoreAccount? {
        for entry in logs.reversed() where entry.success == true {
            if let email = entry.email, !email.isEmpty {
                return StoreAccount(signedIn: true, email: email, name: entry.name)
            }
        }
        return nil
    }

    private func summarize(_ logs: [EngineLog], output: String, code: Int32) -> String {
        var parts: [String] = []
        for entry in logs {
            if let error = entry.error, !error.isEmpty { parts.append(error) }
            else if entry.level == "error", let message = entry.message, !message.isEmpty { parts.append(message) }
        }
        if parts.isEmpty {
            let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { parts.append(String(trimmed.prefix(800))) }
        }
        if parts.isEmpty { parts.append("engine exited with code \(code)") }
        return parts.joined(separator: " | ")
    }

    private func classify(_ message: String) -> APIErrorEnvelope {
        let lower = message.lowercased()
        let code: String, userMessage: String, hint: String?
        switch true {
        case lower.contains("2fa code is required"):
            code = "two_factor_required"
            userMessage = "Apple ID two-factor authentication is required."
            hint = "Enter the 6-digit code sent to your devices."
        case lower.contains("auth code"), lower.contains("2fa"), lower.contains("verification code"):
            code = "invalid_two_factor_code"
            userMessage = "That verification code was not accepted."
            hint = "Request a new code and try again."
        case lower.contains("could not be found in the key"), lower.contains("failed to get account"),
             lower.contains("failed to get item"), lower.contains("not signed in"),
             lower.contains("password token expired"), lower.contains("sign in required"):
            code = "not_signed_in"
            userMessage = "Sign in with your Apple ID first."
            hint = "Sign in from the Store or Settings tab."
        case lower.contains("license is required"), lower.contains("license required"):
            code = "license_required"
            userMessage = "This Apple ID does not own this app."
            hint = "Get the app in the App Store with the same Apple ID, then try again."
        case lower.contains("app not found"):
            code = "app_not_found"
            userMessage = "The App Store did not return that app."
            hint = "Check the bundle identifier or search again."
        case lower.contains("invalid credentials"), lower.contains("incorrect"), lower.contains("wrong password"),
             lower.contains("bad login"), lower.contains("authentication failed"), lower.contains("could not sign in"),
             lower.contains("password was"), lower.contains("password is"), lower.contains("account or password"):
            code = "invalid_credentials"
            userMessage = "Apple ID or password was not accepted."
            hint = "Check your Apple ID and password, then try again."
        default:
            code = "store_engine_failed"
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            let short = detail.count > 320 ? String(detail.prefix(320)) + "…" : detail
            userMessage = short.isEmpty ? "The store request failed." : "Store error: \(short)"
            hint = "Check your connection, then try again. Details are in Settings → Diagnostics."
        }
        return APIErrorEnvelope(code: code, message: userMessage, hint: hint, raw: message)
    }

    private func failure(_ logs: [EngineLog], _ result: RawResult) -> APIErrorEnvelope {
        classify(summarize(logs, output: result.output, code: result.code))
    }

    // MARK: - Session recovery

    /// Runs `operation`. If it throws `not_signed_in` and saved credentials
    /// exist, silently re-logs in and retries once. Re-login that needs a 2FA
    /// code surfaces normally so the UI can prompt.
    private func withSession<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch let error as APIErrorEnvelope where error.code == "not_signed_in" {
            guard CredentialStore.isEnabled, let saved = CredentialStore.load() else { throw error }
            let result = try await rawLogin(email: saved.email, password: saved.password, code: nil)
            if result.requiresTwoFactor {
                onSessionExpired?()
                throw APIErrorEnvelope(
                    code: "two_factor_required",
                    message: "Your App Store session expired.",
                    hint: "Enter the 6-digit code to sign back in — your Apple ID is remembered.")
            }
            guard result.isAuthenticated else { throw error }
            return try await operation()
        }
    }

    // MARK: - Auth

    private func rawLogin(email: String, password: String, code: String?) async throws -> AuthResult {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty else {
            throw APIErrorEnvelope(code: "missing_email", message: "Enter your Apple ID.")
        }
        guard !password.isEmpty else {
            throw APIErrorEnvelope(code: "missing_password", message: "Enter your Apple ID password.")
        }
        var args = ["auth", "login", "--email=\(trimmedEmail)", "--password=\(password)"]
        if let code, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args.append("--auth-code=\(code.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        let result = await run(args)
        let logs = parseLogs(result.output)
        if let account = accountFrom(logs) {
            return AuthResult(state: "authenticated", account: account, message: nil)
        }
        if logs.contains(where: { ($0.message ?? "").lowercased().contains("2fa code is required") }) {
            return AuthResult(state: "twofa_required", account: nil,
                              message: "Enter the 6-digit code sent to your devices.")
        }
        throw failure(logs, result)
    }

    func accountInfo() async throws -> StoreAccount {
        let result = await run(["auth", "info"])
        let logs = parseLogs(result.output)
        if result.code == 0, let account = accountFrom(logs) { return account }
        let error = failure(logs, result)
        if error.code == "not_signed_in" { return .signedOut }
        throw error
    }

    /// Interactive login (called from the sign-in sheet). On success, if the
    /// user opted in, the credentials are persisted for silent recovery.
    func login(email: String, password: String, code: String?) async throws -> AuthResult {
        let result = try await rawLogin(email: email, password: password, code: code)
        if result.isAuthenticated, CredentialStore.isEnabled {
            CredentialStore.save(StoredCredentials(email: email, password: password))
        }
        return result
    }

    func logout() async throws {
        let result = await run(["auth", "revoke"])
        CredentialStore.clear()
        if result.code == 0 { return }
        let error = failure(parseLogs(result.output), result)
        if error.code == "not_signed_in" { return }
        throw error
    }

    // MARK: - Catalogue

    func search(term: String, limit: Int = 25) async throws -> [StoreApp] {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return try await withSession {
            let result = await run(["search", "--limit=\(limit)", "--platform=iphone", "--", query])
            let logs = parseLogs(result.output)
            if result.code != 0 { throw failure(logs, result) }
            return logs.reversed().compactMap(\.apps).first ?? []
        }
    }

    func ownedApps() async throws -> [StoreApp] {
        try await withSession {
            let result = await run(["list-purchases", "--platform=iphone", "--page=1", "--max-results=5000"])
            let logs = parseLogs(result.output)
            if result.code != 0 { throw failure(logs, result) }
            return logs.reversed().compactMap(\.apps).first ?? []
        }
    }

    func commercePayments() async throws -> CommerceHistoryResult {
        try await withSession {
            let result = await run(["__commerce_history"])
            if result.code != 0 { throw failure(parseLogs(result.output), result) }
            let candidates = result.output
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.hasPrefix("{") && $0.hasSuffix("}") }
            guard let line = candidates.last, let data = line.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(CommerceHistoryResult.self, from: data) else {
                throw APIErrorEnvelope(code: "purchase_history_unavailable",
                                       message: "Purchase history returned no usable data.",
                                       hint: "Falling back to App Store listing prices.")
            }
            if let error = decoded.error, !error.isEmpty {
                throw APIErrorEnvelope(code: "purchase_history_unavailable", message: error, hint: nil, raw: line)
            }
            return decoded
        }
    }

    @discardableResult
    func download(appID: Int64?, bundleID: String?, outputURL: URL) async throws -> URL {
        try await withSession {
            var args = ["download", "--platform=iphone", "--purchase", "--output=\(outputURL.path)"]
            if let bundleID, !bundleID.isEmpty { args.append("--bundle-identifier=\(bundleID)") }
            if let appID, appID != 0 { args.append("--app-id=\(appID)") }
            let result = await run(args)
            let logs = parseLogs(result.output)
            if result.code != 0 { throw failure(logs, result) }
            var produced = outputURL
            if let reported = logs.reversed().compactMap(\.output).first(where: { !$0.isEmpty }) {
                produced = URL(fileURLWithPath: reported)
            }
            guard FileManager.default.fileExists(atPath: produced.path),
                  let attrs = try? FileManager.default.attributesOfItem(atPath: produced.path),
                  let size = attrs[.size] as? NSNumber, size.int64Value > 0 else {
                throw APIErrorEnvelope(code: "download_failed", message: "No IPA was produced.",
                                       hint: "Try again, or check Settings → Diagnostics.")
            }
            return produced
        }
    }
}
