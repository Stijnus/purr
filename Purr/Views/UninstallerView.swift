import SwiftUI
import AppKit

struct UninstallerView: View {
    @ObservedObject var model: UninstallerModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailItem: ScanItem?

    private var visibleApps: [AppRecord] {
        model.apps(matching: app.searchText)
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                module: .uninstaller,
                title: L("Uninstaller"),
                message: L("Purr lists apps and matches support files by exact bundle identifier. Shared containers and ambiguous matches are never removed.")
            ) {
                Button {
                    model.startScan()
                } label: {
                    Label(model.lastScan == nil ? L("Scan") : L("Scan Again"), systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.large)
                .disabled(model.isScanning)

                HeaderMoreMenu {
                    Button(L("Add app folder…")) { chooseFolder() }
                    ForEach(model.appFolders, id: \.self) { folder in
                        Button(L("Remove from scan") + ": " + PathDisplay.short(folder)) { model.removeAppFolder(folder) }
                    }
                    Divider()
                    Button(L("Scan for leftovers…")) { model.showLeftovers = true }
                    Button(L("Rescan after uninstaller")) { model.startScan() }
                }
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .contentColumn()
            .padding(.top, 20)
            .padding(.bottom, 12)

            if model.isScanning {
                ScanProgressBar(progress: model.progress, phase: model.phase) { model.cancel() }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 10)
            }

            if model.lastScan == nil && model.apps.isEmpty && !model.isScanning {
                EmptyStateView(
                    icon: "trash.square",
                    title: L("List installed apps"),
                    message: L("Purr reads /Applications, your Applications folder and any folder you add. Nothing is selected by default."),
                    actionTitle: L("Scan installed apps"),
                    action: { model.startScan() }
                )
            } else {
                stats
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 10)
                if !model.selectedRunningApps.isEmpty {
                    let targets = model.selectedRunningApps
                    BannerView(
                        icon: "exclamationmark.triangle.fill",
                        title: L("Running apps"),
                        message: targets.count == 1
                            ? L("%@ is running. Quit it before removing its files, or the removal will be skipped.", targets[0].name)
                            : L("%@ are running. Quit them before removing their files, or the removal will be skipped.", Fmt.list(targets.map(\.name))),
                        tint: Palette.amber,
                        actionTitle: targets.count == 1 ? L("Quit App") : L("Quit %d Apps", targets.count),
                        action: { model.quitRunningApps() }
                    )
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 8)
                }
                if !model.notes.isEmpty {
                    bannerForNotes
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 6)
                }
                if model.isScanning && model.apps.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.large)
                        Text(L("Scanning installed apps…")).font(.system(size: 12, weight: .medium))
                        Text(model.phase).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    appList
                        .contentColumn()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !model.apps.isEmpty {
                SelectionBar(
                    count: model.selectedApps.count,
                    bytes: model.selectedBytes,
                    primaryTitle: L("Review…"),
                    primaryIcon: "checklist",
                    isEnabled: !model.selectedApps.isEmpty && !model.isWorking && !model.isScanning
                ) {
                    model.beginReview()
                } onClear: {
                    model.selectedAppIDs.removeAll()
                }
            }
        }
        .sheet(isPresented: $model.showReview) {
            UninstallerReviewSheet(model: model, onClose: { model.showReview = false })
                .environmentObject(app)
        }
        .sheet(item: $model.confirmation) { request in
            ConfirmationSheet(request: request) {
                switch request.action {
                case .removeApps:
                    model.performConfirmed(request)
                case .moveSelectedToTrash:
                    model.performLeftoverRemoval(request)
                default:
                    model.confirmation = nil
                }
            } onCancel: {
                model.confirmation = nil
            }
        }
        .sheet(item: $model.outcome) { outcome in OutcomeSheet(outcome: outcome) }
        .sheet(item: $detailItem) { item in ItemDetailView(item: item) }
        .sheet(isPresented: $model.showLeftovers) {
            LeftoversSheet(model: model)
                .environmentObject(app)
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast { ToastView(text: toast).padding(.bottom, 70) }
        }
        .task {
            if model.lastScan == nil && model.apps.isEmpty && !model.isScanning { model.startScan() }
        }
    }

    private var stats: some View {
        let selectableIDs = Set(model.selectableApps(in: visibleApps).map(\.id))
        let allSelected = !selectableIDs.isEmpty && selectableIDs.isSubset(of: model.selectedAppIDs)
        let scannedRoots = UninstallerScanner.roots(extraFolders: model.appFolders)
        return SummaryCard(
            label: L("Apps"),
            value: "\(model.apps.count)",
            caption: "\(model.availableApps.count) " + L("can be removed"),
            facts: [
                SummaryFact(icon: "person.crop.circle.badge.exclamationmark", label: L("Running apps"), value: "\(model.runningApps.count)", tint: Palette.amber, help: L("Quit before removing")),
                SummaryFact(icon: "folder", label: L("Scanned folders"), value: "\(scannedRoots.count)", tint: Palette.violet, help: scannedRoots.map { PathDisplay.short($0.path) }.joined(separator: ", "))
            ]
        ) {
            SelectionSummary(
                count: model.selectedApps.count,
                bytes: model.selectedBytes,
                allSelected: allSelected,
                isEnabled: !selectableIDs.isEmpty && !model.isScanning
            ) {
                if allSelected {
                    model.deselectVisibleApps(visibleApps)
                } else {
                    model.selectAllApps(visibleApps)
                }
            }
        }
    }

    private var bannerForNotes: some View {
        InfoNote(
            icon: "shield.lefthalf.filled",
            title: L("Exact identifier match"),
            message: L("Shared containers may contain data from several apps, so Purr leaves them alone.")
        )
    }

    private var appList: some View {
        List(selection: $model.selectedAppIDs) {
            ForEach(visibleApps) { appRecord in
                AppRow(
                    record: appRecord,
                    selected: model.selectedAppIDs.contains(appRecord.id),
                    selectable: model.isSelectable(appRecord),
                    onToggle: { model.toggle(appRecord) },
                    onQuit: { model.quitApp(appRecord) },
                    onVendor: { model.openVendorUninstaller(appRecord) },
                    onInfo: {
                        if let item = model.appItem(appRecord) { detailItem = item }
                    }
                )
                .tag(appRecord.id)
                .selectionDisabled(!model.isSelectable(appRecord))
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if visibleApps.isEmpty && !model.isScanning {
                let isSearching = !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if isSearching {
                    EmptyStateView(icon: "magnifyingglass", title: L("No results"), message: L("Try a different search."))
                } else {
                    EmptyStateView(
                        icon: "app.dashed",
                        title: L("No apps were found"),
                        message: L("Add an app folder from the menu, then scan again."),
                        actionTitle: L("Scan Again"),
                        action: { model.startScan() }
                    )
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Add app folder")
        panel.message = L("Purr lists apps in this folder and matches their support files by exact bundle identifier.")
        if panel.runModal() == .OK, let url = panel.url {
            model.addAppFolder(url)
        }
    }
}

struct AppRow: View {
    var record: AppRecord
    var selected: Bool
    var selectable: Bool
    var onToggle: () -> Void
    var onQuit: () -> Void
    var onVendor: () -> Void
    var onInfo: () -> Void
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 11) {
            Button(action: onToggle) { CheckCircle(selected: selected, enabled: selectable) }
                .buttonStyle(.plain)
                .disabled(!selectable)
            Image(nsImage: NSWorkspace.shared.icon(forFile: record.bundleURL.path))
                .resizable().frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    if record.isSystem { Pill(text: L("Protected"), icon: "lock.fill", tint: .secondary) }
                    if record.isRunning { Pill(text: L("Running"), tint: Palette.amber) }
                    if record.accessError != nil { Pill(text: L("Permission denied"), tint: Palette.coral) }
                    if record.vendorUninstaller != nil { Pill(text: L("Vendor uninstaller"), tint: Palette.violet) }
                }
                Text("\(record.bundleID) · \(L("Version")) \(record.version)")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                Text(record.source).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                if record.isRunning && selectable {
                    Button(L("Quit"), action: onQuit).buttonStyle(.bordered).controlSize(.small)
                }
                if record.vendorUninstaller != nil {
                    Button(L("Open"), action: onVendor).buttonStyle(.bordered).controlSize(.small)
                }
            }
            if !record.associations.isEmpty {
                Text(Fmt.associatedFiles(record.associations.count))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Palette.link(scheme))
                    .frame(minWidth: 108, alignment: .trailing)
            }
            Text(Fmt.bytes(record.size))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .trailing)
            if record.fingerprint != nil {
                ActionIconButton(symbol: "info.circle", help: L("Show Details"), size: 12, action: onInfo)
                    .opacity(hovering ? 1 : 0.55)
            } else {
                Color.clear.frame(width: 24, height: 24)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hovering ? Color.primary.opacity(scheme == .dark ? 0.045 : 0.03) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

struct UninstallerReviewSheet: View {
    @ObservedObject var model: UninstallerModel
    var onClose: () -> Void
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailItem: ScanItem?

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Apps and associated files")).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(L("Select the app and the associated items you want to remove.")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Close"), action: onClose).buttonStyle(.bordered).controlSize(.regular)
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(model.reviewApps) { appRecord in
                        appSection(appRecord)
                    }
                    if model.reviewApps.contains(where: { !$0.sharedContainers.isEmpty }) {
                        BannerView(
                            icon: "person.2.fill",
                            title: L("Shared containers are protected"),
                            message: L("Shared containers may contain data from several apps, so Purr leaves them alone."),
                            tint: Palette.blue
                        )
                    }
                }
                .padding(20)
            }
            Divider()
            HStack(spacing: 8) {
                Button(L("Select All")) { model.selectAllReview() }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(model.reviewApps.isEmpty || model.allReviewSelected)
                .help(L("Select all apps and their associated files, including app data (⌘A)"))
                Button(L("Deselect All")) { model.deselectAllReview() }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(model.reviewAppIDs.isEmpty && model.reviewAssociationIDs.isEmpty)
                .help(L("Deselect all apps and associated files (⌘⇧A)"))
                Spacer()
                Text((model.reviewAppIDs.count == 1 ? L("1 app") : L("%d apps", model.reviewAppIDs.count)) + " · " + Fmt.associatedFiles(model.reviewAssociationIDs.count))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                Button(L("Remove…")) {
                    onClose()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        model.requestRemoval()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.coral)
                .disabled(model.reviewAppIDs.isEmpty)
            }
            .padding(16)
        }
        .background(Palette.background(scheme))
        .frame(width: 760, height: 620)
        .sheet(item: $detailItem) { item in ItemDetailView(item: item) }
    }

    private func appSection(_ appRecord: AppRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { model.toggleReviewApp(appRecord) } label: {
                    CheckCircle(selected: model.reviewAppIDs.contains(appRecord.id))
                }
                .buttonStyle(.plain)
                Image(nsImage: NSWorkspace.shared.icon(forFile: appRecord.bundleURL.path))
                    .resizable().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(appRecord.name).font(.system(size: 14, weight: .bold, design: .rounded))
                        if appRecord.isRunning { Pill(text: L("Running"), tint: Palette.amber) }
                        if appRecord.isSystem { Pill(text: L("Protected"), icon: "lock.fill", tint: .secondary) }
                    }
                    Text("\(appRecord.bundleID) · \(L("Version")) \(appRecord.version) · \(Fmt.bytes(appRecord.size))")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                if appRecord.isRunning {
                    Button(L("Quit App")) { model.quitApp(appRecord) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if appRecord.vendorUninstaller != nil {
                    Button(L("Open Vendor Uninstaller")) { model.openVendorUninstaller(appRecord) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            if let error = appRecord.accessError {
                BannerView(icon: "lock.fill", title: L("Permission denied"), message: error, tint: Palette.coral)
            }
            if appRecord.isRunning {
                BannerView(icon: "exclamationmark.triangle.fill", title: L("Running"), message: L("This app is still running. Quit it and rescan before removing it."), tint: Palette.amber)
            }
            let associations = model.reviewAssociations.filter { $0.bundleID == appRecord.bundleID }
            let bundleSelected = model.reviewApps.contains {
                $0.bundleID == appRecord.bundleID && model.reviewAppIDs.contains($0.id)
            }
            if associations.isEmpty {
                Text(L("No associated files were found. Only the app itself will be removed."))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(associations.enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 9) {
                            Button { model.toggleReviewAssociation(item) } label: {
                                CheckCircle(selected: bundleSelected && model.reviewAssociationIDs.contains(item.id),
                                            enabled: bundleSelected)
                            }
                            .buttonStyle(.plain)
                            .disabled(!bundleSelected)
                            IconTile(symbol: item.category.symbol, tint: Palette.tint(for: item.category), size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text(item.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                    if item.isAppData { Pill(text: L("App data"), tint: Palette.coral) }
                                }
                                Text(item.displayPath).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(Fmt.bytes(item.size)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
                            ActionIconButton(symbol: "info.circle", help: L("Show Details"), size: 11.5) {
                                detailItem = item
                            }
                            ActionIconButton(symbol: "eye.slash", help: L("Add to Ignore List"), size: 11.5) {
                                app.ignore(item)
                                model.reviewAssociations.removeAll { $0.id == item.id }
                                model.reviewAssociationIDs.remove(item.id)
                            }
                        }
                        .padding(.vertical, 5)
                        .padding(.leading, 30)
                        if index < associations.count - 1 {
                            Divider().opacity(0.3)
                        }
                    }
                }
                if associations.contains(where: { $0.isAppData }) {
                    Text(L("This item contains app data. Review it carefully."))
                        .font(.system(size: 10)).foregroundStyle(Palette.coral)
                }
            }
            if !appRecord.sharedContainers.isEmpty {
                Text(L("Shared containers are protected") + ": " + appRecord.sharedContainers.joined(separator: ", "))
                    .font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.primary.opacity(0.035)))
    }
}

struct LeftoversSheet: View {
    @ObservedObject var model: UninstallerModel
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailItem: ScanItem?

    private var confirmedItems: [ScanItem] {
        (model.leftoverReport?.items ?? []).filter { !$0.isDeepScanCandidate }
    }

    private var deepItems: [ScanItem] {
        (model.leftoverReport?.items ?? []).filter { $0.isDeepScanCandidate }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Leftovers from removed apps")).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(model.deepScanLeftovers
                         ? L("Deep scan lists single-location leftovers and matching app-name folders for manual review. Nothing is selected until you tick an item or choose Select All. Removed items always move to the Trash.")
                         : L("Removed apps leave a receipt only if they were installed by an installer. Purr confirms a leftover only when an identifier is clearly unowned and appears in two or more standard locations."))
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle(L("Deep scan"), isOn: Binding(
                    get: { model.deepScanLeftovers },
                    set: { model.setDeepScanLeftovers($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(model.isScanningLeftovers)
                .help(L("Include single-location leftovers and matching app-name folders for manual review."))
                Button(L("Close")) { dismiss() }.buttonStyle(.bordered).controlSize(.regular)
            }
            .padding(20)
            Divider()
            if model.isScanningLeftovers {
                VStack(spacing: 0) {
                    ScanProgressBar(progress: model.leftoverProgress, phase: model.leftoverPhase) {
                        model.cancelLeftoverScan()
                    }
                    .padding(20)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let report = model.leftoverReport {
                if report.items.isEmpty {
                    EmptyStateView(
                        icon: "checkmark.seal",
                        title: model.deepScanLeftovers ? L("No leftovers were found.") : L("No confirmed leftovers were found."),
                        message: model.deepScanLeftovers
                            ? L("Shared helpers and unmounted links stay informational so Purr never removes active infrastructure.")
                            : L("Turn on Deep scan to also review single-location leftovers and matching app-name folders.")
                    )
                } else {
                    List(selection: $model.leftoverSelectedIDs) {
                        if !confirmedItems.isEmpty {
                            Section {
                                ForEach(confirmedItems) { item in leftoverRow(item) }
                            } header: {
                                Text(L("Confirmed leftovers")).font(.system(size: 11.5, weight: .semibold)).textCase(nil)
                            }
                        }
                        if !deepItems.isEmpty {
                            Section {
                                ForEach(deepItems) { item in leftoverRow(item) }
                            } header: {
                                Text(L("Deep scan candidates")).font(.system(size: 11.5, weight: .semibold)).textCase(nil)
                            } footer: {
                                Text(L("Select All includes these candidates. Review each path before moving it to the Trash."))
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                }
            } else {
                EmptyStateView(icon: "questionmark.folder", title: L("Scan for leftovers…"), message: L("Purr looks for identifiers that no installed app claims and that appear in two or more standard locations."), actionTitle: L("Scan for leftovers…"), action: { model.startLeftoverScan() })
            }
            Divider()
            HStack {
                if model.leftoverReport != nil {
                    Button(L("Scan Again")) { model.startLeftoverScan() }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(model.isScanningLeftovers)
                }
                Spacer()
                if !model.isScanningLeftovers, !model.leftoverItems.isEmpty {
                    Button(model.allLeftoversSelected ? L("Deselect All") : L("Select All")) {
                        model.toggleAllLeftovers()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .help(model.allLeftoversSelected
                          ? L("Deselect all listed leftovers (⌘⇧A)")
                          : L("Select all listed leftovers (⌘A)"))
                }
                Button(L("Move to Trash…")) {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        model.requestLeftoverRemoval()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.coral)
                .disabled(model.leftoverSelectedIDs.isEmpty || model.isScanningLeftovers)
            }
            .padding(16)
        }
        .background(Palette.background(scheme))
        .frame(width: 720, height: 560)
        .sheet(item: $detailItem) { item in ItemDetailView(item: item) }
        .task {
            if model.leftoverReport == nil && !model.isScanningLeftovers { model.startLeftoverScan() }
        }
    }

    private func leftoverRow(_ item: ScanItem) -> some View {
        ScanItemRow(
            item: item,
            selected: model.leftoverSelectedIDs.contains(item.id),
            selectable: true,
            showLocation: true,
            onToggle: {
                if model.leftoverSelectedIDs.contains(item.id) { model.leftoverSelectedIDs.remove(item.id) } else { model.leftoverSelectedIDs.insert(item.id) }
            },
            onReveal: { FileSafety.revealInFinder(item.url) },
            onInfo: { detailItem = item },
            onIgnore: { app.ignore(item) }
        )
        .tag(item.id)
        .listRowBackground(Color.clear)
    }
}
