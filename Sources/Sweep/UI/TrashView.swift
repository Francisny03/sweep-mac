import SwiftUI
import AppKit

/// The Trash, whatever put things there: its size, the biggest items, and a way to empty it.
struct TrashView: View {
    @Environment(AppModel.self) private var model
    private let palette = Palette.of(.trash)
    @State private var items: [Item]?
    @State private var readable = true
    @State private var loading = true

    struct Item: Identifiable { var id: URL { url }; let url: URL; let size: Int64 }

    private var total: Int64 { (items ?? []).reduce(0) { $0 + $1.size } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Module.trash.title).font(.rounded(40, .bold))
                Text(Module.trash.tagline).foregroundStyle(.white.opacity(0.7))
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glass()
            HStack {
                Spacer()
                TrashButtons(isEmpty: items?.isEmpty == true) { Task { await load() } }
                Spacer()
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 32).padding(.top, 34).padding(.bottom, 28)
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if loading && items == nil {
            ProgressView()
        } else if !readable {
            VStack(spacing: 14) {
                Emblem(symbol: "lock", palette: palette, size: 100)
                Text("macOS only lets Sweep look inside the Trash with Full Disk Access. You can still open or empty it.")
                    .foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 420)
                SecondaryButton(title: L("Open Full Disk Access"), symbol: "gearshape") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }
            }
            .padding(24)
        } else if let items, items.isEmpty {
            VStack(spacing: 14) {
                Emblem(symbol: "trash", palette: palette, size: 100)
                Text("The Trash is empty.").font(.title3.weight(.semibold))
            }
        } else if let items {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(total.formattedBytes).font(.rounded(28, .semibold)).monospacedDigit()
                    Text("in the Trash").foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    CountTag(text: items.count == 1 ? L("1 item") : L("\(items.count) items"))
                }
                .padding(18)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items.prefix(100)) { item in
                            HStack(spacing: 12) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path)).resizable().frame(width: 22, height: 22)
                                Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Text(item.size.formattedBytes).font(.callout.monospacedDigit()).foregroundStyle(.white.opacity(0.8))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                        }
                        if items.count > 100 {
                            Text("and \(items.count - 100) smaller items").font(.caption).foregroundStyle(.white.opacity(0.5))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        }
                    }
                    .padding(6)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let found: [Item]? = await Task.detached(priority: .userInitiated) {
            TrashBin.contents()?
                .filter { $0.lastPathComponent != ".DS_Store" }
                .map { Item(url: $0, size: Scanner.size(of: $0)) }
                .sorted { $0.size > $1.size }
        }.value
        readable = found != nil
        items = found
        model.trashSize = found.map { $0.reduce(0) { $0 + $1.size } }
        model.disk = Disk.usage()
    }
}
