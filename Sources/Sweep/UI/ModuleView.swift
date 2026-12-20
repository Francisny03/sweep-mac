import SwiftUI
import AppKit

/// Screen for a cleanable module: intro → scanning → review → cleaning → done.
struct ModuleView: View {
    @Environment(AppModel.self) private var model
    let module: Module

    var body: some View {
        let state = model.state(module)
        let palette = Palette.of(module)
        Group {
            switch state.phase {
            case .idle:
                IntroView(module: module) { Task { await model.scan(module) } }
            case .scanning:
                ScanningView(progress: state.progress, palette: palette, title: L("Scanning: \(module.title)")) {
                    model.cancelScan(module)
                }
            case .results:
                ReviewView(module: module, state: state)
            case .cleaning:
                WorkingView(title: L("Cleaning…"), palette: palette)
            case .done:
                DoneView(freed: state.lastResult?.freed ?? 0, trashed: state.lastResult?.trashed ?? 0, failures: state.lastResult?.failed.count ?? 0,
                         available: model.disk.free, palette: palette, onEmptied: model.refreshDisk) {
                    if state.groups.isEmpty { state.reset() } else { state.phase = .results }
                }
            }
        }
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.25), value: state.phase)
    }
}

struct IntroView: View {
    @Environment(AppModel.self) private var model
    let module: Module
    let onScan: () -> Void

    var body: some View {
        let palette = Palette.of(module)
        VStack(spacing: 0) {
            Spacer()
            HStack(alignment: .center, spacing: 48) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(module.title).font(.rounded(40, .bold))
                    Text(module.tagline)
                        .font(.title3).foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(bullets, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Circle().fill(palette.accent).frame(width: 6, height: 6).offset(y: -2)
                                Text(line).foregroundStyle(.white.opacity(0.85))
                            }
                        }
                    }
                    .padding(.top, 10)
                    if module == .projects || module == .largeFiles {
                        SettingsLink {
                            Text(module == .projects ? L("Change folders…") : L("Change size limit…"))
                                .font(.callout.weight(.medium)).underline()
                                .foregroundStyle(palette.accent)
                        }
                        .buttonStyle(.plain)
                        .pointerStyle(.link)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: 400, alignment: .leading)
                Emblem(symbol: module.symbol, palette: palette)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 40)
            Spacer()
            BigRoundButton(title: L("Scan"), palette: palette, action: onScan)
                .padding(.bottom, 32)
        }
    }

    private var bullets: [String] {
        switch module {
        case .system, .developer:
            return Targets.targets(for: module).prefix(6).map(\.name)
        case .projects:
            let kinds = ArtifactKind.allCases.filter { model.config.artifactKinds.contains($0) }.prefix(5).map(\.label)
            return [L("Looks for \(kinds.joined(separator: ", "))"),
                    L("In \(model.config.projectRoots.prefix(4).joined(separator: ", ") + (model.config.projectRoots.count > 4 ? "…" : ""))"),
                    L("Projects untouched for \(model.config.inactiveDays)+ days are selected for you")]
        case .largeFiles:
            return [L("Files bigger than \(Int64(model.config.largeFileMinimumMB * 1_000_000).formattedBytes) in your home folder"),
                    L("Nothing is selected for you: you choose"),
                    L("Removed files go to the Trash")]
        default:
            return []
        }
    }
}

/// Two-column review of scan results.
struct ReviewView: View {
    @Environment(AppModel.self) private var model
    let module: Module
    @Bindable var state: ModuleState
    @State private var warnUsed = false

    var body: some View {
        let palette = Palette.of(module)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    // The big number is what Clean removes; the rest waits for the user's decision.
                    Text(state.selectedSize.formattedBytes)
                        .font(.rounded(40, .bold)).monospacedDigit()
                    Text("ready to clean").foregroundStyle(.white.opacity(0.75))
                    if state.foundSize > state.selectedSize {
                        Text("+ \((state.foundSize - state.selectedSize).formattedBytes) more found. Tick what you no longer need.")
                            .font(.callout).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    if module == .projects {
                        SecondaryButton(title: L("Inactive only")) {
                            state.clearSelection()
                            state.selected = Set(state.groups.filter(\.selectedByDefault).flatMap(\.items).map(\.url))
                        }
                    }
                    SecondaryButton(title: L("All")) { state.selectAllSafe() }
                        .help("Selects everything except versions your projects use")
                    SecondaryButton(title: L("None")) { state.clearSelection() }
                    SecondaryButton(title: L("Rescan"), symbol: "arrow.clockwise") { Task { await model.scan(module) } }
                }
            }

            HStack(spacing: 12) {
                groupList(palette)
                    .frame(width: 330)
                itemList(palette)
            }

            HStack {
                Spacer()
                BigRoundButton(title: L("Clean"), caption: state.selectedSize > 0 ? L("\(state.selectedSize.formattedBytes) selected") : L("Nothing selected"),
                               symbol: "trash", palette: palette, enabled: state.selectedSize > 0) {
                    if state.usedSelectedItems.isEmpty { Task { await model.clean(module) } } else { warnUsed = true }
                }
                Spacer()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 32).padding(.top, 34).padding(.bottom, 20)
        .usedItemsWarning(items: state.usedSelectedItems, isPresented: $warnUsed) {
            model.deselectUsed(in: [module])
            Task { await model.clean(module) }
        } deleteAnyway: {
            Task { await model.clean(module) }
        }
    }

    private func groupList(_ palette: Palette) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(state.groups) { group in
                    let focused = state.focusedGroup == group.id
                    HStack(spacing: 12) {
                        CheckCircle(state: state.selectionState(of: group), palette: palette)
                            .onTapGesture { state.toggle(group: group) }
                        Image(systemName: group.symbol)
                            .frame(width: 22)
                            .foregroundStyle(.white.opacity(0.8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.title).font(.body.weight(.medium)).lineLimit(1)
                            Text(group.subtitle).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(group.size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(focused ? .white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { state.focusedGroup = group.id }
                }
            }
            .padding(6)
        }
        .glass()
    }

    @ViewBuilder
    private func itemList(_ palette: Palette) -> some View {
        let group = state.groups.first { $0.id == state.focusedGroup } ?? state.groups.first
        VStack(alignment: .leading, spacing: 0) {
            if let group {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title).font(.headline)
                        Text(group.alwaysPermanent ? L("Deleted permanently") : group.subtitle)
                            .font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    Spacer()
                    CountTag(text: group.items.count == 1 ? L("1 item") : L("\(group.items.count) items"))
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(group.items) { item in
                            ItemRow(item: item, checkState: state.rowState(item), palette: palette,
                                    toggle: { state.toggle(item: item) },
                                    isChildSelected: { state.isChildSelected($0, in: item.url) },
                                    toggleChild: { child, all in state.toggleChild(child, in: item.url, all: all) },
                                    exclude: { model.exclude(item.url) })
                        }
                    }
                    .padding(6)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glass()
    }
}

struct ItemRow: View {
    let item: CleanItem
    let checkState: Bool?
    let palette: Palette
    let toggle: () -> Void
    let isChildSelected: (URL) -> Bool
    let toggleChild: (CleanItem, [CleanItem]) -> Void
    let exclude: () -> Void
    @State private var hovering = false
    @State private var expanded = false
    @State private var contents: Peek.Contents?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button(action: toggle) {
                    CheckCircle(state: checkState, palette: palette)
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(checkState == false ? L("Remove all of it") : L("Don't remove"))
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.5))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                    .resizable().frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Text(item.detail).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.tail)
                    if let usage = item.usage { UsageLine(usage: usage) }
                }
                Spacer(minLength: 8)
                if let modified = item.modified {
                    Text(modified, format: .dateTime.day().month(.abbreviated).year())
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                        .frame(width: 92, alignment: .trailing)
                }
                Text(item.size.formattedBytes).font(.callout.monospacedDigit())
                    .frame(width: 78, alignment: .trailing)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() } }
            .help("Click to see what's inside")

            if expanded { details.transition(.opacity) }
        }
        .background(hovering || expanded ? .white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering = $0 }
    }

    /// The files inside this row as cleanable items, so they can be picked one by one.
    private func childItems(_ contents: Peek.Contents) -> [CleanItem] {
        contents.entries.map { CleanItem(url: $0.url, name: $0.name, detail: $0.info ?? "", size: $0.size, modified: nil) }
    }

    @ViewBuilder
    private var details: some View {
        if case .docker = item.removal {
            Text("Removed by Docker itself. Your containers and volumes stay.")
                .font(.caption).foregroundStyle(.white.opacity(0.65))
                .padding(.leading, 48).padding(.bottom, 10)
        } else {
            fileDetails
        }
    }

    private var excludeButton: some View {
        SecondaryButton(title: L("Never touch"), symbol: "hand.raised", action: exclude)
            .help("Adds it to the exclusions in Settings")
    }

    private var copyButton: some View {
        SecondaryButton(title: L("Copy path"), symbol: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.url.path, forType: .string)
        }
    }

    private var finderButton: some View {
        SecondaryButton(title: L("Show in Finder"), symbol: "magnifyingglass") {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }
    }

    private var fileDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.url.path)
                .font(.caption.monospaced())
                .foregroundStyle(.white.opacity(0.8))
                .textSelection(.enabled)
                .lineLimit(2)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { excludeButton; copyButton; finderButton }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) { excludeButton; copyButton }
                    finderButton
                }
            }
            if let contents {
                if contents.entries.isEmpty {
                    Text("A single file, nothing inside.").font(.caption).foregroundStyle(.white.opacity(0.55))
                } else {
                    VStack(spacing: 0) {
                        ForEach(contents.entries) { entry in
                            let all = childItems(contents)
                            HStack(spacing: 10) {
                                Button {
                                    if let child = all.first(where: { $0.url == entry.url }) { toggleChild(child, all) }
                                } label: {
                                    CheckCircle(state: isChildSelected(entry.url), palette: palette)
                                }
                                .buttonStyle(.plain)
                                .pointerStyle(.link)
                                .help("Remove only this one")
                                // A simulator or an emulator goes whole or not at all.
                                .opacity(item.canOpen ? 1 : 0).disabled(!item.canOpen).accessibilityHidden(!item.canOpen)
                                Image(systemName: entry.isDirectory ? "folder" : "doc")
                                    .frame(width: 16).foregroundStyle(.white.opacity(0.6))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.name).font(.callout).lineLimit(1).truncationMode(.middle)
                                    if let info = entry.info {
                                        Text(info).font(.caption).foregroundStyle(palette.accent)
                                    }
                                }
                                Spacer(minLength: 8)
                                Text(entry.size.formattedBytes).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.75))
                            }
                            .padding(.vertical, 4)
                        }
                        if contents.hiddenCount > 0 {
                            Text("and \(contents.hiddenCount) smaller items").font(.caption).foregroundStyle(.white.opacity(0.5))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                        }
                    }
                    .padding(10)
                    .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Measuring what's inside…").font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .padding(.leading, 48).padding(.trailing, 10).padding(.bottom, 10)
        .task {
            guard contents == nil else { return }
            let url = item.url
            contents = await Task.detached(priority: .userInitiated) { Peek.contents(of: url) }.value
        }
    }
}

/// "Used by app_a, app_b" or "Not used by any project", with a coloured dot and neutral text.
struct UsageLine: View {
    let usage: Usage

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isUsed ? Color(hex: 0x6CC3BA) : Color(hex: 0xF2A65A))
                .frame(width: 7, height: 7)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
        }
        .help(isUsed ? L("A project on this Mac points to this version: keep it.") : L("No project in your folders asks for this version: safe to remove."))
    }

    private var isUsed: Bool { if case .usedBy = usage { true } else { false } }

    private var text: String {
        switch usage {
        case .unused: return L("Not used by any project")
        case .usedBy(let projects):
            let shown = projects.prefix(2).joined(separator: ", ")
            return L("Used by \(shown + (projects.count > 2 ? " +\(projects.count - 2)" : ""))")
        }
    }
}

extension View {
    /// Asks before removing Gradle / Flutter versions that a project still uses.
    func usedItemsWarning(items: [CleanItem], isPresented: Binding<Bool>,
                          skip: @escaping () -> Void, deleteAnyway: @escaping () -> Void) -> some View {
        alert(items.count == 1 ? L("1 selected item is used by your projects")
                               : L("\(items.count) selected items are used by your projects"),
              isPresented: isPresented) {
            Button("Skip those and clean", action: skip).keyboardShortcut(.defaultAction)
            Button("Delete anyway", role: .destructive, action: deleteAnyway)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(UsedWarningText.message(for: items))
        }
    }
}

enum UsedWarningText {
    static func message(for items: [CleanItem]) -> String {
        let lines = items.prefix(6).map { item -> String in
            guard case .usedBy(let projects) = item.usage else { return item.name }
            let shown = projects.prefix(3).joined(separator: ", ") + (projects.count > 3 ? " +\(projects.count - 3)" : "")
            return L("\(item.name): used by \(shown)")
        }
        let more = items.count > 6 ? "\n" + L("and \(items.count - 6) more") : ""
        return lines.joined(separator: "\n") + more
            + "\n\n" + L("If you delete them, those projects will download them again on their next build.")
    }
}
