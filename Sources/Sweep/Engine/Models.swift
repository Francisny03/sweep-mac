import Foundation

/// The cleaning areas shown in the sidebar.
enum Module: String, CaseIterable, Identifiable, Codable {
    case overview, system, developer, projects, largeFiles, trash, apps, automation

    var id: String { rawValue }

    /// The name shown to the user, in their language.
    var title: String { tr(englishTitle) }

    /// Used in the history and in crash reports, which stay in English.
    var englishTitle: String {
        switch self {
        case .overview: "Smart Care"
        case .system: "System Junk"
        case .developer: "Developer Junk"
        case .projects: "Project Cleanup"
        case .largeFiles: "Large Files"
        case .trash: "Trash"
        case .apps: "Uninstaller"
        case .automation: "Automation"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "sparkles"
        case .system: "trash"
        case .developer: "hammer"
        case .projects: "shippingbox"
        case .largeFiles: "doc.on.doc"
        case .trash: "trash"
        case .apps: "xmark.app"
        case .automation: "clock.arrow.2.circlepath"
        }
    }

    var tagline: String {
        switch self {
        case .overview: L("Scan everything at once and free up space in one click.")
        case .system: L("Caches, logs and the Trash that pile up behind the scenes.")
        case .developer: L("Xcode build data, package manager caches and SDK leftovers.")
        case .projects: L("node_modules, Flutter builds, Pods and other rebuildable folders inside your projects.")
        case .largeFiles: L("Find the biggest files in your home folder and decide what goes.")
        case .trash: L("What you threw away, from Finder or from Sweep. It takes space until you empty it.")
        case .apps: L("Remove an app together with the files it leaves behind.")
        case .automation: L("Clean on a schedule, or automatically when your disk runs low.")
        }
    }

    /// Modules that produce cleanable results.
    static let cleanable: [Module] = [.system, .developer, .projects, .largeFiles]
}

/// One file or folder that can be removed.
struct CleanItem: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let name: String
    let detail: String
    let size: Int64
    let modified: Date?
    /// For SDK and tool versions: whether a project still needs it.
    var usage: Usage? = nil
    var removal: Removal = .file

    /// How the item goes away. Most are files; some must be removed by the tool that owns them.
    enum Removal: Hashable {
        case file
        case simulator(udid: String)
        case emulator(ini: URL?)
        case docker(DevTools.DockerPart)
    }

    /// Whether single files inside it can be picked.
    var canOpen: Bool { removal == .file }

    var isUsedByProject: Bool { if case .usedBy = usage { true } else { false } }
}

/// A group of items (a cache type, a project, a file kind...).
struct CleanGroup: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    var items: [CleanItem]
    /// Whether the group's items are selected right after a scan.
    var selectedByDefault: Bool
    /// Items that must be removed permanently (e.g. emptying the Trash).
    var alwaysPermanent: Bool = false
    /// English name for the history, when it differs from the title.
    var historyName: String? = nil

    var size: Int64 { items.reduce(0) { $0 + $1.size } }
}

enum DeletionMode: String, Codable, CaseIterable, Identifiable {
    case trash, permanent
    var id: String { rawValue }
    var label: String { self == .trash ? L("Move to Trash") : L("Delete permanently") }
}

extension Int64 {
    var formattedBytes: String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false // "0 KB", not "Zero KB"
        return f.string(fromByteCount: self)
    }
}
