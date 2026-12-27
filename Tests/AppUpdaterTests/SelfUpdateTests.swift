import Foundation
import Testing
@testable import AppUpdater

/// The hand-over script really runs here, on plain folders and without opening anything.
@Suite final class SelfUpdateTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("brol it's \(UUID().uuidString)")
    private var target: URL { root.appendingPathComponent("Applications/Brol.app") }
    private var staged: URL { root.appendingPathComponent("work/unzipped/Brol.app") }
    private var work: URL { root.appendingPathComponent("work") }

    init() throws {
        try makeApp(at: target, version: "old")
        try makeApp(at: staged, version: "new")
    }

    deinit {
        do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
    }

    private func makeApp(at url: URL, version: String) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try version.write(to: url.appendingPathComponent("version"), atomically: true, encoding: .utf8)
    }

    private func installed() throws -> String {
        try String(contentsOf: target.appendingPathComponent("version"), encoding: .utf8)
    }

    private func siblings() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)
    }

    private func launch(_ tool: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        return process
    }

    private func startHandOver(after pid: Int32, verifier: String = "/usr/bin/true") throws -> Process {
        let script = SelfUpdate.handOverScript(
            pid: pid, staged: staged, target: target, work: work, opener: "/usr/bin/true", registrar: "/usr/bin/true",
            verifier: verifier
        )
        return try launch("/bin/sh", ["-c", script])
    }

    @Test func swapsTheAppOnlyAfterTheOldOneHasQuit() throws {
        let app = try launch("/bin/sleep", ["30"])
        let handOver = try startHandOver(after: app.processIdentifier)
        Thread.sleep(forTimeInterval: 1)
        #expect(try installed() == "old")

        app.terminate()
        app.waitUntilExit()
        handOver.waitUntilExit()
        #expect(try installed() == "new")
        #expect(try siblings() == ["Brol.app"])
        #expect(!FileManager.default.fileExists(atPath: work.path))
    }

    /// macOS drops the user's widgets when it meets an app without its extension.
    @Test func aHalfCopiedAppIsNeverInPlace() throws {
        for index in 0..<400 {
            try Data(count: 50_000).write(to: staged.appendingPathComponent("file\(index)"))
        }
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        let handOver = try startHandOver(after: quit.processIdentifier)
        while handOver.isRunning {
            // Gone for the moment between the two renames.
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: target.path) else { continue }
            #expect(files.count == 1 || files.count == 401)
        }
        #expect(try installed() == "new")
    }

    /// Its extensions, and the app itself: macOS's menu bar can start it again the moment it quits, before the swap.
    @Test(arguments: ["PlugIns/Widgets.appex/Widgets", "MacOS/Brol"]) func endsWhatStillRunsOfTheOldVersion(path: String) throws {
        let tool = target.appendingPathComponent("Contents/\(path)")
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        // As it is, macOS ends a copy of a system tool at once. Signed outside the app, which is only half a one.
        let copy = root.appendingPathComponent("tool")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: copy)
        let sign = try launch("/usr/bin/codesign", ["-f", "-s", "-", copy.path])
        sign.waitUntilExit()
        try #require(sign.terminationStatus == 0)
        try FileManager.default.moveItem(at: copy, to: tool)
        let running = try launch(tool.path, ["30"])
        Thread.sleep(forTimeInterval: 0.3)
        try #require(running.isRunning)
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        try startHandOver(after: quit.processIdentifier).waitUntilExit()
        Thread.sleep(forTimeInterval: 0.5)
        #expect(!running.isRunning)
        if running.isRunning { running.terminate() }
    }

    @Test func keepsTheOldAppWhenTheCopyFails() throws {
        try FileManager.default.removeItem(at: staged)
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        try startHandOver(after: quit.processIdentifier).waitUntilExit()
        #expect(try installed() == "old")
        #expect(try siblings() == ["Brol.app"])
    }

    @Test func keepsTheOldAppWhenTheCopyIsDamaged() throws {
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        try startHandOver(after: quit.processIdentifier, verifier: "/usr/bin/false").waitUntilExit()
        #expect(try installed() == "old")
        #expect(try siblings() == ["Brol.app"])
    }

    @Test func aFirstInstallNeedsNoOldApp() throws {
        try FileManager.default.removeItem(at: target)
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        try startHandOver(after: quit.processIdentifier).waitUntilExit()
        #expect(try installed() == "new")
        #expect(try siblings() == ["Brol.app"])
    }

    @Test func onlyOldWorkFoldersAreCleared() throws {
        let folder = root.appendingPathComponent("caches")
        for name in ["update", "update-1", "other"] { try makeApp(at: folder.appendingPathComponent(name), version: "x") }
        try "log".write(to: folder.appendingPathComponent("update.log"), atomically: true, encoding: .utf8)
        try SelfUpdate.removeLeftovers(in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 4)
        try SelfUpdate.removeLeftovers(in: folder, now: Date().addingTimeInterval(7200))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["other", "update.log"])
    }

    @Test func anAppSignedByAnotherTeamIsRefused() {
        let apple = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        for (app, team) in [(apple, "ABCDE12345"), (staged, "ABCDE12345"), (apple, nil)] {
            #expect(throws: SelfUpdate.Failure.self) {
                try SelfUpdate.verifySignature(of: app, team: team, identifier: "com.apple.calculator")
            }
        }
    }

    @Test func onlyANewerVersionIsInstalled() throws {
        let contents = staged.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "0.2.0"], format: .xml, options: 0
        )
        try info.write(to: contents.appendingPathComponent("Info.plist"))

        try SelfUpdate.verifyVersion(of: staged, newerThan: "0.1.1")
        #expect(throws: SelfUpdate.Failure.self) { try SelfUpdate.verifyVersion(of: staged, newerThan: "0.2.0") }
        #expect(throws: SelfUpdate.Failure.self) { try SelfUpdate.verifyVersion(of: target, newerThan: "0.1.1") }
    }
}
