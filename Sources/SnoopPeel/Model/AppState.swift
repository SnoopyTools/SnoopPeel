import Foundation
import SwiftUI

/// Thread-safe cancellation flag shared with background decrypt work.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

@MainActor
final class AppState: ObservableObject {
    // Account
    @Published var account: StoreAccount = .signedOut
    @Published var saveLogin: Bool = CredentialStore.isEnabled
    @Published var cloudKitFix: Bool = (UserDefaults.standard.object(forKey: "SnoopPeel.cloudKitFix") as? Bool) ?? true
    @Published var showSignIn = false
    @Published var sessionExpiredNeeds2FA = false

    // Staging
    @Published var staging: StagingInfo = .unresolved
    @Published var isResolvingStaging = false
    @Published var diagnostics: [String] = []

    // Owned apps + search
    @Published var ownedApps: [OwnedApp] = []
    @Published var isLoadingOwned = false
    @Published var ownedError: String?
    @Published var ownedLoaded = false
    @Published var searchResults: [StoreApp] = []
    @Published var isSearching = false
    @Published var searchError: String?

    // Decrypt queue
    @Published var jobs: [DecryptJob] = []
    @Published var activeJobID: String?
    @Published var jobLog: [DecryptLogLine] = []
    @Published var completed: [String: LibraryItem] = [:]
    private var isDraining = false

    // Library
    @Published var library: [LibraryItem] = []

    // Banner
    @Published var banner: String?

    private let engine = StoreEngine.shared
    private var searchGen = 0
    private var didBootstrap = false
    private var cancelFlags: [String: CancelFlag] = [:]

    init() {
        library = Library.scan()
        engine.onSessionExpired = { [weak self] in
            Task { @MainActor in self?.sessionExpiredNeeds2FA = true; self?.showSignIn = true }
        }
    }

    // MARK: - Lifecycle

    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        refreshLibrary()
        await resolveStaging()
        await refreshAccount()
        // Auto sign-in: session dead but the user asked us to remember them.
        if !account.signedIn, saveLogin, let saved = CredentialStore.load() {
            await attemptSilentLogin(saved)
        }
    }

    func refreshLibrary() { library = Library.scan() }

    func resolveStaging() async {
        guard !isResolvingStaging else { return }
        isResolvingStaging = true
        diag("Resolving FairPlay staging path…")
        let info = await Task.detached(priority: .userInitiated) { Staging.resolve() }.value
        staging = info
        isResolvingStaging = false
        info.logs.forEach { diag($0) }
        diag("Staging: \(info.mode.title) — \(info.available ? info.path : info.detail)")
        if let root = info.rootURL {
            await Task.detached(priority: .utility) { Decryptor.cleanupStale(under: root) }.value
        }
    }

    var stagingAvailable: Bool { staging.available }

    // MARK: - Account

    func refreshAccount() async {
        do {
            let refreshed = try await engine.accountInfo()
            if account.signedIn && (!refreshed.signedIn || account.email != refreshed.email) { clearOwned() }
            account = refreshed
        } catch {
            diag("Account check failed: \(error.displayMessage)")
            if account.signedIn { account = .signedOut; clearOwned() }
        }
    }

    private func attemptSilentLogin(_ saved: StoredCredentials) async {
        diag("Restoring saved Apple ID session for \(saved.email)…")
        do {
            let result = try await engine.login(email: saved.email, password: saved.password, code: nil)
            if result.isAuthenticated, let account = result.account {
                self.account = account
                diag("Signed back in as \(account.email ?? saved.email)")
            } else if result.requiresTwoFactor {
                sessionExpiredNeeds2FA = true
                diag("Saved session needs a fresh 2FA code")
            }
        } catch {
            diag("Could not restore session: \(error.displayMessage)")
        }
    }

    func login(email: String, password: String, code: String?) async throws -> AuthResult {
        let result = try await engine.login(email: email, password: password, code: code)
        if result.isAuthenticated, let account = result.account {
            clearOwned()
            self.account = account
            sessionExpiredNeeds2FA = false
            diag("Signed in as \(account.email ?? "Apple ID")")
        }
        return result
    }

    func setCloudKitFix(_ on: Bool) {
        cloudKitFix = on
        UserDefaults.standard.set(on, forKey: "SnoopPeel.cloudKitFix")
    }

    func setSaveLogin(_ on: Bool) {
        saveLogin = on
        CredentialStore.isEnabled = on
        if !on { CredentialStore.clear() }
    }

    func logout() async {
        do {
            try await engine.logout()
            account = .signedOut
            saveLogin = false
            CredentialStore.isEnabled = false
            clearOwned()
            searchResults = []
            diag("Signed out")
        } catch { banner = error.displayMessage }
    }

    // MARK: - Owned apps

    var paidOwned: [OwnedApp] { ownedApps.filter(\.isPaid) }
    var freeOwned: [OwnedApp] { ownedApps.filter(\.isFree) }

    func clearOwned() { ownedApps = []; ownedError = nil; ownedLoaded = false; isLoadingOwned = false }

    func loadOwnedApps(force: Bool = false) async {
        guard account.signedIn else { clearOwned(); return }
        if isLoadingOwned || (ownedLoaded && !force) { return }
        isLoadingOwned = true
        ownedError = nil
        do {
            let apps = try await engine.ownedApps()
            var payments: [Int64: PurchasePayment] = [:]
            if let history = try? await engine.commercePayments() {
                for payment in history.apps { payments[payment.id] = payment }
            }
            ownedApps = apps.map { app in
                if let paid = payments[app.id] {
                    return OwnedApp(id: app.id, bundleID: app.bundleID, name: app.name, version: app.version,
                                    price: paid.price, currency: paid.currency, source: .purchaseHistory)
                }
                if let listed = app.price {
                    return OwnedApp(id: app.id, bundleID: app.bundleID, name: app.name, version: app.version,
                                    price: listed, currency: nil, source: .storeListing)
                }
                return OwnedApp(id: app.id, bundleID: app.bundleID, name: app.name, version: app.version,
                                price: nil, currency: nil, source: .unavailable)
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            ownedLoaded = true
        } catch {
            ownedError = error.displayMessage
        }
        isLoadingOwned = false
    }

    // MARK: - Search

    func search(_ term: String) async {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        searchGen += 1
        let gen = searchGen
        guard !query.isEmpty else { searchResults = []; searchError = nil; isSearching = false; return }
        isSearching = true
        searchError = nil
        do {
            let apps = try await engine.search(term: query)
            guard gen == searchGen else { return }
            searchResults = apps
        } catch {
            guard gen == searchGen else { return }
            searchError = error.displayMessage
            searchResults = []
        }
        if gen == searchGen { isSearching = false }
    }

    // MARK: - Decrypt queue

    /// Queues an owned/searched app for download + decrypt.
    func enqueue(app: StoreApp) {
        jobs.append(.queued(title: app.name, bundleID: app.bundleID, appID: app.id))
        Task { await drain() }
    }

    /// Queues a local IPA (picked from Files) for decrypt only.
    func enqueueLocal(ipaURL: URL, title: String) {
        var job = DecryptJob.queued(title: title, bundleID: nil, appID: nil)
        job.detail = "Imported IPA"
        localSources[job.id] = ipaURL
        jobs.append(job)
        Task { await drain() }
    }

    func cancelJob(_ id: String) { cancelFlags[id]?.cancel() }

    func removeJob(_ id: String) {
        jobs.removeAll { $0.id == id }
        completed[id] = nil
        localSources[id] = nil
    }

    private var localSources: [String: URL] = [:]

    private func update(_ id: String, _ mutate: (inout DecryptJob) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        mutate(&jobs[index])
    }

    private func drain() async {
        guard !isDraining else { return }
        isDraining = true
        defer { isDraining = false }
        while let next = jobs.first(where: { $0.stage == .queued }) {
            await process(next.id)
        }
    }

    private func process(_ id: String) async {
        guard jobs.contains(where: { $0.id == id }) else { return }
        guard stagingAvailable, let stagingRoot = staging.rootURL else {
            update(id) { $0.stage = .failed; $0.error = "No writable staging path. See Settings → Diagnostics." }
            return
        }
        activeJobID = id
        jobLog = []
        let flag = CancelFlag()
        cancelFlags[id] = flag
        defer { activeJobID = (activeJobID == id) ? nil : activeJobID }

        let job = jobs.first { $0.id == id }!
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("snooppeel-\(id)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        // 1. Obtain the encrypted IPA.
        let encryptedURL: URL
        if let local = localSources[id] {
            encryptedURL = local
        } else {
            update(id) { $0.stage = .downloading; $0.detail = "Fetching from App Store…"; $0.progress = 0.1 }
            let target = scratch.appendingPathComponent("\(job.title).ipa")
            do {
                encryptedURL = try await engine.download(appID: job.appID, bundleID: job.bundleID, outputURL: target)
            } catch {
                update(id) { $0.stage = .failed; $0.error = error.displayMessage }
                return
            }
        }
        if flag.isCancelled { update(id) { $0.stage = .cancelled } ; return }

        // 2. Decrypt on-device.
        update(id) { $0.stage = .decrypting; $0.detail = "On-device FairPlay"; $0.progress = 0.35 }
        let outputDir = scratch.appendingPathComponent("out", isDirectory: true)
        let base = Decryptor.sanitizeBase(job.title)
        let outcome: DecryptOutcome
        let ckFix = cloudKitFix
        let ckDylib = NoCloudKit.bundledDylibURL
        do {
            outcome = try await Task.detached(priority: .userInitiated) { [stagingRoot, ckFix, ckDylib] in
                try Decryptor.decrypt(
                    ipaURL: encryptedURL,
                    stagingRoot: stagingRoot,
                    outputDirectory: outputDir,
                    outputBaseName: base,
                    report: { p in Task { @MainActor in
                        self.update(id) { $0.detail = "\(p.phase) · \(p.detail)"; $0.progress = 0.35 + 0.5 * p.fraction }
                    } },
                    log: { line in Task { @MainActor in self.jobLog.append(line) } },
                    isCancelled: { flag.isCancelled },
                    cloudKitFix: ckFix,
                    noCloudKitDylibURL: ckDylib
                )
            }.value
        } catch is CancellationError {
            update(id) { $0.stage = .cancelled }; return
        } catch let failure as DecryptFailure where failure.errorDescription?.contains("cancelled") == true {
            update(id) { $0.stage = .cancelled }; return
        } catch {
            update(id) { $0.stage = .failed; $0.error = error.displayMessage }
            return
        }

        // 3. Save into the library.
        update(id) { $0.stage = .saving; $0.detail = "Saving to Files"; $0.progress = 0.9 }
        do {
            let item = try Library.saveDownloaded(outcome.outputURL, filename: outcome.outputURL.lastPathComponent)
            completed[id] = item
            refreshLibrary()
            update(id) {
                $0.stage = .done
                $0.progress = 1
                $0.outputName = item.filename
                $0.detail = "\(outcome.decrypted) binaries · \(item.bytes.byteCountText)"
            }
        } catch {
            update(id) { $0.stage = .failed; $0.error = error.displayMessage }
        }
    }

    // MARK: - Diagnostics

    private func diag(_ line: String) {
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        diagnostics.append("[\(stamp)] \(line)")
        if diagnostics.count > 400 { diagnostics.removeFirst(diagnostics.count - 400) }
    }
}
