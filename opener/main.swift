// Opens a folder in the user's own home, which a link in a disk image cannot point to. Made by make-opener.sh.
import AppKit

guard let path = Bundle.main.object(forInfoDictionaryKey: "FolderToOpen") as? String else { exit(1) }
let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(path, isDirectory: true)
do {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
} catch {
    NSApplication.shared.activate()
    NSAlert(error: error).runModal()
    exit(1)
}
exit(NSWorkspace.shared.open(folder) ? 0 : 1)
