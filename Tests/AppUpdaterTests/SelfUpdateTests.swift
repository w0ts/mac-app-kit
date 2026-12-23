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

    private func launch(_ tool: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        return process
    }

    private func startHandOver(after pid: Int32) throws -> Process {
        let script = SelfUpdate.handOverScript(pid: pid, staged: staged, target: target, work: work, opener: "/usr/bin/true")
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
        #expect(!FileManager.default.fileExists(atPath: target.path + ".previous"))
        #expect(!FileManager.default.fileExists(atPath: work.path))
    }

    @Test func putsTheOldAppBackWhenTheCopyFails() throws {
        try FileManager.default.removeItem(at: staged)
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        try startHandOver(after: quit.processIdentifier).waitUntilExit()
        #expect(try installed() == "old")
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
