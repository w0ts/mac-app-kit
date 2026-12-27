import CryptoKit
import Foundation
import Security
import os

/// Installs a newer version of the running app in place, once the user has picked "Update".
///
/// The zip is checked against the digest GitHub computed at upload, and the app inside must carry a valid signature
/// from the running app's Developer ID team: a build signed by anyone else is never installed. The app cannot replace
/// itself while it runs, so the last step starts a small script and the caller quits: the script waits for this
/// process to end, swaps the bundle (keeping the old one if the copy fails) and opens the new version.
enum SelfUpdate {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private static let log = Logger(subsystem: "mac-app-kit", category: "update")

    /// Downloads, checks and stages `asset`, then starts the hand-over script. The caller quits right after.
    static func install(_ asset: UpdateCheck.Asset, from source: UpdateSource) async throws {
        guard asset.url.absoluteString.hasPrefix(source.downloadsPrefix) else {
            throw Failure("refusing to download from \(asset.url)")
        }
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app" else { throw Failure("not running from an app bundle") }
        guard FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            throw Failure("no permission to replace the app in \(target.deletingLastPathComponent().path)")
        }
        let work = try freshWorkDir(for: source)
        let zip = try await download(asset, into: work)
        let staged = try unzip(zip, expecting: source.bundle, into: work)
        try verifySignature(of: staged, team: runningTeam(), identifier: Bundle.main.bundleIdentifier)
        try verifyVersion(of: staged, newerThan: UpdateSource.currentVersion)
        try handOver(staged: staged, target: target, work: work)
    }

    /// Puts the running app at `target`, replacing the version there if any. The caller quits right after.
    /// It is copied first: macOS may run a downloaded app from a place that is gone once it quits.
    static func installRunningApp(at target: URL, of source: UpdateSource) throws {
        let folder = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            throw Failure("No permission to put \(source.name) in \(folder.path).")
        }
        let work = try freshWorkDir(for: source)
        let staged = work.appendingPathComponent(source.bundle, isDirectory: true)
        try run("/usr/bin/ditto", ["--noqtn", Bundle.main.bundlePath, staged.path], what: "copy \(source.name)")
        // Unsigned for a developer's own build, which has nothing to compare with.
        if let team = runningTeam() {
            try verifySignature(of: staged, team: team, identifier: Bundle.main.bundleIdentifier)
        }
        try handOver(staged: staged, target: target, work: work)
    }

    /// Work folders of updates that broke off. Not recent ones: another hand-over may still be using its own.
    static func removeLeftovers(in folder: URL, now: Date = Date()) throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey]
        for item in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) {
            let values = try item.resourceValues(forKeys: keys)
            guard item.lastPathComponent.hasPrefix("update"), values.isDirectory == true,
                  let changed = values.contentModificationDate, now.timeIntervalSince(changed) > 3600 else { continue }
            try FileManager.default.removeItem(at: item)
        }
    }

    private static func freshWorkDir(for source: UpdateSource) throws -> URL {
        let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = caches.appendingPathComponent(source.repo, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try removeLeftovers(in: folder)
        let work = folder.appendingPathComponent("update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        return work
    }

    private static func download(_ asset: UpdateCheck.Asset, into work: URL) async throws -> URL {
        let (temp, response) = try await URLSession.shared.download(from: asset.url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Failure("download failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))")
        }
        let file = work.appendingPathComponent("update.zip")
        try FileManager.default.moveItem(at: temp, to: file)
        let digest = SHA256.hash(data: try Data(contentsOf: file)).map { String(format: "%02x", $0) }.joined()
        guard digest == asset.sha256 else {
            try FileManager.default.removeItem(at: file)
            throw Failure("\(asset.name) does not match its published checksum")
        }
        log.info("update: downloaded \(asset.name, privacy: .public), checksum ok")
        return file
    }

    private static func unzip(_ zip: URL, expecting name: String, into work: URL) throws -> URL {
        let out = work.appendingPathComponent("unzipped", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, out.path], what: "unzip the update")
        let app = out.appendingPathComponent(name, isDirectory: true)
        guard FileManager.default.fileExists(atPath: app.path) else { throw Failure("the update holds no \(name)") }
        return app
    }

    /// The new app must verify (nested code too), be signed by the running app's team, and be the same app.
    static func verifySignature(of app: URL, team: String?, identifier: String?) throws {
        guard let team, let identifier else {
            throw Failure("this build is not Developer ID signed; install the new one by hand")
        }
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let text = "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else {
            throw Failure("could not read the new app's signature")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        let status = SecStaticCodeCheckValidity(code, flags, requirement)
        guard status == errSecSuccess else {
            throw Failure("the new app is not \(identifier) signed by team \(team) (status \(status))")
        }
    }

    /// An older version is as well signed as a new one, so a release cannot bring one back.
    static func verifyVersion(of app: URL, newerThan current: String) throws {
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        guard UpdateCheck.isNewer(version, than: current) else {
            throw Failure("the update holds version \(version), which is not newer than \(current)")
        }
    }

    private static func runningTeam() -> String? {
        var me: SecCode?
        var staticMe: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me,
              SecCodeCopyStaticCode(me, [], &staticMe) == errSecSuccess, let staticMe,
              SecCodeCopySigningInformation(staticMe, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    private static func handOver(staged: URL, target: URL, work: URL) throws {
        let script = work.appendingPathComponent("update.sh")
        try handOverScript(pid: getpid(), staged: staged, target: target, work: work)
            .write(to: script, atomically: true, encoding: .utf8)
        let logFile = work.deletingLastPathComponent().appendingPathComponent("update.log")
        FileManager.default.createFile(atPath: logFile.path, contents: nil)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
        let out = try FileHandle(forWritingTo: logFile)
        out.seekToEndOfFile()
        process.standardOutput = out
        process.standardError = out
        try process.run()   // outlives this app: reparented to launchd when the app quits
        log.info("update: handed over to \(script.path, privacy: .public)")
    }

    /// Where macOS keeps the tool that records an app and its extensions.
    static let registrar = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    /// Waits for `pid` to end, puts `staged` in place of `target`, reopens it, and removes the work folder.
    ///
    /// macOS deletes the widgets the user has placed when their extension is gone for 20 seconds, and it can lose the
    /// extension when it meets a half-copied app. So the copy is finished under another name and renamed into place,
    /// and the extensions are added by hand: registering the app alone left them out in about 1 of 10 installs. macOS
    /// can still drop one a moment later, so they are watched for a while.
    /// macOS's MenuBarAgent can start the old version again the moment it quits (seen on 27.3): that one is ended after the
    /// swap, or `open` would only bring it to the front.
    /// Extensions of the old version still running are ended, or macOS refuses what they draw.
    static func handOverScript(
        pid: Int32, staged: URL, target: URL, work: URL,
        opener: String = "/usr/bin/open", registrar: String = registrar, verifier: String = "/usr/bin/codesign"
    ) -> String {
        let q = WidgetKeeper.quoted
        let folder = target.deletingLastPathComponent()
        let new = q(folder.appendingPathComponent(".\(target.lastPathComponent).new").path)
        let old = q(folder.appendingPathComponent(target.lastPathComponent + ".previous").path)
        let app = q(target.path)
        return """
        #!/bin/sh
        # App update: started by the app as it quit.
        \(WidgetKeeper.functions(app: target))
        date
        while kill -0 \(pid) 2>/dev/null; do sleep 0.5; done
        rm -rf \(new) \(old)
        if ! ditto --noqtn \(q(staged.path)) \(new); then
          echo "copy failed, keeping the old version"
          rm -rf \(new)
        elif ! \(q(verifier)) --verify --deep --strict \(new); then
          # ditto can miss files and still report success.
          echo "the copy is damaged, keeping the old version"
          rm -rf \(new)
        elif [ -e \(app) ] && ! mv \(app) \(old); then
          echo "could not move the old version aside"
          rm -rf \(new)
        elif ! mv \(new) \(app); then
          echo "could not move the new version in, putting the old one back"
          if [ -e \(old) ]; then mv \(old) \(app); fi
          rm -rf \(new)
        else
          for pid in $(pgrep -f \(WidgetKeeper.running("MacOS", of: target))); do
            echo "the old version was running again"
            kill "$pid"
            tries=0
            while kill -0 "$pid" 2>/dev/null && [ "$tries" -lt 40 ]; do sleep 0.25; tries=$((tries + 1)); done
          done
          rm -rf \(old)
          pkill -f \(WidgetKeeper.running("PlugIns", of: target))
          \(q(registrar)) -f \(app)
          add_extensions
          echo "updated"
        fi
        \(q(opener)) \(app)
        watch_extensions
        rm -rf \(q(work.path))

        """
    }

    private static func run(_ tool: String, _ arguments: [String], what: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw Failure("could not \(what): \(detail.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }
}
