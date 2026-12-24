import SwiftUI
import AppKit

struct OptimizeView: View {
    @ObservedObject var model: OptimizeModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailItem: ScanItem?
    @State private var showSkipped = false
    @State private var showAllApps = false
    @State private var showAllCleanup = false

    private var query: String { app.searchText }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.top, 20)
                .padding(.bottom, 12)

            if !model.isScanning, let entry = model.snapshot?.firstUnreadable {
                PartialScanBanner(entry: entry) { model.startScan() }
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.bottom, 10)
            }

            if model.isScanning {
                ScanProgressBar(progress: model.progress, phase: model.phase) { model.cancel() }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 10)
            }

            if let snapshot = model.snapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        summary(snapshot)
                        if snapshot.attentionCount > 0 {
                            BannerView(
                                icon: "speedometer",
                                title: snapshot.attentionCount == 1
                                    ? L("1 performance check needs attention")
                                    : L("%d performance checks need attention", snapshot.attentionCount),
                                message: app.settings.autoCleanBrokenStartupAgents
                                    ? L("Broken personal startup agents are cleaned automatically. Review the other findings and tick only what you want Purr to apply.")
                                    : L("Review the findings below and tick only the optimizations you want Purr to apply. Selections always start empty."),
                                tint: Palette.amber
                            )
                        }
                        checksCard(snapshot)
                        heavyAppsCard(snapshot)
                        startupAgentsCard(snapshot)
                        cleanupCard(snapshot)
                        systemTasksCard(snapshot)
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(snapshot.notes, id: \.self) { note in
                                InfoNote(icon: "info.circle", title: "", message: note)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .padding(.bottom, 24)
                    .contentColumn()
                }
            } else if !model.isScanning {
                EmptyStateView(
                    icon: "speedometer",
                    title: L("Check what is slowing your Mac down."),
                    message: app.settings.autoCleanBrokenStartupAgents
                        ? L("Check memory pressure, CPU and thermals, Low Power Mode, disk headroom, startup agents and caches. Broken personal startup agents are cleaned automatically; everything else waits for your confirmation.")
                        : L("Read-only check across memory pressure, CPU and thermals, Low Power Mode, disk headroom, startup agents and caches. Nothing changes until you confirm."),
                    actionTitle: L("Check performance"),
                    action: { model.startScan() }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.snapshot != nil {
                bottomBar
            }
        }
        .sheet(item: $model.pendingPlan) { plan in
            OptimizeConfirmationSheet(plan: plan) {
                model.performConfirmed(plan)
            } onCancel: {
                model.pendingPlan = nil
            }
        }
        .sheet(item: $model.outcome) { outcome in
            OptimizeOutcomeSheet(outcome: outcome)
        }
        .sheet(item: $detailItem) { item in
            ItemDetailView(item: item)
        }
        .sheet(isPresented: $showSkipped) {
            SkippedSheet(skipped: model.snapshot?.skipped ?? [])
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(text: toast).padding(.bottom, 70)
            }
        }
        .task {
            if model.snapshot == nil && !model.isScanning {
                await model.runScan()
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        ModuleHeader(
            module: .optimize,
            title: L("Speed Up & Optimize"),
            message: L("Check bottlenecks on this Mac, quit heavy background apps, disable unneeded user startup agents, move safe caches to the Trash, and refresh user caches — without an administrator password.")
        ) {
            if model.snapshot != nil, !model.selectableCleanupItems(query: query).isEmpty {
                let allSelected = model.allCleanupSelected(query: query)
                Button {
                    if allSelected {
                        model.deselectVisibleCleanup(query: query)
                    } else {
                        model.selectSafeCleanup(query: query)
                    }
                } label: {
                    Label(allSelected ? L("Deselect Safe Cleanup") : L("Select Safe Cleanup"),
                          systemImage: allSelected ? "xmark.circle" : "checkmark.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(model.isScanning || model.isWorking)
                .help(L("Selects every matching safe cache, old log and broken startup file for the Trash. Each section also has its own Select All."))
            }
            Button {
                model.startScan()
            } label: {
                Label(model.snapshot == nil ? L("Check") : L("Check Again"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
            .controlSize(.large)
            .disabled(model.isScanning || model.isWorking)
        }
    }

    // MARK: - Summary

    private func summary(_ snapshot: OptimizeSnapshot) -> some View {
        let memoryValue: String = {
            guard let mem = snapshot.healthReading?.memory, mem.totalBytes > 0 else { return "—" }
            return "\(HealthFormat.percent(mem.usedFraction)) · \(mem.pressure.title)"
        }()
        let memoryTint: Color = {
            guard let mem = snapshot.healthReading?.memory else { return .secondary }
            switch mem.pressure {
            case .critical: return Palette.coral
            case .warning: return Palette.amber
            case .normal: return Palette.green
            case .unknown: return Palette.violet
            }
        }()
        let diskValue = snapshot.healthReading?.rootVolume.map { Fmt.bytes($0.availableBytes) }
            ?? app.diskUsage.map { Fmt.bytes($0.available) }
            ?? "—"

        return SummaryCard(
            label: L("Performance"),
            value: snapshot.attentionCount == 0 ? L("All clear") : L("%d to review", snapshot.attentionCount),
            caption: L("%d of %d checks look good", snapshot.goodCount, snapshot.evaluatedCount),
            facts: [
                SummaryFact(icon: "memorychip", label: L("Memory"), value: memoryValue, tint: memoryTint, action: { model.open(.healthMemory, app: app) }),
                SummaryFact(icon: "internaldrive", label: L("Disk free"), value: diskValue, tint: Palette.accent, action: { model.open(.healthDisk, app: app) }),
                SummaryFact(icon: "person.badge.key", label: L("Startup agents"), value: "\(snapshot.startupAgents.count)", tint: Palette.blue, action: { model.open(.loginItems, app: app) }),
                SummaryFact(icon: "shippingbox", label: L("Safe cleanup"), value: Fmt.bytes(snapshot.reclaimableBytes), tint: Palette.violet, action: { model.open(.diskCleanup, app: app) })
            ]
        )
    }

    // MARK: - Diagnostic checks

    private func checksCard(_ snapshot: OptimizeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(
                title: L("Performance checks"),
                subtitle: L("Honest diagnostics from this Mac. System-level settings open directly in System Settings.")
            )
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(snapshot.checks) { check in
                    checkRow(check)
                }
            }
        }
        .card(padding: 18, radius: 16)
    }

    private func checkRow(_ check: OptimizeCheck) -> some View {
        let color = tint(check.status)
        let textColor = check.status == .attention ? Palette.amberText(scheme) : color
        let emphasized = check.status == .attention || check.status == .critical
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol(check.status))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(check.title)
                        .font(.system(size: 12, weight: .semibold))
                        .layoutPriority(1)
                    Spacer(minLength: 6)
                    Text(check.value)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(emphasized ? textColor : .secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
                Text(check.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                HStack {
                    if let route = check.route {
                        InlineNavLink(title: route.title, external: route.isExternal) {
                            model.open(route, app: app)
                        }
                    }
                    Spacer(minLength: 4)
                    ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11) {
                        app.explainOptimizeCheckWithAI(check)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(color.opacity(emphasized ? 0.09 : 0.045)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(color.opacity(emphasized ? 0.28 : 0.10), lineWidth: 1))
    }

    // MARK: - Section 1: Heavy & background apps

    private func heavyAppsCard(_ snapshot: OptimizeSnapshot) -> some View {
        let apps = model.filteredApps(from: snapshot.heavyApps, query: query)
        let displayed = showAllApps ? apps : Array(apps.prefix(8))
        let selectableApps = model.selectableApps(query: query)
        let allAppsSelected = model.allAppsSelected(query: query)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                SectionTitle(
                    title: L("Heavy & background apps"),
                    subtitle: L("Quit apps you are not using to free memory and processor time right away.")
                )
                Spacer()
                HStack(spacing: 6) {
                    if !selectableApps.isEmpty {
                        Button(allAppsSelected ? L("Deselect All") : L("Select All")) {
                            if allAppsSelected {
                                model.deselectVisibleApps(query: query)
                            } else {
                                model.selectAllApps(query: query)
                            }
                        }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.isScanning || model.isWorking)
                            .help(allAppsSelected
                                  ? L("Deselect all matching apps Purr can quit")
                                  : L("Select all matching apps Purr can quit, including the frontmost app"))
                    }
                    SectionNavButton(title: L("Activity Monitor"), external: true) {
                        model.open(.activityMonitor, app: app)
                    }
                }
            }
            if apps.isEmpty {
                emptyRow(query.isEmpty ? L("No running apps can be quit here right now.") : L("No results match the search."))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayed.enumerated()), id: \.element.id) { index, process in
                        OptimizeAppRow(
                            process: process,
                            selected: model.selectedAppPIDs.contains(process.pid),
                            onToggle: { model.toggleApp(process) }
                        )
                        if index < displayed.count - 1 {
                            Divider().opacity(0.32)
                        }
                    }
                }
                if apps.count > 8 {
                    Button(showAllApps ? L("Show fewer") : L("Show all %d apps", apps.count)) {
                        withAnimation(.easeOut(duration: 0.16)) { showAllApps.toggle() }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
                }
            }
            InfoNote(
                icon: "exclamationmark.circle",
                title: L("Save unsaved work first."),
                message: L("Purr asks selected apps to quit normally and rechecks each process identity before acting. Finder, Dock and Purr are never listed."),
                tint: Palette.amber
            )
        }
        .card(padding: 18, radius: 16)
    }

    // MARK: - Section 2: Startup agents

    private func startupAgentsCard(_ snapshot: OptimizeSnapshot) -> some View {
        let agents = model.filteredAgents(from: snapshot.startupAgents, query: query)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                SectionTitle(
                    title: L("Startup agents"),
                    subtitle: L("Personal LaunchAgents enabled at login. Disabling them is reversible anytime in Login Items.")
                )
                Spacer()
                HStack(spacing: 6) {
                    let selectableAgents = model.selectableAgents(query: query)
                    if !selectableAgents.isEmpty {
                        let allAgentsSelected = model.allAgentsSelected(query: query)
                        Button(allAgentsSelected ? L("Deselect All") : L("Select All")) {
                            if allAgentsSelected {
                                model.deselectVisibleAgents(query: query)
                            } else {
                                model.selectAllAgents(query: query)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isScanning || model.isWorking)
                        .help(allAgentsSelected
                              ? L("Deselect all matching startup agents")
                              : L("Select all matching startup agents"))
                    }
                    SectionNavButton(title: L("Open Login Items & Extensions"), external: true) {
                        model.open(.loginItemsSettings, app: app)
                    }
                }
            }
            if agents.isEmpty {
                emptyRow(query.isEmpty
                    ? L("No enabled personal LaunchAgents were found. System-managed login items can still be reviewed in System Settings.")
                    : L("No results match the search."))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(agents.enumerated()), id: \.element.id) { index, record in
                        OptimizeAgentRow(
                            record: record,
                            selected: model.selectedAgentIDs.contains(record.id),
                            onToggle: { model.toggleAgent(record) }
                        )
                        if index < agents.count - 1 {
                            Divider().opacity(0.32)
                        }
                    }
                }
            }
        }
        .card(padding: 18, radius: 16)
    }

    // MARK: - Section 3: Caches, logs & broken startup files

    private func cleanupCard(_ snapshot: OptimizeSnapshot) -> some View {
        let items = model.filteredCleanupItems(from: snapshot.cleanupItems, query: query)
        let displayed = showAllCleanup ? items : Array(items.prefix(10))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                SectionTitle(
                    title: L("Caches, logs & broken startup files"),
                    subtitle: L("Safe items that move to the Trash to reclaim disk space and stop broken startup loops.")
                )
                Spacer()
                HStack(spacing: 6) {
                    if !snapshot.skipped.isEmpty {
                        Button { showSkipped = true } label: {
                            Label(L("Skipped") + " \(snapshot.skipped.count)", systemImage: "minus.circle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    let selectableCleanup = model.selectableCleanupItems(query: query)
                    if !selectableCleanup.isEmpty {
                        let allCleanupSelected = model.allCleanupSelected(query: query)
                        Button(allCleanupSelected ? L("Deselect All") : L("Select All")) {
                            if allCleanupSelected {
                                model.deselectVisibleCleanup(query: query)
                            } else {
                                model.selectSafeCleanup(query: query)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isScanning || model.isWorking)
                        .help(allCleanupSelected
                              ? L("Deselect all matching safe cleanup items")
                              : L("Select all matching safe cleanup items, including items behind Show all"))
                    }
                    SectionNavButton(title: L("Disk Cleanup")) {
                        model.open(.diskCleanup, app: app)
                    }
                }
            }
            if items.isEmpty {
                emptyRow(query.isEmpty ? L("No safe caches or broken startup files were found.") : L("No results match the search."))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayed.enumerated()), id: \.element.id) { index, item in
                        ScanItemRow(
                            item: item,
                            selected: model.selectedCleanupIDs.contains(item.id),
                            selectable: !item.isInformational && !item.isProtected,
                            showLocation: true,
                            onToggle: { model.toggleCleanupItem(item) },
                            onReveal: { FileSafety.revealInFinder(item.url) },
                            onInfo: { detailItem = item },
                            onIgnore: { app.ignore(item) }
                        )
                        if index < displayed.count - 1 {
                            Divider().opacity(0.32)
                        }
                    }
                }
                if items.count > 10 {
                    Button(showAllCleanup ? L("Show fewer") : L("Show all %d items", items.count)) {
                        withAnimation(.easeOut(duration: 0.16)) { showAllCleanup.toggle() }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .medium))
                }
            }
            if snapshot.trashBytes > 0 {
                HStack(spacing: 10) {
                    IconTile(symbol: "trash.fill", tint: Palette.amber, size: 26)
                    Text(snapshot.trashCount == 1
                        ? L("Trash holds %@ (1 item). Emptying the Trash stays a separate confirmed action in Disk Cleanup.", Fmt.bytes(snapshot.trashBytes))
                        : L("Trash holds %@ (%d items). Emptying the Trash stays a separate confirmed action in Disk Cleanup.", Fmt.bytes(snapshot.trashBytes), snapshot.trashCount))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("Review Trash")) { model.open(.diskCleanup, app: app) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(11)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.amber.opacity(scheme == .dark ? 0.12 : 0.08)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Palette.amber.opacity(0.22), lineWidth: 1))
            }
        }
        .card(padding: 18, radius: 16)
    }

    // MARK: - Section 4: Safe user cache resets

    private func systemTasksCard(_ snapshot: OptimizeSnapshot) -> some View {
        let tasks = model.filteredTasks(from: snapshot.systemTasks, query: query)
        let allTasksSelected = model.allTasksSelected(query: query)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                SectionTitle(
                    title: L("Quick user cache resets"),
                    subtitle: L("Optional macOS user-level maintenance tools. No administrator password is used and no personal files are touched.")
                )
                Spacer()
                if !tasks.isEmpty {
                    Button(allTasksSelected ? L("Deselect All") : L("Select All")) {
                        if allTasksSelected {
                            model.deselectVisibleTasks(query: query)
                        } else {
                            model.selectAllTasks(query: query)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isScanning || model.isWorking)
                    .help(allTasksSelected
                          ? L("Deselect all matching cache resets")
                          : L("Select all matching cache resets"))
                }
            }
            if tasks.isEmpty {
                emptyRow(query.isEmpty
                    ? L("No optional user cache resets are available.")
                    : L("No results match the search."))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                        OptimizeTaskRow(
                            task: task,
                            selected: model.selectedTaskIDs.contains(task.id),
                            onToggle: { model.toggleTask(task) }
                        )
                        if index < tasks.count - 1 {
                            Divider().opacity(0.32)
                        }
                    }
                }
            }
        }
        .card(padding: 18, radius: 16)
    }

    // MARK: - Sticky bottom bar

    private var bottomBar: some View {
        HStack(spacing: 12) {
            if model.isWorking {
                ProgressView().controlSize(.small)
                Text(L("Applying selected optimizations…"))
                    .font(.system(size: 12, weight: .medium))
            } else {
                HStack(spacing: 7) {
                    Image(systemName: model.selectedCount > 0 ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(model.selectedCount > 0 ? Palette.accent : .secondary)
                    Text(selectionSummaryText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(model.selectedCount > 0 ? .primary : .secondary)
                        .monospacedDigit()
                }
                if model.selectedCount > 0 {
                    Button(L("Clear")) { model.deselectAll() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            Spacer()
            Button {
                model.requestOptimize()
            } label: {
                Label(L("Optimize Selected…"), systemImage: "bolt.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
            .controlSize(.large)
            .disabled(model.selectedCount == 0 || model.isWorking || model.isScanning)
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .padding(.vertical, 11)
        .contentColumn()
        .bottomBarSurface()
    }

    private var selectionSummaryText: String {
        guard model.selectedCount > 0 else { return L("Nothing selected") }
        var details: [String] = []
        if model.selectedAppMemoryBytes > 0 {
            details.append(L("%@ apps", Fmt.bytes(Int64(model.selectedAppMemoryBytes))))
        }
        if model.selectedCleanupBytes > 0 {
            details.append(L("%@ cleanup", Fmt.bytes(model.selectedCleanupBytes)))
        }
        if details.isEmpty {
            return model.selectedCount == 1
                ? L("1 optimization selected")
                : L("%d optimizations selected", model.selectedCount)
        }
        return L("%d selected · %@", model.selectedCount, details.joined(separator: " · "))
    }

    // MARK: - Helpers

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }

    private func symbol(_ status: OptimizeStatus) -> String {
        switch status {
        case .good: return "checkmark.circle.fill"
        case .attention: return "exclamationmark.triangle.fill"
        case .critical: return "exclamationmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func tint(_ status: OptimizeStatus) -> Color {
        switch status {
        case .good: return Palette.green
        case .attention: return Palette.amber
        case .critical: return Palette.coral
        case .info: return Palette.blue
        }
    }
}

// MARK: - Interactive Rows

private struct OptimizeAppRow: View {
    var process: ProcessReading
    var selected: Bool
    var onToggle: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 11) {
                CheckCircle(selected: selected, enabled: process.canManage && !process.isOwnProcess)
                appIcon
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(process.displayName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if process.isFrontmost {
                            Pill(text: L("Frontmost"), tint: Palette.blue)
                        }
                        if process.stillLaunching {
                            Pill(text: L("Still launching"), tint: Palette.coral)
                        }
                        if process.cpuPercent >= OptimizeScanner.heavyAppCPUThreshold {
                            Pill(text: L("High CPU"), tint: Palette.amber)
                        }
                        if process.memoryBytes >= OptimizeScanner.heavyAppMemoryThreshold {
                            Pill(text: L("Heavy memory"), tint: Palette.violet)
                        }
                    }
                    if let bundleID = process.bundleID, !bundleID.isEmpty {
                        Text(bundleID)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 16) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(process.memoryText)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                        Text(L("Memory"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minWidth: 68, alignment: .trailing)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(process.cpuText)
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(process.cpuPercent >= OptimizeScanner.heavyAppCPUThreshold ? Palette.amberText(scheme) : .secondary)
                        Text(L("CPU"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(minWidth: 48, alignment: .trailing)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(scheme == .dark ? 0.045 : 0.03) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    @ViewBuilder
    private var appIcon: some View {
        if let app = NSRunningApplication(processIdentifier: process.pid), let icon = app.icon {
            Image(nsImage: icon).resizable().interpolation(.high)
        } else if let path = process.path {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high)
        } else {
            IconTile(symbol: "app.fill", tint: Palette.blue, size: 28)
        }
    }
}

private struct OptimizeAgentRow: View {
    var record: LoginRecord
    var selected: Bool
    var onToggle: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 11) {
            Button(action: onToggle) {
                HStack(spacing: 11) {
                    CheckCircle(selected: selected, enabled: record.manageability == .manageable)
                    IconTile(symbol: "person.badge.key.fill", tint: Palette.accent, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(record.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if record.isLoaded {
                                Pill(text: L("Loaded"), tint: Palette.green)
                            }
                            Pill(text: L("Reversible"), tint: .secondary)
                        }
                        HStack(spacing: 5) {
                            Text(record.publisher).foregroundStyle(.secondary)
                            if let detail = record.detail {
                                Text("·").foregroundStyle(.quaternary)
                                Text(detail).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .font(.system(size: 10.5))
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11.5) {
                AppModel.current?.explainLoginItemWithAI(record)
            }
            .opacity(hovering ? 1 : 0.55)
            if let path = record.path {
                ActionIconButton(symbol: "folder", help: L("Reveal in Finder"), size: 11.5) {
                    FileSafety.revealInFinder(URL(fileURLWithPath: path))
                }
                .opacity(hovering ? 1 : 0.55)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.primary.opacity(scheme == .dark ? 0.045 : 0.03) : Color.clear)
        )
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L("Explain with AI")) { AppModel.current?.explainLoginItemWithAI(record) }
            if let path = record.path {
                Button(L("Reveal in Finder")) { FileSafety.revealInFinder(URL(fileURLWithPath: path)) }
            }
        }
    }
}

private struct OptimizeTaskRow: View {
    var task: OptimizeSystemTask
    var selected: Bool
    var onToggle: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Button(action: onToggle) {
                HStack(alignment: .top, spacing: 11) {
                    CheckCircle(selected: selected)
                        .padding(.top, 3)
                    IconTile(symbol: task.symbol, tint: Palette.accent, size: 28)
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 7) {
                            Text(task.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                            Text(task.commandDisplay)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.065)))
                        }
                        Text(task.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11.5) {
                AppModel.current?.explainOptimizeTaskWithAI(task)
            }
            .opacity(hovering ? 1 : 0.55)
            .padding(.top, 2)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.primary.opacity(scheme == .dark ? 0.045 : 0.03) : Color.clear)
        )
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L("Explain with AI")) { AppModel.current?.explainOptimizeTaskWithAI(task) }
        }
    }
}

// MARK: - Confirmation Sheet

struct OptimizeConfirmationSheet: View {
    var plan: OptimizePlan
    var onConfirm: () -> Void
    var onCancel: () -> Void
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: "speedometer", tint: Palette.accent, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.totalActions == 1 ? L("Apply 1 optimization?") : L("Apply %d optimizations?", plan.totalActions))
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                    Text(L("Review what will change below. Every path and process identity is rechecked immediately before acting."))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if !plan.apps.isEmpty {
                    planRow(
                        icon: "app.badge",
                        tint: Palette.violet,
                        title: plan.apps.count == 1 ? L("Quit 1 running app") : L("Quit %d running apps", plan.apps.count),
                        detail: L("Uses normal quit (%@ currently in memory). Save unsaved work first.", Fmt.bytes(Int64(plan.estimatedAppMemoryBytes)))
                    )
                }
                if !plan.agents.isEmpty {
                    planRow(
                        icon: "person.badge.key",
                        tint: Palette.blue,
                        title: plan.agents.count == 1 ? L("Disable 1 startup agent") : L("Disable %d startup agents", plan.agents.count),
                        detail: L("Stops and disables these personal LaunchAgents. You can turn them back on in Login Items.")
                    )
                }
                if !plan.cleanupItems.isEmpty {
                    planRow(
                        icon: "trash",
                        tint: Palette.accent,
                        title: plan.cleanupItems.count == 1
                            ? L("Move 1 item to the Trash (%@)", Fmt.bytes(plan.estimatedCleanupBytes))
                            : L("Move %d items to the Trash (%@)", plan.cleanupItems.count, Fmt.bytes(plan.estimatedCleanupBytes)),
                        detail: L("Safe caches, old logs and broken startup files move to the Trash so you can put them back.")
                    )
                }
                if !plan.systemTasks.isEmpty {
                    planRow(
                        icon: "arrow.triangle.2.circlepath",
                        tint: Palette.green,
                        title: plan.systemTasks.count == 1 ? L("Run 1 user cache reset") : L("Run %d user cache resets", plan.systemTasks.count),
                        detail: plan.systemTasks.map(\.title).joined(separator: " · ")
                    )
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.035)))

            if plan.includesFrontmostApp {
                BannerView(
                    icon: "exclamationmark.triangle.fill",
                    title: L("Includes the frontmost app"),
                    message: L("Make sure any open documents in your selected apps are saved before continuing."),
                    tint: Palette.amber
                )
            }

            HStack {
                Button(showDetails ? L("Hide item details") : L("Show item details")) {
                    withAnimation(.easeOut(duration: 0.16)) { showDetails.toggle() }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                Spacer()
            }

            if showDetails {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(plan.apps) { app in
                            detailLine(label: L("Quit"), name: app.displayName, meta: app.memoryText)
                        }
                        ForEach(plan.agents) { agent in
                            detailLine(label: L("Disable"), name: agent.name, meta: agent.publisher)
                        }
                        ForEach(plan.cleanupItems.prefix(80)) { item in
                            detailLine(label: L("Trash"), name: item.name, meta: Fmt.bytes(item.size))
                        }
                        if plan.cleanupItems.count > 80 {
                            Text("+ \(plan.cleanupItems.count - 80)").font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        ForEach(plan.systemTasks) { task in
                            detailLine(label: L("Reset"), name: task.title, meta: task.commandDisplay)
                        }
                    }
                }
                .frame(maxHeight: 160)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.03)))
            }

            Divider()
            HStack {
                Button(L("Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(action: onConfirm) {
                    Text(L("Optimize Now"))
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 600)
    }

    private func planRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            IconTile(symbol: icon, tint: tint, size: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold))
                Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func detailLine(label: String, name: String, meta: String) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .frame(width: 54, alignment: .leading)
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
            Spacer()
            Text(meta)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Outcome Sheet

struct OptimizeOutcomeSheet: View {
    var outcome: OptimizeOutcome
    @Environment(\.dismiss) private var dismiss
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(
                    symbol: outcome.failureCount > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    tint: outcome.failureCount > 0 ? Palette.amber : Palette.accent,
                    size: 46
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(outcome.title).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(outcome.message).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                MetricTile(icon: "checkmark.circle", label: L("Completed"), value: "\(outcome.successCount)", tint: Palette.accent)
                MetricTile(icon: "arrow.uturn.left.circle", label: L("Skipped"), value: "\(outcome.skippedCount)", tint: Palette.amber)
                MetricTile(icon: "xmark.octagon", label: L("Failed"), value: "\(outcome.failureCount)", tint: Palette.coral)
                MetricTile(icon: "trash", label: L("Moved to Trash"), value: Fmt.bytes(outcome.bytesTrashed), tint: Palette.blue)
            }

            if outcome.memoryUsedBefore != nil || outcome.freeSpaceBefore != nil {
                VStack(spacing: 8) {
                    if let before = outcome.memoryUsedBefore, let after = outcome.memoryUsedAfter {
                        HStack {
                            Text(L("Memory in use")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Fmt.bytes(Int64(before))) → \(Fmt.bytes(Int64(after)))")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                        }
                    }
                    if let pBefore = outcome.memoryPressureBefore, let pAfter = outcome.memoryPressureAfter {
                        HStack {
                            Text(L("Memory pressure")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(pBefore.title) → \(pAfter.title)")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    if let fBefore = outcome.freeSpaceBefore, let fAfter = outcome.freeSpaceAfter {
                        HStack {
                            Text(L("Actual free space")).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Fmt.bytes(fBefore)) → \(Fmt.bytes(fAfter))")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                        }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.035)))
            }

            if !outcome.results.isEmpty {
                DisclosureGroup(isExpanded: $showAll) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(outcome.results) { result in
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: result.success ? "checkmark.circle" : (result.skipped ? "minus.circle" : "xmark.circle"))
                                        .foregroundStyle(result.success ? Palette.green : (result.skipped ? Palette.amber : Palette.coral))
                                        .font(.system(size: 10))
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(result.name).font(.system(size: 11, weight: .medium)).lineLimit(1)
                                        if let message = result.message {
                                            Text(message).font(.system(size: 10)).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 160)
                } label: {
                    Text(L("Item results") + " · \(outcome.results.count)")
                        .font(.system(size: 11, weight: .semibold))
                }
            }

            Divider()
            HStack {
                Spacer()
                Button(L("Done")) { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620)
    }
}
