import Foundation

/// Looks inside a result item so people can tell what it is before removing it.
enum Peek {
    struct Entry: Identifiable {
        var id: URL { url }
        let url: URL
        let name: String
        let size: Int64
        let isDirectory: Bool
        /// Extra description, e.g. the app and version inside an Xcode archive.
        let info: String?
    }

    struct Contents {
        let entries: [Entry]
        let hiddenCount: Int
    }

    /// The biggest children of a folder, measured. Empty for a plain file.
    static func contents(of url: URL, limit: Int = 40) -> Contents {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return Contents(entries: [], hiddenCount: 0)
        }
        // An Xcode archive is a bundle: describe it instead of listing Products/dSYMs.
        let children = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
        let entries = children
            .filter { $0.lastPathComponent != ".DS_Store" }
            .map { child -> Entry in
                let dir = (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                return Entry(url: child, name: child.lastPathComponent, size: Scanner.size(of: child),
                             isDirectory: dir, info: archiveInfo(child))
            }
            .sorted { $0.size > $1.size }
        return Contents(entries: Array(entries.prefix(limit)), hiddenCount: max(0, entries.count - limit))
    }

    /// "ng.example.app 1.0.22 (7) · uploaded" for an .xcarchive, nil otherwise.
    static func archiveInfo(_ url: URL) -> String? {
        guard url.pathExtension == "xcarchive",
              let plist = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) as? [String: Any],
              let app = plist["ApplicationProperties"] as? [String: Any] else { return nil }
        let id = app["CFBundleIdentifier"] as? String ?? (plist["Name"] as? String ?? "App")
        let version = app["CFBundleShortVersionString"] as? String ?? "?"
        let build = app["CFBundleVersion"] as? String ?? "?"
        var text = "\(id) \(version) (\(build))"
        if isUploaded(plist) { text += " · " + L("uploaded") }
        return text
    }

    private static func isUploaded(_ plist: [String: Any]) -> Bool {
        let distributions = plist["Distributions"] as? [[String: Any]] ?? []
        return distributions.contains { ($0["destination"] as? String) == "upload" }
    }

    /// One-line description of a folder of Xcode archives, e.g. "5 archives · ng.example.app 1.0.22".
    static func archiveFolderSummary(_ url: URL) -> String? {
        let archives = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "xcarchive" }
        guard !archives.isEmpty else { return archiveInfo(url) }
        var apps: [String] = []
        for archive in archives {
            guard let plist = NSDictionary(contentsOf: archive.appendingPathComponent("Info.plist")) as? [String: Any],
                  let app = plist["ApplicationProperties"] as? [String: Any] else { continue }
            let label = "\(app["CFBundleIdentifier"] as? String ?? "?") \(app["CFBundleShortVersionString"] as? String ?? "")"
            if !apps.contains(label) { apps.append(label) }
        }
        let count = archives.count == 1 ? L("1 archive") : L("\(archives.count) archives")
        return ([count] + apps.prefix(2)).joined(separator: " · ") + (apps.count > 2 ? " +\(apps.count - 2)" : "")
    }
}
