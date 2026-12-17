import Foundation

/// The cleaning areas shown in the sidebar.
enum Module: String, CaseIterable, Identifiable, Codable {
    case overview, system, developer, projects, largeFiles, automation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Smart Care"
        case .system: "System Junk"
        case .developer: "Developer Junk"
        case .projects: "Project Cleanup"
        case .largeFiles: "Large Files"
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
        case .automation: "clock.arrow.2.circlepath"
        }
    }

    var tagline: String {
        switch self {
        case .overview: "Scan everything at once and free up space in one click."
        case .system: "Caches, logs and the Trash that pile up behind the scenes."
        case .developer: "Xcode build data, package manager caches and SDK leftovers."
        case .projects: "node_modules, Flutter builds, Pods and other rebuildable folders inside your projects."
        case .largeFiles: "Find the biggest files in your home folder and decide what goes."
        case .automation: "Clean on a schedule, or automatically when your disk runs low."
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

    var size: Int64 { items.reduce(0) { $0 + $1.size } }
}

enum DeletionMode: String, Codable, CaseIterable, Identifiable {
    case trash, permanent
    var id: String { rawValue }
    var label: String { self == .trash ? "Move to Trash" : "Delete permanently" }
}

extension Int64 {
    var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: self, countStyle: .file)
    }
}
