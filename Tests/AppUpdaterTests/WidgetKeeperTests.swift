import Foundation
import Testing
@testable import AppUpdater

/// The scripts really run here, on plain folders without extensions.
@Suite final class WidgetKeeperTests {
    private let app = FileManager.default.temporaryDirectory.appendingPathComponent("brol it's \(UUID().uuidString).app")

    init() throws {
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
    }

    deinit {
        do { try FileManager.default.removeItem(at: app) } catch { Issue.record(error) }
    }

    private func launch(_ tool: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        return process
    }

    private func copySleep(to path: String) throws -> URL {
        let tool = app.appendingPathComponent(path)
        let folder = tool.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Signed before it goes into the app: when that happens inside, macOS sometimes ends the copy running from there.
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("brol helper \(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: made)
        // As it is, macOS ends a copy of a system tool at once.
        let sign = try launch("/usr/bin/codesign", ["-f", "-s", "-", made.path])
        sign.waitUntilExit()
        try #require(sign.terminationStatus == 0)
        if FileManager.default.fileExists(atPath: tool.path) { try FileManager.default.removeItem(at: tool) }
        try FileManager.default.moveItem(at: made, to: tool)
        return tool
    }

    @Test func theLaunchEndsOnlyExtensionsOfAReplacedApp() throws {
        let tool = "Contents/PlugIns/Widgets/Widgets"
        let old = try launch(copySleep(to: tool).path, ["30"])
        let current = try launch(copySleep(to: tool).path, ["30"])
        Thread.sleep(forTimeInterval: 0.3)
        try #require(old.isRunning && current.isRunning)
        try launch("/bin/sh", ["-c", WidgetKeeper.launchScript(app: app)]).waitUntilExit()
        Thread.sleep(forTimeInterval: 0.3)
        #expect(!old.isRunning)
        #expect(current.isRunning)
        for process in [old, current] where process.isRunning { process.terminate() }
    }

    @Test func theWatchAfterQuittingEndsWhenTheAppOpensAgain() throws {
        let quitting = try launch("/bin/sleep", ["1"])
        let watch = try launch("/bin/sh", ["-c", WidgetKeeper.quitScript(app: app, pid: quitting.processIdentifier, seconds: 60)])
        quitting.waitUntilExit()
        Thread.sleep(forTimeInterval: 2)
        #expect(watch.isRunning)
        let opened = try launch(copySleep(to: "Contents/MacOS/Brol").path, ["30"])
        Thread.sleep(forTimeInterval: 3)
        #expect(!watch.isRunning)
        opened.terminate()
        if watch.isRunning { watch.terminate() }
    }

    @Test func theWatchAfterQuittingEndsByItself() throws {
        let watch = try launch("/bin/sh", ["-c", WidgetKeeper.quitScript(app: app, pid: 999_999, seconds: 1)])
        watch.waitUntilExit()
        #expect(watch.terminationStatus == 0)
    }
}
