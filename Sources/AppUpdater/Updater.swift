import AppKit
import Observation
import os

/// Checks for a newer version at launch and every few hours. When there is one, `updateTitle` says so and `install`
/// puts it in place (SelfUpdate) and relaunches; when that cannot be done, the release page opens. Observable, for
/// SwiftUI; `updateItem` and `settingItem` are the same for a menu.
@MainActor
@Observable
public final class Updater {
    private static let interval: TimeInterval = 6 * 3600
    private static let log = Logger(subsystem: "mac-app-kit", category: "update")

    @ObservationIgnored private let source: UpdateSource
    @ObservationIgnored private var timer: Timer?
    private var available: UpdateCheck.Release?
    public private(set) var installing = false
    public private(set) var isEnabled: Bool

    public init(_ source: UpdateSource) {
        self.source = source
        isEnabled = UserDefaults.standard.object(forKey: source.settingKey) as? Bool ?? true
    }

    public var currentVersion: String { UpdateSource.currentVersion }

    /// "Update to Claude Voice 1.4.0", or nil when there is nothing newer.
    public var updateTitle: String? {
        guard let available else { return nil }
        return "\(installing ? "Updating" : "Update") to \(source.name) \(available.version)\(installing ? "…" : "")"
    }

    public func start() {
        guard timer == nil else { return }
        check()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    public func toggle() {
        isEnabled.toggle()
        UserDefaults.standard.set(isEnabled, forKey: source.settingKey)
        check()
    }

    private func check() {
        guard isEnabled else {
            available = nil
            return
        }
        Task {
            // No answer: an update found earlier stays on offer.
            guard let latest = await UpdateCheck(source: source).fetchLatest() else { return }
            // It may have been switched off while GitHub was answering.
            let isNewer = UpdateCheck.isNewer(latest.version, than: currentVersion)
            available = isEnabled && isNewer ? latest : nil
        }
    }

    /// Installs and quits; the hand-over script opens the new version. When it cannot: an alert, then the release page.
    public func install() {
        guard let release = available, !installing else { return }
        guard let zip = release.zip else {
            NSWorkspace.shared.open(release.page)
            return
        }
        installing = true
        Task {
            do {
                try await SelfUpdate.install(zip, from: source)
                NSApp.terminate(nil)
            } catch {
                installing = false
                Self.log.error("update failed: \(error.localizedDescription, privacy: .public)")
                let alert = NSAlert()
                alert.messageText = "Could not update \(source.name)"
                alert.informativeText = "\(error.localizedDescription)\nThe release page opens instead."
                NSApp.activate()
                alert.runModal()
                NSWorkspace.shared.open(release.page)
            }
        }
    }

    /// For the top of a menu, only when there is a newer version.
    public func updateItem() -> NSMenuItem? {
        guard let updateTitle else { return nil }
        let item = UpdaterItem(updateTitle, enabled: !installing) { [weak self] in self?.install() }
        item.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: "Update")
        return item
    }

    /// The "Check for updates" switch.
    public func settingItem() -> NSMenuItem {
        let item = UpdaterItem("Check for updates", enabled: true) { [weak self] in self?.toggle() }
        item.state = isEnabled ? .on : .off
        return item
    }
}

@MainActor
private final class UpdaterItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(_ title: String, enabled: Bool, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: enabled ? #selector(run) : nil, keyEquivalent: "")
        target = self
        isEnabled = enabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func run() { handler() }
}
