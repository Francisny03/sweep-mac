import SwiftUI

/// The big round action button at the bottom of each module.
struct BigRoundButton: View {
    let title: String
    var caption: String? = nil
    /// Optional icon above the title, so Clean never looks like Scan.
    var symbol: String? = nil
    let palette: Palette
    var enabled = true
    /// Coral rings that pulse around the button when the disk is nearly full.
    var alert = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 10) {
            Button(action: action) {
                ZStack {
                    if alert { PulseRings().frame(width: 118, height: 118) }
                    Circle().strokeBorder(alert ? Color.coral.opacity(0.5) : .white.opacity(0.22), lineWidth: 1)
                        .frame(width: 118, height: 118)
                    Circle()
                        .fill(.white)
                        .frame(width: 96, height: 96)
                        .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                    VStack(spacing: 3) {
                        if let symbol {
                            Image(systemName: symbol).font(.system(size: 19, weight: .semibold))
                        }
                        Text(title).font(.rounded(17, .semibold))
                    }
                    .foregroundStyle(palette.deep)
                }
                .scaleEffect(hovering && enabled ? 1.04 : 1)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .disabled(!enabled)
            .onHover { hovering = $0 }
            .animation(.spring(duration: 0.25), value: hovering)
            .keyboardShortcut(.defaultAction)

            if let caption {
                Text(caption).font(.callout).foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

/// Round checkbox: filled accent when on, dash when partly on.
struct CheckCircle: View {
    let state: Bool?
    let palette: Palette

    var body: some View {
        ZStack {
            if state == false {
                Circle().strokeBorder(.white.opacity(0.45), lineWidth: 1.5)
            } else {
                Circle().fill(palette.accent)
                Image(systemName: state == true ? "checkmark" : "minus")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(palette.onAccent)
            }
        }
        .frame(width: 18, height: 18)
        .contentShape(Circle())
    }
}

/// Solid neutral capsule with light text, used for small counts.
struct CountTag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption.weight(.medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.3), in: Capsule())
    }
}

struct SecondaryButton: View {
    let title: String
    var symbol: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title).lineLimit(1)
            }
            .fixedSize()
            .font(.callout.weight(.medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(.white.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
}

/// Large circular emblem used on idle screens.
struct Emblem: View {
    let symbol: String
    let palette: Palette
    var size: CGFloat = 170

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [palette.accent, palette.accent.mix(with: palette.bright, by: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center))
                .padding(4)
            Image(systemName: symbol)
                .font(.system(size: size * 0.36, weight: .medium))
                .foregroundStyle(palette.deep.opacity(0.85))
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.35), radius: 24, y: 14)
    }
}

/// Ring showing disk usage, with free space in the middle.
struct DiskRing: View {
    let usage: Disk.Usage
    let palette: Palette
    var size: CGFloat = 200
    /// 0 to 1: how far the ring has turned from gold to coral.
    var warmth: Double = 0

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 14)
            Circle()
                .trim(from: 0, to: usage.usedFraction)
                .stroke(AngularGradient(colors: [palette.accent, .white, palette.accent], center: .center),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: 0, to: usage.usedFraction)
                .stroke(AngularGradient(colors: [.coral, Color(hex: 0xF6D3C4), .coral], center: .center),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(warmth)
            VStack(spacing: 2) {
                Text(usage.free.formattedBytes)
                    .font(.rounded(30, .semibold)).monospacedDigit()
                    .foregroundStyle(warmth >= 0.5 ? Color(hex: 0xF2A487) : .white)
                Text("available").font(.callout).foregroundStyle(.white.opacity(0.65))
            }
        }
        .frame(width: size, height: size)
        .foregroundStyle(.white)
    }
}

/// Live view of a running scan.
struct ScanningView: View {
    let progress: ScanProgress
    let palette: Palette
    var title = L("Scanning")
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            ZStack {
                Circle().stroke(.white.opacity(0.1), lineWidth: 10)
                Spinner(color: palette.accent, period: 1.1)
                TimelineView(.periodic(from: .now, by: 0.15)) { _ in
                    VStack(spacing: 4) {
                        Text(progress.bytes.formattedBytes)
                            .font(.rounded(34, .semibold)).monospacedDigit()
                            .contentTransition(.numericText())
                        Text("found so far").font(.callout).foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .frame(width: 220, height: 220)

            VStack(spacing: 6) {
                Text(title).font(.title3.weight(.semibold))
                TimelineView(.periodic(from: .now, by: 0.15)) { _ in
                    Text(progress.current.isEmpty ? L("Looking around…") : progress.current)
                        .font(.callout.monospaced())
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 460)
                }
            }
            Spacer()
            SecondaryButton(title: L("Stop"), symbol: "stop.fill", action: onStop)
                .padding(.bottom, 36)
        }
        .foregroundStyle(.white)
    }
}

struct WorkingView: View {
    let title: String
    let palette: Palette

    var body: some View {
        VStack(spacing: 24) {
            ZStack {
                Circle().stroke(.white.opacity(0.1), lineWidth: 10)
                Spinner(color: palette.accent, period: 0.9)
                Image(systemName: "sparkles").font(.system(size: 44, weight: .medium))
            }
            .frame(width: 180, height: 180)
            Text(title).font(.title3.weight(.semibold))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DoneView: View {
    let freed: Int64
    /// The part of `freed` that is waiting in the Trash.
    var trashed: Int64 = 0
    let failures: Int
    let available: Int64
    let palette: Palette
    var onEmptied: () -> Void = {}
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                Circle().fill(palette.accent).frame(width: 150, height: 150)
                Image(systemName: "checkmark").font(.system(size: 58, weight: .semibold)).foregroundStyle(palette.deep)
            }
            .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
            VStack(spacing: 8) {
                Text(freed > 0 ? L("\(freed.formattedBytes) cleaned") : failures > 0 ? L("Nothing was removed") : L("Nothing to clean"))
                    .font(.rounded(36, .semibold))
                Text(trashed > 0 ? L("\(trashed.formattedBytes) went to the Trash. Empty it to get the space back.")
                     : L("You now have \(available.formattedBytes) available."))
                    .font(.title3).foregroundStyle(.white.opacity(0.75))
                if failures > 0 {
                    Text(failures == 1 ? L("1 item was in use or protected and skipped.") : L("\(failures) items were in use or protected and skipped."))
                        .font(.callout).foregroundStyle(.white.opacity(0.6))
                }
            }
            Spacer()
            VStack(spacing: 14) {
                if trashed > 0 { TrashButtons(onEmptied: onEmptied) }
                SecondaryButton(title: L("Done"), action: onDone)
            }
            .padding(.bottom, 36)
        }
        .foregroundStyle(.white)
    }
}

/// Arc that rotates continuously, driven by the clock rather than an implicit animation.
struct Spinner: View {
    let color: Color
    let period: Double

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Circle().trim(from: 0, to: 0.28)
                .stroke(color, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees((t / period).truncatingRemainder(dividingBy: 1) * 360))
        }
    }
}

extension Color {
    /// Sweep's warning colour, used when the disk is nearly full.
    static let coral = Color(hex: 0xE88A6A)
}

/// Bordeaux glow that grows with disk warmth, from nothing to almost the whole view.
struct WarmGlow: View {
    let warmth: Double
    var center = UnitPoint(x: 0.62, y: 0.24)
    var reach: CGFloat = 480

    var body: some View {
        RadialGradient(
            colors: [Color(hex: 0x7A3A30).opacity(0.95 * warmth), Color(hex: 0x6A3A34).opacity(0.6 * warmth), .clear],
            center: center, startRadius: 0, endRadius: max(1, reach * (0.15 + 0.85 * warmth))
        )
        .allowsHitTesting(false)
    }
}

/// Two coral rings that expand and fade, one after the other. Still when Reduce Motion is on.
struct PulseRings: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    var body: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { i in
                Circle()
                    .stroke(Color.coral, lineWidth: 2)
                    .scaleEffect(reduceMotion ? 1 : (on ? 1.35 : 1))
                    .opacity(reduceMotion ? 0.35 : (on ? 0 : 0.55))
                    .animation(reduceMotion ? nil : .easeOut(duration: 2.2).repeatForever(autoreverses: false).delay(Double(i) * 1.1), value: on)
            }
        }
        .allowsHitTesting(false)
        .onAppear { on = true }
    }
}

/// "Open Trash" and "Empty Trash", shown once something went to the Trash. Emptying asks first.
struct TrashButtons: View {
    /// True when the Trash is known to be empty: nothing to empty. Unknown (no Full Disk Access) keeps the button on.
    var isEmpty = false
    var onEmptied: () -> Void = {}
    @State private var confirming = false
    @State private var size: Int64?
    @State private var working = false
    @State private var message: String?
    /// Set once this button emptied the Trash, for screens that don't watch the Trash themselves.
    @State private var emptied = false
    private var nothingToEmpty: Bool { isEmpty || emptied }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                SecondaryButton(title: L("Open Trash"), symbol: "trash", action: TrashBin.open)
                SecondaryButton(title: working ? L("Emptying…") : L("Empty Trash"), symbol: "trash.slash") {
                    guard !working else { return }
                    message = nil
                    Task {
                        size = await Task.detached { TrashBin.size() }.value
                        confirming = true
                    }
                }
                .disabled(nothingToEmpty || working)
                .opacity(nothingToEmpty ? 0.4 : working ? 0.6 : 1)
                .help(nothingToEmpty ? L("The Trash is empty.") : "")
            }
            if let message {
                Text(message).font(.callout).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
            }
        }
        // Something new in the Trash (thrown away in Finder, say): it can be emptied again.
        .onChange(of: isEmpty) { _, empty in
            if !empty { emptied = false; message = nil }
        }
        .alert(L("Empty the Trash?"), isPresented: $confirming) {
            Button(L("Empty Trash")) { Task { await empty() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(size.map { L("Everything in the Trash, \($0.formattedBytes), is deleted for good. You can't undo this.") }
                 ?? L("Everything in the Trash is deleted for good. You can't undo this."))
        }
    }

    private func empty() async {
        working = true
        CrashContext.doing("Trash", "emptying the Trash")
        defer { working = false; CrashContext.done() }
        let before = size
        if await TrashBin.empty() {
            message = before.map { L("Trash emptied. \($0.formattedBytes) freed.") } ?? L("Trash emptied.")
            emptied = true
            onEmptied()
        } else {
            message = L("Couldn't empty the Trash. Empty it from the Trash icon in the Dock.")
        }
    }
}
