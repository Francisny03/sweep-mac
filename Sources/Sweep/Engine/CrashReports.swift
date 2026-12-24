import Foundation
import Sentry

/// Anonymous crash reports, sent to Sentry when Sweep crashes or hangs.
/// No file names, paths, Mac name or user details: only the stack trace, the macOS version and Sweep's version.
/// The user can turn it off in Settings › General.
enum CrashReports {
    static let enabledKey = "sendCrashReports"
    static let noticeSeenKey = "crashReportsNoticeSeen"
    private static let dsn = "https://8c2f6af8d413e5f1c589331c0fbc394e@o4512618525884416.ingest.de.sentry.io/4512618539253840"

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            newValue ? start() : SentrySDK.close()
        }
    }

    static func start() {
        guard isEnabled, !SentrySDK.isEnabled else { return }
        let isAutoClean = CommandLine.arguments.contains("--auto")
        SentrySDK.start { options in
            options.dsn = dsn
            options.releaseName = "sweep@" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
            options.sendDefaultPii = false
            options.tracesSampleRate = 0
            options.enableAutoSessionTracking = false
            options.enableAutoBreadcrumbTracking = false
            options.enableNetworkBreadcrumbs = false
            options.enableNetworkTracking = false
            options.enableCaptureFailedRequests = false
            options.maxBreadcrumbs = 0
            // The automatic clean has no window and its main thread waits for the clean to end: that is not a freeze.
            options.enableAppHangTracking = !isAutoClean
            options.beforeSend = { event in
                // The Mac's name and the user's home folder must never leave the Mac.
                event.serverName = nil
                event.user = nil
                event.breadcrumbs = nil
                if let message = event.message?.formatted { event.message = SentryMessage(formatted: scrub(message)) }
                event.exceptions?.forEach { $0.value = $0.value.map(scrub) }
                // Paths of the app and its libraries, and of each stack frame.
                event.debugMeta?.forEach { $0.codeFile = $0.codeFile.map(scrub) }
                let frames = (event.threads ?? []).flatMap { $0.stacktrace?.frames ?? [] }
                    + (event.exceptions ?? []).flatMap { $0.stacktrace?.frames ?? [] }
                frames.forEach { frame in
                    frame.package = frame.package.map(scrub)
                    frame.fileName = frame.fileName.map(scrub)
                }
                CrashSummary.label(event)
                return event
            }
        }
        CrashContext.mode(isAutoClean ? "Automatic clean (no window)" : "App")
        CrashContext.screen("Launch")
        CrashContext.doing("Launch", "starting Sweep")
    }

    private static func scrub(_ text: String) -> String {
        text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            .replacingOccurrences(of: NSUserName(), with: "user")
    }
}

/// Plain-words labels on every report, so anyone can tell what broke, where, and what the user saw.
/// While Sweep runs it keeps four tags current: `area`, `screen`, `action` and `app_mode`.
/// When a report is sent, `CrashSummary` turns them into a "What happened" section.
enum CrashContext {
    /// The screen in front of the user, e.g. "Developer Junk" or "Menu bar panel".
    static func screen(_ name: String) {
        SentrySDK.configureScope { $0.setTag(value: name, key: "screen") }
    }

    /// A longer job has started, e.g. area "Developer Junk", action "scanning developer junk".
    static func doing(_ area: String, _ action: String) {
        SentrySDK.configureScope { scope in
            scope.setTag(value: area, key: "area")
            scope.setTag(value: action, key: "action")
        }
    }

    /// The job is over: the user is just looking around.
    static func done() {
        SentrySDK.configureScope { $0.setTag(value: CrashSummary.idle, key: "action") }
    }

    /// The main app, or the automatic clean that runs in the background with no window.
    static func mode(_ name: String) {
        SentrySDK.configureScope { $0.setTag(value: name, key: "app_mode") }
    }
}

/// Builds the plain-words part of a report from its tags and the kind of failure.
enum CrashSummary {
    static let idle = "looking around (no task running)"

    enum Kind: String {
        case crash = "Crash", freeze = "Freeze", error = "Error"
    }

    static func kind(of event: Event) -> Kind {
        let mechanism = event.exceptions?.first?.mechanism?.type.lowercased() ?? ""
        if mechanism.contains("hang") { return .freeze }
        if event.level == .fatal || ["mach", "signal", "nsexception", "cpp_exception"].contains(mechanism) { return .crash }
        return .error
    }

    /// What the user lost, by area and by what was going on.
    static func impact(area: String, action: String, kind: Kind) -> String {
        let closed = kind == .crash ? "Sweep closed and had to be reopened. " : kind == .freeze ? "Sweep froze for a few seconds. " : ""
        let rest: String
        switch area {
        case "Automation":
            rest = "The automatic clean did not finish; it runs again next time."
        case "Menu bar panel":
            rest = "The menu bar panel closed or showed out-of-date values."
        case "Timer":
            rest = "The timer may have stopped or not rung."
        case "Updates":
            rest = "The new-version notice may not show."
        case "Settings":
            rest = "A setting may not have been saved."
        default:
            if action.hasPrefix("cleaning") {
                rest = "Some selected files may not have been removed. Nothing outside the selection was touched."
            } else if action.hasPrefix("scanning") {
                rest = "The scan stopped before the end. Nothing was deleted."
            } else {
                rest = kind == .error ? "The app kept running; something on this screen may not work." : ""
            }
        }
        return (closed + rest).trimmingCharacters(in: .whitespaces)
    }

    /// Adds the readable fields to the event: tags `kind` and `issue`, and a "What happened" section.
    static func label(_ event: Event) {
        let tags = event.tags ?? [:]
        let kind = kind(of: event)
        let area = tags["area"] ?? tags["screen"] ?? "Unknown"
        let screen = tags["screen"] ?? "Unknown screen"
        let action = tags["action"] ?? idle
        let issue = action == idle ? "\(kind.rawValue) on \(screen)" : "\(kind.rawValue) while \(action)"
        let description: String
        switch kind {
        case .crash: description = "Sweep closed suddenly while \(action), on the \(screen) screen."
        case .freeze: description = "Sweep stopped responding for a few seconds while \(action), on the \(screen) screen."
        case .error: description = "Something failed while \(action), on the \(screen) screen."
        }
        var newTags = tags
        newTags["kind"] = kind.rawValue
        newTags["issue"] = String(issue.prefix(200))
        event.tags = newTags
        var context = event.context ?? [:]
        context["What happened"] = [
            "Issue": issue,
            "Description": description,
            "Impact for the user": impact(area: area, action: action, kind: kind),
            "Area": area,
            "Screen": screen,
        ]
        event.context = context
    }
}
