import Foundation
import CryptoKit

/// Downloads a release, checks it, and puts it in place of this copy of Sweep.
enum UpdateInstaller {
    enum Problem: Error { case download, damaged, notSweep, cannotReplace }

    /// Only a copy in an Applications folder that the user can write to is replaced.
    static func canReplace(bundlePath: String) -> Bool {
        let fm = FileManager.default
        return Automation.canInstall(from: bundlePath) && fm.isWritableFile(atPath: bundlePath)
            && fm.isWritableFile(atPath: (bundlePath as NSString).deletingLastPathComponent)
    }

    /// `sha256` comes from GitHub with the release: the file must match it exactly.
    static func install(from source: URL, sha256: String, version: String, over bundle: URL, bundleID: String,
                        progress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("sweep-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let dmg = work.appendingPathComponent("Sweep.dmg")
        try await download(source, to: dmg, progress: progress)
        guard try hash(of: dmg) == sha256.lowercased() else { throw Problem.damaged }

        let mount = work.appendingPathComponent("mount")
        try fm.createDirectory(at: mount, withIntermediateDirectories: true)
        guard Shell.run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path],
                        timeout: 120)?.status == 0 else { throw Problem.damaged }
        defer { _ = Shell.run("/usr/bin/hdiutil", ["detach", mount.path, "-force"], timeout: 30) }

        let fresh = mount.appendingPathComponent("Sweep.app")
        try check(fresh, version: version, bundleID: bundleID)

        // Copy next to the app first, so the swap itself is instant and can't stop halfway.
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        defer { try? fm.removeItem(at: staging) }
        let staged = staging.appendingPathComponent("Sweep.app")
        do {
            try fm.copyItem(at: fresh, to: staged)
            try check(staged, version: version, bundleID: bundleID)
            _ = try fm.replaceItemAt(bundle, withItemAt: staged)
        } catch { throw (error as? Problem) ?? Problem.cannotReplace }
    }

    /// The right app, the announced version, and a signature that matches its contents.
    static func check(_ app: URL, version: String, bundleID: String) throws {
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              info["CFBundleIdentifier"] as? String == bundleID,
              let found = info["CFBundleShortVersionString"] as? String, sameVersion(found, version) else { throw Problem.notSweep }
        guard Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], timeout: 60)?.status == 0 else { throw Problem.damaged }
    }

    /// Releases are tagged 1.2.0 while the app says 1.2: both are the same version.
    static func sameVersion(_ a: String, _ b: String) -> Bool {
        func parts(_ v: String) -> [Substring] {
            var p = v.split(separator: ".")
            while p.last == "0" { p.removeLast() }
            return p
        }
        return parts(a) == parts(b)
    }

    static func hash(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var sha = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { sha.update(data: chunk) }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func download(_ url: URL, to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let watcher = Watcher(progress)
        guard let (temporary, response) = try? await URLSession.shared.download(from: url, delegate: watcher) else { throw Problem.download }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw Problem.download }
        try FileManager.default.moveItem(at: temporary, to: file)
    }

    private final class Watcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let report: @Sendable (Double) -> Void
        private var observation: NSKeyValueObservation?
        init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.progress.observe(\.fractionCompleted) { [report] p, _ in report(p.fractionCompleted) }
        }
    }
}
