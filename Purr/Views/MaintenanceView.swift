import SwiftUI

struct MaintenanceView: View {
    @ObservedObject var model: MaintenanceModel
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var detailItem: ScanItem?
    @State private var showSkipped = false

    private var visible: [ScanItem] { model.filteredItems(query: app.searchText) }
    private var actionable: [ScanItem] { visible.filter { !$0.isInformational && !$0.isDeepScanCandidate } }
    private var selectable: [ScanItem] { visible.filter { model.isSelectable($0) } }
    private var deepCandidates: [ScanItem] { visible.filter { $0.isDeepScanCandidate && !$0.isInformational } }
    private var informational: [ScanItem] { visible.filter { $0.isInformational } }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                module: .maintenance,
                title: L("Maintenance"),
                message: L("Purr checks broken aliases, damaged preferences, invalid personal startup agents and leftovers from uninstalled apps. Uncertain items stay informational.")
            ) {
                HStack(spacing: 7) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(model.deepScan ? Palette.amber : .secondary)
                    Toggle(L("Deep scan"), isOn: Binding(
                        get: { model.deepScan },
                        set: { model.setDeepScan($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 11.5, weight: .medium))
                    .tint(Palette.amber)
                    .disabled(model.isScanning)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(
                    Capsule()
                        .fill(model.deepScan ? Palette.amber.opacity(scheme == .dark ? 0.14 : 0.09) : Palette.cardStrong(scheme))
                        .overlay(
                            Capsule()
                                .strokeBorder(model.deepScan ? Palette.amber.opacity(0.34) : Palette.stroke(scheme), lineWidth: 1)
                        )
                )
                .help(L("Include single-location leftovers and matching app-name folders for manual review."))

                Button {
                    model.startScan()
                } label: {
                    Label(model.report == nil ? L("Check") : L("Scan Again"), systemImage: "wrench.and.screwdriver")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.large)
                .disabled(model.isScanning)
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
                if model.deepScan {
                    BannerView(
                        icon: "doc.text.magnifyingglass",
                        title: L("Deep scan is on"),
                        message: L("Deep scan lists single-location leftovers and matching app-name folders for manual review. Nothing is selected until you tick an item or choose Select All. Removed items always move to the Trash."),
                        tint: Palette.amber
                    )
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 8)
                } else {
                    InfoNote(
                        icon: "shield.lefthalf.filled",
                        title: L("Repair covers your broken aliases, damaged preferences, invalid personal LaunchAgents and confirmed leftovers."),
                        message: app.settings.autoCleanBrokenStartupAgents
                            ? L("Verified broken personal startup agents move to the Trash automatically during a scan. Everything else waits for your confirmation.")
                            : L("System files, live preferences and security settings are never changed.")
                    )
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.bottom, 8)
                }
                let selectableIDs = Set(selectable.map(\.id))
                let allSelectableSelected = !selectableIDs.isEmpty && selectableIDs.isSubset(of: model.selectedIDs)
                HStack(spacing: 8) {
                    Spacer()
                    Button { showSkipped = true } label: { Label(L("Skipped") + " \(model.skipped.count)", systemImage: "minus.circle") }
                        .buttonStyle(.bordered).controlSize(.small)
                    Button {
                        if allSelectableSelected {
                            model.deselectVisible(query: app.searchText)
                        } else {
                            model.selectAll(query: app.searchText)
                        }
                    } label: {
                        Label(allSelectableSelected ? L("Deselect All") : L("Select All"), systemImage: allSelectableSelected ? "xmark.circle" : "checkmark.circle")
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .disabled(selectable.isEmpty)
                    .help(allSelectableSelected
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
                    icon: "wrench.and.screwdriver",
                    title: L("Check for broken aliases, damaged preferences, invalid startup agents and confirmed leftovers."),
                    message: app.settings.autoCleanBrokenStartupAgents
                        ? L("Verified broken personal startup agents are cleaned up automatically. Other findings wait for you to select them for repair.")
                        : L("Scans are read-only. Nothing is selected until you choose a finding to repair."),
                    actionTitle: L("Run maintenance check"),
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
                    primaryTitle: L("Repair"),
                    primaryIcon: "wrench.adjustable",
                    isEnabled: !selected.isEmpty && !model.isWorking && !model.isScanning
                ) {
                    model.repairSelected()
                } onClear: {
                    model.deselectAll()
                }
            }
        }
        .sheet(item: $model.confirmation) { request in
            ConfirmationSheet(request: request) { model.performConfirmed(request) } onCancel: { model.confirmation = nil }
        }
        .sheet(item: $model.outcome) { outcome in OutcomeSheet(outcome: outcome) }
        .sheet(item: $detailItem) { item in ItemDetailView(item: item) }
        .sheet(isPresented: $showSkipped) { SkippedSheet(skipped: model.skipped) }
        .overlay(alignment: .bottom) {
            if let toast = model.toast { ToastView(text: toast).padding(.bottom, 70) }
        }
    }

    private var stats: some View {
        var facts: [SummaryFact] = [
            SummaryFact(icon: "link.circle.fill", label: L("Broken aliases"), value: "\(model.brokenAliases.count)", tint: Palette.amber, help: L("User-owned links only")),
            SummaryFact(icon: "bolt.slash", label: L("Invalid startup agents"), value: "\(model.invalidAgents.count)", tint: Palette.coral, help: L("Personal LaunchAgents")),
            SummaryFact(icon: "doc.badge.gearshape", label: L("Broken preferences"), value: "\(model.brokenPreferences.count)", tint: Palette.blue),
            SummaryFact(icon: "questionmark.folder", label: L("Confirmed leftovers"), value: "\(model.leftovers.count)", tint: Palette.violet),
        ]
        if model.deepScan {
            facts.append(SummaryFact(icon: "doc.text.magnifyingglass", label: L("Deep scan"), value: "\(model.deepCandidates.count)", tint: Palette.amber, help: L("Review manually")))
        }
        facts.append(SummaryFact(icon: "info.circle", label: L("Uncertain items"), value: "\(model.uncertain.count)", tint: .secondary, help: L("Kept informational")))
        let deepBytes = model.deepCandidates.reduce(0) { $0 + $1.size }
        let captionText: String
        if model.deepScan && !model.deepCandidates.isEmpty {
            captionText = Fmt.bytes(model.estimatedBytes) + " · " + L("+%d deep scan (%@)", model.deepCandidates.count, Fmt.bytes(deepBytes))
        } else {
            captionText = Fmt.bytes(model.estimatedBytes)
        }
        return SummaryCard(
            label: L("Findings"),
            value: "\(model.findingCount)",
            caption: captionText,
            facts: facts
        )
    }

    private var resultsList: some View {
        List(selection: $model.selectedIDs) {
            if !actionable.isEmpty {
                Section {
                    ForEach(actionable) { item in
                        row(item)
                    }
                } header: {
                    listHeader(L("Findings"), icon: "wrench.and.screwdriver", count: actionable.count, size: actionable.reduce(0) { $0 + $1.size }, tint: Palette.accent)
                }
            }
            if !deepCandidates.isEmpty {
                Section {
                    ForEach(deepCandidates) { item in
                        row(item)
                    }
                } header: {
                    listHeader(L("Deep scan candidates"), icon: "doc.text.magnifyingglass", count: deepCandidates.count, size: deepCandidates.reduce(0) { $0 + $1.size }, tint: Palette.amber)
                } footer: {
                    Text(L("Select All includes these candidates. Review each path before moving it to the Trash."))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            if !informational.isEmpty {
                Section {
                    ForEach(informational) { item in
                        row(item)
                    }
                } header: {
                    listHeader(L("Informational"), icon: "info.circle", count: informational.count, size: informational.reduce(0) { $0 + $1.size }, tint: .secondary)
                } footer: {
                    Text(model.deepScan
                         ? L("Shared helpers and unmounted links stay informational so Purr never removes active infrastructure.")
                         : L("Uncertain items are never repaired automatically. Turn on Deep scan to review single-location leftovers and matching app-name folders."))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if visible.isEmpty {
                let isSearching = !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                EmptyStateView(
                    icon: isSearching ? "magnifyingglass" : "checkmark.seal",
                    title: isSearching ? L("No results") : L("No problems found."),
                    message: isSearching ? L("Try a different search.") : L("Your personal startup definitions look valid.")
                )
            }
        }
    }

    private func row(_ item: ScanItem) -> some View {
        ScanItemRow(
            item: item,
            selected: model.selectedIDs.contains(item.id),
            selectable: model.isSelectable(item),
            onToggle: { model.toggle(item) },
            onReveal: { FileSafety.revealInFinder(item.url) },
            onInfo: { detailItem = item },
            onIgnore: { app.ignore(item) }
        )
        .tag(item.id)
        .selectionDisabled(!model.isSelectable(item))
        .listRowBackground(Color.clear)
    }

    private func listHeader(_ title: String, icon: String, count: Int, size: Int64, tint: Color) -> some View {
        HStack(spacing: 8) {
            IconTile(symbol: icon, tint: tint, size: 24)
            Text(title).font(.system(size: 12, weight: .semibold))
            Text("\(count)").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(Color.primary.opacity(0.06)))
            Spacer()
            Text(Fmt.bytes(size)).font(.system(size: 10.5, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
        }
        .textCase(nil)
        .padding(.vertical, 4)
    }
}
