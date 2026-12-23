import Foundation
import os

/// Is a newer version out? Asks GitHub for the latest release (drafts and pre-releases are skipped there).
/// A check that cannot tell (offline, rate limited, an unexpected answer) stays quiet and changes nothing.
struct UpdateCheck {
    let source: UpdateSource

    struct Asset: Equatable {
        let name: String     // "Claude-Voice-v1.4.0.zip"
        let url: URL         // under downloadsPrefix
        let sha256: String   // hex, GitHub's own digest of the upload
    }

    struct Release: Equatable {
        let version: String  // the tag without its "v"
        let page: URL        // the release's page, or the releases page
        let zip: Asset?      // nil: only the page can be offered
    }

    private static let log = Logger(subsystem: "mac-app-kit", category: "update")

    /// "v1.2.0" → [1, 2]; trailing zeros dropped so "1.2" == "1.2.0". Nil when it does not start with a version.
    static func parse(_ version: String) -> [Int]? {
        var text = Substring(version.trimmingCharacters(in: .whitespaces))
        if text.hasPrefix("v") { text = text.dropFirst() }
        let head = text.prefix { $0.isNumber || $0 == "." }
        var parts = head.split(separator: ".", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard !parts.isEmpty, parts.count == head.split(separator: ".", omittingEmptySubsequences: false).count else {
            return nil
        }
        while parts.last == 0 { parts.removeLast() }
        return parts
    }

    /// True when `latest` is later than `current`. An unparseable `current` is never older, so it never prompts.
    static func isNewer(_ latest: String, than current: String) -> Bool {
        guard let new = parse(latest), let cur = parse(current) else { return false }
        for (a, b) in zip(new, cur) where a != b { return a > b }
        return new.count > cur.count
    }

    /// The release described by GitHub's JSON, or nil when the answer is not what is expected.
    func release(from json: Data) -> Release? {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let tag = object["tag_name"] as? String, Self.parse(tag) != nil else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let page = releasePage(object["html_url"] as? String)
        return Release(version: version, page: page, zip: pickZip(object["assets"]))
    }

    /// The app's zip among the release's files, with an address under our downloads and a sha256 digest.
    func pickZip(_ assets: Any?) -> Asset? {
        guard let list = assets as? [[String: Any]] else { return nil }
        for asset in list {
            guard let name = asset["name"] as? String,
                  name.hasPrefix(source.zipPrefix), name.hasSuffix(".zip") else { continue }
            let address = asset["browser_download_url"] as? String ?? ""
            let digest = (asset["digest"] as? String ?? "").split(separator: ":", maxSplits: 1).map(String.init)
            guard address.hasPrefix(source.downloadsPrefix), let url = URL(string: address),
                  digest.count == 2, digest[0] == "sha256", digest[1].count == 64,
                  digest[1].allSatisfy(\.isHexDigit) else {
                Self.log.warning("update: \(name, privacy: .public) not usable (\(address, privacy: .public))")
                return nil
            }
            return Asset(name: name, url: url, sha256: digest[1].lowercased())
        }
        return nil
    }

    /// `address` when it is an https page of our releases, else the releases page.
    func releasePage(_ address: String?) -> URL {
        guard let address, let url = URL(string: address), url.scheme == "https", url.host == "github.com",
              url.path == source.releasesPage.path || url.path.hasPrefix(source.releasesPage.path + "/") else {
            return source.releasesPage
        }
        return url
    }

    /// The latest release, or nil when GitHub gave no usable answer.
    func fetchLatest() async -> Release? {
        var request = URLRequest(url: source.latestAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("mac-app-kit-update-check", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let latest = release(from: data) else {
                Self.log.info("update: no usable answer")
                return nil
            }
            Self.log.info("update: latest is \(latest.version, privacy: .public), this is \(UpdateSource.currentVersion, privacy: .public)")
            return latest
        } catch {
            Self.log.info("update: no answer (\(error.localizedDescription, privacy: .public))")
            return nil
        }
    }
}
