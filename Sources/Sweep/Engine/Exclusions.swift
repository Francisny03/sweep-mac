import Foundation

/// Files and folders the user told Sweep never to touch.
/// Checked when scanning, and again right before anything is removed.
struct Exclusions {
    private let paths: [String]

    init(_ entries: [String]) {
        paths = entries.map { Self.normalize(URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)) }
    }

    var isEmpty: Bool { paths.isEmpty }

    /// True when the item is excluded, sits inside an excluded folder, or contains something excluded:
    /// removing a folder must never take an excluded file with it.
    func protects(_ url: URL) -> Bool {
        guard !paths.isEmpty else { return false }
        let path = Self.normalize(url)
        return paths.contains { $0 == path || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }
    }

    /// True only for the excluded entry itself and what is inside it (used to skip folders while walking).
    func covers(_ url: URL) -> Bool {
        guard !paths.isEmpty else { return false }
        let path = Self.normalize(url)
        return paths.contains { $0 == path || path.hasPrefix($0 + "/") }
    }

    /// Links resolved, and case ignored like macOS disks do.
    private static func normalize(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return (path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path)
            .precomposedStringWithCanonicalMapping.lowercased()
    }

    /// "~/Documents/keep" for a path in the home folder.
    static func entry(for url: URL) -> String { Scanner.displayPath(url) }
}
