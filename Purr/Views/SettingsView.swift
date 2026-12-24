import SwiftUI
import AppKit
import UserNotifications

struct SettingsView: View {
    @ObservedObject var app: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var ignoreListStore: IgnoreListStore
    @ObservedObject var activityHistory: HealthHistoryStore
    @Environment(\.colorScheme) private var scheme
    @State private var tab: SettingsTab = .general
    @State private var notificationDenied = false
    @State private var showReset = false
    @State private var showHelpSheet = false
    @State private var showAboutSheet = false
    @State private var showClearActivity = false
    @State private var permissionItems: [PermissionStatusItem] = []
    @State private var aiKeyDraft = ""
    @State private var aiHasStoredKey = false
    @State private var aiKeySavedNotice: String?
    @State private var aiTestingConnection = false
    @State private var aiConnectionMessage: String?
    @State private var aiConnectionSucceeded = false
    @State private var aiFetchedModels: [String] = []
    @State private var aiFetchingModels = false

    init(app: AppModel, initialTab: SettingsTab = .general) {
        self._app = ObservedObject(wrappedValue: app)
        self._settings = ObservedObject(wrappedValue: app.settings)
        self._ignoreListStore = ObservedObject(wrappedValue: app.ignoreList)
        self._activityHistory = ObservedObject(wrappedValue: app.health.activity)
        self._tab = State(initialValue: initialTab)
    }

    enum SettingsTab: String, CaseIterable, Identifiable {
        case general, ai, menuBar, permissions, ignore, notifications, updates, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .general: return L("General")
            case .ai: return L("AI Assistant")
            case .menuBar: return L("Menu Bar")
            case .permissions: return L("Permissions")
            case .ignore: return L("Ignore list")
            case .notifications: return L("Notifications")
            case .updates: return L("Updates")
            case .about: return L("About")
            }
        }
        var symbol: String {
            switch self {
            case .general: return "slider.horizontal.3"
            case .ai: return "sparkles"
            case .menuBar: return "menubar.rectangle"
            case .permissions: return "checkmark.shield"
            case .ignore: return "eye.slash"
            case .notifications: return "bell"
            case .updates: return "arrow.triangle.2.circlepath"
            case .about: return "info.circle"
            }
        }
    }

    private func refreshNotificationPermission() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        notificationDenied = status == .denied
        settings.notificationsEnabled = status == .authorized || status == .provisional
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    BrandMark(size: 26)
                    Text("Purr").font(.system(size: 14, weight: .bold, design: .rounded))
                }
                .padding(.horizontal, 12)
                .padding(.top, 14)
                .padding(.bottom, 10)
                ForEach(SettingsTab.allCases) { item in
                    SettingsSidebarRow(item: item, isSelected: tab == item) {
                        tab = item
                    }
                    .padding(.horizontal, 8)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.shield.fill").font(.system(size: 10)).foregroundStyle(Palette.accent)
                        Text(L("Scan data stays on this Mac")).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    }
                    Button(L("Reset") + "…") { showReset = true }
                        .buttonStyle(.borderless)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
            }
            .frame(width: 184)
            .background(Color.primary.opacity(scheme == .dark ? 0.03 : 0.025))
            Divider()
            ScrollView {
                Group {
                    switch tab {
                    case .general: general
                    case .ai: aiAssistant
                    case .menuBar: menuBar
                    case .permissions: permissions
                    case .ignore: ignoreList
                    case .notifications: notifications
                    case .updates: updates
                    case .about: about
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Palette.background(scheme))
        .preferredColorScheme(settings.appearance.colorScheme)
        .task(id: tab) {
            if tab == .notifications { await refreshNotificationPermission() }
            if tab == .permissions { permissionItems = await PermissionGuidance.readinessItems() }
            if tab == .ai { refreshAIKeyState() }
        }
        .onAppear {
            if let requested = app.requestedSettingsTab {
                tab = requested
                app.requestedSettingsTab = nil
            }
            if tab == .ai { refreshAIKeyState() }
        }
        .onChange(of: app.requestedSettingsTab) { _, requested in
            if let requested {
                tab = requested
                app.requestedSettingsTab = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.refreshLoginItemStatus()
            if tab == .notifications { Task { await refreshNotificationPermission() } }
            if tab == .permissions { Task { permissionItems = await PermissionGuidance.readinessItems() } }
        }
        .sheet(isPresented: $showHelpSheet) {
            HelpView().environmentObject(app)
        }
        .sheet(isPresented: $showAboutSheet) {
            AboutView().environmentObject(app)
        }
        .alert(L("Reset all settings?"), isPresented: $showReset) {
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Reset"), role: .destructive) {
                let disableLoginItem = settings.openAtLogin || LoginItemManager.isEnabled
                settings.reset()
                if disableLoginItem {
                    app.setOpenAtLogin(false)
                }
                app.loginItemError = nil
                app.cancelUpdateDownload()
                app.updateState = .idle
                app.isUpdateBannerDismissed = false
                app.ignoreList.clear()
                app.history.clear()
                app.health.clearActivity()
                app.organizer.undoStore.clear()
                app.clearAllScanCaches()
                refreshAIKeyState()
                app.uninstaller.appFolders = []
                app.disk.minimumSizeMB = Int64(settings.largeFileThresholdMB)
                Task { await app.updateNotificationSchedule(requestAuthorization: false) }
            }
        } message: {
            Text(L("This clears preferences, the ignore list, cleanup history and activity history."))
        }
        .confirmationDialog(L("Clear activity history?"), isPresented: $showClearActivity, titleVisibility: .visible) {
            Button(L("Clear"), role: .destructive) { app.health.clearActivity() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Only the numeric readings kept by Mac Health are removed. Cleanup history is separate."))
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle(L("General"), L("Appearance, language, scan limits and automatic cleanup."))
            settingsCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Appearance")).font(.system(size: 12, weight: .semibold))
                            Text(L("Light and dark appearance, or follow macOS.")).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.appearance) {
                            ForEach(AppearanceMode.allCases) { mode in Text(mode.title).tag(mode) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Divider().opacity(0.45)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Language")).font(.system(size: 12, weight: .semibold))
                            Text(L("English and Dutch interface strings.")).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.language) {
                            ForEach(AppLanguage.allCases) { language in Text(language.title).tag(language) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Divider().opacity(0.45)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Large files")).font(.system(size: 12, weight: .semibold))
                            Text(L("Minimum size")).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.largeFileThresholdMB) {
                            ForEach([10, 50, 100, 500, 1_000], id: \.self) { value in Text("\(value) MB").tag(value) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .onChange(of: settings.largeFileThresholdMB) { _, value in
                            app.disk.minimumSizeMB = Int64(value)
                        }
                    }
                }
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    settingsToggle(
                        title: L("Live Mac Health readings"),
                        subtitle: L("Read CPU, memory, disk, battery and network activity in the background."),
                        isOn: $settings.healthMonitoring
                    )
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Reading interval")).font(.system(size: 11.5, weight: .medium))
                            Text(L("Shorter intervals are more detailed but use a little more energy.")).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.sampleIntervalSeconds) {
                            ForEach([2, 3, 5, 10], id: \.self) { value in Text(L("%d seconds", value)).tag(value) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .disabled(!settings.healthMonitoring)
                    .opacity(settings.healthMonitoring ? 1 : 0.5)
                    Divider().opacity(0.45)
                    settingsToggle(
                        title: L("Keep activity history"),
                        subtitle: L("One numeric reading per minute, kept for seven days on this Mac."),
                        isOn: $settings.activityHistoryEnabled
                    )
                    HStack {
                        Text(L("Activity history is separate from cleanup history.")).font(.system(size: 10)).foregroundStyle(.tertiary)
                        Spacer()
                        Button(L("Clear Activity History…")) { showClearActivity = true }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(activityHistory.samples.isEmpty)
                    }
                }
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 10) {
                    settingsToggle(
                        title: L("Clean up broken startup agents automatically"),
                        subtitle: L("Moves personal LaunchAgents with no valid label or working program to the Trash during a scan. Unreadable definitions are left for review. Restore anything you need from the Trash."),
                        isOn: $settings.autoCleanBrokenStartupAgents
                    )
                    Text(L("Only files directly inside ~/Library/LaunchAgents are affected. Active agents, system daemons and ignored items are never touched."))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider().opacity(0.45)
                    settingsToggle(
                        title: L("Watch Trash for uninstalled apps (Sentinel)"),
                        subtitle: L("When you drag an app to the Trash in Finder, Purr checks for leftover support files and asks whether you want to clean them up too. Nothing is removed automatically."),
                        isOn: $settings.trashWatcherEnabled
                    )
                }
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Local only")).font(.system(size: 12, weight: .semibold))
                    Text(L("Purr has no account and sends no scan data anywhere. Update checks contact only Purr's own release feed and, when you run App Updater, each app's own update feed."))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) {
                        Label(L("Local scans"), systemImage: "eye")
                        Label(L("No admin password"), systemImage: "lock")
                        Label(L("Trash first"), systemImage: "trash")
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var menuBar: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle(L("Menu Bar"), L("Live readings and quick actions without opening the window."))
            settingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    settingsToggle(
                        title: L("Show Purr in the menu bar"),
                        subtitle: L("Click the icon for live readings, Scan, Quit Selected Apps and Eject All."),
                        isOn: Binding(
                            get: { settings.menuBarEnabled },
                            set: { enabled in
                                settings.menuBarEnabled = enabled
                                if !enabled && settings.backgroundMode {
                                    settings.backgroundMode = false
                                }
                            }
                        )
                    )
                    Divider().opacity(0.45)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Live menu bar indicators")).font(.system(size: 12, weight: .semibold))
                                Text(L("Choose which live readings appear next to the Purr icon and reorder them."))
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !settings.menuBarMetrics.isEmpty {
                                Text(MenuBarController.statusTitle(for: app.health.snapshot, metrics: settings.menuBarMetrics))
                                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                            }
                        }
                        VStack(spacing: 4) {
                            let orderedMetrics = settings.menuBarMetrics + MenuBarMetric.allCases.filter { !settings.menuBarMetrics.contains($0) }
                            ForEach(orderedMetrics) { metric in
                                let enabledIdx = settings.menuBarMetrics.firstIndex(of: metric)
                                HStack(spacing: 8) {
                                    Button {
                                        var updated = settings.menuBarMetrics
                                        if let idx = updated.firstIndex(of: metric) {
                                            updated.remove(at: idx)
                                        } else {
                                            updated.append(metric)
                                        }
                                        settings.menuBarMetrics = updated
                                    } label: {
                                        CheckCircle(selected: enabledIdx != nil)
                                    }
                                    .buttonStyle(.plain)
                                    Image(systemName: metric.symbol)
                                        .font(.system(size: 11))
                                        .foregroundStyle(enabledIdx != nil ? Palette.accent : .secondary)
                                        .frame(width: 16)
                                    Text(metric.title)
                                        .font(.system(size: 11.5, weight: enabledIdx != nil ? .medium : .regular))
                                    Spacer()
                                    if let idx = enabledIdx {
                                        ActionIconButton(symbol: "chevron.up", help: L("Move earlier"), size: 10) {
                                            guard idx > 0 else { return }
                                            var updated = settings.menuBarMetrics
                                            updated.swapAt(idx, idx - 1)
                                            settings.menuBarMetrics = updated
                                        }
                                        .disabled(idx == 0)
                                        ActionIconButton(symbol: "chevron.down", help: L("Move later"), size: 10) {
                                            guard idx + 1 < settings.menuBarMetrics.count else { return }
                                            var updated = settings.menuBarMetrics
                                            updated.swapAt(idx, idx + 1)
                                            settings.menuBarMetrics = updated
                                        }
                                        .disabled(idx + 1 >= settings.menuBarMetrics.count)
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                    .disabled(!settings.menuBarEnabled)
                    .opacity(settings.menuBarEnabled ? 1 : 0.5)
                    Divider().opacity(0.45)
                    settingsToggle(
                        title: L("Keep running when the window closes"),
                        subtitle: L("Purr stays in the menu bar instead of quitting. The Dock icon remains available."),
                        isOn: Binding(get: { settings.backgroundMode }, set: { app.setBackgroundMode($0) })
                    )
                    .disabled(!settings.menuBarEnabled)
                    .opacity(settings.menuBarEnabled ? 1 : 0.5)
                    settingsToggle(
                        title: L("Open at login"),
                        subtitle: app.loginItemStatus,
                        isOn: Binding(get: { settings.openAtLogin }, set: { app.setOpenAtLogin($0) })
                    )
                    if let error = app.loginItemError {
                        Text(error).font(.system(size: 10)).foregroundStyle(Palette.coral).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 12) {
                        Button(L("Open Login Items Settings")) { app.openLoginItemsSettings() }
                            .buttonStyle(.bordered)
                            .fixedSize()
                        Spacer()
                        Text(L("Login items are managed by macOS. Purr uses the supported login-item API."))
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Menu bar privacy & macOS visibility")).font(.system(size: 11, weight: .semibold))
                    Text(L("The menu bar shows the same local readings as Mac Health. Nothing is sent anywhere, and no process names appear in the menu bar itself."))
                        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(L("On macOS 26 and later, System Settings → Menu Bar can hide third-party menu bar items. If Purr's icon is hidden, enable Purr in Menu Bar settings."))
                        .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(L("Open Menu Bar Settings")) {
                            _ = SystemActions.open("x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                }
            }
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                settingsTitle(L("Permissions"), L("Everything Purr checks works without an administrator password. Every macOS permission below is optional."))
                Spacer()
                Button {
                    Task { permissionItems = await PermissionGuidance.readinessItems() }
                } label: {
                    Label(L("Refresh"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            ForEach(permissionItems) { item in
                settingsCard {
                    HStack(alignment: .top, spacing: 12) {
                        IconTile(
                            symbol: item.symbol,
                            tint: item.state == .granted ? Palette.green : (item.state == .needsApproval ? Palette.amber : Palette.blue),
                            size: 32
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(item.title).font(.system(size: 12.5, weight: .semibold))
                                Pill(
                                    text: item.state.title,
                                    tint: item.state == .granted ? Palette.green : (item.state == .needsApproval ? Palette.amber : .secondary)
                                )
                            }
                            Text(item.detail)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button(item.buttonTitle) {
                            if !SystemActions.open(item.settingsURL) {
                                SystemActions.openPrivacySettings()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("About ad-hoc signing & Full Disk Access")).font(.system(size: 11.5, weight: .semibold))
                    Text(PermissionGuidance.repairHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var ignoreList: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle(L("Ignore list"), L("Paths and folders on this list are skipped by scans and cannot be cleaned."))
            HStack(spacing: 8) {
                Button(L("Add Folder…")) { addIgnoreFolder() }
                    .buttonStyle(.bordered)
                Button(L("Add File…")) { addIgnoreFile() }
                    .buttonStyle(.bordered)
                Spacer()
                if !ignoreListStore.paths.isEmpty {
                    Button(L("Clear")) { ignoreListStore.clear() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
            }
            if ignoreListStore.paths.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "eye.slash").font(.system(size: 24, weight: .light)).foregroundStyle(.tertiary)
                    Text(L("Ignore list is empty.")).font(.system(size: 12, weight: .medium))
                    Text(L("Ignore lists are stored only on this Mac.")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(28)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.03)))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(ignoreListStore.paths.enumerated()), id: \.element) { index, path in
                        let isDir = FileSafety.isDirectory(URL(fileURLWithPath: path))
                        HStack(spacing: 8) {
                            Image(systemName: isDir ? "folder" : "doc").font(.system(size: 11)).foregroundStyle(Palette.accent)
                            Text(PathDisplay.short(path)).font(.system(size: 10.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            ActionIconButton(symbol: "xmark.circle.fill", help: L("Remove"), size: 12) {
                                ignoreListStore.remove(path)
                            }
                        }
                        .padding(.vertical, 6)
                        if index < ignoreListStore.paths.count - 1 {
                            Divider().opacity(0.32)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.card(scheme)))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.stroke(scheme), lineWidth: 1))
            }
        }
    }

    private func reminderLabel(_ days: Int) -> String {
        switch days {
        case 3: return L("Every 3 days")
        case 7: return L("Every 7 days")
        case 14: return L("Every 14 days")
        case 30: return L("Every 30 days")
        default: return L("Every %d days", days)
        }
    }

    private var notifications: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle(L("Notifications"), L("Reminders, health alerts and sound."))
            settingsCard {
                VStack(alignment: .leading, spacing: 14) {
                    settingsToggle(
                        title: L("Cleanup reminders"),
                        subtitle: L("Remind me when it has been a while since the last scan."),
                        isOn: $settings.cleanupReminders
                    )
                    .onChange(of: settings.cleanupReminders) { _, _ in reschedule() }
                    HStack {
                        Text(L("Reminder interval")).font(.system(size: 11.5))
                        Spacer()
                        Picker("", selection: $settings.reminderIntervalDays) {
                            ForEach(Rules.Reminder.optionDays, id: \.self) { days in
                                Text(reminderLabel(days)).tag(days)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .onChange(of: settings.reminderIntervalDays) { _, _ in reschedule() }
                    }
                    .disabled(!settings.cleanupReminders)
                    .opacity(settings.cleanupReminders ? 1 : 0.5)
                    Divider().opacity(0.45)
                    settingsToggle(
                        title: L("Trash reminder"),
                        subtitle: L("Tell me when the Trash is getting large."),
                        isOn: $settings.trashReminder
                    )
                    .onChange(of: settings.trashReminder) { _, _ in reschedule() }
                    HStack {
                        Text(L("Trash size threshold")).font(.system(size: 11.5))
                        Spacer()
                        Picker("", selection: $settings.trashThresholdMB) {
                            ForEach(Rules.trashAlertThresholdBytes, id: \.self) { bytes in
                                Text(Fmt.bytes(bytes)).tag(Int(bytes / 1_000_000))
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .disabled(!settings.trashReminder)
                    .opacity(settings.trashReminder ? 1 : 0.5)
                    Divider().opacity(0.45)
                    settingsToggle(
                        title: L("Low disk space alert"),
                        subtitle: L("Tell me when free space is running low."),
                        isOn: $settings.diskSpaceAlert
                    )
                    if settings.diskSpaceAlert {
                        HStack {
                            Text(L("Alert when free space is below")).font(.system(size: 11.5))
                            Spacer()
                            Picker("", selection: $settings.diskSpaceThresholdGB) {
                                Text(L("Automatic (10% of disk size)")).tag(0)
                                ForEach(Rules.diskSpaceAlertThresholdBytes, id: \.self) { bytes in
                                    Text(Fmt.bytes(bytes)).tag(Rules.diskSpaceThresholdGB(forOption: bytes))
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }
                }
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("Mac health alerts")).font(.system(size: 12.5, weight: .semibold))
                    Text(L("In-app alerts are always visible in Mac Health. Notifications are only delivered after you allow them below."))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    settingsToggle(
                        title: L("Memory pressure"),
                        subtitle: L("Warn when macOS reports elevated or critical memory pressure."),
                        isOn: $settings.memoryPressureAlert
                    )
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("High CPU use")).font(.system(size: 12, weight: .semibold))
                            Text(L("Warn after the processor stays busy for several readings.")).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.highCPUThreshold) {
                            ForEach([70, 80, 85, 90, 95], id: \.self) { value in Text("\(value)%").tag(value) }
                        }
                        .labelsHidden()
                        .frame(width: 82)
                        .disabled(!settings.highCPUAlert)
                        Toggle("", isOn: $settings.highCPUAlert)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(Palette.accent)
                    }
                    settingsToggle(
                        title: L("Drive health"),
                        subtitle: L("Warn when a drive reports a failing or unverified SMART status."),
                        isOn: $settings.driveHealthAlert
                    )
                    settingsToggle(
                        title: L("External drive connected"),
                        subtitle: L("Show a reminder to review a newly connected removable drive."),
                        isOn: $settings.externalDriveAlert
                    )
                }
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Notifications")).font(.system(size: 12, weight: .semibold))
                            Text(settings.notificationsEnabled ? L("Notifications are on.") : L("Notifications are off until you allow them."))
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button((notificationDenied || settings.notificationsEnabled) ? L("Open Notification Settings") : L("Allow Notifications…")) {
                            if notificationDenied || settings.notificationsEnabled {
                                SystemActions.openSettings(.notifications)
                            } else {
                                Task {
                                    await app.updateNotificationSchedule(requestAuthorization: true)
                                    await refreshNotificationPermission()
                                }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    Divider().opacity(0.45)
                    settingsToggle(
                        title: L("Play a sound when an action finishes"),
                        subtitle: nil,
                        isOn: $settings.soundEnabled
                    )
                    HStack(spacing: 8) {
                        Text(L("Sound")).font(.system(size: 11.5))
                        Spacer()
                        Picker("", selection: $settings.soundName) {
                            ForEach(["Glass", "Hero", "Ping", "Pop", "Purr", "Submarine", "Tink"], id: \.self) { name in
                                Text(name).tag(name)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        ActionIconButton(symbol: "play.circle", help: L("Sound"), tint: Palette.accent, size: 14) {
                            SoundPlayer.playSuccess(enabled: true, name: settings.soundName)
                        }
                    }
                    .disabled(!settings.soundEnabled)
                    .opacity(settings.soundEnabled ? 1 : 0.5)
                    Divider().opacity(0.45)
                    settingsToggle(
                        title: L("Prompt to scan a connected drive"),
                        subtitle: L("Show a prompt when a removable drive is connected."),
                        isOn: $settings.externalDrivePrompt
                    )
                }
            }
        }
    }

    private var updates: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle(L("Updates"), L("Startup checks for Purr, verified in-app updates and read-only app update checks."))
            settingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("App update checks")).font(.system(size: 12, weight: .semibold))
                            Text(L("Check the update feed each installed app publishes. Purr never installs an update."))
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            app.showMainWindow()
                            app.select(.updater)
                            app.updater.startScan()
                        } label: {
                            Label(L("Open App Updater"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                    }
                    settingsToggle(
                        title: L("Check app updates automatically"),
                        subtitle: L("Once a day at launch. Only the app’s own update feed is contacted."),
                        isOn: $settings.autoCheckAppUpdates
                    )
                    settingsToggle(
                        title: L("Include app updates in Scan"),
                        subtitle: L("Add the read-only app update check to the Overview Scan button. This contacts each app's own feed."),
                        isOn: $settings.appUpdatesInGlobalScan
                    )
                    HStack {
                        Text(L("Last app update check")).font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        Text(settings.lastAppUpdateCheck.map { Fmt.dateTime($0) } ?? L("Never checked"))
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    if !settings.skippedAppVersions.isEmpty {
                        HStack {
                            Text(L("Skipped app versions: %d", settings.skippedAppVersions.count))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button(L("Clear Skipped Versions")) {
                                app.updater.clearSkippedVersions()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    Text(L("Only app names, versions and the feed addresses those apps publish are used. Your documents, passwords and browsing data are never read."))
                        .font(.system(size: 10)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Purr updates")).font(.system(size: 12, weight: .semibold))
                        Text(L("Purr checks its own signed release feed and only installs an update after you approve it."))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    settingsToggle(
                        title: L("Check for updates on startup"),
                        subtitle: L("Check Purr's signed release feed each time the app launches."),
                        isOn: $settings.autoCheckUpdates
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Release feed URL"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField(L("Release feed URL"), text: $settings.feedURL)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Public signing key"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField(L("Public signing key"), text: $settings.publicKey)
                            .textFieldStyle(.roundedBorder)
                    }
                    Text(L("Updates are verified with an Ed25519 signature and SHA-256 checksum before installing."))
                        .font(.system(size: 9.5)).foregroundStyle(.secondary)
                    HStack {
                        Text(L("Last update check")).font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        Text(settings.lastUpdateCheck.map { Fmt.dateTime($0) } ?? L("Never checked"))
                            .font(.system(size: 10)).foregroundStyle(.tertiary)
                    }
                    let updateFailed: Bool = {
                        if case .failed = app.updateState { return true }
                        return false
                    }()
                    HStack(spacing: 10) {
                        Button {
                            Task { await app.checkForUpdates(manual: true) }
                        } label: {
                            Label(L("Check for Updates…"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .disabled(app.updateState.isBusy)
                        Spacer()
                        Text(app.updateState.message)
                            .font(.system(size: 10))
                            .foregroundStyle(updateFailed ? Palette.coral : Color.secondary)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let feed = app.updateState.feed {
                updateAvailableCard(feed)
            }
            let isNotConfiguredState: Bool = {
                if case .notConfigured = app.updateState { return true }
                return false
            }()
            if !isNotConfiguredState,
               (settings.feedURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || settings.publicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                Text(L("No signed release feed is configured. Add a feed URL and its Ed25519 public key to enable update checks."))
                    .font(.system(size: 9.5)).foregroundStyle(.tertiary)
            }
        }
    }

    private func updateAvailableCard(_ feed: UpdateFeed) -> some View {
        let inPlace = SelfUpdater.canInstallInPlace()
        let downloadable = SelfUpdater.canDownloadInApp(feed)
        let notesLines = (feed.notes ?? "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return settingsCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    IconTile(symbol: "arrow.down.circle.fill", tint: Palette.accent, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("\(L("Version")) \(feed.version)")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                            if let build = feed.build, !build.isEmpty {
                                Text("(\(build))")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                            }
                            if case .readyToInstall = app.updateState {
                                Pill(text: L("Verified"), icon: "checkmark.seal.fill", tint: Palette.green)
                            }
                        }
                        Text(L("Installed: %@", UpdateChecker.currentVersion))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if !notesLines.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("What's changed"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ForEach(Array(notesLines.enumerated()), id: \.offset) { _, line in
                            let cleaned = line.hasPrefix("- ") ? String(line.dropFirst(2))
                                : (line.hasPrefix("• ") ? String(line.dropFirst(2)) : line)
                            HStack(alignment: .top, spacing: 6) {
                                Circle()
                                    .fill(Palette.accent)
                                    .frame(width: 4, height: 4)
                                    .padding(.top, 5)
                                Text(cleaned)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.03)))
                }

                switch app.updateState {
                case .downloading(_, let progress, let status):
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progress)
                            .tint(Palette.accent)
                        HStack {
                            Text(status)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Button(L("Cancel")) { app.cancelUpdateDownload() }
                                .buttonStyle(.borderless)
                                .controlSize(.small)
                        }
                    }

                case .readyToInstall(let staged):
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L("Signature and checksum verified. Purr will quit, replace %@, and reopen automatically.", PathDisplay.short(Bundle.main.bundleURL.path)))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button {
                                app.installStagedUpdate(staged)
                            } label: {
                                Label(L("Install & Relaunch"), systemImage: "arrow.triangle.2.circlepath")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Palette.accent)
                            Button(L("Cancel")) { app.cancelUpdateDownload() }
                                .buttonStyle(.bordered)
                            Spacer()
                        }
                    }

                case .installing:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("Installing update and relaunching…"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                default:
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            if inPlace.allowed && downloadable {
                                Button {
                                    app.startUpdateDownload(feed)
                                } label: {
                                    Label(L("Download & Install"), systemImage: "arrow.down.circle.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Palette.accent)
                                if let url = URL(string: feed.url) {
                                    Button(L("Open Download Page")) { SystemActions.open(url) }
                                        .buttonStyle(.bordered)
                                }
                            } else if let url = URL(string: feed.url) {
                                Button(L("Open Download Page")) { SystemActions.open(url) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Palette.accent)
                            }
                            Spacer()
                        }
                        if !inPlace.allowed, let reason = inPlace.reason {
                            Text(reason)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if !downloadable {
                            Text(L("In-app install requires an HTTPS ZIP release archive. Use Open Download Page instead."))
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private var aiAssistant: some View {
        let config = settings.aiEndpointConfiguration
        return VStack(alignment: .leading, spacing: 18) {
            settingsTitle(
                L("AI Assistant"),
                L("Strictly opt-in AI Helper across Purr (read-only explanations) and semantic structuring in Folder Organizer. Bring your own DeepSeek key or run privately with local Ollama.")
            )

            settingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    settingsToggle(
                        title: L("Enable AI Assistant (Helper & Folder Organizer)"),
                        subtitle: L("Off by default. Offline Rules and all cleanup/security tools always work locally without AI. When enabled, Purr unlocks both the read-only AI Helper across every screen and AI Folder Structure — sending only sanitized metadata, never file contents."),
                        isOn: $settings.aiOrganizerEnabled
                    )
                    Divider().opacity(0.45)
                    settingsToggle(
                        title: L("Allow AI filename renames"),
                        subtitle: L("Off by default. When off, AI only organizes files into subfolders and keeps original filenames intact. File extensions are never changed."),
                        isOn: $settings.aiAllowRenames
                    )
                    .disabled(!settings.aiOrganizerEnabled)
                    .opacity(settings.aiOrganizerEnabled ? 1 : 0.5)
                }
            }

            settingsCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Provider")).font(.system(size: 12, weight: .semibold))
                            Text(settings.aiProviderPreset.subtitle).font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Pill(
                            text: config.isLocalEndpoint ? L("Local on this Mac") : (config.isTransportAllowed ? L("HTTPS Cloud") : L("HTTPS required")),
                            icon: config.isLocalEndpoint ? "lock.fill" : "cloud",
                            tint: config.isLocalEndpoint ? Palette.green : (config.isTransportAllowed ? Palette.violet : Palette.coral)
                        )
                    }

                    HStack(spacing: 8) {
                        ForEach(AIProviderPreset.allCases) { preset in
                            let selected = settings.aiProviderPreset == preset
                            Button {
                                settings.applyAIPreset(preset)
                                aiConnectionMessage = nil
                                aiFetchedModels = []
                                refreshAIKeyState()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: preset.symbol).font(.system(size: 10.5, weight: .semibold))
                                    Text(preset.title).font(.system(size: 11, weight: selected ? .semibold : .medium))
                                }
                                .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.82))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? Palette.accent : Color.primary.opacity(scheme == .dark ? 0.06 : 0.04))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(selected ? Color.clear : Palette.stroke(scheme), lineWidth: 1)
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().opacity(0.45)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(L("Base URL")).font(.system(size: 11.5, weight: .semibold))
                            if let pinned = settings.aiProviderPreset.pinnedHost {
                                Spacer()
                                Pill(text: L("Pinned to %@", pinned), icon: "lock.fill", tint: Palette.green)
                            }
                        }
                        TextField(settings.aiProviderPreset.defaultBaseURL, text: $settings.aiBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .disabled(settings.aiProviderPreset.pinnedHost != nil)
                            .onChange(of: settings.aiBaseURL) { _, _ in
                                if settings.aiProviderPreset == .custom {
                                    refreshAIKeyState()
                                }
                            }
                        if !settings.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !config.isTransportAllowed {
                            Text(L("Remote AI endpoints must use HTTPS. Plain HTTP is allowed only for local servers on this Mac."))
                                .font(.system(size: 10.5))
                                .foregroundStyle(Palette.coral)
                        } else if !config.isHostAllowedForPreset, let pinned = settings.aiProviderPreset.pinnedHost {
                            HStack(spacing: 8) {
                                Text(L("For security, this provider's API key can only be sent to %@ (not %@). Switch to Custom to use another endpoint.", pinned, config.endpointHost))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Palette.coral)
                                Button(L("Reset URL")) {
                                    settings.aiBaseURL = settings.aiProviderPreset.defaultBaseURL
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L("Model")).font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                            Button {
                                fetchLocalModels()
                            } label: {
                                if aiFetchingModels {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Label(L("Fetch Models"), systemImage: "arrow.clockwise")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(aiFetchingModels)
                        }
                        TextField(settings.aiProviderPreset.defaultModel, text: $settings.aiModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))

                        let chips = aiFetchedModels.isEmpty ? settings.aiProviderPreset.suggestedModels : Array(aiFetchedModels.prefix(8))
                        if !chips.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(chips, id: \.self) { modelName in
                                        let active = settings.aiModel == modelName
                                        Button(modelName) {
                                            settings.aiModel = modelName
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .tint(active ? Palette.accent : nil)
                                    }
                                }
                            }
                        }
                    }

                    if !config.isLocalEndpoint || settings.aiProviderPreset == .custom {
                        Divider().opacity(0.45)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L("API Key (macOS Keychain)")).font(.system(size: 11.5, weight: .semibold))
                                if settings.aiProviderPreset == .custom, let host = settings.aiKeyHostScope {
                                    Pill(text: L("Bound to %@", host), icon: "lock.fill", tint: Palette.blue)
                                }
                                Spacer()
                                Pill(
                                    text: aiHasStoredKey ? L("Saved in Keychain") : L("Not set"),
                                    icon: aiHasStoredKey ? "key.fill" : "key",
                                    tint: aiHasStoredKey ? Palette.green : Color.secondary
                                )
                            }
                            HStack(spacing: 8) {
                                SecureField(
                                    aiHasStoredKey ? L("Enter a new key to replace the stored key") : L("Paste your API key (e.g. sk-…)"),
                                    text: $aiKeyDraft
                                )
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5, design: .monospaced))

                                Button(L("Save Key")) {
                                    if AIKeychainStore.saveKey(aiKeyDraft, for: settings.aiProviderPreset, host: settings.aiKeyHostScope) {
                                        aiKeyDraft = ""
                                        settings.notifyAIKeychainChanged()
                                        refreshAIKeyState()
                                        aiKeySavedNotice = L("Saved securely in macOS Keychain (this Mac only).")
                                    } else {
                                        aiKeySavedNotice = L("Could not save API key to macOS Keychain.")
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Palette.accent)
                                .controlSize(.small)
                                .disabled(aiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                                if aiHasStoredKey {
                                    Button(L("Remove")) {
                                        AIKeychainStore.deleteKey(for: settings.aiProviderPreset, host: settings.aiKeyHostScope)
                                        aiKeyDraft = ""
                                        settings.notifyAIKeychainChanged()
                                        refreshAIKeyState()
                                        aiKeySavedNotice = L("Removed key from Keychain.")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            Text(aiKeySavedNotice ?? L("Stored only in this Mac's Keychain (not synced to iCloud) and pinned to its host — never written to preferences, exports or logs."))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Divider().opacity(0.45)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("Default organization preferences (optional)")).font(.system(size: 11.5, weight: .semibold))
                        TextField(L("e.g. Group invoices by year; keep installers in Installers/"), text: $settings.aiCustomInstructions)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5))
                    }

                    HStack(spacing: 10) {
                        Button {
                            testAIConnection()
                        } label: {
                            if aiTestingConnection {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.mini)
                                    Text(L("Testing…"))
                                }
                            } else {
                                Label(L("Test Connection"), systemImage: "network")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(aiTestingConnection)

                        if let status = aiConnectionMessage {
                            Label(status, systemImage: aiConnectionSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(aiConnectionSucceeded ? Palette.green : Palette.amberText(scheme))
                                .lineLimit(2)
                        }
                        Spacer()
                    }
                }
            }
            .disabled(!settings.aiOrganizerEnabled)
            .opacity(settings.aiOrganizerEnabled ? 1 : 0.55)

            settingsCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Privacy & safety boundaries")).font(.system(size: 12, weight: .semibold))
                    Text(L("• Only relative file names, extensions, sizes and dates are included in AI requests — never file contents and never your Home path. Sensitive filenames (.pem, .key, .env, credentials, google-services.json, password vaults) are automatically excluded from cloud requests by default."))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(L("• Cloud providers such as DeepSeek (api.deepseek.com) always show the exact destination URL and JSON payload for confirmation before sending. HTTPS TLS 1.2+ is enforced, HTTP redirects are blocked, and API keys are host-pinned in macOS Keychain."))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(L("• Local Ollama or LM Studio on 127.0.0.1 keeps all requests on this Mac with zero external network traffic."))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(L("• Purr validates every AI suggestion locally in Swift, blocks unsafe paths, Unicode spoofing, Git repos, app bundles and extension swaps, never deletes files and logs every batch for one-click Undo."))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func refreshAIKeyState() {
        aiHasStoredKey = AIKeychainStore.hasKey(for: settings.aiProviderPreset, host: settings.aiKeyHostScope, forceRefresh: true)
        aiKeySavedNotice = nil
    }

    private func testAIConnection() {
        aiTestingConnection = true
        aiConnectionMessage = nil
        let config = settings.aiConfiguration
        Task {
            do {
                let message = try await AIClient.testConnection(configuration: config)
                aiTestingConnection = false
                aiConnectionSucceeded = true
                aiConnectionMessage = message
            } catch {
                aiTestingConnection = false
                aiConnectionSucceeded = false
                aiConnectionMessage = error.localizedDescription
            }
        }
    }

    private func fetchLocalModels() {
        aiFetchingModels = true
        let config = settings.aiConfiguration
        Task {
            do {
                let models = try await AIClient.fetchAvailableModels(configuration: config)
                aiFetchingModels = false
                aiFetchedModels = models
                aiConnectionSucceeded = true
                aiConnectionMessage = models.isEmpty
                    ? L("Connected, but no models were returned.")
                    : L("Found %d models.", models.count)
                if let first = models.first, settings.aiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    settings.aiModel = first
                }
            } catch {
                aiFetchingModels = false
                aiConnectionSucceeded = false
                aiConnectionMessage = error.localizedDescription
            }
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                BrandMark(size: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Purr").font(.system(size: 22, weight: .bold, design: .rounded))
                    Text(L("A calm, local Mac care utility.")).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Text(L("Version %@ (%@)", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0", Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"))
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Spacer()
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("How Purr works")).font(.system(size: 12, weight: .semibold))
                    Text(L("Purr keeps scans on your Mac. Apart from verified broken personal LaunchAgents cleaned automatically when enabled, changes wait for your confirmation. Mac Health adds live readings and a menu bar popover; Quit Selected Apps only asks apps to quit."))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(L("Purr is an original, independent utility for keeping your Mac in good shape."))
                        .font(.system(size: 9.5)).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Button(L("Open Help")) { showHelpSheet = true }
                    .buttonStyle(.bordered)
                Button(L("About Purr")) { showAboutSheet = true }
                    .buttonStyle(.bordered)
                Spacer()
            }
            settingsCard {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("Acknowledgements")).font(.system(size: 11, weight: .semibold))
                    Text(L("Built with SwiftUI and AppKit. No third-party runtime dependencies.")).font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(L("The app is signed to run locally, not notarised for distribution.")).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func settingsTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 21, weight: .bold, design: .rounded))
            Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
    }

    private func settingsToggle(title: String, subtitle: String?, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(Palette.accent)
        .frame(maxWidth: .infinity)
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .card(padding: 15, radius: 13)
    }

    private func reschedule() {
        Task { await app.updateNotificationSchedule(requestAuthorization: false) }
    }

    private func addIgnoreFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            panel.urls.forEach { app.ignoreList.add($0) }
        }
    }

    private func addIgnoreFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            panel.urls.forEach { app.ignoreList.add($0) }
        }
    }
}

private struct SettingsSidebarRow: View {
    var item: SettingsView.SettingsTab
    var isSelected: Bool
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: item.symbol)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Palette.accent : .secondary)
                    .frame(width: 17)
                Text(item.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(isSelected ? Color.primary : (hovering ? Color.primary.opacity(0.9) : Color.secondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Palette.accent.opacity(0.12) : (hovering ? Color.primary.opacity(0.05) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
