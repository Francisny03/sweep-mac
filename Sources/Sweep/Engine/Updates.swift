import Foundation
import AppKit

/// Checks GitHub for a newer Sweep release, at launch and once a day.
/// The request is anonymous: it sends nothing about this Mac or its user.
@MainActor @Observable
final class Updates {
    static let shared = Updates()

    struct Release: Equatable {
        let version: String
        let date: Date?
        let notes: String
        let page: URL
        let download: URL?
        /// SHA-256 of the download, as published by GitHub.
        let digest: String?
    }

    enum Step: Equatable { case idle, downloading(Double), installing, failed(String) }
    private(set) var step: Step = .idle
    var isInstalling: Bool { switch step { case .downloading, .installing: true; default: false } }
    /// Set by the app: true while files are being removed, when Sweep must not restart.
    var isBusy: () -> Bool = { false }

    /// The newest release, when it is newer than this copy of Sweep.
    private(set) var newer: Release?
    /// Shows the What's new sheet in the main window.
    var showWhatsNew = false

    private static let endpoint = URL(string: "https://api.github.com/repos/Francisny03/sweep-mac/releases/latest")!
    private static let dismissedKey = "dismissedUpdateVersion"
    private var timer: Timer?
    private var dismissed = UserDefaults.standard.string(forKey: Updates.dismissedKey)

    /// A newer release the user has not set aside with Later.
    var available: Release? {
        guard let newer, dismissed != newer.version else { return nil }
        return newer
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func start() {
        guard timer == nil else { return }
        Task { await check() }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
    }

    func check() async {
        CrashContext.doing("Updates", "checking for a new version")
        defer { CrashContext.done() }
        var request = URLRequest(url: Self.endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Sweep", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONDecoder().decode(GitHubRelease.self, from: data) else { return }
        let version = json.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard Self.isNewer(version, than: Self.currentVersion), let page = URL(string: json.html_url) else {
            newer = nil
            return
        }
        let asset = json.assets.first { $0.name.hasSuffix(".dmg") }
        let dmg = asset.flatMap { URL(string: $0.browser_download_url) }
        let digest = asset?.digest.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil }
        newer = Release(version: version, date: json.published_at, notes: json.body ?? "", page: page, download: dmg, digest: digest)
    }

    /// Hides the notice until the next version.
    func later() {
        guard let newer else { return }
        dismissed = newer.version
        if !isInstalling { step = .idle }
        UserDefaults.standard.set(newer.version, forKey: Self.dismissedKey)
        showWhatsNew = false
    }

    /// Whether this copy can replace itself. Otherwise the button opens the download in the browser.
    var canInstall: Bool {
        guard let release = available ?? newer else { return false }
        return release.download?.scheme == "https" && release.digest != nil && UpdateInstaller.canReplace(bundlePath: Bundle.main.bundlePath)
    }

    /// Downloads, checks and installs the new version, then reopens Sweep.
    func install() {
        guard canInstall, let release = available ?? newer, let url = release.download, let digest = release.digest else { return download() }
        guard !isInstalling else { return }
        guard !isBusy() else {
            step = .failed(L("Sweep is cleaning. Update when it has finished."))
            return
        }
        step = .downloading(0)
        Task {
            CrashContext.doing("Updates", "installing a new version")
            defer { CrashContext.done() }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try await UpdateInstaller.install(from: url, sha256: digest, version: release.version, over: Bundle.main.bundleURL,
                                                      bundleID: Bundle.main.bundleIdentifier ?? "") { done in
                        Task { @MainActor in
                            let updates = Updates.shared
                            guard updates.isInstalling else { return }
                            updates.step = done < 1 ? .downloading(done) : .installing
                        }
                    }
                }.value
                // Cleaning may have started during the download: let it finish before restarting.
                while isBusy() { try? await Task.sleep(for: .seconds(1)) }
                Relaunch.now()
            } catch {
                step = .failed(Self.explain(error))
            }
        }
    }

    private static func explain(_ error: Error) -> String {
        switch error as? UpdateInstaller.Problem {
        case .download: L("The download failed. Check your connection and try again.")
        case .damaged: L("The downloaded file is damaged, so it was not installed.")
        case .notSweep: L("The download is not the expected version, so it was not installed.")
        case .cannotReplace, nil: L("macOS did not let Sweep replace itself. Download the new version instead.")
        }
    }

    func download() {
        guard let release = available ?? newer else { return }
        NSWorkspace.shared.open(release.download ?? release.page)
        showWhatsNew = false
    }

    func openNotes() {
        guard let release = available ?? newer else { return }
        NSWorkspace.shared.open(release.page)
    }

    /// Compares dotted versions number by number: 1.10 is newer than 1.9.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }

    private struct GitHubRelease: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: String; let digest: String? }
        let tag_name: String
        let html_url: String
        let body: String?
        let published_at: Date?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey { case tag_name, html_url, body, published_at, assets }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tag_name = try c.decode(String.self, forKey: .tag_name)
            html_url = try c.decode(String.self, forKey: .html_url)
            body = try c.decodeIfPresent(String.self, forKey: .body)
            assets = (try? c.decode([Asset].self, forKey: .assets)) ?? []
            let raw = try c.decodeIfPresent(String.self, forKey: .published_at)
            published_at = raw.flatMap { ISO8601DateFormatter().date(from: $0) }
        }
    }
}

/// One line of the release notes: a bold lead, then the rest.
struct ReleaseNote: Identifiable {
    let id: Int
    let title: String
    let body: String

    /// Reads the "- **Lead** rest" lines of a GitHub release. Headings and other text are skipped.
    static func parse(_ markdown: String) -> [ReleaseNote] {
        var notes: [ReleaseNote] = []
        for line in markdown.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("- ") || t.hasPrefix("* ") else { continue }
            var text = String(t.dropFirst(2))
            var title = ""
            if text.hasPrefix("**"), let end = text.range(of: "**", range: text.index(text.startIndex, offsetBy: 2)..<text.endIndex) {
                title = String(text[text.index(text.startIndex, offsetBy: 2)..<end.lowerBound])
                text = String(text[end.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " :.–—-"))
            }
            text = text.replacingOccurrences(of: "**", with: "")
            if title.isEmpty { title = text; text = "" }
            if let first = text.first { text = first.uppercased() + text.dropFirst() }
            notes.append(ReleaseNote(id: notes.count, title: title, body: text))
        }
        return notes
    }
}
