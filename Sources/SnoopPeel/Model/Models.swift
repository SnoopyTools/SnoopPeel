import Foundation

// MARK: - Apple ID / App Store account

struct StoreAccount: Codable, Equatable {
    let signedIn: Bool
    let email: String?
    let name: String?

    static let signedOut = StoreAccount(signedIn: false, email: nil, name: nil)

    var displayName: String {
        if let name, !name.isEmpty { return name }
        return email ?? "Apple ID"
    }
}

struct AuthResult: Codable, Equatable {
    let state: String
    let account: StoreAccount?
    let message: String?

    var requiresTwoFactor: Bool { state == "twofa_required" }
    var isAuthenticated: Bool { state == "authenticated" }
}

struct StoreApp: Codable, Equatable, Identifiable {
    let id: Int64
    let bundleID: String
    let name: String
    let version: String?
    let price: Double?

    var subtitle: String {
        var parts: [String] = []
        if let version, !version.isEmpty { parts.append("v\(version)") }
        if let price, price > 0 { parts.append(String(format: "$%.2f", price)) } else { parts.append("Free") }
        return parts.joined(separator: " · ")
    }
}

/// One priced app returned by Apple's Commerce purchase history.
struct PurchasePayment: Codable, Equatable {
    let id: Int64
    let price: Double
    let currency: String?
    let source: String?
}

struct CommerceHistoryResult: Codable {
    let apps: [PurchasePayment]
    let invoices: Int?
    let complete: Bool?
    let error: String?
}

/// An app from the signed-in account's purchase history, enriched with a price.
struct OwnedApp: Identifiable, Equatable {
    enum PriceSource: String { case purchaseHistory, storeListing, unavailable }

    let id: Int64
    let bundleID: String
    let name: String
    let version: String?
    let price: Double?
    let currency: String?
    let source: PriceSource

    var isPaid: Bool { (price ?? 0) > 0 }
    var isFree: Bool { price == 0 }
    var isPriceKnown: Bool { price != nil }

    var priceLabel: String {
        guard let price else { return "Price unavailable" }
        if price <= 0 { return "Free" }
        let formatted = String(format: "%.2f", price)
        let amount = (currency?.isEmpty == false) ? "\(currency!) \(formatted)" : "$" + formatted
        return source == .purchaseHistory ? "Paid \(amount)" : amount
    }

    var subtitle: String {
        var parts: [String] = []
        if let version, !version.isEmpty { parts.append("v\(version)") }
        parts.append(priceLabel)
        return parts.joined(separator: " · ")
    }

    var asStoreApp: StoreApp {
        StoreApp(id: id, bundleID: bundleID, name: name, version: version, price: price)
    }
}

// MARK: - Decrypt jobs

struct DecryptProgress: Sendable {
    let phase: String
    let fraction: Double
    let detail: String
}

struct DecryptLogLine: Sendable {
    enum Kind: String, Sendable { case info, phase, ok, warn, fail }
    let kind: Kind
    let text: String
}

struct DecryptOutcome: Sendable {
    let outputURL: URL
    let decrypted: Int
    let plain: Int
    let machOCount: Int
    let elapsed: TimeInterval
}

enum DecryptFailure: LocalizedError {
    case badArchive(String)
    case noPayload
    case notDecryptable(String)
    case packFailed(String)
    case notEnoughSpace(Int64, Int64)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .badArchive(let d): return "Could not unpack the IPA: \(d)"
        case .noPayload: return "The IPA has no Payload/*.app bundle."
        case .notDecryptable(let d): return d
        case .packFailed(let d): return "Could not repack the decrypted IPA: \(d)"
        case .notEnoughSpace(let free, let needed):
            return "Not enough free space in staging: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free, about \(ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)) needed."
        case .cancelled: return "Decryption was cancelled."
        }
    }
}

/// A unit of work in the decrypt queue (download → decrypt → save).
struct DecryptJob: Identifiable, Equatable {
    enum Stage: String { case queued, downloading, decrypting, saving, done, failed, cancelled }

    let id: String
    let title: String
    let bundleID: String?
    let appID: Int64?
    var stage: Stage
    var progress: Double
    var detail: String
    var error: String?
    var outputName: String?

    var isTerminal: Bool { stage == .done || stage == .failed || stage == .cancelled }
    var isActive: Bool { stage == .queued || stage == .downloading || stage == .decrypting || stage == .saving }

    var stageTitle: String {
        switch stage {
        case .queued: return "Queued"
        case .downloading: return "Downloading from App Store"
        case .decrypting: return "Decrypting FairPlay"
        case .saving: return "Packaging IPA"
        case .done: return "Decrypted"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }

    static func queued(title: String, bundleID: String?, appID: Int64?) -> DecryptJob {
        DecryptJob(id: UUID().uuidString, title: title, bundleID: bundleID, appID: appID,
                   stage: .queued, progress: 0, detail: "Waiting…", error: nil, outputName: nil)
    }
}

// MARK: - Library

struct LibraryItem: Identifiable, Equatable, Hashable {
    let url: URL
    let filename: String
    let bytes: Int64
    let modified: Date
    var id: String { url.path }
}

// MARK: - Staging / diagnostics

struct StagingInfo: Equatable {
    enum Mode: String {
        case appGroup, sandboxEscape, bundle, unavailable
        var title: String {
            switch self {
            case .appGroup: return "App Group"
            case .sandboxEscape: return "Sandbox escape"
            case .bundle: return "App bundle"
            case .unavailable: return "Unavailable"
            }
        }
        var isUsable: Bool { self != .unavailable }
    }

    let mode: Mode
    let rootURL: URL?
    let identifier: String
    let detail: String
    let logs: [String]

    var available: Bool { rootURL != nil && mode.isUsable }
    var path: String { rootURL?.path ?? "—" }

    static let unresolved = StagingInfo(mode: .unavailable, rootURL: nil, identifier: "",
                                        detail: "Staging has not been resolved yet.", logs: [])
}

// MARK: - Errors

struct APIErrorEnvelope: Error, LocalizedError {
    let code: String
    let message: String
    let hint: String?
    let raw: String?

    init(code: String, message: String, hint: String? = nil, raw: String? = nil) {
        self.code = code; self.message = message; self.hint = hint; self.raw = raw
    }

    var errorDescription: String? { message }
    var recoverySuggestion: String? { hint }
}

extension Error {
    var displayMessage: String {
        if let api = self as? APIErrorEnvelope {
            if let hint = api.hint, !hint.isEmpty { return "\(api.message) \(hint)" }
            return api.message
        }
        if let urlError = self as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut:
                return "Network lost. Check your connection."
            case .cancelled: return "Cancelled."
            default: break
            }
        }
        if (self as? CancellationError) != nil { return "Cancelled." }
        return localizedDescription
    }
}

extension Int64 {
    var byteCountText: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

extension Date {
    var relativeText: String {
        let seconds = max(0, Int(Date().timeIntervalSince(self)))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        if seconds < 86400 * 7 { return "\(seconds / 86400)d ago" }
        let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .none
        return f.string(from: self)
    }
}
