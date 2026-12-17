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

struct SweepApp: App {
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
