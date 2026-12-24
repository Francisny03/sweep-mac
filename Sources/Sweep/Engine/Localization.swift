import Foundation
import AppKit

/// Translated text. The English sentence is the key; `Resources/fr.lproj` holds the French one.
func L(_ key: String.LocalizationValue) -> String { String(localized: key) }

/// Translates a fixed English text held in a variable, such as a cleaning target's title.
/// Text with no translation comes back unchanged.
func tr(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }

/// The language Sweep speaks. macOS reads the same setting (System Settings › Language › Applications).
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, en, fr
    var id: String { rawValue }

    /// Each language is written in its own name, so people can find theirs.
    var label: String {
        switch self {
        case .system: L("Same as this Mac")
        case .en: "English"
        case .fr: "Français"
        }
    }

    private static let key = "AppleLanguages"

    static var current: AppLanguage {
        get {
            guard let id = Bundle.main.bundleIdentifier,
                  let list = UserDefaults.standard.persistentDomain(forName: id)?[key] as? [String],
                  let first = list.first else { return .system }
            return AppLanguage(rawValue: String(first.prefix(2))) ?? .system
        }
        set {
            if newValue == .system { UserDefaults.standard.removeObject(forKey: key) } else {
                UserDefaults.standard.set([newValue.rawValue], forKey: key)
            }
        }
    }
}

enum Relaunch {
    /// Quits Sweep and opens it again from the same place, once this process is gone.
    @MainActor static func now() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The path is passed as an argument, never pasted into the script.
        p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$2\"",
                       "sweep", "\(getpid())", Bundle.main.bundlePath]
        guard (try? p.run()) != nil else { return }
        NSApp.quitClosingSheets()
    }
}

extension NSApplication {
    /// macOS ignores a request to quit while a sheet is open (What's new, a confirmation): close them first.
    func quitClosingSheets() {
        for window in windows {
            for sheet in window.sheets.reversed() { window.endSheet(sheet, returnCode: .cancel) }
        }
        terminate(nil)
    }
}
