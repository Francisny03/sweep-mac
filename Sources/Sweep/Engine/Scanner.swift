import Foundation

/// Reports scan progress back to the UI from background threads.
final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _current = ""
    private var _bytes: Int64 = 0
    private var _cancelled = false

    var current: String { lock.withLock { _current } }
    var bytes: Int64 { lock.withLock { _bytes } }
    var isCancelled: Bool { lock.withLock { _cancelled } }

    func visit(_ path: String) { lock.withLock { _current = path } }
    func add(_ bytes: Int64) { lock.withLock { _bytes += bytes } }
    func cancel() { lock.withLock { _cancelled = true } }
}

enum Scanner {
    private static let fm = FileManager.default
    static let home = FileManager.default.homeDirectoryForCurrentUser

    // MARK: Sizes

    /// Allocated size on disk of a file or folder, following no symlinks.
    static func size(of url: URL, progress: ScanProgress? = nil) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isSymbolicLinkKey]
        guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return 0 }
        if values.isSymbolicLink == true { return 0 }
        if values.isRegularFile == true {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        var counter = 0
        for case let file as URL in enumerator {
            guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            counter += 1
            if counter % 2000 == 0, progress?.isCancelled == true { break }
        }
        return total
    }

    static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    static func displayPath(_ url: URL) -> String {
        let path = url.path
        return path.hasPrefix(home.path) ? "~" + path.dropFirst(home.path.count) : path
    }

    // MARK: Junk targets

    static func scan(targets: [JunkTarget], exclusions: Exclusions, progress: ScanProgress) async -> [CleanGroup] {
        var groups: [CleanGroup] = []
        for target in targets {
            if progress.isCancelled { break }
            let items = await scan(target: target, exclusions: exclusions, progress: progress)
            guard !items.isEmpty else { continue }
            groups.append(CleanGroup(id: target.id, title: target.name, subtitle: target.summary,
                                     symbol: target.symbol, items: items.sorted { $0.size > $1.size },
                                     selectedByDefault: target.defaultOn,
                                     alwaysPermanent: target.alwaysPermanent, historyName: target.title))
        }
        return groups.sorted { $0.size > $1.size }
    }

    static func scan(target: JunkTarget, exclusions: Exclusions, progress: ScanProgress) async -> [CleanItem] {
        if case .tool(let source) = target.mode {
            return await DevTools.items(for: source, progress: progress).filter { !exclusions.protects($0.url) }
        }
        var candidates: [URL] = []
        for root in target.urls where fm.fileExists(atPath: root.path) {
            switch target.mode {
            case .whole:
                candidates.append(root)
            case .contents:
                let children = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [])) ?? []
                candidates += children.filter { !target.exclude.contains($0.lastPathComponent) && $0.lastPathComponent != ".DS_Store" }
            case .files(let exts):
                let children = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                candidates += children.filter { exts.contains($0.pathExtension.lowercased()) }
            case .tool:
                break
            }
        }
        candidates.removeAll(where: exclusions.protects)
        let isArchives = target.id == "xcode-archives"
        return await sizedItems(candidates, progress: progress) { url in
            let summary = isArchives ? Peek.archiveFolderSummary(url) : nil
            return (url.lastPathComponent, summary ?? displayPath(url.deletingLastPathComponent()))
        }
    }

    /// Measures URLs in parallel and turns them into items, dropping empty ones.
    static func sizedItems(_ urls: [URL], progress: ScanProgress,
                           describe: @escaping @Sendable (URL) -> (String, String)) async -> [CleanItem] {
        await withTaskGroup(of: CleanItem?.self) { group in
            var iterator = urls.makeIterator()
            var running = 0
            var results: [CleanItem] = []
            func addNext() -> Bool {
                guard let url = iterator.next() else { return false }
                group.addTask {
                    if progress.isCancelled { return nil }
                    progress.visit(displayPath(url))
                    let size = Scanner.size(of: url, progress: progress)
                    progress.add(size)
                    guard size > 0 else { return nil }
                    let (name, detail) = describe(url)
                    return CleanItem(url: url, name: name, detail: detail, size: size, modified: modificationDate(url))
                }
                return true
            }
            while running < 6, addNext() { running += 1 }
            for await item in group {
                if let item { results.append(item) }
                _ = addNext()
            }
            return results
        }
    }

    // MARK: Project artifacts

    struct Artifact {
        let url: URL
        let kind: ArtifactKind
        let project: URL
    }

    private static let skippedFolders: Set<String> = [
        ".git", ".svn", ".hg", "Library", ".Trash", "Applications", ".cache", ".npm", ".gradle-home",
        ".pub-cache", "fvm", "Pictures", "Music", "Movies", "Photos Library.photoslibrary",
    ]

    /// Walks project folders and finds rebuildable artifacts.
    static func findArtifacts(in roots: [URL], kinds: Set<ArtifactKind>, exclusions: Exclusions, progress: ScanProgress) -> [Artifact] {
        var found: [Artifact] = []
        var seen = Set<String>()
        for root in roots where fm.fileExists(atPath: root.path) {
            guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                 options: [.skipsPackageDescendants], errorHandler: { _, _ in true })
            else { continue }
            for case let url as URL in enumerator {
                if progress.isCancelled { return found }
                guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      values.isDirectory == true, values.isSymbolicLink != true else { continue }
                let name = url.lastPathComponent
                if enumerator.level > 9 || skippedFolders.contains(name) || exclusions.covers(url) {
                    enumerator.skipDescendants()
                    continue
                }
                let parent = url.deletingLastPathComponent()
                if let kind = ArtifactKind.match(folder: name, siblings: { fm.fileExists(atPath: parent.appendingPathComponent($0).path) }) {
                    enumerator.skipDescendants()
                    if kinds.contains(kind), !exclusions.protects(url), seen.insert(url.path).inserted {
                        found.append(Artifact(url: url, kind: kind, project: parent))
                    }
                    continue
                }
                // node_modules without a package.json next to it, or other dependency folders: never walk inside.
                if name == "node_modules" || name == "Pods" || name == ".dart_tool" || name == "build" && enumerator.level > 1 && fm.fileExists(atPath: parent.appendingPathComponent("pubspec.yaml").path) {
                    enumerator.skipDescendants()
                    continue
                }
                if name.hasPrefix("."), ![".dart_tool", ".gradle", ".next", ".nuxt", ".turbo"].contains(name) {
                    enumerator.skipDescendants()
                    continue
                }
                if enumerator.level <= 4 { progress.visit(displayPath(url)) }
            }
        }
        return found
    }

    /// The most recent time someone touched the project (manifest files, git index, folder itself).
    static func lastActivity(of project: URL) -> Date? {
        let markers = ["", "package.json", "pubspec.yaml", "pubspec.lock", "package-lock.json", "yarn.lock",
                       "Cargo.toml", "build.gradle", "build.gradle.kts", "Podfile", ".git/index", ".git/HEAD", "lib", "src"]
        return markers.compactMap { modificationDate(project.appendingPathComponent($0)) }.max()
    }

    /// Finds artifacts in the given roots and groups them per project.
    static func scanProjects(roots: [URL], kinds: Set<ArtifactKind>, inactiveDays: Int, exclusions: Exclusions, progress: ScanProgress) async -> [CleanGroup] {
        let artifacts = findArtifacts(in: roots, kinds: kinds, exclusions: exclusions, progress: progress)
        let items = await sizedItems(artifacts.map(\.url), progress: progress) { url in
            let kind = artifacts.first { $0.url == url }?.kind
            return (url.lastPathComponent, kind?.label ?? "")
        }
        let byURL = Dictionary(uniqueKeysWithValues: artifacts.map { ($0.url, $0) })
        let grouped = Dictionary(grouping: items) { item -> URL in
            // Group nested artifacts (ios/Pods, android/.gradle) under the top project folder.
            var project = byURL[item.url]?.project ?? item.url.deletingLastPathComponent()
            if ["ios", "android", "macos", "linux", "windows", "web"].contains(project.lastPathComponent),
               fm.fileExists(atPath: project.deletingLastPathComponent().appendingPathComponent("pubspec.yaml").path) {
                project = project.deletingLastPathComponent()
            }
            return project
        }
        let cutoff = Calendar.current.date(byAdding: .day, value: -inactiveDays, to: .now) ?? .now
        return grouped.map { project, items in
            let activity = lastActivity(of: project)
            let inactive = activity.map { $0 < cutoff } ?? true
            let when = activity.map { L("edited \($0.formatted(.relative(presentation: .named)))") } ?? L("never edited")
            let isFlutter = fm.fileExists(atPath: project.appendingPathComponent("pubspec.yaml").path)
            let isNode = fm.fileExists(atPath: project.appendingPathComponent("package.json").path)
            let symbol = isFlutter ? "bird" : isNode ? "curlybraces" : "folder"
            return CleanGroup(id: project.path, title: project.lastPathComponent,
                              subtitle: "\(displayPath(project.deletingLastPathComponent())) · \(when)",
                              symbol: symbol, items: items.sorted { $0.size > $1.size },
                              selectedByDefault: inactive)
        }
        .sorted { $0.size > $1.size }
    }

    // MARK: Large files

    static func scanLargeFiles(minimumBytes: Int64, exclusions: Exclusions, progress: ScanProgress) -> [CleanGroup] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .contentModificationDateKey, .isPackageKey]
        guard let enumerator = fm.enumerator(at: home, includingPropertiesForKeys: Array(keys),
                                             options: [.skipsHiddenFiles], errorHandler: { _, _ in true })
        else { return [] }
        var items: [String: [CleanItem]] = [:]
        for case let url as URL in enumerator {
            if progress.isCancelled { break }
            guard let v = try? url.resourceValues(forKeys: keys) else { continue }
            if v.isDirectory == true {
                let name = url.lastPathComponent
                // Media libraries (Photos, Music, TV, iMovie...) hold personal data: never offer them for removal.
                let isLibrary = protectedLibraryExtensions.contains(url.pathExtension.lowercased())
                if (enumerator.level == 1 && name == "Library") || name == "node_modules" || name == "Pods" || name == "build" || isLibrary || exclusions.covers(url) {
                    enumerator.skipDescendants()
                    continue
                } else if enumerator.level <= 3 {
                    progress.visit(displayPath(url))
                }
                // Treat bundles (apps, Xcode archives...) as a single file.
                if v.isPackage == true {
                    enumerator.skipDescendants()
                    let size = Scanner.size(of: url)
                    if size >= minimumBytes, !exclusions.protects(url) {
                        progress.add(size)
                        items["Apps & bundles", default: []].append(CleanItem(url: url, name: url.lastPathComponent, detail: displayPath(url.deletingLastPathComponent()), size: size, modified: v.contentModificationDate))
                    }
                }
                continue
            }
            guard v.isRegularFile == true else { continue }
            let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
            guard size >= minimumBytes, !exclusions.protects(url) else { continue }
            progress.add(size)
            items[kind(of: url), default: []].append(CleanItem(url: url, name: url.lastPathComponent,
                                                                detail: displayPath(url.deletingLastPathComponent()),
                                                                size: size, modified: v.contentModificationDate))
        }
        let symbols = ["Videos": "film", "Disk images & installers": "opticaldiscdrive", "Archives": "doc.zipper",
                       "Apps & bundles": "app", "Other files": "doc"]
        return items.map { kind, list in
            CleanGroup(id: kind, title: tr(kind), subtitle: list.count == 1 ? L("1 file") : L("\(list.count) files"),
                       symbol: symbols[kind] ?? "doc", items: list.sorted { $0.size > $1.size }, selectedByDefault: false)
        }
        .sorted { $0.size > $1.size }
    }

    private static let protectedLibraryExtensions: Set<String> = [
        "photoslibrary", "photolibrary", "aplibrary", "musiclibrary", "tvlibrary", "imovielibrary",
        "fcpbundle", "logicx", "band", "migratedphotolibrary",
    ]

    private static func kind(of url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mp4", "mov", "mkv", "avi", "m4v", "webm": "Videos"
        case "dmg", "iso", "pkg", "xip", "img", "vmdk", "qcow2": "Disk images & installers"
        case "zip", "tar", "gz", "tgz", "rar", "7z", "xz", "bz2": "Archives"
        default: "Other files"
        }
    }
}
