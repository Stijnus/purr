import SwiftUI
import AppKit

struct DiskCleanupView: View {
    @ObservedObject var model: DiskCleanupModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailItem: ScanItem?
    @State private var showSkipped = false
    @State private var showDrivePicker = false

    private var visibleItems: [ScanItem] {
        model.filteredItems(query: app.searchText)
    }

    private var groups: [CategoryGroup] {
        let order = ItemCategory.allCases
        return order.compactMap { category in
            let items = visibleItems.filter { $0.category == category }
            guard !items.isEmpty else { return nil }
            let sorted: [ScanItem]
            if category == .largeFile || (category == .projectArtifact && model.mode == .projectArtifacts) {
                // Respect the user's chosen Large Files or Projects sort order.
                sorted = items
            } else {
                sorted = items.sorted {
                    if $0.location != $1.location { return $0.location < $1.location }
                    return $0.size > $1.size
                }
            }
            return CategoryGroup(category: category, items: sorted)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            modeTabs
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.bottom, 10)

            if !model.isScanning, let entry = model.report?.firstUnreadable, model.mode != .spaceMap {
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

            if model.mode == .spaceMap {
                spaceMapBody
            } else {
                modeBanner
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, model.mode == .cleanup ? 0 : 10)
                if model.mode == .largeFiles {
                    largeFileFilterBar
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 8)
                } else if model.mode == .projectArtifacts {
                    projectArtifactsFilterBar
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 8)
                }
                if let report = model.report {
                    stats(report)
                        .padding(.horizontal, Layout.horizontalPadding)
                        .contentColumn()
                        .padding(.bottom, 10)
                    resultsList
                        .contentColumn()
                } else if !model.isScanning {
                    emptyViewForMode
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.mode != .spaceMap && model.report != nil {
                bottomBar
            }
        }
        .sheet(item: $model.confirmation) { request in
            ConfirmationSheet(request: request) {
                model.performConfirmed(request)
            } onCancel: {
                model.confirmation = nil
            }
        }
        .sheet(item: $model.outcome) { outcome in
            OutcomeSheet(outcome: outcome)
        }
        .sheet(item: $detailItem) { item in
            ItemDetailView(item: item)
        }
        .sheet(isPresented: $showSkipped) {
            SkippedSheet(skipped: model.mode == .spaceMap ? model.spaceMapSkipped : model.skipped)
        }
        .sheet(isPresented: $showDrivePicker) {
            DrivePickerSheet(volumes: model.driveChoices) { volume in
                showDrivePicker = false
                model.startExternalScan(volume)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(text: toast).padding(.bottom, 70)
            }
        }
        .onAppear {
            model.refreshDrives()
            if model.mode != .largeFiles && model.minimumSizeMB != Int64(app.settings.largeFileThresholdMB) {
                model.minimumSizeMB = Int64(app.settings.largeFileThresholdMB)
            }
        }
    }

    @ViewBuilder
    private var emptyViewForMode: some View {
        switch model.mode {
        case .projectArtifacts:
            EmptyStateView(
                icon: "chevron.left.forwardslash.chevron.right",
                title: L("Find unused project build & dependency folders"),
                message: L("Scans your coding folders recursively for regenerable node_modules, target, .build, .venv, Pods, .next and similar folders from inactive projects. Nothing is deleted without confirmation."),
                actionTitle: L("Scan Code Projects"),
                action: { model.startProjectArtifactsScan(root: model.projectArtifactsRoot) }
            )
        case .largeFiles:
            EmptyStateView(
                icon: "doc.zipper",
                title: L("Find large files"),
                message: L("Choose a folder to look for large files by size, type and age. Nothing is selected automatically."),
                actionTitle: L("Choose Folder…"),
                action: { chooseLargeFileFolder() }
            )
        case .external:
            EmptyStateView(
                icon: "externaldrive",
                title: L("Inspect an external drive"),
                message: L("Review an external drive's Trash and temporary files before cleaning."),
                actionTitle: L("Scan external drive…"),
                action: { openExternalPicker() }
            )
        default:
            EmptyStateView(
                icon: "internaldrive",
                title: L("Scan your Mac to see what can go."),
                message: L("Read-only scan covering caches, developer & AI tool caches, unused project files (node_modules, target, .venv), old installers, logs, crash reports and Trash. Nothing changes until you confirm."),
                actionTitle: L("Scan for junk"),
                action: { model.startScan() }
            )
        }
    }

    @ViewBuilder
    private var spaceMapBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let rootNode = model.spaceMapNode {
                    DiskSpaceMapView(
                        rootNode: rootNode,
                        truncated: model.spaceMapTruncated,
                        scannedAt: model.spaceMapScannedAt,
                        activePath: $model.spaceMapActivePath,
                        onTrashNode: { node in model.requestTrashMapNode(node) },
                        onChooseFolder: { chooseSpaceMapFolder() },
                        onRescan: { model.startSpaceMapScan() }
                    )
                } else if !model.isScanning {
                    EmptyStateView(
                        icon: "circle.dashed.inset.filled",
                        title: L("Visual Disk Space Map"),
                        message: L("Explore what is using storage with an interactive Sunburst or Treemap view. Drill into folders, preview with Quick Look, and move unwanted files to the Trash."),
                        actionTitle: L("Map Home Folder"),
                        action: { model.startSpaceMapScan(root: AppPaths.home) }
                    )
                    .frame(height: 360)
                }
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.bottom, 24)
            .contentColumn()
        }
    }

    private var modeTabs: some View {
        HStack(spacing: 6) {
            modePill(.cleanup, title: L("Cleanup"), symbol: "sparkles") {
                model.selectCleanupMode()
            }
            modePill(.projectArtifacts, title: L("Projects"), symbol: "chevron.left.forwardslash.chevron.right") {
                model.selectProjectArtifactsMode()
            }
            modePill(.largeFiles, title: L("Large files"), symbol: "doc.zipper") {
                model.selectLargeFilesMode()
            }
            modePill(.spaceMap, title: L("Space Map"), symbol: "circle.dashed.inset.filled") {
                model.selectSpaceMapMode()
            }
            modePill(.external, title: L("External drive"), symbol: "externaldrive") {
                openExternalPicker()
            }
            Spacer()
            if model.mode == .spaceMap {
                quickMapButton(title: L("Home"), url: AppPaths.home)
                quickMapButton(title: L("Downloads"), url: AppPaths.home.appendingPathComponent("Downloads"))
                quickMapButton(title: "Library", url: AppPaths.library)
            }
        }
    }

    private func quickMapButton(title: String, url: URL) -> some View {
        let isCurrent = FileSafety.canonicalPath(model.spaceMapRoot.path) == FileSafety.canonicalPath(url.path)
        let cached = model.isSpaceMapCached(for: url)
        return Button {
            model.selectSpaceMapMode(root: url, forceRescan: false)
        } label: {
            HStack(spacing: 4) {
                if cached {
                    Image(systemName: isCurrent ? "checkmark.circle.fill" : "clock.arrow.circlepath")
                        .font(.system(size: 9))
                        .foregroundStyle(isCurrent ? Palette.accent : .secondary)
                }
                Text(title)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func modePill(_ target: DiskCleanupModel.Mode, title: String, symbol: String, action: @escaping () -> Void) -> some View {
        let active = model.mode == target
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11, weight: active ? .semibold : .medium))
            }
            .foregroundStyle(active ? Color.white : Color.primary.opacity(0.78))
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? Palette.accent : Palette.card(scheme))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(active ? Color.clear : Palette.stroke(scheme), lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
    }

    private var projectArtifactsFilterBar: some View {
        HStack(spacing: 8) {
            Picker(L("Inactivity"), selection: $model.projectArtifactAge) {
                ForEach(ProjectArtifactAge.allCases) { age in Text(age.title).tag(age) }
            }
            .labelsHidden()
            .frame(width: 158)

            Picker(L("Sort"), selection: $model.projectArtifactSort) {
                ForEach(ProjectArtifactSort.allCases) { sort in Text(sort.title).tag(sort) }
            }
            .labelsHidden()
            .frame(width: 150)

            Button(L("Choose Folder…")) {
                chooseProjectArtifactsFolder()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isScanning)

            if model.projectArtifactsRoot != nil {
                Button(L("Default Folders")) {
                    model.startProjectArtifactsScan(root: nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isScanning)
            }

            Spacer()
            Button(L("Scan Again")) {
                model.startProjectArtifactsScan(root: model.projectArtifactsRoot)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isScanning)
        }
    }

    private var largeFileFilterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker(L("Minimum size"), selection: Binding(
                    get: { Int(model.minimumSizeMB) },
                    set: { model.minimumSizeMB = Int64($0); app.settings.largeFileThresholdMB = $0 }
                )) {
                    ForEach([10, 50, 100, 500, 1_000], id: \.self) { value in
                        Text("\(value) MB+").tag(value)
                    }
                }
                .labelsHidden()
                .frame(width: 96)

                Picker(L("Type"), selection: $model.largeFileType) {
                    ForEach(LargeFileType.allCases) { kind in Text(kind.title).tag(kind) }
                }
                .labelsHidden()
                .frame(width: 118)

                Picker(L("Age"), selection: $model.largeFileAge) {
                    ForEach(LargeFileAge.allCases) { age in Text(age.title).tag(age) }
                }
                .labelsHidden()
                .frame(width: 138)

                Picker(L("Sort"), selection: $model.largeFileSort) {
                    ForEach(LargeFileSort.allCases) { sort in Text(sort.title).tag(sort) }
                }
                .labelsHidden()
                .frame(width: 118)

                Toggle(L("Include ~/Library"), isOn: $model.largeFileIncludeLibrary)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))

                Spacer()
                Button(L("Scan Again")) {
                    if let root = model.largeFileRoot {
                        model.startLargeFileScan(root: root, minimumMB: model.minimumSizeMB)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isScanning)
            }
        }
    }

    private var header: some View {
        let title: String
        let message: String
        switch model.mode {
        case .projectArtifacts:
            title = L("Unused project files")
            message = L("Find heavy regenerable folders (node_modules, target, .build, .venv, Pods, .next) inside inactive coding projects. Moves safely to Trash.")
        case .largeFiles:
            title = L("Large files")
            message = L("Find your largest files by size, type and age. Preview with Quick Look, move to Trash, or offload to an external drive.")
        case .spaceMap:
            title = L("Disk Space Map")
            message = L("Interactive visual breakdown of where your storage went. System folders stay view-only.")
        case .external:
            title = L("External drive")
            message = L("Inspect Trash and temporary files on a connected external drive.")
        case .cleanup:
            title = L("Disk Cleanup")
            message = L("Caches, developer & AI tool caches, unused project files (node_modules, target, .venv), old installers, logs, crash reports and temporary files.")
        }
        return ModuleHeader(module: .disk, title: title, message: message) {
            Button {
                model.startScan()
            } label: {
                Label(model.mode == .spaceMap ? L("Rescan Map") : (model.report == nil ? L("Scan") : L("Scan Again")), systemImage: "sparkle.magnifyingglass")
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
            .controlSize(.large)
            .disabled(model.isScanning)

            HeaderMoreMenu {
                Button(L("Scan for junk")) { model.switchToCleanup() }
                Divider()
                Button(L("Scan code projects…")) { chooseProjectArtifactsFolder() }
                Button(L("Large files…")) { chooseLargeFileFolder() }
                Button(L("Map custom folder…")) { chooseSpaceMapFolder() }
                Button(L("Scan external drive…")) { openExternalPicker() }
                if model.mode != .cleanup {
                    Divider()
                    Button(L("Close")) { model.selectCleanupMode() }
                }
            }
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .contentColumn()
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var modeBanner: some View {
        if model.mode == .projectArtifacts {
            let scopeLabel = model.projectArtifactsRoot.map { PathDisplay.short($0.path) }
                ?? L("Developer, Projects, Code, Documents & Desktop")
            BannerView(
                icon: "chevron.left.forwardslash.chevron.right",
                title: L("Project artifacts in %@", scopeLabel),
                message: L("Shows verified regenerable folders (node_modules, target, .build, .venv, Pods, .next) sorted by size or project inactivity. Source code is never touched."),
                tint: Palette.violet,
                actionTitle: L("Choose Folder…"),
                action: { chooseProjectArtifactsFolder() }
            )
        } else if model.mode == .largeFiles, let root = model.largeFileRoot {
            BannerView(
                icon: "doc.zipper",
                title: L("Large files in %@", root.lastPathComponent),
                message: L("Minimum size") + ": " + "\(model.minimumSizeMB) MB · " + L("Nothing is selected by default."),
                tint: Palette.violet,
                actionTitle: L("Choose Folder…"),
                action: { chooseLargeFileFolder() }
            )
        } else if model.mode == .external, let volume = model.externalVolume {
            BannerView(
                icon: "externaldrive.fill",
                title: volume.name,
                message: L("Items on an external drive are never selected automatically. Review the volume, Trash and temporary files before cleaning."),
                tint: Palette.blue,
                actionTitle: L("Close"),
                action: { model.selectCleanupMode() }
            )
        }
    }

    private func stats(_ report: ScanReport) -> some View {
        let filteredEstimate: Int64 = model.mode == .projectArtifacts
            ? visibleItems.filter { model.isSelectable($0) }.reduce(0) { $0 + $1.size }
            : model.estimatedBytes
        let found = model.mode == .projectArtifacts
            ? visibleItems.filter { model.isSelectable($0) }.count
            : model.items.filter {
                ($0.category != .trash || $0.isExternal) && !$0.isInformational && !$0.isProtected && !$0.isDeepScanCandidate
            }.count
        let selectableIDs = Set(visibleItems.filter { model.isSelectable($0) }.map(\.id))
        let allSelected = !selectableIDs.isEmpty && selectableIDs.isSubset(of: model.selectedIDs)
        let selected = model.selectedItems()
        let trashUnreadable = model.skipped.contains { $0.category == .trash && $0.unreadable == true }
        let trashValue = trashUnreadable ? "—" : Fmt.bytes(model.trashBytes)
        var facts = [
            SummaryFact(icon: "trash.circle", label: L("Trash"), value: trashValue, tint: Palette.amber, help: trashUnreadable ? L("Permission denied") : nil),
            SummaryFact(icon: "minus.circle", label: L("Skipped"), value: "\(model.skipped.count)", tint: Palette.amber, help: L("Skipped with a reason"), action: { showSkipped = true })
        ]
        if let volume = app.diskUsage, volume.purgeable >= 100_000_000 {
            facts.append(SummaryFact(
                icon: "sparkles.rectangle.stack",
                label: L("Purgeable"),
                value: Fmt.bytes(volume.purgeable),
                tint: Palette.blue,
                help: L("APFS space macOS reclaims automatically (local snapshots & system caches).")
            ))
        }
        return SummaryCard(
            label: L("Estimated removable"),
            value: Fmt.bytes(filteredEstimate),
            caption: found == 1 ? L("1 item found") : L("%d items found", found),
            facts: facts
        ) {
            SelectionSummary(
                count: selected.count,
                bytes: selected.reduce(0) { $0 + $1.size },
                allSelected: allSelected,
                isEnabled: !selectableIDs.isEmpty && !model.isScanning
            ) {
                if allSelected {
                    model.deselectVisible(query: app.searchText)
                } else {
                    model.selectAll(query: app.searchText)
                }
            }
        }
    }

    private var resultsList: some View {
        List(selection: $model.selectedIDs) {
            ForEach(groups) { group in
                Section {
                    if group.category == .largeFile || (group.category == .projectArtifact && model.mode == .projectArtifacts) {
                        ForEach(group.items) { item in
                            ScanItemRow(
                                item: item,
                                selected: model.selectedIDs.contains(item.id),
                                selectable: model.isSelectable(item),
                                showLocation: true,
                                onToggle: { model.toggle(item) },
                                onReveal: { FileSafety.revealInFinder(item.url) },
                                onInfo: { detailItem = item },
                                onIgnore: { app.ignore(item) }
                            )
                            .tag(item.id)
                            .selectionDisabled(!model.isSelectable(item))
                            .listRowBackground(Color.clear)
                        }
                    } else {
                        let locations = Dictionary(grouping: group.items, by: { $0.location })
                        ForEach(locations.keys.sorted(), id: \.self) { location in
                            locationRow(location, items: locations[location] ?? [])
                            ForEach(locations[location] ?? []) { item in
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
                    }
                } header: {
                    categoryHeader(group)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .background(Palette.background(scheme))
        .overlay {
            if visibleItems.isEmpty {
                let isSearching = !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let isProjectFilterEmpty = model.mode == .projectArtifacts && !model.items.isEmpty && model.projectArtifactAge != .all
                EmptyStateView(
                    icon: isSearching ? "magnifyingglass" : "checkmark.seal",
                    title: isSearching ? L("No results") : (isProjectFilterEmpty ? L("No inactive project folders match") : L("All clean")),
                    message: isSearching
                        ? L("Try a different search.")
                        : (isProjectFilterEmpty
                           ? L("Found %d project artifact folders overall, but all were active more recently than the selected inactivity filter.", model.items.count)
                           : L("Purr found nothing to remove.")),
                    actionTitle: isProjectFilterEmpty ? L("Show All Projects") : nil,
                    action: isProjectFilterEmpty ? { model.projectArtifactAge = .all } : nil
                )
            }
        }
    }

    private func categoryHeader(_ group: CategoryGroup) -> some View {
        HStack(spacing: 8) {
            IconTile(symbol: group.category.symbol, tint: Palette.tint(for: group.category), size: 24)
            Text(group.category.title).font(.system(size: 12, weight: .semibold))
            Text("\(group.items.count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.primary.opacity(0.06)))
            Spacer()
            Text(Fmt.bytes(group.items.reduce(0) { $0 + $1.size }))
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .textCase(nil)
        .padding(.vertical, 4)
    }

    private func locationRow(_ location: String, items: [ScanItem]) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder").font(.system(size: 9)).foregroundStyle(.tertiary)
            Text(location).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            Text("\(items.count)").font(.system(size: 9)).foregroundStyle(.tertiary)
            Spacer()
        }
        .padding(.leading, 26)
        .padding(.vertical, 1)
        .selectionDisabled(true)
        .listRowBackground(Color.clear)
    }

    private var bottomBar: some View {
        let localTrash = model.trashItems.filter { !$0.isExternal }
        let selected = model.selectedItems()
        return VStack(spacing: 0) {
            if model.mode == .cleanup && !localTrash.isEmpty {
                DeleteTrashBar(
                    count: localTrash.count,
                    bytes: localTrash.reduce(0) { $0 + $1.size },
                    isEnabled: !model.isScanning && !model.isWorking
                ) {
                    model.requestEmptyTrash()
                }
                .padding(.horizontal, Layout.horizontalPadding)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .contentColumn()
                .background(Palette.barSurface(scheme))
                .overlay(alignment: .top) {
                    Rectangle().fill(Palette.stroke(scheme)).frame(height: 1)
                }
            }
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: selected.isEmpty ? "circle" : "checkmark.circle.fill")
                        .foregroundStyle(selected.isEmpty ? Color.secondary : Palette.accent)
                    Text(selected.isEmpty
                         ? L("Nothing selected")
                         : "\(Fmt.items(selected.count)) · \(Fmt.bytes(selected.reduce(0) { $0 + $1.size }))")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(selected.isEmpty ? .secondary : .primary)
                    if !selected.isEmpty {
                        Button(L("Clear")) { model.deselectAll() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                Spacer()
                if model.mode == .largeFiles {
                    Button {
                        chooseExternalMoveDestination()
                    } label: {
                        Label(L("Move to Drive…"), systemImage: "externaldrive.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(selected.isEmpty || model.isWorking || model.isScanning)
                    .help(L("Copy selected large files to another drive or folder, verify, then move the originals to Trash."))
                }
                Button {
                    model.requestRemoveSelected()
                } label: {
                    Label(model.mode == .external ? L("Permanent Delete") : L("Remove"), systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .tint(model.mode == .external ? Palette.coral : Palette.accent)
                .controlSize(.large)
                .disabled(selected.isEmpty || model.isWorking || model.isScanning)
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.vertical, 11)
            .contentColumn()
            .bottomBarSurface()
        }
        .background(Palette.barSurface(scheme))
    }

    private func openExternalPicker() {
        model.refreshDrives()
        if model.driveChoices.isEmpty {
            model.toast(L("No external drive was found."))
        } else {
            showDrivePicker = true
        }
    }

    private func chooseProjectArtifactsFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Scan Folder")
        panel.message = L("Choose a coding projects folder to scan recursively for unused node_modules, target, .build, .venv, Pods and similar build caches.")
        panel.directoryURL = model.projectArtifactsRoot ?? AppPaths.home.appendingPathComponent("Developer", isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            model.startProjectArtifactsScan(root: url)
        }
    }

    private func chooseLargeFileFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Choose Folder…")
        panel.message = L("Choose a folder to look for large files. Nothing is selected automatically.")
        if panel.runModal() == .OK, let url = panel.url {
            let threshold = Int64(app.settings.largeFileThresholdMB)
            model.minimumSizeMB = threshold
            model.startLargeFileScan(root: url, minimumMB: threshold)
        }
    }

    private func chooseSpaceMapFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L("Map Folder")
        panel.message = L("Choose a folder to visualize its disk usage.")
        if panel.runModal() == .OK, let url = panel.url {
            model.startSpaceMapScan(root: url)
        }
    }

    private func chooseExternalMoveDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("Move Here")
        panel.message = L("Choose a destination folder (such as an external drive). Purr copies and verifies files before moving originals to the Trash.")
        if let firstExternal = model.driveChoices.first {
            panel.directoryURL = firstExternal.url
        }
        if panel.runModal() == .OK, let url = panel.url {
            model.requestMoveToExternal(destinationFolder: url)
        }
    }
}

struct CategoryGroup: Identifiable {
    var category: ItemCategory
    var items: [ScanItem]
    var id: String { category.rawValue }
}

struct SkippedSheet: View {
    var skipped: [SkippedItem]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("What Purr skipped")).font(.system(size: 20, weight: .bold, design: .rounded))
                    Text(L("Why items are skipped")).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("Close")) { dismiss() }.buttonStyle(.bordered)
            }
            if skipped.isEmpty {
                Text(L("Nothing was skipped.")).font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(skipped.enumerated()), id: \.element.id) { index, entry in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "minus.circle").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.top, 3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.path).font(.system(size: 10.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                    Text(entry.reason).font(.system(size: 10)).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(.vertical, 5)
                            if index < skipped.count - 1 {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 620, height: 480)
    }
}

struct DrivePickerSheet: View {
    var volumes: [VolumeInfo]
    var onSelect: (VolumeInfo) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("Select the drive you want to inspect.")).font(.system(size: 18, weight: .bold, design: .rounded))
                Spacer()
                Button(L("Cancel")) { dismiss() }.buttonStyle(.borderless)
            }
            if volumes.isEmpty {
                Text(L("No external drive was found.")).font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(volumes) { volume in
                        Button {
                            onSelect(volume)
                        } label: {
                            HStack(spacing: 10) {
                                IconTile(symbol: "externaldrive.fill", tint: Palette.blue, size: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(volume.name).font(.system(size: 12.5, weight: .semibold))
                                    Text("\(Fmt.bytes(volume.available)) " + L("free") + " · " + Fmt.bytes(volume.total))
                                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.tertiary)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 11).fill(Color.primary.opacity(0.035)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 460)
    }
}
