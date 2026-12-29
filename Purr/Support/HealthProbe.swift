import Foundation
import AppKit
import SwiftUI

enum HealthProbe {
    static func runAndExit() {
        Task {
            let sampler = HealthSampler()
            let first = await sampler.sample()
            try? await Task.sleep(nanoseconds: 1_300_000_000)
            let second = await sampler.sample()
            var report: [String: Any] = [:]
            report["first_read"] = ISO8601DateFormatter().string(from: first.readAt)
            report["cpu_percent"] = second.cpu.usagePercent
            report["cpu_cores"] = second.cpu.coreCount
            report["gpu"] = [
                "available": second.gpu.isAvailable,
                "name": second.gpu.name,
                "cores": second.gpu.coreCount as Any,
                "unified_memory": second.gpu.isUnifiedMemory,
                "device_utilization": second.gpu.deviceUtilizationPercent as Any,
                "renderer_utilization": second.gpu.rendererUtilizationPercent as Any,
                "tiler_utilization": second.gpu.tilerUtilizationPercent as Any,
                "memory_in_use": second.gpu.memoryInUseBytes as Any,
                "memory_allocated": second.gpu.memoryAllocatedBytes as Any,
                "recommended_max_memory": second.gpu.recommendedMaxMemoryBytes as Any,
                "recovery_count": second.gpu.recoveryCount as Any
            ]
            report["load1"] = second.cpu.load1
            report["memory_total"] = second.memory.totalBytes
            report["memory_used"] = second.memory.usedBytes
            report["memory_pressure"] = second.memory.pressure.rawValue
            report["swap_used"] = second.memory.swapUsedBytes
            report["process_count"] = second.processCount
            report["top_cpu"] = second.processes.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(3).map { ["name": $0.name, "pid": $0.pid, "cpu": $0.cpuPercent, "memory": $0.memoryBytes] as [String: Any] }
            report["volumes"] = second.volumes.map { ["name": $0.name, "mount": $0.mountPath, "total": $0.totalBytes, "free": $0.availableBytes, "free_now": $0.freeNowBytes as Any, "purgeable": $0.purgeableBytes, "smart": $0.smartStatus ?? ""] as [String: Any] }
            report["drives"] = second.drives.map { ["id": $0.id, "model": $0.model, "smart": $0.smartStatus, "used": $0.percentageUsed as Any, "hours": $0.powerOnHours as Any] as [String: Any] }
            report["battery"] = ["present": second.battery.isPresent, "percent": second.battery.percent as Any, "cycles": second.battery.cycleCount as Any, "health": second.battery.healthPercent as Any, "condition": second.battery.condition ?? "", "temperature": second.battery.temperatureCelsius as Any, "charging": second.battery.isCharging, "plugged_in": second.battery.isPluggedIn, "minutes_remaining": second.battery.timeRemainingMinutes as Any, "voltage_mv": second.battery.voltageMillivolts as Any, "adapter_watts": second.battery.adapterWatts as Any]
            report["network"] = ["primary": second.network.primaryInterface ?? "", "total_in": second.network.totalReceived, "total_out": second.network.totalSent, "rate_in": second.network.receiveRate, "rate_out": second.network.sendRate, "interfaces": second.network.interfaces.map { ["name": $0.name, "address": $0.address ?? "", "in": $0.receivedBytes, "out": $0.sentBytes] as [String: Any] }] as [String: Any]
            report["disk_io_read_bps"] = second.diskIO.readBytesPerSecond
            report["disk_io_write_bps"] = second.diskIO.writeBytesPerSecond
            report["notes"] = second.notes
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                print(String(data: data, encoding: .utf8) ?? "{}")
            }
            exit(0)
        }
        RunLoop.main.run()
    }
}

/// Hidden preview mode used during development. It renders the real window
/// contents to a PNG so the layout can be inspected without Screen Recording
/// permission. It is not shown anywhere in the interface.
enum AppPreview {
    struct Request: Codable {
        var module: String?
        var page: String?
        var appearance: String?
        var output: String?
        var settings: Bool?
        var menuBar: Bool?
        var width: Double?
        var height: Double?
        var settingsTab: String?
        var freeMemory: Bool?
        var accessibility: Bool?
        var backgroundTest: Bool?
        var settingsFromMenu: Bool?
        /// Runs the selected module's scan right after it is shown.
        var scan: Bool?
        /// Seconds to wait before capturing (default 3.2, or 4.2 for the menu bar).
        var delay: Double?
        /// Captures the sheet attached to the main window, such as the drive prompt.
        var sheet: Bool?
        /// Development only: selects the first updater result and opens Review.
        var review: Bool?
        /// Development only: opens the removed-apps leftovers sheet on the Uninstaller module.
        var leftovers: Bool?
        /// Development only: opens the leftovers sheet with Deep scan enabled.
        var deepScanLeftovers: Bool?
        /// Development only: selects every leftover once its scan has finished.
        var selectAllLeftovers: Bool?
        /// Development only: runs the current module's Select All once its scan is finished.
        var selectAll: Bool?
        /// Development only: turns on Maintenance Deep scan before the preview scan.
        var maintenanceDeepScan: Bool?
        /// Development only: shows a sample verified Purr update and banner.
        var updatePreview: Bool?
        /// Development only: shows a sample Security check-up ("attention" or "clear")
        /// so Overview states can be reviewed without changing this Mac's settings.
        var securityPreview: String?
        /// Development only: opens AIHelperSheet in a sample state ("review", "advice", "streaming", "error", "disabled")
        /// or runs a real local Ollama test ("ollamaLive") for visual & end-to-end verification.
        var aiHelperPreview: String?
    }

    static func installIfRequested() {
        // Only activate when explicitly launched with --ui-preview so normal
        // app launches never read control files from temporary directories.
        guard CommandLine.arguments.contains("--ui-preview") else { return }
        let requestPath = CommandLine.arguments.firstIndex(of: "--preview-request").flatMap { index in
            index + 1 < CommandLine.arguments.count ? CommandLine.arguments[index + 1] : nil
        }
        let requestURL = requestPath.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("purr-preview-request.json")
        let request = (try? Data(contentsOf: requestURL)).flatMap { try? JSONDecoder().decode(Request.self, from: $0) }
        writeLog("installIfRequested args=\(CommandLine.arguments)")
        if request != nil { try? FileManager.default.removeItem(at: requestURL) }
        let module = request?.module.flatMap(ModuleID.init(rawValue:)) ?? previewModule()
        let page = request?.page.flatMap(HealthPage.init(rawValue:)) ?? previewHealthPage()
        let appearance = request?.appearance ?? CommandLine.arguments.firstIndex(of: "--preview-appearance").flatMap { index in
            index + 1 < CommandLine.arguments.count ? CommandLine.arguments[index + 1] : nil
        }
        let output = request?.output ?? CommandLine.arguments.firstIndex(of: "--preview-output").flatMap { index in
            index + 1 < CommandLine.arguments.count ? CommandLine.arguments[index + 1] : nil
        } ?? FileManager.default.temporaryDirectory.appendingPathComponent("purr-preview.png").path
        let showSettings = request?.settings ?? CommandLine.arguments.contains("--preview-settings")
        let showMenuBar = request?.menuBar ?? CommandLine.arguments.contains("--preview-menu-bar")

        writeLog("scheduled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            writeLog("stage1 windows=\(NSApp.windows.count)")
            if let appearance, let mode = AppearanceMode(rawValue: appearance) {
                AppModel.current?.settings.appearance = mode
            }
            AppModel.current?.select(module)
            if module == .health { AppModel.current?.health.page = page }
            if request?.updatePreview == true, let app = AppModel.current {
                app.updateState = .available(UpdateFeed(
                    version: "1.7.0",
                    build: "17",
                    url: "https://github.com/Stijnus/purr/releases/download/v1.7.0/Purr-1.7.0.zip",
                    sha256: String(repeating: "a", count: 64),
                    signature: "preview",
                    notes: "- Startup update checks\n- Faster scans"
                ))
                app.isUpdateBannerDismissed = false
            }
            if let style = request?.securityPreview, let app = AppModel.current {
                app.security.cancelRefresh()
                app.security.snapshot = previewSecuritySnapshot(style: style)
            }
            if request?.maintenanceDeepScan == true {
                AppModel.current?.maintenance.setDeepScan(true)
            }
            if request?.scan == true { AppModel.current?.scanCurrentOrAll() }
            if request?.review == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.8) {
                    if let updater = AppModel.current?.updater, let first = updater.availableRecords.first {
                        updater.selectedIDs = [first.id]
                        updater.beginReview()
                    }
                }
            }
            if request?.leftovers == true, let uninstaller = AppModel.current?.uninstaller {
                uninstaller.deepScanLeftovers = request?.deepScanLeftovers ?? false
                uninstaller.showLeftovers = true
                if request?.selectAllLeftovers == true {
                    Task { @MainActor in await selectAllLeftoversWhenReady() }
                }
            }
            if !showSettings && !showMenuBar,
               NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) == nil,
               let app = AppModel.current {
                let width = request?.width ?? 1_180
                let height = request?.height ?? 780
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                    backing: .buffered,
                    defer: false
                )
                window.title = "Purr"
                window.contentView = NSHostingView(rootView: RootView().environmentObject(app).frame(minWidth: 1_020, minHeight: 680))
                window.center()
                window.makeKeyAndOrderFront(nil)
                previewWindow = window
            }
            if let height = request?.height,
               let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
                let width = request?.width ?? window.frame.width
                if window.isZoomed { window.zoom(nil) }
                window.setContentSize(NSSize(width: width, height: height))
            }
            if showSettings, let app = AppModel.current {
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 960, height: 780),
                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                    backing: .buffered,
                    defer: false
                )
                window.title = L("Settings")
                let tab = request?.settingsTab.flatMap(SettingsView.SettingsTab.init(rawValue:)) ?? .general
                window.contentView = NSHostingView(rootView: SettingsView(app: app, initialTab: tab).environmentObject(app))
                window.center()
                window.makeKeyAndOrderFront(nil)
                previewWindow = window
            }
            if showMenuBar {
                AppModel.current?.menuBar.showPopover()
            }
            if request?.freeMemory == true {
                AppModel.current?.health.showFreeMemory = true
            }
            if request?.selectAll == true {
                Task { @MainActor in await selectAllCurrentWhenReady() }
            }
            if request?.accessibility == true {
                AppModel.current?.health.accessibilityPrompt = AccessibilityPrompt()
            }
            if let aiState = request?.aiHelperPreview, let app = AppModel.current {
                installAIHelperPreview(state: aiState, app: app)
            }
            if request?.settingsFromMenu == true {
                func dump(_ menu: NSMenu?, depth: Int) {
                    guard let menu else { return }
                    for item in menu.items {
                        writeLog("menu \(String(repeating: " ", count: depth))\(item.title) action=\(item.action.map(NSStringFromSelector) ?? "nil") target=\(String(describing: item.target))")
                        if let submenu = item.submenu { dump(submenu, depth: depth + 1) }
                    }
                }
                dump(NSApp.mainMenu, depth: 0)
                AppModel.current?.menuBar.openSettings()
            }
            if request?.backgroundTest == true, let app = AppModel.current {
                app.setBackgroundMode(true)
                if let window = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
                    writeLog("closing main window for background test")
                    window.close()
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    writeLog("reopening main window for background test")
                    app.showMainWindow()
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (request?.delay ?? (showMenuBar ? 4.2 : 3.2))) {
            writeLog("stage2 windows=\(NSApp.windows.count)")
            writeLog("stage2 module=\(AppModel.current?.selectedModule.rawValue ?? "nil") scanning=\(AppModel.current?.isGlobalScanning ?? false)")
            for window in NSApp.windows {
                writeLog("window class=\(type(of: window)) title=\(window.title) size=\(window.frame.size) canMain=\(window.canBecomeMain) panel=\(window is NSPanel) visible=\(window.isVisible)")
            }
            let target: NSWindow?
            if request?.sheet == true {
                target = NSApp.windows.first { $0.isSheet && $0.isVisible }
            } else if showMenuBar {
                target = NSApp.windows.first { $0.contentView?.frame.width == 368 }
            } else if showSettings {
                target = previewWindow
            } else if request?.freeMemory == true {
                target = NSApp.windows.first { $0.contentView?.frame.width == 560 }
                    ?? NSApp.windows.first { $0.contentView?.frame.width == 500 }
            } else if request?.accessibility == true {
                target = NSApp.windows.first { $0.contentView?.frame.width == 500 }
            } else if request?.settingsFromMenu == true {
                target = NSApp.windows.first { ($0.contentView?.frame.width ?? 0) >= 920 && ($0.identifier?.rawValue.contains("Settings") == true || $0.title == L("Settings")) }
                    ?? NSApp.windows.first { ($0.contentView?.frame.width ?? 0) >= 920 }
            } else if request?.backgroundTest == true {
                target = NSApp.windows.first { $0.canBecomeMain && !($0 is NSPanel) }
            } else {
                target = NSApp.windows.first { $0.canBecomeMain && !($0 is NSPanel) }
                    ?? NSApp.windows.first { $0.contentView != nil && !($0 is NSPanel) && $0.frame.width > 500 }
            }
            if let target, let view = target.contentView {
                writeLog("target size=\(view.bounds)")
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                if let rep {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: URL(fileURLWithPath: output))
                        writeLog("wrote \(output) bytes=\(data.count)")
                    } else { writeLog("no png data") }
                } else { writeLog("no bitmap rep") }
            } else { writeLog("no target") }
            // Preview mode is development-only. Exit directly so a captured
            // sheet cannot keep an app-modal termination request pending.
            exit(0)
        }
    }

    private static var previewWindow: NSWindow?

    @MainActor
    private static func selectAllLeftoversWhenReady() async {
        for _ in 0..<80 {
            guard let uninstaller = AppModel.current?.uninstaller,
                  uninstaller.showLeftovers else { return }
            if !uninstaller.isScanningLeftovers, !uninstaller.leftoverItems.isEmpty {
                AppModel.current?.selectAllCurrent()
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    @MainActor
    private static func selectAllCurrentWhenReady() async {
        for _ in 0..<160 {
            guard let app = AppModel.current else { return }
            let ready: Bool
            switch app.selectedModule {
            case .disk:
                ready = app.disk.report != nil && !app.disk.isScanning
            case .optimize:
                ready = app.optimize.snapshot != nil && !app.optimize.isScanning
            case .maintenance:
                ready = app.maintenance.report != nil && !app.maintenance.isScanning
            case .privacy:
                ready = app.privacy.report != nil && !app.privacy.isScanning
            case .uninstaller:
                ready = app.uninstaller.lastScan != nil && !app.uninstaller.isScanning
            case .updater:
                ready = app.updater.lastScan != nil && !app.updater.isScanning
            case .health:
                ready = app.health.showFreeMemory
                    && app.isMainSheetKey
                    && !app.health.freeMemoryCandidates.isEmpty
            default:
                ready = !app.isAnyModuleScanning
            }
            if ready {
                if app.isMainWindowKey, let window = NSApp.keyWindow, window.firstResponder is NSTextView {
                    window.makeFirstResponder(nil)
                }
                writeLog("selectAll ready module=\(app.selectedModule.rawValue) mainKey=\(app.isMainWindowKey) sheetKey=\(app.isMainSheetKey) key=\(NSApp.keyWindow?.title ?? "nil")")
            }
            if ready {
                app.selectAllCurrent()
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    static func writeLog(_ text: String) {
        let line = "\(Date()) \(text)\n"
        if let data = line.data(using: .utf8) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("purr-preview.log")
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    private static func previewModule() -> ModuleID {
        guard let index = CommandLine.arguments.firstIndex(of: "--preview-module"), index + 1 < CommandLine.arguments.count else { return .health }
        return ModuleID(rawValue: CommandLine.arguments[index + 1]) ?? .health
    }

    private static func previewHealthPage() -> HealthPage {
        guard let index = CommandLine.arguments.firstIndex(of: "--preview-page"), index + 1 < CommandLine.arguments.count else { return .overview }
        return HealthPage(rawValue: CommandLine.arguments[index + 1]) ?? .overview
    }

    @MainActor
    private static func installAIHelperPreview(state: String, app: AppModel) {
        if state == "disabled" {
            app.settings.aiOrganizerEnabled = false
            app.openAIHelperForCurrentModule()
            return
        }
        app.settings.aiOrganizerEnabled = true
        if state == "ollamaLive" {
            app.settings.applyAIPreset(.ollama)
            app.settings.aiModel = "qwen2.5:3b"
            app.openAIHelperForCurrentModule()
            app.aiHelper.applyQuickPrompt(app.aiHelper.context?.quickPrompts.first ?? "Explain what is on this screen")
            app.aiHelper.sendApprovedRequest()
            return
        }
        app.settings.applyAIPreset(.deepseek)
        AIKeychainStore.saveKey("sk-preview-only", for: .deepseek)
        app.settings.notifyAIKeychainChanged()
        app.openAIHelperForCurrentModule()
        switch state {
        case "advice":
            let sample = AIHelperAdvice(
                headline: "Safe caches can be trashed; keep system protections on",
                summary: "Purr found 1.62 GB of user caches and old logs that macOS and apps rebuild automatically, plus 2.66 GB of swap usage that drops when unused browser tabs are closed.",
                verdict: .keep,
                whyItMatters: "Moving caches to the Trash frees space safely without deleting personal documents, while keeping FileVault and Gatekeeper enabled protects your Mac.",
                recommendations: [
                    AIHelperRecommendation(
                        subject: "Caches & temporary files (1.62 GB — ~/Library/Caches/com.google.Chrome)",
                        action: .remove,
                        risk: .low,
                        why: "Browser and app caches are temporary data that rebuild cleanly the next time you open the app.",
                        impact: "Frees 1.62 GB immediately; first page load may be slightly slower once."
                    ),
                    AIHelperRecommendation(
                        subject: "Google Chrome (1.8 GB RAM · 14% CPU)",
                        action: .disable,
                        risk: .medium,
                        why: "Quitting idle browser windows reduces memory swap pressure immediately.",
                        impact: "Save any open forms first; tabs can be restored on reopen."
                    )
                ],
                cautions: [
                    "Quit active browsers before clearing their caches so open sessions stay clean."
                ],
                modelUsed: "qwen4-35b-a3b-cloudroom:64k",
                elapsedSeconds: 4.8,
                promptTokens: 742,
                completionTokens: 280,
                httpStatus: 200,
                wasStreaming: true
            )
            app.aiHelper.advice = sample
            var trace = AIHelperRunTrace(
                startedAt: Date().addingTimeInterval(-4.8),
                finishedAt: Date(),
                stage: .finished,
                endpointURL: "https://api.deepseek.com/chat/completions",
                endpointHost: "api.deepseek.com",
                modelRequested: "deepseek-flash",
                modelUsed: "qwen4-35b-a3b-cloudroom:64k",
                isLocal: false,
                requestBytes: 1840,
                httpStatus: 200,
                isStreaming: true,
                receivedCharacters: 1120,
                sentPayloadJSON: app.aiHelper.preview?.payloadJSON ?? "{}",
                rawResponseText: "{\"headline\":\"...\"}"
            )
            trace.appendLog("Prepared read-only context JSON (1.84 KB · 0 bytes of file content).")
            trace.appendLog("HTTP 200 OK — streaming explanation…")
            trace.appendLog("Validated read-only explanation (2 recommendations).")
            app.aiHelper.runTrace = trace
        case "error":
            app.aiHelper.errorMessage = AIClientError.httpError(401, "Invalid API key").localizedDescription
            var trace = AIHelperRunTrace(
                startedAt: Date().addingTimeInterval(-0.6),
                finishedAt: Date(),
                stage: .connecting,
                endpointURL: "https://api.deepseek.com/chat/completions",
                endpointHost: "api.deepseek.com",
                modelRequested: "deepseek-flash",
                isLocal: false,
                requestBytes: 1840,
                httpStatus: 401,
                errorMessage: app.aiHelper.errorMessage,
                sentPayloadJSON: app.aiHelper.preview?.payloadJSON ?? "{}"
            )
            trace.appendLog("POST https://api.deepseek.com/chat/completions")
            trace.appendLog(app.aiHelper.errorMessage ?? "HTTP 401", isWarning: true)
            app.aiHelper.runTrace = trace
        default:
            break
        }
    }

    /// A deterministic check-up for visual review. Attention mode shows the
    /// firewall off and automatic security updates off; unknown mode makes
    /// Gatekeeper and the sharing probe unreadable; clear mode shows the same
    /// checks healthy. It never touches a real setting.
    private static func previewSecuritySnapshot(style: String) -> SecuritySnapshot {
        let now = Date()
        let attention = style == "attention"
        let unknown = style == "unknown"
        let updates = SecurityReader.updateChecks(
            softwareUpdate: attention ? ["CriticalUpdateInstall": false] : nil,
            commerce: nil
        )
        let checks: [SecurityCheck] = [
            SecurityReader.firewallCheck(.init(isOn: !attention, blocksAll: false)),
            SecurityReader.stealthCheck(false, firewallOn: !attention),
            SecurityReader.signedCheck((builtIn: true, downloaded: true)),
            SecurityReader.fileVaultCheck(.on),
            SecurityReader.sipCheck(.enabled),
            SecurityReader.gatekeeperCheck(unknown ? nil : true),
            SecurityReader.xprotectCheck(
                definitions: .init(version: "5377", modified: now.addingTimeInterval(-3 * 86_400)),
                remediator: .init(version: "171", modified: now),
                now: now
            )
        ] + updates + [SecurityReader.sharingCheck([], openPorts: [], networkUnreadable: unknown)]
        return SecuritySnapshot(
            checks: checks,
            firewallApps: [],
            listeners: [],
            connections: [],
            sharingPorts: [],
            readAt: now,
            networkReadAt: now,
            notes: []
        )
    }
}
