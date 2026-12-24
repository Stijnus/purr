import Foundation
import AppKit

enum IntegrationTest {
    static func runAndExit() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("purr-integration-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("PURR_HOME", home.path, 1)
        setenv("PURR_TRASH_DIR", home.appendingPathComponent(".Trash").path, 1)
        setenv("PURR_TMP_DIR", home.appendingPathComponent("tmp").path, 1)
        setenv("PURR_APPS_ROOT", home.appendingPathComponent("Applications").path, 1)
        setenv("PURR_DEFAULTS_SUITE", "memory", 1)
        setenv("PURR_DISABLE_UPDATE_CHECKS", "1", 1)
        func cleanup() {
            if ProcessInfo.processInfo.environment["PURR_KEEP"] == nil {
                try? FileManager.default.removeItem(at: home)
            }
        }
        do { try Fixture.build(home: home) } catch {
            print("FAIL fixture: \(error)")
            cleanup()
            exit(1)
        }
        MainActor.assumeIsolated {
            let app = AppModel()
            Task { @MainActor in
                var failures: [String] = []
                func check(_ condition: @autoclosure () -> Bool, _ message: String) {
                    if !condition() { failures.append(message) }
                }
                @MainActor func waitUntil(_ condition: @escaping @MainActor () -> Bool, timeout: TimeInterval = 20) async {
                    let deadline = Date().addingTimeInterval(timeout)
                    while !condition() && Date() < deadline {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                }

                // Purr update banner: available releases are visible across modules
                // and a postponed banner stays hidden for the rest of the launch.
                app.updateState = .available(UpdateFeed(
                    version: "9.9.9",
                    build: "999",
                    url: "https://example.test/Purr-9.9.9.zip",
                    sha256: String(repeating: "a", count: 64),
                    signature: "preview",
                    notes: "- Integration update"
                ))
                check(app.shouldShowUpdateBanner, "available Purr update did not show the banner")
                app.dismissUpdateBanner()
                check(!app.shouldShowUpdateBanner, "dismissed Purr update banner stayed visible")
                app.isUpdateBannerDismissed = false
                app.updateState = .idle

                await app.refreshLiveTrashSize()
                check((app.trashBytesLive ?? 0) > 0, "fixture Trash size was not measured")

                await app.disk.runScan()
                check(!app.disk.items.isEmpty, "disk scan found nothing")
                let selectable = app.disk.items.filter { app.disk.isSelectable($0) && $0.category != .trash }.prefix(2)
                app.disk.selectedIDs = Set(selectable.map { $0.id })
                app.disk.requestRemoveSelected()
                if let request = app.disk.confirmation {
                    app.disk.performConfirmed(request)
                    await waitUntil { app.disk.outcome != nil && !app.disk.isWorking }
                    check(app.disk.outcome?.successCount == 2, "disk remove did not succeed for both items")
                } else {
                    failures.append("disk confirmation was not created")
                }

                let alias = home.appendingPathComponent("Desktop/Integration Alias")
                try? FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: "/no/such/integration")
                await app.maintenance.runScan()
                check(!app.maintenance.brokenPreferences.isEmpty, "fixture should include damaged preferences")
                check(app.summary(for: .maintenance).itemCount == app.maintenance.items.filter { !$0.isInformational }.count, "maintenance finding counts disagree")
                if let finding = app.maintenance.items.first(where: { $0.category == .brokenAlias && !$0.isInformational }) {
                    app.maintenance.selectedIDs = [finding.id]
                    app.maintenance.repairSelected()
                    if let request = app.maintenance.confirmation {
                        app.maintenance.performConfirmed(request)
                        await waitUntil { app.maintenance.outcome != nil && !app.maintenance.isWorking }
                        check(app.maintenance.outcome?.successCount == 1, "maintenance repair failed")
                    } else {
                        failures.append("maintenance confirmation missing")
                    }
                } else {
                    failures.append("maintenance did not find the broken alias")
                }

                await app.uninstaller.runScan()
                if let target = app.uninstaller.apps.first(where: { $0.bundleID == "com.test.app" }) {
                    app.uninstaller.selectedAppIDs = [target.id]
                    app.uninstaller.beginReview()
                    check(app.uninstaller.reviewAssociations.contains { $0.isAppData }, "uninstaller did not flag app data")
                    app.uninstaller.requestRemoval()
                    if let request = app.uninstaller.confirmation {
                        app.uninstaller.performConfirmed(request)
                        await waitUntil { app.uninstaller.outcome != nil && !app.uninstaller.isWorking }
                        check(app.uninstaller.outcome?.successCount ?? 0 > 0, "uninstaller removed nothing")
                        check(!FileManager.default.fileExists(atPath: target.bundleURL.path), "uninstaller left the app bundle")
                    } else {
                        failures.append("uninstaller confirmation missing")
                    }
                } else {
                    failures.append("uninstaller did not find the test app")
                }

                // App Updater: a disposable Sparkle app and a review with no automatic action.
                let updaterContents = home.appendingPathComponent("Applications/UpdaterIntegration.app/Contents", isDirectory: true)
                try? FileManager.default.createDirectory(at: updaterContents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
                let updaterFeed = home.appendingPathComponent("integration-updater-feed.xml")
                let updaterXML = """
                <?xml version="1.0" encoding="utf-8"?>
                <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
                  <channel><item>
                    <sparkle:shortVersionString>4.2</sparkle:shortVersionString>
                    <sparkle:version>420</sparkle:version>
                    <description>Integration update</description>
                    <enclosure url="https://example.test/UpdaterIntegration.zip" length="2048" type="application/octet-stream"/>
                  </item></channel>
                </rss>
                """
                try? Data(updaterXML.utf8).write(to: updaterFeed)
                let updaterInfo: [String: Any] = [
                    "CFBundleIdentifier": "com.test.updaterintegration",
                    "CFBundleName": "Updater Integration",
                    "CFBundleShortVersionString": "4.0",
                    "CFBundleVersion": "400",
                    "CFBundlePackageType": "APPL",
                    "SUFeedURL": updaterFeed.absoluteString
                ]
                try? PropertyListSerialization.data(fromPropertyList: updaterInfo, format: .xml, options: 0)
                    .write(to: updaterContents.appendingPathComponent("Info.plist"))
                try? Data("x".utf8).write(to: updaterContents.appendingPathComponent("MacOS/UpdaterIntegration"))
                await app.updater.runScan()
                check(app.updater.selectedIDs.isEmpty, "updater selected items by default")
                if let record = app.updater.records.first(where: { $0.bundleID == "com.test.updaterintegration" }) {
                    check(record.status == .available, "updater did not find the integration update")
                    check(record.latestVersion == "4.2", "updater latest version wrong")
                    app.updater.selectedIDs = [record.id]
                    app.updater.beginReview()
                    check(app.updater.reviewRecords.count == 1, "updater review did not receive the selected app")
                    check(app.updater.reviewIDs.contains(record.id), "updater review selection missing")
                    app.updater.showReview = false
                    app.updater.deselectAll()
                } else {
                    failures.append("updater did not find the integration app")
                }

                await app.privacy.runScan()
                if let download = app.privacy.items.first(where: { $0.category == .downloadHistory && $0.bundleID == BrowserKind.opera.bundleID }) {
                    app.privacy.selectedIDs = [download.id]
                    app.privacy.requestClear()
                    if let request = app.privacy.confirmation {
                        app.privacy.performClear(request)
                        await waitUntil { app.privacy.outcome != nil && !app.privacy.isWorking }
                        check(app.privacy.outcome?.successCount == 1, "privacy download clear failed")
                        check(FileManager.default.fileExists(atPath: home.appendingPathComponent("Downloads/report.pdf").path), "privacy deleted a downloaded file")
                    } else {
                        failures.append("privacy confirmation missing")
                    }
                } else {
                    failures.append("privacy download row missing")
                }

                let deleteFile = home.appendingPathComponent("Documents/integration-delete.txt")
                try? Data("delete".utf8).write(to: deleteFile)
                app.permanentDelete.add(urls: [URL(fileURLWithPath: "/System")])
                await waitUntil { !app.permanentDelete.isCalculating }
                app.permanentDelete.add(urls: [URL(fileURLWithPath: "/Applications"), deleteFile])
                await waitUntil { !app.permanentDelete.isCalculating }
                check(app.permanentDelete.refusals.count == 2, "permanent delete did not preserve refusals across adds (got \(app.permanentDelete.refusals.count))")
                app.permanentDelete.requestDelete()
                if let request = app.permanentDelete.confirmation {
                    app.permanentDelete.performConfirmed(request)
                    await waitUntil { app.permanentDelete.outcome != nil }
                    check(!FileManager.default.fileExists(atPath: deleteFile.path), "permanent delete left the file")
                } else {
                    failures.append("permanent delete confirmation missing")
                }

                await app.health.refreshNow()
                await waitUntil { app.health.snapshot != nil }
                check((app.health.snapshot?.memory.totalBytes ?? 0) > 0, "health memory reading is empty")
                check(app.health.snapshot?.rootVolume != nil, "health did not read the root volume")
                check(!(app.health.snapshot?.drives.isEmpty ?? true), "health did not read any drive")
                check(!(app.health.snapshot?.network.interfaces.isEmpty ?? true), "health did not read a network interface")
                check(!(app.health.snapshot?.processCount ?? 0 == 0), "health did not read any process")
                check(app.menuBar.isInstalled, "menu bar item was not installed")
                app.menuBar.sync()

                // Quit and Force Quit a disposable sleep process.
                func spawnSleep() -> Process? {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/bin/sleep")
                    process.arguments = ["30"]
                    do { try process.run() } catch { return nil }
                    return process
                }
                if let sleep = spawnSleep() {
                    let reading = ProcessReading(
                        pid: sleep.processIdentifier,
                        name: "sleep",
                        path: "/bin/sleep",
                        isApplication: false,
                        cpuPercent: 0,
                        memoryBytes: 0,
                        status: L("Running"),
                        user: NSUserName(),
                        startedAt: Date(),
                        canManage: true
                    )
                    let result = ProcessActions.quit(reading, force: false)
                    check(result.0, "quit of disposable process failed: \(result.1)")
                    sleep.waitUntilExit()
                } else {
                    failures.append("could not spawn a disposable process")
                }
                if let sleep = spawnSleep() {
                    let reading = ProcessReading(
                        pid: sleep.processIdentifier,
                        name: "sleep",
                        path: "/bin/sleep",
                        isApplication: false,
                        cpuPercent: 0,
                        memoryBytes: 0,
                        status: L("Running"),
                        user: NSUserName(),
                        startedAt: Date(),
                        canManage: true
                    )
                    let result = ProcessActions.quit(reading, force: true)
                    check(result.0, "force quit of disposable process failed: \(result.1)")
                    sleep.waitUntilExit()
                }

                // Quit Selected Apps on a disposable process and verify the outcome is recorded.
                if let sleep = spawnSleep() {
                    await app.health.refreshNow()
                    let before = app.history.events.count
                    app.health.performFreeMemory(pids: [sleep.processIdentifier])
                    await waitUntil { app.history.events.count > before }
                    check(app.history.events.first?.module == .health, "Quit Selected Apps was not recorded")
                    check(!ProcessActions.isRunning(sleep.processIdentifier), "Quit Selected Apps left the disposable process running")
                    sleep.waitUntilExit()
                }

                // Speed Up & Optimize: scan disposable fixture, trash a selected cache and quit a disposable process.
                let optCacheDir = home.appendingPathComponent("Library/Caches/com.test.optimizeintegration", isDirectory: true)
                try? FileManager.default.createDirectory(at: optCacheDir, withIntermediateDirectories: true)
                try? Data(repeating: 0x42, count: 32_768).write(to: optCacheDir.appendingPathComponent("cache.dat"))
                await app.optimize.runScan()
                check(app.optimize.snapshot != nil, "optimize scan did not produce a snapshot")
                check(app.optimize.selectedCount == 0, "optimize selected items by default")
                if let optItem = app.optimize.snapshot?.cleanupItems.first(where: { $0.url.lastPathComponent == "com.test.optimizeintegration" }),
                   let optSleep = spawnSleep() {
                    let sleepReading = ProcessReading(
                        pid: optSleep.processIdentifier,
                        name: "sleep",
                        path: "/bin/sleep",
                        isApplication: false,
                        cpuPercent: 0,
                        memoryBytes: 0,
                        status: L("Running"),
                        user: NSUserName(),
                        startedAt: Date(),
                        canManage: true
                    )
                    let plan = OptimizePlan(apps: [sleepReading], agents: [], cleanupItems: [optItem], systemTasks: [])
                    app.optimize.performConfirmed(plan)
                    await waitUntil { !app.optimize.isWorking && app.optimize.outcome != nil }
                    check(app.optimize.outcome?.appsQuit == 1, "optimize did not quit the disposable process")
                    check(app.optimize.outcome?.itemsTrashed == 1, "optimize did not trash the selected cache")
                    check((app.optimize.outcome?.bytesTrashed ?? 0) > 0, "optimize reported 0 bytes trashed")
                    check(!FileManager.default.fileExists(atPath: optCacheDir.path), "optimize left the selected cache behind")
                    check(!ProcessActions.isRunning(optSleep.processIdentifier), "optimize left the disposable process running")
                    check(app.history.events.contains { $0.module == .optimize && $0.movedToTrash == true }, "optimize Trash history missing")
                    check(app.history.events.contains { $0.module == .optimize && $0.movedToTrash == false }, "optimize non-Trash history missing")
                    optSleep.waitUntilExit()
                } else {
                    failures.append("optimize did not find the disposable integration cache or process")
                }

                // Eject a disposable disk image and verify it is gone.
                let image = home.appendingPathComponent("PurrFixture.dmg")
                let create = Shell.run("/usr/sbin/diskutil", ["image", "create", "blank", "-size", "128m", "-volumeName", "PurrFixture", "-fs", "APFS", image.path], timeout: 60)
                if create.succeeded {
                    let attach = Shell.run("/usr/sbin/diskutil", ["image", "attach", image.path], timeout: 30)
                    if attach.succeeded, let mountLine = attach.stdout.components(separatedBy: .newlines).last(where: { $0.contains("/Volumes/") }) {
                        let mountPath = mountLine.components(separatedBy: .whitespaces).last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        await app.health.refreshNow(rescanDisks: true)
                        if app.health.snapshot?.ejectableVolumes.map(\.mountPath) == [mountPath] {
                            app.health.ejectAll()
                            await waitUntil { !app.health.isEjecting }
                            check(!FileManager.default.fileExists(atPath: mountPath), "Eject All left the disk image mounted")
                        } else {
                            failures.append("Eject All requires the fixture to be the only ejectable volume")
                        }
                    } else {
                        failures.append("could not attach the disposable disk image")
                    }
                    _ = Shell.run("/usr/sbin/diskutil", ["eject", "/Volumes/PurrFixture"], timeout: 20)
                    try? FileManager.default.removeItem(at: image)
                } else {
                    failures.append("could not create the disposable disk image: \(create.combined)")
                }

                // Global Scan includes the read-only Security check-up and waits
                // for it before reporting completion.
                app.security.snapshot = nil
                app.select(.overview)
                let cancelledSecurityTask = app.security.beginRefresh()
                app.cancelCurrentScan()
                await cancelledSecurityTask.value
                check(!app.security.isReading, "cancelling from Overview left the Security check-up running")
                check(app.security.snapshot == nil, "cancelling from Overview applied a partial Security snapshot")

                // Run a global Scan, then stop the other modules once they are
                // active. Security is left running on its own so this proves the
                // global scan both includes it and waits for it to finish,
                // without waiting on macOS's slow background-item dump.
                app.startGlobalScan()
                check(app.security.isReading, "global Scan did not start the Security check-up")
                await waitUntil({ app.loginItems.isScanning }, timeout: 3)
                app.disk.cancel()
                app.optimize.cancel()
                app.maintenance.cancel()
                app.uninstaller.cancel()
                app.updater.cancel()
                app.privacy.cancel()
                app.extensions.cancel()
                app.loginItems.cancel()
                let otherScansStopped = !app.disk.isScanning && !app.optimize.isScanning
                    && !app.maintenance.isScanning && !app.uninstaller.isScanning
                    && !app.updater.isScanning && !app.privacy.isScanning
                    && !app.extensions.isScanning && !app.loginItems.isScanning
                check(otherScansStopped && app.security.isReading, "test setup: only the Security check-up should remain active")
                check(app.isAnyModuleScanning, "Security check-up is not counted as active scan work")
                await waitUntil({ !app.isGlobalScanning }, timeout: 20)
                check(!app.isGlobalScanning, "global Scan did not wait for and finish after the Security check-up")
                check(app.security.snapshot != nil, "global scan did not run the Security check-up")
                check(!app.security.isReading, "Security check-up was still reading after the global scan finished")
                check(app.selectedModule == .overview, "global scan changed the selected module")
                if let snapshot = app.security.snapshot {
                    check(app.summary(for: .security).note == snapshot.checkupSummary, "Overview security summary does not match the check-up")
                }

                // Folder Organizer: offline preview -> confirmed apply -> one-click Undo.
                let orgDir = home.appendingPathComponent("Desktop/OrganizerIntegration", isDirectory: true)
                try? FileManager.default.createDirectory(at: orgDir, withIntermediateDirectories: true)
                let orgShot = orgDir.appendingPathComponent("Screenshot 2026-12-20 at 12.00.00.png")
                let orgDmg = orgDir.appendingPathComponent("SampleTool.dmg")
                try? Data("shot".utf8).write(to: orgShot)
                try? Data("dmg".utf8).write(to: orgDmg)
                app.organizer.chooseRoot(URL(fileURLWithPath: "/System"))
                check(app.organizer.rootRefusalMessage != nil, "organizer did not refuse /System")
                app.organizer.chooseRoot(orgDir)
                await waitUntil { !app.organizer.isScanning && app.organizer.plan != nil }
                check(app.organizer.plan?.operations.count == 2, "organizer offline plan expected 2 moves, got \(app.organizer.plan?.operations.count ?? -1)")
                app.organizer.requestApplySelected()
                if app.organizer.pendingApplyConfirmation != nil {
                    app.organizer.performConfirmedApply()
                    await waitUntil { !app.organizer.isWorking && app.organizer.undoStore.batches.count == 1 }
                    check(FileManager.default.fileExists(atPath: orgDir.appendingPathComponent("Screenshots/Screenshot 2026-12-20 at 12.00.00.png").path), "organizer did not move screenshot")
                    check(FileManager.default.fileExists(atPath: orgDir.appendingPathComponent("Installers/SampleTool.dmg").path), "organizer did not move dmg")
                    check(app.history.events.contains { $0.module == .organizer && $0.movedToTrash == false }, "organizer apply was not logged to history")
                    if let batch = app.organizer.latestUndoableBatch {
                        app.organizer.performUndo(batch)
                        await waitUntil { !app.organizer.isWorking && app.organizer.undoableBatchesCount == 0 }
                        check(FileManager.default.fileExists(atPath: orgShot.path) && FileManager.default.fileExists(atPath: orgDmg.path), "organizer Undo did not restore files")
                    } else {
                        failures.append("organizer latestUndoableBatch missing")
                    }
                } else {
                    failures.append("organizer apply confirmation missing")
                }

                app.setBackgroundMode(true)
                check(app.settings.backgroundMode && app.settings.menuBarEnabled, "background mode did not keep the menu bar available")
                app.setBackgroundMode(false)
                app.refreshLoginItemStatus()
                check(!app.loginItemStatus.isEmpty, "login item status was empty")
                check(!app.history.events.isEmpty, "history was not recorded")
                let report: [String: Any] = ["passed": failures.isEmpty, "failures": failures, "history": app.history.events.count]
                let reportURL = FileManager.default.temporaryDirectory.appendingPathComponent("purr-integration.json")
                if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: reportURL, options: .atomic)
                }
                cleanup()
                if failures.isEmpty {
                    print("Integration test passed (\(app.history.events.count) history events) — \(reportURL.path)")
                    exit(0)
                } else {
                    for failure in failures { print("FAIL \(failure)") }
                    exit(1)
                }
            }
            RunLoop.main.run()
        }
    }
}
