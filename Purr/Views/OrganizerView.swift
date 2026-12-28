import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct OrganizerView: View {
    @ObservedObject var model: OrganizerModel
    @ObservedObject var undoStore: OrganizerUndoStore
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var isDropTargeted = false
    @State private var isHoveringDropZone = false
    @State private var showClearUndoHistory = false
    @State private var showRejectedDetails = false
    @State private var showAIRunDetails = false
    @State private var aiDetailsTab: Int = 0
    @State private var expandedBatchIDs: Set<UUID> = []

    init(model: OrganizerModel) {
        self._model = ObservedObject(wrappedValue: model)
        self._undoStore = ObservedObject(wrappedValue: model.undoStore)
    }

    private var groups: [OrganizerTargetGroup] {
        model.groupedOperations(query: app.searchText)
    }

    private var filteredOps: [OrganizerOperation] {
        model.filteredOperations(query: app.searchText)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            modeTabs
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.bottom, 10)

            if model.isScanning {
                ScanProgressBar(progress: model.progress, phase: model.phase) {
                    model.cancel()
                }
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.bottom, 10)
            }

            if let refusal = model.rootRefusalMessage, model.mode != .history {
                BannerView(
                    icon: "exclamationmark.shield.fill",
                    title: L("This folder cannot be organized"),
                    message: refusal,
                    tint: Palette.coral,
                    actionTitle: L("Dismiss"),
                    action: { model.rootRefusalMessage = nil }
                )
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.bottom, 10)
            }

            if model.mode == .history {
                undoHistoryBody
            } else if model.selectedRoot == nil {
                folderDropEmptyState
            } else {
                organizerWorkspaceBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.mode != .history, model.plan != nil {
                bottomBar
            }
        }
        .sheet(item: $model.pendingAIPayload) { preview in
            AIPayloadReviewSheet(
                preview: preview,
                aiEnabled: app.settings.aiOrganizerEnabled,
                hasStoredKey: app.settings.aiHasStoredKey,
                keychainRevision: app.settings.aiKeychainRevision,
                appearance: app.settings.appearance.colorScheme,
                onToggleExcludeSensitive: { exclude in
                    model.rebuildPendingAIPayload(excludeSensitive: exclude)
                },
                onSend: {
                    model.executeAIPlan(preview: preview)
                },
                onCancel: {
                    model.pendingAIPayload = nil
                }
            )
        }
        .sheet(item: $model.pendingApplyConfirmation) { request in
            ConfirmationSheet(request: request) {
                model.performConfirmedApply()
            } onCancel: {
                model.pendingApplyConfirmation = nil
            }
        }
        .sheet(item: $model.outcome) { outcome in
            OutcomeSheet(outcome: outcome)
        }
        .sheet(isPresented: $model.showSkipped) {
            SkippedSheet(skipped: model.snapshot?.skipped ?? [])
        }
        .alert(
            L("Undo this organize batch?"),
            isPresented: Binding(
                get: { model.pendingUndoBatch != nil },
                set: { if !$0 { model.pendingUndoBatch = nil } }
            ),
            presenting: model.pendingUndoBatch
        ) { batch in
            Button(L("Cancel"), role: .cancel) { model.pendingUndoBatch = nil }
            Button(L("Undo Moves")) { model.performUndo(batch) }
        } message: { batch in
            Text(L("Purr will move %d files back to their original paths inside %@ and remove any empty folders it created. Files that changed or have a conflict at the original path will be skipped safely.", batch.moves.count, batch.displayRoot))
        }
        .alert(L("Clear undo history?"), isPresented: $showClearUndoHistory) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Clear"), role: .destructive) { undoStore.clear() }
        } message: {
            Text(L("Your files are not affected, but past batches will no longer be available for one-click Undo."))
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(text: toast).padding(.bottom, 70)
            }
        }
    }

    // MARK: - Header & Mode Tabs

    private var header: some View {
        ModuleHeader(
            module: .organizer,
            title: L("Folder Organizer"),
            message: L("Structure a chosen folder using offline rules or opt-in AI. Preview every move first, and undo any batch in one click.")
        ) {
            if model.selectedRoot != nil && model.mode != .history {
                Button {
                    model.startScan()
                } label: {
                    Label(L("Rescan"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(model.isBusy)
            }
            Button {
                chooseFolder()
            } label: {
                Label(model.selectedRoot == nil ? L("Choose Folder…") : L("Change Folder…"), systemImage: "folder.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
            .controlSize(.large)
            .disabled(model.isWorking)
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .contentColumn()
        .padding(.top, 22)
        .padding(.bottom, 12)
    }

    private var modeTabs: some View {
        HStack(spacing: 6) {
            modePill(.offline, title: L("Offline Rules"), symbol: "slider.horizontal.3", badge: nil)
            modePill(
                .ai,
                title: L("AI Structure"),
                symbol: "sparkles",
                badge: app.settings.aiOrganizerEnabled ? (app.settings.aiEndpointConfiguration.isLocalEndpoint ? L("Local") : L("Cloud")) : L("Off")
            )
            modePill(
                .history,
                title: L("Undo History"),
                symbol: "arrow.uturn.backward.circle",
                badge: model.undoableBatchesCount > 0 ? "\(model.undoableBatchesCount)" : nil
            )
            Spacer()
            if model.mode != .history {
                quickFolderButton(title: L("Downloads"), url: AppPaths.home.appendingPathComponent("Downloads", isDirectory: true))
                quickFolderButton(title: L("Desktop"), url: AppPaths.home.appendingPathComponent("Desktop", isDirectory: true))
                quickFolderButton(title: L("Documents"), url: AppPaths.home.appendingPathComponent("Documents", isDirectory: true))
            }
        }
    }

    private func modePill(_ target: OrganizerModel.Mode, title: String, symbol: String, badge: String?) -> some View {
        let active = model.mode == target
        return Button {
            model.mode = target
            if target == .offline, model.snapshot != nil, model.offlinePlan == nil {
                model.regenerateOfflinePlan()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11, weight: active ? .semibold : .medium))
                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule().fill(active ? Color.white.opacity(0.22) : Color.primary.opacity(scheme == .dark ? 0.12 : 0.08))
                        )
                }
            }
            .foregroundStyle(active ? Color.white : Color.primary.opacity(0.78))
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? Palette.accent : Palette.card(scheme))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(active ? Color.clear : Palette.stroke(scheme), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func quickFolderButton(title: String, url: URL) -> some View {
        let isCurrent = model.selectedRoot.map {
            FileSafety.canonicalPath($0.path).lowercased() == FileSafety.canonicalPath(url.path).lowercased()
        } ?? false
        return Button {
            model.chooseRoot(url)
        } label: {
            HStack(spacing: 4) {
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.accent)
                }
                Text(title)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(model.isWorking)
    }

    // MARK: - Empty State & Folder Drop Zone

    private var folderDropEmptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BannerView(
                    icon: "lock.shield.fill",
                    title: L("Two-layer design: offline first, AI strictly opt-in"),
                    message: L("Layer 1 organizes by file type, screenshots, date and exact SHA-256 duplicates completely offline. Layer 2 optionally uses your own DeepSeek (deepseek-flash) key or a local Ollama model to propose semantic folder structures from file names only."),
                    tint: Palette.accent
                )

                Button {
                    chooseFolder()
                } label: {
                    VStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(Palette.accent.opacity(isDropTargeted ? 0.20 : 0.11))
                                .frame(width: 72, height: 72)
                            Image(systemName: isDropTargeted ? "folder.fill.badge.plus" : "folder.badge.gearshape")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(Palette.accent)
                        }
                        Text(isDropTargeted ? L("Drop folder to inspect") : L("Drop a folder here or choose one to preview an organization plan"))
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                        Text(L("Try ~/Downloads or ~/Desktop. Nothing moves until you review and confirm."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 44)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Palette.accent.opacity(isDropTargeted ? 0.09 : (isHoveringDropZone ? 0.05 : 0.025)))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(style: StrokeStyle(lineWidth: isDropTargeted ? 1.8 : 1.4, dash: [7, 5]))
                                    .foregroundStyle(Palette.accent.opacity(isDropTargeted ? 0.75 : (isHoveringDropZone ? 0.45 : 0.28)))
                            )
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { isHoveringDropZone = $0 }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleFolderDrop(providers)
                }

                HStack(alignment: .top, spacing: 14) {
                    safetyChip(icon: "arrow.uturn.backward", text: L("Every batch is recorded for one-click Undo"))
                    safetyChip(icon: "checkmark.shield", text: L("System, ~/Library, app bundles and Git repos are protected"))
                    safetyChip(icon: "eye.slash", text: L("Zero file contents leave your Mac"))
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.bottom, 24)
            .contentColumn()
        }
    }

    private func safetyChip(icon: String, text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.accent)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .card(padding: 0, radius: 11)
    }

    // MARK: - Main Workspace (Offline Rules + AI Structure)

    private var organizerWorkspaceBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                selectedFolderStrip

                if model.mode == .offline {
                    offlineControlsCard
                } else {
                    aiControlsCard
                }

                if let plan = model.plan {
                    planSummaryCard(plan)

                    if plan.rejectedAICount > 0 {
                        rejectedAINotice(plan)
                    }

                    if plan.operations.isEmpty {
                        if let snapshot = model.snapshot,
                           snapshot.items.isEmpty,
                           !snapshot.existingSubfolders.isEmpty,
                           !model.ruleOptions.includeSubfolders {
                            EmptyStateView(
                                icon: "folder.badge.gearshape",
                                title: L("Only subfolders found at top level"),
                                message: L("This folder contains %d subfolders and no loose top-level files. Turn on Include subfolders to scan inside them.", snapshot.existingSubfolders.count),
                                actionTitle: L("Scan Subfolders"),
                                action: { model.setIncludeSubfolders(true) }
                            )
                            .frame(minHeight: 210)
                        } else {
                            EmptyStateView(
                                icon: "checkmark.circle",
                                title: L("Nothing to move"),
                                message: plan.summary
                            )
                            .frame(minHeight: 210)
                        }
                    } else {
                        selectionToolbar(plan)
                        if groups.isEmpty {
                            EmptyStateView(
                                icon: "magnifyingglass",
                                title: L("No matching moves"),
                                message: L("Clear the search filter to see all %d planned moves.", plan.operations.count)
                            )
                            .frame(minHeight: 180)
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(groups) { group in
                                    targetGroupCard(group)
                                }
                            }
                        }
                    }
                } else if !model.isScanning && !model.isPlanningAI && model.mode == .ai && app.settings.aiOrganizerEnabled {
                    if let snapshot = model.snapshot,
                       snapshot.items.isEmpty,
                       !snapshot.existingSubfolders.isEmpty,
                       !model.ruleOptions.includeSubfolders {
                        EmptyStateView(
                            icon: "folder.badge.gearshape",
                            title: L("Only subfolders found at top level"),
                            message: L("This folder contains %d subfolders and no loose top-level files. Turn on Include subfolders to scan inside them for AI structure analysis.", snapshot.existingSubfolders.count),
                            actionTitle: L("Scan Subfolders"),
                            action: { model.setIncludeSubfolders(true) }
                        )
                        .frame(minHeight: 220)
                    } else {
                        EmptyStateView(
                            icon: "sparkles",
                            title: L("Ready to draft an AI structure plan"),
                            message: L("Generate a semantic folder structure using %@. Only file names, extensions, sizes and dates are included — never file contents.", app.settings.aiEndpointConfiguration.displaySummary),
                            actionTitle: L("Generate AI Plan"),
                            action: { model.requestAIPlan() }
                        )
                        .frame(minHeight: 220)
                    }
                }
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.bottom, 26)
            .contentColumn()
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFolderDrop(providers)
        }
    }

    private var selectedFolderStrip: some View {
        HStack(spacing: 12) {
            IconTile(symbol: "folder.fill", tint: Palette.blue, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.selectedRoot?.lastPathComponent ?? "")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(model.selectedRoot.map { PathDisplay.short($0.path) } ?? "")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if let snapshot = model.snapshot {
                HStack(spacing: 8) {
                    Pill(text: Fmt.items(snapshot.items.count), icon: "doc", tint: Palette.blue)
                    Pill(text: Fmt.bytes(snapshot.totalBytes), icon: "internaldrive", tint: Palette.accent)
                    if !snapshot.existingSubfolders.isEmpty {
                        if snapshot.includeSubfolders {
                            let subCount = snapshot.existingSubfolders.count
                            let depthLabel = snapshot.maxScannedDepth > 1
                                ? L("%d subfolders · %d levels", subCount, snapshot.maxScannedDepth)
                                : (subCount == 1 ? L("1 subfolder scanned") : L("%d subfolders scanned", subCount))
                            Pill(text: depthLabel, icon: "folder.badge.gearshape", tint: Palette.cyan)
                        } else {
                            Button {
                                model.setIncludeSubfolders(true)
                            } label: {
                                Label(
                                    snapshot.existingSubfolders.count == 1
                                        ? L("1 subfolder (not scanned)")
                                        : L("%d subfolders (not scanned)", snapshot.existingSubfolders.count),
                                    systemImage: "folder.badge.plus"
                                )
                                .font(.system(size: 10.5, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.isBusy)
                            .help(L("Click to include nested subfolders in the scan"))
                        }
                    }
                    if snapshot.duplicateGroupCount > 0 {
                        Pill(
                            text: snapshot.duplicateGroupCount == 1
                                ? L("1 exact duplicate group")
                                : L("%d exact duplicate groups", snapshot.duplicateGroupCount),
                            icon: "doc.on.doc",
                            tint: Palette.amber
                        )
                    }
                    if snapshot.repeatedDownloadGroupCount > 0 {
                        Pill(
                            text: snapshot.repeatedDownloadGroupCount == 1
                                ? L("1 repeated download group")
                                : L("%d repeated download groups", snapshot.repeatedDownloadGroupCount),
                            icon: "arrow.triangle.2.circlepath.doc.on.clipboard",
                            tint: Palette.amber
                        )
                    }
                    if !snapshot.skipped.isEmpty {
                        Button {
                            model.showSkipped = true
                        } label: {
                            Label(L("%d skipped", snapshot.skipped.count), systemImage: "exclamationmark.circle")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            if let root = model.selectedRoot {
                Button {
                    FileSafety.revealInFinder(root)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L("Reveal in Finder"))
            }
        }
        .card(padding: 13, radius: 14)
    }

    // MARK: - Layer 1: Offline Rules Card

    private var offlineControlsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(OfflineOrganizeStrategy.allCases) { strategy in
                    let active = model.ruleOptions.strategy == strategy
                    Button {
                        model.ruleOptions.strategy = strategy
                        model.regenerateOfflinePlan()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: strategy.symbol).font(.system(size: 11, weight: .semibold))
                            Text(strategy.title).font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        }
                        .foregroundStyle(active ? Palette.link(scheme) : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(active ? Palette.accent.opacity(scheme == .dark ? 0.18 : 0.12) : Color.primary.opacity(scheme == .dark ? 0.04 : 0.03))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(active ? Palette.accent.opacity(0.45) : Palette.stroke(scheme), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Pill(text: L("100% Offline"), icon: "lock.fill", tint: Palette.green)
            }

            Text(model.ruleOptions.strategy.subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)

            Divider().opacity(0.4)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 16) {
                    if model.ruleOptions.strategy != .duplicatesOnly {
                        Toggle(L("Isolate exact duplicates"), isOn: Binding(
                            get: { model.ruleOptions.isolateDuplicates },
                            set: { model.ruleOptions.isolateDuplicates = $0; model.regenerateOfflinePlan() }
                        ))
                        .toggleStyle(.checkbox)
                    }
                    if model.ruleOptions.strategy == .byType || model.ruleOptions.strategy == .tidyDownloads {
                        Toggle(L("Split into YYYY-MM"), isOn: Binding(
                            get: { model.ruleOptions.groupByYearMonth },
                            set: { model.ruleOptions.groupByYearMonth = $0; model.regenerateOfflinePlan() }
                        ))
                        .toggleStyle(.checkbox)
                        Toggle(L("Leave unknown types"), isOn: Binding(
                            get: { model.ruleOptions.leaveUnknownInPlace },
                            set: { model.ruleOptions.leaveUnknownInPlace = $0; model.regenerateOfflinePlan() }
                        ))
                        .toggleStyle(.checkbox)
                    }
                    Toggle(L("Skip files from today"), isOn: Binding(
                        get: { model.ruleOptions.leaveRecentToday },
                        set: { model.ruleOptions.leaveRecentToday = $0; model.regenerateOfflinePlan() }
                    ))
                    .toggleStyle(.checkbox)
                    Spacer(minLength: 0)
                }

                HStack(spacing: 12) {
                    Toggle(L("Include subfolders"), isOn: Binding(
                        get: { model.ruleOptions.includeSubfolders },
                        set: { model.setIncludeSubfolders($0) }
                    ))
                    .toggleStyle(.checkbox)
                    .disabled(model.isBusy)
                    if model.ruleOptions.includeSubfolders {
                        Picker("", selection: Binding(
                            get: { model.ruleOptions.subfolderDepth },
                            set: { model.setSubfolderDepth($0) }
                        )) {
                            ForEach(OrganizerSubfolderDepth.allCases) { depth in
                                Text(depth.title).tag(depth)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(model.isBusy)
                    }
                    Spacer(minLength: 0)
                }
            }
            .font(.system(size: 11.5))
        }
        .card(padding: 15, radius: 15)
    }

    // MARK: - Layer 2: Opt-in AI Controls Card

    private var aiControlsCard: some View {
        let config = app.settings.aiEndpointConfiguration
        return VStack(alignment: .leading, spacing: 12) {
            if !app.settings.aiOrganizerEnabled {
                HStack(alignment: .top, spacing: 14) {
                    IconTile(symbol: "sparkles", tint: Palette.violet, size: 38)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("AI Structure is off by default"))
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                        Text(L("Purr never sends file metadata anywhere unless you explicitly opt in. Configure your own DeepSeek (deepseek-flash) API key in macOS Keychain or connect a local Ollama / LM Studio server to generate semantic folder layouts."))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            SettingsLink {
                                Label(L("Configure AI Settings…"), systemImage: "gearshape")
                            }
                            .simultaneousGesture(TapGesture().onEnded {
                                app.requestedSettingsTab = .ai
                            })
                            .buttonStyle(.borderedProminent)
                            .tint(Palette.violet)
                            .controlSize(.regular)

                            Button(L("Use Offline Rules Instead")) {
                                model.mode = .offline
                                model.regenerateOfflinePlan()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.regular)
                        }
                        .padding(.top, 4)
                    }
                    Spacer()
                }
            } else {
                HStack(spacing: 10) {
                    IconTile(symbol: config.preset.symbol, tint: config.isLocalEndpoint ? Palette.green : Palette.violet, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(config.displaySummary)
                                .font(.system(size: 13, weight: .semibold))
                            Pill(
                                text: config.isLocalEndpoint ? L("Local on this Mac") : L("Cloud · %@", config.endpointHost),
                                icon: config.isLocalEndpoint ? "lock.fill" : "cloud",
                                tint: config.isLocalEndpoint ? Palette.green : Palette.violet
                            )
                        }
                Text(config.isLocalEndpoint
                     ? L("Runs locally on your Mac (%@). Metadata JSON only — nothing leaves this Mac.", config.endpointHost)
                     : L("Sends a read-only JSON list of filenames, sizes and dates to %@ — never file contents. You review the exact JSON first.", config.endpointHost))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            SettingsLink {
                Label(L("AI Settings"), systemImage: "gearshape")
            }
            .simultaneousGesture(TapGesture().onEnded {
                app.requestedSettingsTab = .ai
            })
            .buttonStyle(.bordered)
            .controlSize(.small)
        }

        HStack(spacing: 8) {
            TextField(L("Optional instructions (e.g. Group invoices by year, keep installers separate)"), text: $model.aiGoalOverride)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5))

            Button {
                model.inspectAIPayload()
            } label: {
                Label(L("Inspect Payload…"), systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(model.snapshot == nil || model.isBusy)

            if model.isPlanningAI {
                Button {
                    model.cancelAIPlan()
                } label: {
                    Label(L("Cancel"), systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.coral)
                .controlSize(.regular)
            } else {
                Button {
                    model.requestAIPlan()
                } label: {
                    Label(L("Generate AI Plan"), systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.violet)
                .controlSize(.regular)
                .disabled(model.snapshot == nil || (model.snapshot?.items.isEmpty ?? true) || model.isBusy)
            }
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Toggle(L("Include subfolders"), isOn: Binding(
                    get: { model.ruleOptions.includeSubfolders },
                    set: { model.setIncludeSubfolders($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .disabled(model.isBusy)

                if model.ruleOptions.includeSubfolders {
                    Picker("", selection: Binding(
                        get: { model.ruleOptions.subfolderDepth },
                        set: { model.setSubfolderDepth($0) }
                    )) {
                        ForEach(OrganizerSubfolderDepth.allCases) { depth in
                            Text(depth.title).tag(depth)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(model.isBusy)
                }

                Toggle(L("Isolate duplicates & repeated downloads"), isOn: $model.aiIsolateDuplicates)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))

                Toggle(L("Allow renames"), isOn: Binding(
                    get: { app.settings.aiAllowRenames },
                    set: { app.settings.aiAllowRenames = $0 }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))

                Spacer(minLength: 8)
            }

            HStack(spacing: 12) {
                if !config.isLocalEndpoint {
                    Toggle(L("Exclude sensitive filenames (keys, .env, credentials)"), isOn: $model.aiExcludeSensitiveFiles)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                }
                Spacer(minLength: 8)
                Text(config.endpointURLDisplay)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }

        if let trace = model.aiRunTrace {
            aiLiveActivityPanel(trace)
        }

        if let aiError = model.aiErrorMessage {
            BannerView(
                icon: "exclamationmark.triangle.fill",
                title: L("AI plan unavailable"),
                message: aiError,
                tint: Palette.amber,
                actionTitle: L("Use Offline Rules"),
                action: {
                    model.mode = .offline
                    if model.offlinePlan == nil {
                        model.regenerateOfflinePlan()
                    }
                }
            )
        }
            }
        }
        .card(padding: 15, radius: 15)
    }

    // MARK: - Live AI Activity & Transparency Panel

    private func aiLiveActivityPanel(_ trace: OrganizerAIRunTrace) -> some View {
        TimelineView(.periodic(from: .now, by: trace.isActive ? 0.5 : 3600)) { context in
            let elapsed = trace.elapsed(at: context.date)
            let isExpanded = trace.isActive || showAIRunDetails

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if trace.isActive {
                        ProgressView().controlSize(.small)
                    } else if trace.errorMessage != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.amberText(scheme))
                    } else if trace.cancelled {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.green)
                    }

                    Text(aiTraceHeadline(trace, elapsed: elapsed))
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer()

                    if let status = trace.httpStatus {
                        Pill(
                            text: trace.isStreaming ? L("HTTP %d · Live", status) : "HTTP \(status)",
                            tint: (200..<300).contains(status) ? Palette.green : Palette.coral
                        )
                    }

                    Text(Fmt.duration(elapsed))
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                    if !trace.isActive {
                        Button(showAIRunDetails ? L("Hide Details") : L("Show Activity & JSON")) {
                            withAnimation(.easeOut(duration: 0.16)) {
                                showAIRunDetails.toggle()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                // 4-step live pipeline indicator
                HStack(spacing: 6) {
                    ForEach([OrganizerAIStage.preparing, .connecting, .streaming, .validating], id: \.rawValue) { stage in
                        let done = trace.stage.rawValue > stage.rawValue || trace.stage == .finished
                        let current = trace.isActive && trace.stage == stage
                        HStack(spacing: 4) {
                            Image(systemName: done ? "checkmark.circle.fill" : (current ? "circle.dotted.circle" : "circle"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(done ? Palette.green : (current ? Palette.violet : Color.secondary.opacity(0.45)))
                            Text(stage.title)
                                .font(.system(size: 10.5, weight: current ? .semibold : .medium))
                                .foregroundStyle(done || current ? Color.primary : Color.secondary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(
                            Capsule().fill(
                                current
                                    ? Palette.violet.opacity(scheme == .dark ? 0.18 : 0.11)
                                    : (done ? Palette.green.opacity(scheme == .dark ? 0.12 : 0.08) : Color.primary.opacity(0.04))
                            )
                        )
                        if stage != .validating {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer()
                }

                // Live streaming counters & drafted folder chips
                if trace.isActive && (trace.detectedOperations > 0 || trace.receivedCharacters > 0 || trace.reasoningCharacters > 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            if trace.detectedOperations > 0 {
                                Pill(
                                    text: L("%d moves drafted", trace.detectedOperations),
                                    icon: "arrow.right.doc.on.clipboard",
                                    tint: Palette.violet
                                )
                            }
                            if trace.receivedCharacters > 0 {
                                Pill(
                                    text: L("%@ received", Fmt.bytes(Int64(trace.receivedCharacters))),
                                    icon: "arrow.down.circle",
                                    tint: Palette.blue
                                )
                            }
                            if trace.reasoningCharacters > 0 {
                                Pill(
                                    text: L("Reasoning: %d chars", trace.reasoningCharacters),
                                    icon: "brain",
                                    tint: Palette.cyan
                                )
                            }
                            if trace.excludedSensitiveCount > 0 {
                                Pill(
                                    text: L("%d sensitive kept local", trace.excludedSensitiveCount),
                                    icon: "lock.shield",
                                    tint: Palette.green
                                )
                            }
                        }

                        if !trace.detectedFolders.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    Text(L("Drafted folders:"))
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.secondary)
                                    ForEach(trace.detectedFolders, id: \.self) { folder in
                                        HStack(spacing: 3) {
                                            Image(systemName: "folder.fill")
                                                .font(.system(size: 9))
                                                .foregroundStyle(Palette.violet)
                                            Text(folder)
                                                .font(.system(size: 10, weight: .medium))
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05)))
                                    }
                                }
                            }
                        }
                    }
                }

                if isExpanded {
                    if !trace.isActive {
                        Picker("", selection: $aiDetailsTab) {
                            Text(L("Activity Log")).tag(0)
                            Text(L("Sent JSON")).tag(1)
                            if trace.rawResponseText != nil {
                                Text(L("AI Reply JSON")).tag(2)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: 360)
                    }

                    if trace.isActive || aiDetailsTab == 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(trace.log) { entry in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(String(format: "%4.1fs", entry.offsetSeconds))
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 38, alignment: .trailing)
                                    Text(entry.message)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(entry.isWarning ? Palette.amberText(scheme) : .secondary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035))
                        )
                    } else if aiDetailsTab == 1 {
                        aiCodeBlock(text: trace.sentManifestJSON, label: L("Exact metadata JSON sent to %@", trace.endpointHost))
                    } else if let raw = trace.rawResponseText {
                        aiCodeBlock(text: raw, label: L("Structured JSON returned by %@", trace.modelUsed ?? trace.modelRequested))
                    }
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.04 : 0.025))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                trace.isActive ? Palette.violet.opacity(0.32) : Palette.stroke(scheme),
                                lineWidth: 1
                            )
                    )
            )
        }
    }

    private func aiTraceHeadline(_ trace: OrganizerAIRunTrace, elapsed: TimeInterval) -> String {
        if trace.isActive {
            return model.phase.isEmpty ? L("Generating structure plan…") : model.phase
        }
        if let err = trace.errorMessage {
            return L("AI request failed: %@", err)
        }
        if trace.cancelled {
            return L("AI request cancelled after %@", Fmt.duration(elapsed))
        }
        let used = trace.modelUsed ?? trace.modelRequested
        return L("%@ finished — %d moves validated (%d blocked)", used, trace.acceptedCount, trace.rejectedCount)
    }

    private func aiCodeBlock(text: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("Copy JSON")) {
                    FileSafety.copyPath(text)
                    model.toast(L("Copied"))
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
            }
            ScrollView {
                Text(text)
                    .font(.system(size: 10, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(8)
            }
            .frame(maxHeight: 190)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04))
            )
        }
    }

    // MARK: - Plan Summary, Selection Bar & Grouped Diff Preview

    private func planSummaryCard(_ plan: OrganizerPlan) -> some View {
        let folderCount = Set(plan.operations.map(\.targetFolderRelative)).count
        var facts: [SummaryFact] = [
            SummaryFact(icon: "folder.badge.plus", label: L("Target folders"), value: "\(folderCount)", tint: Palette.blue),
            SummaryFact(icon: "checkmark.circle", label: L("Unchanged"), value: "\(plan.unchangedCount)", tint: Palette.green)
        ]
        if !plan.newFolders.isEmpty {
            facts.append(SummaryFact(icon: "plus.rectangle.on.folder", label: L("New folders"), value: "\(plan.newFolders.count)", tint: Palette.violet))
        }
        if let prompt = plan.promptTokens, let completion = plan.completionTokens {
            facts.append(SummaryFact(icon: "cpu", label: L("Tokens"), value: "\(prompt + completion)", tint: Palette.cyan))
        }
        if let elapsed = plan.elapsedSeconds {
            facts.append(SummaryFact(icon: "clock", label: L("Duration"), value: Fmt.duration(elapsed), tint: Palette.blue))
        }
        if plan.excludedSensitiveCount > 0 {
            facts.append(SummaryFact(icon: "lock.shield", label: L("Sensitive kept local"), value: "\(plan.excludedSensitiveCount)", tint: Palette.green))
        }
        if plan.exactDuplicateCount > 0 {
            facts.append(SummaryFact(icon: "doc.on.doc", label: L("Exact duplicates"), value: "\(plan.exactDuplicateCount)", tint: Palette.amber))
        }
        if plan.repeatedDownloadCount > 0 {
            facts.append(SummaryFact(icon: "arrow.triangle.2.circlepath.doc.on.clipboard", label: L("Repeated downloads"), value: "\(plan.repeatedDownloadCount)", tint: Palette.amber))
        }
        return SummaryCard(
            label: plan.sourceLabel,
            value: plan.operations.count == 1 ? L("1 file to move") : L("%d files to move", plan.operations.count),
            caption: plan.summary,
            facts: facts
        ) {
            EmptyView()
        }
    }

    private func rejectedAINotice(_ plan: OrganizerPlan) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "shield.checkered").foregroundStyle(Palette.amberText(scheme))
                Text(plan.rejectedAICount == 1
                     ? L("Purr's safety validator filtered 1 unsafe or invalid AI suggestion.")
                     : L("Purr's safety validator filtered %d unsafe or invalid AI suggestions.", plan.rejectedAICount))
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Button(showRejectedDetails ? L("Hide details") : L("Show details")) {
                    withAnimation(.easeOut(duration: 0.16)) { showRejectedDetails.toggle() }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11))
            }
            if showRejectedDetails {
                ForEach(Array(plan.rejectedAIReasons.prefix(20).enumerated()), id: \.offset) { _, reason in
                    Text("• \(reason)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.amber.opacity(scheme == .dark ? 0.11 : 0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.amber.opacity(0.28), lineWidth: 1))
    }

    private func selectionToolbar(_ plan: OrganizerPlan) -> some View {
        let visibleIDs = Set(filteredOps.map(\.id))
        let allVisibleSelected = !visibleIDs.isEmpty && visibleIDs.isSubset(of: model.selectedOperationIDs)
        return HStack(spacing: 10) {
            Text(L("Preview changes"))
                .font(.system(size: 14, weight: .semibold, design: .rounded))
            if !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Pill(text: L("%d matching", filteredOps.count), icon: "magnifyingglass", tint: Palette.blue)
            }
            Spacer()
            Button(allVisibleSelected ? L("Deselect All") : L("Select All")) {
                if allVisibleSelected {
                    model.deselectVisible(query: app.searchText)
                } else {
                    model.selectAll(query: app.searchText)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(filteredOps.isEmpty)
        }
        .padding(.horizontal, 2)
    }

    private func targetGroupCard(_ group: OrganizerTargetGroup) -> some View {
        let groupIDs = Set(group.operations.map(\.id))
        let selectedInGroup = groupIDs.intersection(model.selectedOperationIDs).count
        let allChecked = selectedInGroup == group.operations.count && !group.operations.isEmpty

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    model.toggleGroup(group)
                } label: {
                    Image(systemName: allChecked ? "checkmark.square.fill" : (selectedInGroup > 0 ? "minus.square.fill" : "square"))
                        .font(.system(size: 14))
                        .foregroundStyle(selectedInGroup > 0 ? Palette.accent : .secondary)
                }
                .buttonStyle(.plain)

                Image(systemName: group.isNewFolder ? "folder.fill.badge.plus" : "folder.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(group.isNewFolder ? Palette.violet : Palette.blue)

                Text(group.title)
                    .font(.system(size: 13, weight: .semibold))
                if group.isNewFolder {
                    Pill(text: L("New folder"), tint: Palette.violet)
                }
                Spacer()
                Text(Fmt.items(group.operations.count))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Text(Fmt.bytes(group.totalBytes))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(scheme == .dark ? 0.035 : 0.025))

            Divider().opacity(0.45)

            ForEach(Array(group.operations.enumerated()), id: \.element.id) { index, op in
                operationRow(op)
                if index < group.operations.count - 1 {
                    Divider().opacity(0.3).padding(.leading, 44)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Palette.card(scheme))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func operationRow(_ op: OrganizerOperation) -> some View {
        let checked = model.selectedOperationIDs.contains(op.id)
        return HStack(spacing: 10) {
            Button {
                model.toggle(op)
            } label: {
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(checked ? Palette.accent : .secondary)
            }
            .buttonStyle(.plain)

            IconTile(symbol: op.kind.symbol, tint: tint(for: op.sourceBadge), size: 26)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(op.sourceRelativePath)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                    Text(op.destinationRelativePath)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.link(scheme))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if op.isRename {
                        Pill(text: L("Renamed"), tint: Palette.amber)
                    }
                    if let dupNote = op.duplicateNote {
                        Pill(
                            text: dupNote,
                            icon: op.duplicateKind != nil ? "doc.on.doc" : "checkmark.circle",
                            tint: op.duplicateKind != nil ? Palette.amber : Palette.cyan
                        )
                    }
                }
                HStack(spacing: 8) {
                    Text(op.reason)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Pill(text: op.sourceBadge.label, tint: tint(for: op.sourceBadge))

            Text(Fmt.bytes(op.size))
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 56, alignment: .trailing)

            HStack(spacing: 4) {
                Button {
                    QuickLookController.shared.preview(op.sourceURL)
                } label: {
                    Image(systemName: "eye")
                }
                .buttonStyle(.borderless)
                .help(L("Quick Look"))

                Button {
                    FileSafety.revealInFinder(op.sourceURL)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help(L("Reveal in Finder"))

                Button {
                    app.explainOrganizerOperationWithAI(op)
                } label: {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Palette.violet)
                }
                .buttonStyle(.borderless)
                .help(L("Explain with AI"))

                Button {
                    model.excludeFromPlan(op, addToIgnoreList: false)
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help(L("Remove from plan"))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .opacity(checked ? 1 : 0.55)
        .contextMenu {
            Button(L("Quick Look")) { QuickLookController.shared.preview(op.sourceURL) }
            Button(L("Reveal in Finder")) { FileSafety.revealInFinder(op.sourceURL) }
            Button(L("Explain with AI")) { app.explainOrganizerOperationWithAI(op) }
            Divider()
            Button(L("Remove from plan")) { model.excludeFromPlan(op, addToIgnoreList: false) }
            Button(L("Add to Ignore List")) { model.excludeFromPlan(op, addToIgnoreList: true) }
        }
    }

    private func tint(for source: OrganizerPlanSource) -> Color {
        switch source {
        case .offlineRule: return Palette.accent
        case .duplicate: return Palette.amber
        case .repeatedDuplicate: return Palette.amber
        case .aiHigh: return Palette.violet
        case .aiMedium: return Palette.blue
        case .aiLow: return Palette.amber
        }
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        let chosen = model.selectedOperations
        let bytes = chosen.reduce(0) { $0 + $1.size }
        let matchingUndo: OrganizerBatch? = {
            guard let root = model.selectedRoot, let batch = model.latestUndoableBatch else { return nil }
            let a = FileSafety.canonicalPath(root.path).lowercased()
            let b = FileSafety.canonicalPath(batch.rootPath).lowercased()
            return a == b ? batch : nil
        }()

        return HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "folder.badge.gearshape")
                    .foregroundStyle(chosen.isEmpty ? Color.secondary : Palette.accent)
                Text(chosen.isEmpty
                     ? L("Select moves to apply.")
                     : (chosen.count == 1
                        ? L("1 move selected · %@", Fmt.bytes(bytes))
                        : L("%d moves selected · %@", chosen.count, Fmt.bytes(bytes))))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
            Spacer()
            if let undoBatch = matchingUndo {
                Button {
                    model.pendingUndoBatch = undoBatch
                } label: {
                    Label(L("Undo Last Batch"), systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(model.isWorking)
            }
            Button {
                model.requestApplySelected()
            } label: {
                Label(L("Review & Apply Moves…"), systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.accent)
            .controlSize(.large)
            .disabled(chosen.isEmpty || model.isBusy)
        }
        .padding(.horizontal, Layout.horizontalPadding)
        .padding(.vertical, 11)
        .contentColumn()
        .bottomBarSurface()
    }

    // MARK: - Undo History Tab

    private var undoHistoryBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SectionTitle(
                        title: L("Reversible organize history"),
                        subtitle: L("Every batch moved by Purr is logged locally so you can restore files and clean up created folders in one click.")
                    )
                    Spacer()
                    if !undoStore.batches.isEmpty {
                        Button(L("Clear History…")) {
                            showClearUndoHistory = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                if undoStore.batches.isEmpty {
                    EmptyStateView(
                        icon: "arrow.uturn.backward.circle",
                        title: L("No organize batches yet"),
                        message: L("When you apply an offline or AI organization plan, it will appear here with one-click Undo.")
                    )
                    .frame(minHeight: 280)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(undoStore.batches) { batch in
                            undoBatchCard(batch)
                        }
                    }
                }
            }
            .padding(.horizontal, Layout.horizontalPadding)
            .padding(.bottom, 24)
            .contentColumn()
        }
    }

    private func undoBatchCard(_ batch: OrganizerBatch) -> some View {
        let expanded = expandedBatchIDs.contains(batch.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconTile(
                    symbol: batch.canUndo ? "folder.fill.badge.gearshape" : "arrow.uturn.backward.circle.fill",
                    tint: batch.canUndo ? Palette.accent : Palette.green,
                    size: 34
                )
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(batch.displayRoot)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Pill(text: batch.sourceLabel, tint: batch.sourceLabel.hasPrefix("AI") ? Palette.violet : Palette.blue)
                        if !batch.canUndo {
                            Pill(text: L("Undone"), icon: "checkmark", tint: Palette.green)
                        }
                    }
                    HStack(spacing: 8) {
                        Text(Fmt.dateTime(batch.appliedAt))
                        Text("·")
                        Text(batch.moves.count == 1 ? L("1 file moved") : L("%d files moved", batch.moves.count))
                        Text("·")
                        Text(Fmt.bytes(batch.totalBytes))
                        if !batch.createdDirectories.isEmpty {
                            Text("·")
                            Text(batch.createdDirectories.count == 1 ? L("1 new folder") : L("%d new folders", batch.createdDirectories.count))
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    if let summary = batch.undoSummary, let undoneAt = batch.undoneAt {
                        Text("\(summary) · \(Fmt.dateTime(undoneAt))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Palette.green)
                    }
                }
                Spacer()
                Button(expanded ? L("Hide Moves") : L("Show Moves")) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if expanded { expandedBatchIDs.remove(batch.id) } else { expandedBatchIDs.insert(batch.id) }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if batch.canUndo {
                    Button {
                        model.pendingUndoBatch = batch
                    } label: {
                        Label(L("Undo"), systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accent)
                    .controlSize(.small)
                    .disabled(model.isWorking)
                }
            }

            if expanded {
                Divider().opacity(0.4)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(batch.moves.prefix(80).enumerated()), id: \.offset) { _, move in
                        HStack(spacing: 6) {
                            Text(move.originalRelativePath)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                            Text(move.destinationRelativePath)
                                .font(.system(size: 10.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(Fmt.bytes(move.size))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if batch.moves.count > 80 {
                        Text(L("… and %d more files", batch.moves.count - 80))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .card(padding: 14, radius: 14)
    }

    // MARK: - Helpers

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = L("Choose a folder to preview an organization plan. System folders, ~/Library and Git repositories are protected.")
        panel.directoryURL = model.selectedRoot ?? AppPaths.home.appendingPathComponent("Downloads", isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            model.chooseRoot(url)
        }
    }

    private func handleFolderDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let direct = item as? URL {
                url = direct
            } else {
                url = nil
            }
            guard let url else { return }
            Task { @MainActor in
                model.chooseRoot(url)
            }
        }
        return true
    }
}

// MARK: - AI Payload Inspection & Consent Sheet

struct AIPayloadReviewSheet: View {
    var preview: OrganizerAIPayloadPreview
    var aiEnabled: Bool
    var hasStoredKey: Bool
    var keychainRevision: Int
    var appearance: ColorScheme?
    var onToggleExcludeSensitive: (Bool) -> Void
    var onSend: () -> Void
    var onCancel: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var copied = false
    @State private var payloadTab: Int = 0

    private var sendValidationError: String? {
        let _ = keychainRevision
        if !aiEnabled { return AIClientError.disabled.localizedDescription }
        if preview.itemCount == 0 {
            return L("No eligible files remain in this payload. Disable the sensitive-file filter or use Offline Rules.")
        }
        do {
            try AIClient.validateEndpoint(preview.configuration, hasStoredKey: hasStoredKey || preview.configuration.trimmedAPIKey != nil)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var activeJSONText: String {
        payloadTab == 0 ? preview.manifestJSON : preview.fullRequestJSON
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(
                    symbol: preview.configuration.isLocalEndpoint ? "desktopcomputer" : "sparkles",
                    tint: preview.configuration.isLocalEndpoint ? Palette.green : Palette.violet,
                    size: 42
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(preview.configuration.isLocalEndpoint
                         ? L("Inspect local AI payload")
                         : L("Review metadata before sending to %@", preview.configuration.endpointHost))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Text(preview.configuration.isLocalEndpoint
                         ? L("This request stays on your Mac (%@). Review the exact JSON below.", preview.configuration.endpointHost)
                         : L("Sent only to the AI endpoint you configured — never to Purr's developers. Zero bytes of file content and no Home path."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            // Plain-language "Why is Purr sending JSON & where does it go?" box
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "questionmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.accent)
                    Text(L("Why is Purr sending a JSON file?"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                Text(L("The AI model cannot see your Mac's filesystem. Purr sends only this read-only JSON catalog of file names, extensions, sizes and dates so the AI can propose a clean folder layout. Every suggested move is then checked locally by Purr's safety validator before you decide whether to apply it."))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Text(L("Destination:"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("POST \(preview.endpointURL)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.green)
                    Text(preview.configuration.isLocalEndpoint
                         ? L("Local loopback only · HTTP redirects blocked · API key not required")
                         : L("HTTPS TLS 1.2+ · HTTP redirects blocked · Keychain API key sent only in Authorization header"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Palette.accent.opacity(scheme == .dark ? 0.08 : 0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Palette.accent.opacity(0.22), lineWidth: 1)
                    )
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Pill(text: preview.configuration.displaySummary, icon: preview.configuration.preset.symbol, tint: Palette.violet)
                    Pill(text: Fmt.items(preview.itemCount), icon: "doc", tint: Palette.blue)
                    if preview.includeSubfolders && preview.scannedSubfolderCount > 0 {
                        let subLabel = preview.maxScannedDepth > 1
                            ? L("%d subfolders · %d levels", preview.scannedSubfolderCount, preview.maxScannedDepth)
                            : (preview.scannedSubfolderCount == 1 ? L("1 subfolder scanned") : L("%d subfolders scanned", preview.scannedSubfolderCount))
                        Pill(text: subLabel, icon: "folder.badge.gearshape", tint: Palette.cyan)
                    } else if !preview.includeSubfolders && preview.topLevelSubfolderCount > 0 {
                        Pill(text: L("Top-level files only"), icon: "folder", tint: Color.secondary)
                    }
                    Pill(text: Fmt.bytes(Int64(preview.estimatedBytes)), icon: "arrow.up.circle", tint: Palette.accent)
                    Pill(text: L("0 bytes of content"), icon: "lock.shield", tint: Palette.green)
                    let flaggedDups = preview.exactDuplicateCount + preview.repeatedDownloadCount
                    if flaggedDups > 0 {
                        Pill(text: L("%d duplicates flagged", flaggedDups), icon: "doc.on.doc", tint: Palette.amber)
                    }
                }
            }

            if !preview.configuration.isLocalEndpoint {
                VStack(alignment: .leading, spacing: 5) {
                    Toggle(
                        L("Automatically exclude sensitive filenames (keys, .env, certificates, credentials)"),
                        isOn: Binding(
                            get: { preview.excludeSensitiveFiles },
                            set: { onToggleExcludeSensitive($0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5, weight: .medium))

                    if preview.excludedSensitiveCount > 0 {
                        let sample = preview.excludedSensitiveNames.prefix(5).joined(separator: ", ")
                        let extra = preview.excludedSensitiveCount > 5 ? " (+\(preview.excludedSensitiveCount - 5))" : ""
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.green)
                            Text(L("Kept off the cloud (%d): %@%@", preview.excludedSensitiveCount, sample, extra))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if preview.omittedItemCount > 0 {
                Text(L("Large folder note: the first %d items are included in this request (%d remaining items will stay untouched).", preview.itemCount, preview.omittedItemCount))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.amberText(scheme))
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Picker("", selection: $payloadTab) {
                        Text(L("File Metadata JSON")).tag(0)
                        Text(L("Full HTTP Request Body")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 320)
                    Spacer()
                    Button(copied ? L("Copied") : L("Copy JSON")) {
                        FileSafety.copyPath(activeJSONText)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            copied = false
                        }
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }
                ScrollView {
                    Text(activeJSONText)
                        .font(.system(size: 10.5, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                .frame(minHeight: 190, maxHeight: 270)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Palette.stroke(scheme), lineWidth: 1)
                        )
                )
            }

            if let validationError = sendValidationError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.amberText(scheme))
                    Text(validationError)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.amberText(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            HStack {
                Button(L("Cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(action: onSend) {
                    Label(
                        preview.configuration.isLocalEndpoint ? L("Run Local AI Plan") : L("Send Metadata & Generate Plan"),
                        systemImage: "sparkles"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(preview.configuration.isLocalEndpoint ? Palette.accent : Palette.violet)
                .keyboardShortcut(.defaultAction)
                .disabled(sendValidationError != nil)
            }
        }
        .padding(22)
        .frame(width: 660)
        .preferredColorScheme(appearance)
        .onChange(of: payloadTab) { _, _ in
            copied = false
        }
    }
}
