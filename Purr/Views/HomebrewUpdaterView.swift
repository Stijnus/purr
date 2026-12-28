import SwiftUI
import AppKit

// MARK: - Main Homebrew screen inside App Updater

struct HomebrewUpdaterContentView: View {
    @ObservedObject var model: UpdaterModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailPackage: HomebrewPackage?

    private var topQuery: String {
        app.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleOutdated: [HomebrewPackage] {
        model.brewOutdatedPackages.filter { $0.matchesSearch(topQuery) }
    }

    private var visiblePinned: [HomebrewPackage] {
        model.brewPinnedPackages.filter { $0.matchesSearch(topQuery) }
    }

    private var visibleInstalled: [HomebrewPackage] {
        model.brewPackages.filter { pkg in
            let matchesFilter: Bool
            switch model.homebrewInstalledFilter {
            case .all: matchesFilter = true
            case .formulae: matchesFilter = pkg.kind == .formula
            case .casks: matchesFilter = pkg.kind == .cask
            case .topLevel: matchesFilter = pkg.kind == .cask || pkg.installedOnRequest
            }
            return matchesFilter && pkg.matchesSearch(topQuery)
        }
    }

    private var visibleFeatured: [HomebrewPackage] {
        model.featuredInstallPackages.filter { pkg in
            switch model.homebrewSearchScope {
            case .all: return true
            case .formulae: return pkg.kind == .formula
            case .casks: return pkg.kind == .cask
            }
        }
    }

    var body: some View {
        Group {
            if !model.isBrewInstalled {
                notInstalledView
            } else if model.homebrewSnapshot == nil && model.isScanningHomebrew {
                VStack(spacing: 10) {
                    ProgressView().controlSize(.large)
                    Text(L("Loading Homebrew packages…")).font(.system(size: 12, weight: .medium))
                    Text(model.homebrewPhase).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    statsCard
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)

                    subTabBar
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            switch model.homebrewSubTab {
                            case .updates:
                                updatesSection
                            case .installed:
                                installedSection
                            case .install:
                                installSection
                            }

                            HStack(spacing: 6) {
                                Image(systemName: "terminal").font(.system(size: 10))
                                Text(L("Purr runs `brew` directly without a shell and asks for confirmation before installing, upgrading or removing packages."))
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
        .sheet(item: $detailPackage) { pkg in
            HomebrewPackageDetailSheet(package: pkg, model: model) {
                detailPackage = nil
            }
        }
        .sheet(item: $model.brewDiagnostics) { report in
            HomebrewDiagnosticsSheet(report: report) {
                model.brewDiagnostics = nil
            }
        }
        .alert(
            model.pendingBrewAction?.title ?? L("Run Homebrew?"),
            isPresented: Binding(
                get: { model.pendingBrewAction != nil },
                set: { if !$0 { model.pendingBrewAction = nil } }
            )
        ) {
            Button(L("Cancel"), role: .cancel) { model.pendingBrewAction = nil }
            if let action = model.pendingBrewAction {
                Button(action.confirmButtonTitle, role: action.isDestructive ? .destructive : nil) {
                    model.performBrewAction(action)
                }
            }
        } message: {
            if let action = model.pendingBrewAction {
                Text(action.message)
            }
        }
    }

    // MARK: - Not installed state

    private var notInstalledView: some View {
        VStack(spacing: 14) {
            EmptyStateView(
                icon: "terminal",
                title: L("Homebrew is not installed"),
                message: L("Install Homebrew to manage CLI tools, developer packages and casks directly from Purr."),
                actionTitle: L("Copy Install Command"),
                action: { model.copyBrewInstallCommand() }
            )
            HStack(spacing: 10) {
                Button {
                    if let url = URL(string: "https://brew.sh") {
                        _ = SystemActions.open(url)
                    }
                } label: {
                    Label(L("Open brew.sh"), systemImage: "safari")
                }
                .buttonStyle(.bordered)

                Button {
                    model.startHomebrewScan()
                } label: {
                    Label(L("Check Again"), systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.bordered)
            }
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Summary card

    private var statsCard: some View {
        let snap = model.homebrewSnapshot
        let outdatedCount = model.brewOutdatedPackages.count
        return SummaryCard(
            label: L("Outdated Homebrew packages"),
            value: "\(outdatedCount)",
            caption: outdatedCount == 0 ? L("All packages up to date") : L("Ready to upgrade"),
            facts: [
                SummaryFact(
                    icon: "terminal.fill",
                    label: L("Homebrew CLI"),
                    value: snap?.brewVersion ?? "—",
                    tint: Palette.accent,
                    help: snap?.brewPrefix
                ),
                SummaryFact(
                    icon: "wrench.and.screwdriver.fill",
                    label: L("Formulae (CLI)"),
                    value: "\(model.brewFormulaeCount)",
                    tint: Palette.blue,
                    help: L("Command-line tools and libraries")
                ),
                SummaryFact(
                    icon: "shippingbox.fill",
                    label: L("Casks (Apps)"),
                    value: "\(model.brewCasksCount)",
                    tint: Palette.violet,
                    help: L("GUI apps installed via Homebrew Cask")
                ),
                SummaryFact(
                    icon: "clock",
                    label: L("Last refresh"),
                    value: snap.map { Fmt.relativeDate($0.scannedAt) } ?? L("Not checked yet"),
                    tint: Palette.green,
                    help: snap.map { Fmt.dateTime($0.scannedAt) }
                )
            ]
        )
    }

    // MARK: - Sub-tab bar & quick CLI actions

    private var subTabBar: some View {
        HStack(spacing: 6) {
            ForEach(HomebrewSubTab.allCases) { tab in
                let active = model.homebrewSubTab == tab
                let badgeCount: Int? = {
                    switch tab {
                    case .updates: return model.brewOutdatedPackages.count > 0 ? model.brewOutdatedPackages.count : nil
                    case .installed: return model.brewPackages.count > 0 ? model.brewPackages.count : nil
                    case .install: return nil
                    }
                }()
                Button {
                    model.homebrewSubTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                        if let badgeCount {
                            Text("\(badgeCount)")
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(
                                        active
                                            ? Palette.accent.opacity(0.22)
                                            : (tab == .updates ? Palette.accent.opacity(0.16) : Color.primary.opacity(0.08))
                                    )
                                )
                                .foregroundStyle(tab == .updates || active ? Palette.link(scheme) : .secondary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(active ? Palette.accent.opacity(0.16) : Color.primary.opacity(0.05))
                    )
                    .foregroundStyle(active ? Palette.link(scheme) : .secondary)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Button {
                model.requestBrewAction(.updateHomebrew)
            } label: {
                Label(L("brew update"), systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isBrewBusy || model.isScanningHomebrew)
            .help(L("Update Homebrew CLI and refresh formulae & casks"))

            if !model.brewOutdatedPackages.isEmpty {
                Button {
                    model.requestBrewAction(.upgradeAll(outdatedCount: model.brewOutdatedPackages.count))
                } label: {
                    Label(L("Upgrade All (%d)", model.brewOutdatedPackages.count), systemImage: "arrow.up.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.small)
                .disabled(model.isBrewBusy || model.isScanningHomebrew)
            }
        }
    }

    // MARK: - Updates tab

    private func outdatedCard(_ packages: [HomebrewPackage]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(packages.enumerated()), id: \.element.id) { index, pkg in
                HomebrewPackageRow(
                    package: pkg,
                    selected: model.selectedBrewIDs.contains(pkg.id),
                    showsCheckbox: true,
                    isBusy: model.isBrewBusy,
                    onToggle: { model.toggleBrew(pkg) },
                    onPrimaryAction: { model.requestBrewAction(.upgradePackages([pkg])) },
                    onReinstall: { model.requestBrewAction(.reinstallPackage(pkg)) },
                    onUninstall: { model.requestBrewAction(.uninstallPackage(pkg)) },
                    onTogglePin: pkg.kind == .formula ? { model.togglePin(pkg) } : nil,
                    onInfo: { detailPackage = pkg },
                    onOpenHomepage: { model.openBrewHomepage(pkg) },
                    onCopyCommand: { model.copyBrewCommand(pkg.upgradeCommand) }
                )
                if index < packages.count - 1 {
                    Divider().opacity(0.32)
                }
            }
        }
        .card(padding: 10, radius: 14)
    }

    private var maintenanceStrip: some View {
        HStack(spacing: 8) {
            IconTile(symbol: "wrench.and.screwdriver.fill", tint: Palette.blue, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(L("Homebrew Maintenance"))
                    .font(.system(size: 12, weight: .semibold))
                Text(L("Keep Homebrew healthy, remove old downloads and unused dependencies."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(L("Cleanup")) { model.requestBrewAction(.cleanup) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.isBrewBusy || model.isScanningHomebrew)
            Button(L("Autoremove")) { model.requestBrewAction(.autoremove) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.isBrewBusy || model.isScanningHomebrew)
            Button(L("Doctor")) { model.runBrewDoctor() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.isBrewBusy || model.isScanningHomebrew)
        }
        .card(padding: 12, radius: 14)
    }

    @ViewBuilder
    private var updatesSection: some View {
        let outdatedCasks = visibleOutdated.filter { $0.kind == .cask }
        let outdatedFormulae = visibleOutdated.filter { $0.kind == .formula }

        if !visibleOutdated.isEmpty {
            if !outdatedCasks.isEmpty {
                let ids = Set(outdatedCasks.map(\.id))
                let allSelected = ids.isSubset(of: model.selectedBrewIDs)
                HStack {
                    sectionHeader(L("Outdated Casks (Apps)"), count: outdatedCasks.count, icon: "shippingbox.fill", tint: Palette.violet)
                    Button {
                        if allSelected { model.deselectVisibleBrew(outdatedCasks) }
                        else { model.selectAllBrew(outdatedCasks) }
                    } label: {
                        Label(allSelected ? L("Deselect All") : L("Select All"), systemImage: allSelected ? "xmark.circle" : "checkmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                }
                outdatedCard(outdatedCasks)
            }

            if !outdatedFormulae.isEmpty {
                let ids = Set(outdatedFormulae.map(\.id))
                let allSelected = ids.isSubset(of: model.selectedBrewIDs)
                HStack {
                    sectionHeader(L("Outdated Formulae (CLI)"), count: outdatedFormulae.count, icon: "terminal.fill", tint: Palette.accent)
                    Button {
                        if allSelected { model.deselectVisibleBrew(outdatedFormulae) }
                        else { model.selectAllBrew(outdatedFormulae) }
                    } label: {
                        Label(allSelected ? L("Deselect All") : L("Select All"), systemImage: allSelected ? "xmark.circle" : "checkmark.circle")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                }
                outdatedCard(outdatedFormulae)
            }
        } else if !topQuery.isEmpty {
            EmptyStateView(
                icon: "magnifyingglass",
                title: L("No matching outdated packages"),
                message: L("Try a different package name, or switch to the Installed or Install tab.")
            )
            .frame(height: 220)
        } else {
            HStack(spacing: 10) {
                IconTile(symbol: "checkmark.seal.fill", tint: Palette.green, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("All Homebrew packages are up to date."))
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(L("Run `brew update` to fetch the latest formulae and cask definitions from Homebrew."))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Run brew update")) {
                    model.requestBrewAction(.updateHomebrew)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.isBrewBusy || model.isScanningHomebrew)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.green.opacity(scheme == .dark ? 0.11 : 0.07)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.green.opacity(0.20), lineWidth: 1))
        }

        maintenanceStrip

        if !visiblePinned.isEmpty {
            DisclosureGroup {
                VStack(spacing: 0) {
                    ForEach(Array(visiblePinned.enumerated()), id: \.element.id) { index, pkg in
                        HStack(spacing: 10) {
                            IconTile(symbol: "pin.fill", tint: Palette.amber, size: 26)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(pkg.title).font(.system(size: 12, weight: .semibold))
                                Text(pkg.installedVersion ?? "—")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(L("Unpin")) { model.togglePin(pkg) }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(model.isBrewBusy)
                        }
                        .padding(.vertical, 6)
                        if index < visiblePinned.count - 1 {
                            Divider().opacity(0.32)
                        }
                    }
                }
                .card(padding: 10, radius: 14)
                .padding(.top, 8)
            } label: {
                sectionHeader(L("Pinned formulae"), count: visiblePinned.count, icon: "pin.fill", tint: Palette.amber)
            }
        }
    }

    // MARK: - Installed tab

    private func installedCount(for filter: HomebrewInstalledFilter) -> Int {
        switch filter {
        case .all: return model.brewPackages.count
        case .formulae: return model.brewFormulaeCount
        case .casks: return model.brewCasksCount
        case .topLevel: return model.brewPackages.filter { $0.kind == .cask || $0.installedOnRequest }.count
        }
    }

    private func installedCard(_ packages: [HomebrewPackage]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(packages.enumerated()), id: \.element.id) { index, pkg in
                HomebrewPackageRow(
                    package: pkg,
                    selected: false,
                    showsCheckbox: false,
                    isBusy: model.isBrewBusy,
                    onToggle: {},
                    onPrimaryAction: pkg.isOutdated && !pkg.isPinned
                        ? { model.requestBrewAction(.upgradePackages([pkg])) }
                        : nil,
                    onReinstall: { model.requestBrewAction(.reinstallPackage(pkg)) },
                    onUninstall: { model.requestBrewAction(.uninstallPackage(pkg)) },
                    onTogglePin: pkg.kind == .formula ? { model.togglePin(pkg) } : nil,
                    onInfo: { detailPackage = pkg },
                    onOpenHomepage: { model.openBrewHomepage(pkg) },
                    onCopyCommand: { model.copyBrewCommand(pkg.isOutdated ? pkg.upgradeCommand : pkg.reinstallCommand) }
                )
                if index < packages.count - 1 {
                    Divider().opacity(0.32)
                }
            }
        }
        .card(padding: 10, radius: 14)
    }

    @ViewBuilder
    private var installedSection: some View {
        HStack(spacing: 6) {
            ForEach(HomebrewInstalledFilter.allCases) { filter in
                let active = model.homebrewInstalledFilter == filter
                Button {
                    model.homebrewInstalledFilter = filter
                } label: {
                    HStack(spacing: 5) {
                        Text(filter.title)
                            .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                        Text("\(installedCount(for: filter))")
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
            Spacer()
            Text(L("%d shown", visibleInstalled.count))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.secondary)
        }

        if visibleInstalled.isEmpty {
            EmptyStateView(
                icon: "tray",
                title: L("No installed packages match"),
                message: topQuery.isEmpty
                    ? L("No Homebrew packages were found in this category.")
                    : L("Try a different search term or switch to the Install tab to search the full Homebrew catalog.")
            )
            .frame(height: 240)
        } else if model.homebrewInstalledFilter == .all && topQuery.isEmpty {
            let casks = visibleInstalled.filter { $0.kind == .cask }
            let explicitFormulae = visibleInstalled.filter { $0.kind == .formula && $0.installedOnRequest }
            let dependencies = visibleInstalled.filter { $0.kind == .formula && !$0.installedOnRequest }

            if !casks.isEmpty {
                sectionHeader(L("Casks (Apps)"), count: casks.count, icon: "shippingbox.fill", tint: Palette.violet)
                installedCard(casks)
            }
            if !explicitFormulae.isEmpty {
                sectionHeader(L("Explicitly Installed Formulae"), count: explicitFormulae.count, icon: "terminal.fill", tint: Palette.blue)
                installedCard(explicitFormulae)
            }
            if !dependencies.isEmpty {
                DisclosureGroup {
                    installedCard(dependencies)
                        .padding(.top, 8)
                } label: {
                    sectionHeader(L("Dependencies"), count: dependencies.count, icon: "link", tint: .secondary)
                }
            }
        } else {
            installedCard(visibleInstalled)
        }
    }

    // MARK: - Install / Catalog tab

    @ViewBuilder
    private var installSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField(L("Search Homebrew formulae & casks (e.g. jq, ffmpeg, raycast)…"), text: $model.homebrewSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .onSubmit {
                            model.searchHomebrew()
                        }
                    if !model.homebrewSearchQuery.isEmpty {
                        Button {
                            model.clearHomebrewSearch()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Palette.cardStrong(scheme))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                )

                Button {
                    model.searchHomebrew()
                } label: {
                    Label(L("Search"), systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.regular)
                .disabled(model.homebrewSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isSearchingHomebrew)
            }

            HStack(spacing: 5) {
                ForEach(HomebrewSearchScope.allCases) { scope in
                    let active = model.homebrewSearchScope == scope
                    Button {
                        model.homebrewSearchScope = scope
                        if model.hasSearchedHomebrew && !model.homebrewSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            model.searchHomebrew()
                        }
                    } label: {
                        Text(scope.title)
                            .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(active ? Palette.accent.opacity(0.16) : Color.primary.opacity(0.05)))
                            .foregroundStyle(active ? Palette.link(scheme) : .secondary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                let trimmed = model.homebrewSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                if HomebrewScanner.isValidPackageToken(trimmed) && !trimmed.isEmpty {
                    let quickKind: HomebrewPackageKind = model.homebrewSearchScope == .casks ? .cask : .formula
                    Button {
                        let directPkg = HomebrewPackage(
                            name: trimmed,
                            fullName: trimmed,
                            kind: quickKind,
                            isInstalled: false,
                            isOutdated: false
                        )
                        model.requestBrewAction(.installPackage(directPkg))
                    } label: {
                        Label(
                            quickKind == .cask ? L("Install Cask \"%@\"", trimmed) : L("Install \"%@\"", trimmed),
                            systemImage: "arrow.down.to.line"
                        )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isBrewBusy)
                }
            }
        }
        .card(padding: 12, radius: 14)

        if model.isSearchingHomebrew {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(L("Searching Homebrew catalog…"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
        } else if model.hasSearchedHomebrew {
            if model.homebrewSearchResults.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: L("No Homebrew packages found"),
                    message: L("Check the spelling or run `brew update` to refresh your local tap catalog.")
                )
                .frame(height: 220)
            } else {
                sectionHeader(L("Search results"), count: model.homebrewSearchResults.count, icon: "sparkle.magnifyingglass", tint: Palette.accent)
                VStack(spacing: 0) {
                    ForEach(Array(model.homebrewSearchResults.enumerated()), id: \.element.id) { index, pkg in
                        HomebrewPackageRow(
                            package: pkg,
                            selected: false,
                            showsCheckbox: false,
                            isBusy: model.isBrewBusy,
                            onToggle: {},
                            onPrimaryAction: pkg.isInstalled
                                ? (pkg.isOutdated ? { model.requestBrewAction(.upgradePackages([pkg])) } : nil)
                                : { model.requestBrewAction(.installPackage(pkg)) },
                            onReinstall: pkg.isInstalled ? { model.requestBrewAction(.reinstallPackage(pkg)) } : nil,
                            onUninstall: pkg.isInstalled ? { model.requestBrewAction(.uninstallPackage(pkg)) } : nil,
                            onTogglePin: (pkg.isInstalled && pkg.kind == .formula) ? { model.togglePin(pkg) } : nil,
                            onInfo: { detailPackage = pkg },
                            onOpenHomepage: { model.openBrewHomepage(pkg) },
                            onCopyCommand: { model.copyBrewCommand(pkg.isInstalled ? pkg.upgradeCommand : pkg.installCommand) }
                        )
                        if index < model.homebrewSearchResults.count - 1 {
                            Divider().opacity(0.32)
                        }
                    }
                }
                .card(padding: 10, radius: 14)
            }
        } else {
            let featuredFormulae = visibleFeatured.filter { $0.kind == .formula }
            let featuredCasks = visibleFeatured.filter { $0.kind == .cask }
            if !featuredFormulae.isEmpty {
                sectionHeader(L("Popular CLI Tools (Formulae)"), count: featuredFormulae.count, icon: "terminal.fill", tint: Palette.blue)
                catalogCard(featuredFormulae)
            }
            if !featuredCasks.isEmpty {
                sectionHeader(L("Popular Mac Apps (Casks)"), count: featuredCasks.count, icon: "shippingbox.fill", tint: Palette.violet)
                catalogCard(featuredCasks)
            }
        }
    }

    private func catalogCard(_ packages: [HomebrewPackage]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(packages.enumerated()), id: \.element.id) { index, pkg in
                HomebrewPackageRow(
                    package: pkg,
                    selected: false,
                    showsCheckbox: false,
                    isBusy: model.isBrewBusy,
                    onToggle: {},
                    onPrimaryAction: pkg.isInstalled
                        ? (pkg.isOutdated ? { model.requestBrewAction(.upgradePackages([pkg])) } : nil)
                        : { model.requestBrewAction(.installPackage(pkg)) },
                    onReinstall: pkg.isInstalled ? { model.requestBrewAction(.reinstallPackage(pkg)) } : nil,
                    onUninstall: pkg.isInstalled ? { model.requestBrewAction(.uninstallPackage(pkg)) } : nil,
                    onTogglePin: (pkg.isInstalled && pkg.kind == .formula) ? { model.togglePin(pkg) } : nil,
                    onInfo: { detailPackage = pkg },
                    onOpenHomepage: { model.openBrewHomepage(pkg) },
                    onCopyCommand: { model.copyBrewCommand(pkg.isInstalled ? pkg.upgradeCommand : pkg.installCommand) }
                )
                if index < packages.count - 1 {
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

// MARK: - Package Row

struct HomebrewPackageRow: View {
    var package: HomebrewPackage
    var selected: Bool
    var showsCheckbox: Bool
    var isBusy: Bool
    var onToggle: () -> Void
    var onPrimaryAction: (() -> Void)?
    var onReinstall: (() -> Void)?
    var onUninstall: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onInfo: () -> Void
    var onOpenHomepage: () -> Void
    var onCopyCommand: () -> Void
    @State private var hovering = false

    private var iconTint: Color {
        if package.isOutdated && !package.isPinned { return Palette.accent }
        return package.kind == .formula ? Palette.blue : Palette.violet
    }

    var body: some View {
        HStack(spacing: 10) {
            if showsCheckbox {
                if package.isOutdated && !package.isPinned {
                    Button(action: onToggle) {
                        CheckCircle(selected: selected)
                    }
                    .buttonStyle(.plain)
                } else {
                    Color.clear.frame(width: 16, height: 16)
                }
            }

            IconTile(symbol: package.kind.symbol, tint: iconTint, size: 30)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(package.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if package.displayName != nil && package.displayName != package.name {
                        Text(package.name)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    Pill(text: package.kind.shortTitle, tint: package.kind == .formula ? Palette.blue : Palette.violet)
                    if package.isPinned {
                        Pill(text: L("Pinned"), icon: "pin.fill", tint: Palette.amber)
                    }
                    if package.isInstalled && package.kind == .formula && !package.installedOnRequest {
                        Pill(text: L("Dependency"), tint: .secondary)
                    }
                    if package.isDeprecated || package.isDisabled {
                        Pill(text: package.isDisabled ? L("Disabled") : L("Deprecated"), tint: Palette.coral)
                    }
                }
                if let desc = package.desc, !desc.isEmpty {
                    Text(desc)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if let tap = package.tap {
                    Text(tap)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(package.versionDisplay)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(package.isOutdated && !package.isPinned ? Palette.accent : .secondary)
                if let tap = package.tap {
                    Text(tap)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }

            if let onPrimaryAction {
                Button(package.isInstalled ? L("Upgrade") : L("Install"), action: onPrimaryAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.small)
                    .disabled(isBusy)
            } else if package.isInstalled && !package.isOutdated {
                Pill(text: L("Installed"), icon: "checkmark", tint: Palette.green)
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
            if let onPrimaryAction {
                Button(package.isInstalled ? L("Upgrade") : L("Install"), action: onPrimaryAction)
            }
            if let onReinstall {
                Button(L("Reinstall"), action: onReinstall)
            }
            if let onTogglePin {
                Button(package.isPinned ? L("Unpin Formula") : L("Pin Formula"), action: onTogglePin)
            }
            Divider()
            Button(L("Copy brew command"), action: onCopyCommand)
            Button(L("Open Homepage"), action: onOpenHomepage)
            Button(L("Show Details"), action: onInfo)
            if let onUninstall {
                Divider()
                Button(L("Uninstall…"), role: .destructive, action: onUninstall)
            }
        }
    }
}

// MARK: - Package Detail Sheet

struct HomebrewPackageDetailSheet: View {
    var package: HomebrewPackage
    @ObservedObject var model: UpdaterModel
    var onClose: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: package.kind.symbol, tint: package.kind == .formula ? Palette.blue : Palette.violet, size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(package.title).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(package.fullName).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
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
                        MetricTile(icon: "checkmark.circle", label: L("Installed"), value: package.installedVersion ?? L("Not installed"), tint: Palette.blue)
                        MetricTile(icon: "arrow.down.circle", label: L("Latest"), value: package.latestVersion ?? "—", tint: package.isOutdated ? Palette.accent : Palette.green)
                        MetricTile(icon: package.kind.symbol, label: L("Type"), value: package.kind.shortTitle, tint: Palette.violet)
                    }

                    if let desc = package.desc, !desc.isEmpty {
                        detailRow(L("Description"), desc)
                    }
                    if let tap = package.tap {
                        detailRow(L("Tap"), tap, monospaced: true)
                    }
                    if let homepage = package.homepage {
                        detailRow(L("Homepage"), homepage.absoluteString, monospaced: true)
                    }
                    if let installedAt = package.installedAt {
                        detailRow(L("Installed on"), Fmt.dateTime(installedAt))
                    }
                    detailRow(
                        L("CLI command"),
                        package.isInstalled ? (package.isOutdated ? package.upgradeCommand : package.reinstallCommand) : package.installCommand,
                        monospaced: true
                    )

                    if !package.dependencies.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L("Dependencies (%d)", package.dependencies.count))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(package.dependencies.joined(separator: ", "))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }

                    if let caveats = package.caveats, !caveats.isEmpty {
                        BannerView(
                            icon: "info.circle.fill",
                            title: L("Homebrew caveats"),
                            message: caveats,
                            tint: Palette.amber
                        )
                    }
                }
                .padding(20)
            }

            Divider()
            HStack(spacing: 8) {
                Menu {
                    Button {
                        model.openBrewHomepage(package)
                    } label: {
                        Label(L("Open Homepage"), systemImage: "safari")
                    }
                    Button {
                        model.copyBrewCommand(package.isInstalled ? package.upgradeCommand : package.installCommand)
                    } label: {
                        Label(L("Copy Command"), systemImage: "doc.on.doc")
                    }
                    if package.isInstalled && package.kind == .formula {
                        Divider()
                        Button {
                            onClose()
                            model.togglePin(package)
                        } label: {
                            Label(package.isPinned ? L("Unpin Formula") : L("Pin Formula"), systemImage: package.isPinned ? "pin.slash" : "pin")
                        }
                        .disabled(model.isBrewBusy)
                    }
                    if package.isInstalled {
                        Divider()
                        Button {
                            onClose()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                model.requestBrewAction(.reinstallPackage(package))
                            }
                        } label: {
                            Label(L("Reinstall"), systemImage: "arrow.clockwise")
                        }
                        .disabled(model.isBrewBusy)
                        Button(role: .destructive) {
                            onClose()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                model.requestBrewAction(.uninstallPackage(package))
                            }
                        } label: {
                            Label(L("Uninstall"), systemImage: "trash")
                        }
                        .disabled(model.isBrewBusy)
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

                if package.isInstalled {
                    if package.isOutdated && !package.isPinned {
                        Button(L("Upgrade")) {
                            onClose()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                model.requestBrewAction(.upgradePackages([package]))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Palette.accent)
                        .fixedSize()
                        .disabled(model.isBrewBusy)
                    }
                } else {
                    Button(L("Install")) {
                        onClose()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            model.requestBrewAction(.installPackage(package))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .fixedSize()
                    .disabled(model.isBrewBusy)
                }
            }
            .padding(16)
        }
        .background(Palette.background(scheme))
        .frame(width: 660, height: 520)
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

// MARK: - Diagnostics Sheet (brew doctor)

struct HomebrewDiagnosticsSheet: View {
    var report: HomebrewDiagnosticsReport
    var onClose: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                IconTile(
                    symbol: report.succeeded ? "checkmark.seal.fill" : "exclamationmark.triangle.fill",
                    tint: report.succeeded ? Palette.green : Palette.amber,
                    size: 36
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(report.title).font(.system(size: 17, weight: .bold, design: .rounded))
                    Text(Fmt.dateTime(report.ranAt)).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Close"), action: onClose).buttonStyle(.bordered)
            }
            .padding(18)
            Divider()
            ScrollView {
                Text(report.output)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(16)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("Copy Output")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report.output, forType: .string)
                }
                .buttonStyle(.bordered)
                Button(L("Done"), action: onClose)
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
            }
            .padding(14)
        }
        .background(Palette.background(scheme))
        .frame(width: 660, height: 480)
    }
}
