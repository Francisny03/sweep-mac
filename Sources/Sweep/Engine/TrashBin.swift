import Foundation
import AppKit

/// The user's Trash. Sweep empties it itself with Full Disk Access, or else asks Finder to.
enum TrashBin {
    static var folder: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash") }

    /// What is in the Trash, or nil when macOS doesn't let Sweep look (no Full Disk Access).
    static func contents() -> [URL]? {
        try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }

    /// Its size, or nil when it can't be measured.
    static func size() -> Int64? {
        contents()?.reduce(0) { $0 + Scanner.size(of: $1) }
    }

    /// Deletes everything in the Trash for good. Returns false when nothing could be done.
    static func empty() async -> Bool {
        if let items = contents() {
            let left = await Task.detached(priority: .userInitiated) {
                items.filter { (try? FileManager.default.removeItem(at: $0)) == nil }
            }.value
            return left.count < items.count || items.isEmpty
        }
        // Without Full Disk Access, Finder does it. macOS asks once whether Sweep may control Finder.
        return await MainActor.run {
            var error: NSDictionary?
            NSAppleScript(source: "tell application id \"com.apple.finder\" to empty trash")?.executeAndReturnError(&error)
            return error == nil
        }
    }

    static func open() { NSWorkspace.shared.open(folder) }
}
