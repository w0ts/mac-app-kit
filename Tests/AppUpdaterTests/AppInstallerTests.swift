import Foundation
import Testing
@testable import AppUpdater

@MainActor
@Suite final class AppInstallerTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("brol \(UUID().uuidString)")
    private var shared: URL { root.appendingPathComponent("Applications") }
    private var own: URL { root.appendingPathComponent("home/Applications") }
    private var opened: URL { root.appendingPathComponent("Volumes/Brol/Brol.app") }

    init() throws {
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
    }

    deinit {
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path + "/Applications")
            try FileManager.default.removeItem(at: root)
        } catch { Issue.record(error) }
    }

    @discardableResult
    private func makeApp(_ name: String = "Brol.app", in folder: URL, version: String) throws -> URL {
        let app = folder.appendingPathComponent(name, isDirectory: true)
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleShortVersionString": version], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    private func plan(_ app: URL, version: String = "0.2.0") -> AppInstaller.Plan {
        AppInstaller.plan(for: app, named: "Brol.app", version: version, folders: [shared, own])
    }

    @Test func aFirstInstallGoesToApplications() {
        #expect(plan(opened) == .install(target: shared.appendingPathComponent("Brol.app", isDirectory: true), replacing: nil))
    }

    @Test func withoutRightsItGoesToTheUsersOwnApplications() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: shared.path)
        #expect(plan(opened) == .install(target: own.appendingPathComponent("Brol.app", isDirectory: true), replacing: nil))
    }

    @Test func replacesTheInstalledOneWhereverItIs() throws {
        let app = try makeApp(in: own, version: "0.1.1")
        #expect(plan(opened) == .install(target: app, replacing: "0.1.1"))
        #expect(plan(opened, version: "0.1.1") == .install(target: app, replacing: "0.1.1"))
    }

    @Test func anOlderDownloadNeverReplacesANewerBrol() throws {
        let app = try makeApp(in: shared, version: "0.3.0")
        #expect(plan(opened) == .openInstalled(app, version: "0.3.0"))
    }

    @Test func anInstalledBrolJustStarts() throws {
        #expect(plan(try makeApp(in: shared, version: "0.2.0")) == .none)
        #expect(plan(try makeApp(in: own, version: "0.2.0")) == .none)
    }

    @Test func finderKeepBothIsInstalledOverTheOldOne() throws {
        let second = try makeApp("Brol 2.app", in: shared, version: "0.2.0")
        #expect(plan(second) == .none)   // the only one: just renamed
        let app = try makeApp(in: shared, version: "0.1.1")
        #expect(plan(second) == .install(target: app, replacing: "0.1.1"))
    }

    @Test func aDevelopersBuildJustStarts() {
        #expect(plan(root.appendingPathComponent("build/Build/Products/Release/Brol.app")) == .none)
    }
}
