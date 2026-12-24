import SwiftUI

struct PowerView: View {
    @ObservedObject var model: PowerModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var showAll = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ModuleHeader(
                    module: .power,
                    title: L("Sleep & Power"),
                    message: L("Purr reads the power settings macOS reports for battery and plugged-in use. It never changes them and never touches sleep or recovery files.")
                ) {
                    Button {
                        Task { await model.refresh() }
                    } label: {
                        Label(L("Refresh"), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.large)
                    .disabled(model.isReading)
                }
                if model.isReading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("Reading %@…", L("Battery details"))).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                }
                if let snapshot = model.snapshot {
                    let hasBatterySettings = snapshot.settings.contains { $0.batteryValue != nil }
                    let adapterValue: String = {
                        if snapshot.settings.isEmpty { return L("Unavailable") }
                        if !hasBatterySettings { return L("Power adapter only") }
                        if snapshot.differences.isEmpty { return L("Same as battery") }
                        return snapshot.differences.count == 1
                            ? L("1 difference")
                            : L("%d differences", snapshot.differences.count)
                    }()
                    HStack(spacing: 10) {
                        IconTile(symbol: "waveform.path.ecg", tint: Palette.accent, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Live battery readings are in Mac Health")).font(.system(size: 11.5, weight: .semibold))
                            Text(L("Charge, battery condition, cycles and live trends are read there without changing anything."))
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(L("Open Mac Health")) { app.select(.health); app.health.page = .battery }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .card(padding: 13, radius: 13)
                    SummaryCard(
                        label: L("Battery"),
                        value: snapshot.batteryPercent ?? "—",
                        caption: snapshot.batteryDescription,
                        facts: [
                            SummaryFact(icon: "clock", label: L("Battery details"), value: snapshot.batteryTimeRemaining ?? "—", tint: Palette.blue, help: L("Battery health is in System Settings.")),
                            SummaryFact(icon: "powerplug", label: L("Power adapter"), value: adapterValue, tint: Palette.amber, help: L("Battery mode vs. power adapter"))
                        ]
                    )
                    if snapshot.settings.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("No power settings were reported."))
                                .font(.system(size: 12, weight: .semibold))
                            ForEach(snapshot.notes.filter { $0 != L("Read from pmset") && $0 != L("Read-only, no changes") && $0 != L("These files support safe sleep. They are outside cleanup and cannot be removed here.") }, id: \.self) { note in
                                Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card(padding: 16, radius: 14)
                    } else {
                        differencesCard(snapshot, hasBatterySettings: hasBatterySettings)
                        allSettingsCard(snapshot)
                    }
                    filesCard(snapshot)
                    HStack {
                        Button(L("Open Battery Settings")) { model.openBatterySettings() }
                            .buttonStyle(.bordered)
                        Button(L("Open Energy Saver")) { model.openEnergySaver() }
                            .buttonStyle(.bordered)
                        Spacer()
                    }
                } else if !model.isReading {
                    EmptyStateView(icon: "bolt.batteryblock", title: L("Power settings could not be read."), message: L("Read-only, no changes"), actionTitle: L("Refresh power settings"), action: { Task { await model.refresh() } })
                        .frame(height: 320)
                }
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.top, 22)
            .padding(.bottom, 26)
            .contentColumn()
        }
        .background(Palette.background(scheme))
        .task {
            if model.snapshot == nil { await model.refresh() }
        }
    }

    private func differencesCard(_ snapshot: PowerSnapshot, hasBatterySettings: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: L("Differences"), subtitle: L("Only differences between battery and plugged-in mode are shown here. Settings that match are left out."))
            if !hasBatterySettings {
                Text(L("This Mac has no battery settings to compare; only power adapter settings are reported."))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else if snapshot.differences.isEmpty {
                Text(L("Battery and power adapter use the same settings."))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                settingsTable(snapshot.differences)
            }
        }
        .card(padding: 18, radius: 16)
    }

    private func allSettingsCard(_ snapshot: PowerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { showAll.toggle() }
            } label: {
                HStack {
                    SectionTitle(title: L("All power settings"), subtitle: L("Setting") + " · " + L("Battery mode") + " · " + L("Power adapter"))
                    Spacer()
                    Image(systemName: showAll ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showAll {
                settingsTable(snapshot.settings)
            }
        }
        .card(padding: 18, radius: 16)
    }

    private func settingsTable(_ settings: [PowerSetting]) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("Setting")).frame(maxWidth: .infinity, alignment: .leading)
                Text(L("Battery mode")).frame(width: 150, alignment: .leading)
                Text(L("Power adapter")).frame(width: 150, alignment: .leading)
            }
            .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
            .padding(.vertical, 6)
            Divider()
            ForEach(Array(settings.enumerated()), id: \.element.id) { index, setting in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(setting.label).font(.system(size: 12, weight: .medium))
                        Text(setting.explanation).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(setting.batteryValue ?? "—").font(.system(size: 11.5, weight: .medium).monospacedDigit()).frame(width: 150, alignment: .leading)
                    Text(setting.acValue ?? "—").font(.system(size: 11.5, weight: .medium).monospacedDigit()).frame(width: 150, alignment: .leading)
                }
                .padding(.vertical, 7)
                if index < settings.count - 1 {
                    Divider().opacity(0.3)
                }
            }
        }
    }

    private func filesCard(_ snapshot: PowerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: L("Sleep and recovery files"), subtitle: L("These files support safe sleep. They are outside cleanup and cannot be removed here."))
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Hibernation file")).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Text(snapshot.hibernationFile ?? "—").font(.system(size: 10.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    Text(snapshot.hibernationFileSize.map { Fmt.bytes($0) } ?? L("Unavailable")).font(.system(size: 9.5)).foregroundStyle(.tertiary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Swap used")).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Text(snapshot.swapUsed ?? "—").font(.system(size: 11, weight: .medium).monospacedDigit())
                }
                Spacer()
                Image(systemName: "snowflake").font(.system(size: 24, weight: .light)).foregroundStyle(Palette.blue.opacity(0.5))
            }
        }
        .card(padding: 18, radius: 16)
    }
}
