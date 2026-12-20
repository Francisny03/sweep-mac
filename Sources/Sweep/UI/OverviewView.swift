import SwiftUI

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    private let palette = Palette.of(.overview)
    @State private var warnUsed = false
    @AppStorage(CrashReports.noticeSeenKey) private var crashNoticeSeen = false

    var body: some View {
        Group {
            switch model.smartPhase {
            case .idle: idle
            case .scanning:
                if let step = model.smartScanStep {
                    ScanningView(progress: model.state(step).progress, palette: palette,
                                 title: L("Scanning: \(step.title)")) { model.cancelSmartScan() }
                }
            case .results: results
            case .cleaning: WorkingView(title: L("Cleaning: \(model.smartScanStep?.title ?? "")"), palette: palette)
            case .done:
                DoneView(freed: model.smartFreed, trashed: model.smartTrashed, failures: model.smartFailures, available: model.disk.free, palette: palette, onEmptied: model.refreshDisk) {
                    model.smartPhase = .idle
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.smartPhase)
        .usedItemsWarning(items: model.smartUsedSelected, isPresented: $warnUsed) {
            model.deselectUsed(in: AppModel.smartModules)
            Task { await model.smartClean() }
        } deleteAnyway: {
            Task { await model.smartClean() }
        }
    }

    private var idle: some View {
        VStack(spacing: 0) {
            if let release = Updates.shared.available {
                UpdateBar(release: release)
                    .padding(.horizontal, 24)
                    .padding(.top, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
            if !crashNoticeSeen {
                crashNotice.padding(.horizontal, 40).padding(.bottom, 20)
            }
            HStack(spacing: 56) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(greeting).font(.rounded(40, .bold))
                    Text(diskMessage)
                        .font(.title3).foregroundStyle(.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)
                    if warmth >= 0.5 { lowSpaceAlert }
                    HStack(spacing: 24) {
                        stat(L("Used"), model.disk.used.formattedBytes)
                        stat(L("Total"), model.disk.total.formattedBytes)
                        if let last = model.history.first {
                            stat(L("Last clean"), last.freed.formattedBytes, last.date.formatted(.relative(presentation: .named)))
                        }
                    }
                    .padding(.top, 8)
                    automationLine.padding(.top, 6)
                }
                .frame(maxWidth: 420, alignment: .leading)
                DiskRing(usage: model.disk, palette: palette, size: 210, warmth: warmth)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 40)
            Spacer()
            BigRoundButton(title: L("Scan"), caption: L("System, developer and project junk"), palette: palette,
                           alert: warmth >= 0.5) {
                Task { await model.smartScan() }
            }
            .padding(.bottom, 32)
        }
        .background { WarmGlow(warmth: warmth, center: UnitPoint(x: 0.7, y: 0.44), reach: 760) }
        .animation(.easeInOut(duration: 0.8), value: warmth)
        .animation(.easeInOut(duration: 0.3), value: Updates.shared.available)
    }

    private var warmth: Double { model.warmth() }

    /// Shown once: says that crash reports are on, and where to turn them off.
    private var crashNotice: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield").font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
            Text("If Sweep crashes, it sends an anonymous report so it can be fixed. Never your files or anything about you.")
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Settings") { AppWindows.openSettings(); crashNoticeSeen = true }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .foregroundStyle(.white.opacity(0.75))
            Button { crashNoticeSeen = true } label: {
                Text("OK").fontWeight(.semibold).foregroundStyle(palette.deep)
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: 760)
        .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1)))
    }

    private var lowSpaceAlert: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.coral)
            Text("Only \(model.disk.free.formattedBytes) left. macOS can slow down and updates may fail.")
                .foregroundStyle(.white.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.1)))
    }

    private var greeting: String {
        if warmth >= 0.5 { return L("Running out of room") }
        if warmth > 0 { return L("Time for a tidy-up") }
        return L("Looking good")
    }

    private var diskMessage: String {
        let pct = Int((model.disk.usedFraction * 100).rounded())
        return L("Your disk is \(pct)% full. A scan checks caches, build folders and old dependencies that are safe to remove.")
    }

    private func stat(_ label: String, _ value: String, _ note: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).kerning(0.6).foregroundStyle(.white.opacity(0.5))
            Text(value).font(.rounded(18, .semibold)).monospacedDigit()
            if let note { Text(note).font(.caption).foregroundStyle(.white.opacity(0.5)) }
        }
    }

    private var automationLine: some View {
        let c = model.config
        let text: String
        if c.scheduleEnabled, let next = c.nextRun(after: c.lastScheduledRun ?? .now) {
            text = L("Next automatic clean \(next.formatted(.relative(presentation: .named)))")
        } else if c.lowSpaceEnabled {
            text = L("Cleans automatically below \(c.lowSpaceThresholdGB) GB free")
        } else {
            text = L("Automatic cleaning is off")
        }
        return Button { model.module = .automation } label: {
            HStack(spacing: 6) {
                Circle().fill(c.automationEnabled ? palette.accent : .white.opacity(0.35)).frame(width: 7, height: 7)
                Text(text).foregroundStyle(.white.opacity(0.8))
                Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.5))
            }
            .font(.callout)
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }

    private var results: some View {
        VStack(spacing: 26) {
            Spacer()
            VStack(spacing: 6) {
                Text(model.smartSelected.formattedBytes).font(.rounded(56, .bold)).monospacedDigit()
                Text("ready to clean").font(.title3).foregroundStyle(.white.opacity(0.75))
                if model.smartSelected < model.smartFound {
                    Text("+ \((model.smartFound - model.smartSelected).formattedBytes) more found. Sweep only ticks what is safe to remove; open a card to tick the rest.")
                        .font(.callout).foregroundStyle(.white.opacity(0.6))
                }
            }
            HStack(spacing: 14) {
                ForEach(AppModel.smartModules) { m in
                    card(m)
                }
            }
            .padding(.horizontal, 32)
            Spacer()
            HStack(spacing: 18) {
                Spacer()
                BigRoundButton(title: L("Clean"), caption: L("\(model.smartSelected.formattedBytes) selected"), symbol: "trash", palette: palette,
                               enabled: model.smartSelected > 0) {
                    if model.smartUsedSelected.isEmpty { Task { await model.smartClean() } } else { warnUsed = true }
                }
                Spacer()
            }
            .overlay(alignment: .bottomLeading) {
                SecondaryButton(title: L("Start over"), symbol: "arrow.uturn.left") { model.smartPhase = .idle }
                    .padding(.leading, 32).padding(.bottom, 32)
            }
            .padding(.bottom, 32)
        }
        .foregroundStyle(.white)
    }

    private func card(_ m: Module) -> some View {
        let state = model.state(m)
        let p = Palette.of(m)
        return Button { model.module = m } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    ZStack {
                        Circle().fill(LinearGradient(colors: [p.accent, p.bright], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Image(systemName: m.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(p.deep)
                    }
                    .frame(width: 40, height: 40)
                    Spacer()
                    Text("Review").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.5))
                }
                Text(m.title).font(.headline)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.selectedSize.formattedBytes).font(.rounded(26, .semibold)).monospacedDigit()
                    Text(state.foundSize > state.selectedSize ? L("+ \((state.foundSize - state.selectedSize).formattedBytes) to review") : L("all of it ready")).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [p.mid.opacity(0.85), p.deep.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
}
