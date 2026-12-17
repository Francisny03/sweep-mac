import Foundation

/// Whether a cached SDK or tool version is still needed by one of the user's projects.
enum Usage: Hashable {
    case usedBy([String])
    case unused
}

/// Which Gradle and Flutter versions the projects on this Mac ask for.
struct UsageIndex {
    var gradle: [String: [String]] = [:]   // "8.12" -> ["my_app", …]
    var flutter: [String: [String]] = [:]  // "3.41.2" -> […]
    var projectCount = 0

    /// Targets whose items are version folders this index can judge.
    static let checkedTargets: Set<String> = ["gradle-wrapper", "gradle", "fvm"]

    private static let skipped: Set<String> = [
        "node_modules", "build", ".git", "Pods", ".dart_tool", ".gradle", "Library", ".Trash",
        "DerivedData", ".next", "target", "Applications", "Pictures", "Music", "Movies",
    ]

    /// Walks the project folders looking for Gradle wrapper and FVM config files.
    static func build(roots: [URL]) -> UsageIndex {
        var index = UsageIndex()
        var projects = Set<String>()
        let fm = FileManager.default
        for root in roots where fm.fileExists(atPath: root.path) {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                             options: [.skipsPackageDescendants], errorHandler: { _, _ in true })
            else { continue }
            for case let url as URL in walker {
                let name = url.lastPathComponent
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir {
                    if walker.level > 9 || skipped.contains(name) || (name.hasPrefix(".") && name != ".fvm") {
                        walker.skipDescendants()
                    }
                    continue
                }
                switch name {
                case "gradle-wrapper.properties":
                    guard let version = gradleVersion(in: url) else { continue }
                    // …/<project>/android/gradle/wrapper/gradle-wrapper.properties or …/<project>/gradle/wrapper/…
                    let project = projectName(for: url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())
                    index.gradle[version, default: []].appendUnique(project)
                    projects.insert(project)
                case ".fvmrc", "fvm_config.json":
                    guard let version = flutterVersion(in: url) else { continue }
                    var folder = url.deletingLastPathComponent()
                    if folder.lastPathComponent == ".fvm" { folder = folder.deletingLastPathComponent() }
                    let project = projectName(for: folder)
                    index.flutter[version, default: []].appendUnique(project)
                    projects.insert(project)
                default:
                    break
                }
            }
        }
        index.projectCount = projects.count
        return index
    }

    /// Flutter projects keep Gradle in `android/`: name them after the folder above.
    private static func projectName(for folder: URL) -> String {
        let platformFolders: Set<String> = ["android", "app"]
        return platformFolders.contains(folder.lastPathComponent)
            ? folder.deletingLastPathComponent().lastPathComponent
            : folder.lastPathComponent
    }

    private static let wrapperURL = try! Regex(#"gradle-([0-9][0-9A-Za-z.\-]*?)-(all|bin)\.zip"#)
    private static let distFolder = try! Regex(#"gradle-(.+)-(all|bin)"#)
    private static let versionFolder = try! Regex(#"[0-9]+(\.[0-9]+)+(-rc-[0-9]+)?"#)

    static func gradleVersion(in file: URL) -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let line = text.split(separator: "\n").first(where: { $0.hasPrefix("distributionUrl") }),
              let match = try? Self.wrapperURL.firstMatch(in: String(line)), let version = match.output[1].substring else { return nil }
        return String(version)
    }

    static func flutterVersion(in file: URL) -> String? {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (json["flutter"] ?? json["flutterSdkVersion"]) as? String
    }

    /// The version a result item stands for, if it is a version folder.
    static func version(ofItem name: String, target: String) -> String? {
        switch target {
        case "gradle-wrapper":
            // gradle-8.12-all
            return (try? Self.distFolder.wholeMatch(in: name))?.flatMap { $0.output[1].substring.map(String.init) }
        case "gradle":
            // ~/.gradle/caches/8.12 ; shared folders like modules-2 are not versions
            return (try? Self.versionFolder.wholeMatch(in: name)) != nil ? name : nil
        case "fvm":
            return name
        default:
            return nil
        }
    }

    /// Marks each version folder in the checked groups as used or unused. Builds the index only when needed.
    static func annotate(_ groups: inout [CleanGroup], roots: [URL]) {
        guard groups.contains(where: { checkedTargets.contains($0.id) }) else { return }
        let index = build(roots: roots)
        for g in groups.indices where checkedTargets.contains(groups[g].id) {
            for i in groups[g].items.indices {
                groups[g].items[i].usage = index.usage(ofItem: groups[g].items[i].name, target: groups[g].id)
            }
        }
    }

    func usage(ofItem name: String, target: String) -> Usage? {
        guard let version = Self.version(ofItem: name, target: target) else { return nil }
        let users = target == "fvm" ? flutter[version] : gradle[version]
        if let users, !users.isEmpty { return .usedBy(users.sorted()) }
        return .unused
    }
}

private extension Array where Element == String {
    mutating func appendUnique(_ value: String) { if !contains(value) { append(value) } }
}
