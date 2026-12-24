import SwiftUI
import AppKit

struct RootView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: 242)
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.14))
                        .frame(width: 1)
                }
            VStack(spacing: 0) {
                if app.shouldShowUpdateBanner {
                    UpdateBannerView()
                }
                if moduleSupportsSearch {
                    HStack(spacing: 8) {
                        DetailSearchBar(prompt: searchPrompt, embedded: true)
                        AIHelperTopBarButton()
                    }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.top, 12)
                    .padding(.bottom, 2)
                } else {
                    HStack {
                        Spacer()
                        AIHelperTopBarButton()
                    }
                    .padding(.horizontal, Layout.horizontalPadding)
                    .contentColumn()
                    .padding(.top, 12)
                    .padding(.bottom, 0)
                }
                ModuleDetailView()
                    .background(Palette.background(scheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Palette.background(scheme))
        }
        .preferredColorScheme(app.settings.appearance.colorScheme)
        .sheet(isPresented: $app.showAbout) { AboutView() }
        .sheet(isPresented: $app.showHelp) { HelpView() }
        .sheet(isPresented: Binding(
            get: { app.aiHelper.isPresented },
            set: { presented in
                if !presented {
                    app.aiHelper.dismiss()
                } else {
                    app.aiHelper.isPresented = true
                }
            }
        )) {
            AIHelperSheet(helper: app.aiHelper)
                .environmentObject(app)
        }
        .sheet(item: $app.drivePrompt) { volume in
            DrivePromptView(volume: volume)
                .environmentObject(app)
        }
        .sheet(item: $app.trashedAppPrompt) { alert in
            TrashedAppPromptSheet(alert: alert)
                .environmentObject(app)
        }
        .overlay(alignment: .bottom) {
            if let toast = app.toast {
                ToastView(text: toast.text)
                    .id(toast.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: app.toast)
        .onExitCommand {
            app.cancelCurrentScan()
        }
        .onAppear {
            app.applyAppearance()
            app.openMainWindowHandler = { openWindow(id: "main") }
        }
        .onChange(of: app.settings.appearance) { _, _ in app.applyAppearance() }
        .frame(minWidth: 1_020, minHeight: 680)
    }

    private var moduleSupportsSearch: Bool {
        ![ModuleID.health, .power, .permanentDelete].contains(app.selectedModule)
    }

    private var searchPrompt: String {
        if app.selectedModule == .overview { return L("Search all results") }
        return L("Search results, paths and categories")
    }
}

struct DetailSearchBar: View {
    var prompt: String
    var embedded: Bool = false
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    var body: some View {
        let bar = HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(focused ? Palette.link(scheme) : .secondary)
            TextField(prompt, text: $app.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
            if !app.searchText.isEmpty {
                Button {
                    app.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L("Clear"))
            } else {
                Text(L("⌘F"))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05))
                    )
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Palette.cardStrong(scheme))
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.14 : 0.03), radius: 6, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    focused ? Palette.accent.opacity(0.65) : Palette.stroke(scheme),
                    lineWidth: focused ? 1.4 : 1
                )
        )
        .onChange(of: app.searchFocusRequest) { _, _ in focused = true }

        if embedded {
            bar
        } else {
            bar
                .padding(.horizontal, Layout.horizontalPadding)
                .contentColumn()
                .padding(.top, 12)
                .padding(.bottom, 2)
        }
    }
}

struct AIHelperTopBarButton: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    private var enabled: Bool { app.settings.aiOrganizerEnabled }
    private var isLocal: Bool { app.settings.aiEndpointConfiguration.isLocalEndpoint }

    var body: some View {
        Button {
            app.openAIHelperForCurrentModule()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(enabled ? (isLocal ? Palette.green : Palette.violet) : .secondary)
                Text(L("AI Helper"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(enabled ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(hovering ? Palette.cardHover(scheme) : Palette.cardStrong(scheme))
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.14 : 0.03), radius: 6, y: 2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        enabled
                            ? (isLocal ? Palette.green : Palette.violet).opacity(hovering ? 0.55 : 0.30)
                            : Palette.stroke(scheme),
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(L("Ask AI to explain what is on this screen and why to remove, move, disable, or keep items (⌘⇧E)"))
    }
}

struct SidebarView: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(SidebarSection.allCases) { section in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(section.title)
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(1.0)
                                .textCase(.uppercase)
                                .foregroundStyle(Color.white.opacity(0.42))
                                .padding(.horizontal, 12)
                                .padding(.bottom, 1)
                            ForEach(ModuleID.allCases.filter { $0.section == section }) { module in
                                SidebarRow(
                                    module: module,
                                    badge: badge(for: module),
                                    isAttentionBadge: isAttentionModule(module),
                                    isScanning: isScanning(module),
                                    isSelected: app.selectedModule == module
                                ) {
                                    withAnimation(.easeOut(duration: 0.16)) { app.select(module) }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 9)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            footer
        }
        .background(
            ZStack {
                Palette.sidebarGradient
                LinearGradient(colors: [Palette.accent.opacity(0.18), .clear], startPoint: .topTrailing, endPoint: .center)
            }
            .ignoresSafeArea()
        )
    }

    private var header: some View {
        HStack(spacing: 11) {
            BrandMark(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("Purr")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(L("Local Mac care"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.54))
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Divider().overlay(Color.white.opacity(0.10))
            HStack(spacing: 7) {
                let cloudAI = app.settings.aiOrganizerEnabled && !app.settings.aiEndpointConfiguration.isLocalEndpoint
                Image(systemName: cloudAI ? "sparkles" : "lock.shield.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.accentBright)
                Text(cloudAI ? L("Local + opt-in AI") : L("Local only"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.62))
                Spacer()
                Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")")
                    .font(.system(size: 10, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.40))
            }
            .padding(.horizontal, 16)
            HStack(spacing: 6) {
                SidebarFooterButton(title: L("Help"), symbol: "questionmark.circle") {
                    app.showHelp = true
                }
                Spacer()
                SidebarFooterSettingsButton(title: L("Settings"), symbol: "gearshape")
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .padding(.top, 4)
    }

    private func isAttentionModule(_ module: ModuleID) -> Bool {
        switch module {
        case .health, .optimize, .security: return true
        default: return false
        }
    }

    private func isScanning(_ module: ModuleID) -> Bool {
        switch module {
        case .overview: return app.isGlobalScanning
        case .disk: return app.disk.isScanning
        case .optimize: return app.optimize.isScanning
        case .maintenance: return app.maintenance.isScanning
        case .uninstaller: return app.uninstaller.isScanning
        case .updater: return app.updater.isScanning
        case .privacy: return app.privacy.isScanning
        case .extensions: return app.extensions.isScanning
        case .loginItems: return app.loginItems.isScanning
        case .security: return app.security.isReading
        case .organizer: return app.organizer.isScanning || app.organizer.isPlanningAI
        default: return false
        }
    }

    private func badge(for module: ModuleID) -> String? {
        switch module {
        case .overview: return nil
        case .disk:
            let count = app.disk.items.filter { ($0.category != .trash || $0.isExternal) && !$0.isInformational && !$0.isProtected }.count
            return count > 0 ? "\(count)" : nil
        case .optimize:
            let count = app.optimize.snapshot?.attentionCount ?? 0
            return count > 0 ? "\(count)" : nil
        case .maintenance:
            let count = app.maintenance.findingCount
            return count > 0 ? "\(count)" : nil
        case .uninstaller:
            return app.uninstaller.apps.isEmpty ? nil : "\(app.uninstaller.apps.count)"
        case .updater:
            let count = app.updater.availableRecords.count
            return count > 0 ? "\(count)" : nil
        case .privacy:
            let count = app.privacy.items.filter { $0.category != .recentItems && !$0.isInformational && !$0.isProtected }.count
            return count > 0 ? "\(count)" : nil
        case .extensions:
            return app.extensions.records.isEmpty ? nil : "\(app.extensions.records.count)"
        case .loginItems:
            return app.loginItems.records.isEmpty ? nil : "\(app.loginItems.records.count)"
        case .health:
            return app.health.activeAlerts.isEmpty ? nil : "\(app.health.activeAlerts.count)"
        case .security:
            let count = app.security.snapshot?.attentionCount ?? 0
            return count > 0 ? "\(count)" : nil
        case .organizer:
            let count = app.organizer.plan?.operations.count ?? 0
            return count > 0 ? "\(count)" : nil
        case .power, .permanentDelete:
            return nil
        }
    }
}

struct SidebarRow: View {
    var module: ModuleID
    var badge: String?
    var isAttentionBadge: Bool = false
    var isScanning: Bool = false
    var isSelected: Bool
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: module.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? Palette.accentBright : (hovering ? Color.white.opacity(0.84) : Color.white.opacity(0.60)))
                Text(module.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.white : (hovering ? Color.white.opacity(0.94) : Color.white.opacity(0.80)))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isScanning {
                    ProgressView()
                        .controlSize(.mini)
                        .colorScheme(.dark)
                        .scaleEffect(0.75)
                } else if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(
                            isAttentionBadge
                                ? Palette.amber
                                : (isSelected ? Color.white.opacity(0.95) : Color.white.opacity(0.58))
                        )
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(
                                isAttentionBadge
                                    ? Palette.amber.opacity(0.20)
                                    : Color.white.opacity(isSelected ? 0.18 : 0.09)
                            )
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.14) : (hovering ? Color.white.opacity(0.065) : Color.clear))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isSelected ? Color.white.opacity(0.12) : Color.clear, lineWidth: 0.75)
                    )
                    .overlay(alignment: .leading) {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Palette.accentBright)
                                .frame(width: 2.5, height: 16)
                                .padding(.leading, 1)
                        }
                    }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct SidebarFooterButton: View {
    var title: String
    var symbol: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovering ? Color.white : Color.white.opacity(0.68))
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering ? Color.white.opacity(0.08) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct SidebarFooterSettingsButton: View {
    var title: String
    var symbol: String
    @State private var hovering = false

    var body: some View {
        SettingsLink {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovering ? Color.white : Color.white.opacity(0.68))
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(hovering ? Color.white.opacity(0.08) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct ModuleDetailView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Group {
            switch app.selectedModule {
            case .overview:
                OverviewView(health: app.health)
            case .health:
                HealthView(model: app.health)
            case .disk:
                DiskCleanupView(model: app.disk)
            case .optimize:
                OptimizeView(model: app.optimize)
            case .maintenance:
                MaintenanceView(model: app.maintenance)
            case .uninstaller:
                UninstallerView(model: app.uninstaller)
            case .updater:
                UpdaterView(model: app.updater)
            case .power:
                PowerView(model: app.power)
            case .security:
                SecurityView(model: app.security)
            case .extensions:
                ExtensionsView(model: app.extensions)
            case .loginItems:
                LoginItemsView(model: app.loginItems)
            case .privacy:
                PrivacyView(model: app.privacy)
            case .organizer:
                OrganizerView(model: app.organizer)
            case .permanentDelete:
                PermanentDeleteView(model: app.permanentDelete)
            }
        }
        .environmentObject(app)
    }
}

// MARK: - About, Help, Drive prompt

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 16) {
            BrandMark(size: 74)
                .padding(.top, 6)
            VStack(spacing: 4) {
                Text("Purr").font(.system(size: 26, weight: .bold, design: .rounded))
                Text(L("A calm, local Mac care utility.")).font(.system(size: 12.5)).foregroundStyle(.secondary)
                Text(L("Version %@ (%@)", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0", Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"))
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            VStack(alignment: .leading, spacing: 8) {
                bullet("lock.shield.fill", L("Purr keeps scans on your Mac. Apart from verified broken personal LaunchAgents cleaned automatically when enabled, changes wait for your confirmation."))
                bullet("waveform.path.ecg", L("Mac Health shows live CPU, memory, disk, battery and network readings, with a menu bar popover for quick actions."))
                bullet("arrow.triangle.2.circlepath", L("App Updater reads each app's own update feed and opens the vendor's page; Purr never installs an update itself."))
                bullet("internaldrive.fill", L("Cleanup scans read names, sizes and dates. The Security check-up reads macOS protection state and TCP socket metadata. Nothing is uploaded."))
                bullet("applelogo", L("Made for Apple silicon."))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.035)))
            Text(L("Purr is an original, independent utility for keeping your Mac in good shape."))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Close")) { dismiss() }.buttonStyle(.borderedProminent).tint(Palette.accent)
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func bullet(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Palette.accent).frame(width: 16)
            Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension Notification.Name {
    static let purrShowHelp = Notification.Name("purr.showHelp")
}

struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Help & Safety")).font(.system(size: 22, weight: .bold, design: .rounded))
                    Text(L("How Purr works")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            }
            .padding(22)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    helpSection(icon: "shield.lefthalf.filled", title: L("Destructive actions show what will change, ask for confirmation, and recheck each path right before acting. The exception is verified broken personal LaunchAgents: with automatic startup cleanup on, they move to the Trash during a scan and can be restored from it."))
                    helpSection(icon: "trash", title: L("Routine cleanup and app removal use the Trash. Emptying the Trash and Permanent Delete are separate, explicit actions."))
                    helpSection(icon: "lock", title: L("Purr never asks for an administrator password and never bypasses macOS privacy protections."))
                    helpSection(icon: "waveform.path.ecg", title: L("Mac Health reads live values from Apple-supported interfaces. Quit Selected Apps asks apps to quit; it never forces a system-wide purge. The Accessibility check is opt-in and used only for the responsiveness check."))
                    helpSection(icon: "menubar.rectangle", title: L("The menu bar popover offers Scan, Speed Up & Optimize, Quit Selected Apps, Eject All and live readings. Background mode keeps Purr available after the window closes; Open at Login uses the supported macOS login-item API."))
                    helpSection(icon: "gearshape.2", title: L("System settings that macOS does not let apps change are opened in System Settings or in the browser. Purr explains the limitation instead of pretending to change them."))
                    helpSection(icon: "arrow.triangle.2.circlepath", title: L("App Updater only reads the update feed each app publishes. It never downloads or runs an installer; App Store and Apple apps open their supported update pages."))
                    helpSection(icon: "folder.badge.gearshape", title: L("Folder Organizer previews every file move before changing disk and records each batch for one-click Undo. Offline rules run locally; optional AI structuring (DeepSeek or local Ollama) is off by default and sends file metadata only, never file contents."))
                    HStack(alignment: .top, spacing: 12) {
                        IconTile(symbol: "keyboard", tint: Palette.violet, size: 30)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L("Keyboard")).font(.system(size: 12.5, weight: .semibold))
                            Text(L("⌘1–⌘9 switch modules, and ⌘0 opens Mac Health.")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            Text(L("⌘⇧U opens App Updater, ⌘⇧O opens Speed Up & Optimize, and ⌘⇧S opens Security.")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            Text(L("⌘F searches the visible results. ⌘/ opens Help & Safety.")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            Text(L("↑ and ↓ move through results. ⌘A selects all visible items in selectable lists; ⌘⇧A clears them.")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                            Text(L("⌘R scans again. ⌘. or Escape cancels a scan.")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Palette.violet.opacity(0.06)))
                    helpSection(icon: "exclamationmark.triangle", title: L("Some macOS data needs Full Disk Access, which Purr never requests automatically. Browser passwords and protected site data are managed by the browser."))
                    helpSection(icon: "externaldrive.badge.xmark", title: L("Permanent deletion cannot defeat SSD wear levelling, APFS snapshots, backups or cloud copies."))
                    helpSection(icon: "signature", title: L("The app is signed to run locally, not notarised for distribution."))
                }
                .padding(22)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("Got it")) { dismiss() }.buttonStyle(.borderedProminent).tint(Palette.accent).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 640)
        .frame(minHeight: 440, idealHeight: 560, maxHeight: 640)
    }

    private func helpSection(icon: String, title: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: icon, tint: Palette.accent, size: 30)
            Text(title).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DrivePromptView: View {
    var volume: VolumeInfo
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var askAlways = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                IconTile(symbol: "externaldrive.fill", tint: Palette.blue, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Would you like to scan %@?", volume.name)).font(.system(size: 18, weight: .bold, design: .rounded))
                    Text(L("Review external drive results")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            Text(L("Items on an external drive are never selected automatically. Review the volume, Trash and temporary files before cleaning."))
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Label(Fmt.bytes(volume.available) + " " + L("free"), systemImage: "internaldrive")
                Label(Fmt.bytes(volume.total), systemImage: "externaldrive")
            }
            .font(.system(size: 11, weight: .medium))
            Toggle(L("Always ask for connected drives"), isOn: $askAlways)
                .onChange(of: askAlways) { _, value in app.settings.externalDrivePrompt = value }
                .font(.system(size: 11.5))
            Divider()
            HStack {
                Button(L("Not Now")) { dismiss() }
                Spacer()
                Button(L("Scan Drive")) {
                    app.select(.disk)
                    app.disk.startExternalScan(volume)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear { askAlways = app.settings.externalDrivePrompt }
    }
}

struct TrashedAppPromptSheet: View {
    var alert: TrashedAppAlert
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var selectedIDs: Set<String> = []
    @State private var isWorking = false

    private var selectedItems: [ScanItem] {
        alert.associations.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                IconTile(symbol: "trash.slash.fill", tint: Palette.coral, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("%@ was moved to the Trash", alert.appName))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Text(L("Purr found %d associated support files (%@). Select any you want to move to the Trash too.", alert.associations.count, Fmt.bytes(alert.totalBytes)))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(20)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(alert.associations.enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 9) {
                            Button {
                                if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) } else { selectedIDs.insert(item.id) }
                            } label: {
                                CheckCircle(selected: selectedIDs.contains(item.id))
                            }
                            .buttonStyle(.plain)
                            IconTile(symbol: item.category.symbol, tint: Palette.tint(for: item.category), size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text(item.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                    if item.isAppData { Pill(text: L("App data"), tint: Palette.coral) }
                                    if item.isDeepScanCandidate { Pill(text: L("Name match"), tint: Palette.amber) }
                                }
                                Text(item.displayPath)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Text(Fmt.bytes(item.size))
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                        if index < alert.associations.count - 1 {
                            Divider().opacity(0.3)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            Divider()
            HStack(spacing: 10) {
                Button(L("Keep Files")) { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Text(Fmt.bytes(selectedItems.reduce(0) { $0 + $1.size }))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button(L("Move Selected to Trash")) {
                    guard !isWorking, !selectedItems.isEmpty else { return }
                    isWorking = true
                    let chosen = selectedItems
                    Task {
                        let outcome = await app.uninstaller.trashSentinelItems(chosen)
                        isWorking = false
                        app.uninstaller.outcome = outcome
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.coral)
                .disabled(selectedItems.isEmpty || isWorking)
            }
            .padding(16)
        }
        .background(Palette.background(scheme))
        .frame(width: 620, height: 460)
        .onAppear {
            selectedIDs = Set(alert.associations.filter { !$0.isAppData && !$0.isDeepScanCandidate }.map(\.id))
        }
    }
}
