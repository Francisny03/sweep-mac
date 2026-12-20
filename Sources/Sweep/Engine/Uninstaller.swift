import Foundation
import AppKit

/// An app in an Applications folder.
struct InstalledApp: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let bundleID: String?
    let version: String?
    /// When it was last opened, according to Spotlight.
    let lastOpened: Date?
    /// When it last wrote its own files: used when Spotlight has no date, which happens often.
    let lastActive: Date?
}

/// Finds apps and the files they leave in the user's Library.
enum Uninstaller {
    private static let fm = FileManager.default

    struct Leftover: Identifiable, Hashable {
        var id: URL { url }
        let url: URL
        let size: Int64
        /// Found by the app's identifier (certain) rather than by its name (likely).
        let certain: Bool
    }

    // MARK: Apps

    static func installedApps(home: URL = fm.homeDirectoryForCurrentUser) -> [InstalledApp] {
        let roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        return apps(in: roots).filter { $0.url.path != Bundle.main.bundlePath && $0.bundleID != Bundle.main.bundleIdentifier }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func apps(in roots: [URL]) -> [InstalledApp] {
        var found: [InstalledApp] = []
        func look(_ folder: URL, depth: Int) {
            let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                        options: [.skipsHiddenFiles])) ?? []
            for url in children {
                guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      v.isDirectory == true, v.isSymbolicLink != true else { continue }
                if url.pathExtension == "app" {
                    found.append(describe(url))
                } else if depth < 1 { // e.g. /Applications/Adobe Photoshop 2026/…
                    look(url, depth: depth + 1)
                }
            }
        }
        roots.forEach { look($0, depth: 0) }
        return found
    }

    private static func describe(_ url: URL) -> InstalledApp {
        let info = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        let opened = MDItemCreateWithURL(nil, url as CFURL).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) } as? Date
        let name = url.deletingPathExtension().lastPathComponent
        let id = info?["CFBundleIdentifier"] as? String
        return InstalledApp(url: url, name: name, bundleID: id,
                            version: info?["CFBundleShortVersionString"] as? String, lastOpened: opened,
                            lastActive: opened == nil ? lastActivity(name: name, bundleID: id) : nil)
    }

    /// The newest change in the files an app keeps for itself: its settings, data, caches and window state.
    /// Only two levels deep, so it stays quick.
    static func lastActivity(name: String, bundleID: String?, library: URL = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")) -> Date? {
        var places = ["Application Support/" + name]
        if let id = bundleID, isUsable(id) {
            places += ["Application Support/\(id)", "Preferences/\(id).plist", "Caches/\(id)", "Saved Application State/\(id).savedState"]
        }
        var newest: Date?
        func note(_ url: URL) {
            guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  date <= .now else { return }
            if newest.map({ date > $0 }) ?? true { newest = date }
        }
        for place in places {
            let url = library.appendingPathComponent(place)
            guard fm.fileExists(atPath: url.path) else { continue }
            note(url)
            for child in ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).prefix(200) {
                note(child)
                for grandchild in ((try? fm.contentsOfDirectory(at: child, includingPropertiesForKeys: nil)) ?? []).prefix(50) { note(grandchild) }
            }
        }
        return newest
    }

    // MARK: Leftovers

    /// Folders of ~/Library where apps keep things under their identifier.
    private static let places = [
        "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers", "Group Containers",
        "Application Scripts", "Saved Application State", "HTTPStorages", "WebKit", "Logs", "Cookies", "LaunchAgents",
    ]
    /// Where some apps use their plain name instead.
    private static let namedPlaces = ["Application Support", "Caches", "Logs"]

    /// Shared or system folders that an app could happen to be named after.
    private static let sharedNames: Set<String> = [
        "google", "adobe", "microsoft", "apple", "mozilla", "jetbrains", "caches", "logs", "diagnosticreports",
        "addressbook", "dock", "icloud", "crashreporter", "mobilesync", "callhistorydb", "knowledge", "fileprovider",
    ]

    /// An identifier precise enough to search with: "com.maker.app", never "app" or something with a slash.
    static func isUsable(_ bundleID: String) -> Bool {
        bundleID.split(separator: ".").count >= 2
            && bundleID.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }
            && !bundleID.contains("..") && !bundleID.hasPrefix(".")
    }

    /// The installed app a file name belongs to: the longest identifier that equals it or starts it.
    /// "com.maker.app.helper" belongs to com.maker.app, unless com.maker.app.helper is an app too.
    static func owner(of fileName: String, among ids: [String]) -> String? {
        var name = fileName.lowercased()
        if name.hasPrefix("group.") { name = String(name.dropFirst(6)) }
        // Group containers can start with the maker's team: ABCDE12345.com.maker.app
        let parts = name.split(separator: ".", maxSplits: 1)
        if parts.count == 2, parts[0].count == 10, parts[0].allSatisfy({ $0.isLetter || $0.isNumber }),
           !ids.contains(where: { name.hasPrefix($0.lowercased()) }) { name = String(parts[1]) }
        return ids.filter { id in
            let id = id.lowercased()
            return name == id || name.hasPrefix(id + ".")
        }.max { $0.count < $1.count }
    }

    /// Files left by `app`. Empty when another copy of the same app stays installed: it still needs them.
    static func leftovers(of app: InstalledApp, installed: [InstalledApp], exclusions: Exclusions,
                          library: URL = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")) -> [Leftover] {
        let others = installed.filter { $0.url != app.url }
        if let id = app.bundleID, others.contains(where: { $0.bundleID?.lowercased() == id.lowercased() }) { return [] }
        var found: [URL: Bool] = [:]
        if let id = app.bundleID, isUsable(id) {
            let ids = Array(Set(others.compactMap(\.bundleID).filter(isUsable) + [id]))
            for place in places {
                let folder = library.appendingPathComponent(place)
                for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where owner(of: name, among: ids) == id {
                    found[folder.appendingPathComponent(name)] = true
                }
            }
        }
        let name = app.name.lowercased()
        if name.count > 2, !sharedNames.contains(name), !others.contains(where: { $0.name.lowercased() == name }) {
            for place in namedPlaces {
                let folder = library.appendingPathComponent(place)
                for file in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where file.lowercased() == name {
                    let url = folder.appendingPathComponent(file)
                    if found[url] == nil { found[url] = false }
                }
            }
        }
        return found.filter { !exclusions.protects($0.key) }
            .map { Leftover(url: $0.key, size: Scanner.size(of: $0.key), certain: $0.value) }
            .sorted { ($0.certain ? 1 : 0, $0.size) > ($1.certain ? 1 : 0, $1.size) }
    }

    // MARK: Removing

    /// Moves one file to the Trash. Goes through macOS, which asks for a password when the app belongs to the system's administrator.
    @MainActor static func moveToTrash(_ url: URL) async -> Bool {
        await withCheckedContinuation { done in
            NSWorkspace.shared.recycle([url]) { _, error in
                done.resume(returning: error == nil && !FileManager.default.fileExists(atPath: url.path))
            }
        }
    }

    @MainActor static func running(_ app: InstalledApp) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL == app.url.standardizedFileURL }
    }
}
