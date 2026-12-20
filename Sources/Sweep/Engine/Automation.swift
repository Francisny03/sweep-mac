import Foundation
import UserNotifications

/// Background cleaning through a per-user LaunchAgent that runs `Sweep --auto` every 15 minutes.
/// The agent decides on each run whether a scheduled clean is due or the disk is low.
enum Automation {
    static let label = "com.sweep.app.agent"
    static let checkInterval = 15 * 60
    /// Minimum time between two low-space cleans, so a nearly full disk does not trigger a loop.
    static let lowSpaceCooldown: TimeInterval = 6 * 3600

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    /// Only a copy of Sweep in an Applications folder may run the agent. A copy opened from a disk image,
    /// Downloads or a build folder can disappear, and would take automatic cleaning away from the real one.
    static var canInstall: Bool { canInstall(from: Bundle.main.bundlePath) }

    static func canInstall(from bundlePath: String, home: String = NSHomeDirectory()) -> Bool {
        bundlePath.hasSuffix(".app") && (bundlePath.hasPrefix("/Applications/") || bundlePath.hasPrefix(home + "/Applications/"))
    }

    /// Installs, refreshes or removes the agent to match the config.
    static func sync(with config: Config) {
        if config.automationEnabled { install() } else { uninstall() }
    }

    static func install() {
        guard canInstall, let executable = Bundle.main.executablePath else { return }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable, "--auto"],
            "StartInterval": checkInterval,
            "RunAtLoad": true,
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "Nice": 10,
            "StandardOutPath": Store.folder.appendingPathComponent("agent.log").path,
            "StandardErrorPath": Store.folder.appendingPathComponent("agent.log").path,
        ]
        // Only rewrite and reload when something changed (e.g. the app moved).
        if let existing = NSDictionary(contentsOf: plistURL) as? [String: Any],
           (existing["ProgramArguments"] as? [String]) == [executable, "--auto"] {
            return
        }
        try? FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else { return }
        try? data.write(to: plistURL, options: .atomic)
        launchctl(["bootstrap", "gui/\(getuid())", plistURL.path])
    }

    static func uninstall() {
        guard isInstalled else { return }
        launchctl(["bootout", "gui/\(getuid())/\(label)"])
        try? FileManager.default.removeItem(at: plistURL)
    }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    // MARK: Deciding and running

    static func dueTrigger(config: Config, now: Date = .now) -> HistoryEntry.Trigger? {
        if config.lowSpaceEnabled {
            let free = Disk.usage().free
            let threshold = Int64(config.lowSpaceThresholdGB) * 1_000_000_000
            let cooledDown = config.lastLowSpaceRun.map { now.timeIntervalSince($0) > lowSpaceCooldown } ?? true
            if free < threshold, cooledDown { return .lowSpace }
        }
        if config.scheduleEnabled {
            let reference = config.lastScheduledRun ?? config.automationStarted ?? now
            if let next = config.nextRun(after: reference), next <= now { return .scheduled }
        }
        return nil
    }

    /// Entry point of the background agent.
    static func runAgent() async {
        var config = Store.loadConfig()
        guard config.automationEnabled else { return }
        if config.automationStarted == nil {
            config.automationStarted = .now
            Store.save(config)
        }
        guard let trigger = dueTrigger(config: config) else { return }
        CrashContext.doing("Automation", "running the automatic clean (\(trigger.rawValue))")
        log("Running \(trigger.rawValue) clean")
        let entry = await performClean(config: config, trigger: trigger)
        // Re-read so we don't overwrite changes made in the app meanwhile.
        var fresh = Store.loadConfig()
        if trigger == .lowSpace { fresh.lastLowSpaceRun = .now } else { fresh.lastScheduledRun = .now }
        Store.save(fresh)
        log("Freed \(entry.freed.formattedBytes) from \(entry.items) items")
        if config.notify { await notify(entry) }
    }

    /// Scans the auto-clean targets (and inactive projects) and removes everything selected by default.
    static func performClean(config: Config, trigger: HistoryEntry.Trigger) async -> HistoryEntry {
        let progress = ScanProgress()
        let targets = Targets.automatic.filter { config.autoTargets.contains($0.id) }
        var groups = await Scanner.scan(targets: targets, exclusions: config.exclusions, progress: progress)
        // Never remove SDK / Gradle versions a project still points to: nobody is there to confirm.
        UsageIndex.annotate(&groups, roots: config.rootURLs)
        for g in groups.indices { groups[g].items.removeAll(where: \.isUsedByProject) }
        if config.autoProjects {
            let projects = await Scanner.scanProjects(roots: config.rootURLs, kinds: config.artifactKinds,
                                                      inactiveDays: config.inactiveDays, exclusions: config.exclusions, progress: progress)
            groups += projects.filter(\.selectedByDefault)
        }
        let items = groups.flatMap(\.items)
        let permanent = Set(groups.filter(\.alwaysPermanent).flatMap(\.items).map(\.url))
        // Moving to the Trash frees nothing: a low-space clean has to delete for good. It only takes rebuildable files.
        let mode: DeletionMode = trigger == .lowSpace ? .permanent : config.deletionMode
        let result = await Cleaner.clean(items, mode: mode, permanent: permanent, exclusions: config.exclusions)
        let summary = groups.prefix(3).map { $0.historyName ?? $0.title }.joined(separator: ", ")
        let entry = HistoryEntry(date: .now, trigger: trigger, freed: result.freed, items: result.removed,
                                 failures: result.failed.count, summary: summary)
        Store.append(entry)
        return entry
    }

    static func notify(_ entry: HistoryEntry) async {
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = entry.trigger == .lowSpace ? L("Disk was running low") : L("Scheduled clean finished")
        content.body = L("Cleaned \(entry.freed.formattedBytes). \(Disk.usage().free.formattedBytes) available now.")
        let request = UNNotificationRequest(identifier: entry.id.uuidString, content: content, trigger: nil)
        try? await center.add(request)
    }

    private static func log(_ message: String) {
        print("[\(Date.now.formatted(date: .numeric, time: .standard))] \(message)")
    }
}
