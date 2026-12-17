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
                return event
            }
        }
    }

    private static func scrub(_ text: String) -> String {
        text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            .replacingOccurrences(of: NSUserName(), with: "user")
    }
}
