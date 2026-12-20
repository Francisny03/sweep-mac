import Foundation

/// Developer leftovers that are not plain folders: simulators, Android emulators and Docker.
enum DevTools {
    private static let fm = FileManager.default
    private static var home: URL { fm.homeDirectoryForCurrentUser }

    static func items(for source: JunkTarget.Source, progress: ScanProgress) async -> [CleanItem] {
        switch source {
        case .simulators: return await simulators(progress: progress)
        case .emulators: return await emulators(progress: progress)
        case .systemImages: return await systemImages(progress: progress)
        case .docker: return docker()
        }
    }

    // MARK: iOS simulators

    struct Simulator: Equatable { let udid: String; let name: String; let runtime: String }

    /// Simulators whose iOS version is no longer installed: they can't start any more.
    static func parseUnavailable(_ json: Data) -> [Simulator] {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let devices = root["devices"] as? [String: [[String: Any]]] else { return [] }
        return devices.flatMap { runtime, list -> [Simulator] in
            // com.apple.CoreSimulator.SimRuntime.iOS-26-5 → iOS 26.5
            let parts = (runtime.components(separatedBy: ".").last ?? runtime).split(separator: "-")
            let version = (parts.first.map(String.init) ?? "") + " " + parts.dropFirst().joined(separator: ".")
            return list.compactMap { d in
                guard d["isAvailable"] as? Bool == false, let udid = d["udid"] as? String,
                      UUID(uuidString: udid) != nil, let name = d["name"] as? String else { return nil }
                return Simulator(udid: udid, name: name, runtime: version)
            }
        }
    }

    private static func simulators(progress: ScanProgress) async -> [CleanItem] {
        let folder = home.appendingPathComponent("Library/Developer/CoreSimulator/Devices")
        guard fm.fileExists(atPath: folder.path), let output = simctl(["list", "devices", "-j"]), output.status == 0 else { return [] }
        let found = parseUnavailable(Data(output.text.utf8))
        let byURL = Dictionary(found.map { (folder.appendingPathComponent($0.udid), $0) }, uniquingKeysWith: { a, _ in a })
        let sized = await Scanner.sizedItems(Array(byURL.keys), progress: progress) { url in
            let s = byURL[url]
            return (s?.name ?? url.lastPathComponent, L("\(s?.runtime ?? "") is no longer installed"))
        }
        return sized.map { item in
            var item = item
            if let udid = byURL[item.url]?.udid { item.removal = .simulator(udid: udid) }
            return item
        }
    }

    /// Runs simctl, only when Xcode's tools are there: `xcrun` alone would ask to install them.
    static func simctl(_ arguments: [String]) -> Shell.Output? {
        guard let selected = Shell.run("/usr/bin/xcode-select", ["-p"]), selected.status == 0,
              fm.fileExists(atPath: selected.text.trimmingCharacters(in: .whitespacesAndNewlines) + "/usr/bin/simctl") else { return nil }
        return Shell.run("/usr/bin/xcrun", ["simctl"] + arguments, timeout: 60)
    }

    // MARK: Android

    private static var avdFolder: URL { home.appendingPathComponent(".android/avd") }

    /// "key=value" lines of an Android .ini file.
    static func readINI(_ url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var values: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            values[line[..<eq].trimmingCharacters(in: .whitespaces)] = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        }
        return values
    }

    /// The emulator folder, its .ini file (whose name can differ) and the system image it starts from.
    private static func emulatorFolders() -> [(folder: URL, ini: URL?, config: [String: String])] {
        let children = (try? fm.contentsOfDirectory(at: avdFolder, includingPropertiesForKeys: nil)) ?? []
        let inis = children.filter { $0.pathExtension == "ini" }
        return children.filter { $0.pathExtension == "avd" }.map { folder in
            let ini = inis.first { file in
                let values = readINI(file)
                return values["path.rel"] == "avd/" + folder.lastPathComponent
                    || values["path"].map { URL(fileURLWithPath: $0).lastPathComponent } == folder.lastPathComponent
            }
            return (folder, ini, readINI(folder.appendingPathComponent("config.ini")))
        }
    }

    /// The emulator writes its process number in a lock file; the file can outlive it.
    static func isRunning(_ folder: URL) -> Bool {
        guard let text = try? String(contentsOf: folder.appendingPathComponent("hardware-qemu.ini.lock"), encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { return false }
        return kill(pid, 0) == 0
    }

    private static func emulators(progress: ScanProgress) async -> [CleanItem] {
        let all = emulatorFolders().filter { !isRunning($0.folder) }
        let byURL = Dictionary(all.map { ($0.folder, $0) }, uniquingKeysWith: { a, _ in a })
        let sized = await Scanner.sizedItems(all.map(\.folder), progress: progress) { url in
            let name = byURL[url]?.config["avd.ini.displayname"] ?? url.deletingPathExtension().lastPathComponent
            return (name, L("Apps and data inside it are removed too"))
        }
        return sized.map { item in
            var item = item
            item.removal = .emulator(ini: byURL[item.url]?.ini)
            return item
        }
    }

    private static func systemImages(progress: ScanProgress) async -> [CleanItem] {
        let root = home.appendingPathComponent("Library/Android/sdk/system-images")
        let versions = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        var users: [String: [String]] = [:]
        for e in emulatorFolders() {
            // image.sysdir.1=system-images/android-36.1/google_apis_playstore/arm64-v8a/
            let parts = (e.config["image.sysdir.1"] ?? "").split(separator: "/")
            guard parts.count > 1 else { continue }
            users[String(parts[1]), default: []].append(e.config["avd.ini.displayname"] ?? e.folder.deletingPathExtension().lastPathComponent)
        }
        let byVersion = users
        return await Scanner.sizedItems(versions, progress: progress) { url in
            let names = byVersion[url.lastPathComponent] ?? []
            return (url.lastPathComponent, names.isEmpty ? L("No emulator uses it") : L("Needed by \(names.joined(separator: ", "))"))
        }
    }

    // MARK: Docker

    enum DockerPart: String { case buildCache, images }

    static func dockerTool() -> String? {
        ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", home.path + "/.docker/bin/docker",
         home.path + "/.orbstack/bin/docker", "/Applications/Docker.app/Contents/Resources/bin/docker"]
            .first { fm.isExecutableFile(atPath: $0) }
    }

    /// What Docker says it can give back. Containers and volumes (databases!) are never offered.
    static func parseDocker(_ text: String) -> [(part: DockerPart, bytes: Int64)] {
        text.split(separator: "\n").compactMap { line in
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = row["Type"] as? String, let reclaimable = row["Reclaimable"] as? String,
                  let part: DockerPart = type == "Build Cache" ? .buildCache : type == "Images" ? .images : nil,
                  let bytes = dockerBytes(reclaimable), bytes > 0 else { return nil }
            return (part, bytes)
        }
    }

    /// "1.25GB (60%)" → 1250000000
    static func dockerBytes(_ text: String) -> Int64? {
        let first = text.split(separator: " ").first.map(String.init) ?? text
        let number = first.prefix { $0.isNumber || $0 == "." }
        let units: [String: Double] = ["B": 1, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12]
        guard let value = Double(number), let unit = units[first.dropFirst(number.count).uppercased()] else { return nil }
        return Int64(value * unit)
    }

    private static func docker() -> [CleanItem] {
        // Answers only while Docker is running; otherwise there is simply nothing to show.
        guard let tool = dockerTool(), let output = Shell.run(tool, ["system", "df", "--format", "{{json .}}"], timeout: 10),
              output.status == 0 else { return [] }
        return parseDocker(output.text).map { part, bytes in
            CleanItem(url: URL(fileURLWithPath: "/docker/" + part.rawValue),
                      name: part == .buildCache ? L("Build cache") : L("Images no container uses"),
                      detail: part == .buildCache ? L("Rebuilt on the next docker build") : L("Downloaded or built again when needed"),
                      size: bytes, modified: nil, removal: .docker(part))
        }
    }

    /// Removes an item with the tool that owns it. Returns false when the tool refused.
    static func remove(_ item: CleanItem) -> Bool {
        switch item.removal {
        case .file:
            return false
        case .simulator(let udid):
            return simctl(["delete", udid])?.status == 0
        case .docker(let part):
            guard let tool = dockerTool() else { return false }
            let arguments = part == .buildCache ? ["builder", "prune", "--all", "--force"] : ["image", "prune", "--all", "--force"]
            return Shell.run(tool, arguments, timeout: 600)?.status == 0
        case .emulator:
            return false
        }
    }
}
