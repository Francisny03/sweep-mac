import SwiftUI
import AppKit

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--auto") {
            // Launched by the LaunchAgent: decide, clean if needed, exit. No UI.
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                await Automation.runAgent()
                done.signal()
            }
            done.wait()
            exit(0)
        }
        SweepApp.main()
    }
}

struct SweepApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Sweep", id: "main") {
            RootView()
                .environment(model)
                .onAppear { model.requestNotifications() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1100, height: 720)

        Settings {
            SettingsView().environment(model)
        }

        MenuBarExtra {
            MenuBarContent().environment(model)
        } label: {
            Image(systemName: "sparkles")
        }
        .menuBarExtraStyle(.menu)
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("\(model.disk.free.formattedBytes) available")
        if let last = model.history.first {
            Text("Last clean: \(last.freed.formattedBytes), \(last.date.formatted(.relative(presentation: .named)))")
        }
        Divider()
        Button("Open Sweep") { show(.overview) }
        Button("Smart Scan…") {
            show(.overview)
            if model.smartPhase == .idle { Task { await model.smartScan() } }
        }
        Button("Automation…") { show(.automation) }
        Divider()
        Button("Quit Sweep") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func show(_ module: Module) {
        model.refreshDisk()
        model.module = module
        openWindow(id: "main")
        NSApp.activate()
    }
}
