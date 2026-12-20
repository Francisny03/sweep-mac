import Foundation

enum Frequency: String, Codable, CaseIterable, Identifiable {
    case daily, weekly, monthly
    var id: String { rawValue }
    var label: String {
        switch self {
        case .daily: L("Daily")
        case .weekly: L("Weekly")
        case .monthly: L("Monthly")
        }
    }
}

/// Everything the user configures. Shared by the app and the background agent.
struct Config: Codable, Equatable {
    var deletionMode: DeletionMode = .trash
    /// The Trash became the default after 1.2: older settings move to it once.
    var trashDefaultApplied = true
    /// Files and folders Sweep never touches, "~/…" or absolute.
    var excluded: [String] = []
    var projectRoots: [String] = Config.defaultRoots
    var artifactKinds: Set<ArtifactKind> = Set(ArtifactKind.allCases)
    var inactiveDays: Int = 30
    var largeFileMinimumMB: Int = 500

    // Automation
    var scheduleEnabled = false
    var frequency: Frequency = .weekly
    var weekday = 2           // 1 = Sunday
    var dayOfMonth = 1
    var hour = 10
    var minute = 0
    var lowSpaceEnabled = false
    var lowSpaceThresholdGB = 10
    var autoTargets: Set<String> = Set(Targets.all.filter { $0.defaultOn && !$0.manualOnly }.map(\.id))
    var autoProjects = true
    var notify = true

    var lastScheduledRun: Date?
    var lastLowSpaceRun: Date?
    var automationStarted: Date?

    static var defaultRoots: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = ["Documents", "Desktop", "Developer", "Projects", "projects", "dev", "code", "src",
                          "workspace", "StudioProjects", "AndroidStudioProjects", "flutter_app", "Sites"]
        let existing = candidates.filter { FileManager.default.fileExists(atPath: home.appendingPathComponent($0).path) }
        return existing.map { "~/" + $0 }
    }

    var exclusions: Exclusions { Exclusions(excluded) }

    var rootURLs: [URL] {
        projectRoots.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    }

    var automationEnabled: Bool { scheduleEnabled || lowSpaceEnabled }

    /// The first scheduled run strictly after `date`.
    func nextRun(after date: Date) -> Date? {
        var parts = DateComponents()
        parts.hour = hour
        parts.minute = minute
        switch frequency {
        case .daily: break
        case .weekly: parts.weekday = weekday
        case .monthly: parts.day = dayOfMonth
        }
        return Calendar.current.nextDate(after: date, matching: parts, matchingPolicy: .nextTime)
    }

    init() {}

    // Tolerate missing keys so new settings never wipe old files.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ into: inout T) { if let v = try? c.decode(T.self, forKey: key) { into = v } }
        get(.deletionMode, &deletionMode); get(.projectRoots, &projectRoots); get(.artifactKinds, &artifactKinds)
        get(.excluded, &excluded)
        trashDefaultApplied = false
        get(.trashDefaultApplied, &trashDefaultApplied)
        if !trashDefaultApplied {
            deletionMode = .trash
            trashDefaultApplied = true
        }
        get(.inactiveDays, &inactiveDays); get(.largeFileMinimumMB, &largeFileMinimumMB)
        get(.scheduleEnabled, &scheduleEnabled); get(.frequency, &frequency); get(.weekday, &weekday)
        get(.dayOfMonth, &dayOfMonth); get(.hour, &hour); get(.minute, &minute)
        get(.lowSpaceEnabled, &lowSpaceEnabled); get(.lowSpaceThresholdGB, &lowSpaceThresholdGB)
        get(.autoTargets, &autoTargets); get(.autoProjects, &autoProjects); get(.notify, &notify)
        lastScheduledRun = try? c.decode(Date.self, forKey: .lastScheduledRun)
        lastLowSpaceRun = try? c.decode(Date.self, forKey: .lastLowSpaceRun)
        automationStarted = try? c.decode(Date.self, forKey: .automationStarted)
    }
}

struct HistoryEntry: Codable, Identifiable {
    enum Trigger: String, Codable { case manual, scheduled, lowSpace }
    var id = UUID()
    var date: Date
    var trigger: Trigger
    var freed: Int64
    var items: Int
    var failures: Int
    /// English names, separated by commas.
    var summary: String

    var localizedSummary: String { summary.components(separatedBy: ", ").map(tr).joined(separator: ", ") }
}

enum Store {
    static let folder: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sweep", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static let configURL = folder.appendingPathComponent("config.json")
    private static let historyURL = folder.appendingPathComponent("history.json")

    static func loadConfig() -> Config {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? decoder.decode(Config.self, from: data) else { return Config() }
        return config
    }

    static func save(_ config: Config) {
        if let data = try? encoder.encode(config) { try? data.write(to: configURL, options: .atomic) }
    }

    static func loadHistory() -> [HistoryEntry] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        return (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }

    static func append(_ entry: HistoryEntry) {
        var history = loadHistory()
        history.insert(entry, at: 0)
        if let data = try? encoder.encode(Array(history.prefix(200))) { try? data.write(to: historyURL, options: .atomic) }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }()
}

enum Disk {
    struct Usage {
        let total: Int64
        let free: Int64
        var used: Int64 { total - free }
        var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

        /// How close the disk is to full, from 0 (plenty of room) to 1 (almost nothing left).
        /// It starts at 10% free, kept between 20 and 80 GB (or at the auto-clean threshold
        /// when that is higher), and reaches 1 at 3 GB: macOS needs about that much on any Mac.
        func warmth(autoCleanGB: Int? = nil) -> Double {
            let gb = 1_000_000_000.0
            var start = min(80, max(20, 0.10 * Double(total) / gb))
            if let autoCleanGB { start = max(start, Double(autoCleanGB)) }
            let end = 3.0
            return min(1, max(0, (start - Double(free) / gb) / (start - end)))
        }
    }

    static func usage() -> Usage {
        let url = FileManager.default.homeDirectoryForCurrentUser
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        let total = Int64(values?.volumeTotalCapacity ?? 0)
        let free = values?.volumeAvailableCapacityForImportantUsage ?? Int64(values?.volumeAvailableCapacity ?? 0)
        return Usage(total: total, free: free)
    }
}

enum Cleaner {
    struct Result {
        var freed: Int64 = 0
        /// The part of `freed` that only moved to the Trash: the space comes back once it is emptied.
        var trashed: Int64 = 0
        var removed = 0
        var failed: [URL] = []
    }

    /// Removes items. Items in `permanent` are always deleted for good, and excluded ones are never touched.
    static func clean(_ items: [CleanItem], mode: DeletionMode, permanent: Set<URL> = [], exclusions: Exclusions) async -> Result {
        await Task.detached(priority: .userInitiated) {
            var result = Result()
            let fm = FileManager.default
            for item in items {
                if exclusions.protects(item.url) {
                    result.failed.append(item.url)
                    continue
                }
                switch item.removal {
                case .simulator, .docker:
                    if DevTools.remove(item) {
                        result.freed += item.size
                        result.removed += 1
                    } else {
                        result.failed.append(item.url)
                    }
                    continue
                case .emulator:
                    // It may have been started since the scan.
                    if DevTools.isRunning(item.url) { result.failed.append(item.url); continue }
                case .file:
                    break
                }
                let toTrash = mode == .trash && !permanent.contains(item.url)
                do {
                    if toTrash {
                        try fm.trashItem(at: item.url, resultingItemURL: nil)
                        result.trashed += item.size
                    } else {
                        try remove(item.url)
                    }
                    // Android Studio lists an emulator from its .ini file: it goes with the folder.
                    if case .emulator(let ini?) = item.removal {
                        if toTrash { try? fm.trashItem(at: ini, resultingItemURL: nil) } else { try? fm.removeItem(at: ini) }
                    }
                    result.freed += item.size
                    result.removed += 1
                } catch {
                    // Partially removed folders still free some space; measure what is left.
                    if fm.fileExists(atPath: item.url.path) {
                        let left = Scanner.size(of: item.url)
                        if left < item.size { result.freed += item.size - left }
                        result.failed.append(item.url)
                    } else {
                        result.freed += item.size
                        result.removed += 1
                    }
                }
            }
            return result
        }.value
    }

    /// Go marks its downloaded modules read-only, so they can't be deleted until that is undone.
    private static func remove(_ url: URL) throws {
        let fm = FileManager.default
        do { try fm.removeItem(at: url) } catch {
            guard url.path.contains("/go/pkg/mod/"), fm.fileExists(atPath: url.path) else { throw error }
            var folders = [url]
            while let folder = folders.popLast() {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
                let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
                folders += children.filter {
                    let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    return v?.isDirectory == true && v?.isSymbolicLink != true
                }
            }
            try fm.removeItem(at: url)
        }
    }
}
