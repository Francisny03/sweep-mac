import SwiftUI
import AppKit

struct SettingsView: View {
    @AppStorage(CrashReports.enabledKey) private var sendCrashReports = true
    @Environment(AppModel.self) private var model
    @Environment(FocusTimer.self) private var timer
    @State private var loginItem = LoginItem.shared

    var body: some View {
        @Bindable var model = model
        @Bindable var timer = timer
        TabView {
            Form {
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
                Text("Caches and build folders are rebuilt by your tools, so deleting them permanently is safe and frees space right away. Large files always go to the Trash.")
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
        }
        .frame(width: 520, height: 560)
        .onAppear { loginItem.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginItem.refresh()
        }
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
