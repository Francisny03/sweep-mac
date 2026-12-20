import SwiftUI
import AppKit

/// Pick an app on the left, see what would go on the right. Everything goes to the Trash.
struct UninstallerView: View {
    @Environment(AppModel.self) private var model
    private let palette = Palette.of(.apps)
    @State private var apps: [InstalledApp] = []
    @State private var sizes: [URL: Int64] = [:]
    @State private var loading = true
    @State private var search = ""
    @State private var selectedURL: URL?
    @State private var leftovers: [Uninstaller.Leftover]?
    @State private var picked: Set<URL> = []
    @State private var confirming = false
    @State private var outcome: Outcome?

    private struct Outcome { let app: InstalledApp; let removed: Bool; let freed: Int64; let kept: [URL] }

    private var selected: InstalledApp? { apps.first { $0.url == selectedURL } }
    private var shown: [InstalledApp] {
        search.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Module.apps.title).font(.rounded(40, .bold))
                Text(Module.apps.tagline).foregroundStyle(.white.opacity(0.7))
            }
            HStack(spacing: 12) {
                appList.frame(width: 300)
                detail
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 32).padding(.top, 34).padding(.bottom, 28)
        .task { await load() }
        .task(id: selectedURL) { await findLeftovers() }
        .alert(L("Move \(selected?.name ?? "") to the Trash?"), isPresented: $confirming) {
            Button("Move to Trash") { Task { await uninstall() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(picked.isEmpty ? L("Only the app goes. You can put it back from the Trash.")
                 : picked.count == 1 ? L("The app and 1 file it left go together. You can put them back from the Trash.")
                 : L("The app and \(picked.count) files it left go together. You can put them back from the Trash."))
        }
    }

    // MARK: List

    private var appList: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField("Search apps", text: $search).textFieldStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if shown.isEmpty {
                Text("No app found").foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) { ForEach(shown) { row($0) } }.padding(6)
                }
            }
        }
        .glass()
    }

    private func row(_ app: InstalledApp) -> some View {
        Button { selectedURL = app.url; outcome = nil } label: {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).lineLimit(1)
                    Text(usage(app))
                        .font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 4)
                if let size = sizes[app.url] {
                    Text(size.formattedBytes).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.75)).fixedSize()
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(selectedURL == app.url ? .white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        Group {
            if let outcome {
                outcomeView(outcome)
            } else if let app = selected {
                appDetail(app)
            } else {
                VStack(spacing: 16) {
                    Emblem(symbol: Module.apps.symbol, palette: palette, size: 120)
                    Text("Choose an app to see the files it leaves behind.").foregroundStyle(.white.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .glass()
    }

    private func appDetail(_ app: InstalledApp) -> some View {
        let running = !Uninstaller.running(app).isEmpty
        let protected = model.config.exclusions.protects(app.url)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path)).resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title2.weight(.semibold)).lineLimit(1)
                    Text([app.version.map { L("Version \($0)") }, app.bundleID].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1).textSelection(.enabled)
                }
                Spacer()
                Text((sizes[app.url] ?? 0).formattedBytes).font(.rounded(20, .semibold)).monospacedDigit()
            }
            .padding(18)
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)

            if let leftovers {
                if leftovers.isEmpty {
                    Text(hasTwin(app) ? L("Another copy of this app is installed and shares its files, so they stay.")
                         : L("No other files found for this app."))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(18)
                    Spacer(minLength: 0)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            section(L("Files it leaves behind"), leftovers.filter(\.certain))
                            section(L("Same name, check before removing"), leftovers.filter { !$0.certain })
                        }
                        .padding(10)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for its files…").foregroundStyle(.white.opacity(0.6))
                }
                .padding(18)
                Spacer(minLength: 0)
            }

            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            HStack(spacing: 12) {
                Text(protected ? L("This app is in your exclusions.") : running ? L("Quit \(app.name) before removing it.")
                     : L("\(total(app).formattedBytes) will go to the Trash"))
                    .font(.callout).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                Spacer()
                if running {
                    SecondaryButton(title: L("Quit it"), symbol: "power") {
                        Uninstaller.running(app).forEach { $0.terminate() }
                        Task { try? await Task.sleep(for: .seconds(1.5)); refreshTick += 1 }
                    }
                }
                Button { confirming = true } label: {
                    Text("Uninstall").fontWeight(.semibold).foregroundStyle(palette.deep)
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .disabled(running || protected || leftovers == nil || model.removingApp)
                .opacity(running || protected || leftovers == nil || model.removingApp ? 0.45 : 1)
            }
            .padding(16)
            .id(refreshTick)
        }
    }

    /// Redraws the footer after asking an app to quit.
    @State private var refreshTick = 0

    @ViewBuilder
    private func section(_ title: String, _ files: [Uninstaller.Leftover]) -> some View {
        if !files.isEmpty {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
            ForEach(files) { file in
                HStack(spacing: 12) {
                    Button { if picked.contains(file.url) { picked.remove(file.url) } else { picked.insert(file.url) } } label: {
                        CheckCircle(state: picked.contains(file.url), palette: palette)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .accessibilityLabel(file.url.lastPathComponent)
                    .accessibilityAddTraits(picked.contains(file.url) ? .isSelected : [])
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Text(Scanner.displayPath(file.url.deletingLastPathComponent())).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(file.size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
                    Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: {
                        Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help("Show in Finder")
                    .accessibilityLabel("Show in Finder")
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
            }
        }
    }

    private func outcomeView(_ o: Outcome) -> some View {
        VStack(spacing: 14) {
            Image(systemName: o.removed ? "checkmark" : "exclamationmark.triangle.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(o.removed ? palette.deep : .white)
                .frame(width: 84, height: 84)
                .background(o.removed ? palette.accent : Color.black.opacity(0.3), in: Circle())
            Text(o.removed ? L("\(o.app.name) is in the Trash") : L("macOS kept \(o.app.name)"))
                .font(.rounded(24, .semibold))
            Text(o.removed ? L("\(o.freed.formattedBytes) will be free once you empty the Trash.")
                 : L("Nothing was removed. Drag the app to the Trash in Finder, or allow Sweep in System Settings › Privacy & Security › App Management."))
                .foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 380)
            if !o.kept.isEmpty {
                Text(L("Could not be moved: \(o.kept.map(\.lastPathComponent).joined(separator: ", "))"))
                    .font(.callout).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).frame(maxWidth: 380)
            }
            if o.removed {
                TrashButtons(onEmptied: model.refreshDisk).padding(.top, 6)
            } else {
                SecondaryButton(title: L("Show in Finder"), symbol: "magnifyingglass") {
                    NSWorkspace.shared.activateFileViewerSelecting([o.app.url])
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Open now, the Spotlight date, else the date of its own files.
    private func usage(_ app: InstalledApp) -> String {
        if !Uninstaller.running(app).isEmpty { return L("Open now") }
        if let date = app.lastOpened { return L("Opened \(date.formatted(.relative(presentation: .named)))") }
        if let date = app.lastActive { return L("Used \(date.formatted(.relative(presentation: .named)))") }
        return L("Last use unknown")
    }

    // MARK: Work

    private func total(_ app: InstalledApp) -> Int64 {
        (sizes[app.url] ?? 0) + (leftovers ?? []).filter { picked.contains($0.url) }.reduce(0) { $0 + $1.size }
    }

    private func hasTwin(_ app: InstalledApp) -> Bool {
        guard let id = app.bundleID?.lowercased() else { return false }
        return apps.contains { $0.url != app.url && $0.bundleID?.lowercased() == id }
    }

    private func load() async {
        apps = await Task.detached(priority: .userInitiated) { Uninstaller.installedApps() }.value
        loading = false
        for app in apps where sizes[app.url] == nil {
            if Task.isCancelled { return }
            sizes[app.url] = await Task.detached(priority: .utility) { Scanner.size(of: app.url) }.value
        }
    }

    private func findLeftovers() async {
        leftovers = nil
        picked = []
        guard let app = selected else { return }
        let apps = apps, exclusions = model.config.exclusions
        let found = await Task.detached(priority: .userInitiated) {
            Uninstaller.leftovers(of: app, installed: apps, exclusions: exclusions)
        }.value
        guard !Task.isCancelled, selectedURL == app.url else { return }
        leftovers = found
        // Files found only by name may belong to something else: the user decides.
        picked = Set(found.filter(\.certain).map(\.url))
    }

    private func uninstall() async {
        guard let app = selected, !model.removingApp, Uninstaller.running(app).isEmpty else { return }
        let exclusions = model.config.exclusions
        guard !exclusions.protects(app.url) else { return }
        CrashContext.doing("Uninstaller", "removing an app")
        model.removingApp = true
        defer { model.removingApp = false; CrashContext.done() }
        let files = (leftovers ?? []).filter { picked.contains($0.url) && !exclusions.protects($0.url) }
        var freed = sizes[app.url] ?? 0
        // The app first: if macOS refuses, its files must stay too.
        guard await Uninstaller.moveToTrash(app.url) else {
            outcome = Outcome(app: app, removed: false, freed: 0, kept: [])
            return
        }
        var kept: [URL] = []
        for file in files {
            if await Uninstaller.moveToTrash(file.url) { freed += file.size } else { kept.append(file.url) }
        }
        var result = Cleaner.Result()
        result.freed = freed
        result.trashed = freed
        result.removed = 1 + files.count - kept.count
        result.failed = kept
        model.log(result, summary: app.name)
        model.refreshDisk()
        outcome = Outcome(app: app, removed: true, freed: freed, kept: kept)
        apps.removeAll { $0.url == app.url }
        selectedURL = nil
    }
}
