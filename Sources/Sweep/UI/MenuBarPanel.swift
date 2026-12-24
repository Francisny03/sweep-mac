import SwiftUI
import AppKit

/// The panel that opens from the ✨ icon in the menu bar: live Mac health plus a suggestion.
struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(FocusTimer.self) private var timer
    @State private var stats = SystemStats()
    @State private var pickingCustom = false
    @State private var customText = ""
    @FocusState private var customFocused: Bool

    private let palette = Palette.of(.overview)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let release = Updates.shared.available { UpdateCard(release: release) }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                diskCard
                memoryCard
                if stats.battery != nil { batteryCard }
                cpuCard
            }
            networkRow
            if !stats.devices.isEmpty { devicesCard }
            automationLine
            suggestion
            footer
        }
        .padding(16)
        .frame(width: 360)
        .background(PanelBackground(palette: palette, warmth: warmth))
        .animation(.easeInOut(duration: 0.8), value: warmth)
        .environment(\.colorScheme, .dark)
        .onAppear {
            CrashContext.screen("Menu bar panel")
            CrashContext.doing("Menu bar panel", "showing the menu bar panel")
            stats.start()
            model.refreshDisk()
        }
        .onDisappear {
            stats.stop()
            CrashContext.screen(model.module.englishTitle)
            CrashContext.done()
        }
    }

    // MARK: Header

    /// Same rule as Smart Care: red starts at 10% free (20 to 80 GB) and fills by 3 GB.
    private var warmth: Double { model.warmth(stats.disk) }

    private var health: (word: String, color: Color, line: String) {
        if warmth >= 0.5 {
            return (L("Low space"), .coral, L("Your disk is almost full"))
        }
        if warmth > 0 || stats.memoryPressure > 80 {
            return (L("Fair"), Color(hex: 0xE9C27A), L("A clean-up would help"))
        }
        return (L("Good"), Color(hex: 0x8FD6C4), L("Everything looks fine"))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                (Text("Mac health: ").foregroundStyle(.white) + Text(health.word).foregroundStyle(health.color))
                    .font(.rounded(21, .bold))
                Text(Host.current().localizedName ?? L("This Mac"))
                    .font(.rounded(12.5))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Tile(symbol: "laptopcomputer", color: palette.accent, size: 44)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }

    // MARK: Cards

    private var diskCard: some View {
        let free = stats.disk.free
        let low = warmth >= 0.5
        return StatCard(symbol: "internaldrive", color: palette.accent, title: "Macintosh HD") {
            Text("\(free.formattedBytes) free")
                .foregroundStyle(low ? Color.coral : .white.opacity(0.65))
        } action: {
            CardAction(title: L("Free Up"), primary: low) { freeUp() }
        }
    }

    private var memoryCard: some View {
        let accent = Palette.of(.developer).accent
        return StatCard(symbol: "memorychip", color: accent, title: L("Memory")) {
            Text("Pressure \(stats.memoryPressure)%").foregroundStyle(.white.opacity(0.65))
            Text("\(Self.memory(stats.memoryUsed)) of \(Self.memory(stats.memoryTotal))")
                .font(.rounded(11))
                .foregroundStyle(.white.opacity(0.45))
        } action: { EmptyView() }
    }

    private var batteryCard: some View {
        let accent = Palette.of(.automation).accent
        let b = stats.battery!
        let status: String = {
            if b.charged || (b.onPower && b.percent >= 100) { return L("Fully charged") }
            if b.charging { return L("Charging") }
            if b.onPower { return L("On power adapter") }
            if let m = b.minutesLeft { return L("\(m / 60) h \(m % 60) min left") }
            return L("On battery")
        }()
        let symbol = b.charging ? "battery.100percent.bolt"
            : b.percent > 75 ? "battery.100percent" : b.percent > 40 ? "battery.75percent"
            : b.percent > 15 ? "battery.25percent" : "battery.0percent"
        return StatCard(symbol: symbol, color: accent, title: L("Battery"), trailing: "\(b.percent)%",
                        trailingColor: b.percent <= 15 ? Color(hex: 0xE88A6A) : nil) {
            Text(status).foregroundStyle(.white.opacity(0.65))
        } action: { EmptyView() }
    }

    private var cpuCard: some View {
        let accent = Palette.of(.system).accent
        let load = Int((stats.cpuLoad * 100).rounded())
        let temp = stats.cpuTemperature.map { "\(Int($0.rounded()))°C" }
        return StatCard(symbol: "cpu", color: accent, title: "CPU", trailing: temp, trailingColor: (stats.cpuTemperature ?? 0) > 85 ? Color(hex: 0xE88A6A) : nil) {
            Text("Load \(load)%").foregroundStyle(.white.opacity(0.65))
        } action: { EmptyView() }
    }

    private var networkRow: some View {
        HStack(alignment: .top, spacing: 10) {
            wifiCard
            timerCard
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var wifiCard: some View {
        let accent = Palette.of(.projects).accent
        return StatCard(symbol: "wifi", color: accent, title: stats.networkName) {
            Label(stats.upBytesPerSec.rateText, systemImage: "arrow.up")
                .labelStyle(TightLabel())
                .foregroundStyle(.white.opacity(0.65))
            Label(stats.downBytesPerSec.rateText, systemImage: "arrow.down")
                .labelStyle(TightLabel())
                .foregroundStyle(.white.opacity(0.65))
        } action: {
            switch stats.speedTest {
            case .idle, .failed:
                VStack(alignment: .trailing, spacing: 2) {
                    if stats.speedTest == .failed {
                        Text("Couldn't test").font(.rounded(10.5)).foregroundStyle(.white.opacity(0.45))
                    }
                    CardAction(title: L("Test Speed")) { stats.runSpeedTest() }
                }
            case .running:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Testing…").font(.rounded(12)).foregroundStyle(.white.opacity(0.65))
                }
                .frame(height: 24)
            case let .done(down, up):
                Button { stats.runSpeedTest() } label: {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("↓ \(down.mbpsText)").font(.rounded(13, .semibold))
                        Text("↑ \(up.mbpsText)").font(.rounded(11)).foregroundStyle(.white.opacity(0.6))
                    }
                    .monospacedDigit()
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help("Test again")
            }
        }
    }

    private var timerCard: some View {
        let accent = Palette.of(.largeFiles).accent
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Tile(symbol: "timer", color: accent, size: 30)
                Text("Timer").font(.rounded(13.5, .semibold)).fixedSize()
                Spacer(minLength: 0)
                if timer.isActive || pickingCustom {
                    Button {
                        if pickingCustom && !timer.isActive { pickingCustom = false } else { timer.stop() }
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help(timer.isActive ? L("Stop timer") : L("Back"))
                }
            }
            if timer.isActive {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(timer.remaining(at: context.date).clockText)
                            .font(.rounded(20, .bold).monospacedDigit())
                            .foregroundStyle(timer.isPaused ? .white.opacity(0.55) : .white)
                            .contentTransition(.numericText(countsDown: true))
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    CardAction(title: "+5") { timer.addFiveMinutes() }
                    CardAction(title: timer.isPaused ? L("Resume") : L("Pause")) {
                        timer.isPaused ? timer.resume() : timer.pause()
                    }
                }
            } else if pickingCustom {
                let minutes = FocusTimer.parseMinutes(customText)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    TextField("25", text: $customText)
                        .textFieldStyle(.plain)
                        .font(.rounded(20, .bold).monospacedDigit())
                        .focused($customFocused)
                        .onSubmit { startCustom(minutes) }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .frame(width: 78)
                        .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(customFocused ? accent.opacity(0.8) : .white.opacity(0.12)))
                    Text(customText.contains(where: { "h:".contains($0) }) ? "" : "min")
                        .font(.rounded(12.5))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Text(minutes.map { "= \(Self.durationText($0))" } ?? L("e.g. 90, 1h30, 1:30"))
                    .font(.rounded(11))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    CardAction(title: L("Start")) { startCustom(minutes) }
                        .disabled(minutes == nil)
                        .opacity(minutes == nil ? 0.5 : 1)
                }
            } else if timer.isRinging && timer.keepRinging {
                Text("Time's up")
                    .font(.rounded(20, .bold))
                    .foregroundStyle(accent)
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    CardAction(title: L("Stop")) { timer.silence() }
                }
            } else {
                Text(timer.justFinished ? L("Time's up") : L("Minutes"))
                    .font(.rounded(12.5, timer.justFinished ? .semibold : .regular))
                    .foregroundStyle(timer.justFinished ? accent : .white.opacity(0.65))
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    ForEach(FocusTimer.presets, id: \.self) { minutes in
                        PresetButton(title: "\(minutes)") { timer.start(minutes: minutes) }
                            .help("Start a \(minutes)-minute timer")
                    }
                    PresetButton(title: "+", symbol: "plus") {
                        customText = "\(timer.customMinutes)"
                        pickingCustom = true
                        customFocused = true
                    }
                    .help("Type another length")
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glass(radius: 14)
    }

    private var devicesCard: some View {
        let accent = Palette.of(.developer).accent
        return VStack(alignment: .leading, spacing: 9) {
            Text("Connected devices").font(.rounded(14, .semibold))
            ForEach(stats.devices) { device in
                HStack(spacing: 10) {
                    Image(systemName: Self.symbol(for: device.kind))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(accent)
                        .frame(width: 20)
                    Text(device.name).font(.rounded(13)).lineLimit(1)
                    Spacer(minLength: 6)
                    if let level = device.battery {
                        Text("\(level)%")
                            .font(.rounded(13, .semibold).monospacedDigit())
                            .foregroundStyle(level <= 20 ? Color(hex: 0xE88A6A) : .white.opacity(0.85))
                    } else {
                        Text("Connected").font(.rounded(12)).foregroundStyle(.white.opacity(0.45))
                            .help("This device doesn't report its battery to macOS")
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 14)
    }

    private func startCustom(_ minutes: Int?) {
        guard let minutes else { return }
        timer.customMinutes = minutes
        timer.start(minutes: minutes)
        pickingCustom = false
        customFocused = false
    }

    private static func durationText(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60)"
    }

    private static func memory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    private static func symbol(for kind: String) -> String {
        switch kind.lowercased() {
        case let k where k.contains("headset") || k.contains("headphone"): "headphones"
        case let k where k.contains("keyboard"): "keyboard"
        case let k where k.contains("mouse"): "computermouse"
        case let k where k.contains("trackpad"): "rectangle.and.hand.point.up.left"
        case let k where k.contains("speaker"): "hifispeaker"
        case let k where k.contains("phone"): "iphone"
        case let k where k.contains("tablet"): "ipad"
        case let k where k.contains("watch"): "applewatch"
        case let k where k.contains("gamepad") || k.contains("controller"): "gamecontroller"
        default: "dot.radiowaves.left.and.right"
        }
    }

    // MARK: Automation

    private var automationLine: some View {
        let c = model.config
        let on = c.automationEnabled
        let text: String = {
            if c.lowSpaceEnabled && c.scheduleEnabled { return L("Auto-clean: scheduled, below \(c.lowSpaceThresholdGB) GB") }
            if c.lowSpaceEnabled { return L("Auto-clean below \(c.lowSpaceThresholdGB) GB free") }
            if c.scheduleEnabled, let next = c.nextRun(after: .now) {
                return L("Next clean \(next.formatted(.relative(presentation: .named)))")
            }
            return L("Automatic cleaning is off")
        }()
        return Button { show(.automation) } label: {
            HStack(spacing: 8) {
                Circle().fill(on ? Palette.of(.automation).accent : .white.opacity(0.3)).frame(width: 7, height: 7)
                Text(text).font(.rounded(12.5)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                Spacer(minLength: 4)
                if let last = model.history.first {
                    Text("Last: \(last.freed.formattedBytes)")
                        .font(.rounded(11.5))
                        .foregroundStyle(.white.opacity(0.45))
                }
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }

    // MARK: Suggestion

    private struct Tip {
        let symbol: String
        let title: String
        let body: String
        let button: String
        let run: () -> Void
    }

    private var tip: Tip {
        let c = model.config
        let lastClean = model.history.first?.date
        if warmth > 0 {
            return Tip(symbol: "sparkles", title: L("Make some room"),
                       body: L("Only \(stats.disk.free.formattedBytes) left. Smart Care finds caches, build folders and old dependencies you can remove."),
                       button: L("Scan now"), run: freeUp)
        }
        if !c.automationEnabled {
            return Tip(symbol: "clock.arrow.circlepath", title: L("Let Sweep clean for you"),
                       body: L("Turn on a weekly clean, or clean automatically when free space runs low."),
                       button: L("Set up"), run: { show(.automation) })
        }
        if lastClean == nil || lastClean! < Date.now.addingTimeInterval(-14 * 86_400) {
            return Tip(symbol: "sparkles", title: L("Time for a tidy-up"),
                       body: L("Build folders and caches pile up fast. A quick scan shows what can go."),
                       button: L("Scan now"), run: freeUp)
        }
        let last = model.history.first!
        return Tip(symbol: "checkmark.seal", title: L("All tidy"),
                   body: L("Last clean: \(last.freed.formattedBytes), \(last.date.formatted(.relative(presentation: .named)))."),
                   button: L("Scan anyway"), run: freeUp)
    }

    private var suggestion: some View {
        let t = tip
        return VStack(alignment: .leading, spacing: 8) {
            Text("Suggestion")
                .font(.rounded(13, .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.horizontal, 4)
            HStack(alignment: .top, spacing: 12) {
                Tile(symbol: t.symbol, color: palette.accent, size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title).font(.rounded(14.5, .semibold))
                    Text(t.body)
                        .font(.rounded(12.5))
                        .foregroundStyle(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button(action: t.run) {
                            Text(t.button)
                                .font(.rounded(13, .semibold))
                                .foregroundStyle(palette.deep)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(12)
            .glass(radius: 14)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            FooterIcon(symbol: "power", help: L("Quit Sweep")) { NSApp.quitClosingSheets() }
            Spacer()
            Button { show(.overview) } label: {
                Text("Open Sweep").font(.rounded(14, .semibold)).foregroundStyle(.white.opacity(0.9))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            Spacer()
            FooterIcon(symbol: "gearshape", help: L("Settings")) { AppWindows.openSettings() }
        }
        .padding(.top, 2)
    }

    // MARK: Actions

    private func show(_ module: Module) {
        model.refreshDisk()
        model.module = module
        AppWindows.openMain()
    }

    private func freeUp() {
        show(.overview)
        if model.smartPhase == .idle { Task { await model.smartScan() } }
    }
}

// MARK: - Pieces

/// Small square with the module's accent gradient and a dark symbol, like the sidebar icons.
private struct Tile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [color, color.mix(with: .black, by: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.25), .clear], startPoint: .top, endPoint: .center))
            )
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.7))
            )
            .frame(width: size, height: size)
    }
}

private struct StatCard<Content: View, Action: View>: View {
    let symbol: String
    let color: Color
    let title: String
    var trailing: String? = nil
    var trailingColor: Color? = nil
    @ViewBuilder let content: Content
    @ViewBuilder let action: Action

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Tile(symbol: symbol, color: color, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(title).font(.rounded(13.5, .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let trailing {
                        Text(trailing).font(.rounded(13, .semibold).monospacedDigit())
                            .foregroundStyle(trailingColor ?? .white.opacity(0.85))
                            .fixedSize()
                    }
                }
                VStack(alignment: .leading, spacing: 2) { content }
                    .font(.rounded(12.5).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    action
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glass(radius: 14)
    }
}

private struct Meter: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule().fill(color).frame(width: max(4, geo.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 5)
        .animation(.easeOut(duration: 0.4), value: value)
    }
}

private struct CardAction: View {
    let title: String
    /// Solid white when it is the thing to do now.
    var primary = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.rounded(12.5, .semibold))
                .foregroundStyle(primary ? Color(hex: 0x0A1C1F) : .white.opacity(0.92))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(primary ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.14)), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(primary ? 0 : 0.12)))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
}

private struct PresetButton: View {
    let title: String
    var symbol: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(height: 15)
                } else {
                    Text(title).font(.rounded(12.5, .semibold).monospacedDigit())
                }
            }
                .foregroundStyle(.white.opacity(0.92))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
}

private struct FooterIcon: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 32, height: 32)
                .glass(radius: 9)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(help)
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.font(.system(size: 10, weight: .bold))
            configuration.title
        }
    }
}

/// The app's Smart Care gradient and grain, sized for the panel.
private struct PanelBackground: View {
    let palette: Palette
    var warmth: Double = 0

    var body: some View {
        ZStack {
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.55, 0.42], [1, 0.55],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    palette.mid, palette.deep, palette.deep,
                    palette.mid, palette.bright, palette.mid,
                    palette.mid.mix(with: palette.accent, by: 0.3), palette.mid, palette.deep,
                ]
            )
            WarmGlow(warmth: warmth, center: UnitPoint(x: 0.62, y: 0.24), reach: 520)
            LinearGradient(colors: [.black.opacity(0.15), .clear, .black.opacity(0.3)], startPoint: .top, endPoint: .bottom)
            Rectangle()
                .fill(ImagePaint(image: Image(nsImage: Grain.image), scale: 0.5))
                .blendMode(.overlay)
                .opacity(0.3)
        }
    }
}
