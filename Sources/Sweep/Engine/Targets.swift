import Foundation

/// A well-known place where junk accumulates.
struct JunkTarget: Identifiable {
    enum Mode {
        /// Every child of the folder is an item (the folder itself stays).
        case contents
        /// The folder itself is a single item.
        case whole
        /// Files directly inside the folder whose extension matches.
        case files(extensions: Set<String>)
    }

    let id: String
    let module: Module
    let title: String
    let subtitle: String
    let symbol: String
    let paths: [String]
    var mode: Mode = .contents
    var exclude: Set<String> = []
    var defaultOn: Bool = true
    var alwaysPermanent: Bool = false

    var urls: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return paths.map { home.appendingPathComponent($0) }
    }
}

enum Targets {
    /// Cache folders that have their own dedicated target, so they are not counted twice.
    private static let separatelyHandledCaches: Set<String> = [
        "Homebrew", "CocoaPods", "pip", "Yarn", "ms-playwright", "com.sweep.app",
        // Removing these can trigger iCloud re-syncs or sign-in prompts.
        "com.apple.bird", "CloudKit", "com.apple.akd", "com.apple.nsurlsessiond",
        "com.apple.containermanagerd", "FamilyCircle",
    ]

    static let all: [JunkTarget] = [
        // MARK: System
        JunkTarget(id: "user-caches", module: .system, title: "App caches",
                   subtitle: "Temporary data apps rebuild on their own",
                   symbol: "internaldrive", paths: ["Library/Caches"],
                   exclude: separatelyHandledCaches),
        JunkTarget(id: "user-logs", module: .system, title: "Logs & crash reports",
                   subtitle: "Diagnostic files apps write and never read again",
                   symbol: "doc.text", paths: ["Library/Logs"]),
        JunkTarget(id: "installers", module: .system, title: "Installers in Downloads",
                   subtitle: ".dmg, .pkg and .xip files you have probably already installed",
                   symbol: "arrow.down.app", paths: ["Downloads"],
                   mode: .files(extensions: ["dmg", "pkg", "xip", "mpkg"]), defaultOn: false),
        JunkTarget(id: "trash", module: .system, title: "Trash",
                   subtitle: "Files you already threw away",
                   symbol: "trash", paths: [".Trash"], alwaysPermanent: true),

        // MARK: Developer
        JunkTarget(id: "xcode-derived", module: .developer, title: "Xcode DerivedData",
                   subtitle: "Build products and indexes, rebuilt on the next build",
                   symbol: "hammer", paths: ["Library/Developer/Xcode/DerivedData"]),
        JunkTarget(id: "xcode-devicesupport", module: .developer, title: "Device support files",
                   subtitle: "Debug symbols for old iOS, watchOS and tvOS versions",
                   symbol: "iphone",
                   paths: ["Library/Developer/Xcode/iOS DeviceSupport",
                           "Library/Developer/Xcode/watchOS DeviceSupport",
                           "Library/Developer/Xcode/tvOS DeviceSupport"]),
        JunkTarget(id: "xcode-previews", module: .developer, title: "SwiftUI previews",
                   subtitle: "Preview simulator data", symbol: "rectangle.on.rectangle",
                   paths: ["Library/Developer/Xcode/UserData/Previews"]),
        JunkTarget(id: "sim-caches", module: .developer, title: "Simulator caches",
                   subtitle: "CoreSimulator dyld and runtime caches", symbol: "ipad",
                   paths: ["Library/Developer/CoreSimulator/Caches"]),
        JunkTarget(id: "xcode-archives", module: .developer, title: "Xcode archives",
                   subtitle: "Old app builds kept for re-distribution", symbol: "archivebox",
                   paths: ["Library/Developer/Xcode/Archives"], defaultOn: false),
        JunkTarget(id: "npm", module: .developer, title: "npm cache",
                   subtitle: "Downloaded package tarballs", symbol: "shippingbox",
                   paths: [".npm/_cacache"], mode: .whole),
        JunkTarget(id: "yarn", module: .developer, title: "Yarn cache",
                   subtitle: "Downloaded package archives", symbol: "shippingbox",
                   paths: ["Library/Caches/Yarn", ".yarn/berry/cache"]),
        JunkTarget(id: "pnpm", module: .developer, title: "pnpm store",
                   subtitle: "Shared package store", symbol: "shippingbox",
                   paths: ["Library/pnpm/store"]),
        JunkTarget(id: "gradle", module: .developer, title: "Gradle caches",
                   subtitle: "Downloaded dependencies and build caches", symbol: "cube",
                   paths: [".gradle/caches"]),
        JunkTarget(id: "gradle-wrapper", module: .developer, title: "Gradle distributions",
                   subtitle: "Old Gradle versions downloaded by wrappers", symbol: "cube.transparent",
                   paths: [".gradle/wrapper/dists"], defaultOn: false),
        JunkTarget(id: "cocoapods", module: .developer, title: "CocoaPods cache",
                   subtitle: "Downloaded pod sources", symbol: "leaf",
                   paths: ["Library/Caches/CocoaPods"]),
        JunkTarget(id: "homebrew", module: .developer, title: "Homebrew downloads",
                   subtitle: "Bottles and source archives already installed", symbol: "mug",
                   paths: ["Library/Caches/Homebrew"]),
        JunkTarget(id: "pip", module: .developer, title: "pip cache",
                   subtitle: "Downloaded Python wheels", symbol: "chevron.left.forwardslash.chevron.right",
                   paths: ["Library/Caches/pip"]),
        JunkTarget(id: "pub-cache", module: .developer, title: "Dart pub cache",
                   subtitle: "Flutter & Dart packages, re-downloaded on next pub get",
                   symbol: "bird", paths: [".pub-cache/hosted", ".pub-cache/git"], defaultOn: false),
        JunkTarget(id: "fvm", module: .developer, title: "FVM Flutter versions",
                   subtitle: "Flutter SDKs installed by fvm", symbol: "bird",
                   paths: ["fvm/versions", "Library/Application Support/fvm/versions"], defaultOn: false),
        JunkTarget(id: "playwright", module: .developer, title: "Playwright browsers",
                   subtitle: "Browser builds used for testing", symbol: "globe",
                   paths: ["Library/Caches/ms-playwright"], defaultOn: false),
    ]

    static func targets(for module: Module) -> [JunkTarget] {
        all.filter { $0.module == module }
    }

    static func target(id: String) -> JunkTarget? {
        all.first { $0.id == id }
    }
}

/// Rebuildable folders found inside projects.
enum ArtifactKind: String, CaseIterable, Codable, Identifiable {
    case nodeModules, flutterBuild, dartTool, pods, gradle, androidBuild, rustTarget, nextCache, nuxtCache, turboCache

    var id: String { rawValue }

    var label: String {
        switch self {
        case .nodeModules: "node_modules"
        case .flutterBuild: "Flutter build"
        case .dartTool: ".dart_tool"
        case .pods: "CocoaPods"
        case .gradle: "Gradle project cache"
        case .androidBuild: "Android build"
        case .rustTarget: "Rust target"
        case .nextCache: "Next.js cache"
        case .nuxtCache: "Nuxt cache"
        case .turboCache: "Turborepo cache"
        }
    }

    /// Recognize an artifact folder from its name and the files next to it.
    static func match(folder name: String, siblings: (String) -> Bool) -> ArtifactKind? {
        switch name {
        case "node_modules" where siblings("package.json"): .nodeModules
        case "build" where siblings("pubspec.yaml"): .flutterBuild
        case "build" where siblings("build.gradle") || siblings("build.gradle.kts"): .androidBuild
        case ".dart_tool" where siblings("pubspec.yaml"): .dartTool
        case "Pods" where siblings("Podfile"): .pods
        case ".gradle" where siblings("settings.gradle") || siblings("settings.gradle.kts") || siblings("build.gradle") || siblings("build.gradle.kts"): .gradle
        case "target" where siblings("Cargo.toml"): .rustTarget
        case ".next" where siblings("package.json"): .nextCache
        case ".nuxt" where siblings("package.json"): .nuxtCache
        case ".turbo" where siblings("package.json"): .turboCache
        default: nil
        }
    }
}
