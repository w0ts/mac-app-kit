import AppKit
import os

/// An app opened from its disk image, Downloads or anywhere else offers to install itself. Nothing has to be dragged:
/// a drag over an older version makes macOS delete the user's widgets (WidgetKeeper).
@MainActor
public enum AppInstaller {
    enum Plan: Equatable {
        case none                                     // it runs from where it belongs
        case install(target: URL, replacing: String?) // the version there now
        case openInstalled(URL, version: String)      // a newer one is there
    }

    nonisolated private static let log = Logger(subsystem: "mac-app-kit", category: "install")
    private static let quitTime: Duration = .seconds(15)

    /// True for the app in an Applications folder: only that one looks after its widgets.
    public static func isInstalled(_ source: UpdateSource) -> Bool {
        plan(for: Bundle.main.bundleURL, named: source.bundle, version: UpdateSource.currentVersion, folders: folders) == .none
            && folders.contains { isInside(Bundle.main.bundleURL, $0) }
    }

    private static var folders: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    private static func isInside(_ app: URL, _ folder: URL) -> Bool {
        app.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/")
    }

    /// `folders`: where apps belong, the preferred one first.
    static func plan(for app: URL, named bundle: String, version: String, folders: [URL]) -> Plan {
        // Xcode's build folder: a developer runs it from there on purpose.
        if app.path.contains("/Build/Products/") { return .none }
        let places = folders.map { $0.appendingPathComponent(bundle, isDirectory: true) }
        let current = places.first { FileManager.default.fileExists(atPath: $0.path) }
        if folders.contains(where: { isInside(app, $0) }) {
            // "Some App 2.app" next to "Some App.app" is what Finder makes of "Keep Both".
            guard let current, current.resolvingSymlinksInPath() != app.resolvingSymlinksInPath(),
                  !places.contains(where: { $0.resolvingSymlinksInPath() == app.resolvingSymlinksInPath() }) else {
                return .none
            }
        }
        guard let current else {
            // Someone who does not administer this Mac cannot write to /Applications.
            let writable = zip(folders, places).first { FileManager.default.isWritableFile(atPath: $0.0.path) }?.1
            return .install(target: writable ?? places[places.count - 1], replacing: nil)
        }
        let info = NSDictionary(contentsOf: current.appendingPathComponent("Contents/Info.plist"))
        let installed = info?["CFBundleShortVersionString"] as? String ?? ""
        return UpdateCheck.isNewer(installed, than: version)
            ? .openInstalled(current, version: installed) : .install(target: current, replacing: installed)
    }

    /// Call first at launch. True: the app is not to start from here, and quits when this is done.
    public static func takesOver(_ source: UpdateSource) -> Bool {
        let version = UpdateSource.currentVersion, name = source.name
        switch plan(for: Bundle.main.bundleURL, named: source.bundle, version: version, folders: folders) {
        case .none:
            return false
        case .openInstalled(let app, let installed):
            ask("A newer \(name) is already installed", "This is \(version), you have \(installed). Yours opens now.", ["OK"])
            open(app)
        case .install(let target, let replacing):
            let place = target.deletingLastPathComponent() == folders[0] ? "Applications" : "your own Applications folder"
            let isMenuBarApp = Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool ?? false
            let kept = Bundle.main.builtInPlugInsURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                ? "settings and widgets" : "settings"
            let text = replacing.map { "It replaces \(name) \($0). Your \(kept) stay." } ?? "It goes into \(place)\(isMenuBarApp ? ", and its icon appears in the menu bar" : "")."
            guard ask("Install \(name) \(version)?", text, ["Install", "Quit"]) else {
                NSApp.terminate(nil)
                return true
            }
            Task { await install(source, at: target) }
        }
        return true
    }

    private static func install(_ source: UpdateSource, at target: URL) async {
        do {
            try await quitOthers(source.name)
            try SelfUpdate.installRunningApp(at: target, of: source)
        } catch {
            log.error("install failed: \(error.localizedDescription, privacy: .public)")
            ask("Could not install \(source.name)", error.localizedDescription, ["OK"])
        }
        NSApp.terminate(nil)
    }

    private static func quitOthers(_ name: String) async throws {
        let id = Bundle.main.bundleIdentifier ?? ""
        let others = { NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != getpid() && !$0.isTerminated } }
        others().forEach { $0.terminate() }
        let end = ContinuousClock.now + quitTime
        while !others().isEmpty {
            guard ContinuousClock.now < end else {
                throw SelfUpdate.Failure("The \(name) that is running did not quit. Quit it, then open this one again.")
            }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private static func open(_ app: URL) {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: app, configuration: options) { _, error in
            if let error { log.error("could not open \(app.path, privacy: .public): \(error.localizedDescription, privacy: .public)") }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    @discardableResult
    private static func ask(_ title: String, _ text: String, _ buttons: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
