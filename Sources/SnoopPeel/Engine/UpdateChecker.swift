import Foundation

/// Semantic version parsed from a tag like `v1.2.3`.
struct AppVersion: Comparable, Sendable {
    let raw: String
    let parts: [Int]

    init(_ raw: String) {
        self.raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = self.raw
        if text.first == "v" || text.first == "V" { text.removeFirst() }
        var parsed: [Int] = []
        for piece in text.split(separator: ".") {
            guard let value = Int(piece), value >= 0 else { parsed = []; break }
            parsed.append(value)
        }
        while parsed.count > 1 && parsed.last == 0 { parsed.removeLast() }
        self.parts = parsed
    }

    var isValid: Bool { !parts.isEmpty }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.parts.count, rhs.parts.count)
        for i in 0..<count {
            let l = i < lhs.parts.count ? lhs.parts[i] : 0
            let r = i < rhs.parts.count ? rhs.parts[i] : 0
            if l != r { return l < r }
        }
        return false
    }
}

/// Checks GitHub Releases for a newer build. SnoopPeel ships unsigned, so it
/// cannot self-update; this just surfaces a banner linking to the release.
@MainActor
final class UpdateChecker: ObservableObject {
    /// Change this to your repo once you create it.
    static let repo = "SnoopyTools/SnoopPeel"

    enum Phase: Equatable {
        case idle, checking
        case upToDate(String)
        case available(String, URL)
        case failed(String)
    }

    @Published var phase: Phase = .idle

    var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }

    func check() async {
        phase = .checking
        let api = URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!
        var request = URLRequest(url: api)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("SnoopPeel", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { phase = .failed("No response from GitHub."); return }
            guard http.statusCode == 200 else {
                phase = .failed(http.statusCode == 403 ? "GitHub rate limit. Try again later." : "GitHub returned HTTP \(http.statusCode).")
                return
            }
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = object["tag_name"] as? String else {
                phase = .failed("No release found on GitHub.")
                return
            }
            let latest = AppVersion(tag)
            let mine = AppVersion(currentVersion)
            let pageURL = (object["html_url"] as? String).flatMap(URL.init)
                ?? URL(string: "https://github.com/\(Self.repo)/releases/latest")!
            if latest.isValid, mine.isValid, mine < latest {
                phase = .available(latest.raw, pageURL)
            } else {
                phase = .upToDate(currentVersion)
            }
        } catch {
            phase = .failed(error.displayMessage)
        }
    }
}
