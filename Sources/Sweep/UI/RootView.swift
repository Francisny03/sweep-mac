import SwiftUI
import AppKit

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var updates = Updates.shared

    var body: some View {
        ZStack {
            ModuleBackground(module: model.module)
                .animation(.easeInOut(duration: 0.6), value: model.module)
            HStack(spacing: 0) {
                Sidebar()
                    .frame(width: 228)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(model.module)
            }
        }
        .preferredColorScheme(.dark)
        .frame(minWidth: 980, minHeight: 660)
        .onChange(of: model.module, initial: true) { _, module in
            CrashContext.screen(module.englishTitle)
            CrashContext.done()
        }
        .sheet(isPresented: $updates.showWhatsNew) {
            if let release = updates.available ?? updates.newer { WhatsNewSheet(release: release) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshDisk()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.module {
        case .overview: OverviewView()
        case .automation: AutomationView()
        case .apps: UninstallerView()
        case .trash: TrashView()
        default: ModuleView(module: model.module)
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear.frame(height: 40) // traffic lights

            row(.overview)
            section(L("Cleanup"))
            row(.system)
            row(.developer)
            row(.projects)
            row(.largeFiles)
            row(.trash)
            row(.apps)
            section(L("Automatic"))
            row(.automation)

            Spacer()
            diskFooter
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity)
        .background(.black.opacity(0.28))
        .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.06)).frame(width: 1) }
        .foregroundStyle(.white)
    }

    private func section(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold)).kerning(0.8)
            .foregroundStyle(.white.opacity(0.45))
            .padding(.horizontal, 10).padding(.top, 18).padding(.bottom, 6)
    }

    private func row(_ m: Module) -> some View {
        let selected = model.module == m
        let p = Palette.of(m)
        return Button { model.module = m } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(LinearGradient(colors: [p.accent, p.bright], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: m.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(p.deep)
                }
                .frame(width: 26, height: 26)
                // The size goes under the name, so neither is ever cut.
                VStack(alignment: .leading, spacing: 0) {
                    Text(m.title).font(.body.weight(selected ? .semibold : .regular)).lineLimit(1)
                    if Module.cleanable.contains(m), model.state(m).phase == .results, model.state(m).foundSize > 0 {
                        Text(model.state(m).foundSize.formattedBytes)
                            .font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    } else if m == .trash, let size = model.trashSize, size > 0 {
                        Text(size.formattedBytes)
                            .font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                badge(m)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(selected ? .white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }

    @ViewBuilder
    private func badge(_ m: Module) -> some View {
        if Module.cleanable.contains(m), model.state(m).phase == .scanning {
            ProgressView().controlSize(.mini).tint(.white)
        } else if m == .automation, model.config.automationEnabled {
            Circle().fill(Palette.of(.automation).accent).frame(width: 7, height: 7)
        }
    }

    private var diskFooter: some View {
        let usage = model.disk
        let low = Double(usage.free) / 1e9 < 10
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "internaldrive")
                Text("Macintosh HD").font(.callout.weight(.medium))
                Spacer()
                SettingsLink {
                    Image(systemName: "gearshape").foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help("Settings")
                .accessibilityLabel("Settings")
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(low ? Color(hex: 0xF2A65A) : .white.opacity(0.85))
                        .frame(width: geo.size.width * usage.usedFraction)
                }
            }
            .frame(height: 6)
            Text("\(usage.free.formattedBytes) free of \(usage.total.formattedBytes)")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .padding(12)
        .glass(radius: 14)
    }
}
