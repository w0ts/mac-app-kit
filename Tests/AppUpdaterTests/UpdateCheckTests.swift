import Foundation
import Testing
@testable import AppUpdater

@Suite struct UpdateCheckTests {
    private let check = UpdateCheck(source: UpdateSource(name: "Brol", repo: "w0ts/brol", zipPrefix: "Brol-"))
    private static let digest = String(repeating: "aB", count: 32)
    private static let zipURL = "https://github.com/w0ts/brol/releases/download/v0.2.0/Brol-0.2.0.zip"

    private func answer(
        tag: String = "v0.2.0", page: String = "https://github.com/w0ts/brol/releases/tag/v0.2.0",
        name: String = "Brol-0.2.0.zip", url: String = zipURL, digest: String = "sha256:\(digest)"
    ) throws -> Data {
        // The disk image comes first, as on GitHub, and is never what gets installed.
        let image = ["name": "Brol-0.2.0.dmg", "browser_download_url": Self.zipURL, "digest": "sha256:\(Self.digest)"]
        let zip = ["name": name, "browser_download_url": url, "digest": digest]
        return try JSONSerialization.data(withJSONObject: ["tag_name": tag, "html_url": page, "assets": [image, zip]])
    }

    @Test(arguments: [
        ("0.1.1", "0.1.0", true), ("0.10.0", "0.9.9", true), ("1.0", "0.9", true), ("v0.2.0", "0.1.9", true),
        ("0.1.0", "0.1.0", false), ("0.1", "0.1.0", false), ("0.1.0", "0.1.1", false),
        ("nonsense", "0.1.0", false), ("0.2.0", "", false),
    ])
    func newerVersions(latest: String, current: String, expected: Bool) {
        #expect(UpdateCheck.isNewer(latest, than: current) == expected)
    }

    @Test func readsGitHubsAnswer() throws {
        let release = try #require(check.release(from: answer()))
        #expect(release.version == "0.2.0")
        #expect(release.page.absoluteString == "https://github.com/w0ts/brol/releases/tag/v0.2.0")
        #expect(release.zip?.name == "Brol-0.2.0.zip")
        #expect(release.zip?.url.absoluteString == Self.zipURL)
        #expect(release.zip?.sha256 == Self.digest.lowercased())
    }

    @Test func aZipFromElsewhereOrWithoutChecksumIsNotInstalled() throws {
        #expect(try check.release(from: answer(url: "https://example.com/Brol-0.2.0.zip"))?.zip == nil)
        #expect(try check.release(from: answer(digest: ""))?.zip == nil)
        #expect(try check.release(from: answer(digest: "sha256:1234"))?.zip == nil)
        #expect(try check.release(from: answer(name: "Other-0.2.0.zip"))?.zip == nil)
    }

    @Test func aPageFromElsewhereBecomesTheReleasesPage() throws {
        for page in ["https://example.com/", "http://github.com/w0ts/brol/releases", "https://github.com/w0ts/brol/releasesX"] {
            #expect(try check.release(from: answer(page: page))?.page == check.source.releasesPage)
        }
    }

    @Test func anUnexpectedAnswerIsNoRelease() throws {
        #expect(check.release(from: Data("<html>".utf8)) == nil)
        #expect(check.release(from: Data(#"{"message": "Not Found"}"#.utf8)) == nil)
        #expect(try check.release(from: answer(tag: "nightly")) == nil)
    }
}
