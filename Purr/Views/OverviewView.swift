import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct OverviewView: View {
    @ObservedObject var health: HealthModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var showClearHistory = false
    @State private var historyMode: HistoryMode = .cleanup

    enum HistoryMode: String, CaseIterable, Identifiable {
        case cleanup, activity
        var id: String { rawValue }
        var title: String {
            switch self {
            case .cleanup: return L("Cleanup")
            case .activity: return L("Activity")
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    GlobalSearchResults(query: app.searchText)
                } else {
                    header
                    heroCard
                    VStack(spacing: 10) {
                        healthStrip
                        SecurityOverviewStrip(security: app.security)
                        UpdatesOverviewStrip(updater: app.updater) { mode in
                            app.updater.selectMode(mode)
                            app.select(.updater)
                        }
                    }
                    resultsByModule
                    HStack(alignment: .top, spacing: 16) {
                        historyCard
                        quickActions
                            .frame(width: 300)
                    }
                }
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.top, 20)
            .padding(.bottom, 26)
            .contentColumn()
        }
        .background(Palette.background(scheme))
        .alert(L("Clear history?"), isPresented: $showClearHistory) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Clear"), role: .destructive) { app.history.clear() }
        } message: {
            Text(L("The cleanup history list will be cleared. Your files and activity history are not affected."))
        }
        .task {
            if app.security.needsRefresh() {
                await app.security.refresh()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(L("Care for your Mac, calmly."))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .tracking(-0.6)
                Text(L("A local-first checkup for storage, startup items, privacy and security. Nothing leaves this Mac."))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Pill(text: L("Local only"), icon: "lock.fill", tint: Palette.accent)
                Pill(text: L("Trash first"), icon: "trash", tint: Palette.blue)
            }
            .padding(.top, 8)
        }
    }

    private var heroCard: some View {
        HStack(spacing: 24) {
            DiskGauge(volume: app.diskUsage)
                .frame(width: 128, height: 128)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Estimated removable files"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.4)
                Text(hasScanResults ? Fmt.bytes(app.estimatedRemovableBytes) : L("Not scanned yet"))
                    .font(.system(size: hasScanResults ? 38 : 30, weight: .bold, design: .rounded))
                    .tracking(-0.8)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(hasScanResults ? L("Nothing is selected until you review it.") : L("Scan your Mac to see what can go."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if app.isGlobalScanning {
                        Button {
                            app.cancelGlobalScan()
                        } label: {
                            Label(L("Stop Scan"), systemImage: "stop.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Palette.coral)
                        .controlSize(.large)
                    } else {
                        Button {
                            app.startGlobalScan()
                        } label: {
                            Label(L("Scan"), systemImage: "sparkle.magnifyingglass")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Palette.accent)
                        .controlSize(.large)
                    }
                    Button(L("Review")) { app.select(.disk) }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
                .padding(.top, 6)
                if app.isGlobalScanning {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: app.globalProgress)
                            .tint(Palette.accent)
                            .frame(maxWidth: 260)
                        Text(app.globalPhase)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .leading, spacing: 0) {
                SummaryFactRow(fact: SummaryFact(
                    icon: "externaldrive",
                    label: L("Actual free space"),
                    value: app.diskUsage.map { Fmt.bytes($0.available) } ?? "—",
                    tint: Palette.violet,
                    action: {
                        app.select(.health)
                        app.health.page = .disk
                    }
                ))
                Divider().opacity(0.35).padding(.horizontal, 6)
                SummaryFactRow(fact: SummaryFact(
                    icon: "trash.circle",
                    label: L("Trash"),
                    value: app.trashBytesLive.map(Fmt.bytes) ?? "—",
                    tint: Palette.amber,
                    action: {
                        if app.disk.mode != .cleanup { app.disk.switchToCleanup() }
                        app.select(.disk)
                    }
                ))
                Divider().opacity(0.35).padding(.horizontal, 6)
                SummaryFactRow(fact: SummaryFact(
                    icon: "clock",
                    label: L("Last scan"),
                    value: app.lastScanDate.map { Fmt.relativeDate($0) } ?? L("Never scanned"),
                    tint: Palette.blue,
                    help: app.lastScanDate.map { Fmt.dateTime($0) } ?? ""
                ), reserveChevronSpace: true)
            }
            .frame(minWidth: 245, idealWidth: 270, maxWidth: 290)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 22, radius: 20)
    }

    private func exportCleanupHistory() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "purr-cleanup-history.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try app.history.exportCSV().write(to: url, atomically: true, encoding: .utf8)
                app.toast(L("Exported history to %@", url.lastPathComponent))
            } catch {
                app.toast(error.localizedDescription)
            }
        }
    }

    /// True once a scan that feeds the removable estimate has results.
    private var hasScanResults: Bool {
        app.disk.report != nil || app.maintenance.report != nil || app.privacy.report != nil
    }

    private var healthStrip: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(healthColor.opacity(0.22))
                        .frame(width: 16, height: 16)
                    Circle()
                        .fill(healthColor)
                        .frame(width: 7, height: 7)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(L("Mac Health")).font(.system(size: 12, weight: .semibold))
                    Text(health.statusHeadline).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let snapshot = health.snapshot {
                HStack(spacing: 0) {
                    healthMini(L("CPU"), snapshot.cpu.warmedUp ? HealthFormat.percent(snapshot.cpu.usageFraction) : "—", Palette.blue)
                    if snapshot.gpu.isAvailable && snapshot.gpu.hasUtilization {
                        Divider().frame(height: 24).opacity(0.45)
                        healthMini(L("GPU"), HealthFormat.percent(snapshot.gpu.usageFraction), Palette.cyan)
                    }
                    Divider().frame(height: 24).opacity(0.45)
                    healthMini(L("Memory"), HealthFormat.percent(snapshot.memory.usedFraction), Palette.violet)
                    Divider().frame(height: 24).opacity(0.45)
                    healthMini(L("Disk free"), snapshot.rootVolume.map { Fmt.bytes($0.availableBytes) } ?? "—", Palette.accent)
                    Divider().frame(height: 24).opacity(0.45)
                    healthMini(L("Network"), HealthFormat.rate(snapshot.network.receiveRate), Palette.green)
                }
            } else {
                Text(L("Reading this Mac…")).font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            Button(L("Open")) { app.select(.health) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .card(padding: 13, radius: 14)
    }

    private var healthColor: Color {
        switch health.highestSeverity {
        case nil: return .secondary
        case .critical: return Palette.coral
        case .warning: return Palette.amber
        case .good: return Palette.green
        case .info: return Palette.blue
        }
    }

    private func healthMini(_ label: String, _ value: String, _ tint: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(value)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .frame(minWidth: 74, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var resultsByModule: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(title: L("Results by module"), subtitle: L("Open a module from the sidebar to see details."))
                Spacer()
                Button {
                    app.startGlobalScan()
                } label: {
                    Label(L("Scan Again"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(app.isGlobalScanning)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach([ModuleID.health, .optimize, .security, .disk, .maintenance, .uninstaller, .updater, .privacy, .extensions, .loginItems, .power, .organizer, .permanentDelete], id: \.self) { module in
                    ModuleStatusCard(module: module, summary: app.summary(for: module)) {
                        app.select(module)
                    }
                }
            }
        }
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle(title: L("History"), subtitle: nil)
                Spacer()
                Picker("", selection: $historyMode) {
                    ForEach(HistoryMode.allCases) { mode in Text(mode.title).tag(mode) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 150)
                if historyMode == .cleanup, !app.history.events.isEmpty {
                    Button(L("Export CSV…")) { exportCleanupHistory() }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                    Button(L("Clear")) { showClearHistory = true }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                }
            }
            if historyMode == .cleanup {
                if app.history.events.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("No cleanup history yet")).font(.system(size: 13, weight: .semibold))
                        Text(L("Completed cleanups and removals appear here.")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    let recent = Array(app.history.events.prefix(8))
                    VStack(spacing: 0) {
                        ForEach(Array(recent.enumerated()), id: \.element.id) { index, event in
                            HStack(spacing: 10) {
                                IconTile(symbol: event.module.symbol, tint: event.module.tint, size: 28)
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(event.displayAction).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Text("\(event.module.title) · \(Fmt.dateTime(event.date))")
                                        .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 1.5) {
                                    if event.bytes > 0 {
                                        Text(Fmt.bytes(event.bytes)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    }
                                    Text(event.displayOutcome).font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 6)
                            if index < recent.count - 1 {
                                Divider().opacity(0.32)
                            }
                        }
                    }
                }
            } else {
                if health.activity.samples.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("No activity readings yet")).font(.system(size: 13, weight: .semibold))
                        Text(L("Mac Health keeps one numeric reading per minute while Purr is open.")).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    let samples = health.activity.latest(8)
                    VStack(spacing: 0) {
                        ForEach(Array(samples.enumerated()), id: \.element.id) { index, sample in
                            HStack(spacing: 10) {
                                IconTile(symbol: "waveform.path.ecg", tint: Palette.blue, size: 28)
                                VStack(alignment: .leading, spacing: 1.5) {
                                    let summary = sample.gpuPercent.map { gpu in
                                        L("CPU %@ · GPU %@ · Memory %@", String(format: "%.0f%%", sample.cpuPercent), String(format: "%.0f%%", gpu), Fmt.bytes(Int64(sample.memoryUsedBytes)))
                                    } ?? L("CPU %@ · Memory %@", String(format: "%.0f%%", sample.cpuPercent), Fmt.bytes(Int64(sample.memoryUsedBytes)))
                                    Text(summary)
                                        .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                    Text(Fmt.dateTime(sample.date)).font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 1.5) {
                                    Text(Fmt.bytes(sample.diskFreeBytes)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    Text(L("free")).font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 6)
                            if index < samples.count - 1 {
                                Divider().opacity(0.32)
                            }
                        }
                    }
                    SectionNavButton(title: L("Open Activity History")) {
                        app.select(.health)
                        health.page = .activity
                    }
                }
            }
        }
        .card(padding: 16, radius: 16)
    }

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: L("Quick actions"), subtitle: nil)
                .padding(.bottom, 2)
            VStack(spacing: 2) {
                QuickActionRow(
                    icon: "speedometer",
                    tint: ModuleID.optimize.tint,
                    title: L("Speed up & optimize"),
                    detail: app.optimize.snapshot.map { $0.attentionCount == 0 ? L("All clear") : L("%d to review", $0.attentionCount) } ?? L("Check slowdowns and free resources")
                ) { app.select(.optimize) }
                QuickActionRow(
                    icon: "waveform.path.ecg",
                    tint: ModuleID.health.tint,
                    title: L("Open Mac Health"),
                    detail: health.statusHeadline
                ) { app.select(.health) }
                QuickActionRow(
                    icon: "arrow.triangle.2.circlepath",
                    tint: ModuleID.updater.tint,
                    title: L("Check app updates"),
                    detail: app.updater.updatesBreakdownNote
                ) { app.select(.updater) }
                QuickActionRow(
                    icon: "internaldrive.fill",
                    tint: ModuleID.disk.tint,
                    title: L("Open Disk Cleanup"),
                    detail: L("Caches, logs and Trash")
                ) { app.select(.disk) }
                QuickActionRow(
                    icon: "trash.fill",
                    tint: Palette.amber,
                    title: L("Review Trash"),
                    detail: app.trashBytesLive.map(Fmt.bytes) ?? L("Not scanned yet")
                ) {
                    if app.disk.mode != .cleanup { app.disk.switchToCleanup() }
                    app.select(.disk)
                }
                QuickActionRow(
                    icon: "person.badge.key.fill",
                    tint: ModuleID.loginItems.tint,
                    title: L("Check login items"),
                    detail: app.loginItems.lastScan == nil ? L("Not scanned yet") : Fmt.items(app.loginItems.records.count)
                ) { app.select(.loginItems) }
                QuickActionRow(
                    icon: "folder.badge.gearshape",
                    tint: ModuleID.organizer.tint,
                    title: L("Organize a folder"),
                    detail: L("Offline rules, opt-in AI & Undo")
                ) { app.select(.organizer) }
                QuickActionRow(
                    icon: "xmark.bin.fill",
                    tint: ModuleID.permanentDelete.tint,
                    title: L("Permanent delete a file"),
                    detail: L("A separate, deliberate erase.")
                ) { app.select(.permanentDelete) }
            }
        }
        .card(padding: 16, radius: 16)
    }
}

/// Observes `SecurityModel` directly so reading progress, phase and check values
/// refresh without redrawing the rest of Overview for every live socket update.
private struct SecurityOverviewStrip: View {
    @ObservedObject var security: SecurityModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let snapshot = security.snapshot
        let reading = security.isReading
        let attention = !reading && (snapshot?.attentionCount ?? 0) > 0
        let unreadable = !reading && !attention && (snapshot?.unknownCount ?? 0) > 0

        HStack(spacing: 10) {
            IconTile(
                symbol: reading ? "shield.lefthalf.filled"
                    : (attention ? "exclamationmark.shield.fill"
                    : (unreadable ? "questionmark.circle.fill"
                    : (snapshot == nil ? "shield" : "checkmark.shield.fill"))),
                tint: reading ? Palette.blue
                    : (attention ? Palette.amber
                    : (unreadable ? Palette.blue
                    : (snapshot == nil ? Color.secondary : Palette.green))),
                size: 28
            )
            VStack(alignment: .leading, spacing: 1.5) {
                Text(L("Security check-up"))
                    .font(.system(size: 12, weight: .semibold))
                status(snapshot: snapshot, reading: reading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if reading {
                HStack(spacing: 7) {
                    let fraction = max(0.02, min(0.99, security.progress))
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .tint(Palette.accent)
                        .frame(width: 120)
                    Text(Fmt.percent(fraction))
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 34, alignment: .trailing)
                }
            } else if let snapshot {
                if attention || unreadable {
                    Button(L("Review Security")) { app.select(.security) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                } else {
                    HStack(spacing: 0) {
                        securityMini(snapshot, id: "firewall", label: L("Firewall"))
                        Divider().frame(height: 24).opacity(0.45)
                        securityMini(snapshot, id: "filevault", label: L("FileVault"))
                        Divider().frame(height: 24).opacity(0.45)
                        securityMini(snapshot, id: "gatekeeper", label: L("Gatekeeper"))
                    }
                    Button(L("Open Security")) { app.select(.security) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else {
                Button(L("Check Now")) {
                    Task { await security.refresh() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(attention ? Palette.amber.opacity(scheme == .dark ? 0.10 : 0.08) : Palette.card(scheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            attention ? Palette.amber.opacity(scheme == .dark ? 0.32 : 0.30) : Palette.stroke(scheme),
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.18 : 0.045), radius: 12, y: 4)
        )
    }

    @ViewBuilder
    private func status(snapshot: SecuritySnapshot?, reading: Bool) -> some View {
        if reading {
            Text(security.phase.isEmpty ? L("Checking…") : security.phase)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if let snapshot {
            if snapshot.attentionCount > 0 || snapshot.unknownCount > 0 {
                HStack(spacing: 5) {
                    Text(snapshot.checkupSummary)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !snapshot.checkupDetail.isEmpty {
                        Text("· \(snapshot.checkupDetail)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            } else {
                Text(snapshot.checkupSummary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else {
            Text(L("Not checked yet"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func securityMini(_ snapshot: SecuritySnapshot, id: String, label: String) -> some View {
        let check = snapshot.checks.first { $0.id == id }
        let dotTint: Color = check?.status == .good ? Palette.green : (check?.status == .attention ? Palette.amber : Color.secondary)
        return HStack(spacing: 6) {
            Circle().fill(dotTint).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
                Text(check?.value ?? "—")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .frame(minWidth: 78, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct QuickActionRow: View {
    var icon: String
    var tint: Color
    var title: String
    var detail: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconTile(symbol: icon, tint: tint, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.primary).lineLimit(1)
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(hovering ? tint : Color.secondary.opacity(0.45))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.045) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct DiskGauge: View {
    var volume: VolumeInfo?
    @Environment(\.colorScheme) private var scheme

    private var fraction: Double {
        min(1, max(0, volume?.usedFraction ?? 0))
    }

    private var ringColors: [Color] {
        if fraction >= 0.92 {
            return [Palette.coral, Palette.amber, Palette.coral]
        } else if fraction >= 0.80 {
            return [Palette.amber, Palette.coral.opacity(0.85), Palette.amber]
        }
        return [Palette.accent, Palette.accentBright, Palette.blue, Palette.accent]
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(scheme == .dark ? 0.09 : 0.07), lineWidth: 12)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(
                    AngularGradient(colors: ringColors, center: .center),
                    style: StrokeStyle(lineWidth: 12, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.45), value: fraction)
            VStack(spacing: 1.5) {
                Text(volume.map { Fmt.percent($0.usedFraction) } ?? "—")
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(L("used space"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(6)
    }
}

struct ModuleStatusCard: View {
    var module: ModuleID
    var summary: ModuleSummary
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var tint: Color { module.tint }
    private var isAttentionModule: Bool { [.health, .optimize, .security].contains(module) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                IconTile(symbol: module.symbol, tint: tint, size: 36)
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(module.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                    if let note = summary.note {
                        Text(note).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if module == .power {
                        Text(L("Read-only, no changes")).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                    } else if summary.bytes > 0 {
                        Text(Fmt.bytes(summary.bytes)).font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Text(Fmt.items(summary.itemCount)).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    if summary.itemCount > 0 {
                        let badgeTint = isAttentionModule ? Palette.amber : tint
                        Text("\(summary.itemCount)")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(badgeTint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(badgeTint.opacity(scheme == .dark ? 0.18 : 0.12)))
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(hovering ? tint : Color.secondary.opacity(0.45))
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(hovering ? Palette.cardHover(scheme) : Palette.card(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(hovering ? tint.opacity(0.42) : Palette.stroke(scheme), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(hovering ? (scheme == .dark ? 0.24 : 0.065) : (scheme == .dark ? 0.14 : 0.03)), radius: hovering ? 10 : 6, y: hovering ? 4 : 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct GlobalSearchResults: View {
    @EnvironmentObject private var app: AppModel
    var query: String

    private struct Hit: Identifiable {
        var id: String
        var module: ModuleID
        var item: ScanItem?
        var name: String
        var detail: String
        var size: Int64?
        var updaterMode: UpdaterModel.Mode? = nil
    }

    private var hits: [Hit] {
        var results: [Hit] = []
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        for item in app.disk.items where matches(item, q) {
            results.append(Hit(id: "disk|\(item.id)", module: .disk, item: item, name: item.name, detail: item.displayPath, size: item.size))
        }
        for item in app.maintenance.items where matches(item, q) {
            results.append(Hit(id: "maint|\(item.id)", module: .maintenance, item: item, name: item.name, detail: item.displayPath, size: item.size))
        }
        for item in app.privacy.items where matches(item, q) {
            results.append(Hit(id: "privacy|\(item.id)", module: .privacy, item: item, name: item.name, detail: item.displayPath, size: item.size))
        }
        for appRecord in app.uninstaller.apps where appRecord.name.localizedCaseInsensitiveContains(q) || appRecord.bundleID.localizedCaseInsensitiveContains(q) {
            results.append(Hit(id: "app|\(appRecord.id)", module: .uninstaller, item: nil, name: appRecord.name, detail: appRecord.bundleID, size: appRecord.size))
        }
        for record in app.extensions.records where record.name.localizedCaseInsensitiveContains(q) || record.host.localizedCaseInsensitiveContains(q) {
            results.append(Hit(id: "ext|\(record.id)", module: .extensions, item: nil, name: record.name, detail: "\(record.host) · \(record.version)", size: nil))
        }
        for record in app.loginItems.records where record.name.localizedCaseInsensitiveContains(q) || record.publisher.localizedCaseInsensitiveContains(q) {
            results.append(Hit(id: "login|\(record.id)", module: .loginItems, item: nil, name: record.name, detail: record.publisher, size: nil))
        }
        for record in app.updater.records where record.appName.localizedCaseInsensitiveContains(q) || record.bundleID.localizedCaseInsensitiveContains(q) || (record.latestVersion?.localizedCaseInsensitiveContains(q) ?? false) {
            let detail = record.latestVersion.map { "\(record.bundleID) · \($0)" } ?? record.bundleID
            results.append(Hit(id: "updater|\(record.id)", module: .updater, item: nil, name: record.appName, detail: detail, size: record.updateSize, updaterMode: .apps))
        }
        for pkg in app.updater.brewPackages where pkg.matchesSearch(q) {
            results.append(Hit(id: "brew|\(pkg.id)", module: .updater, item: nil, name: pkg.title, detail: "Homebrew \(pkg.kind.shortTitle) · \(pkg.versionDisplay)", size: nil, updaterMode: .homebrew))
        }
        for tool in app.updater.cliTools where tool.matchesSearch(q) {
            results.append(Hit(id: "cli|\(tool.id)", module: .updater, item: nil, name: tool.name, detail: "\(tool.source.title) · \(tool.versionDisplay)", size: nil, updaterMode: .cliTools))
        }
        for check in app.optimize.snapshot?.checks ?? [] where check.title.localizedCaseInsensitiveContains(q) || check.detail.localizedCaseInsensitiveContains(q) || check.value.localizedCaseInsensitiveContains(q) {
            results.append(Hit(id: "optcheck|\(check.id)", module: .optimize, item: nil, name: check.title, detail: "\(check.value) · \(check.detail)", size: nil))
        }
        for check in app.security.snapshot?.checks ?? [] where check.title.localizedCaseInsensitiveContains(q) || check.detail.localizedCaseInsensitiveContains(q) || check.value.localizedCaseInsensitiveContains(q) {
            results.append(Hit(id: "seccheck|\(check.id)", module: .security, item: nil, name: check.title, detail: "\(check.value) · \(check.detail)", size: nil))
        }
        for socket in app.security.snapshot?.listeners ?? [] where socket.matches(q) {
            results.append(Hit(id: "seclist|\(socket.id)", module: .security, item: nil, name: socket.processName, detail: "\(socket.boundTo):\(socket.localPort) · \(socket.exposure.title)", size: nil))
        }
        for socket in app.security.snapshot?.connections ?? [] where socket.matches(q) {
            results.append(Hit(id: "secconn|\(socket.id)", module: .security, item: nil, name: socket.processName, detail: "\(socket.remoteAddress):\(socket.remotePort)", size: nil))
        }
        return results
    }

    private func matches(_ item: ScanItem, _ q: String) -> Bool {
        item.name.localizedCaseInsensitiveContains(q) || item.path.localizedCaseInsensitiveContains(q) || item.category.title.localizedCaseInsensitiveContains(q)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Search all results")).font(.system(size: 25, weight: .bold, design: .rounded))
                    Text(Fmt.items(hits.count)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Clear")) { app.searchText = "" }.buttonStyle(.borderless)
            }
            if hits.isEmpty {
                EmptyStateView(icon: "magnifyingglass", title: L("No results"), message: L("Try a different search."))
                    .frame(height: 320)
            } else {
                let shownHits = Array(hits.prefix(80))
                VStack(spacing: 0) {
                    ForEach(Array(shownHits.enumerated()), id: \.element.id) { index, hit in
                        Button {
                            let savedQuery = app.searchText
                            if let mode = hit.updaterMode {
                                app.updater.selectMode(mode)
                            }
                            app.select(hit.module)
                            if ![ModuleID.health, .power, .permanentDelete].contains(hit.module) {
                                app.searchText = savedQuery
                            }
                        } label: {
                            HStack(spacing: 10) {
                                IconTile(symbol: hit.module.symbol, tint: hit.module.tint, size: 28)
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(hit.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.primary).lineLimit(1)
                                    Text(hit.detail).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Pill(text: hit.module.title, tint: hit.module.tint)
                                if let size = hit.size {
                                    Text(Fmt.bytes(size)).font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Image(systemName: "arrow.up.forward").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 7)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < shownHits.count - 1 {
                            Divider().opacity(0.32)
                        }
                    }
                    if hits.count > 80 {
                        Text("+ \(hits.count - 80)").font(.system(size: 10.5)).foregroundStyle(.secondary).padding(.top, 6)
                    }
                }
                .card(padding: 14, radius: 14)
            }
        }
        .padding(.top, 4)
    }
}
