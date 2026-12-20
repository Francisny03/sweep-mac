import SwiftUI
import AppKit

struct SettingsView: View {
    @AppStorage(CrashReports.enabledKey) private var sendCrashReports = true
    @Environment(AppModel.self) private var model
    @Environment(FocusTimer.self) private var timer
    @State private var loginItem = LoginItem.shared
    @State private var language = AppLanguage.current
    /// The language Sweep started with: another choice needs a restart.
    private static let startLanguage = AppLanguage.current

    var body: some View {
        @Bindable var model = model
        @Bindable var timer = timer
        TabView {
            Form {
                Section("Language") {
                    Picker("Sweep speaks", selection: $language) {
                        ForEach(AppLanguage.allCases) { Text($0.label).tag($0) }
                    }
                    .onChange(of: language) { _, new in AppLanguage.current = new }
                    if language != Self.startLanguage {
                        HStack {
                            Text("Sweep changes language when it reopens.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Reopen now") { Relaunch.now() }
                                .disabled(model.isCleaning)
                        }
                    }
                }
                Section("Startup") {
                    Toggle("Open Sweep at login", isOn: Binding(
                        get: { loginItem.isOn },
                        set: { loginItem.set($0) }
                    ))
                    if loginItem.needsApproval {
                        HStack {
                            Text("macOS is waiting for your approval. Turn Sweep on in Login Items.")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Open Login Items") { loginItem.openSystemSettings() }
                        }
                    } else if let error = loginItem.error {
                        Text("Couldn't change this setting: \(error)")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Sweep starts quietly in the menu bar, without opening its window.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Picker("When cleaning junk", selection: $model.config.deletionMode) {
                    ForEach(DeletionMode.allCases) { Text($0.label).tag($0) }
                }
                Text("The Trash lets you change your mind, but the space only comes back once you empty it. Large files always go to the Trash. Cleaning because space is low always deletes for good.")
                    .font(.caption).foregroundStyle(.secondary)
                Stepper("Large files: bigger than \(model.config.largeFileMinimumMB) MB",
                        value: $model.config.largeFileMinimumMB, in: 100...10_000, step: 100)
                Section("Timer") {
                    Toggle("Keep ringing until I stop the timer", isOn: $timer.keepRinging)
                    HStack {
                        Text("When off, Bubble plays 5 times, then stops.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Play sound") { FocusTimer.previewChime() }
                    }
                }
                Section("Privacy") {
                    Toggle("Send anonymous crash reports", isOn: Binding(
                        get: { sendCrashReports },
                        set: { sendCrashReports = $0; CrashReports.isEnabled = $0 }
                    ))
                    Text("If Sweep crashes, it sends what went wrong in its code to its developer, with the versions of Sweep and macOS. Never your files, folder names, Mac name or anything about you.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("Folders to search for projects") {
                    List {
                        ForEach(model.config.projectRoots, id: \.self) { root in
                            HStack {
                                Image(systemName: "folder")
                                Text(root)
                                Spacer()
                                Button {
                                    model.config.projectRoots.removeAll { $0 == root }
                                } label: { Image(systemName: "minus.circle") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    Button("Add Folder…") { addFolder() }
                }
                Section("Rebuildable folders to look for") {
                    ForEach(ArtifactKind.allCases) { kind in
                        Toggle(kind.label, isOn: Binding(
                            get: { model.config.artifactKinds.contains(kind) },
                            set: { on in
                                if on { model.config.artifactKinds.insert(kind) } else { model.config.artifactKinds.remove(kind) }
                            }))
                    }
                }
                Section {
                    Stepper("Inactive after \(model.config.inactiveDays) days", value: $model.config.inactiveDays, in: 1...365)
                    Text("Projects you have not touched for this long are selected automatically after a scan and included in automatic cleans.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Projects", systemImage: "shippingbox") }

            Form {
                Section("Never touch") {
                    if model.config.excluded.isEmpty {
                        Text("Nothing here yet.").foregroundStyle(.secondary)
                    }
                    ForEach(model.config.excluded, id: \.self) { entry in
                        HStack {
                            Image(systemName: "hand.raised")
                            Text(entry).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { model.config.excluded.removeAll { $0 == entry } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove from the list")
                        }
                    }
                    Button("Add Files or Folders…") { addExclusions() }
                }
                Text("Sweep never scans, cleans or uninstalls what is in this list, even in automatic cleans. A folder protects everything inside it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .tabItem { Label("Exclusions", systemImage: "hand.raised") }
        }
        .frame(width: 520, height: 640)
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
    }

    private func addExclusions() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(model.exclude)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for url in panel.urls {
            let path = url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
            if !model.config.projectRoots.contains(path) { model.config.projectRoots.append(path) }
        }
    }
}
