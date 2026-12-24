import SwiftUI

struct LoginItemsView: View {
    @ObservedObject var model: LoginItemsModel
    @State private var refreshOnReturn = false
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme

    private var visibleManageable: [LoginRecord] {
        filter(model.manageable)
    }
    private var visibleBackground: [LoginRecord] {
        filter(model.background)
    }

    private func filter(_ records: [LoginRecord]) -> [LoginRecord] {
        let query = app.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return records }
        return records.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.publisher.localizedCaseInsensitiveContains(query)
                || $0.identifier.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                module: .loginItems,
                title: L("Login Items"),
                message: L("Purr reads user Login Agents and the background items macOS reports. User agents can be switched on or off; system-managed items open in System Settings.")
            ) {
                Button {
                    model.startScan()
                } label: {
                    Label(model.lastScan == nil ? L("Scan") : L("Scan Again"), systemImage: "person.badge.key")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.large)
                .disabled(model.isScanning)
                Button {
                    refreshOnReturn = true; model.openSystemSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .help(L("Open Login Items & Extensions"))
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

            if model.lastScan == nil && model.records.isEmpty && !model.isScanning {
                EmptyStateView(icon: "person.badge.key", title: L("Scan login items"), message: L("Only user LaunchAgents can be switched here. System daemons are never touched."), actionTitle: L("Scan login items"), action: { model.startScan() })
            } else if model.lastScan != nil && model.records.isEmpty && !model.isScanning && model.readableBackgroundItems && !model.backgroundItemsTimedOut {
                EmptyStateView(icon: "person.badge.key", title: L("No login items were found."), message: L("Only user LaunchAgents can be switched here. System daemons are never touched."), actionTitle: L("Scan Again"), action: { model.startScan() })
            } else {
                let agentsPending = model.isScanning && model.manageable.isEmpty && model.lastScan == nil
                let backgroundPendingOrUnreadable = (model.isScanning && model.background.isEmpty)
                    || (model.lastScan != nil && !model.isScanning && (!model.readableBackgroundItems || model.backgroundItemsTimedOut))
                let isSearching = !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        SummaryCard(
                            label: L("User LaunchAgents"),
                            value: agentsPending ? "—" : "\(model.manageable.count)",
                            caption: L("Manageable"),
                            facts: [
                                SummaryFact(icon: "gearshape.2", label: L("Background items"), value: backgroundPendingOrUnreadable ? "—" : "\(model.background.count)", tint: Palette.violet, help: L("Managed by macOS")),
                                SummaryFact(icon: "power", label: L("Loaded"), value: agentsPending ? "—" : "\(model.records.filter { $0.isLoaded }.count)", tint: Palette.green, help: L("Startup status is read from launchd."))
                            ]
                        )
                        if isSearching && visibleManageable.isEmpty && visibleBackground.isEmpty {
                            EmptyStateView(icon: "magnifyingglass", title: L("No results"), message: L("Try a different search."))
                                .frame(height: 220)
                        }
                        if !model.isScanning && model.backgroundItemsTimedOut {
                            BannerView(
                                icon: "clock",
                                title: L("macOS took too long to report background items."),
                                message: L("macOS took too long to report background items. Scan again to retry."),
                                tint: Palette.amber,
                                actionTitle: L("Scan Again"),
                                action: { model.startScan() }
                            )
                        } else if model.lastScan != nil && !model.isScanning && !model.readableBackgroundItems {
                            BannerView(
                                icon: "info.circle",
                                title: L("Background item details are limited without Full Disk Access."),
                                message: L("Purr could not read the system background item list. It shows user LaunchAgents instead."),
                                tint: Palette.amber,
                                actionTitle: L("Open Privacy Settings"),
                                action: { refreshOnReturn = true; SystemActions.openPrivacySettings() }
                            )
                        }
                        if !visibleManageable.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                SectionTitle(title: L("User LaunchAgents"), subtitle: L("Only user LaunchAgents can be switched here. System daemons are never touched."))
                                VStack(spacing: 8) {
                                    ForEach(visibleManageable) { record in
                                        LoginRow(record: record) {
                                            model.requestToggle(record)
                                        } openSettings: {
                                            refreshOnReturn = true; model.openSystemSettings()
                                        }
                                    }
                                }
                            }
                        }
                        if !visibleBackground.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                SectionTitle(title: L("Background items"), subtitle: L("This entry is managed by macOS or another app. Use Login Items & Extensions settings."))
                                VStack(spacing: 8) {
                                    ForEach(visibleBackground.prefix(120)) { record in
                                        LoginRow(record: record) {
                                            refreshOnReturn = true; model.openSystemSettings()
                                        } openSettings: {
                                            refreshOnReturn = true; model.openSystemSettings()
                                        }
                                    }
                                    if visibleBackground.count > 120 {
                                        Text(L("Showing the first 120. Search to narrow the list."))
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .padding(.top, 4)
                                    }
                                }
                            }
                        }
                        if !model.notes.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(Set(model.notes)).sorted(), id: \.self) { note in
                                    HStack(alignment: .top, spacing: 6) {
                                        Circle().fill(Palette.accent.opacity(0.5)).frame(width: 4, height: 4).padding(.top, 6)
                                        Text(note).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))
                        }
                    }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .padding(.bottom, 24)
                    .contentColumn()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.background(scheme))
        .sheet(item: $model.confirmation) { request in
            ConfirmationSheet(request: request) { model.performConfirmed(request) } onCancel: { model.confirmation = nil }
        }
        .sheet(item: $model.outcome) { outcome in OutcomeSheet(outcome: outcome) }
        .overlay(alignment: .bottom) {
            if let toast = model.toast { ToastView(text: toast).padding(.bottom, 24) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard refreshOnReturn else { return }
            refreshOnReturn = false
            if !model.isScanning { model.startScan() }
        }
        .task {
            if model.lastScan == nil && model.records.isEmpty && !model.isScanning { model.startScan() }
        }
    }
}

struct LoginRow: View {
    var record: LoginRecord
    var action: () -> Void
    var openSettings: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var tint: Color {
        record.manageability == .manageable ? Palette.accent : Palette.violet
    }

    var body: some View {
        HStack(spacing: 11) {
            IconTile(symbol: record.manageability == .manageable ? "bolt.badge.clock.fill" : "gearshape.2.fill", tint: tint, size: 34)
            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(record.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    if record.manageability == .manageable {
                        Pill(text: L("Manageable"), tint: Palette.accent)
                    } else {
                        Pill(text: L("Managed by macOS"), tint: Palette.violet)
                    }
                    if let enabled = record.enabled {
                        Pill(text: enabled ? L("Enabled") : L("Disabled"), tint: enabled ? Palette.green : .secondary)
                    }
                }
                Text("\(record.publisher) · \(record.status)")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                Text(record.manageability == .manageable ? L("Source: personal LaunchAgent") : L("Source: macOS background item"))
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                if let detail = record.detail, !detail.isEmpty {
                    Text(detail).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            ActionIconButton(symbol: "sparkles", help: L("Explain with AI"), tint: Palette.violet, size: 11.5) {
                AppModel.current?.explainLoginItemWithAI(record)
            }
            .opacity(hovering ? 1 : 0.55)
            if record.manageability == .manageable, let enabled = record.enabled {
                Button(enabled ? L("Disable") : L("Enable"), action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Button(L("Open System Settings"), action: openSettings)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hovering ? Palette.cardHover(scheme) : Palette.card(scheme))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(hovering ? tint.opacity(0.35) : Palette.stroke(scheme), lineWidth: 1))
        )
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L("Explain with AI")) { AppModel.current?.explainLoginItemWithAI(record) }
            if record.manageability == .manageable, let enabled = record.enabled {
                Button(enabled ? L("Disable") : L("Enable"), action: action)
            } else {
                Button(L("Open System Settings"), action: openSettings)
            }
        }
    }
}
