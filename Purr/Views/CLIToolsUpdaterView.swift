import SwiftUI
import AppKit

struct CLIToolsUpdaterContentView: View {
    @ObservedObject var model: UpdaterModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailTool: CLIToolRecord?

    private var query: String {
        app.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var availableFilters: [CLIToolFilter] {
        var filters: [CLIToolFilter] = [.all]
        if !model.cliOutdatedTools.isEmpty {
            filters.append(.outdated)
        }
        let managers = Set(model.cliTools.map(\.source))
        if managers.contains(.standalone) { filters.append(.standalone) }
        if managers.contains(.npm) { filters.append(.npm) }
        if managers.contains(.pnpm) { filters.append(.pnpm) }
        if managers.contains(.uv) { filters.append(.uv) }
        if managers.contains(.pipx) { filters.append(.pipx) }
        return filters
    }

    private var filteredTools: [CLIToolRecord] {
        model.cliTools.filter { tool in
            let matchesFilter: Bool
            switch model.cliToolFilter {
            case .all: matchesFilter = true
            case .outdated: matchesFilter = tool.isOutdated
            case .standalone: matchesFilter = tool.source == .standalone
            case .npm: matchesFilter = tool.source == .npm
            case .pnpm: matchesFilter = tool.source == .pnpm
            case .uv: matchesFilter = tool.source == .uv
            case .pipx: matchesFilter = tool.source == .pipx
            }
            return matchesFilter && tool.matchesSearch(query)
        }
    }

    private var visibleOutdated: [CLIToolRecord] {
        filteredTools.filter { $0.isOutdated }
    }

    private var visibleStandalone: [CLIToolRecord] {
        filteredTools.filter { $0.source == .standalone && !$0.isOutdated }
    }

    private var visibleManagedCurrent: [CLIToolRecord] {
        filteredTools.filter { $0.source != .standalone && !$0.isOutdated }
    }

    var body: some View {
        Group {
            if model.cliToolsSnapshot == nil && model.isScanningCLITools {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.large)
                    Text(L("Scanning CLI tools…")).font(.system(size: 12, weight: .medium))
                    Text(model.cliToolsPhase).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.cliTools.isEmpty && !model.isScanningCLITools {
                EmptyStateView(
                    icon: "terminal",
                    title: L("No CLI coding tools detected"),
                    message: L("Purr looks for standalone agents like agy, codex, claude, opencode and global packages from npm, pnpm, uv and pipx."),
                    actionTitle: L("Scan CLI Tools"),
                    action: { model.startCLIToolsScan() }
                )
            } else {
                VStack(spacing: 0) {
                    statsCard
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)

                    filterBar
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if filteredTools.isEmpty {
                                EmptyStateView(
                                    icon: "magnifyingglass",
                                    title: L("No matching CLI tools"),
                                    message: L("Try a different name, package manager, or filter.")
                                )
                                .frame(height: 220)
                            } else {
                                if !visibleOutdated.isEmpty {
                                    let ids = Set(visibleOutdated.map(\.id))
                                    let allSelected = ids.isSubset(of: model.selectedCLIIDs)
                                    HStack {
                                        sectionHeader(L("Updates available"), count: visibleOutdated.count, icon: "arrow.down.circle.fill", tint: Palette.accent)
                                        Button {
                                            if allSelected {
                                                model.deselectVisibleCLI(visibleOutdated)
                                            } else {
                                                model.selectAllCLI(visibleOutdated)
                                            }
                                        } label: {
                                            Label(allSelected ? L("Deselect All") : L("Select All"), systemImage: allSelected ? "xmark.circle" : "checkmark.circle")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                    toolCard(visibleOutdated, showsCheckbox: true)
                                }

                                if !visibleStandalone.isEmpty {
                                    sectionHeader(L("Standalone CLI coding tools"), count: visibleStandalone.count, icon: "terminal.fill", tint: Palette.violet)
                                    toolCard(visibleStandalone, showsCheckbox: true)
                                }

                                if !visibleManagedCurrent.isEmpty {
                                    if !visibleOutdated.isEmpty && model.cliToolFilter == .all && query.isEmpty {
                                        DisclosureGroup {
                                            toolCard(visibleManagedCurrent, showsCheckbox: false)
                                                .padding(.top, 8)
                                        } label: {
                                            sectionHeader(L("Up-to-date global packages"), count: visibleManagedCurrent.count, icon: "checkmark.circle.fill", tint: Palette.green)
                                        }
                                    } else {
                                        sectionHeader(L("Global package manager tools"), count: visibleManagedCurrent.count, icon: "shippingbox.fill", tint: Palette.blue)
                                        toolCard(visibleManagedCurrent, showsCheckbox: false)
                                    }
                                }
                            }

                            HStack(spacing: 6) {
                                Image(systemName: "info.circle").font(.system(size: 10))
                                Text(L("Standalone tools like agy, codex, claude and opencode check for newer versions directly when you click Update. Outdated npm versions are detected automatically."))
                                    .font(.system(size: 10.5))
                            }
                            .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, Layout.horizontalPadding)
                        .padding(.bottom, 16)
                        .contentColumn()
                    }
                }
            }
        }
        .sheet(item: $detailTool) { tool in
            CLIToolDetailSheet(tool: tool, model: model) {
                detailTool = nil
            }
        }
        .alert(
            model.pendingCLIAction?.title ?? L("Update CLI tool?"),
            isPresented: Binding(
                get: { model.pendingCLIAction != nil },
                set: { if !$0 { model.pendingCLIAction = nil } }
            )
        ) {
            Button(L("Cancel"), role: .cancel) { model.pendingCLIAction = nil }
            if let action = model.pendingCLIAction {
                Button(action.confirmButtonTitle, role: action.isDestructive ? .destructive : nil) {
                    model.performCLIAction(action)
                }
            }
        } message: {
            if let action = model.pendingCLIAction {
                Text(action.message)
            }
        }
    }

    private var statsCard: some View {
        let snap = model.cliToolsSnapshot
        let outdated = model.cliOutdatedTools.count
        let standalone = model.cliStandaloneTools.count
        let managed = snap?.managedTools.count ?? 0
        return SummaryCard(
            label: L("Outdated CLI packages"),
            value: "\(outdated)",
            caption: outdated == 0 ? L("No known updates waiting") : L("Ready to update"),
            facts: [
                SummaryFact(icon: "terminal.fill", label: L("Standalone CLI"), value: "\(standalone)", tint: Palette.violet, help: L("agy, codex, claude, opencode and similar tools")),
                SummaryFact(icon: "shippingbox.fill", label: L("Global packages"), value: "\(managed)", tint: Palette.blue, help: L("npm, pnpm, uv and pipx")),
                SummaryFact(icon: "tray.full.fill", label: L("Total detected"), value: "\(model.cliTools.count)", tint: Palette.accent, help: nil),
                SummaryFact(icon: "clock", label: L("Last check"), value: snap.map { Fmt.relativeDate($0.scannedAt) } ?? L("Not checked yet"), tint: Palette.green, help: snap.map { Fmt.dateTime($0.scannedAt) })
            ]
        )
    }

    private func filterCount(for filter: CLIToolFilter) -> Int {
        switch filter {
        case .all: return model.cliTools.count
        case .outdated: return model.cliOutdatedTools.count
        case .standalone: return model.cliTools.filter { $0.source == .standalone }.count
        case .npm: return model.cliTools.filter { $0.source == .npm }.count
        case .pnpm: return model.cliTools.filter { $0.source == .pnpm }.count
        case .uv: return model.cliTools.filter { $0.source == .uv }.count
        case .pipx: return model.cliTools.filter { $0.source == .pipx }.count
        }
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(availableFilters) { filter in
                        let active = model.cliToolFilter == filter
                        Button {
                            model.cliToolFilter = filter
                        } label: {
                            HStack(spacing: 5) {
                                Text(filter.title)
                                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                                Text("\(filterCount(for: filter))")
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .opacity(active ? 0.9 : 0.65)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(Capsule().fill(active ? Palette.accent.opacity(0.16) : Color.primary.opacity(0.05)))
                            .foregroundStyle(active ? Palette.link(scheme) : .secondary)
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                    }
                }
            }
            Spacer(minLength: 8)
            if !model.cliOutdatedTools.isEmpty {
                Button {
                    model.requestCLIAction(.updateTools(model.cliOutdatedTools))
                } label: {
                    Label(L("Update All (%d)", model.cliOutdatedTools.count), systemImage: "arrow.up.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.isCLIBusy || model.isScanningCLITools)
            }
        }
    }

    private func toolCard(_ tools: [CLIToolRecord], showsCheckbox: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(tools.enumerated()), id: \.element.id) { index, tool in
                CLIToolRow(
                    tool: tool,
                    selected: model.selectedCLIIDs.contains(tool.id),
                    showsCheckbox: showsCheckbox,
                    isBusy: model.isCLIBusy,
                    onToggle: { model.toggleCLI(tool) },
                    onUpdate: tool.canUpdate ? { model.requestCLIAction(.updateTools([tool])) } : nil,
                    onUninstall: tool.canUninstall ? { model.requestCLIAction(.uninstallTool(tool)) } : nil,
                    onReveal: { model.revealCLITool(tool) },
                    onCopyCommand: { model.copyBrewCommand(tool.updateCommand) },
                    onInfo: { detailTool = tool }
                )
                if index < tools.count - 1 {
                    Divider().opacity(0.32)
                }
            }
        }
        .card(padding: 10, radius: 14)
    }

    private func sectionHeader(_ title: String, count: Int, icon: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Text("\(count)").font(.system(size: 9.5, weight: .bold).monospacedDigit()).foregroundStyle(tint)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Capsule().fill(tint.opacity(0.12)))
            Spacer()
        }
    }
}

// MARK: - Row

struct CLIToolRow: View {
    var tool: CLIToolRecord
    var selected: Bool
    var showsCheckbox: Bool
    var isBusy: Bool
    var onToggle: () -> Void
    var onUpdate: (() -> Void)?
    var onUninstall: (() -> Void)?
    var onReveal: () -> Void
    var onCopyCommand: () -> Void
    var onInfo: () -> Void
    @State private var hovering = false

    private var tint: Color {
        if tool.isOutdated { return Palette.accent }
        switch tool.source {
        case .standalone: return Palette.violet
        case .npm: return Palette.blue
        case .pnpm: return Palette.amber
        case .uv: return Palette.cyan
        case .pipx: return Palette.green
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if showsCheckbox {
                if tool.canUpdate {
                    Button(action: onToggle) {
                        CheckCircle(selected: selected)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 16, height: 16)
                }
            }

            IconTile(symbol: tool.source.symbol, tint: tint, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(tool.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Pill(text: tool.source.shortTitle, tint: tint)
                    if tool.checksOnlineOnUpdate {
                        Pill(text: L("Self-updating"), tint: .secondary)
                    }
                }
                Text(tool.updateCommand)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Text(tool.versionDisplay)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(tool.isOutdated ? Palette.accent : .secondary)

            if let onUpdate {
                if tool.isOutdated {
                    Button(L("Update"), action: onUpdate)
                        .buttonStyle(.borderedProminent)
                        .tint(Palette.accent)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(isBusy)
                } else if tool.source == .standalone {
                    Button(L("Check & Update"), action: onUpdate)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(isBusy)
                }
            }

            ActionIconButton(symbol: "info.circle", help: L("Show Details"), size: 12, action: onInfo)
                .opacity(hovering ? 1 : 0.55)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.035) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            if let onUpdate {
                Button(tool.isOutdated ? L("Update") : L("Check & Update"), action: onUpdate)
            }
            Button(L("Copy Command"), action: onCopyCommand)
            Button(L("Reveal in Finder"), action: onReveal)
            Button(L("Show Details"), action: onInfo)
            if let onUninstall {
                Divider()
                Button(L("Uninstall…"), role: .destructive, action: onUninstall)
            }
        }
    }
}

// MARK: - Detail Sheet

struct CLIToolDetailSheet: View {
    var tool: CLIToolRecord
    @ObservedObject var model: UpdaterModel
    var onClose: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: tool.source.symbol, tint: tool.isOutdated ? Palette.accent : Palette.violet, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.name).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(tool.identifier).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        MetricTile(icon: "checkmark.circle", label: L("Current version"), value: tool.currentVersion, tint: Palette.blue)
                        MetricTile(icon: "arrow.down.circle", label: L("Latest version"), value: tool.latestVersion ?? "—", tint: tool.isOutdated ? Palette.accent : Palette.green)
                        MetricTile(icon: tool.source.symbol, label: L("Source"), value: tool.source.shortTitle, tint: Palette.violet)
                    }
                    if let desc = tool.description, !desc.isEmpty {
                        detailRow(L("Description"), desc)
                    }
                    detailRow(L("Executable"), tool.executablePath, monospaced: true)
                    detailRow(L("CLI command"), tool.updateCommand, monospaced: true)
                    if let homepage = tool.homepageURL {
                        detailRow(L("Homepage"), homepage.absoluteString, monospaced: true)
                    }
                    if tool.checksOnlineOnUpdate {
                        BannerView(
                            icon: "info.circle.fill",
                            title: L("Self-updating CLI tool"),
                            message: L("This tool does not expose a separate offline check endpoint. Running Update invokes its built-in updater directly without a shell."),
                            tint: Palette.blue
                        )
                    }
                }
                .padding(20)
            }

            Divider()
            HStack(spacing: 8) {
                Menu {
                    Button {
                        model.revealCLITool(tool)
                    } label: {
                        Label(L("Reveal in Finder"), systemImage: "folder")
                    }
                    Button {
                        model.copyBrewCommand(tool.updateCommand)
                    } label: {
                        Label(L("Copy Command"), systemImage: "doc.on.doc")
                    }
                    if let homepage = tool.homepageURL {
                        Button {
                            _ = SystemActions.open(homepage)
                        } label: {
                            Label(L("Open Homepage"), systemImage: "safari")
                        }
                    }
                    if tool.canUninstall {
                        Divider()
                        Button(role: .destructive) {
                            onClose()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                model.requestCLIAction(.uninstallTool(tool))
                            }
                        } label: {
                            Label(L("Uninstall"), systemImage: "trash")
                        }
                    }
                } label: {
                    Label(L("More"), systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer(minLength: 12)

                Button(L("Close"), action: onClose)
                    .buttonStyle(.bordered)
                    .fixedSize()

                if tool.canUpdate {
                    Button(tool.isOutdated ? L("Update") : L("Check & Update")) {
                        onClose()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            model.requestCLIAction(.updateTools([tool]))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .fixedSize()
                    .disabled(model.isCLIBusy)
                }
            }
            .padding(16)
        }
        .background(Palette.background(scheme))
        .frame(width: 660, height: 480)
    }

    private func detailRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            Text(value)
                .font(monospaced ? .system(size: 10.5, design: .monospaced) : .system(size: 11.5))
                .textSelection(.enabled)
        }
    }
}

// MARK: - Overview Strip

struct UpdatesOverviewStrip: View {
    @ObservedObject var updater: UpdaterModel
    var onOpenMode: (UpdaterModel.Mode) -> Void
    @Environment(\.colorScheme) private var scheme

    private var totalUpdates: Int { updater.totalActionableUpdatesCount }
    private var dotColor: Color {
        if !updater.hasAnyUpdateScan { return .secondary }
        return totalUpdates > 0 ? Palette.accent : Palette.green
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(dotColor.opacity(0.22))
                        .frame(width: 16, height: 16)
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(L("Updates")).font(.system(size: 12, weight: .semibold))
                    Text(updater.updatesBreakdownNote)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if updater.hasAnyUpdateScan {
                HStack(spacing: 0) {
                    stripMetric(
                        title: L("Apps"),
                        count: updater.availableRecords.count,
                        tint: updater.availableRecords.count > 0 ? Palette.accent : Palette.green,
                        mode: .apps
                    )
                    Divider().frame(height: 24).opacity(0.45)
                    stripMetric(
                        title: L("Homebrew"),
                        count: updater.brewOutdatedPackages.count,
                        tint: updater.brewOutdatedPackages.count > 0 ? Palette.blue : Palette.green,
                        mode: .homebrew
                    )
                    Divider().frame(height: 24).opacity(0.45)
                    stripMetric(
                        title: L("CLI Tools"),
                        count: updater.cliOutdatedCount,
                        tint: updater.cliOutdatedCount > 0 ? Palette.violet : Palette.green,
                        mode: .cliTools
                    )
                }
            } else {
                Text(L("Apps, Homebrew & CLI tools"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Button(L("Open")) { onOpenMode(.apps) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
        }
        .card(padding: 13, radius: 14)
    }

    private func stripMetric(title: String, count: Int, tint: Color, mode: UpdaterModel.Mode) -> some View {
        Button {
            onOpenMode(mode)
        } label: {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 6, height: 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("\(count)")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 78, alignment: .leading)
            .contentShape(Rectangle())
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
    }
}
