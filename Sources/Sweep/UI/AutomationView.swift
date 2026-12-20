import SwiftUI

struct AutomationView: View {
    @Environment(AppModel.self) private var model
    private let palette = Palette.of(.automation)
    @State private var runningNow = false

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Automation").font(.rounded(40, .bold))
                    Text(Module.automation.tagline).font(.title3).foregroundStyle(.white.opacity(0.75))
                }
                .padding(.bottom, 6)

                HStack(alignment: .top, spacing: 14) {
                    scheduleCard($model.config)
                    lowSpaceCard($model.config)
                }

                if model.config.automationEnabled, !Automation.canInstall { moveNotice }
                whatCard($model.config)
                historyCard
            }
            .padding(.horizontal, 32).padding(.top, 34).padding(.bottom, 32)
            .foregroundStyle(.white)
        }
        .scrollIndicators(.never)
        .onAppear { model.refreshDisk() }
    }

    /// The agent is only installed by the copy of Sweep in an Applications folder.
    private var moveNotice: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.coral)
            Text("Move Sweep to the Applications folder and open it from there. This copy can't start automatic cleaning.")
                .foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(radius: 14)
    }

    // MARK: Cards

    private func card<Content: View>(_ title: String, symbol: String, isOn: Binding<Bool>? = nil,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .foregroundStyle(palette.deep)
                Text(title).font(.headline)
                Spacer()
                if let isOn {
                    Toggle("", isOn: isOn).toggleStyle(.switch).labelsHidden().tint(palette.accent)
                }
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .glass(radius: 20)
    }

    private func scheduleCard(_ config: Binding<Config>) -> some View {
        card(L("On a schedule"), symbol: "calendar", isOn: config.scheduleEnabled) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("", selection: config.frequency) {
                    ForEach(Frequency.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()

                HStack(spacing: 10) {
                    switch config.wrappedValue.frequency {
                    case .daily:
                        Text("Every day at").foregroundStyle(.white.opacity(0.7))
                    case .weekly:
                        Text("Every").foregroundStyle(.white.opacity(0.7))
                        Picker("", selection: config.weekday) {
                            ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                        }
                        .labelsHidden().fixedSize()
                        Text("at").foregroundStyle(.white.opacity(0.7))
                    case .monthly:
                        Text("On day").foregroundStyle(.white.opacity(0.7))
                        Picker("", selection: config.dayOfMonth) {
                            ForEach(1...28, id: \.self) { Text("\($0)").tag($0) }
                        }
                        .labelsHidden().fixedSize()
                        Text("at").foregroundStyle(.white.opacity(0.7))
                    }
                    DatePicker("", selection: timeBinding(config), displayedComponents: .hourAndMinute)
                        .labelsHidden().fixedSize()
                }
                .font(.callout)

                if config.wrappedValue.scheduleEnabled,
                   let next = config.wrappedValue.nextRun(after: config.wrappedValue.lastScheduledRun ?? .now) {
                    Text("Next run \(next.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                } else {
                    Text("If your Mac is asleep at that time, it runs as soon as it wakes.")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
            .disabled(!config.wrappedValue.scheduleEnabled)
            .opacity(config.wrappedValue.scheduleEnabled ? 1 : 0.55)
        }
    }

    private func lowSpaceCard(_ config: Binding<Config>) -> some View {
        let threshold = config.wrappedValue.lowSpaceThresholdGB
        let below = Double(model.disk.free) / 1e9 < Double(threshold)
        return card(L("When space runs low"), symbol: "internaldrive", isOn: config.lowSpaceEnabled) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Clean when free space drops below").foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Text("\(threshold) GB").font(.rounded(20, .semibold)).monospacedDigit()
                }
                .font(.callout)
                Slider(value: Binding(get: { Double(threshold) }, set: { config.wrappedValue.lowSpaceThresholdGB = Int($0) }),
                       in: 5...100, step: 5)
                    .tint(palette.accent)
                HStack(spacing: 6) {
                    Circle().fill(below ? Color(hex: 0xF2A65A) : palette.accent).frame(width: 7, height: 7)
                    Text(below ? L("\(model.disk.free.formattedBytes) free right now: this would clean as soon as it is on.")
                         : L("\(model.disk.free.formattedBytes) free right now"))
                }
                .font(.caption).foregroundStyle(.white.opacity(0.75))
                Text("Checked every 15 minutes, at most once every 6 hours. Deletes for good: the Trash would not free any space.")
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.caption).foregroundStyle(.white.opacity(0.5))
            }
            .disabled(!config.wrappedValue.lowSpaceEnabled)
            .opacity(config.wrappedValue.lowSpaceEnabled ? 1 : 0.55)
        }
    }

    private func whatCard(_ config: Binding<Config>) -> some View {
        card(L("What gets cleaned automatically"), symbol: "checklist") {
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading, spacing: 10) {
                    ForEach(Targets.automatic) { target in
                        targetToggle(target, config)
                    }
                    Button { config.wrappedValue.autoProjects.toggle() } label: {
                        HStack(spacing: 10) {
                            CheckCircle(state: config.wrappedValue.autoProjects, palette: palette)
                            Text("Project folders inactive \(config.wrappedValue.inactiveDays)+ days").lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }
                .font(.callout)
                HStack(spacing: 18) {
                    Toggle("Notify me after each automatic clean", isOn: config.notify)
                        .toggleStyle(.checkbox)
                        .onChange(of: config.wrappedValue.notify) { _, on in if on { model.requestNotifications() } }
                    Spacer()
                    Text(model.config.deletionMode == .permanent ? L("Items are deleted permanently") : L("Items go to the Trash"))
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                    SecondaryButton(title: runningNow ? L("Cleaning…") : L("Run now"), symbol: "play.fill") {
                        guard !runningNow else { return }
                        runningNow = true
                        Task {
                            _ = await Automation.performClean(config: model.config, trigger: .manual)
                            model.refreshDisk()
                            runningNow = false
                        }
                    }
                }
            }
        }
    }

    private func targetToggle(_ target: JunkTarget, _ config: Binding<Config>) -> some View {
        let on = config.wrappedValue.autoTargets.contains(target.id)
        return Button {
            if on { config.wrappedValue.autoTargets.remove(target.id) } else { config.wrappedValue.autoTargets.insert(target.id) }
        } label: {
            HStack(spacing: 10) {
                CheckCircle(state: on, palette: palette)
                Text(target.name).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }

    private var historyCard: some View {
        card(L("History"), symbol: "clock") {
            if model.history.isEmpty {
                Text("Nothing cleaned yet.").foregroundStyle(.white.opacity(0.6)).font(.callout)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.history.prefix(12)) { entry in
                        HStack(spacing: 12) {
                            Image(systemName: icon(entry.trigger)).frame(width: 18).foregroundStyle(palette.accent)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(label(entry.trigger) + " · " + entry.localizedSummary).lineLimit(1)
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened) + " · " + (entry.items == 1 ? L("1 item") : L("\(entry.items) items")))
                                    .font(.caption).foregroundStyle(.white.opacity(0.5))
                            }
                            Spacer()
                            Text(entry.freed.formattedBytes).font(.callout.monospacedDigit())
                        }
                        .padding(.vertical, 8)
                        if entry.id != model.history.prefix(12).last?.id {
                            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
                        }
                    }
                }
                .font(.callout)
            }
        }
    }

    private func icon(_ t: HistoryEntry.Trigger) -> String {
        switch t { case .manual: "hand.tap"; case .scheduled: "calendar"; case .lowSpace: "internaldrive" }
    }
    private func label(_ t: HistoryEntry.Trigger) -> String {
        switch t { case .manual: L("Manual"); case .scheduled: L("Scheduled"); case .lowSpace: L("Low space") }
    }

    private func timeBinding(_ config: Binding<Config>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: config.wrappedValue.hour, minute: config.wrappedValue.minute, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            config.wrappedValue.hour = parts.hour ?? 10
            config.wrappedValue.minute = parts.minute ?? 0
        }
    }
}
