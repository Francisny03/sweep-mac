import SwiftUI

extension Color {
    /// Update notices only: blue is used nowhere else in Sweep, so it stands out.
    static let updateBlue = Color(hex: 0x6E9BF5)
    static let updateDeep = Color(hex: 0x1E3F86)
}

extension ShapeStyle where Self == LinearGradient {
    static var updateGradient: LinearGradient {
        LinearGradient(colors: [Color(hex: 0x7BA4F7), Color(hex: 0x5585EA), Color(hex: 0x3F68C9)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// "Update now" when Sweep can replace itself, "Download" when it can't (or after it failed).
@MainActor private var updateTitle: String {
    let updates = Updates.shared
    if updates.isInstalling { return L("Updating…") }
    return updates.canInstall ? L("Update now") : L("Download")
}

/// What the update is doing, or `idle` when nothing is going on.
private struct UpdateStatus<Idle: View>: View {
    @State private var updates = Updates.shared
    @ViewBuilder let idle: Idle

    var body: some View {
        switch updates.step {
        case .idle: idle
        case .downloading(let done): Text("Downloading… \(Int(done * 100))%").monospacedDigit()
        case .installing: Text("Checking and installing… Sweep will reopen.")
        case .failed(let reason): Text(reason)
        }
    }
}

/// Slim bar at the top of Smart Care when a new version is out.
struct UpdateBar: View {
    let release: Updates.Release
    @State private var updates = Updates.shared

    var body: some View {
        HStack(spacing: 12) {
            UpdateIcon(size: 30)
            UpdateStatus {
                (Text("Sweep \(release.version) is available.").fontWeight(.semibold)
                 + Text(verbatim: " ")
                 + Text("You have \(Updates.currentVersion).").foregroundColor(.white.opacity(0.85)))
            }
            .lineLimit(2)
            Spacer(minLength: 8)
            Button("What's new") { updates.showWhatsNew = true }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .fontWeight(.semibold)
                .foregroundStyle(.white.opacity(0.9))
            Button(action: updates.install) {
                Text(updateTitle).fontWeight(.semibold)
                    .foregroundStyle(Color.updateDeep)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            Button(action: updates.later) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.75))
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Hide until the next version")
            .accessibilityLabel("Hide until the next version")
        }
        .font(.callout)
        .foregroundStyle(.white)
        .padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 9)
        .background(.updateGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
    }
}

/// Card at the top of the menu bar panel when a new version is out.
struct UpdateCard: View {
    let release: Updates.Release
    @State private var updates = Updates.shared

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            UpdateIcon(size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text("Sweep \(release.version) is available").font(.rounded(15, .bold))
                UpdateStatus { Text(summary) }
                    .font(.rounded(12.5))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button("What's new") {
                        AppWindows.openMain()
                        updates.showWhatsNew = true
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .underline(color: .white.opacity(0.45))
                    Spacer(minLength: 0)
                    // Too late to postpone once the update has started.
                    if !updates.isInstalling {
                        Button("Later", action: updates.later)
                            .buttonStyle(.plain)
                            .pointerStyle(.link)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    Button(action: updates.install) {
                        Text(updateTitle)
                            .lineLimit(1)
                            .fixedSize()
                            .foregroundStyle(Color.updateDeep)
                            .padding(.horizontal, 11).padding(.vertical, 6)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
                .font(.rounded(13, .semibold))
                .padding(.top, 4)
            }
        }
        .foregroundStyle(.white)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.updateGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
    }

    private var summary: String {
        L("You have \(Updates.currentVersion).")
    }
}

private struct UpdateIcon: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "arrow.down.to.line")
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(Color(hex: 0x3F68C9))
            .frame(width: size, height: size)
            .background(.white, in: RoundedRectangle(cornerRadius: size * 0.27, style: .continuous))
    }
}

/// The release notes, shown over the main window.
struct WhatsNewSheet: View {
    let release: Updates.Release
    @State private var updates = Updates.shared
    private let colors: [Color] = [.coral, .updateBlue, Color(hex: 0xC9A452), Color(hex: 0x8FD6C4)]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(Color.updateBlue).frame(width: 7, height: 7)
                    Text(header).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                }
                Text("What's new in Sweep").font(.rounded(28, .bold))
            }
            let notes = ReleaseNote.parse(release.notes)
            if notes.isEmpty {
                Text("See the full notes on GitHub.").foregroundStyle(.white.opacity(0.7))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(notes.prefix(8)) { note in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "sparkle")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(.black.opacity(0.7))
                                    .frame(width: 32, height: 32)
                                    .background(colors[note.id % colors.count].gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(note.title).font(.headline)
                                    if !note.body.isEmpty {
                                        Text(note.body).font(.callout).foregroundStyle(.white.opacity(0.7))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
            HStack(spacing: 10) {
                Button("Full notes on GitHub", action: updates.openNotes)
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.65))
                Spacer()
                Button("Later", action: updates.later)
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white.opacity(0.85))
                    .keyboardShortcut(.cancelAction)
                Button(action: updates.install) {
                    Text(updateTitle).fontWeight(.bold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(.updateGradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .keyboardShortcut(.defaultAction)
                .disabled(updates.isInstalling)
                .opacity(updates.isInstalling ? 0.5 : 1)
            }
            if updates.step != .idle {
                UpdateStatus { EmptyView() }.font(.callout).foregroundStyle(.white.opacity(0.85))
            }
        }
        .foregroundStyle(.white)
        .padding(26)
        .frame(width: 460)
        .background(
            LinearGradient(colors: [Color(hex: 0x1B5A4F), Color(hex: 0x123E3C), Color(hex: 0x0C2326)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .preferredColorScheme(.dark)
    }

    private var header: String {
        guard let date = release.date else { return L("Version \(release.version)") }
        return L("Version \(release.version)") + " · " + date.formatted(date: .abbreviated, time: .omitted)
    }
}
