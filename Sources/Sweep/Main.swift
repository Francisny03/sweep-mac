import SwiftUI
import AppKit

@main
enum Main {
    static func main() {
        CrashReports.start()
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

/// At login, Sweep starts quietly: only the menu bar icon, no window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard LoginItem.launchedAtLogin else { return }
        // Hidden, not closed: the menu bar panel and the Dock icon bring it back.
        AppWindows.main?.orderOut(nil)
    }

    /// Sweep lives in the menu bar: closing its last window must not quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct SweepApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel
    @State private var timer: FocusTimer
    private let statusBar: StatusBarController

    init() {
        let model = AppModel()
        let timer = FocusTimer()
        _model = State(initialValue: model)
        _timer = State(initialValue: timer)
        statusBar = StatusBarController(model: model, timer: timer)
    }

    var body: some Scene {
        Window("Sweep", id: "main") {
            RootView()
                .environment(model)
                .modifier(CaptureWindowActions())
                .onAppear { model.requestNotifications() }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1100, height: 720)

        Settings {
            SettingsView().environment(model).environment(timer)
        }
    }
}
