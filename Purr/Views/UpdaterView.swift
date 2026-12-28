import SwiftUI
import AppKit

struct UpdaterView: View {
    private var upToDateSummary: String {
        let count = model.upToDateRecords.count
        if count == 0 {
            return L("None of your installed apps reported a newer version across Sparkle, Homebrew Cask, Electron or GitHub Releases. Other apps update through the App Store or Software Update.")
        }
        return count == 1
            ? L("1 app checked through a supported update channel reports its installed version is current.")
            : L("%d apps checked through supported update channels report their installed versions are current.", count)
    }

    @ObservedObject var model: UpdaterModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detail: AppUpdateRecord?
    @State private var showOther = false
    @State private var showAppStore = true

    private var query: String {
        app.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleAvailable: [AppUpdateRecord] {
        filter(model.availableRecords)
    }

    private var visibleSkippedVersions: [AppUpdateRecord] {
        filter(model.skippedVersionRecords)
    }

    private var visibleAppStore: [AppUpdateRecord] {
        filter(model.appStoreRecords)
    }

    private var visibleApple: [AppUpdateRecord] {
        filter(model.appleRecords)
    }

    private var visibleOther: [AppUpdateRecord] {
        filter(model.otherRecords + model.upToDateRecords)
    }

    private var visibleSkipped: [SkippedItem] {
        guard !query.isEmpty else { return model.skipped }
        return model.skipped.filter {
            $0.path.localizedCaseInsensitiveContains(query)
                || $0.reason.localizedCaseInsensitiveContains(query)
        }
    }

    private func filter(_ records: [AppUpdateRecord]) -> [AppUpdateRecord] {
        records.filter {
            (model.sourceFilter == nil || $0.source == model.sourceFilter) && $0.matchesSearch(query)
        }
    }

    private var availableSources: [AppUpdateSource] {
        let present = Set(model.records.map(\.source))
        return [.sparkle, .homebrew, .electron, .github, .appStore, .appleSoftwareUpdate].filter { present.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                module: .updater,
                title: L("App Updater"),
                message: headerMessage
            ) {
                if model.mode == .apps {
                    Button {
                        model.startScan()
                    } label: {
                        Label(model.lastScan == nil ? L("Check for App Updates") : L("Check Again"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.large)
                    .disabled(model.isScanning || model.isUpgrading)
                } else if model.mode == .homebrew {
                    Button {
                        model.startHomebrewScan()
                    } label: {
                        Label(model.homebrewSnapshot == nil ? L("Check Homebrew") : L("Refresh Homebrew"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.large)
                    .disabled(!model.isBrewInstalled || model.isScanningHomebrew || model.isBrewBusy)
                } else {
                    Button {
                        model.startCLIToolsScan()
                    } label: {
                        Label(model.cliToolsSnapshot == nil ? L("Scan CLI Tools") : L("Refresh CLI Tools"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.large)
                    .disabled(model.isScanningCLITools || model.isCLIBusy)
                }

                HeaderMoreMenu {
                    if model.mode == .homebrew && model.isBrewInstalled {
                        Button(L("Update Homebrew (`brew update`)")) { model.requestBrewAction(.updateHomebrew) }
                        if !model.brewOutdatedPackages.isEmpty {
                            Button(L("Upgrade All Outdated (%d)", model.brewOutdatedPackages.count)) {
                                model.requestBrewAction(.upgradeAll(outdatedCount: model.brewOutdatedPackages.count))
                            }
                        }
                        Divider()
                        Button(L("Clean Up Cache (`brew cleanup`)")) { model.requestBrewAction(.cleanup) }
                        Button(L("Remove Unused Dependencies (`brew autoremove`)")) { model.requestBrewAction(.autoremove) }
                        Button(L("Run Diagnostics (`brew doctor`)")) { model.runBrewDoctor() }
                        if let prefix = model.homebrewSnapshot?.brewPrefix {
                            Divider()
                            Button(L("Open Homebrew Folder")) { SystemActions.openFolder(URL(fileURLWithPath: prefix)) }
                        }
                        Divider()
                    }
                    Button(L("Open App Store updates")) { SystemActions.open("macappstore://showUpdatesPage") }
                    Button(L("Open Software Update")) {
                        SystemActions.open("x-apple.systempreferences:com.apple.Software-Update-Settings.extension")
                    }
                    if !app.settings.skippedAppVersions.isEmpty {
                        Divider()
                        Button(L("Clear skipped versions (%d)", app.settings.skippedAppVersions.count)) {
                            model.clearSkippedVersions()
                        }
                    }
                    Divider()
                    Button(L("Open Applications folder")) { SystemActions.openFolder(URL(fileURLWithPath: "/Applications")) }
                    Button(L("App update settings")) {
                        app.menuBar.openSettings()
                    }
                }
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .contentColumn()
            .padding(.top, 20)
            .padding(.bottom, 10)

            modeTabs
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.bottom, 10)

            if model.mode == .apps {
                if model.isScanning || model.isUpgrading {
                    ScanProgressBar(
                        progress: model.isUpgrading ? 0.5 : model.progress,
                        phase: model.isUpgrading ? L("Upgrading Homebrew Casks…") : model.phase,
                        onCancel: model.isUpgrading ? nil : { model.cancel() }
                    )
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)
                }

                if model.lastScan == nil && model.records.isEmpty && !model.isScanning {
                    EmptyStateView(
                        icon: "arrow.triangle.2.circlepath",
                        title: L("Check installed apps for updates"),
                        message: L("Purr reads Sparkle appcasts, Homebrew Casks, Electron manifests and GitHub Releases. App Store and Apple apps route to their supported update pages."),
                        actionTitle: L("Check for App Updates"),
                        action: { model.startScan() }
                    )
                } else {
                    stats
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)

                    if !availableSources.isEmpty {
                        sourceFilterBar
                            .padding(.horizontal, Layout.horizontalPadding)
                            .contentColumn()
                            .padding(.bottom, 8)
                    }

                    if model.records.isEmpty && model.isScanning {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.large)
                            Text(L("Checking installed apps…")).font(.system(size: 12, weight: .medium))
                            Text(model.phase).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        content
                    }
                }
            } else if model.mode == .homebrew {
                if model.isScanningHomebrew || model.isBrewBusy {
                    ScanProgressBar(
                        progress: model.isBrewBusy ? 0.5 : model.homebrewProgress,
                        phase: model.isBrewBusy ? model.brewActionPhase : model.homebrewPhase,
                        onCancel: model.isBrewBusy ? nil : { model.cancelHomebrewScan() }
                    )
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)
                }
                HomebrewUpdaterContentView(model: model)
            } else {
                if model.isScanningCLITools || model.isCLIBusy {
                    ScanProgressBar(
                        progress: model.isCLIBusy ? 0.5 : model.cliToolsProgress,
                        phase: model.isCLIBusy ? model.cliActionPhase : model.cliToolsPhase,
                        onCancel: model.isCLIBusy ? nil : { model.cancelCLIToolsScan() }
                    )
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)
                }
                CLIToolsUpdaterContentView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.mode == .apps && !model.availableRecords.isEmpty {
                let selectedBrew = model.selectedRecords.filter { $0.canUpgradeWithHomebrew }
                let count = model.selectedRecords.count
                let showBytes = model.selectedBytes > 0
                HStack(spacing: 12) {
                    HStack(spacing: 7) {
                        Image(systemName: count > 0 ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(count > 0 ? Palette.accent : .secondary)
                        Text(count == 0
                             ? L("Nothing selected")
                             : (showBytes
                                ? (count == 1
                                   ? L("1 item selected · %@", Fmt.bytes(model.selectedBytes))
                                   : L("%d items selected · %@", count, Fmt.bytes(model.selectedBytes)))
                                : (count == 1
                                   ? L("1 item selected")
                                   : L("%d items selected", count))))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(count > 0 ? .primary : .secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    if count > 0 {
                        Button(L("Clear")) { model.deselectAll() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                    }
                    Spacer()
                    if !selectedBrew.isEmpty {
                        Button {
                            model.requestHomebrewUpgrade(selectedBrew)
                        } label: {
                            Label(L("Upgrade %d via Homebrew", selectedBrew.count), systemImage: "shippingbox.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .fixedSize()
                        .disabled(model.isUpgrading || model.isScanning || model.isBrewBusy)
                    }
                    Button {
                        model.beginReview()
                    } label: {
                        Label(L("Review…"), systemImage: "checklist")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.large)
                    .fixedSize()
                    .disabled(model.selectedRecords.isEmpty || model.isOpening || model.isScanning || model.isUpgrading)
                }
                .padding(.horizontal, Layout.horizontalPadding)
                .padding(.vertical, 11)
                .contentColumn()
                .bottomBarSurface()
            } else if model.mode == .homebrew && model.homebrewSubTab == .updates && !model.brewOutdatedPackages.isEmpty {
                SelectionBar(
                    count: model.selectedBrewPackages.count,
                    bytes: 0,
                    showBytes: false,
                    primaryTitle: L("Upgrade Selected"),
                    primaryIcon: "arrow.up.circle.fill",
                    isEnabled: !model.selectedBrewPackages.isEmpty && !model.isBrewBusy && !model.isScanningHomebrew,
                    onPrimary: { model.requestBrewAction(.upgradePackages(model.selectedBrewPackages)) },
                    onClear: { model.deselectAllBrew() }
                )
            } else if model.mode == .cliTools && !model.selectedCLITools.isEmpty {
                SelectionBar(
                    count: model.selectedCLITools.count,
                    bytes: 0,
                    showBytes: false,
                    primaryTitle: L("Update Selected"),
                    primaryIcon: "arrow.up.circle.fill",
                    isEnabled: !model.isCLIBusy && !model.isScanningCLITools,
                    onPrimary: { model.requestCLIAction(.updateTools(model.selectedCLITools)) },
                    onClear: { model.deselectAllCLI() }
                )
            }
        }
        .sheet(isPresented: $model.showReview) {
            UpdaterReviewSheet(model: model, onClose: { model.showReview = false })
                .environmentObject(app)
        }
        .sheet(item: $model.outcome) { outcome in
            OutcomeSheet(outcome: outcome)
        }
        .sheet(item: $detail) { record in
            AppUpdateDetailSheet(record: record, model: model) { detail = nil }
                .environmentObject(app)
        }
        .alert(
            L("Upgrade with Homebrew?"),
            isPresented: Binding(
                get: { model.pendingBrewUpgrade != nil },
                set: { if !$0 { model.pendingBrewUpgrade = nil } }
            )
        ) {
            Button(L("Cancel"), role: .cancel) { model.pendingBrewUpgrade = nil }
            Button(L("Upgrade")) {
                if let targets = model.pendingBrewUpgrade {
                    model.performHomebrewUpgrade(targets)
                }
            }
        } message: {
            if let targets = model.pendingBrewUpgrade {
                let tokens = targets.compactMap(\.homebrewCaskToken).joined(separator: ", ")
                Text(L("Purr will run `brew upgrade --cask` for %@ without an administrator password. Quit any running app first if prompted by Homebrew.", tokens))
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(text: toast).padding(.bottom, 70)
            }
        }
    }

    private var headerMessage: String {
        switch model.mode {
        case .apps:
            return L("Checks Sparkle feeds, Homebrew Casks, Electron update manifests and GitHub Releases. Upgrade Homebrew Casks directly or open vendor update pages.")
        case .homebrew:
            return L("Manage Homebrew CLI, update formulae and casks, search and install new packages, and run Homebrew maintenance.")
        case .cliTools:
            return L("Auto-detects standalone CLI coding tools (agy, codex, claude, opencode, …) and global npm, pnpm, uv and pipx packages.")
        }
    }

    private var modeTabs: some View {
        HStack(spacing: 6) {
            modePill(.apps, title: L("Apps"), symbol: "app.badge.checkmark", badge: model.availableRecords.count)
            modePill(.homebrew, title: L("Homebrew"), symbol: "shippingbox.fill", badge: model.brewOutdatedPackages.count)
            modePill(.cliTools, title: L("CLI Tools"), symbol: "terminal.fill", badge: model.cliOutdatedCount)
            Spacer(minLength: 10)
            if model.hasAnyUpdateScan {
                let total = model.totalActionableUpdatesCount
                HStack(spacing: 6) {
                    Circle()
                        .fill(total > 0 ? Palette.accent : Palette.green)
                        .frame(width: 6, height: 6)
                    Text(total > 0 ? L("%d total updates", total) : L("All up to date"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035))
                )
            }
        }
        .padding(5)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Palette.card(scheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
        )
    }

    private func modePill(_ target: UpdaterModel.Mode, title: String, symbol: String, badge: Int) -> some View {
        let active = model.mode == target
        return Button {
            model.selectMode(target)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11.5, weight: active ? .semibold : .medium))
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(active ? Color.white.opacity(0.24) : Palette.accent.opacity(0.16)))
                        .foregroundStyle(active ? Color.white : Palette.link(scheme))
                }
            }
            .foregroundStyle(active ? Color.white : Color.primary.opacity(0.80))
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(active ? Palette.accent : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var sourceFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip(title: L("All channels"), count: model.records.count, selected: model.sourceFilter == nil) {
                    model.sourceFilter = nil
                }
                ForEach(availableSources, id: \.self) { src in
                    let count = model.records.filter { $0.source == src }.count
                    filterChip(title: src.shortTitle, count: count, selected: model.sourceFilter == src) {
                        model.sourceFilter = src
                    }
                }
            }
        }
    }

    private func filterChip(title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .opacity(selected ? 0.9 : 0.65)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Capsule().fill(selected ? Palette.accent.opacity(0.16) : Color.primary.opacity(0.05)))
            .foregroundStyle(selected ? Palette.link(scheme) : .secondary)
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var stats: some View {
        SummaryCard(
            label: L("Available updates"),
            value: "\(model.availableRecords.count)",
            caption: model.availableRecords.isEmpty ? L("Nothing waiting") : L("Ready to review"),
            facts: [
                SummaryFact(icon: "app.fill", label: L("Apps checked"), value: "\(model.records.count)", tint: Palette.blue, help: "\(model.skipped.count) " + L("skipped")),
                SummaryFact(icon: "checkmark.seal.fill", label: L("Up to date"), value: "\(model.upToDateRecords.count)", tint: Palette.green, help: L("Verified via app feed or Homebrew")),
                SummaryFact(icon: "forward.end", label: L("Skipped versions"), value: "\(model.skippedVersionRecords.count)", tint: Palette.amber, help: L("Single versions you chose to skip")),
                SummaryFact(icon: "clock", label: L("Last check"), value: model.lastScan.map { Fmt.relativeDate($0) } ?? L("Not checked yet"), tint: Palette.violet, help: model.lastScan.map { Fmt.dateTime($0) })
            ]
        )
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if (!query.isEmpty || model.sourceFilter != nil) && visibleAvailable.isEmpty && visibleSkippedVersions.isEmpty && visibleAppStore.isEmpty && visibleApple.isEmpty && visibleOther.isEmpty && visibleSkipped.isEmpty {
                    EmptyStateView(icon: "magnifyingglass", title: L("No results"), message: L("Try a different app name, bundle identifier, version or channel."))
                        .frame(height: 260)
                }

                if !visibleAvailable.isEmpty {
                    let availableIDs = Set(visibleAvailable.map(\.id))
                    let allSelected = availableIDs.isSubset(of: model.selectedIDs)
                    HStack {
                        sectionHeader(L("Available updates"), count: visibleAvailable.count, icon: "arrow.down.circle.fill", tint: Palette.accent)
                        Button {
                            if allSelected {
                                model.deselectVisible(visibleAvailable)
                            } else {
                                model.selectAll(visibleAvailable)
                            }
                        } label: {
                            Label(allSelected ? L("Deselect All") : L("Select All"), systemImage: allSelected ? "xmark.circle" : "checkmark.circle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(allSelected
                              ? L("Deselect all visible available updates (⌘⇧A)")
                              : L("Select all visible available updates (⌘A)"))
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(visibleAvailable.enumerated()), id: \.element.id) { index, record in
                            UpdaterRow(
                                record: record,
                                selected: model.selectedIDs.contains(record.id),
                                showsCheckbox: true,
                                onToggle: { model.toggle(record) },
                                onOpen: { model.openSingle(record) },
                                onUpgradeBrew: record.canUpgradeWithHomebrew ? { model.requestHomebrewUpgrade([record]) } : nil,
                                onSkipVersion: { model.skipVersion(record) },
                                onInfo: { detail = record },
                                onReveal: { model.reveal(record) },
                                onIgnore: { model.ignore(record) },
                                onCopy: { model.copyDownload(record) }
                            )
                            if index < visibleAvailable.count - 1 {
                                Divider().opacity(0.32)
                            }
                        }
                    }
                    .card(padding: 10, radius: 14)
                } else if query.isEmpty && model.sourceFilter == nil && model.lastScan != nil && !model.isScanning && !model.records.isEmpty {
                    HStack(spacing: 10) {
                        IconTile(symbol: "checkmark.seal.fill", tint: Palette.green, size: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("No app updates are available.")).font(.system(size: 12.5, weight: .semibold))
                            Text(upToDateSummary)
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.green.opacity(scheme == .dark ? 0.11 : 0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.green.opacity(0.20), lineWidth: 1))
                }

                if !visibleSkippedVersions.isEmpty {
                    DisclosureGroup {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleSkippedVersions.enumerated()), id: \.element.id) { index, record in
                                HStack(spacing: 10) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: record.bundleURL.path))
                                        .resizable().frame(width: 28, height: 28)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(record.appName).font(.system(size: 12, weight: .semibold))
                                        Text(L("Skipped %@", record.latestVersion ?? "—")).font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(record.versionComparison)
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Button(L("Unskip")) { model.unskipVersion(record) }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                                .padding(.vertical, 6)
                                if index < visibleSkippedVersions.count - 1 {
                                    Divider().opacity(0.32)
                                }
                            }
                        }
                        .card(padding: 10, radius: 14)
                        .padding(.top, 8)
                    } label: {
                        sectionHeader(L("Skipped versions"), count: visibleSkippedVersions.count, icon: "forward.end.fill", tint: Palette.amber)
                    }
                }

                if !visibleAppStore.isEmpty {
                    DisclosureGroup(isExpanded: $showAppStore) {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleAppStore.enumerated()), id: \.element.id) { index, record in
                                UpdaterRow(
                                    record: record,
                                    selected: false,
                                    onToggle: {},
                                    onOpen: { model.openSingle(record) },
                                    onInfo: { detail = record },
                                    onReveal: { model.reveal(record) },
                                    onIgnore: { model.ignore(record) },
                                    onCopy: { model.copyDownload(record) }
                                )
                                if index < visibleAppStore.count - 1 {
                                    Divider().opacity(0.32)
                                }
                            }
                        }
                        .card(padding: 10, radius: 14)
                        .padding(.top, 8)
                    } label: {
                        sectionHeader(L("Managed by the App Store"), count: visibleAppStore.count, icon: "storefront.fill", tint: Palette.blue)
                    }
                }

                if !visibleApple.isEmpty {
                    DisclosureGroup {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleApple.enumerated()), id: \.element.id) { index, record in
                                UpdaterRow(
                                    record: record,
                                    selected: false,
                                    onToggle: {},
                                    onOpen: { model.openSingle(record) },
                                    onInfo: { detail = record },
                                    onReveal: { model.reveal(record) },
                                    onIgnore: { model.ignore(record) },
                                    onCopy: { model.copyDownload(record) }
                                )
                                if index < visibleApple.count - 1 {
                                    Divider().opacity(0.32)
                                }
                            }
                        }
                        .card(padding: 10, radius: 14)
                        .padding(.top, 8)
                    } label: {
                        sectionHeader(L("Updated by macOS"), count: visibleApple.count, icon: "applelogo", tint: Palette.violet)
                    }
                }

                if !visibleSkipped.isEmpty {
                    DisclosureGroup {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleSkipped.enumerated()), id: \.element.id) { index, item in
                                HStack(spacing: 8) {
                                    IconTile(symbol: "arrow.turn.down.right", tint: Palette.amber, size: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.path).font(.system(size: 10, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                        Text(item.reason).font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 4)
                                if index < visibleSkipped.count - 1 {
                                    Divider().opacity(0.32)
                                }
                            }
                        }
                        .card(padding: 10, radius: 14)
                        .padding(.top, 8)
                    } label: {
                        sectionHeader(L("Skipped apps"), count: visibleSkipped.count, icon: "arrow.turn.down.right", tint: Palette.amber)
                    }
                }

                if !visibleOther.isEmpty {
                    DisclosureGroup(isExpanded: $showOther) {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleOther.enumerated()), id: \.element.id) { index, record in
                                UpdaterRow(
                                    record: record,
                                    selected: false,
                                    onToggle: {},
                                    onOpen: { model.openSingle(record) },
                                    onInfo: { detail = record },
                                    onReveal: { model.reveal(record) },
                                    onIgnore: { model.ignore(record) },
                                    onCopy: { model.copyDownload(record) }
                                )
                                if index < visibleOther.count - 1 {
                                    Divider().opacity(0.32)
                                }
                            }
                        }
                        .card(padding: 10, radius: 14)
                        .padding(.top, 8)
                    } label: {
                        sectionHeader(L("Other checked apps"), count: visibleOther.count, icon: "app.badge.checkmark", tint: Palette.blue)
                    }
                }

                if model.records.isEmpty && !model.isScanning {
                    EmptyStateView(icon: "app.dashed", title: L("No apps were found"), message: L("Add an app folder in the Uninstaller, then check again."))
                        .frame(height: 260)
                }

                HStack(spacing: 6) {
                    Image(systemName: "info.circle").font(.system(size: 10))
                    Text(L("Sparkle, Electron and GitHub updates open the vendor's release page; Homebrew Casks can also run `brew upgrade --cask` with your confirmation."))
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.bottom, 16)
            .contentColumn()
        }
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

struct UpdaterRow: View {
    var record: AppUpdateRecord
    var selected: Bool
    var showsCheckbox: Bool = false
    var onToggle: () -> Void
    var onOpen: () -> Void
    var onUpgradeBrew: (() -> Void)? = nil
    var onSkipVersion: (() -> Void)? = nil
    var onInfo: () -> Void
    var onReveal: () -> Void
    var onIgnore: () -> Void
    var onCopy: () -> Void
    @State private var hovering = false

    private var tint: Color {
        switch record.status {
        case .available: return Palette.accent
        case .appStore: return Palette.blue
        case .appleSoftwareUpdate: return Palette.violet
        case .failed: return Palette.coral
        case .incompatible: return Palette.amber
        case .upToDate: return Palette.green
        case .noChannel: return Color.secondary
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if showsCheckbox {
                if record.status == .available {
                    Button(action: onToggle) {
                        CheckCircle(selected: selected)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 16, height: 16)
                }
            }
            Image(nsImage: NSWorkspace.shared.icon(forFile: record.bundleURL.path))
                .resizable().frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(record.appName).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    if record.isRunning { Pill(text: L("Running"), tint: Palette.amber) }
                    if let openedAt = record.openedAt {
                        Pill(text: L("Opened %@", Fmt.relativeDate(openedAt)), tint: Palette.green)
                    }
                }
                Text(record.bundleID).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                Text(record.errorMessage ?? detailLine)
                    .font(.system(size: 9.5)).foregroundStyle(record.status == .failed ? Palette.coral : Color.secondary)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(record.versionComparison)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(record.status == .available ? Palette.accent : .secondary)
                HStack(spacing: 5) {
                    Pill(text: record.source.shortTitle, icon: record.source.symbol, tint: tint)
                    if let size = record.updateSize {
                        Text(Fmt.bytes(size)).font(.system(size: 9.5).monospacedDigit()).foregroundStyle(.tertiary)
                    }
                }
            }
            if let onUpgradeBrew {
                Button(L("Upgrade"), action: onUpgradeBrew)
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.small)
            }
            if record.status.isActionable {
                Button(record.status == .available ? L("Open") : record.actionTitle) { onOpen() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if record.status == .noChannel {
                Button(L("Open App"), action: onOpen)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11.5) {
                AppModel.current?.explainAppUpdateWithAI(record)
            }
            .opacity(hovering ? 1 : 0.55)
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
            if let onUpgradeBrew {
                Button(L("Upgrade with Homebrew…"), action: onUpgradeBrew)
            }
            if record.status.isActionable {
                Button(record.actionTitle, action: onOpen)
                if record.status == .available {
                    Button(L("Copy update page address"), action: onCopy)
                }
            }
            if let onSkipVersion {
                Button(L("Skip This Version"), action: onSkipVersion)
            }
            Divider()
            Button(L("Explain with AI")) { AppModel.current?.explainAppUpdateWithAI(record) }
            Button(L("Reveal in Finder"), action: onReveal)
            Button(L("Show Details"), action: onInfo)
            Button(L("Add to Ignore List"), action: onIgnore)
        }
    }

    private var detailLine: String {
        switch record.status {
        case .available:
            return L("A newer version is available.")
        case .upToDate:
            return L("The update channel reports this version is current.")
        case .appStore:
            return L("This app is managed by the App Store.")
        case .appleSoftwareUpdate:
            return L("Apple apps update through Software Update.")
        case .noChannel:
            return L("This app does not publish a readable update feed.")
        case .incompatible:
            return L("This update requires a newer macOS.")
        case .failed:
            return L("The update feed could not be read.")
        }
    }
}

// MARK: - Review

struct UpdaterReviewSheet: View {
    @ObservedObject var model: UpdaterModel
    var onClose: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var detail: AppUpdateRecord?

    private var chosen: [AppUpdateRecord] {
        model.reviewRecords.filter { model.reviewIDs.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Review app updates")).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(L("Check each version, then open the vendor's page or upgrade via Homebrew."))
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Close"), action: onClose).buttonStyle(.bordered)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(model.reviewRecords) { record in
                        reviewRow(record)
                    }
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: L("Installation stays with the vendor or Homebrew"),
                        message: L("Purr opens the download or store page, or runs `brew upgrade --cask` when you confirm a Homebrew Cask upgrade. Quit running apps before replacing them."),
                        tint: Palette.amber
                    )
                }
                .padding(20)
            }
            Divider()
            HStack(spacing: 8) {
                Button(L("Select All")) { model.selectAllReview() }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(model.reviewRecords.isEmpty || model.allReviewSelected)
                    .help(L("Select all updates in review (⌘A)"))
                Button(L("Deselect All")) { model.deselectAllReview() }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(model.reviewIDs.isEmpty)
                    .help(L("Deselect all updates in review (⌘⇧A)"))
                Spacer(minLength: 8)
                Text(L("%d selected", chosen.count))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                let brewChosen = chosen.filter { $0.canUpgradeWithHomebrew }
                if !brewChosen.isEmpty {
                    Button(L("Upgrade Homebrew (%d)", brewChosen.count)) {
                        onClose()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            model.requestHomebrewUpgrade(brewChosen)
                        }
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                }
                Button(L("Open Update Pages")) {
                    onClose()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        model.requestOpenSelected()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .fixedSize()
                .disabled(chosen.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .background(Palette.background(scheme))
        .frame(width: 780, height: 620)
        .sheet(item: $detail) { record in
            AppUpdateDetailSheet(record: record, model: model, onBeforeOpen: { onClose() }) { detail = nil }
        }
    }

    private func reviewRow(_ record: AppUpdateRecord) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button { model.toggleReview(record) } label: {
                CheckCircle(selected: model.reviewIDs.contains(record.id))
            }
            .buttonStyle(.plain)
            Image(nsImage: NSWorkspace.shared.icon(forFile: record.bundleURL.path))
                .resizable().frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(record.appName).font(.system(size: 13.5, weight: .bold, design: .rounded))
                    Pill(text: record.source.shortTitle, icon: record.source.symbol, tint: Palette.accent)
                    if let opened = record.openedAt {
                        Pill(text: L("Opened %@", Fmt.relativeDate(opened)), tint: Palette.green)
                    }
                }
                Text(record.bundleID).font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.secondary)
                HStack(spacing: 14) {
                    Label(L("Current: %@", record.currentVersion), systemImage: "app")
                    Label(L("Latest: %@", record.latestVersion ?? "—"), systemImage: "arrow.down")
                    if let size = record.updateSize { Label(Fmt.bytes(size), systemImage: "externaldrive") }
                    if let date = record.releaseDate { Label(Fmt.dateTime(date), systemImage: "calendar") }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                if let notes = record.releaseNotes, !notes.isEmpty {
                    Text(notes)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let url = record.actionURL {
                    Text(url.absoluteString)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 5) {
                Text(record.versionComparison)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Palette.accent)
                Button(L("Details")) { detail = record }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.card(scheme)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.stroke(scheme), lineWidth: 1))
    }
}

// MARK: - Detail

struct AppUpdateDetailSheet: View {
    var record: AppUpdateRecord
    @ObservedObject var model: UpdaterModel
    var onBeforeOpen: (() -> Void)? = nil
    var onClose: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: record.bundleURL.path))
                    .resizable().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.appName).font(.system(size: 21, weight: .bold, design: .rounded))
                    Text(record.bundleID).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        MetricTile(icon: "app", label: L("Current version"), value: record.currentVersion, tint: Palette.blue)
                        MetricTile(icon: "arrow.down", label: L("Latest version"), value: record.latestVersion ?? "—", tint: record.status == .available ? Palette.accent : Palette.violet)
                        MetricTile(icon: "square.and.arrow.down", label: L("Update size"), value: record.updateSize.map { Fmt.bytes($0) } ?? "—", tint: Palette.green)
                    }
                    infoRow(L("Status"), record.status.title)
                    infoRow(L("Update source"), record.source.title)
                    if let token = record.homebrewCaskToken { infoRow(L("Homebrew cask"), token, monospaced: true) }
                    if let repo = record.githubRepo { infoRow(L("GitHub repository"), repo, monospaced: true) }
                    if let url = record.feedURL { infoRow(L("Update feed"), url.absoluteString, monospaced: true) }
                    if let url = record.actionURL, url != record.feedURL {
                        infoRow(record.status == .appStore ? L("App Store page") : (record.status == .appleSoftwareUpdate ? L("Software Update page") : L("Update page")), url.absoluteString, monospaced: true)
                    }
                    if let date = record.releaseDate { infoRow(L("Release date"), Fmt.dateTime(date)) }
                    if let minimum = record.minimumSystemVersion { infoRow(L("Requires macOS"), minimum) }
                    if let error = record.errorMessage {
                        BannerView(icon: "info.circle", title: record.status.title, message: error, tint: record.status == .failed ? Palette.coral : Palette.blue)
                    }
                    if let notes = record.releaseNotes, !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L("What's New")).font(.system(size: 12, weight: .semibold))
                            Text(notes).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(20)
            }
            Divider()
            HStack(spacing: 8) {
                Menu {
                    Button {
                        model.reveal(record)
                    } label: {
                        Label(L("Reveal in Finder"), systemImage: "folder")
                    }
                    if record.actionURL != nil {
                        Button {
                            model.copyDownload(record)
                        } label: {
                            Label(L("Copy Update Page"), systemImage: "doc.on.doc")
                        }
                    }
                    if record.feedURL != nil, record.feedURL != record.actionURL {
                        Button {
                            model.copyFeed(record)
                        } label: {
                            Label(L("Copy Feed URL"), systemImage: "link")
                        }
                    }
                    if record.status == .available, record.latestVersion != nil {
                        Divider()
                        Button {
                            model.skipVersion(record)
                            onClose()
                        } label: {
                            Label(L("Skip This Version"), systemImage: "forward.end")
                        }
                    }
                    Divider()
                    Button {
                        model.ignore(record)
                        onClose()
                    } label: {
                        Label(L("Add to Ignore List"), systemImage: "eye.slash")
                    }
                } label: {
                    Label(L("More"), systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Button {
                    onClose()
                    onBeforeOpen?()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        AppModel.current?.explainAppUpdateWithAI(record)
                    }
                } label: {
                    Label(L("Explain with AI"), systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .fixedSize()

                Spacer(minLength: 12)

                if record.canUpgradeWithHomebrew {
                    Button(L("Upgrade with Homebrew…")) {
                        onClose()
                        onBeforeOpen?()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            model.requestHomebrewUpgrade([record])
                        }
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                }
                if record.status.isActionable {
                    Button(record.actionTitle) {
                        onClose()
                        onBeforeOpen?()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            model.openSingle(record)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .fixedSize()
                }
            }
            .padding(16)
        }
        .background(Palette.background(scheme))
        .frame(width: 680, height: 560)
    }

    private func infoRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
            Text(value)
                .font(monospaced ? .system(size: 10, design: .monospaced) : .system(size: 11.5))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
