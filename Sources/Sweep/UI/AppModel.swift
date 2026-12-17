import SwiftUI
import UserNotifications

@MainActor @Observable
final class ModuleState {
    enum Phase: Equatable {
        case idle, scanning, results, cleaning, done
    }

    let module: Module
    var phase: Phase = .idle
    var groups: [CleanGroup] = []
    var selected: Set<URL> = []
    var focusedGroup: String?
    var progress = ScanProgress()
    var lastResult: Cleaner.Result?
    var scannedAt: Date?

    init(module: Module) { self.module = module }

    var foundSize: Int64 { groups.reduce(0) { $0 + $1.size } }
    /// Files picked inside an opened row, keyed by that row's URL, when only part of it is selected.
    var childSelection: [URL: [CleanItem]] = [:]

    var selectedItems: [CleanItem] {
        groups.flatMap(\.items).flatMap { item -> [CleanItem] in
            if selected.contains(item.url) { return [item] }
            return childSelection[item.url] ?? []
        }
    }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    /// Selected items that a project still needs (Gradle / Flutter versions).
    var usedSelectedItems: [CleanItem] { selectedItems.filter(\.isUsedByProject) }

    /// Everything except what projects still use.
    func selectAllSafe() {
        selected = Set(groups.flatMap(\.items).filter { !$0.isUsedByProject }.map(\.url))
        childSelection = [:]
    }

    func clearSelection() {
        selected = []
        childSelection = [:]
    }

    /// true = whole row, nil = some files inside it, false = nothing.
    func rowState(_ item: CleanItem) -> Bool? {
        if selected.contains(item.url) { return true }
        return childSelection[item.url]?.isEmpty == false ? nil : false
    }

    func isChildSelected(_ child: URL, in parent: URL) -> Bool {
        selected.contains(parent) || childSelection[parent]?.contains { $0.url == child } == true
    }

    /// Ticks or unticks one file inside a row. `all` is every file in that row.
    func toggleChild(_ child: CleanItem, in parent: URL, all: [CleanItem]) {
        var picked = selected.contains(parent) ? Set(all.map(\.url)) : Set((childSelection[parent] ?? []).map(\.url))
        if picked.contains(child.url) { picked.remove(child.url) } else { picked.insert(child.url) }
        if picked.count == all.count {
            selected.insert(parent)
            childSelection[parent] = nil
        } else {
            selected.remove(parent)
            let chosen = all.filter { picked.contains($0.url) }
            childSelection[parent] = chosen.isEmpty ? nil : chosen
        }
    }

    func selectionState(of group: CleanGroup) -> Bool? {
        let count = group.items.filter { selected.contains($0.url) }.count
        let partial = group.items.contains { childSelection[$0.url] != nil }
        if count == 0 && !partial { return false }
        return count == group.items.count ? true : nil
    }

    func toggle(group: CleanGroup) {
        let urls = group.items.map(\.url)
        for url in urls { childSelection[url] = nil }
        if selectionState(of: group) == true { selected.subtract(urls) } else { selected.formUnion(urls) }
    }

    func toggle(item: CleanItem) {
        childSelection[item.url] = nil
        if selected.contains(item.url) { selected.remove(item.url) } else { selected.insert(item.url) }
    }

    func setResults(_ groups: [CleanGroup]) {
        self.groups = groups
        // Default selection per group, then the usage check wins: unused versions in, used ones out.
        var picked = Set(groups.filter(\.selectedByDefault).flatMap(\.items).map(\.url))
        for item in groups.flatMap(\.items) {
            switch item.usage {
            case .unused: picked.insert(item.url)
            case .usedBy: picked.remove(item.url)
            case nil: break
            }
        }
        selected = picked
        childSelection = [:]
        focusedGroup = groups.first?.id
        scannedAt = .now
        phase = groups.isEmpty ? .done : .results
        if groups.isEmpty { lastResult = Cleaner.Result() }
    }

    func reset() {
        phase = .idle
        groups = []
        clearSelection()
        lastResult = nil
    }
}

@MainActor @Observable
final class AppModel {
    var module: Module = .overview
    var config: Config {
        didSet {
            guard config != oldValue else { return }
            if config.automationEnabled && config.automationStarted == nil { config.automationStarted = .now }
            Store.save(config)
            if config.automationEnabled != oldValue.automationEnabled { Automation.sync(with: config) }
        }
    }
    var disk = Disk.usage()
    var history: [HistoryEntry] = Store.loadHistory()
    var states: [Module: ModuleState] = [:]
    /// Smart Care runs several modules in a row; this is the one in progress.
    var smartScanStep: Module?
    var smartPhase: ModuleState.Phase = .idle
    var smartFreed: Int64 = 0

    init() {
        config = Store.loadConfig()
        for m in Module.cleanable { states[m] = ModuleState(module: m) }
        Automation.sync(with: config)
    }

    func state(_ module: Module) -> ModuleState { states[module]! }

    /// Disk warmth for the low-space look, taking the auto-clean threshold into account.
    func warmth(_ usage: Disk.Usage? = nil) -> Double {
        (usage ?? disk).warmth(autoCleanGB: config.lowSpaceEnabled ? config.lowSpaceThresholdGB : nil)
    }

    func refreshDisk() {
        disk = Disk.usage()
        history = Store.loadHistory()
    }

    // MARK: Scanning

    func scan(_ module: Module) async {
        CrashContext.doing(module.title, "scanning \(module.title.lowercased())")
        defer { CrashContext.done() }
        let state = state(module)
        let progress = ScanProgress()
        state.progress = progress
        state.lastResult = nil
        state.phase = .scanning
        let config = config
        let groups: [CleanGroup] = await Task.detached(priority: .userInitiated) {
            switch module {
            case .system:
                return await Scanner.scan(targets: Targets.targets(for: module), progress: progress)
            case .developer:
                var groups = await Scanner.scan(targets: Targets.targets(for: module), progress: progress)
                // Usage check: which Gradle / Flutter versions do the projects still ask for?
                progress.visit("Checking which versions your projects use…")
                UsageIndex.annotate(&groups, roots: config.rootURLs)
                return groups
            case .projects:
                return await Scanner.scanProjects(roots: config.rootURLs, kinds: config.artifactKinds,
                                                  inactiveDays: config.inactiveDays, progress: progress)
            case .largeFiles:
                return Scanner.scanLargeFiles(minimumBytes: Int64(config.largeFileMinimumMB) * 1_000_000, progress: progress)
            default:
                return []
            }
        }.value
        if progress.isCancelled { state.reset(); return }
        state.setResults(groups)
    }

    func cancelScan(_ module: Module) {
        state(module).progress.cancel()
    }

    static let smartModules: [Module] = [.system, .developer, .projects]

    func smartScan() async {
        smartPhase = .scanning
        for m in Self.smartModules {
            smartScanStep = m
            await scan(m)
            if smartPhase != .scanning { return } // cancelled
        }
        smartScanStep = nil
        smartPhase = .results
    }

    func cancelSmartScan() {
        smartPhase = .idle
        if let step = smartScanStep { cancelScan(step) }
        smartScanStep = nil
    }

    var smartFound: Int64 { Self.smartModules.reduce(0) { $0 + state($1).foundSize } }
    var smartSelected: Int64 { Self.smartModules.reduce(0) { $0 + state($1).selectedSize } }

    // MARK: Cleaning

    @discardableResult
    func clean(_ module: Module, record: Bool = true) async -> Cleaner.Result {
        CrashContext.doing(module.title, "cleaning \(module.title.lowercased())")
        defer { CrashContext.done() }
        let state = state(module)
        let items = state.selectedItems
        let permanentRows = state.groups.filter(\.alwaysPermanent).flatMap(\.items).map(\.url)
        let permanent = Set(permanentRows + permanentRows.flatMap { state.childSelection[$0]?.map(\.url) ?? [] })
        // Large files are personal files: always recoverable from the Trash.
        let mode: DeletionMode = module == .largeFiles ? .trash : config.deletionMode
        state.phase = .cleaning
        let result = await Cleaner.clean(items, mode: mode, permanent: permanent)
        state.lastResult = result
        state.phase = .done
        // Drop what was removed from the results so a re-review stays accurate.
        let removed = Set(items.map(\.url)).subtracting(result.failed)
        for i in state.groups.indices { state.groups[i].items.removeAll { removed.contains($0.url) } }
        // Rows where only some files went: keep the row, smaller by what was removed.
        for (parent, children) in state.childSelection {
            let freed = children.filter { removed.contains($0.url) }.reduce(0) { $0 + $1.size }
            for g in state.groups.indices {
                if let i = state.groups[g].items.firstIndex(where: { $0.url == parent }) {
                    let old = state.groups[g].items[i]
                    state.groups[g].items[i] = CleanItem(url: old.url, name: old.name, detail: old.detail,
                                                         size: max(0, old.size - freed), modified: old.modified, usage: old.usage)
                }
            }
        }
        state.childSelection = [:]
        state.groups.removeAll { $0.items.isEmpty }
        state.selected.subtract(removed)
        if record {
            log(result, summary: module.title)
        }
        refreshDisk()
        return result
    }

    var smartUsedSelected: [CleanItem] { Self.smartModules.flatMap { state($0).usedSelectedItems } }

    func deselectUsed(in modules: [Module]) {
        for m in modules { state(m).selected.subtract(state(m).usedSelectedItems.map(\.url)) }
    }

    func smartClean() async {
        smartPhase = .cleaning
        var total = Cleaner.Result()
        for m in Self.smartModules where state(m).selectedSize > 0 {
            smartScanStep = m
            let r = await clean(m, record: false)
            total.freed += r.freed
            total.removed += r.removed
            total.failed += r.failed
        }
        smartScanStep = nil
        smartFreed = total.freed
        log(total, summary: "Smart Care")
        smartPhase = .done
    }

    private func log(_ result: Cleaner.Result, summary: String) {
        guard result.removed > 0 else { return }
        Store.append(HistoryEntry(date: .now, trigger: .manual, freed: result.freed, items: result.removed,
                                  failures: result.failed.count, summary: summary))
        history = Store.loadHistory()
    }

    func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}
