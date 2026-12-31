import Foundation

/// Attaches the NoCloudKit compatibility dylib to a decrypted app bundle.
///
/// Many App Store apps use `NSPersistentCloudKitContainer`. Once re-signed with a
/// personal/ad-hoc certificate they lose their iCloud entitlements and crash at
/// launch when Core Data tries to configure CloudKit. NoCloudKit.dylib swizzles
/// `NSPersistentStoreDescription.cloudKitContainerOptions` and `CKContainer` to
/// nil at load time, so the app falls back to a local-only store instead.
///
/// This copies the dylib into the bundle's `Frameworks/` and inserts a
/// `LC_LOAD_DYLIB` into the main executable so it loads under both LiveContainer
/// and a plain Feather/AltStore re-sign. If the load command can't be inserted
/// safely, the dylib is still left in `Frameworks/` so LiveContainer's own tweak
/// injection (or a signer's "inject dylib" option) can pick it up.
enum NoCloudKit {
    static let dylibName = "NoCloudKit.dylib"
    static let loadPath = "@executable_path/Frameworks/NoCloudKit.dylib"

    /// The dylib shipped inside SnoopPeel, if present.
    static var bundledDylibURL: URL? {
        Bundle.module.url(forResource: "NoCloudKit", withExtension: "dylib")
    }

    enum Result { case injected, copiedOnly(String), unavailable }

    /// Attaches NoCloudKit to the `.app` at `appDir`.
    @discardableResult
    static func attach(toAppDir appDir: URL, dylibURL: URL, log: (DecryptLogLine) -> Void) -> Result {
        let manager = FileManager.default

        // Resolve the main executable from the bundle's Info.plist.
        let infoURL = appDir.appendingPathComponent("Info.plist")
        guard let info = NSDictionary(contentsOf: infoURL) as? [String: Any],
              let exeName = info["CFBundleExecutable"] as? String, !exeName.isEmpty else {
            log(DecryptLogLine(kind: .warn, text: "NoCloudKit: couldn't read CFBundleExecutable; skipped"))
            return .unavailable
        }
        let mainExe = appDir.appendingPathComponent(exeName)
        guard manager.fileExists(atPath: mainExe.path) else {
            log(DecryptLogLine(kind: .warn, text: "NoCloudKit: main executable missing; skipped"))
            return .unavailable
        }

        // Copy the dylib into Frameworks/.
        let frameworks = appDir.appendingPathComponent("Frameworks", isDirectory: true)
        let destination = frameworks.appendingPathComponent(dylibName)
        do {
            try manager.createDirectory(at: frameworks, withIntermediateDirectories: true)
            if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
            try manager.copyItem(at: dylibURL, to: destination)
            try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        } catch {
            log(DecryptLogLine(kind: .warn, text: "NoCloudKit: couldn't stage dylib (\(error.localizedDescription)); skipped"))
            return .unavailable
        }

        // Insert the load command into the main executable.
        do {
            let summary = try DylibInjector.addLoadCommand(to: mainExe, loadPath: loadPath)
            if summary.already > 0 && summary.patched == 0 {
                log(DecryptLogLine(kind: .ok, text: "NoCloudKit already present; left as is"))
                return .injected
            }
            if summary.anyChange {
                var msg = "NoCloudKit injected (\(summary.patched) slice(s))"
                if !summary.skipped.isEmpty { msg += "; \(summary.skipped.count) slice(s) skipped" }
                log(DecryptLogLine(kind: .ok, text: msg))
                return .injected
            }
            let why = summary.skipped.first ?? "no patchable slice"
            log(DecryptLogLine(kind: .warn, text: "NoCloudKit dylib copied but not linked (\(why)). Inject it via LiveContainer/your signer."))
            return .copiedOnly(why)
        } catch {
            log(DecryptLogLine(kind: .warn, text: "NoCloudKit dylib copied but linking failed (\(error.localizedDescription)). Inject it via LiveContainer/your signer."))
            return .copiedOnly(error.localizedDescription)
        }
    }
}
