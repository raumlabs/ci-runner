import Foundation

/// A version as releases are tagged: "1.2.0", or "v1.2.0" for a tag.
public struct Version: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let parts: [Int]

    public init?(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...4).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        self.parts = parts.map { $0! }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (a: Version, b: Version) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) {
            let x = i < a.parts.count ? a.parts[i] : 0, y = i < b.parts.count ? b.parts[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    public static func == (a: Version, b: Version) -> Bool { !(a < b) && !(b < a) }
    public func hash(into h: inout Hasher) {
        var p = parts
        while p.count > 1, p.last == 0 { p.removeLast() }
        h.combine(p)
    }
}

/// The newest release, as GitHub's API gives it (GET /repos/{owner}/{repo}/releases/latest).
public struct Release: Equatable, Sendable {
    public var version: Version
    /// The release's page on GitHub.
    public var page: String
    /// The zip of the app.
    public var zip: URL
    public var size: Int
    /// The zip's SHA-256 in hex, when GitHub gives one ("digest": "sha256:…").
    public var sha256: String?

    /// The release's zip is ci-runner-<version>.zip; a release without one, a draft or a prerelease is none.
    public static func parse(_ data: Data) -> Release? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tag = json["tag_name"] as? String, let version = Version(tag),
              json["draft"] as? Bool != true, json["prerelease"] as? Bool != true,
              let assets = json["assets"] as? [[String: Any]] else { return nil }
        let wanted = "ci-runner-\(version).zip"
        guard let asset = assets.first(where: { $0["name"] as? String == wanted }),
              let link = asset["browser_download_url"] as? String, let zip = URL(string: link),
              zip.scheme == "https" else { return nil }
        var sha: String?
        if let digest = asset["digest"] as? String, digest.hasPrefix("sha256:") {
            sha = String(digest.dropFirst("sha256:".count)).lowercased()
        }
        return Release(version: version, page: json["html_url"] as? String ?? "", zip: zip,
                       size: asset["size"] as? Int ?? 0, sha256: sha)
    }
}

/// A newer version the menu offers: one that installs itself, or one to get from its page when the app
/// cannot replace itself where it is.
public struct UpdateOffer: Equatable, Sendable {
    public var version: String
    public var installsItself: Bool
    public var page: String
    public init(version: String, installsItself: Bool, page: String) {
        self.version = version; self.installsItself = installsItself; self.page = page
    }
}
