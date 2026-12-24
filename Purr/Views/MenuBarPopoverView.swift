import SwiftUI
import AppKit

struct MenuBarPopoverView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var health: HealthModel
    var actions: MenuBarActions
    @Environment(\.colorScheme) private var scheme

    private var popoverHeight: CGFloat {
        let base: CGFloat = health.activeAlerts.isEmpty ? 548 : 644
        return (health.snapshot?.gpu.isAvailable == true) ? base + 26 : base
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    liveGrid
                    if !health.activeAlerts.isEmpty {
                        alertSection
                    }
                    statusCard
                    quickActions
                    toggles
                    if let message = health.message {
                        Text(message).font(.system(size: 9.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
            }
            Divider().opacity(0.5)
            footer
        }
        .frame(width: 368, height: popoverHeight)
        .background(Palette.background(scheme))
        .preferredColorScheme(app.settings.appearance.colorScheme)
    }

    private var header: some View {
        HStack(spacing: 10) {
            BrandMark(size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Purr").font(.system(size: 15, weight: .bold, design: .rounded))
                Text(health.statusHeadline).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            ActionIconButton(symbol: "gearshape", help: L("Settings"), size: 12.5) {
                actions.settings()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var liveGrid: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                miniMetric(
                    icon: "cpu",
                    label: L("CPU"),
                    value: health.snapshot?.cpu.warmedUp == true ? HealthFormat.percent(health.snapshot!.cpu.usageFraction) : "—",
                    tint: Palette.blue
                )
                miniMetric(
                    icon: "memorychip",
                    label: L("Memory"),
                    value: health.snapshot.map { HealthFormat.percent($0.memory.usedFraction) } ?? "—",
                    tint: Palette.violet
                )
            }
            HStack(spacing: 8) {
                miniMetric(
                    icon: "internaldrive",
                    label: L("Disk free"),
                    value: health.snapshot?.rootVolume.map { Fmt.bytes($0.availableBytes) } ?? "—",
                    tint: Palette.accent
                )
                miniMetric(
                    icon: "network",
                    label: L("Network"),
                    value: health.snapshot.map { "\(HealthFormat.rate($0.network.receiveRate)) ↓" } ?? "—",
                    tint: Palette.green
                )
            }
            HStack(spacing: 5) {
                Circle()
                    .fill(health.isMonitoring ? Palette.green : Palette.amber)
                    .frame(width: 5.5, height: 5.5)
                Text(health.isMonitoring ? L("Live · every %d s", max(1, app.settings.sampleIntervalSeconds)) : L("Live readings paused"))
                    .font(.system(size: 9.5, weight: .medium)).foregroundStyle(.tertiary)
                Spacer()
                if let date = health.snapshot?.readAt {
                    Text(L("Updated %@", HealthFormat.time(date))).font(.system(size: 9.5)).foregroundStyle(.tertiary)
                }
            }
        }
        .card(padding: 10, radius: 12)
    }

    private func miniMetric(icon: String, label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            IconTile(symbol: icon, tint: tint, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                Text(value).font(.system(size: 13.5, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var alertSection: some View {
        let tint = health.highestSeverity.map(color(for:)) ?? .secondary
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Needs attention")).font(.system(size: 10, weight: .semibold)).tracking(0.4).textCase(.uppercase).foregroundStyle(.secondary)
                Spacer()
                Text("\(health.activeAlerts.count)").font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
            }
            ForEach(health.activeAlerts.prefix(3)) { alert in
                Button {
                    app.select(.health)
                    health.page = alert.kind.page
                    actions.open()
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: alert.kind.symbol).font(.system(size: 11)).foregroundStyle(color(for: alert.severity)).frame(width: 15)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(alert.title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                            Text(alert.detail).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(tint.opacity(scheme == .dark ? 0.14 : 0.085)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 1))
    }

    private var statusCard: some View {
        VStack(spacing: 6) {
            if let gpu = health.snapshot?.gpu, gpu.isAvailable {
                statusRow(icon: "square.3.layers.3d", label: L("GPU"), value: gpuText(gpu), tint: Palette.cyan)
                Divider().opacity(0.3)
            }
            statusRow(icon: "battery.75", label: L("Battery"), value: batteryText, tint: Palette.green)
            Divider().opacity(0.3)
            statusRow(icon: "internaldrive", label: L("Drive"), value: driveText, tint: driveColor)
            Divider().opacity(0.3)
            busiestProcessRow
        }
        .card(padding: 10, radius: 12)
    }

    private func gpuText(_ gpu: GPUReading) -> String {
        let load = gpu.hasUtilization ? HealthFormat.percent(gpu.usageFraction) : "—"
        if let used = gpu.memoryInUseBytes {
            return "\(load) · \(Fmt.bytes(Int64(used)))"
        }
        return "\(load) · \(gpu.name)"
    }

    private func statusRow(icon: String, label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(tint).frame(width: 15)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var busiestProcessRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu").font(.system(size: 11)).foregroundStyle(Palette.blue).frame(width: 15)
            Text(L("Busiest process"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 6)
            if let process = health.snapshot?.topCPU.first {
                HStack(spacing: 3) {
                    Text(process.displayName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("· \(process.cpuText)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .fixedSize()
                }
            } else {
                Text(L("Collecting…"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var batteryText: String {
        guard let battery = health.snapshot?.battery, battery.isPresent else { return L("No battery") }
        let charge = battery.percent.map { "\($0)%" } ?? "—"
        return "\(charge) · \(battery.conditionText ?? L("Battery"))"
    }

    private var driveText: String {
        guard let drive = health.snapshot?.worstDrive else { return L("No drive details") }
        return "\(drive.smartLabel) · \(drive.model)"
    }

    private var driveColor: Color {
        color(for: health.snapshot?.worstDrive?.severity ?? .info)
    }

    private var busiestText: String {
        guard let process = health.snapshot?.topCPU.first else { return L("Collecting…") }
        return "\(process.displayName) · \(process.cpuText)"
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L("Quick actions")).font(.system(size: 10, weight: .semibold)).tracking(0.4).textCase(.uppercase).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 6) {
                MenuBarQuickButton(icon: "sparkle.magnifyingglass", tint: Palette.accent, title: L("Scan"), action: actions.scan)
                MenuBarQuickButton(icon: "speedometer", tint: Palette.green, title: L("Speed Up & Optimize"), action: actions.optimize)
                MenuBarQuickButton(icon: "xmark.app", tint: Palette.violet, title: L("Quit Selected Apps"), action: actions.freeMemory)
                MenuBarQuickButton(icon: "eject.fill", tint: Palette.blue, title: L("Eject All"), action: actions.eject)
            }
        }
    }

    private var toggles: some View {
        VStack(spacing: 7) {
            Toggle(isOn: Binding(get: { app.settings.backgroundMode }, set: { app.setBackgroundMode($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Keep running in the menu bar")).font(.system(size: 11, weight: .medium))
                    Text(L("Closing the window leaves Purr available here."))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Palette.accent)
            .frame(maxWidth: .infinity)
            Divider().opacity(0.3)
            Toggle(isOn: Binding(get: { app.settings.openAtLogin }, set: { app.setOpenAtLogin($0) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Open at login")).font(.system(size: 11, weight: .medium))
                    Text(app.loginItemStatus)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Palette.accent)
            .frame(maxWidth: .infinity)
            if let error = app.loginItemError {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Palette.coral)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .card(padding: 10, radius: 12)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                actions.open()
            } label: {
                Label(L("Open Purr"), systemImage: "macwindow")
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
            .controlSize(.regular)
            Spacer()
            Button {
                actions.quit()
            } label: {
                Text(L("Quit Purr"))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Palette.barSurface(scheme))
    }

    private func color(for severity: HealthSeverity) -> Color {
        switch severity {
        case .critical: return Palette.coral
        case .warning: return Palette.amber
        case .good: return Palette.green
        case .info: return Palette.blue
        }
    }
}

private struct MenuBarQuickButton: View {
    var icon: String
    var tint: Color
    var title: String
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(hovering ? Palette.cardHover(scheme) : Palette.card(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(hovering ? tint.opacity(0.45) : Palette.stroke(scheme), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
