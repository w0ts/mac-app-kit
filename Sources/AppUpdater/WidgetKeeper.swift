import Foundation
import os

/// Keeps the widgets the user has placed when their app is replaced. For an app with extensions.
///
/// macOS deletes them once their extension has been gone for 20 seconds. Measured on macOS 27.3: dragging a new copy
/// over the old one in Finder loses the extension every time, until the app is opened. So the app adds its extensions at
/// every launch, and leaves a small script behind when it quits, in case it is replaced while it is closed.
public enum WidgetKeeper {
    private static let log = Logger(subsystem: "mac-app-kit", category: "widgets")

    /// Call at launch, when `AppInstaller.isInstalled`.
    @MainActor public static func appLaunched() {
        start(launchScript(app: Bundle.main.bundleURL))
    }

    /// Call as the last thing before quitting, when `AppInstaller.isInstalled`.
    @MainActor public static func appQuits() {
        start(quitScript(app: Bundle.main.bundleURL, pid: getpid()))
    }

    private static func start(_ script: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()   // outlives this app
        } catch {
            log.error("could not look after the widgets: \(error.localizedDescription, privacy: .public)")
        }
    }

    static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Matches the command line of everything running from `folder` inside the app.
    static func running(_ folder: String, of app: URL) -> String {
        quoted("^" + NSRegularExpression.escapedPattern(for: app.path) + "/Contents/\(folder)/")
    }

    /// Shell functions. `add_extensions` adds those macOS does not list; it can drop one again a moment later, so
    /// `watch_extensions` repeats that for a while.
    static func functions(app: URL) -> String {
        let path = quoted(app.path)
        return """
        add_extensions() {
          for extension in \(path)/Contents/PlugIns/*.appex; do
            [ -d "$extension" ] || continue
            pluginkit -m -v | grep -qF "$extension" && continue
            echo "adding $extension"
            pluginkit -a "$extension"
          done
        }
        watch_extensions() {
          [ -n "$(ls -d \(path)/Contents/PlugIns/*.appex 2>/dev/null)" ] || return 0
          for second in 1 2 3 4 5 6 7 8 9 10 11 12; do sleep 1; add_extensions; done
        }
        """
    }

    /// Ends extensions still running from a replaced app (macOS refuses what they draw), then adds missing ones.
    static func launchScript(app: URL) -> String {
        """
        \(functions(app: app))
        for pid in $(pgrep -f \(running("PlugIns", of: app))); do
          file="$(ps -o comm= -p "$pid")"
          lsof -a -p "$pid" -d txt -F i | grep -qx "i$(stat -f %i "$file")" || kill "$pid"
        done
        add_extensions
        watch_extensions
        """
    }

    /// Waits for `pid` to end, then up to `seconds` for another copy of the app to take its place. Stops when the app
    /// is opened again: from there on it looks after itself.
    static func quitScript(app: URL, pid: Int32, seconds: Int = 600) -> String {
        """
        \(functions(app: app))
        before="$(stat -f %i \(quoted(app.path)))"
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        left=\(seconds)
        while [ "$left" -gt 0 ]; do
          sleep 1
          left=$((left - 1))
          pgrep -f \(running("MacOS", of: app)) >/dev/null && exit 0
          # Absent for a moment while it is replaced.
          now="$(stat -f %i \(quoted(app.path)) 2>/dev/null)" || continue
          [ "$now" = "$before" ] && continue
          # Not before the copy is complete.
          codesign --verify --deep \(quoted(app.path)) 2>/dev/null || continue
          before="$now"
          add_extensions
          watch_extensions
        done
        """
    }
}
