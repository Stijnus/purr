import SwiftUI

struct PrivacyView: View {
    @ObservedObject var model: PrivacyModel
    @State private var refreshOnReturn = false
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailItem: ScanItem?
    @State private var showSkipped = false
    @State private var showTCC = false

    private var visible: [ScanItem] {
        model.filteredItems(query: app.searchText).filter { $0.category != .recentItems }
    }

    private var locations: [(String, [ScanItem])] {
        Dictionary(grouping: visible, by: { $0.location })
            .map { ($0.key, $0.value.sorted { lhs, rhs in
                if lhs.category != rhs.category { return PrivacyScanner.categoryOrder(lhs.category) < PrivacyScanner.categoryOrder(rhs.category) }
                return lhs.size > rhs.size
            }) }
            .sorted { $0.0 < $1.0 }
    }

    private var categoriesPresent: [ItemCategory] {
        let set = Set(model.items.map { $0.category })
        return [.browserCache, .cookies, .websiteData, .browsingHistory, .downloadHistory].filter { set.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                module: .privacy,
                title: L("Privacy"),
                message: L("Purr lists browser caches, cookies, history and download history. Passwords and saved credentials are never read. Clearing site data can sign you out of websites.")
            ) {
                Button {
                    model.startScan()
                } label: {
                    Label(model.report == nil ? L("Scan") : L("Scan Again"), systemImage: "hand.raised")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.large)
                .disabled(model.isScanning)
                HeaderMoreMenu(helpText: L("More")) {
                    Section(L("Passwords & credentials")) {
                        ForEach(Array(Set(model.profiles.map { $0.browser })).sorted { $0.displayName < $1.displayName }) { browser in
                            Button(browser.displayName) {
                                model.openPasswordSettings(browser)
                            }
                        }
                    }
                    Divider()
                    Button(L("Open Privacy Settings")) {
                        refreshOnReturn = true; SystemActions.openPrivacySettings()
                    }
                }
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .contentColumn()
            .padding(.top, 20)
            .padding(.bottom, 12)

            if !model.isScanning, let entry = model.report?.firstUnreadable {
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

            if model.report != nil {
                stats
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 10)
                if !model.profiles.isEmpty {
                    profileStrip
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 8)
                }
                recentStrip
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 8)
                if !model.tccCategories.isEmpty {
                    tccStrip
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 8)
                }
                HStack(spacing: 8) {
                    Menu {
                        Button(L("All categories")) { model.categoryFilter = nil }
                        ForEach(categoriesPresent, id: \.self) { category in
                            Button(category.title) { model.categoryFilter = category }
                        }
                    } label: {
                        Label(model.categoryFilter?.title ?? L("All categories"), systemImage: "line.3.horizontal.decrease.circle")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    Button { showSkipped = true } label: { Label(L("Skipped") + " \(model.skipped.count)", systemImage: "minus.circle") }
                        .buttonStyle(.bordered).controlSize(.small)
                    Spacer()
                    let selectableVisibleIDs = Set(visible.filter { model.isSelectable($0) }.map(\.id))
                    let allVisibleSelected = !selectableVisibleIDs.isEmpty && selectableVisibleIDs.isSubset(of: model.selectedIDs)
                    Button {
                        if allVisibleSelected {
                            model.deselectVisible(query: app.searchText)
                        } else {
                            model.selectAll(query: app.searchText)
                        }
                    } label: {
                        Label(allVisibleSelected ? L("Deselect All") : L("Select All"), systemImage: allVisibleSelected ? "xmark.circle" : "checkmark.circle")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(selectableVisibleIDs.isEmpty)
                    .help(allVisibleSelected
                          ? L("Deselect all visible items (⌘⇧A)")
                          : L("Select all visible items (⌘A)"))
                }
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.bottom, 6)
                resultsList
                    .contentColumn()
            } else if !model.isScanning {
                EmptyStateView(
                    icon: "hand.raised",
                    title: L("Scan browser data"),
                    message: L("Browsers are read where their profiles are available. Safari data is protected by macOS and may require permission."),
                    actionTitle: L("Scan browser data"),
                    action: { model.startScan() }
                )
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.report != nil {
                let selected = model.selectedItems()
                SelectionBar(
                    count: selected.count,
                    bytes: selected.reduce(0) { $0 + $1.size },
                    primaryTitle: L("Clear"),
                    primaryIcon: "eraser",
                    isDestructive: true,
                    isEnabled: !selected.isEmpty && !model.isWorking && !model.isScanning
                ) {
                    model.requestClear()
                } onClear: {
                    model.deselectAll()
                }
            }
        }
        .sheet(item: $model.confirmation) { request in
            ConfirmationSheet(request: request) { model.performClear(request) } onCancel: { model.confirmation = nil }
        }
        .sheet(item: $model.outcome) { outcome in OutcomeSheet(outcome: outcome) }
        .sheet(item: $detailItem) { item in ItemDetailView(item: item) }
        .sheet(isPresented: $showSkipped) { SkippedSheet(skipped: model.skipped) }
        .overlay(alignment: .bottom) {
            if let toast = model.toast { ToastView(text: toast).padding(.bottom, 70) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard refreshOnReturn else { return }
            refreshOnReturn = false
            if !model.isScanning { model.startScan() }
        }
        .task {
            if model.report == nil && !model.isScanning { model.startScan() }
        }
    }

    private var stats: some View {
        let cache = bytes(for: .browserCache)
        let cookies = bytes(for: .cookies) + bytes(for: .websiteData)
        let history = bytes(for: .browsingHistory)
        let downloads = bytes(for: .downloadHistory)
        let activeProfiles = model.profiles.filter(\.hasProfile)
        let caption: String = {
            if let first = activeProfiles.first {
                let firstLabel = first.profileName == first.browser.displayName
                    ? first.browser.displayName
                    : "\(first.browser.displayName) — \(first.profileName)"
                return activeProfiles.count == 1
                    ? firstLabel
                    : L("%@ (+%d more)", firstLabel, activeProfiles.count - 1)
            }
            return L("No supported browser profile was found.")
        }()
        return SummaryCard(
            label: L("Browser data"),
            value: Fmt.bytes(cache + cookies + history + downloads),
            caption: caption,
            facts: [
                SummaryFact(icon: "shippingbox", label: L("Cache"), value: Fmt.bytes(cache), tint: Palette.blue, help: L("Clearing cache does not sign you out.")),
                SummaryFact(icon: "cylinder.split.1x2.fill", label: L("Cookies & site data"), value: Fmt.bytes(cookies), tint: Palette.amber, help: L("Cookies will sign you out")),
                SummaryFact(icon: "clock.arrow.circlepath", label: L("Browsing history"), value: Fmt.bytes(history), tint: Palette.violet, help: L("Local history only")),
                SummaryFact(icon: "globe", label: L("Profiles"), value: "\(activeProfiles.count)", tint: Palette.accent)
            ]
        )
    }

    private func bytes(for category: ItemCategory) -> Int64 {
        model.items.filter { $0.category == category && !$0.isInformational && !$0.isProtected }.reduce(0) { $0 + $1.size }
    }

    private var profileStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.profiles) { profile in
                    HStack(spacing: 8) {
                        IconTile(
                            symbol: profile.browser == .safari ? "safari" : (profile.browser.isGecko ? "flame" : "globe"),
                            tint: profile.isRunning ? Palette.amber : Palette.accent,
                            size: 24
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(profile.profileName == profile.browser.displayName ? profile.browser.displayName : "\(profile.browser.displayName) — \(profile.profileName)")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Text(profile.isRunning ? L("Running") : L("Available"))
                                .font(.system(size: 10))
                                .foregroundStyle(profile.isRunning ? Palette.amberText(scheme) : .secondary)
                        }
                        if profile.isRunning {
                            Button(L("Quit")) {
                                model.quitBrowser(profile.browser)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(L("Quit %@", profile.browser.displayName))
                        }
                        ActionIconButton(symbol: "key", help: L("Open Password Settings"), size: 11) {
                            model.openPasswordSettings(profile.browser)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Palette.card(scheme))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                            )
                    )
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var recentStrip: some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: "clock.fill", tint: Palette.amber, size: 30)
            VStack(alignment: .leading, spacing: 2.5) {
                Text(L("Recent items")).font(.system(size: 12, weight: .semibold))
                Text(L("Recent items are managed by macOS. Open Finder or the Apple menu to review and clear them."))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.recentItems.isEmpty {
                    Text(model.recentItems.map { "\($0.name) \($0.count)" }.joined(separator: " · "))
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button(L("Open Finder")) { refreshOnReturn = true; SystemActions.openFinderHome() }
                Button(L("Open Desktop & Dock Settings")) { refreshOnReturn = true; SystemActions.openSettings(.desktopDock) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Palette.amber.opacity(scheme == .dark ? 0.10 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.amber.opacity(scheme == .dark ? 0.24 : 0.16), lineWidth: 1))
    }

    private var tccStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { showTCC.toggle() }
            } label: {
                HStack(spacing: 10) {
                    IconTile(symbol: "hand.raised.square.fill", tint: Palette.violet, size: 28)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(L("macOS Privacy Permissions")).font(.system(size: 12, weight: .semibold))
                        Text(L("Jump straight to Camera, Microphone, Screen Recording, Accessibility and Full Disk Access in System Settings."))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: showTCC ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showTCC {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 185), spacing: 8)], spacing: 8) {
                    ForEach(model.tccCategories) { cat in
                        Button {
                            refreshOnReturn = true
                            if !SystemActions.open(cat.settingsURL) {
                                SystemActions.openPrivacySettings()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: cat.symbol)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Palette.violet)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(cat.title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(cat.readable && !cat.grantedApps.isEmpty
                                         ? (cat.grantedApps.count == 1 ? L("1 app allowed") : L("%d apps allowed", cat.grantedApps.count))
                                         : L("Open in System Settings"))
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.card(scheme)))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.stroke(scheme), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help(cat.grantedApps.isEmpty ? cat.title : cat.grantedApps.joined(separator: ", "))
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Palette.violet.opacity(scheme == .dark ? 0.10 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Palette.violet.opacity(scheme == .dark ? 0.24 : 0.14), lineWidth: 1))
    }

    private var resultsList: some View {
        List(selection: $model.selectedIDs) {
            ForEach(locations, id: \.0) { location in
                Section {
                    let grouped = Dictionary(grouping: location.1, by: { $0.category })
                    ForEach(categoriesPresent.filter { grouped[$0] != nil }, id: \.self) { category in
                        categoryRow(category, items: grouped[category] ?? [])
                        ForEach(grouped[category] ?? []) { item in
                            ScanItemRow(
                                item: item,
                                selected: model.selectedIDs.contains(item.id),
                                selectable: model.isSelectable(item),
                                showLocation: false,
                                onToggle: { model.toggle(item) },
                                onReveal: { FileSafety.revealInFinder(item.url) },
                                onInfo: { detailItem = item },
                                onIgnore: { app.ignore(item) }
                            )
                            .tag(item.id)
                            .selectionDisabled(!model.isSelectable(item))
                            .listRowBackground(Color.clear)
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        IconTile(symbol: "globe", tint: Palette.accent, size: 24)
                        Text(location.0).font(.system(size: 12, weight: .semibold))
                        Text("\(location.1.count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.primary.opacity(0.06)))
                        Spacer()
                        let clearableBytes = location.1.filter { !$0.isInformational && !$0.isProtected }.reduce(0) { $0 + $1.size }
                        let totalBytes = location.1.reduce(0) { $0 + $1.size }
                        Text(Fmt.bytes(clearableBytes > 0 ? clearableBytes : totalBytes))
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .textCase(nil)
                    .padding(.vertical, 4)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if visible.isEmpty {
                let isSearching = !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.categoryFilter != nil
                EmptyStateView(
                    icon: isSearching ? "magnifyingglass" : "checkmark.seal",
                    title: isSearching ? L("No results") : L("All clean"),
                    message: isSearching ? L("Try a different search.") : L("No browser data was found.")
                )
            }
        }
    }

    private func categoryRow(_ category: ItemCategory, items: [ScanItem]) -> some View {
        HStack(spacing: 6) {
            IconTile(symbol: category.symbol, tint: Palette.tint(for: category), size: 20)
            Text(category.title).font(.system(size: 10, weight: .semibold))
            Text("\(items.count)").font(.system(size: 9)).foregroundStyle(.secondary)
            Spacer()
            if category == .cookies || category == .websiteData {
                Text(L("Cookies will sign you out")).font(.system(size: 9)).foregroundStyle(Palette.amberText(scheme))
            } else if category == .downloadHistory {
                Text(L("Downloads stay on disk")).font(.system(size: 9)).foregroundStyle(Palette.green)
            }
        }
        .padding(.leading, 26)
        .padding(.vertical, 2)
        .selectionDisabled(true)
        .listRowBackground(Color.clear)
    }
}

extension BrowserKind: Identifiable {
    var id: String { rawValue }
}
