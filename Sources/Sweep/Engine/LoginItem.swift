import AppKit
import ServiceManagement

/// Opens Sweep when the user logs in, through macOS's own login items.
/// macOS keeps the setting (System Settings › General › Login Items), so it is always read from there, never stored.
@MainActor @Observable
final class LoginItem {
    static let shared = LoginItem()

    private(set) var status = SMAppService.mainApp.status
    private(set) var error: String?

    /// On as soon as the user asked for it, even while macOS still waits for their approval.
    var isOn: Bool { status == .enabled || status == .requiresApproval }
    var needsApproval: Bool { status == .requiresApproval }

    /// The user can change it in System Settings at any time.
    func refresh() { status = SMAppService.mainApp.status }

    func set(_ on: Bool) {
        error = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            self.error = error.localizedDescription
        }
        refresh()
        // Registering throws while approval is pending; the approval message already says what to do.
        if needsApproval || isOn == on { error = nil }
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// True while handling the launch event of an app that macOS opened at login.
    /// Only valid inside `applicationDidFinishLaunching`.
    static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}
