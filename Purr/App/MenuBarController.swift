import AppKit
import SwiftUI
import Combine
import ServiceManagement

enum LoginItemManager {
    static var status: SMAppService.Status { SMAppService.mainApp.status }

    static var isEnabled: Bool { status == .enabled }

    static var statusText: String {
        switch status {
        case .enabled: return L("Purr opens at login.")
        case .requiresApproval: return L("Waiting for approval in System Settings → General → Login Items & Extensions.")
        case .notRegistered: return L("Purr does not open at login.")
        case .notFound: return L("Purr is not registered for login yet. Turn this on to register it with macOS.")
        @unknown default: return L("The login item status is unknown.")
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if status == .enabled { return }
            try SMAppService.mainApp.register()
        } else {
            if status == .notRegistered || status == .notFound { return }
            try SMAppService.mainApp.unregister()
        }
    }

    static func openLoginItemsSettings() {
        SystemActions.openSettings(.loginItems)
    }
}

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private weak var app: AppModel?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()

    func attach(app: AppModel) {
        self.app = app
        app.health.$snapshot
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateTitle() }
            .store(in: &cancellables)
        app.health.$activeAlerts
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateTitle() }
            .store(in: &cancellables)
        sync()
    }

    var isInstalled: Bool { statusItem != nil }

    private var popoverHeight: CGFloat {
        let base: CGFloat = (app?.health.activeAlerts.isEmpty ?? true) ? 548 : 644
        return (app?.health.snapshot?.gpu.isAvailable == true) ? base + 26 : base
    }

    func sync() {
        guard let app else { return }
        if app.settings.menuBarEnabled {
            install()
        } else {
            remove()
        }
        updateTitle()
    }

    private func install() {
        guard statusItem == nil, app != nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "Purr")
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(togglePopover)
            button.toolTip = L("Purr Mac health")
            button.setAccessibilityLabel(L("Purr Mac health"))
        }
        statusItem = item

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = NSSize(width: 368, height: popoverHeight)
        self.popover = popover
    }

    private func makePopoverContentController() -> NSViewController? {
        guard let app else { return nil }
        let actions = MenuBarActions(
            open: { [weak self] in self?.openMainWindow() },
            settings: { [weak self] in self?.openSettings() },
            scan: { [weak self] in self?.scan() },
            optimize: { [weak self] in self?.optimize() },
            freeMemory: { [weak self] in self?.freeMemory() },
            eject: { [weak self] in self?.confirmEjectAll() },
            quit: { NSApp.terminate(nil) }
        )
        let root = MenuBarPopoverView(app: app, health: app.health, actions: actions)
            .environmentObject(app)
        return NSHostingController(rootView: root)
    }

    private func remove() {
        popover?.performClose(nil)
        popover = nil
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        statusItem = nil
    }

    static func statusTitle(for snapshot: HealthSnapshot?, metrics: [MenuBarMetric]) -> String {
        guard let snapshot, !metrics.isEmpty else { return "" }
        var parts: [String] = []
        for metric in metrics {
            switch metric {
            case .cpu:
                if snapshot.cpu.warmedUp {
                    parts.append(String(format: "%.0f%%", snapshot.cpu.usagePercent))
                }
            case .memory:
                if snapshot.memory.totalBytes > 0 {
                    parts.append(L("RAM") + " " + HealthFormat.percent(snapshot.memory.usedFraction))
                }
            case .gpu:
                if snapshot.gpu.isAvailable, snapshot.gpu.hasUtilization {
                    parts.append("GPU " + HealthFormat.percent(snapshot.gpu.usageFraction))
                }
            case .disk:
                if let root = snapshot.rootVolume {
                    parts.append(Fmt.bytes(root.availableBytes))
                }
            case .network:
                let down = HealthFormat.rate(snapshot.network.receiveRate)
                let up = HealthFormat.rate(snapshot.network.sendRate)
                parts.append("↓\(down) ↑\(up)")
            case .battery:
                if snapshot.battery.isPresent, let pct = snapshot.battery.percent {
                    let bolt = snapshot.battery.isCharging ? "⚡" : ""
                    parts.append("\(bolt)\(pct)%")
                }
            }
        }
        guard !parts.isEmpty else { return "" }
        return " " + parts.joined(separator: " · ")
    }

    private func updateTitle() {
        guard let item = statusItem, let app else { return }
        let title = Self.statusTitle(for: app.health.snapshot, metrics: app.settings.menuBarMetrics)
        item.button?.title = title
        if !title.isEmpty {
            item.button?.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        }
        let hasAlert = !app.health.activeAlerts.isEmpty
        item.button?.image = NSImage(
            systemSymbolName: hasAlert ? "exclamationmark.triangle.fill" : "waveform.path.ecg",
            accessibilityDescription: hasAlert ? L("Purr needs attention") : "Purr"
        )
        item.button?.image?.isTemplate = true
        item.button?.toolTip = L("Purr Mac health")
        item.button?.setAccessibilityLabel(L("Purr Mac health"))
        popover?.contentSize = NSSize(width: 368, height: popoverHeight)
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button, let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            app?.refreshLoginItemStatus()
            if app?.health.snapshot == nil {
                Task { await app?.health.refreshNow(rescanDisks: true) }
            }
            popover.contentSize = NSSize(width: 368, height: popoverHeight)
            if popover.contentViewController == nil {
                popover.contentViewController = makePopoverContentController()
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        // Release the SwiftUI hosting controller while hidden so the popover
        // stops re-rendering on background health ticks and breaks the retain cycle.
        popover?.contentViewController = nil
    }

    func showPopover() {
        guard let button = statusItem?.button, let popover else { return }
        if !popover.isShown {
            app?.refreshLoginItemStatus()
            popover.contentSize = NSSize(width: 368, height: popoverHeight)
            if popover.contentViewController == nil {
                popover.contentViewController = makePopoverContentController()
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func openMainWindow() {
        popover?.performClose(nil)
        app?.showMainWindow()
    }

    func openSettings() {
        popover?.performClose(nil)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let item = settingsMenuItem(), let action = item.action {
            if NSApp.sendAction(action, to: item.target, from: item) { return }
        }
        let modern = NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        if !modern {
            _ = NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }

    private func settingsMenuItem() -> NSMenuItem? {
        func search(_ menu: NSMenu?) -> NSMenuItem? {
            guard let menu else { return nil }
            for item in menu.items {
                if let submenu = item.submenu, let found = search(submenu) { return found }
                if item.title.hasPrefix("Settings") || item.title.hasPrefix("Instellingen") || item.title.hasPrefix("Voorkeuren") { return item }
                if let action = item.action, NSStringFromSelector(action).contains("Settings") || NSStringFromSelector(action).contains("Preferences") { return item }
            }
            return nil
        }
        return search(NSApp.mainMenu)
    }

    private func scan() {
        openMainWindow()
        app?.select(.overview)
        app?.startGlobalScan()
    }

    private func optimize() {
        openMainWindow()
        app?.select(.optimize)
        if app?.optimize.snapshot == nil && app?.optimize.isScanning == false {
            app?.optimize.startScan()
        }
    }

    private func freeMemory() {
        openMainWindow()
        app?.select(.health)
        app?.health.page = .memory
        Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            app?.health.showFreeMemory = true
        }
    }

    private func confirmEjectAll() {
        guard let app else { return }
        let snapshotTargets = app.health.snapshot?.ejectableVolumes ?? []
        let targetNames: [String]
        if !snapshotTargets.isEmpty {
            targetNames = snapshotTargets.map(\.name)
        } else if app.health.snapshot == nil {
            targetNames = FileSafety.volumes().filter { $0.isExternal || $0.isRemovable }.map(\.name)
        } else {
            targetNames = []
        }
        popover?.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        guard !targetNames.isEmpty else {
            let info = NSAlert()
            info.messageText = L("Eject All")
            info.informativeText = L("No ejectable drives are connected.")
            info.alertStyle = .informational
            info.addButton(withTitle: L("OK"))
            info.runModal()
            return
        }
        let alert = NSAlert()
        alert.messageText = L("Eject all connected drives?")
        alert.informativeText = "\(targetNames.joined(separator: ", "))\n\n" + L("Purr asks macOS to eject these volumes. Unsaved files should be saved first.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L("Eject All"))
        alert.addButton(withTitle: L("Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            if app.health.snapshot == nil {
                Task {
                    await app.health.refreshNow(rescanDisks: true)
                    app.health.ejectAll()
                }
            } else {
                app.health.ejectAll()
            }
        }
    }
}

struct MenuBarActions {
    var open: () -> Void
    var settings: () -> Void
    var scan: () -> Void
    var optimize: () -> Void
    var freeMemory: () -> Void
    var eject: () -> Void
    var quit: () -> Void
}
