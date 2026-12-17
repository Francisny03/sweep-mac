import SwiftUI
import AppKit

/// Lets views outside a SwiftUI scene (the menu bar popover) open the app's windows.
/// The actions are captured from the main window when it first appears; they stay valid after it closes.
@MainActor
enum AppWindows {
    static var openWindow: OpenWindowAction?
    static var openSettingsAction: OpenSettingsAction?
    static var closePanel: () -> Void = {}

    static func openMain() {
        closePanel()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow?(id: "main")
        }
        NSApp.activate()
    }

    static func openSettings() {
        closePanel()
        openSettingsAction?()
        NSApp.activate()
    }
}

/// Captures the window actions above. Attached to the main window's root view.
struct CaptureWindowActions: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.onAppear {
            AppWindows.openWindow = openWindow
            AppWindows.openSettingsAction = openSettings
        }
    }
}

/// The ✨ status item. Opens the panel centred under the icon with a small arrow pointing at it,
/// and shows the time left while a timer runs.
@MainActor
final class StatusBarController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let timer: FocusTimer
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: PanelWindow?
    private var ticker: Timer?
    private var closedAt = Date.distantPast
    private var monitors: [Any] = []
    private var arrow = ArrowPosition()

    init(model: AppModel, timer: FocusTimer) {
        self.model = model
        self.timer = timer
        super.init()
        if let button = item.button {
            button.target = self
            button.action = #selector(toggle)
            button.imagePosition = .imageLeading
        }
        AppWindows.closePanel = { [weak self] in self?.close() }
        updateLabel()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateLabel() }
        }
    }

    @objc private func toggle() {
        if panel != nil {
            close()
            return
        }
        open()
    }

    private func open() {
        guard let button = item.button, let buttonWindow = button.window else { return }
        let host = NSHostingController(rootView: PanelShell(arrow: arrow) {
            MenuBarPanel().environment(self.model).environment(self.timer)
        })
        host.sizingOptions = .preferredContentSize
        let window = PanelWindow(contentViewController: host)
        window.styleMask = [.borderless]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .popUpMenu
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.appearance = NSAppearance(named: .darkAqua)
        panel = window

        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        place(window, under: anchor)
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.place(window, under: anchor) }
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)

        // Close on any click outside the panel, in this app or another one.
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            Task { @MainActor in self?.close() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if let self, event.window !== self.panel, event.window !== self.item.button?.window {
                self.close()
            }
            return event
        }) { monitors.append(local) }
    }

    /// Top edge just under the menu bar, centred on the icon, kept on screen; the arrow follows the icon.
    private func place(_ window: NSWindow, under anchor: NSRect) {
        let size = window.frame.size
        let visible = (item.button?.window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var x = anchor.midX - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        let y = anchor.minY - 2 - size.height
        window.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        arrow.x = anchor.midX - x
    }

    private func close() {
        guard let window = panel else { return }
        panel = nil
        closedAt = .now
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: window)
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        window.orderOut(nil)
        window.contentViewController = nil
    }


    private func updateLabel() {
        guard let button = item.button else { return }
        let symbol: String
        var title = ""
        if timer.endDate != nil {
            symbol = "timer"
            title = timer.remaining().clockText
        } else if timer.isPaused {
            symbol = "pause.circle"
            title = timer.remaining().clockText
        } else {
            symbol = "sparkles"
        }
        if button.image?.name() != symbol {
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Sweep")
            image?.isTemplate = true
            image?.setName(symbol)
            button.image = image
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let text = title.isEmpty ? "" : " " + title
        if button.attributedTitle.string != text {
            button.attributedTitle = NSAttributedString(string: text, attributes: [.font: font])
        }
    }
}

/// A borderless window that can take keyboard focus (for the timer's text field).
final class PanelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor @Observable
final class ArrowPosition {
    /// Horizontal centre of the arrow, from the panel's left edge.
    var x: CGFloat = 180
}

/// The panel with a rounded body, a thin border and an arrow on top.
struct PanelShell<Content: View>: View {
    let arrow: ArrowPosition
    @ViewBuilder let content: Content

    private let arrowSize = CGSize(width: 22, height: 10)
    private let top = Color(hex: 0x10302E)

    var body: some View {
        VStack(spacing: 0) {
            Arrow()
                .fill(top)
                .overlay(Arrow(open: true).stroke(.white.opacity(0.14), lineWidth: 1))
                .frame(width: arrowSize.width, height: arrowSize.height)
                .frame(maxWidth: .infinity, alignment: .leading)
                .offset(x: arrow.x - arrowSize.width / 2)
                .zIndex(1)
                .offset(y: 1)
            content
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14)))
        }
        .padding(.horizontal, 1)
        .padding(.bottom, 1)
    }
}

/// A small rounded triangle pointing up. `open` leaves out the bottom edge, for the border.
struct Arrow: Shape {
    var open = false

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.midX - 3, y: r.minY + 1.5),
                   control1: CGPoint(x: r.minX + 5, y: r.maxY), control2: CGPoint(x: r.midX - 5, y: r.minY + 4))
        p.addQuadCurve(to: CGPoint(x: r.midX + 3, y: r.minY + 1.5), control: CGPoint(x: r.midX, y: r.minY - 1))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.maxY),
                   control1: CGPoint(x: r.midX + 5, y: r.minY + 4), control2: CGPoint(x: r.maxX - 5, y: r.maxY))
        if !open { p.closeSubpath() }
        return p
    }
}
