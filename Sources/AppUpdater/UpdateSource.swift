import Foundation

/// Which app this is and where its releases are.
public struct UpdateSource: Sendable {
    public let name: String        // "Claude Voice", for the menu
    public let repo: String        // "w0ts/claude-code-voice"
    public let zipPrefix: String   // "Claude-Voice-": the release's zip starts with it
    public let bundle: String      // "Claude Voice.app", inside the zip
    public let settingKey: String  // UserDefaults key of the "Check for updates" switch

    /// `bundle` only when the app's file is not called "<name>.app".
    public init(
        name: String, repo: String, zipPrefix: String, bundle: String? = nil, settingKey: String = "checkForUpdates"
    ) {
        self.name = name
        self.repo = repo
        self.zipPrefix = zipPrefix
        self.bundle = bundle ?? "\(name).app"
        self.settingKey = settingKey
    }

    var latestAPI: URL { URL(string: "https://api.github.com/repos/\(repo)/releases/latest")! }
    /// Known in advance, so it can be trusted where an address out of a network answer cannot.
    var releasesPage: URL { URL(string: "https://github.com/\(repo)/releases")! }
    /// A download anywhere else is never installed.
    var downloadsPrefix: String { "https://github.com/\(repo)/releases/download/" }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
