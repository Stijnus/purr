import Foundation
import AppKit
import CryptoKit

enum TestFailure: Error, CustomStringConvertible {
    case failed(String)
    var description: String {
        switch self { case .failed(let message): return message }
    }
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw TestFailure.failed(message) }
}

struct TestRunner {
    var results: [[String: Any]] = []
    var failures = 0

    mutating func test(_ name: String, _ body: () throws -> String) {
        do {
            let detail = try body()
            results.append(["name": name, "passed": true, "detail": detail])
        } catch {
            failures += 1
            let detail: String
            if let failure = error as? TestFailure { detail = failure.description } else { detail = error.localizedDescription }
            results.append(["name": name, "passed": false, "detail": detail])
        }
    }
}

enum SelfTest {
    static func runAndExit() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("purr-selftest-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        setenv("PURR_HOME", root.path, 1)
        setenv("PURR_TRASH_DIR", root.appendingPathComponent(".Trash").path, 1)
        setenv("PURR_TMP_DIR", root.appendingPathComponent("tmp").path, 1)
        setenv("PURR_APPS_ROOT", root.appendingPathComponent("Applications").path, 1)
        setenv("PURR_DEFAULTS_SUITE", "memory", 1)

        var runner = TestRunner()
        do {
            try Fixture.build(home: root)
            runTests(runner: &runner, home: root)
        } catch {
            runner.failures += 1
            runner.results.append(["name": "fixture", "passed": false, "detail": "\(error)"])
        }

        let outputPath: String
        if let index = CommandLine.arguments.firstIndex(of: "--self-test-output"), index + 1 < CommandLine.arguments.count {
            outputPath = CommandLine.arguments[index + 1]
        } else {
            outputPath = NSTemporaryDirectory() + "purr-selftest.json"
        }
        let summary: [String: Any] = [
            "timestamp": ISO8601DateFormatter().string(from: Date()),
            "home": root.path,
            "passed": runner.failures == 0,
            "failures": runner.failures,
            "results": runner.results
        ]
        if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
        }
        for result in runner.results {
            let passed = result["passed"] as? Bool ?? false
            print("\(passed ? "PASS" : "FAIL") \(result["name"] ?? "")\(passed ? "" : " — \(result["detail"] ?? "")")")
        }
        print("Purr self-test: \(runner.failures == 0 ? "all passed" : "\(runner.failures) failed") — \(outputPath)")
        if ProcessInfo.processInfo.environment["PURR_KEEP"] == nil {
            try? FileManager.default.removeItem(at: root)
        }
        exit(runner.failures == 0 ? 0 : 1)
    }

    static func runTests(runner: inout TestRunner, home: URL) {
        let paths = HomePaths(home: home)

        runner.test("disk scan finds safe categories and keeps Trash separate") {
            let report = DiskCleanupScanner.scan(ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(report.items.contains { $0.category == .cache }, "cache item missing")
            try expect(report.items.contains { $0.category == .logs }, "old log missing")
            try expect(report.items.contains { $0.category == .crashReports }, "old crash report missing")
            try expect(!report.items.contains { $0.name == "new.ips" }, "new crash report should be kept")
            try expect(report.items.contains { $0.category == .trash }, "trash item missing")
            try expect(report.items.filter { $0.category == .trash }.allSatisfy { $0.scope == .trash }, "trash scope")
            try expect(report.skipped.contains { $0.reason == L("Backups") }, "backup skip reason missing")
            return "\(report.items.count) items, \(report.skipped.count) skipped"
        }

        runner.test("ignore list excludes a cache and is persisted") {
            let cache = paths.home.appendingPathComponent("Library/Caches/com.example.cache", isDirectory: true)
            let storeURL = paths.home.appendingPathComponent("Library/Application Support/Purr/test-ignore.json")
            try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            var skipped: [SkippedItem] = []
            let items = DiskCleanupScanner.scanCaches(ignoreList: [cache.path], skipped: &skipped, progress: { _ in }, cancelled: { false })
            try expect(!items.contains { $0.path == cache.path }, "ignored cache was scanned")
            try expect(skipped.contains { $0.reason == L("This folder is on the ignore list.") }, "ignore skip missing")
            try MainActor.assumeIsolated {
                let store = IgnoreListStore(fileURL: storeURL)
                store.add(cache)
                let reloaded = IgnoreListStore(fileURL: storeURL)
                try expect(reloaded.contains(cache), "ignore list did not persist")
            }
            return "excluded and persisted"
        }

        runner.test("scan cancellation is safe and returns partial data") {
            let report = DiskCleanupScanner.scan(ignoreList: [], progress: { _ in }, cancelled: { true })
            try expect(report.scannedAt.timeIntervalSinceNow > -10, "report timestamp invalid")
            return "cancelled without errors"
        }

        runner.test("changed files are skipped at action time") {
            let file = paths.home.appendingPathComponent("Library/Caches/com.change/file.bin")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("one".utf8).write(to: file)
            let fp = FileSafety.fingerprint(of: file)!
            let item = ScanItem.make(url: file, category: .cache, size: fp.size, fingerprint: fp, location: "cache", scope: .diskCleanup)
            try Data("much longer content".utf8).write(to: file)
            let outcome = FileSafety.moveToTrash([item], scope: .diskCleanup, ignoreList: [])
            let current = FileSafety.fingerprint(of: file)
            try expect(outcome.skippedCount == 1, "changed file was not skipped (before=\(fp.size), after=\(current?.size ?? -1), results=\(outcome.results.map { $0.success }))")
            try expect(FileManager.default.fileExists(atPath: file.path), "changed file was moved")
            return "skipped as changed"
        }

        runner.test("outside-scope paths are refused") {
            let file = paths.home.appendingPathComponent("Documents/keep.txt")
            let fp = FileSafety.fingerprint(of: file)!
            let item = ScanItem.make(url: file, category: .cache, size: fp.size, fingerprint: fp, location: "documents", scope: .diskCleanup)
            try expect(FileSafety.validate(item, scope: .diskCleanup) == .outsideScope, "document was considered cleanable")
            let outcome = FileSafety.moveToTrash([item], scope: .diskCleanup, ignoreList: [])
            try expect(outcome.skippedCount == 1, "document was not skipped")
            try expect(FileManager.default.fileExists(atPath: file.path), "document was removed")
            return "refused"
        }

        runner.test("moving to Trash and emptying Trash are separate") {
            let cache = paths.home.appendingPathComponent("Library/Caches/com.example.cache", isDirectory: true)
            let fp = FileSafety.fingerprint(of: cache)!
            let item = ScanItem.make(url: cache, category: .cache, size: fp.size, fingerprint: fp, location: "Caches", scope: .diskCleanup)
            let outcome = FileSafety.moveToTrash([item], scope: .diskCleanup, ignoreList: [])
            try expect(outcome.successCount == 1, "cache was not moved: \(outcome.results.first?.message ?? "")")
            try expect(!FileManager.default.fileExists(atPath: cache.path), "cache still exists")
            try expect((try? FileManager.default.contentsOfDirectory(atPath: AppPaths.trash.path).count) ?? 0 > 0, "test Trash is empty")
            var trashSkipped: [SkippedItem] = []
            let reviewed = DiskCleanupScanner.scanTrash(ignoreList: [], skipped: &trashSkipped, cancelled: { false })
            let emptied = FileSafety.emptyTrash(reviewed)
            try expect(emptied.successCount > 0, "Trash was not emptied")
            return "moved and emptied"
        }

        runner.test("broken symlink can be repaired without touching its target") {
            let link = paths.home.appendingPathComponent("Desktop/Broken Link")
            let fp = FileSafety.fingerprint(of: link)!
            let item = ScanItem.make(url: link, category: .brokenAlias, size: fp.size, fingerprint: fp, location: "Desktop", scope: .maintenance)
            let outcome = FileSafety.moveToTrash([item], scope: .maintenance, ignoreList: [])
            try expect(outcome.successCount == 1, "broken symlink was not moved: \(outcome.results.first?.message ?? "")")
            try expect(!FileSafety.existsIncludingSymlink(link), "link still exists")
            return "link moved"
        }

        runner.test("permanent delete removes only chosen local paths") {
            let file = paths.home.appendingPathComponent("Documents/delete-me.txt")
            let fp = FileSafety.fingerprint(of: file)!
            let item = ScanItem.make(url: file, category: .largeFile, size: fp.size, fingerprint: fp, location: "Documents", scope: .permanentDelete)
            let outcome = FileSafety.permanentlyDelete([item])
            try expect(outcome.successCount == 1, "file was not deleted")
            try expect(!FileManager.default.fileExists(atPath: file.path), "file still exists")
            let protected = ScanItem.make(
                url: URL(fileURLWithPath: "/System/Library/CoreServices/SystemVersion.plist"),
                category: .largeFile,
                size: 1,
                fingerprint: FileFingerprint(size: 1, modified: nil, isDirectory: false),
                location: "System",
                scope: .permanentDelete
            )
            try expect(FileSafety.validate(protected, scope: .permanentDelete) != nil, "protected system file validated")
            return "deleted fixture; system refused"
        }

        runner.test("permanent delete of a symlink leaves its target") {
            let target = paths.home.appendingPathComponent("Documents/target.txt")
            try Data("target".utf8).write(to: target)
            let link = paths.home.appendingPathComponent("Documents/link-to-target")
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: target.path)
            let fp = FileSafety.fingerprint(of: link)!
            let item = ScanItem.make(url: link, category: .largeFile, size: fp.size, fingerprint: fp, location: "Documents", scope: .permanentDelete)
            let outcome = FileSafety.permanentlyDelete([item])
            try expect(outcome.successCount == 1, "symlink was not deleted")
            try expect(FileManager.default.fileExists(atPath: target.path), "symlink target was deleted")
            return "link removed, target kept"
        }

        runner.test("maintenance finds aliases, invalid agents and confirmed leftovers") {
            let freshAlias = paths.home.appendingPathComponent("Desktop/Broken Alias")
            try? FileManager.default.removeItem(at: freshAlias)
            try FileManager.default.createSymbolicLink(atPath: freshAlias.path, withDestinationPath: "/no/such/alias-target")
            let options = MaintenanceScanner.Options(extraAppRoots: [paths.apps], installedBundleIDsOverride: [])
            let report = MaintenanceScanner.scan(options: options, ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(report.items.contains { $0.category == .brokenAlias }, "broken alias missing")
            try expect(report.items.contains { $0.category == .invalidLaunchAgent && !$0.isInformational }, "invalid agent missing")
            try expect(report.items.contains { $0.category == .leftover && $0.bundleID == "com.leftover.app" && !$0.isInformational }, "confirmed leftover missing")
            try expect(report.items.contains { $0.category == .leftover && $0.bundleID == "com.single.app" && $0.isInformational }, "uncertain leftover should be informational")
            return "\(report.items.count) findings"
        }

        runner.test("maintenance resolves relative LaunchAgents and exempts app-owned paths") {
            let options = MaintenanceScanner.Options(extraAppRoots: [paths.apps], installedBundleIDsOverride: [])
            let report = MaintenanceScanner.scan(options: options, ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(!report.items.contains { $0.category == .invalidLaunchAgent && ($0.appName ?? "").contains("com.test.relative") }, "relative agent wrongly flagged")
            // A missing program is broken only when the path
            // is not owned by an installed app.
            try expect(report.items.contains { $0.category == .invalidLaunchAgent && $0.appName == "com.test.owned" && $0.isInformational }, "missing app-owned program should stay informational")
            // No resolved program path at all is broken.
            try expect(report.items.contains { $0.category == .invalidLaunchAgent && $0.appName == "com.test.noprogram" && !$0.isInformational }, "agent with no program should be broken")
            // An existing path is not broken, even when the
            // file is not executable, so no finding is produced.
            try expect(!report.items.contains { $0.category == .invalidLaunchAgent && $0.appName == "com.test.ownedfile" }, "existing non-executable file should not be flagged")
            return "relative resolved; missing app-owned exempt; no program broken; non-executable ignored"
        }

        runner.test("maintenance reports broken preferences") {
            let options = MaintenanceScanner.Options(extraAppRoots: [paths.apps], installedBundleIDsOverride: [])
            let report = MaintenanceScanner.scan(options: options, ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(report.items.contains { $0.category == .brokenPreference && ($0.appName ?? "") == "com.test.broken" }, "broken preference missing")
            try expect(!report.items.contains { $0.category == .brokenPreference && ($0.appName ?? "") == "com.test.app" }, "valid preference flagged")
            return "invalid plist detected, valid plist ignored"
        }

        runner.test("reminder and alert thresholds match the product rules") {
            try expect(Rules.Reminder.optionDays == [3, 7, 14, 30], "reminder options wrong")
            try expect(Rules.Reminder.optionSeconds == [259_200, 604_800, 1_209_600, 2_592_000], "reminder seconds wrong")
            try expect(Rules.Reminder.defaultDays == 7, "reminder default wrong")
            try expect(Rules.Reminder.notificationCategory == "PurrCleanupReminder", "notification category wrong")
            try expect(Rules.Reminder.notificationRepeats, "reminder trigger should repeat")
            try expect(Rules.Reminder.intervalSeconds(forDays: 3) == 259_200, "3-day interval wrong")
            try expect(Rules.Reminder.intervalSeconds(forDays: 7) == 604_800, "7-day interval wrong")
            try expect(Rules.Reminder.intervalSeconds(forDays: 14) == 1_209_600, "14-day interval wrong")
            try expect(Rules.Reminder.intervalSeconds(forDays: 30) == 2_592_000, "30-day interval wrong")
            try expect(Rules.trashAlertThresholdBytes.count == 11, "trash option count wrong")
            try expect(Rules.trashAlertThresholdBytes.first == 500_000_000, "trash first option wrong")
            try expect(Rules.defaultTrashAlertThresholdIndex == 2, "trash default index wrong")
            try expect(Rules.defaultTrashAlertThresholdBytes == 2_000_000_000, "trash default wrong")
            try expect(Rules.diskSpaceAlertThresholdBytes == [2_000_000_000, 5_000_000_000, 10_000_000_000, 20_000_000_000, 30_000_000_000, 50_000_000_000, 100_000_000_000], "disk options wrong")
            try expect(Rules.defaultDiskSpaceThreshold(freeSpace: 25_000_000_000) == 2_000_000_000, "10% rounding wrong")
            try expect(Rules.defaultDiskSpaceThreshold(freeSpace: 50_000_000_000) == 5_000_000_000, "10% exact wrong")
            try expect(Rules.defaultDiskSpaceThreshold(freeSpace: 0) == 2_000_000_000, "readable zero should use the smallest option")
            try expect(Rules.defaultDiskSpaceThreshold(freeSpace: 35_000_000_000) == 2_000_000_000, "exact 2/5 GB tie should keep the smaller option")
            try expect(Rules.defaultDiskSpaceThreshold(freeSpace: nil) == 100_000_000_000, "fallback wrong")
            return "reminder seconds and category, 11 trash options, 7 disk options, defaults verified"
        }

        runner.test("invalid LaunchAgent can be moved to Trash") {
            let plist = paths.home.appendingPathComponent("Library/LaunchAgents/com.test.bad.plist")
            let fp = FileSafety.fingerprint(of: plist)!
            let item = ScanItem.make(url: plist, category: .invalidLaunchAgent, size: fp.size, fingerprint: fp, location: "LaunchAgents", scope: .maintenance)
            let outcome = FileSafety.moveToTrash([item], scope: .maintenance, ignoreList: [])
            try expect(outcome.successCount == 1, "agent plist was not moved")
            try expect(!FileManager.default.fileExists(atPath: plist.path), "agent plist still exists")
            return "plist moved to Trash"
        }

        runner.test("uninstaller matches exact bundle identifier and flags app data") {
            let result = UninstallerScanner.scan(extraFolders: [], ignoreList: [], progress: { _ in }, cancelled: { false })
            guard let app = result.apps.first(where: { $0.bundleID == "com.test.app" }) else {
                throw TestFailure.failed("fake app not found")
            }
            try expect(app.version == "2.1", "version wrong")
            try expect(app.size > 0, "size not measured")
            try expect(app.associations.contains { $0.category == .appCache }, "app cache not matched")
            try expect(app.associations.contains { $0.category == .appData && $0.isAppData }, "app data not flagged")
            try expect(!app.associations.contains { $0.bundleID == "com.other.app" }, "other app data included")
            try expect(!app.associations.contains { $0.path.contains("Group Containers") }, "shared container included")
            try expect(!app.isSystem, "fake app marked as system")
            return "\(app.associations.count) associated items"
        }

        runner.test("uninstaller app and review Select All cover every selectable row") {
            let result = UninstallerScanner.scan(extraFolders: [], ignoreList: [], progress: { _ in }, cancelled: { false })
            guard let reviewApp = result.apps.first(where: { $0.bundleID == "com.test.app" }) else {
                throw TestFailure.failed("fake app not found")
            }
            try MainActor.assumeIsolated {
                let previousLanguage = L10n.languageCode
                defer { L10n.languageCode = previousLanguage }
                let model = UninstallerModel(settings: AppSettings(), ignoreList: IgnoreListStore(), history: HistoryStore())
                model.apps = result.apps
                let matching = model.apps(matching: "2.1")
                try expect(matching.contains { $0.id == reviewApp.id }, "version search did not match the fixture app")
                model.selectAllApps(query: "2.1")
                try expect(model.selectedAppIDs.contains(reviewApp.id), "app Select All skipped an eligible search match")
                let eligibleIDs = Set(matching.filter { model.isSelectable($0) }.map(\.id))
                try expect(model.selectedAppIDs.isSubset(of: eligibleIDs), "app Select All selected an ineligible app")

                model.selectedAppIDs = [reviewApp.id]
                model.beginReview()
                let appDataIDs = Set(reviewApp.associations.filter(\.isAppData).map(\.id))
                guard let appData = reviewApp.associations.first(where: { $0.isAppData }) else {
                    throw TestFailure.failed("fixture has no app data association")
                }
                try expect(!appDataIDs.isEmpty, "fixture app data IDs missing")
                try expect(model.reviewAssociationIDs.isDisjoint(with: appDataIDs), "beginReview auto-selected app data")

                model.toggleReviewApp(reviewApp)
                try expect(model.reviewAppIDs.isEmpty && model.reviewAssociationIDs.isEmpty, "unchecking the app left associations selected")
                model.toggleReviewAssociation(appData)
                try expect(!model.reviewAssociationIDs.contains(appData.id), "association under an unselected app was selected")

                model.toggleReviewApp(reviewApp)
                model.selectAllReview()
                try expect(model.allReviewSelected, "review Select All did not select everything")
                try expect(appDataIDs.isSubset(of: model.reviewAssociationIDs), "review Select All skipped app data")
                try expect(model.reviewAssociationIDs == Set(model.reviewAssociations.map(\.id)), "review Select All missed associated items")
                model.deselectAllReview()
                try expect(model.reviewAppIDs.isEmpty && model.reviewAssociationIDs.isEmpty && !model.allReviewSelected,
                           "review Deselect All left rows selected")
                model.selectAllReview()
                try expect(model.allReviewSelected, "review Select All did not restore the full selection")
            }
            return "app query parity, review app-data inclusion and parent gating verified"
        }

        runner.test("uninstaller removes the app and selected support files") {
            let result = UninstallerScanner.scan(extraFolders: [], ignoreList: [], progress: { _ in }, cancelled: { false })
            guard let app = result.apps.first(where: { $0.bundleID == "com.test.app" }) else {
                throw TestFailure.failed("fake app not found")
            }
            var items: [ScanItem] = []
            if let fp = app.fingerprint {
                items.append(ScanItem.make(url: app.bundleURL, category: .app, size: app.size, fingerprint: fp, location: app.source, scope: .uninstaller))
            }
            items += app.associations.filter { !$0.isAppData }
            let outcome = FileSafety.moveToTrash(items, scope: .uninstaller, extraRoots: [paths.apps], ignoreList: [])
            try expect(outcome.successCount == items.count, "not all app files moved: \(outcome.results.filter { !$0.success }.map { $0.message ?? "" })")
            try expect(!FileManager.default.fileExists(atPath: app.bundleURL.path), "app still exists")
            return "\(items.count) items moved"
        }

        runner.test("privacy scan finds cache, cookies, history and download records") {
            var skipped: [SkippedItem] = []
            let result = PrivacyScanner.scanChromium(browser: .opera, ignoreList: [], skipped: &skipped, cancelled: { false })
            try expect(result.items.contains { $0.category == .browserCache }, "cache missing")
            try expect(result.items.contains { $0.category == .cookies }, "cookies missing")
            try expect(result.items.contains { $0.category == .browsingHistory }, "history missing")
            try expect(result.items.contains { $0.category == .downloadHistory }, "download history missing")
            return "\(result.items.count) items"
        }

        runner.test("privacy Select All respects filters and keeps hidden picks") {
            let fingerprint = FileFingerprint(size: 10, modified: nil, isDirectory: false)
            func makeItem(_ name: String, _ category: ItemCategory, location: String, informational: Bool = false, protected: Bool = false) -> ScanItem {
                ScanItem.make(
                    url: URL(fileURLWithPath: "/tmp/purr-privacy-test/\(name)"),
                    category: category,
                    size: 10,
                    fingerprint: fingerprint,
                    location: location,
                    informational: informational,
                    isProtected: protected,
                    scope: .privacy
                )
            }
            let chromeCache = makeItem("chrome-cache", .browserCache, location: "Chrome")
            let safariCache = makeItem("safari-cache", .browserCache, location: "Safari")
            let chromeCookie = makeItem("chrome-cookie", .cookies, location: "Chrome")
            let protectedCache = makeItem("chrome-protected", .browserCache, location: "Chrome", protected: true)
            let informationalCache = makeItem("chrome-info", .browserCache, location: "Chrome", informational: true)
            let recent = makeItem("recent-item", .recentItems, location: "Chrome")

            try MainActor.assumeIsolated {
                let previousLanguage = L10n.languageCode
                defer { L10n.languageCode = previousLanguage }
                let model = PrivacyModel(settings: AppSettings(), ignoreList: IgnoreListStore(), history: HistoryStore())
                model.report = ScanReport(scannedAt: Date(), items: [chromeCache, safariCache, chromeCookie, protectedCache, informationalCache, recent], skipped: [])
                model.selectAll(query: "Chrome")
                try expect(model.selectedIDs == Set([chromeCache.id, chromeCookie.id]),
                           "privacy Select All selected an ineligible row or missed a match")

                model.categoryFilter = .browserCache
                model.selectAll(query: "Safari")
                try expect(model.selectedIDs == Set([chromeCache.id, chromeCookie.id, safariCache.id]),
                           "filtered privacy Select All dropped a hidden selection")
                model.deselectVisible(query: "Safari")
                try expect(model.selectedIDs == Set([chromeCache.id, chromeCookie.id]),
                           "filtered privacy Deselect All cleared a hidden selection")
                try expect(model.visibleSelectableItems(query: "").map(\.id).sorted() == [chromeCache.id, safariCache.id].sorted(),
                           "privacy category filter exposed an ineligible row")

                model.selectAll(query: "")
                try expect(model.selectedIDs == Set([chromeCache.id, chromeCookie.id, safariCache.id]),
                           "category Select All did not add the remaining visible row")
                model.deselectVisible(query: "")
                try expect(model.selectedIDs == Set([chromeCookie.id]),
                           "category Deselect All did not leave the hidden selection alone")
                model.deselectAll()
                try expect(model.selectedIDs.isEmpty, "privacy Clear left rows selected")
            }
            return "filtered Select All, hidden selections, and protected/informational exclusions verified"
        }

        runner.test("clearing download history keeps downloaded files") {
            var downloadSkipped: [SkippedItem] = []
            let scan = PrivacyScanner.scanChromium(browser: .opera, ignoreList: [], skipped: &downloadSkipped, cancelled: { false })
            guard let db = scan.items.first(where: { $0.category == .downloadHistory }) else {
                throw TestFailure.failed("download history row missing")
            }
            let downloaded = paths.home.appendingPathComponent("Downloads/report.pdf")
            try expect(FileManager.default.fileExists(atPath: downloaded.path), "fixture download missing")
            let result = PrivacyScanner.clearDownloadHistory(item: db)
            try expect(result.success, "clear failed: \(result.message ?? "")")
            try expect(FileManager.default.fileExists(atPath: downloaded.path), "downloaded file was deleted")
            let count = Shell.run(FsTool.sqlitePath, [db.path, "SELECT COUNT(*) FROM downloads;"])
            try expect(count.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "0", "download rows remain: \(count.stdout)")
            return "rows cleared, file kept"
        }

        runner.test("Safari download history clear keeps a valid plist") {
            let plist = paths.home.appendingPathComponent("Library/Safari/Downloads.plist")
            let fp = FileSafety.fingerprint(of: plist)!
            let item = ScanItem.make(url: plist, category: .downloadHistory, size: fp.size, fingerprint: fp, location: "Safari", bundleID: "com.apple.Safari", scope: .privacy)
            let result = PrivacyScanner.clearDownloadHistory(item: item)
            try expect(result.success, "Safari clear failed: \(result.message ?? "")")
            let data = try Data(contentsOf: plist)
            let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
            try expect((object as? [Any])?.isEmpty == true, "Safari downloads plist is not empty")
            try expect(FileManager.default.fileExists(atPath: paths.home.appendingPathComponent("Downloads/report.pdf").path), "Safari file was deleted")
            return "plist cleared"
        }

        runner.test("extension scan reads manifest and enabled state") {
            var skipped: [SkippedItem] = []
            var profiles: [String] = []
            let records = ExtensionsScanner.scanChromium(
                bundleID: BrowserKind.opera.bundleID,
                appName: "Opera",
                profileRoot: paths.home.appendingPathComponent("Library/Application Support/com.operasoftware.Opera", isDirectory: true),
                managementURL: "opera://extensions",
                provider: "Opera",
                profiles: &profiles,
                skipped: &skipped,
                cancelled: { false }
            )
            guard let record = records.first(where: { $0.name == "Test Extension" }) else {
                throw TestFailure.failed("extension not found")
            }
            try expect(record.version == "1.2.3", "version wrong")
            try expect(record.enabled == true, "enabled state wrong")
            return "manifest and state read"
        }

        runner.test("login item scan parses user LaunchAgents") {
            var notes: [String] = []
            var skipped: [SkippedItem] = []
            let fresh: [String: Any] = ["Label": "com.test.login", "Program": "/bin/ls"]
            let agentURL = paths.home.appendingPathComponent("Library/LaunchAgents/com.test.login.plist")
            try PropertyListSerialization.data(fromPropertyList: fresh, format: .xml, options: 0).write(to: agentURL)
            let records = LoginItemsScanner.scanLaunchAgents(notes: &notes, skipped: &skipped, cancelled: { false })
            try expect(records.contains { $0.identifier == "com.test.login" }, "fresh agent missing")
            try expect(records.contains { $0.identifier == "com.test.login" }, "login agent missing")
            try expect(records.contains { $0.identifier == "com.test.good" }, "good agent missing")
            try expect(records.allSatisfy { $0.manageability == .manageable }, "manageability wrong")
            return "\(records.count) agents"
        }

        runner.test("background item parsing is read-only and typed") {
            let block = [
                "#1:",
                "     UUID: ABC",
                "     Name: Example",
                "Developer Name: Example Inc",
                "     Type: login item (0x10)",
                "Disposition: [enabled, allowed] (0x9)",
                " Identifier: com.example.login",
                "        URL: /Applications/Example.app"
            ].joined(separator: "\n")
            let fields = LoginItemsScanner.parseFields(block)
            try expect(fields["Name"] == "Example", "name not parsed")
            try expect(fields["Identifier"] == "com.example.login", "identifier not parsed")
            return "fields parsed"
        }

        runner.test("background item dump yields every indented item once") {
            let dump = [
                "========================",
                " Records for UID -2 : FFFF",
                "========================",
                "",
                " Items:",
                "",
                " #1:",
                "                 UUID: AAA",
                "                 Name: Docker",
                "           Identifier: Docker",
                "          Disposition: [disabled, allowed, not notified] (0x2)",
                "  Embedded Item Identifiers:",
                "    #1: 16.com.docker.vmnetd",
                "",
                " #2:",
                "                 UUID: BBB",
                "                 Name: OneDrive",
                "           Identifier: com.microsoft.OneDrive",
                "          Disposition: [enabled, allowed, notified] (0x3)",
                "                  URL: file:///Applications/OneDrive.app/",
                "========================",
                " Records for UID 501 : CCCC",
                "========================",
                " #1:",
                "                 UUID: AAA",
                "                 Name: Docker",
                "           Identifier: Docker",
                " #2:",
                "                 UUID: DDD",
                "                 Name: (null)",
                "       Developer Name: (null)",
                "           Identifier: com.example.helper",
                "                  URL: (null)"
            ].joined(separator: "\n")
            let records = LoginItemsScanner.parseBackgroundItems(dump)
            try expect(records.map(\.name) == ["Docker", "OneDrive", "com.example.helper"], "items: \(records.map(\.name))")
            try expect(Set(records.map(\.id)).count == records.count, "duplicate ids")
            try expect(records[0].enabled == false && records[1].enabled == true, "disposition not parsed")
            try expect(records[2].path == nil, "null URL kept")
            try expect(records[2].publisher != "(null)", "null developer shown")
            try expect(records.allSatisfy { $0.manageability == .systemManaged }, "background items must stay read-only")
            return "\(records.count) items"
        }

        runner.test("volume lookup matches a volume root, not the startup disk") {
            let startup = FileSafety.volumeInfo(for: URL(fileURLWithPath: "/"))
            try expect(startup?.url.path == "/", "startup disk not matched")
            let home = FileSafety.volumeInfo(for: AppPaths.home)
            try expect(home != nil, "home volume not matched")
            for volume in FileSafety.volumes() where volume.url.path != "/" {
                let root = FileSafety.volumeInfo(for: volume.url)
                try expect(root?.url.path == volume.url.path, "\(volume.url.path) matched \(root?.url.path ?? "nil")")
                let inside = FileSafety.volumeInfo(for: volume.url.appendingPathComponent("folder/file"))
                try expect(inside?.url.path == volume.url.path, "path inside \(volume.url.path) matched \(inside?.url.path ?? "nil")")
            }
            return "\(FileSafety.volumes().count) volumes"
        }

        runner.test("power parser understands minutes and toggles") {
            let parsed = PowerReader.splitSetting("displaysleep 5")
            try expect(parsed?.key == "displaysleep" && parsed?.value == "5", "split failed")
            try expect(PowerReader.formatValue(key: "displaysleep", value: "0") == L("Never"), "zero should be Never")
            try expect(PowerReader.formatValue(key: "powernap", value: "1") == L("On"), "toggle wrong")
            let snapshot = PowerReader.read()
            try expect(!snapshot.settings.isEmpty, "pmset returned no settings")
            return "\(snapshot.settings.count) settings"
        }

        runner.test("security parsers read firewall, FileVault, SIP and Gatekeeper") {
            try expect(SecurityReader.parseFirewallState("Firewall is enabled. (State = 1)") == .init(isOn: true, blocksAll: false), "state 1")
            try expect(SecurityReader.parseFirewallState("Firewall is disabled. (State = 0)") == .init(isOn: false, blocksAll: false), "state 0")
            try expect(SecurityReader.parseFirewallState("Firewall is blocking all non-essential incoming connections. (State = 2)") == .init(isOn: true, blocksAll: true), "state 2")
            try expect(SecurityReader.parseStealthMode("Firewall stealth mode is off") == false, "stealth off")
            try expect(SecurityReader.parseStealthMode("Firewall stealth mode is on") == true, "stealth on")
            let signed = SecurityReader.parseAllowSigned("Automatically allow built-in signed software ENABLED.\nAutomatically allow downloaded signed software DISABLED.")
            try expect(signed.builtIn == true && signed.downloaded == false, "allow signed")
            let apps = SecurityReader.parseFirewallApps("Total number of apps = 2 \n1 : /Applications/A.app/Contents/MacOS/A \n             (Allow incoming connections)\n2 : /usr/local/bin/tool \n             (Block incoming connections)\n")
            try expect(apps.count == 2 && apps[0].allowsIncoming && !apps[1].allowsIncoming && apps[0].name == "A", "firewall apps \(apps)")
            try expect(SecurityReader.parseFileVault("FileVault is On.") == .on, "fv on")
            try expect(SecurityReader.parseFileVault("FileVault is Off.") == .off, "fv off")
            try expect(SecurityReader.parseFileVault("FileVault is On.\nEncryption in progress: Percent completed = 12") == .encrypting, "fv encrypting")
            try expect(SecurityReader.parseSIP("System Integrity Protection status: enabled.") == .enabled, "sip on")
            try expect(SecurityReader.parseSIP("System Integrity Protection status: disabled.") == .disabled, "sip off")
            try expect(SecurityReader.parseSIP("System Integrity Protection status: unknown (Custom Configuration).") == .custom, "sip custom")
            try expect(SecurityReader.parseGatekeeper("assessments enabled") == true && SecurityReader.parseGatekeeper("assessments disabled") == false, "gatekeeper")
            return "all parsers"
        }

        runner.test("security lsof parser groups listeners and rates exposure") {
            let sample = """
            p987
            crapportd
            f12
            PTCP
            n*:49160
            TST=LISTEN
            TQR=0
            f13
            PTCP
            n*:49160
            TST=LISTEN
            f21
            PTCP
            n[fe80:b::9c:4caa:a50c:339a]:49162->[fe80:b::14c3:7176:c441:aace]:49153
            TST=ESTABLISHED
            p1344
            cGoogle Chrome H
            f30
            PTCP
            n192.168.68.58:62287->107.170.69.10:443
            TST=ESTABLISHED
            f31
            PTCP
            n[2a02:1812:1720:c00::5]:51632->[2600:1901:0:9e23::1]:443
            TST=ESTABLISHED
            p12647
            cclaude
            f40
            PTCP
            n127.0.0.1:51614
            TST=LISTEN
            p501
            cControlCenter
            f7
            PTCP
            n*:7000
            TST=LISTEN
            """
            let sockets = SecurityReader.parseLsof(sample)
            try expect(sockets.count == 7, "parsed \(sockets.count) sockets")
            try expect(sockets[3].processName == "Google Chrome H" && sockets[3].pid == 1344, "process fields")
            try expect(sockets[3].remoteAddress == "107.170.69.10" && sockets[3].remotePort == "443", "ipv4 endpoint")
            try expect(sockets[4].remoteAddress == "2600:1901:0:9e23::1" && sockets[4].localPort == "51632", "ipv6 endpoint")
            let listeners = SecurityReader.groupListeners(sockets)
            try expect(listeners.count == 3, "grouped \(listeners.count) listeners")
            try expect(listeners.filter { $0.exposure == .network }.count == 2, "network exposure")
            try expect(listeners.contains { $0.exposure == .thisMac && $0.localPort == "51614" }, "loopback exposure")
            let sharing = SecurityReader.sharingCheck(listeners, openPorts: ["22"])
            try expect(sharing.value.contains(SecurityReader.sharingService(port: "22") ?? "?"), "ssh from probe")
            try expect(sharing.value.contains(SecurityReader.sharingService(port: "7000") ?? "?"), "AirPlay from listener")
            try expect(SecurityReader.sharingCheck([], openPorts: []).status == .good, "nothing open")
            try expect(SecurityReader.exposure(of: "fe80::1%en0") == .localLink, "link-local")
            try expect(SecurityReader.parseLsof("").isEmpty, "empty output")
            return "\(listeners.count) listeners"
        }

        runner.test("security checks flag updates and stale XProtect") {
            let off = SecurityReader.updateChecks(softwareUpdate: ["CriticalUpdateInstall": false], commerce: nil)
            try expect(off.first?.status == .attention, "critical off should need attention")
            let defaults = SecurityReader.updateChecks(softwareUpdate: nil, commerce: nil)
            try expect(defaults.first?.status == .good, "missing keys use macOS defaults")
            let now = Date()
            let stale = SecurityReader.xprotectCheck(definitions: .init(version: "5000", modified: now.addingTimeInterval(-200 * 86_400)), remediator: nil, now: now)
            try expect(stale.status == .attention, "stale definitions")
            let fresh = SecurityReader.xprotectCheck(definitions: .init(version: "5377", modified: now.addingTimeInterval(-3 * 86_400)), remediator: .init(version: "171", modified: now), now: now)
            try expect(fresh.status == .good && fresh.value.contains("5377") && fresh.value.contains("171"), "fresh definitions")
            let snapshot = SecurityReader.read()
            try expect(snapshot.checks.count >= 9, "live read returned \(snapshot.checks.count) checks")
            let summary = snapshot.checks.map { "\($0.id)=\($0.status.rawValue)" }.joined(separator: ",")
            let network = SecurityReader.readNetwork()
            try expect(network.error == nil, network.error ?? "")
            try expect(network.listeners.count + network.connections.count > 0, "lsof returned no sockets for this user")
            return "\(summary); \(network.listeners.count) listeners, \(network.connections.count) connections"
        }

        runner.test("security check-up summary names the items that need attention") {
            let previous = L10n.languageCode
            defer { L10n.languageCode = previous }
            L10n.languageCode = "en"
            var attentionChecks: [SecurityCheck] = [
                SecurityReader.firewallCheck(.init(isOn: false, blocksAll: false)),
                SecurityReader.fileVaultCheck(.on)
            ]
            attentionChecks.append(contentsOf: SecurityReader.updateChecks(
                softwareUpdate: ["CriticalUpdateInstall": false],
                commerce: nil
            ))
            attentionChecks.append(SecurityReader.gatekeeperCheck(nil))
            let snapshot = SecuritySnapshot(
                checks: attentionChecks,
                firewallApps: [],
                listeners: [],
                connections: [],
                sharingPorts: [],
                readAt: Date(),
                networkReadAt: Date(),
                notes: []
            )
            try expect(snapshot.attentionCount == 2, "attention count was \(snapshot.attentionCount)")
            try expect(snapshot.attentionSummary == "2 security items need attention", "summary was \(snapshot.attentionSummary)")
            try expect(snapshot.attentionDetail == "Firewall · Automatic security updates", "detail was \(snapshot.attentionDetail)")
            try expect(snapshot.unknownCount == 1, "unknown check was not counted")
            try expect(snapshot.checkupState == .attention, "attention should outrank an unreadable check")
            try expect(snapshot.checkupSummary == "2 security items need attention", "check-up summary was \(snapshot.checkupSummary)")
            try expect(snapshot.checkupDetail.hasSuffix("1 security check could not be read"), "unreadable check was hidden in the detail")

            let one = SecuritySnapshot(
                checks: [SecurityReader.fileVaultCheck(.off)],
                firewallApps: [],
                listeners: [],
                connections: [],
                sharingPorts: [],
                readAt: Date(),
                networkReadAt: Date(),
                notes: []
            )
            try expect(one.attentionSummary == "1 security item needs attention", "single summary was \(one.attentionSummary)")
            try expect(one.checkupSummary == "1 security item needs attention", "single check-up summary was \(one.checkupSummary)")

            let clear = SecuritySnapshot(
                checks: [
                    SecurityReader.firewallCheck(.init(isOn: true, blocksAll: false)),
                    SecurityReader.fileVaultCheck(.on)
                ],
                firewallApps: [],
                listeners: [],
                connections: [],
                sharingPorts: [],
                readAt: Date(),
                networkReadAt: Date(),
                notes: []
            )
            try expect(clear.attentionCount == 0, "clear state reported attention")
            try expect(clear.attentionSummary == "All protections on", "clear summary was \(clear.attentionSummary)")
            try expect(clear.checkupState == .clear && clear.checkupSummary == "All protections on", "clear check-up summary was \(clear.checkupSummary)")

            let partial = SecuritySnapshot(
                checks: [SecurityReader.firewallCheck(nil), SecurityReader.fileVaultCheck(.on)],
                firewallApps: [],
                listeners: [],
                connections: [],
                sharingPorts: [],
                readAt: Date(),
                networkReadAt: Date(),
                notes: []
            )
            try expect(partial.attentionCount == 0 && partial.unknownCount == 1, "unreadable snapshot counts were wrong")
            try expect(partial.checkupState == .unreadable, "unreadable snapshot did not get the degraded state")
            try expect(partial.checkupSummary == "1 security check could not be read", "unreadable snapshot claimed \(partial.checkupSummary)")
            try expect(partial.checkupDetail == "Firewall", "unreadable detail was \(partial.checkupDetail)")
            try expect(SecurityReader.sharingCheck([], openPorts: [], networkUnreadable: true).status == .unknown, "unreadable socket table reported sharing as good")

            L10n.languageCode = "nl"
            try expect(snapshot.attentionSummary == "2 beveiligingen vragen aandacht", "Dutch summary was \(snapshot.attentionSummary)")
            try expect(one.attentionSummary == "1 beveiliging vraagt aandacht", "Dutch single summary was \(one.attentionSummary)")
            try expect(partial.checkupSummary == "1 beveiligingscontrole kon niet worden gelezen", "Dutch unreadable summary was \(partial.checkupSummary)")

            let cancelledRead = SecurityReader.read(progress: nil, cancelled: { true })
            try expect(cancelledRead == nil, "cancelled security read returned a partial snapshot")
            return "attention names, all-clear, unreadable checks and cancellation verified"
        }

        runner.test("security refresh cancellation clears the busy state and discards late work") {
            let state = runOnMainActor { () -> (wasReading: Bool, isReading: Bool, hasSnapshot: Bool, phaseCancelled: Bool) in
                let model = SecurityModel()
                let task = model.beginRefresh()
                let wasReading = model.isReading
                model.cancelRefresh()
                await task.value
                return (wasReading, model.isReading, model.snapshot != nil, model.phase == L("Scan cancelled"))
            }
            try expect(state.wasReading, "refresh did not mark the model as reading")
            try expect(!state.isReading, "cancelled refresh left the model busy")
            try expect(!state.hasSnapshot, "cancelled refresh applied a partial snapshot")
            try expect(state.phaseCancelled, "cancelled refresh did not update its phase")

            // Cancelling after a checkpoint must stop the system-tool probes
            // instead of silently running through their full timeouts.
            let flag = CancelFlag()
            let started = Date()
            let duringProbes = SecurityReader.read(
                progress: { _, _ in flag.cancel() },
                cancelled: { flag.isCancelled }
            )
            try expect(duringProbes == nil, "cancelled read returned a partial snapshot")
            try expect(Date().timeIntervalSince(started) < 2, "cancellation did not stop the system probes promptly")
            try expect(SecurityReader.readNetwork(cancelled: { true }).error != nil, "cancelled socket read was reported as success")
            try expect(SecurityReader.probeSharingPorts(cancelled: { true }).isEmpty, "cancelled sharing probe contacted ports")
            return "busy state cleared and late result discarded"
        }

        runner.test("security views re-read a cached check-up when it is stale") {
            let states = runOnMainActor { () -> (initial: Bool, fresh: Bool, stale: Bool) in
                let model = SecurityModel()
                let initial = model.needsRefresh()
                let base = SecuritySnapshot(
                    checks: [],
                    firewallApps: [],
                    listeners: [],
                    connections: [],
                    sharingPorts: [],
                    readAt: Date(),
                    networkReadAt: Date(),
                    notes: []
                )
                model.snapshot = base
                let fresh = model.needsRefresh()
                var old = base
                old.readAt = Date().addingTimeInterval(-(SecurityModel.automaticRefreshInterval + 1))
                model.snapshot = old
                let stale = model.needsRefresh()
                return (initial, fresh, stale)
            }
            try expect(states.initial, "Overview should read when there is no cached result")
            try expect(!states.fresh, "Overview re-read a fresh cached result")
            try expect(states.stale, "Overview kept presenting a stale cached result as current")
            return "missing, fresh and stale cached check-ups handled"
        }

        runner.test("history persists and reports outcomes") {
            let historyURL = paths.home.appendingPathComponent("Library/Application Support/Purr/test-history.json")
            try? FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try MainActor.assumeIsolated {
                let store = HistoryStore(fileURL: historyURL)
                let outcome = OperationOutcome(title: "Test", message: "Test", results: [ItemResult(path: "/tmp/x", name: "x", category: .cache, success: true, bytes: 10)], bytes: 10)
                let originalLanguage = L10n.languageCode
                defer { L10n.languageCode = originalLanguage }
                L10n.apply(language: .dutch)
                store.record(module: .disk, actionKey: "Move to Trash", outcome: outcome)
                let reloaded = HistoryStore(fileURL: historyURL)
                try expect(reloaded.events.count == 1, "history did not persist")
                guard var event = reloaded.events.first else { throw TestFailure.failed("missing history event") }
                try expect(event.bytes == 10, "history bytes wrong")
                try expect(event.action == "Move to Trash" && event.outcome == "Completed", "history stored translated labels")
                try expect(event.displayAction == "Naar prullenmand" && event.displayOutcome == "Voltooid", "Dutch history labels wrong")
                event.action = "Apps verwijderen"
                event.outcome = "Sommige items konden niet worden verwijderd"
                store.record(event)
                L10n.apply(language: .english)
                let legacy = HistoryStore(fileURL: historyURL).events.first { $0.action == "Apps verwijderen" }
                try expect(legacy?.displayAction == "Remove apps" && legacy?.displayOutcome == "Some items could not be removed", "legacy history did not follow language")
                event.action = "Custom operation"
                try expect(event.displayAction == event.action, "unknown history label was lost")
            }
            return "persisted"
        }


        runner.test("update feed signature is verified before offering a version") {
            let key = Curve25519.Signing.PrivateKey()
            let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
            let feedURL = "https://updates.example.test/feed.json"
            let version = "9.9.9"
            let payload = "\(version)||\(feedURL)|"
            let signature = try key.signature(for: Data(payload.utf8)).base64EncodedString()
            let feed: [String: Any] = ["version": version, "url": feedURL, "signature": signature]
            MockUpdateProtocol.payload = try JSONSerialization.data(withJSONObject: feed)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [MockUpdateProtocol.self]
            let session = URLSession(configuration: configuration)
            let result = runAsync { await UpdateChecker.check(feedURL: feedURL, publicKeyBase64: publicKey, session: session) }
            if case .available(let offered) = result {
                try expect(offered.version == version, "wrong version offered")
            } else {
                throw TestFailure.failed("valid signed feed was not accepted: \(result)")
            }
            let badPayload: [String: Any] = ["version": version, "url": feedURL, "signature": Data("bad".utf8).base64EncodedString()]
            MockUpdateProtocol.payload = try JSONSerialization.data(withJSONObject: badPayload)
            let bad = runAsync { await UpdateChecker.check(feedURL: feedURL, publicKeyBase64: publicKey, session: session) }
            if case .invalidSignature = bad {
                // expected
            } else {
                throw TestFailure.failed("invalid signature was accepted: \(bad)")
            }
            let bare = UpdateChecker.cacheBustedURL(from: URL(string: "https://github.com/Stijnus/purr/releases/latest/download/feed.json")!, timestamp: 1_700_000_000)
            try expect(bare.absoluteString == "https://github.com/Stijnus/purr/releases/latest/download/feed.json?_ts=1700000000", "bare cache-bust URL wrong: \(bare)")
            let withQuery = UpdateChecker.cacheBustedURL(from: URL(string: "https://example.test/feed.json?channel=stable&_ts=1")!, timestamp: 42)
            try expect(withQuery.absoluteString == "https://example.test/feed.json?channel=stable&_ts=42", "query cache-bust URL wrong: \(withQuery)")
            return "signed accepted, tampered rejected, cache-busting verified"
        }

        runner.test("startup update checks default on and run once per launch") {
            let previousLanguage = L10n.languageCode
            defer { L10n.languageCode = previousLanguage }
            try MainActor.assumeIsolated {
                let settings = AppSettings()
                try expect(settings.autoCheckUpdates, "startup update checks should default on")
                try expect(UpdateChecker.isConfigured(feedURL: settings.feedURL, publicKeyBase64: settings.publicKey), "bundled signed release feed is not configured")
            }

            let feedURL = "https://updates.example.test/feed.json"
            let key = "test-public-key"
            try expect(UpdateChecker.shouldAutoCheck(
                isEnabled: true, feedURL: feedURL, publicKeyBase64: key, alreadyCheckedThisLaunch: false
            ), "configured startup check was skipped")
            try expect(!UpdateChecker.shouldAutoCheck(
                isEnabled: true, feedURL: feedURL, publicKeyBase64: key, alreadyCheckedThisLaunch: true
            ), "startup check ran twice in one launch")
            try expect(!UpdateChecker.shouldAutoCheck(
                isEnabled: false, feedURL: feedURL, publicKeyBase64: key, alreadyCheckedThisLaunch: false
            ), "disabled startup check ran")
            try expect(!UpdateChecker.shouldAutoCheck(
                isEnabled: true, feedURL: "", publicKeyBase64: key, alreadyCheckedThisLaunch: false
            ), "missing feed URL was treated as configured")
            try expect(!UpdateChecker.shouldAutoCheck(
                isEnabled: true, feedURL: feedURL, publicKeyBase64: "  ", alreadyCheckedThisLaunch: false
            ), "missing public key was treated as configured")
            try expect(!UpdateChecker.shouldAutoCheck(
                isEnabled: true, feedURL: "not a url", publicKeyBase64: key, alreadyCheckedThisLaunch: false
            ), "invalid feed URL was treated as configured")

            try MainActor.assumeIsolated {
                let settings = AppSettings(memoryDefaults: ["purr.autoCheckUpdates": false])
                try expect(!settings.autoCheckUpdates, "explicit startup-check opt-out was not preserved")
            }
            return "default on, configured-only, once per launch, opt-out preserved"
        }

        runner.test("legacy self-test preference artifacts are cleaned safely") {
            let fm = FileManager.default
            try fm.createDirectory(at: AppPaths.preferences, withIntermediateDirectories: true)
            let emptyArtifact = AppPaths.preferences.appendingPathComponent("purr.startup-update.\(UUID().uuidString).plist")
            let migrationArtifact = AppPaths.preferences.appendingPathComponent("purr.migration.\(UUID().uuidString).plist")
            let nonEmptyArtifact = AppPaths.preferences.appendingPathComponent("purr.startup-update.\(UUID().uuidString).plist")
            let nonUUID = AppPaths.preferences.appendingPathComponent("purr.startup-update.keep.plist")
            let ordinary = AppPaths.preferences.appendingPathComponent("com.example.unrelated.plist")
            let emptyData = try PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .binary, options: 0)
            let nonEmptyData = try PropertyListSerialization.data(fromPropertyList: ["x": true] as [String: Any], format: .binary, options: 0)
            try emptyData.write(to: emptyArtifact)
            try emptyData.write(to: migrationArtifact)
            try nonEmptyData.write(to: nonEmptyArtifact)
            try emptyData.write(to: nonUUID)
            try emptyData.write(to: ordinary)
            defer {
                for url in [emptyArtifact, migrationArtifact, nonEmptyArtifact, nonUUID, ordinary] {
                    try? fm.removeItem(at: url)
                }
            }
            AppPaths.cleanUpLegacySelfTestPreferences()
            try expect(!fm.fileExists(atPath: emptyArtifact.path), "empty legacy self-test artifact was not removed")
            try expect(!fm.fileExists(atPath: migrationArtifact.path), "migration self-test artifact was not removed")
            try expect(fm.fileExists(atPath: nonEmptyArtifact.path), "non-empty preference was removed")
            try expect(fm.fileExists(atPath: nonUUID.path), "non-UUID preference was removed")
            try expect(fm.fileExists(atPath: ordinary.path), "unrelated preference was removed")
            return "empty UUID self-test artifacts removed; other preferences preserved"
        }

        runner.test("app updater parses an appcast and orders versions") {
            try expect(VersionOrder.isNewer("1.10.2", than: "1.9.9"), "numeric version order")
            try expect(VersionOrder.isNewer("2.0", than: "2.0-beta"), "release sorts after beta")
            try expect(VersionOrder.compare("1.0", "1.0.0") == .orderedSame, "missing component should compare as zero")
            let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel>
                <title>Fixture</title>
                <item>
                  <title>Version 2.0.1</title>
                  <sparkle:shortVersionString>2.0.1</sparkle:shortVersionString>
                  <sparkle:version>201</sparkle:version>
                  <pubDate>Wed, 02 Oct 2024 13:00:00 +0000</pubDate>
                  <description><![CDATA[<p>Fixes &amp; improvements.</p>]]></description>
                  <enclosure url="https://example.test/UpdaterTest.zip" length="1234567" type="application/octet-stream"/>
                </item>
              </channel>
            </rss>
            """
            let entries = try UpdaterScanner.parseAppcast(Data(xml.utf8))
            try expect(entries.count == 1, "appcast item count")
            let entry = entries[0]
            try expect(entry.shortVersion == "2.0.1", "short version")
            try expect(entry.buildVersion == "201", "build version")
            try expect(entry.downloadURL?.absoluteString == "https://example.test/UpdaterTest.zip", "download URL")
            try expect(entry.updateSize == 1_234_567, "update size")
            try expect(entry.releaseNotes?.contains("Fixes & improvements") == true, "release notes")
            try expect(entry.releaseDate != nil, "release date")
            let listNotes = plainText("<ul><li>Faster scans</li><li>Fixes a crash</li></ul><h2>Other</h2><div>Notes</div>")
            try expect(listNotes == "• Faster scans\n• Fixes a crash\nOther\nNotes", "list notes ran together: \(listNotes)")
            return "versions and appcast parsed"
        }

        runner.test("app updater finds Sparkle, App Store and Apple apps") {
            let apps = home.appendingPathComponent("Applications", isDirectory: true)
            try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
            let feed = home.appendingPathComponent("updater-feed.xml")
            let feedXML = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel><item>
                <sparkle:shortVersionString>2.0.1</sparkle:shortVersionString>
                <sparkle:version>201</sparkle:version>
                <description>New things</description>
                <enclosure url="https://example.test/UpdaterTest.zip" length="4000" type="application/octet-stream"/>
              </item></channel>
            </rss>
            """
            try Data(feedXML.utf8).write(to: feed)

            func makeApp(_ name: String, bundleID: String, version: String, build: String = "100", feedURL: String?, mas: Bool = false) throws -> URL {
                let contents = apps.appendingPathComponent("\(name).app/Contents", isDirectory: true)
                try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
                try Data("x".utf8).write(to: contents.appendingPathComponent("MacOS/\(name)"))
                var info: [String: Any] = [
                    "CFBundleIdentifier": bundleID,
                    "CFBundleName": name,
                    "CFBundleShortVersionString": version,
                    "CFBundleVersion": build,
                    "CFBundlePackageType": "APPL"
                ]
                if let feedURL { info["SUFeedURL"] = feedURL }
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
                if mas {
                    let receipt = contents.appendingPathComponent("_MASReceipt/receipt")
                    try FileManager.default.createDirectory(at: receipt.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data("receipt".utf8).write(to: receipt)
                }
                return contents.deletingLastPathComponent()
            }

            let sparkleApp = try makeApp("UpdaterTest", bundleID: "com.test.updater", version: "1.0", feedURL: feed.absoluteString)
            _ = try makeApp("StoreTest", bundleID: "com.test.store", version: "3.0", feedURL: nil, mas: true)
            _ = try makeApp("AppleTest", bundleID: "com.apple.test", version: "1.0", feedURL: nil)
            _ = try makeApp("AppleStoreTest", bundleID: "com.apple.storetest", version: "16.0", feedURL: nil, mas: true)
            let selfUpdating = try makeApp("SelfUpdating", bundleID: "com.test.selfupdating", version: "1.0", feedURL: nil)
            try FileManager.default.createDirectory(at: selfUpdating.appendingPathComponent("Contents/Frameworks/Sparkle.framework"), withIntermediateDirectories: true)
            _ = try makeApp("BrokenFeed", bundleID: "com.test.broken", version: "1.0", feedURL: home.appendingPathComponent("missing-feed.xml").absoluteString)

            let result = runAsync {
                await UpdaterScanner.scan(extraFolders: [], ignoreList: [], progress: { _ in }, cancelled: { false })
            }
            let sparkle = result.records.first { $0.bundleID == "com.test.updater" }
            try expect(sparkle?.status == .available, "Sparkle update missing")
            try expect(sparkle?.latestVersion == "2.0.1", "latest version wrong")
            try expect(sparkle?.actionURL?.absoluteString == "https://example.test/UpdaterTest.zip", "action URL wrong")
            let store = result.records.first { $0.bundleID == "com.test.store" }
            try expect(store?.status == .appStore, "App Store app not identified")
            try expect(store?.actionURL?.scheme == "macappstore", "App Store route wrong")
            let apple = result.records.first { $0.bundleID == "com.apple.test" }
            try expect(apple?.status == .appleSoftwareUpdate, "Apple app not identified")
            try expect(apple?.actionURL?.scheme == "x-apple.systempreferences", "Software Update route wrong")
            let appleStore = result.records.first { $0.bundleID == "com.apple.storetest" }
            try expect(appleStore?.status == .appStore, "Apple app from the App Store sent to Software Update")
            try expect(appleStore?.actionURL?.scheme == "macappstore", "Apple App Store app route wrong")
            let updatesItself = result.records.first { $0.bundleID == "com.test.selfupdating" }
            try expect(updatesItself?.status == .noChannel, "app without a published feed was checked")
            try expect(updatesItself?.errorMessage?.contains("updates itself") == true,
                       "self-updating app not explained: \(updatesItself?.errorMessage ?? "no message")")
            let broken = result.records.first { $0.bundleID == "com.test.broken" }
            try expect(broken?.status == .failed, "broken feed not reported")

            try MainActor.assumeIsolated {
                let previousLanguage = L10n.languageCode
                defer { L10n.languageCode = previousLanguage }
                let model = UpdaterModel(settings: AppSettings(), ignoreList: IgnoreListStore(), history: HistoryStore())
                model.records = result.records
                let available = model.availableRecords
                guard let first = available.first else {
                    throw TestFailure.failed("no available updater fixture for selection")
                }
                let query = first.source.title
                let matching = model.matchingAvailableRecords(query: query)
                try expect(Set(matching.map(\.id)) == Set(available.map(\.id)),
                           "source-title query did not match every available fixture")
                model.selectAll(query: query)
                try expect(model.selectedIDs == Set(matching.map(\.id)), "updater Select All skipped filtered rows")
                model.deselectVisible(query: query)
                try expect(model.selectedIDs.isEmpty, "updater Deselect All left filtered rows selected")
                model.selectAll(query: query)
                model.beginReview()
                try expect(model.showReview && model.allReviewSelected, "updater review did not start fully selected")
                model.toggleReview(first)
                try expect(!model.allReviewSelected, "updater review still reported all selected after a toggle")
                model.deselectAllReview()
                try expect(model.reviewIDs.isEmpty && !model.allReviewSelected, "updater review Deselect All failed")
                model.selectAllReview()
                try expect(model.allReviewSelected, "updater review Select All failed")
            }

            // Same shortVersion (2.0.1) with older build (100 < 201) should offer a build update.
            _ = try makeApp("UpdaterTest", bundleID: "com.test.updater", version: "2.0.1", build: "100", feedURL: feed.absoluteString)
            let buildOnly = runAsync {
                await UpdaterScanner.scan(extraFolders: [], ignoreList: [], progress: { _ in }, cancelled: { false })
            }
            let buildRecord = buildOnly.records.first { $0.bundleID == "com.test.updater" }
            try expect(buildRecord?.status == .available, "build-number-only update was missed")
            try expect(buildRecord?.versionComparison == "2.0.1 (100) → 2.0.1 (201)", "build comparison formatting wrong: \(buildRecord?.versionComparison ?? "nil")")

            // Matching both shortVersion and build reports up-to-date.
            _ = try makeApp("UpdaterTest", bundleID: "com.test.updater", version: "2.0.1", build: "201", feedURL: feed.absoluteString)
            let rechecked = runAsync {
                await UpdaterScanner.scan(extraFolders: [], ignoreList: [], progress: { _ in }, cancelled: { false })
            }
            try expect(rechecked.records.first { $0.bundleID == "com.test.updater" }?.status == .upToDate, "recheck used stale bundle metadata")
            let ignored = runAsync {
                await UpdaterScanner.scan(extraFolders: [], ignoreList: [sparkleApp.path], progress: { _ in }, cancelled: { false })
            }
            try expect(!ignored.records.contains { $0.bundleID == "com.test.updater" }, "ignored app was checked")
            let cancelled = runAsync {
                await UpdaterScanner.scan(extraFolders: [], ignoreList: [], progress: { _ in }, cancelled: { true })
            }
            try expect(cancelled.records.isEmpty, "cancelled updater scan returned results")
            return "Sparkle, App Store, Apple, self-updating, ignored and cancelled apps"
        }

        runner.test("Homebrew scanner parses installed info, outdated packages, search output and deduplicates counts") {
            try expect(HomebrewScanner.parseBrewVersion("Homebrew 7.0.22\nHomebrew/homebrew-core") == "7.0.22", "brew version parse failed")
            try expect(HomebrewScanner.isValidPackageToken("jq"), "valid formula rejected")
            try expect(HomebrewScanner.isValidPackageToken("python@3.13"), "versioned formula rejected")
            try expect(HomebrewScanner.isValidPackageToken("user/tap/my-tool"), "tap formula rejected")
            try expect(!HomebrewScanner.isValidPackageToken("--force"), "flag token accepted")
            try expect(!HomebrewScanner.isValidPackageToken("jq; rm -rf /"), "shell metachar token accepted")

            let installedJSON = """
            {
              "formulae": [
                {
                  "name": "git",
                  "full_name": "git",
                  "tap": "homebrew/core",
                  "desc": "Distributed revision control system",
                  "homepage": "https://git-scm.com",
                  "versions": { "stable": "2.98.0" },
                  "installed": [{ "version": "2.56.1", "installed_on_request": true, "time": 1793440421 }],
                  "outdated": true,
                  "pinned": false,
                  "deprecated": false,
                  "disabled": false,
                  "dependencies": ["gettext", "pcre2"],
                  "caveats": "Sample caveat"
                },
                {
                  "name": "pcre2",
                  "full_name": "pcre2",
                  "tap": "homebrew/core",
                  "desc": "Perl compatible regular expressions library",
                  "versions": { "stable": "10.45" },
                  "installed": [{ "version": "10.44", "installed_on_request": false }],
                  "outdated": true,
                  "pinned": true
                }
              ],
              "casks": [
                {
                  "token": "raycast",
                  "full_token": "raycast",
                  "tap": "homebrew/cask",
                  "name": ["Raycast"],
                  "desc": "Control your tools with a few keystrokes",
                  "homepage": "https://raycast.com/",
                  "version": "1.90.0,123",
                  "installed": "1.89.0,120",
                  "outdated": false,
                  "auto_updates": true
                }
              ]
            }
            """
            let parsed = HomebrewScanner.parseInstalledInfoJSON(Data(installedJSON.utf8))
            try expect(parsed.count == 3, "expected 3 parsed packages, got \(parsed.count)")
            let gitPkg = parsed.first { $0.id == "formula:git" }
            try expect(gitPkg?.isOutdated == true && gitPkg?.installedOnRequest == true && gitPkg?.dependencies.count == 2, "git formula metadata wrong")
            try expect(gitPkg?.versionDisplay == "2.56.1 → 2.98.0", "git version display wrong")
            let pcrePkg = parsed.first { $0.id == "formula:pcre2" }
            try expect(pcrePkg?.isPinned == true && pcrePkg?.installedOnRequest == false, "pcre2 pin/dep flags wrong")

            let outdatedJSON = """
            {
              "formulae": [
                { "name": "git", "installed_versions": ["2.56.1"], "current_version": "2.98.0", "pinned": false },
                { "name": "pcre2", "installed_versions": ["10.44"], "current_version": "10.45", "pinned": true }
              ],
              "casks": [
                { "name": "raycast", "installed_versions": ["1.89.0"], "current_version": "1.90.0,123" }
              ]
            }
            """
            let outdatedMap = HomebrewScanner.parseOutdatedJSON(Data(outdatedJSON.utf8))
            let merged = HomebrewScanner.mergeOutdated(packages: parsed, outdated: outdatedMap)
            let raycast = merged.first { $0.id == "cask:raycast" }
            try expect(raycast?.isOutdated == true && raycast?.latestVersion == "1.90.0", "greedy cask merge failed")
            let mergedPcre = merged.first { $0.id == "formula:pcre2" }
            try expect(mergedPcre?.isOutdated == false && mergedPcre?.isPinned == true, "pinned formula should not be marked outdated")

            let searchNames = HomebrewScanner.parseSearchOutput("==> Formulae\njq\ngojq\nWarning: ignore me\njq\n")
            try expect(searchNames == ["jq", "gojq"], "search output parse failed: \(searchNames)")

            try MainActor.assumeIsolated {
                let model = UpdaterModel(settings: AppSettings(), ignoreList: IgnoreListStore(), history: HistoryStore())
                model.records = [
                    AppUpdateRecord(
                        bundleURL: URL(fileURLWithPath: "/Applications/Raycast.app"),
                        appName: "Raycast",
                        bundleID: "com.raycast.macos",
                        currentVersion: "1.89.0",
                        currentBuild: "120",
                        latestVersion: "1.90.0",
                        status: .available,
                        source: .homebrew,
                        homebrewCaskToken: "raycast"
                    )
                ]
                model.homebrewSnapshot = HomebrewSnapshot(
                    brewPath: "/opt/homebrew/bin/brew",
                    brewVersion: "7.0.22",
                    brewPrefix: "/opt/homebrew",
                    packages: merged,
                    scannedAt: Date()
                )
                // Raycast cask is already in availableRecords, so total should be 1 (Raycast) + 1 (git) = 2.
                try expect(model.totalActionableUpdatesCount == 2, "expected deduplicated count 2, got \(model.totalActionableUpdatesCount)")
                model.selectAllBrew()
                try expect(model.selectedBrewIDs == Set(["formula:git", "cask:raycast"]), "brew selectAll wrong")
                model.deselectAllBrew()
                try expect(model.selectedBrewIDs.isEmpty, "brew deselectAll failed")
            }

            // Leading non-JSON Homebrew banner lines should not break JSON parsing.
            let bannerOutdated = """
            ==> Downloading Homebrew API data
            ✔︎ JSON API packages.arm64_golden_gate.jws.json
            {
              "formulae": [],
              "casks": [
                { "name": "deepseek-harness", "installed_versions": ["0.3.0-rc.5"], "current_version": "0.4.0-rc.1", "pinned": false },
                { "name": "pinned-app", "installed_versions": ["1.0.0"], "current_version": "2.0.0", "pinned": true }
              ]
            }
            """
            let parsedBanner = HomebrewScanner.parseOutdatedJSON(Data(bannerOutdated.utf8))
            try expect(parsedBanner["cask:deepseek-harness"]?.currentVersion == "0.4.0-rc.1", "banner-prefixed cask JSON parse failed")
            try expect(parsedBanner["cask:pinned-app"]?.pinned == true, "pinned cask flag lost in HomebrewScanner")
            let updaterBanner = UpdaterScanner.parseHomebrewOutdatedJSON(Data(bannerOutdated.utf8))
            try expect(updaterBanner["deepseek-harness"]?.pinned == false, "updater outdated parse failed on banner JSON")
            try expect(updaterBanner["pinned-app"]?.pinned == true, "pinned cask flag lost in UpdaterScanner")
            try expect(VersionOrder.compare("0.4.0-rc.1", "0.3.0-rc.5") == .orderedDescending, "rc version ordering wrong")
            try expect(VersionOrder.compare("0.4.0", "0.4.0-rc.1") == .orderedDescending, "stable vs rc ordering wrong")
            try expect(HomebrewScanner.upgradeOutputSkipped(ProcessResult(status: 0, stdout: "Warning: Not upgrading deepseek-harness", stderr: "", timedOut: false)), "upgradeOutputSkipped missed Not upgrading")
            try expect(!HomebrewScanner.upgradeOutputSkipped(ProcessResult(status: 0, stdout: "==> Upgrading deepseek-harness\n==> Pouring...", stderr: "", timedOut: false)), "upgradeOutputSkipped false positive")
            let sslErr = """
            ==> Fetching downloads for: deepseek-harness
            ✘ Cask deepseek-harness (0.4.0-rc.1)
            Error: Download failed on Cask 'deepseek-harness' with message: Download failed: https://download.deepseek.com/dsh-desk/bin/mac-arm64/stable/deepseek-harness-0.4.0-rc.1-mac-arm64.zip
            curl: (60) SSL: no alternative certificate subject name matches target hostname 'download.deepseek.com'
            """
            let summary = HomebrewScanner.summarizeOutput(ProcessResult(status: 1, stdout: "", stderr: sslErr, timedOut: false), fallback: "fallback")
            try expect(summary.contains("curl: (60) SSL:"), "summarizeOutput dropped curl SSL root cause: \(summary)")

            let caskMetaJSON = """
            {
              "casks": [
                { "token": "deepseek-harness", "homepage": "https://www.deepseek.com/harness/", "auto_updates": true }
              ]
            }
            """
            let caskMeta = UpdaterScanner.parseHomebrewCaskMetadataJSON(Data(caskMetaJSON.utf8))
            try expect(caskMeta["deepseek-harness"]?.homepage?.absoluteString == "https://www.deepseek.com/harness/", "cask metadata homepage parse failed")
            try expect(caskMeta["deepseek-harness"]?.autoUpdates == true, "cask metadata autoUpdates parse failed")

            // GitHub Releases parser must NOT reject macOS "darwin" assets (which contain "win").
            let ghDarwinJSON = """
            {
              "tag_name": "v1.4.0",
              "html_url": "https://github.com/example/app/releases/tag/v1.4.0",
              "assets": [
                { "name": "MyApp-windows-x64.zip", "browser_download_url": "https://github.com/example/app/releases/download/v1.4.0/MyApp-windows-x64.zip", "size": 100 },
                { "name": "MyApp-darwin-arm64.dmg", "browser_download_url": "https://github.com/example/app/releases/download/v1.4.0/MyApp-darwin-arm64.dmg", "size": 200 },
                { "name": "MyApp-linux-x64.zip", "browser_download_url": "https://github.com/example/app/releases/download/v1.4.0/MyApp-linux-x64.zip", "size": 300 }
              ]
            }
            """
            let ghInfo = UpdaterScanner.parseGitHubReleaseJSON(Data(ghDarwinJSON.utf8))
            try expect(ghInfo?.downloadURL?.lastPathComponent == "MyApp-darwin-arm64.dmg", "GitHub parser wrongly rejected darwin asset: \(ghInfo?.downloadURL?.absoluteString ?? "nil")")

            // CLI tool parsers & deduplication checks
            try expect(CLIToolScanner.parseVersionOutput("codex-cli 0.180.0") == "0.180.0", "codex version parse failed")
            try expect(CLIToolScanner.parseVersionOutput("2.1.358 (Claude Code)") == "2.1.358", "claude version parse failed")
            try expect(CLIToolScanner.parseVersionOutput("1.19.5") == "1.19.5", "opencode version parse failed")
            try expect(CLIToolScanner.isManagedByPackageManager(resolvedPath: "/Users/me/.npm-global/lib/node_modules/@google/gemini-cli/bundle/gemini.js"), "npm path should be detected as managed")
            try expect(CLIToolScanner.isManagedByPackageManager(resolvedPath: "/opt/homebrew/Cellar/git/2.56.1/bin/git"), "brew cellar path should be detected as managed")
            try expect(!CLIToolScanner.isManagedByPackageManager(resolvedPath: "/Users/me/.local/share/claude/versions/2.1.358"), "standalone claude wrongly marked managed")
            try expect(CLIToolScanner.isValidPackageName("@google/gemini-cli"), "scoped npm package rejected")
            try expect(!CLIToolScanner.isValidPackageName("--global"), "flag rejected failed")

            let npmLS = """
            { "dependencies": { "@google/gemini-cli": { "version": "0.50.0" }, "vercel": { "version": "58.4.4" } } }
            """
            let parsedNPM = CLIToolScanner.parseNPMLSJSON(Data(npmLS.utf8))
            try expect(parsedNPM.count == 2 && parsedNPM[0].name == "@google/gemini-cli", "npm ls parse failed")

            let npmOut = """
            { "@google/gemini-cli": { "current": "0.50.0", "latest": "0.74.1" } }
            """
            let parsedOut = CLIToolScanner.parseNPMOutdatedJSON(Data(npmOut.utf8))
            try expect(parsedOut["@google/gemini-cli"] == "0.74.1", "npm outdated parse failed")

            let uvOut = """
            ruff v0.8.0
            - ruff
            black v24.10.0
            - black
            """
            let parsedUV = CLIToolScanner.parseUVToolList(uvOut)
            try expect(parsedUV.count == 2 && parsedUV[1].name == "ruff" && parsedUV[1].version == "0.8.0", "uv tool list parse failed")

            let pipxJSON = """
            { "venvs": { "httpie": { "metadata": { "main_package": { "package_version": "3.2.4" } } } } }
            """
            let parsedPipx = CLIToolScanner.parsePipxListJSON(Data(pipxJSON.utf8))
            try expect(parsedPipx.count == 1 && parsedPipx[0].name == "httpie" && parsedPipx[0].version == "3.2.4", "pipx list parse failed")

            try MainActor.assumeIsolated {
                let model = UpdaterModel(settings: AppSettings(), ignoreList: IgnoreListStore(), history: HistoryStore())
                model.cliToolsSnapshot = CLIToolsSnapshot(
                    tools: [
                        CLIToolRecord(
                            identifier: "claude",
                            name: "Claude Code",
                            source: .standalone,
                            currentVersion: "2.1.358",
                            latestVersion: nil,
                            executablePath: "/Users/me/.local/bin/claude",
                            description: nil,
                            isOutdated: false,
                            homepageURL: nil,
                            updateExecutable: "/Users/me/.local/bin/claude",
                            updateArguments: ["update"],
                            updateCommand: "claude update"
                        ),
                        CLIToolRecord(
                            identifier: "@google/gemini-cli",
                            name: "@google/gemini-cli",
                            source: .npm,
                            currentVersion: "0.50.0",
                            latestVersion: "0.74.1",
                            executablePath: "/opt/homebrew/bin/npm",
                            description: nil,
                            isOutdated: true,
                            homepageURL: nil,
                            updateExecutable: "/opt/homebrew/bin/npm",
                            updateArguments: ["install", "-g", "@google/gemini-cli@latest"],
                            updateCommand: "npm install -g @google/gemini-cli@latest"
                        )
                    ],
                    detectedManagers: [.standalone, .npm],
                    scannedAt: Date()
                )
                try expect(model.cliOutdatedCount == 1, "expected 1 outdated CLI tool")
                try expect(model.totalActionableUpdatesCount == 1, "expected total actionable count 1")
            }

            return "Homebrew & CLI tool parsers, merge, search, banner stripping, pinned casks, darwin GitHub assets and deduplication verified"
        }

        runner.test("Dutch and English interface strings resolve") {
            let previous = L10n.languageCode
            defer { L10n.languageCode = previous }
            L10n.languageCode = "en"
            try expect(Fmt.availableUpdates(1) == "1 update available" && Fmt.availableUpdates(2) == "2 updates available", "English update count wrong")
            try expect(L("Scan") == "Scan", "English Scan wrong")
            L10n.languageCode = "nl"
            try expect(L("Scan") == "Scannen", "Dutch Scan wrong")
            try expect(L("Disk Cleanup") == "Schijfopruiming", "Dutch Disk Cleanup wrong")
            try expect(L("Clearing this data will sign you out of websites.") == "Deze gegevens wissen logt je uit bij websites.", "Dutch sign-out warning missing")
            try expect(L("Clearing history removes the list of sites you visited. You stay signed in.") == "Geschiedenis wissen verwijdert de lijst met bezochte websites. Je blijft ingelogd.", "Dutch history note missing")
            try expect(L("Select All includes these candidates. Review each path before moving it to the Trash.").hasPrefix("Alles selecteren neemt deze kandidaten mee."), "Dutch leftover Select All note missing")
            try expect(L("Select all listed leftovers (⌘A)") == "Alle getoonde restanten selecteren (⌘A)", "Dutch leftover Select All help missing")
            try expect(L("Select all visible items (⌘A)") == "Alle zichtbare items selecteren (⌘A)", "Dutch list Select All help missing")
            try expect(L("Select all matching apps Purr can quit, including the frontmost app") == "Alle overeenkomende apps selecteren die Purr kan stoppen, inclusief de app op de voorgrond", "Dutch Optimize Select All help missing")
            try expect(Fmt.availableUpdates(1) == "1 update beschikbaar" && Fmt.availableUpdates(0) == "0 updates beschikbaar", "Dutch update count wrong")
            return "both languages resolve"
        }

        runner.test("network rates restart after resets, removal or a sampling gap") {
            let bytes: (received: UInt64, sent: UInt64) = (100, 200)
            try expect(HealthSampler.networkRates(current: bytes, previous: (80, 160), elapsed: 2) == (10, 20), "normal rates")
            try expect(HealthSampler.networkRates(current: bytes, previous: (120, 160), elapsed: 2) == (0, 0), "counter reset")
            try expect(HealthSampler.networkRates(current: bytes, previous: nil, elapsed: 2) == (0, 0), "interface reappeared")
            try expect(HealthSampler.networkRates(current: bytes, previous: (80, 160), elapsed: 300) == (0, 0), "sleep gap")
            return "network baselines verified"
        }

        runner.test("health parsers read counters, swap and pressure safely") {
            try expect(HealthSampler.parseByteValue("1.50G") == 1_500_000_000, "GB parse wrong")
            try expect(HealthSampler.parseByteValue("512M") == 512_000_000, "MB parse wrong")
            let swap = HealthSampler.parseSwap("total = 8192.00M  used = 1024.00M  free = 7168.00M")
            try expect(swap.total == 8_192_000_000 && swap.used == 1_024_000_000 && swap.free == 7_168_000_000, "swap parse wrong")
            try expect(HealthSampler.memoryPressureLevel(raw: 1) == .normal, "normal pressure wrong")
            try expect(HealthSampler.memoryPressureLevel(raw: 2) == .warning, "warning pressure wrong")
            try expect(HealthSampler.memoryPressureLevel(raw: 4) == .critical, "critical pressure wrong")
            try expect(HealthSampler.processStatus(2) == L("Running"), "process status wrong")
            try expect(HealthSampler.intFromIOReg("  |   \"CycleCount\" = 278", key: "CycleCount") == 278, "ioreg int wrong")
            let ioreg = "\"Statistics\" = {\"Bytes (Read)\"=100,\"Bytes (Write)\"=200} \"Statistics\" = {\"Bytes (Read)\"=50,\"Bytes (Write)\"=25}"
            try expect(HealthSampler.sumStatistic(in: ioreg, key: "Bytes (Read)") == 150, "read sum wrong")
            try expect(HealthSampler.sumStatistic(in: ioreg, key: "Bytes (Write)") == 225, "write sum wrong")
            return "parsers verified"
        }

        runner.test("free-memory Select All follows eligible apps and resets on open") {
            try MainActor.assumeIsolated {
                let previousLanguage = L10n.languageCode
                defer { L10n.languageCode = previousLanguage }
                let health = HealthModel(settings: AppSettings(), cleanupHistory: HistoryStore(), activity: HealthHistoryStore())
                var snapshot = HealthSnapshot()
                snapshot.applications = [
                    ProcessReading(pid: 100, name: "First", bundleID: "com.test.first", isApplication: true, memoryBytes: 300, canManage: true),
                    ProcessReading(pid: 101, name: "Second", bundleID: "com.test.second", isApplication: true, memoryBytes: 200, canManage: true),
                    ProcessReading(pid: 102, name: "Finder", bundleID: "com.apple.finder", isApplication: true, memoryBytes: 100, canManage: true),
                    ProcessReading(pid: 103, name: "Locked", bundleID: "com.test.locked", isApplication: true, memoryBytes: 400, canManage: false),
                    ProcessReading(pid: 104, name: "Purr", bundleID: "com.fettle.app", isApplication: true, memoryBytes: 500, canManage: false, isOwnProcess: true)
                ]
                health.snapshot = snapshot
                try expect(health.freeMemoryCandidates.map(\.pid) == [100, 101], "free-memory candidates include an ineligible app")
                health.showFreeMemory = false
                health.freeMemorySelectedPIDs = [100]
                health.showFreeMemory = true
                try expect(health.activeFreeMemorySelectedPIDs.isEmpty, "opening free-memory kept a stale selection")
                health.toggleFreeMemoryCandidate(snapshot.applications[2])
                try expect(health.activeFreeMemorySelectedPIDs.isEmpty, "Finder became selectable")
                health.toggleAllFreeMemoryCandidates()
                try expect(health.allFreeMemoryCandidatesSelected, "free-memory Select All failed")
                try expect(health.activeFreeMemorySelectedPIDs == [100, 101], "free-memory Select All picked the wrong rows")
                try expect(health.freeMemorySelectedBytes == 500, "free-memory selected bytes wrong")
                health.toggleFreeMemoryCandidate(snapshot.applications[0])
                try expect(!health.allFreeMemoryCandidatesSelected && health.activeFreeMemorySelectedPIDs == [101],
                           "free-memory row toggle did not clear all-selected state")
                health.toggleAllFreeMemoryCandidates()
                try expect(health.allFreeMemoryCandidatesSelected, "free-memory Select All did not restore a partial selection")
                health.toggleFreeMemoryCandidate(snapshot.applications[0])
                try expect(health.activeFreeMemorySelectedPIDs == [101] && !health.allFreeMemoryCandidatesSelected,
                           "free-memory row toggle did not leave one selected row")

                var pruned = snapshot
                pruned.applications.removeAll { $0.pid == 101 }
                health.snapshot = pruned
                health.pruneFreeMemorySelection()
                try expect(health.activeFreeMemorySelectedPIDs.isEmpty && !health.allFreeMemoryCandidatesSelected,
                           "free-memory selection was not pruned to current candidates")
                health.deselectAllFreeMemoryCandidates()
                try expect(health.freeMemorySelectedPIDs.isEmpty, "free-memory Deselect All left rows selected")
            }
            return "candidate eligibility, Select All, partial state, pruning and reset verified"
        }

        runner.test("health alerts cover memory, CPU, disk, Trash, drives and external volumes") {
            try MainActor.assumeIsolated {
                let settings = AppSettings()
                let previous = (
                    settings.memoryPressureAlert, settings.highCPUAlert, settings.highCPUThreshold,
                    settings.diskSpaceAlert, settings.diskSpaceThresholdGB,
                    settings.trashReminder, settings.trashThresholdMB,
                    settings.driveHealthAlert, settings.externalDriveAlert, settings.notificationsEnabled
                )
                defer {
                    settings.memoryPressureAlert = previous.0
                    settings.highCPUAlert = previous.1
                    settings.highCPUThreshold = previous.2
                    settings.diskSpaceAlert = previous.3
                    settings.diskSpaceThresholdGB = previous.4
                    settings.trashReminder = previous.5
                    settings.trashThresholdMB = previous.6
                    settings.driveHealthAlert = previous.7
                    settings.externalDriveAlert = previous.8
                    settings.notificationsEnabled = previous.9
                }
                settings.memoryPressureAlert = true
                settings.highCPUAlert = true
                settings.highCPUThreshold = 85
                settings.diskSpaceAlert = true
                settings.diskSpaceThresholdGB = 100
                settings.trashReminder = true
                settings.trashThresholdMB = 1
                settings.driveHealthAlert = true
                settings.externalDriveAlert = true
                settings.notificationsEnabled = false

                let historyURL = paths.home.appendingPathComponent("Library/Application Support/Purr/alert-history.json")
                let activityURL = paths.home.appendingPathComponent("Library/Application Support/Purr/alert-activity.json")
                let model = HealthModel(settings: settings, cleanupHistory: HistoryStore(fileURL: historyURL), activity: HealthHistoryStore(fileURL: activityURL))
                try expect(model.highestSeverity == nil, "unmeasured health reported a severity")
                model.trashBytes = 5_000_000_000

                var snapshot = HealthSnapshot()
                snapshot.cpu.usageFraction = 0.95
                snapshot.cpu.warmedUp = true
                snapshot.memory.pressure = .critical
                snapshot.memory.totalBytes = 16_000_000_000
                snapshot.memory.usedBytes = 14_000_000_000
                snapshot.drives = [DriveHealth(id: "disk9", model: "Test Drive", sizeBytes: 1_000_000_000, isInternal: false, isSolidState: true, smartStatus: "Failing", busProtocol: "USB", volumeIDs: ["v1"])]
                snapshot.volumes = [
                    VolumeHealth(id: "root", name: "Macintosh HD", mountPath: "/", device: "/dev/disk1s1", totalBytes: 100_000_000_000, availableBytes: 1_000_000_000, isInternal: true, isRemovable: false, isEjectable: false, isReadOnly: false, filesystem: "APFS", driveID: "disk1", smartStatus: "Verified", isSystemVolume: true),
                    VolumeHealth(id: "usb", name: "USB", mountPath: "/Volumes/USB", device: "/dev/disk9s1", totalBytes: 1_000_000_000, availableBytes: 500_000_000, isInternal: false, isRemovable: true, isEjectable: true, isReadOnly: false, filesystem: "ExFAT", driveID: "disk9", smartStatus: "Failing", isSystemVolume: false)
                ]
                for _ in 0..<3 { model.evaluateForTesting(snapshot) }
                let kinds = Set(model.activeAlerts.map(\.kind))
                try expect(kinds.contains(.memoryPressure), "memory pressure alert missing")
                try expect(kinds.contains(.highCPU), "CPU alert missing")
                try expect(kinds.contains(.lowDisk), "low disk alert missing")
                try expect(kinds.contains(.largeTrash), "Trash alert missing")
                try expect(kinds.contains(.externalDrive), "external drive alert missing")
                try expect(kinds.contains(.driveHealth), "drive health alert missing")
                try expect(model.highestSeverity == .critical, "critical severity not reported")
            }
            return "six alert kinds evaluated"
        }

        runner.test("activity history stores only numeric readings") {
            let url = paths.home.appendingPathComponent("Library/Application Support/Purr/health-history-test.json")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try MainActor.assumeIsolated {
                let store = HealthHistoryStore(fileURL: url)
                let sample = HealthHistorySample(
                    date: Date(),
                    cpuPercent: 12,
                    memoryUsedBytes: 1_000,
                    memoryTotalBytes: 2_000,
                    memoryPressure: .normal,
                    diskFreeBytes: 3_000,
                    diskTotalBytes: 4_000,
                    networkInBytesPerSecond: 5,
                    networkOutBytesPerSecond: 6,
                    batteryPercent: 77,
                    thermalState: L("Nominal")
                )
                store.append(sample)
                let reloaded = HealthHistoryStore(fileURL: url)
                try expect(reloaded.samples.count == 1, "activity history did not persist")
                try expect(reloaded.samples.first?.cpuPercent == 12, "activity CPU wrong")
                try expect(HealthTrendMetric.cpu.value(sample) == 12, "trend CPU wrong")
                try expect(HealthTrendMetric.disk.value(sample) == 0.000003, "trend disk wrong")
                reloaded.clear()
                try expect(HealthHistoryStore(fileURL: url).samples.isEmpty, "activity clear failed")
            }
            return "numeric history persisted and cleared"
        }

        runner.test("process actions refuse the wrong process") {
            let protected = ProcessReading(pid: 1, name: "launchd", path: "/sbin/launchd", canManage: false)
            try expect(!ProcessActions.stillMatches(protected), "protected process accepted")
            let own = ProcessReading(pid: getpid(), name: "Purr", path: nil, canManage: true)
            try expect(!ProcessActions.stillMatches(own), "own process accepted")
            try expect(ProcessActions.responsiveness(of: getpid()) == nil || ProcessActions.responsiveness(of: getpid()) == true, "responsiveness returned an impossible value")
            return "identity guards verified"
        }

        runner.test("permission failures are reported, not hidden") {
            let denied = paths.home.appendingPathComponent("Library/Logs/denied")
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: denied.path)
            var skipped: [SkippedItem] = []
            _ = DiskCleanupScanner.scanLogs(ignoreList: [], skipped: &skipped, cancelled: { false })
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: denied.path)
            try expect(skipped.contains { $0.unreadable == true && $0.path.hasSuffix("/denied") }, "permission denial not reported")
            var rescanned: [SkippedItem] = []
            _ = DiskCleanupScanner.scanLogs(ignoreList: [], skipped: &rescanned, cancelled: { false })
            try expect(!rescanned.contains { $0.path.hasSuffix("/denied") }, "permission failure persisted after access was restored")
            return "permission denial and recovery recorded"
        }

        runner.test("MacOSVersion, PowerReader and Sparkle appcast edge cases") {
            let currentOS = MacOSVersion.current
            try expect(currentOS.first?.isNumber == true, "MacOSVersion.current must be numeric regardless of locale, got \(currentOS)")
            try expect(MacOSVersion.isAtLeast("12.0"), "current macOS should satisfy 12.0")
            try expect(PowerReader.formatValue(key: "standbydelayhigh", value: "86400") == L("%d hours", 24), "standbydelayhigh seconds formatting wrong")
            try expect(PowerReader.formatValue(key: "highstandbythreshold", value: "50") == "50%", "highstandbythreshold percent formatting wrong")

            let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel>
                <item>
                  <sparkle:shortVersionString>2.0.0</sparkle:shortVersionString>
                  <sparkle:version>200</sparkle:version>
                  <enclosure url="https://example.test/App-2.0.0.zip" length="5000000" type="application/octet-stream"/>
                  <sparkle:deltas>
                    <enclosure url="https://example.test/App-2.0.0.delta" sparkle:deltaFrom="199" length="12000" type="application/octet-stream"/>
                  </sparkle:deltas>
                </item>
                <item>
                  <sparkle:channel>beta</sparkle:channel>
                  <sparkle:shortVersionString>3.0.0-beta</sparkle:shortVersionString>
                  <sparkle:version>300</sparkle:version>
                  <enclosure url="https://example.test/App-3.0.0-beta.zip" length="5000000" type="application/octet-stream"/>
                </item>
                <item>
                  <sparkle:shortVersionString>2.5.0</sparkle:shortVersionString>
                  <sparkle:version>250</sparkle:version>
                  <enclosure url="https://example.test/App-win.exe" sparkle:os="windows" length="5000000" type="application/octet-stream"/>
                </item>
              </channel>
            </rss>
            """
            let entries = try UpdaterScanner.parseAppcast(Data(xml.utf8))
            try expect(entries.count == 1, "beta channel and non-macOS enclosures should be excluded, got \(entries.count)")
            try expect(entries[0].downloadURL?.absoluteString == "https://example.test/App-2.0.0.zip", "delta enclosure overwrote main download URL")
            try expect(entries[0].updateSize == 5_000_000, "delta enclosure overwrote main update size")
            return "locale version, pmset seconds/percent and appcast deltas verified"
        }

        runner.test("file safety, symlink Trash, alias and parser regressions") {
            try expect(!FileSafety.canonicalPath("/nonexistent-purr-check").hasPrefix("//"), "canonicalPath produced double leading slash")
            try expect(!FileSafety.isAppleIdentifier("com.applebees.app"), "isAppleIdentifier matched non-Apple prefix")
            let scriptsPath = AppPaths.applicationScripts.appendingPathComponent("com.test.app")
            try expect(FileSafety.isPathAllowed(scriptsPath, scope: .uninstaller), "Application Scripts should be allowed for uninstaller")
            try expect(!FileSafety.isPathAllowed(URL(fileURLWithPath: "/Library/Preferences/foo.plist"), scope: .uninstaller, extraRoots: [URL(fileURLWithPath: "/Library/Preferences")]), "uninstaller allowed /Library")

            // Symlink in Trash can be emptied without touching its target.
            let target = paths.home.appendingPathComponent("Documents/trash-symlink-target.txt")
            try Data("safe".utf8).write(to: target)
            try? FileManager.default.createDirectory(at: AppPaths.trash, withIntermediateDirectories: true)
            let trashLink = AppPaths.trash.appendingPathComponent("dangling-or-live-link")
            try? FileManager.default.removeItem(at: trashLink)
            try FileManager.default.createSymbolicLink(at: trashLink, withDestinationURL: target)
            if let fp = FileSafety.fingerprint(of: trashLink) {
                let trashItem = ScanItem.make(url: trashLink, category: .trash, size: fp.size, fingerprint: fp, location: "~/.Trash", scope: .trash)
                let outcome = FileSafety.emptyTrash([trashItem])
                try expect(outcome.successCount == 1, "emptyTrash refused symlink in Trash")
                try expect(!FileSafety.existsIncludingSymlink(trashLink), "symlink still in Trash")
                try expect(FileManager.default.fileExists(atPath: target.path), "emptyTrash deleted symlink target")
            }

            // Regular file ending in .alias must not be flagged as a broken Finder alias.
            let regularAlias = paths.home.appendingPathComponent("Documents/shell.alias")
            try Data("alias ll='ls -la'\n".utf8).write(to: regularAlias)
            var aliasSkipped: [SkippedItem] = []
            let aliases = MaintenanceScanner.scanAliases(ignoreList: [], skipped: &aliasSkipped, cancelled: { false })
            try expect(!aliases.contains { $0.url.lastPathComponent == "shell.alias" }, "regular .alias file falsely flagged as broken alias")

            // Disallowed BTM item must be reported as disabled, and IPv6 wildcard lsof socket must be tcp6.
            let btm = """
             #1:
             UUID: 00000000-0000-0000-0000-000000000099
             Name: Disallowed Helper
             Identifier: com.example.disallowed
             Disposition: [enabled, disallowed, visible, notified]
            """
            let btmRecords = LoginItemsScanner.parseBackgroundItems(btm)
            try expect(btmRecords.first?.enabled == false, "disallowed BTM item reported as enabled")

            let lsof = "p990\ncrapportd\nf11\ntIPv4\nn*:52593\nTST=LISTEN\nf12\ntIPv6\nn*:52593\nTST=LISTEN\n"
            let grouped = SecurityReader.groupListeners(SecurityReader.parseLsof(lsof))
            try expect(grouped.count == 1 && grouped[0].proto == "tcp46", "IPv4+IPv6 wildcard listeners did not merge into tcp46")

            // Multiple external drive alerts must have distinct IDs.
            let a1 = HealthAlert(kind: .externalDrive, severity: .info, title: "External drive connected: DiskA", detail: "", date: Date())
            let a2 = HealthAlert(kind: .externalDrive, severity: .info, title: "External drive connected: DiskB", detail: "", date: Date())
            try expect(a1.id != a2.id, "duplicate HealthAlert IDs for distinct drives")

            // DiskCleanupModel mode switch must clear stale local report.
            try MainActor.assumeIsolated {
                let settings = AppSettings()
                let disk = DiskCleanupModel(settings: settings, ignoreList: IgnoreListStore(), history: HistoryStore())
                let sampleFile = paths.home.appendingPathComponent("Documents/shell.alias")
                let fp = FileSafety.fingerprint(of: sampleFile)!
                disk.report = ScanReport(scannedAt: Date(), items: [ScanItem.make(url: sampleFile, category: .cache, size: fp.size, fingerprint: fp, location: "~/Documents", scope: .diskCleanup)], skipped: [])
                disk.selectedIDs = Set(disk.items.map(\.id))
                let extVol = VolumeInfo(url: URL(fileURLWithPath: "/Volumes/TestExt"), name: "TestExt", total: 1_000_000, available: 500_000, isExternal: true, isRemovable: true)
                disk.startExternalScan(extVol)
                disk.cancel()
                try expect(disk.report == nil && disk.selectedIDs.isEmpty, "startExternalScan kept stale local report/selection")
            }

            return "safety, Trash symlink, .alias, BTM, lsof, alert IDs and mode switch verified"
        }

        runner.test("file safety blocks protected ancestors, own support folder and top-level home dirs") {
            let blockedForPermanent = [
                AppPaths.library,
                AppPaths.applicationSupport,
                AppPaths.safari,
                AppPaths.appSupport,
                AppPaths.appSupport.appendingPathComponent("history.json"),
                AppPaths.applications,
                paths.home.appendingPathComponent("Documents", isDirectory: true),
                paths.home.appendingPathComponent("Desktop", isDirectory: true),
            ]
            for url in blockedForPermanent {
                try expect(!FileSafety.isPathAllowed(url, scope: .permanentDelete), "permanentDelete allowed protected path: \(url.path)")
            }
            try expect(!FileSafety.isPathAllowed(AppPaths.appSupport, scope: .diskCleanup), "diskCleanup allowed Purr appSupport")
            try expect(FileSafety.isPathAllowed(paths.home.appendingPathComponent("Documents/keep.txt"), scope: .permanentDelete), "file inside Documents was wrongly blocked")
            return "\(blockedForPermanent.count) protected roots refused"
        }

        runner.test("disk cleanup reports unreadable Trash instead of showing 0 KB") {
            try FileManager.default.createDirectory(at: AppPaths.trash, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: AppPaths.trash.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: AppPaths.trash.path) }
            var skipped: [SkippedItem] = []
            _ = DiskCleanupScanner.scanTrash(ignoreList: [], skipped: &skipped, cancelled: { false })
            try expect(skipped.contains { $0.unreadable == true && $0.category == .trash }, "unreadable Trash was silently skipped")
            return "unreadable Trash reported"
        }

        runner.test("permission denials explain how to repair a stale Full Disk Access grant") {
            let previous = L10n.languageCode
            defer { L10n.languageCode = previous }
            L10n.languageCode = "en"
            let entry = SkippedItem(path: "~/.Trash", reason: L("Permission denied"), category: .trash, unreadable: true)
            let english = PermissionGuidance.partialScanMessage(for: entry)
            try expect(english.hasPrefix("~/.Trash · Permission denied. "), "permission context punctuation was lost: \(english)")
            try expect(english.contains("remove Purr from the list") && english.contains("add this copy again with +"), "repair steps missing")
            let diskError = SkippedItem(path: "~/Library/Logs", reason: "Input/output error", category: .logs, unreadable: true)
            try expect(!PermissionGuidance.partialScanMessage(for: diskError).contains("remove Purr"), "unrelated I/O errors got privacy steps")
            L10n.languageCode = "nl"
            try expect(PermissionGuidance.repairHint.contains("Verwijder Purr"), "Dutch repair steps missing")
            return "remove and re-add guidance shown in both languages"
        }

        runner.test("drive temperature converts NVMe Kelvin, deci-Kelvin and Celsius") {
            let ambient = HealthSampler.driveTemperatureCelsius(raw: 303)
            try expect(ambient != nil && abs(ambient! - 29.85) < 0.05, "Kelvin 303 wrong: \(String(describing: ambient))")
            let hot = HealthSampler.driveTemperatureCelsius(raw: 353)
            try expect(hot != nil && abs(hot! - 79.85) < 0.05, "Kelvin 353 wrong: \(String(describing: hot))")
            let deci = HealthSampler.driveTemperatureCelsius(raw: 3030)
            try expect(deci != nil && abs(deci! - 29.85) < 0.05, "deci-Kelvin 3030 wrong: \(String(describing: deci))")
            try expect(HealthSampler.driveTemperatureCelsius(raw: 38) == 38.0, "direct Celsius wrong")
            try expect(HealthSampler.driveTemperatureCelsius(raw: 0) == nil, "zero temperature should be nil")
            try expect(HealthSampler.driveTemperatureCelsius(raw: 99_999) == nil, "out-of-range temperature should be nil")
            let nativeNet = HealthSampler.nativeNetworkCounters()
            try expect(!nativeNet.isEmpty, "native sysctl network counters returned empty")
            return "NVMe Kelvin/deci-Kelvin/Celsius and native network counters verified"
        }

        runner.test("system extension parser handles disabled, terminated and waiting states") {
            let output = [
                "4 extension(s)",
                "--- com.apple.system_extension.network_extension",
                "enabled\tactive\tteamID\tbundleID (version)\tname\t[state]",
                "*\t*\tTEAM1\tcom.example.active (1.2/12)\tActiveExt\t[activated enabled]",
                "\t\tTEAM1\tcom.example.disabled (1.0/1)\tDisabledExt\t[activated disabled]",
                "\t\tTEAM1\tcom.example.wait (1.0/1)\tWaitExt\t[activated waiting for user]",
                "\t\tTEAM1\tcom.example.term (1.0/1)\tTermExt\t[terminated waiting to uninstall on reboot]"
            ].joined(separator: "\n")
            let parsed = ExtensionsScanner.parseSystemExtensions(output)
            try expect(parsed.count == 4, "expected 4 system extensions, got \(parsed.count)")
            let byName = Dictionary(uniqueKeysWithValues: parsed.map { ($0.name, $0.enabled) })
            try expect(byName["ActiveExt"] == true, "active extension should be enabled")
            try expect(byName["DisabledExt"] == false, "disabled extension wrongly marked enabled")
            try expect(byName["WaitExt"] == false, "waiting-for-user extension wrongly marked enabled")
            try expect(byName["TermExt"] == false, "terminated extension wrongly marked enabled")
            return "4 states parsed accurately"
        }

        runner.test("maintenance keeps unmounted volume links informational and skips macOS plists") {
            let externalLink = paths.home.appendingPathComponent("Desktop/External Volume Link")
            try? FileManager.default.removeItem(at: externalLink)
            try FileManager.default.createSymbolicLink(atPath: externalLink.path, withDestinationPath: "/Volumes/PurrUnmountedDisk/data")
            let loginwindowPlist = AppPaths.preferences.appendingPathComponent("loginwindow.plist")
            let purrPlist = AppPaths.preferences.appendingPathComponent("com.fettle.app.plist")
            try Data("corrupt".utf8).write(to: loginwindowPlist)
            try Data("corrupt".utf8).write(to: purrPlist)
            defer {
                try? FileManager.default.removeItem(at: externalLink)
                try? FileManager.default.removeItem(at: loginwindowPlist)
                try? FileManager.default.removeItem(at: purrPlist)
            }
            var aliasSkipped: [SkippedItem] = []
            let aliases = MaintenanceScanner.scanAliases(ignoreList: [], skipped: &aliasSkipped, cancelled: { false })
            let extFinding = aliases.first { $0.url.lastPathComponent == "External Volume Link" }
            try expect(extFinding != nil && extFinding?.isInformational == true, "unmounted volume symlink was not kept informational")
            var prefSkipped: [SkippedItem] = []
            let brokenPrefs = MaintenanceScanner.scanBrokenPreferences(ignoreList: [], skipped: &prefSkipped, cancelled: { false })
            try expect(!brokenPrefs.contains { $0.url.lastPathComponent == "loginwindow.plist" }, "loginwindow.plist should be skipped")
            try expect(!brokenPrefs.contains { $0.url.lastPathComponent == "com.fettle.app.plist" }, "com.fettle.app.plist should be skipped")
            return "unmounted link informational; system/Purr plists excluded"
        }

        runner.test("privacy scanner uses macOS Firefox cache, preserves session backups and honours ignore list") {
            let profile = AppPaths.applicationSupport.appendingPathComponent("Firefox/Profiles/test.default-release", isDirectory: true)
            let sessionBackup = profile.appendingPathComponent("sessionstore-backups/recovery.jsonlz4")
            let macCache = AppPaths.caches.appendingPathComponent("Firefox/Profiles/test.default-release/cache2/entries/item.bin")
            try FileManager.default.createDirectory(at: sessionBackup.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: macCache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("tabs".utf8).write(to: sessionBackup)
            try Data("cached".utf8).write(to: macCache)
            var skipped: [SkippedItem] = []
            let firefox = PrivacyScanner.scanFirefox(ignoreList: [], skipped: &skipped, cancelled: { false })
            try expect(firefox.items.contains { $0.category == .browserCache && $0.path.contains("/Library/Caches/Firefox/") }, "macOS Firefox cache2 not found")
            try expect(!firefox.items.contains { $0.path.contains("sessionstore-backups") }, "sessionstore-backups must not be offered for deletion")

            // Clearing download history must respect ignoreList.
            let safariPlist = paths.home.appendingPathComponent("Library/Safari/Downloads.plist")
            if let fp = FileSafety.fingerprint(of: safariPlist) {
                let item = ScanItem.make(url: safariPlist, category: .downloadHistory, size: fp.size, fingerprint: fp, location: "Safari", bundleID: "com.apple.Safari", scope: .privacy)
                let ignored = PrivacyScanner.clearDownloadHistory(item: item, ignoreList: [safariPlist.path])
                try expect(!ignored.success && ignored.skipped, "clearDownloadHistory did not respect ignoreList")
            }
            return "Firefox cache2, sessionstore preservation and ignoreList verified"
        }

        runner.test("security update checks report unknown when SoftwareUpdate plist is unreadable") {
            let unreadable = SecurityReader.updateChecks(softwareUpdate: nil, commerce: nil, softwareUpdateUnreadable: true)
            try expect(unreadable.count >= 2, "expected at least 2 update checks")
            try expect(unreadable[0].status == .unknown && unreadable[1].status == .unknown, "unreadable SoftwareUpdate plist should return unknown")
            return "unreadable plist reports unknown"
        }

        runner.test("process identity matching uses kernelName and Shell honours cancellation") {
            let sleeper = Process()
            sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
            sleeper.arguments = ["15"]
            try sleeper.run()
            defer {
                sleeper.terminate()
                sleeper.waitUntilExit()
            }
            let reading = ProcessReading(
                pid: sleeper.processIdentifier,
                name: "Friendly Renamed Display",
                kernelName: "sleep",
                path: "/bin/sleep",
                isApplication: false,
                canManage: true
            )
            try expect(ProcessActions.stillMatches(reading), "stillMatches failed when display name differed from kernelName")

            let start = Date()
            let cancelledRun = Shell.run("/bin/sleep", ["10"], timeout: 10, cancelled: { true })
            let elapsed = Date().timeIntervalSince(start)
            try expect(!cancelledRun.succeeded && !cancelledRun.timedOut && elapsed < 1.0, "Shell.run did not honour immediate cancellation (elapsed=\(elapsed))")
            return "kernelName match and Shell cancellation verified"
        }

        runner.test("safe Deep scan surfaces reviewable leftovers while protecting system and helper paths") {
            let fm = FileManager.default
            // Multi-location plain-name leftover (OldWidget in App Support + Preferences)
            let oldWidgetDir = AppPaths.applicationSupport.appendingPathComponent("OldWidget", isDirectory: true)
            let oldWidgetPlist = AppPaths.preferences.appendingPathComponent("OldWidget.plist")
            // Corroborated plain-name leftover (com.ghostnote.app.plist + App Support/GhostNote)
            let ghostPlist = AppPaths.preferences.appendingPathComponent("com.ghostnote.app.plist")
            let ghostDir = AppPaths.applicationSupport.appendingPathComponent("GhostNote", isDirectory: true)
            // Single uncorroborated plain-name folder (must NOT be flagged)
            let singleRandom = AppPaths.applicationSupport.appendingPathComponent("SingleRandomTool", isDirectory: true)
            // Protected macOS / CLI / Purr plain names even in 2+ places (must NOT be flagged)
            let protectedDir1 = AppPaths.applicationSupport.appendingPathComponent("Animoji", isDirectory: true)
            let protectedDir2 = AppPaths.caches.appendingPathComponent("Animoji", isDirectory: true)
            let cliDir1 = AppPaths.applicationSupport.appendingPathComponent("Homebrew", isDirectory: true)
            let cliDir2 = AppPaths.logs.appendingPathComponent("Homebrew", isDirectory: true)
            // Shared helper bundle ID in 2 places (must stay informational even in Deep scan)
            let helperCache = AppPaths.caches.appendingPathComponent("com.orphan.helper", isDirectory: true)
            let helperPlist = AppPaths.preferences.appendingPathComponent("com.orphan.helper.plist")

            for dir in [oldWidgetDir, ghostDir, singleRandom, protectedDir1, protectedDir2, cliDir1, cliDir2, helperCache] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try Data("x".utf8).write(to: dir.appendingPathComponent("data.bin"))
            }
            for plist in [oldWidgetPlist, ghostPlist, helperPlist] {
                let data = try PropertyListSerialization.data(fromPropertyList: ["fixture": true], format: .binary, options: 0)
                try data.write(to: plist)
            }
            defer {
                for url in [oldWidgetDir, oldWidgetPlist, ghostPlist, ghostDir, singleRandom, protectedDir1, protectedDir2, cliDir1, cliDir2, helperCache, helperPlist] {
                    try? fm.removeItem(at: url)
                }
            }

            func matches(_ item: ScanItem, _ target: URL) -> Bool {
                FileSafety.canonicalPathPreservingLastComponent(item.url.path) == FileSafety.canonicalPathPreservingLastComponent(target.path)
            }

            // Standard scan must keep com.single.app informational and exclude plain-name folders.
            let standardOpts = MaintenanceScanner.Options(deepScan: false, extraAppRoots: [paths.apps], installedBundleIDsOverride: [])
            let standard = MaintenanceScanner.scan(options: standardOpts, ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(standard.items.contains { $0.bundleID == "com.single.app" && $0.isInformational && !$0.isDeepScanCandidate }, "standard scan promoted single-location leftover")
            try expect(!standard.items.contains { matches($0, oldWidgetDir) }, "standard scan included plain-name folder")

            // Deep scan promotes single-location leftovers, multi-location plain names and corroborated plain names.
            let deepOpts = MaintenanceScanner.Options(deepScan: true, extraAppRoots: [paths.apps], installedBundleIDsOverride: [])
            let deep = MaintenanceScanner.scan(options: deepOpts, ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(deep.items.contains { $0.bundleID == "com.single.app" && !$0.isInformational && $0.isDeepScanCandidate }, "deep scan missed single-location bundle leftover")
            try expect(deep.items.contains { matches($0, oldWidgetDir) && $0.isDeepScanCandidate && $0.isAppData }, "deep scan missed multi-location plain-name folder")
            try expect(deep.items.contains { matches($0, oldWidgetPlist) && $0.isDeepScanCandidate }, "deep scan missed paired plain-name plist")
            try expect(deep.items.contains { matches($0, ghostDir) && $0.isDeepScanCandidate && $0.isAppData }, "deep scan missed corroborated plain-name folder")

            // Safety invariants: single random folders, macOS/CLI names, and helpers stay protected.
            try expect(!deep.items.contains { matches($0, singleRandom) }, "deep scan falsely flagged single uncorroborated plain folder")
            try expect(!deep.items.contains { matches($0, protectedDir1) || matches($0, protectedDir2) }, "deep scan flagged protected macOS folder")
            try expect(!deep.items.contains { matches($0, cliDir1) || matches($0, cliDir2) }, "deep scan flagged protected CLI folder")
            try expect(deep.items.contains { $0.bundleID == "com.orphan.helper" && $0.isInformational && !$0.isDeepScanCandidate }, "deep scan must keep shared helpers informational")

            // Build-artifact detection checks.
            try expect(MaintenanceScanner.isBuildArtifactApp(URL(fileURLWithPath: "/Users/me/Dev/ClearSpace/dist/ClearSpace.app")), "dist/ app not recognised as build artifact")
            try expect(MaintenanceScanner.isBuildArtifactApp(URL(fileURLWithPath: "/Users/me/Library/Developer/Xcode/DerivedData/Foo/Build/Products/Debug/Foo.app")), "DerivedData app not recognised as build artifact")
            try expect(!MaintenanceScanner.isBuildArtifactApp(URL(fileURLWithPath: "/Applications/ClearSpace.app")), "/Applications app falsely flagged as build artifact")
            try expect(!MaintenanceScanner.isBuildArtifactApp(URL(fileURLWithPath: "/Users/me/Downloads/ClearSpace.app")), "Downloads app falsely flagged as build artifact")

            // Select All includes every selectable row, including Deep scan candidates,
            // while informational rows remain excluded. Search-scoped selection preserves
            // selections hidden by the filter.
            try MainActor.assumeIsolated {
                let model = MaintenanceModel(settings: AppSettings(), ignoreList: IgnoreListStore(), history: HistoryStore())
                model.deepScan = true
                model.report = deep
                let selectableIDs = Set(deep.items.filter { model.isSelectable($0) }.map(\.id))
                let candidateIDs = Set(deep.items.filter { $0.isDeepScanCandidate && model.isSelectable($0) }.map(\.id))
                try expect(!candidateIDs.isEmpty, "no selectable Deep scan candidate available")
                model.selectAll(query: "")
                try expect(model.selectedIDs == selectableIDs, "Select All did not select every eligible row")
                try expect(candidateIDs.isSubset(of: model.selectedIDs), "Select All skipped Deep scan candidates")
                try expect(!model.selectedIDs.contains { id in deep.items.contains { $0.id == id && $0.isInformational } },
                           "Select All selected an informational row")

                let filtered = model.selectableItems(query: "OldWidget")
                try expect(!filtered.isEmpty && filtered.count < selectableIDs.count, "filtered selection fixture is not narrow enough")
                model.deselectVisible(query: "OldWidget")
                let filteredIDs = Set(filtered.map(\.id))
                try expect(model.selectedIDs.isDisjoint(with: filteredIDs), "Deselect All left a visible row selected")
                try expect(selectableIDs.subtracting(filteredIDs).isSubset(of: model.selectedIDs),
                           "Deselect All cleared a hidden selection")
                model.selectAll(query: "OldWidget")
                try expect(model.selectedIDs == selectableIDs, "filtered Select All did not restore all eligible rows")

                if let candidate = deep.items.first(where: { $0.isDeepScanCandidate && model.isSelectable($0) }) {
                    model.toggle(candidate)
                    try expect(!model.selectedIDs.contains(candidate.id), "manual toggle did not clear candidate")
                    model.toggle(candidate)
                    try expect(model.selectedIDs.contains(candidate.id), "manual toggle did not restore candidate")
                }
            }

            // Uninstaller leftover scan respects deepScan flag.
            let stdLeft = UninstallerScanner.scanRemovedAppLeftovers(extraFolders: [paths.apps.path], deepScan: false, ignoreList: [], progress: { _ in }, cancelled: { false })
            let deepLeft = UninstallerScanner.scanRemovedAppLeftovers(extraFolders: [paths.apps.path], deepScan: true, ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(!stdLeft.items.contains { $0.isDeepScanCandidate }, "standard leftover scan leaked deep candidates")
            try expect(deepLeft.items.contains { matches($0, oldWidgetDir) && $0.isDeepScanCandidate }, "deep leftover scan missed OldWidget")

            // The leftovers sheet can deliberately select everything it lists,
            // including Deep scan candidates. Its own Select All never runs on scan
            // completion, and narrowing the list drops removed selections.
            try MainActor.assumeIsolated {
                let model = UninstallerModel(settings: AppSettings(), ignoreList: IgnoreListStore(), history: HistoryStore())
                model.leftoverReport = deepLeft
                try expect(!model.allLeftoversSelected, "leftovers started fully selected")
                try expect(model.leftoverSelectedIDs.isEmpty, "leftovers started with a selection")

                model.toggleAllLeftovers()
                try expect(model.allLeftoversSelected, "leftovers Select All did not select every item")
                try expect(model.leftoverSelectedIDs == Set(deepLeft.items.map(\.id)), "leftover selection differs from listed items")
                let selectedCandidates = deepLeft.items.filter { $0.isDeepScanCandidate && model.leftoverSelectedIDs.contains($0.id) }
                try expect(!selectedCandidates.isEmpty, "sheet Select All skipped Deep scan candidates")

                guard let first = deepLeft.items.first else {
                    throw TestFailure.failed("no leftover item available for selection checks")
                }
                model.leftoverSelectedIDs.remove(first.id)
                try expect(!model.allLeftoversSelected, "partial leftover selection reported as all selected")
                model.toggleAllLeftovers()
                try expect(model.allLeftoversSelected, "Select All did not restore partial selection")
                model.toggleAllLeftovers()
                try expect(model.leftoverSelectedIDs.isEmpty, "Deselect All left selected leftovers behind")

                model.selectAllLeftovers()
                model.removeFromLeftovers(first)
                try expect(!model.leftoverSelectedIDs.contains(first.id), "removed leftover stayed selected")
                try expect(model.leftoverSelectedIDs == Set(model.leftoverItems.map(\.id)), "remaining leftover selection is inconsistent")
                model.leftoverReport = .empty()
                model.deselectAllLeftovers()
                model.toggleAllLeftovers()
                try expect(model.leftoverSelectedIDs.isEmpty && !model.allLeftoversSelected, "empty leftover list became selected")

                model.selectAllLeftovers()
                model.showLeftovers = true
                try expect(model.leftoverSelectedIDs.isEmpty, "opening the sheet kept a stale leftover selection")
                model.showLeftovers = false
                model.leftoverReport = deepLeft
                model.selectAllLeftovers()
                model.isScanningLeftovers = true
                model.requestLeftoverRemoval()
                try expect(model.confirmation == nil, "removal could start while a leftover scan was running")
                model.deselectAllLeftovers()
                model.selectAllLeftovers()
                try expect(model.leftoverSelectedIDs.isEmpty, "Select All worked while a leftover scan was running")
                model.isScanningLeftovers = false
            }

            return "Deep scan rules, exclusions, build-artifact filter, filtered Select All and sheet Select All verified"
        }

        runner.test("optimize diagnostics evaluate memory, thermal, Low Power Mode, disk headroom, startup load, caches and uptime") {
            let healthySnap = HealthSnapshot(
                cpu: CPUReading(usageFraction: 0.18, coreCount: 10, load1: 1.5, uptime: 2 * 86_400, warmedUp: true),
                memory: MemoryReading(totalBytes: 16_000_000_000, usedBytes: 8_000_000_000, swapUsedBytes: 250_000_000, pressure: .normal),
                volumes: [VolumeHealth(id: "/", name: "Macintosh HD", mountPath: "/", device: "disk3s1", totalBytes: 500_000_000_000, availableBytes: 250_000_000_000, isInternal: true, isRemovable: false, isEjectable: false, isReadOnly: false, filesystem: "APFS", driveID: nil, smartStatus: "Verified", isSystemVolume: true)]
            )
            let goodChecks = OptimizeScanner.evaluateChecks(OptimizeScanner.DiagnosticInput(
                health: healthySnap,
                isLowPowerMode: false,
                thermalState: .nominal,
                uptime: 2 * 86_400,
                enabledUserAgents: 2,
                invalidAgents: 0,
                reclaimableBytes: 120_000_000,
                trashBytes: 0,
                localSnapshotCount: 0
            ))
            try expect(goodChecks.count == 8, "expected 8 optimize checks, got \(goodChecks.count)")
            try expect(goodChecks.allSatisfy { $0.status == .good }, "healthy snapshot produced non-good checks: \(goodChecks.filter { $0.status != .good }.map(\.id))")

            let strainedSnap = HealthSnapshot(
                cpu: CPUReading(usageFraction: 0.82, coreCount: 8, load1: 14.0, uptime: 21 * 86_400, warmedUp: true),
                memory: MemoryReading(totalBytes: 16_000_000_000, usedBytes: 14_500_000_000, swapUsedBytes: 7_000_000_000, pressure: .critical),
                volumes: [VolumeHealth(id: "/", name: "Macintosh HD", mountPath: "/", device: "disk3s1", totalBytes: 500_000_000_000, availableBytes: 8_000_000_000, isInternal: true, isRemovable: false, isEjectable: false, isReadOnly: false, filesystem: "APFS", driveID: nil, smartStatus: "Verified", isSystemVolume: true)],
                processes: [ProcessReading(pid: 99, name: "mds_stores", kernelName: "mds_stores", cpuPercent: 48.0, memoryBytes: 300_000_000)]
            )
            let strainedChecks = OptimizeScanner.evaluateChecks(OptimizeScanner.DiagnosticInput(
                health: strainedSnap,
                isLowPowerMode: true,
                thermalState: .serious,
                uptime: 21 * 86_400,
                enabledUserAgents: 6,
                invalidAgents: 2,
                reclaimableBytes: 2_500_000_000,
                trashBytes: 3_000_000_000,
                localSnapshotCount: 3,
                heavyApps: [
                    ProcessReading(pid: 201, name: "BigA", bundleID: "com.example.a", isApplication: true, cpuPercent: 5, memoryBytes: 900_000_000, canManage: true),
                    ProcessReading(pid: 202, name: "BigB", bundleID: "com.example.b", isApplication: true, cpuPercent: 5, memoryBytes: 800_000_000, canManage: true),
                    ProcessReading(pid: 203, name: "BigC", bundleID: "com.example.c", isApplication: true, cpuPercent: 20, memoryBytes: 700_000_000, canManage: true)
                ]
            ))
            let byID = Dictionary(uniqueKeysWithValues: strainedChecks.map { ($0.id, $0) })
            try expect(byID["memory"]?.status == .critical, "memory check should be critical")
            try expect(byID["cpu_thermal"]?.status == .attention, "cpu_thermal check should be attention under serious thermal")
            try expect(byID["cpu_thermal"]?.detail.contains("mds_stores") == true, "cpu_thermal check should mention busy Spotlight indexer")
            try expect(byID["low_power_mode"]?.status == .attention, "Low Power Mode should flag attention")
            try expect(byID["disk_headroom"]?.status == .critical, "8 GB free should be critical")
            try expect(byID["disk_headroom"]?.detail.contains("3") == true, "disk headroom should mention 3 local snapshots")
            try expect(byID["startup_load"]?.status == .attention, "invalid/many startup agents should flag attention")
            try expect(byID["caches_trash"]?.status == .attention, "large caches/trash should flag attention")
            try expect(byID["running_apps"]?.status == .attention, "3 heavy background apps should flag attention")
            try expect(byID["uptime"]?.status == .attention, "21 day uptime should flag attention")

            let parsedSnaps = OptimizeScanner.parseLocalSnapshots("""
            Snapshots for disk /:
            com.apple.TimeMachine.2026-12-14-100000.local
            com.apple.TimeMachine.2026-12-14-110000.local
            """)
            try expect(parsedSnaps.count == 2, "local snapshot parser returned \(parsedSnaps.count)")
            return "8 checks, indexer attribution, and snapshot parser verified"
        }

        runner.test("optimize app ranking excludes protected apps and prioritizes heavy background apps") {
            let apps: [ProcessReading] = [
                ProcessReading(pid: 10, name: "Finder", bundleID: "com.apple.finder", isApplication: true, cpuPercent: 5, memoryBytes: 400_000_000, canManage: true),
                ProcessReading(pid: 11, name: "Dock", bundleID: "com.apple.dock", isApplication: true, cpuPercent: 2, memoryBytes: 200_000_000, canManage: true),
                ProcessReading(pid: 12, name: "Purr", bundleID: "com.fettle.app", isApplication: true, cpuPercent: 1, memoryBytes: 150_000_000, canManage: false, isOwnProcess: true),
                ProcessReading(pid: 13, name: "LightFront", bundleID: "com.example.front", isApplication: true, isFrontmost: true, cpuPercent: 1, memoryBytes: 100_000_000, canManage: true),
                ProcessReading(pid: 14, name: "HeavyBG", bundleID: "com.example.heavy", isApplication: true, isFrontmost: false, cpuPercent: 35, memoryBytes: 2_000_000_000, canManage: true),
                ProcessReading(pid: 15, name: "StuckApp", bundleID: "com.example.stuck", isApplication: true, isFrontmost: false, cpuPercent: 0, memoryBytes: 50_000_000, canManage: true, stillLaunching: true),
                ProcessReading(pid: 16, name: "SystemTool", bundleID: "com.example.root", isApplication: true, cpuPercent: 10, memoryBytes: 900_000_000, canManage: false)
            ]
            let ranked = OptimizeScanner.heavyAppCandidates(from: apps)
            try expect(!ranked.contains { $0.bundleID == "com.apple.finder" || $0.bundleID == "com.apple.dock" }, "Finder or Dock leaked into candidates")
            try expect(!ranked.contains { $0.isOwnProcess || !$0.canManage }, "own or unmanageable process leaked")
            try expect(ranked.map(\.name) == ["StuckApp", "HeavyBG", "LightFront"], "unexpected candidate order: \(ranked.map(\.name))")
            return "excluded protected apps and ranked \(ranked.count) candidates"
        }

        runner.test("optimize scanner deduplicates invalid LaunchAgents, excludes Trash, and keeps selections safe") {
            let fm = FileManager.default
            let optCache = AppPaths.caches.appendingPathComponent("com.example.optcache", isDirectory: true)
            let ignoredCache = AppPaths.caches.appendingPathComponent("com.example.optignored", isDirectory: true)
            try fm.createDirectory(at: optCache, withIntermediateDirectories: true)
            try fm.createDirectory(at: ignoredCache, withIntermediateDirectories: true)
            try Data(repeating: 0x55, count: 16_000).write(to: optCache.appendingPathComponent("blob.bin"))
            try Data(repeating: 0x55, count: 16_000).write(to: ignoredCache.appendingPathComponent("blob.bin"))
            defer {
                try? fm.removeItem(at: optCache)
                try? fm.removeItem(at: ignoredCache)
            }

            let snap = OptimizeScanner.scan(
                health: nil,
                ignoreList: [ignoredCache.path],
                progress: { _ in },
                cancelled: { false }
            )
            try expect(snap.cleanupItems.contains { $0.url.lastPathComponent == "com.example.optcache" }, "optimize scanner missed cache")
            try expect(!snap.cleanupItems.contains { $0.url.lastPathComponent == "com.example.optignored" }, "optimize scanner did not respect ignore list")
            try expect(!snap.cleanupItems.contains { $0.category == .trash }, "optimize cleanupItems must never contain Trash")

            // Invalid LaunchAgents in cleanupItems must not be duplicated in startupAgents.
            let invalidPaths = Set(snap.cleanupItems.filter { $0.category == .invalidLaunchAgent }.map {
                FileSafety.canonicalPathPreservingLastComponent($0.url.standardizedFileURL.path)
            })
            let agentPaths = Set(snap.startupAgents.compactMap(\.path).map {
                FileSafety.canonicalPathPreservingLastComponent(URL(fileURLWithPath: $0).standardizedFileURL.path)
            })
            try expect(invalidPaths.isDisjoint(with: agentPaths), "invalid LaunchAgent duplicated across cleanup and startup lists")

            // Cancellation safety.
            let cancelled = OptimizeScanner.scan(health: nil, ignoreList: [], progress: { _ in }, cancelled: { true })
            try expect(cancelled.cleanupItems.isEmpty, "cancelled optimize scan returned items")

            // Select Safe Cleanup never selects apps, startup agents or system tasks.
            try MainActor.assumeIsolated {
                let settings = AppSettings()
                let ignore = IgnoreListStore()
                let history = HistoryStore()
                let health = HealthModel(settings: settings, cleanupHistory: history, activity: HealthHistoryStore())
                let model = OptimizeModel(settings: settings, ignoreList: ignore, history: history, health: health)
                var populated = snap
                populated.heavyApps = [
                    ProcessReading(pid: 4242, name: "HeavyBG", bundleID: "com.example.heavy", isApplication: true, isFrontmost: false, cpuPercent: 20, memoryBytes: 800_000_000, canManage: true),
                    ProcessReading(pid: 4243, name: "FrontApp", bundleID: "com.example.front", isApplication: true, isFrontmost: true, cpuPercent: 5, memoryBytes: 300_000_000, canManage: true)
                ]
                populated.startupAgents = [
                    LoginRecord(id: "com.example.agent", name: "Example Agent", publisher: "Example", source: .userLaunchAgent, manageability: .manageable, status: "Enabled", path: nil, identifier: "com.example.agent", detail: nil, enabled: true),
                    LoginRecord(id: "com.example.system", name: "System Agent", publisher: "Apple", source: .backgroundItem, manageability: .systemManaged, status: "Enabled", path: nil, identifier: "com.example.system", detail: nil, enabled: true)
                ]
                populated.systemTasks = OptimizeSystemTask.all
                model.snapshot = populated
                try expect(model.selectedCount == 0, "optimize selection must start empty")
                model.selectSafeCleanup()
                try expect(!model.selectedCleanupIDs.isEmpty, "selectSafeCleanup picked nothing")
                try expect(model.selectedAppPIDs.isEmpty, "selectSafeCleanup must not auto-select apps")
                try expect(model.selectedAgentIDs.isEmpty, "selectSafeCleanup must not auto-select startup agents")
                try expect(model.selectedTaskIDs.isEmpty, "selectSafeCleanup must not auto-select system tasks")
                model.selectBackgroundApps()
                try expect(model.selectedAppPIDs == [4242], "selectBackgroundApps should exclude frontmost app")

                model.clearAppSelection()
                model.selectAllApps()
                try expect(model.selectedAppPIDs == [4242, 4243], "app Select All should include the frontmost eligible app")
                try expect(model.allAppsSelected(), "allAppsSelected missed a selected app")
                model.selectedAppPIDs.remove(4243)
                model.selectAllApps(query: "Front")
                try expect(model.selectedAppPIDs == [4242, 4243], "filtered app Select All dropped a hidden selection")
                try expect(model.allAppsSelected(query: "Front"), "filtered allAppsSelected was false")
                model.deselectVisibleApps(query: "Front")
                try expect(model.selectedAppPIDs == [4242], "filtered app Deselect All cleared a hidden selection")
                model.deselectVisibleApps()
                try expect(model.selectedAppPIDs.isEmpty, "app Deselect All left rows selected")

                try expect(model.selectableAgents().map(\.id) == ["com.example.agent"], "agent Select All eligibility is wrong")
                model.selectAllAgents()
                try expect(model.selectedAgentIDs == ["com.example.agent"] && model.allAgentsSelected(), "agent Select All failed")
                model.deselectVisibleAgents()
                try expect(model.selectedAgentIDs.isEmpty, "agent Deselect All left rows selected")

                let allTaskIDs = Set(OptimizeSystemTask.all.map(\.id))
                model.selectAllTasks()
                try expect(model.selectedTaskIDs == allTaskIDs && model.allTasksSelected(), "system task Select All failed")
                let firstTask = OptimizeSystemTask.all[0]
                let matchingTaskIDs = Set(model.filteredTasks(from: OptimizeSystemTask.all, query: firstTask.title).map(\.id))
                model.deselectVisibleTasks(query: firstTask.title)
                try expect(model.selectedTaskIDs == allTaskIDs.subtracting(matchingTaskIDs), "filtered task Deselect All was not visible-scoped")
                model.selectAllTasks(query: firstTask.title)
                try expect(model.selectedTaskIDs == allTaskIDs, "filtered task Select All did not restore matching rows")
                model.clearTaskSelection()
                try expect(model.selectedTaskIDs.isEmpty && !model.allTasksSelected(), "task Clear failed")

                let optIDs = Set(model.selectableCleanupItems(query: "optcache").map(\.id))
                try expect(!optIDs.isEmpty, "cleanup filter fixture missing")
                model.selectSafeCleanup(query: "optcache")
                try expect(model.allCleanupSelected(query: "optcache"), "filtered cleanup Select All failed")
                model.deselectVisibleCleanup(query: "optcache")
                try expect(model.selectedCleanupIDs.isDisjoint(with: optIDs), "filtered cleanup Deselect All left matches selected")
            }

            return "deduplication, ignore list, Trash separation, safe cleanup and per-section Select All verified"
        }

        runner.test("automatic startup cleanup only moves verified broken personal LaunchAgents") {
            let fm = FileManager.default
            let root = AppPaths.launchAgents
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            let stamp = UUID().uuidString
            let badURL = root.appendingPathComponent("com.purr.auto.\(stamp).plist")
            let ignoredURL = root.appendingPathComponent("com.purr.auto.ignored.\(stamp).plist")
            let linkURL = root.appendingPathComponent("com.purr.auto.link.\(stamp).plist")
            let outsideURL = paths.home.appendingPathComponent("Documents/com.purr.auto.outside.\(stamp).plist")
            let validURL = root.appendingPathComponent("com.purr.auto.valid.\(stamp).plist")
            let bundleURL = root.appendingPathComponent("com.purr.auto.bundle.\(stamp).plist")
            let relativeURL = root.appendingPathComponent("com.purr.auto.relative.\(stamp).plist")
            let externalURL = root.appendingPathComponent("com.purr.auto.external.\(stamp).plist")
            let missingURL = root.appendingPathComponent("com.purr.auto.missing.\(stamp).plist")
            let zeroURL = root.appendingPathComponent("com.purr.auto.zero.\(stamp).plist")
            let activeURL = root.appendingPathComponent("com.purr.auto.active.\(stamp).plist")
            let emptyPlist = try PropertyListSerialization.data(fromPropertyList: [String: Any](), format: .xml, options: 0)
            let validPlist = try PropertyListSerialization.data(fromPropertyList: [
                "Label": "com.purr.auto.valid.\(stamp)",
                "Program": "/bin/ls"
            ], format: .xml, options: 0)
            let bundlePlist = try PropertyListSerialization.data(fromPropertyList: [
                "Label": "com.purr.auto.bundle.\(stamp)",
                "BundleProgram": "Contents/MacOS/Helper"
            ], format: .xml, options: 0)
            let relativePlist = try PropertyListSerialization.data(fromPropertyList: [
                "Label": "com.purr.auto.relative.\(stamp)",
                "ProgramArguments": ["purr-auto-relative-command"]
            ], format: .xml, options: 0)
            let externalPlist = try PropertyListSerialization.data(fromPropertyList: [
                "Label": "com.purr.auto.external.\(stamp)",
                "Program": "/Volumes/PurrAutoTestMissing/bin/helper"
            ], format: .xml, options: 0)
            let missingPlist = try PropertyListSerialization.data(fromPropertyList: [
                "Label": "com.purr.auto.missing.\(stamp)",
                "Program": paths.home.appendingPathComponent("Documents/purr-auto-missing-\(stamp)").path
            ], format: .xml, options: 0)
            let activePlist = try PropertyListSerialization.data(fromPropertyList: [
                "Label": "com.purr.auto.active.\(stamp)",
                "Program": paths.home.appendingPathComponent("Documents/purr-auto-active-missing-\(stamp)").path
            ], format: .xml, options: 0)
            try emptyPlist.write(to: badURL)
            try emptyPlist.write(to: ignoredURL)
            try emptyPlist.write(to: outsideURL)
            try validPlist.write(to: validURL)
            try bundlePlist.write(to: bundleURL)
            try relativePlist.write(to: relativeURL)
            try externalPlist.write(to: externalURL)
            try missingPlist.write(to: missingURL)
            try Data().write(to: zeroURL)
            try activePlist.write(to: activeURL)
            try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: outsideURL.path)
            defer {
                for url in [badURL, ignoredURL, linkURL, outsideURL, validURL, bundleURL, relativeURL, externalURL, missingURL, zeroURL, activeURL] {
                    try? fm.removeItem(at: url)
                }
            }
            guard let badFP = FileSafety.fingerprint(of: badURL),
                  let ignoredFP = FileSafety.fingerprint(of: ignoredURL),
                  let linkFP = FileSafety.fingerprint(of: linkURL),
                  let outsideFP = FileSafety.fingerprint(of: outsideURL),
                  let validFP = FileSafety.fingerprint(of: validURL),
                  let bundleFP = FileSafety.fingerprint(of: bundleURL),
                  let relativeFP = FileSafety.fingerprint(of: relativeURL),
                  let externalFP = FileSafety.fingerprint(of: externalURL),
                  let activeFP = FileSafety.fingerprint(of: activeURL)
            else { throw TestFailure.failed("could not fingerprint auto-clean fixtures") }
            let bad = ScanItem.make(url: badURL, category: .invalidLaunchAgent, size: badFP.size, fingerprint: badFP, location: "LaunchAgents", scope: .maintenance)
            let ignored = ScanItem.make(url: ignoredURL, category: .invalidLaunchAgent, size: ignoredFP.size, fingerprint: ignoredFP, location: "LaunchAgents", scope: .maintenance)
            let link = ScanItem.make(url: linkURL, category: .invalidLaunchAgent, size: linkFP.size, fingerprint: linkFP, location: "LaunchAgents", scope: .maintenance)
            let outside = ScanItem.make(url: outsideURL, category: .invalidLaunchAgent, size: outsideFP.size, fingerprint: outsideFP, location: "Documents", scope: .maintenance)
            let valid = ScanItem.make(url: validURL, category: .invalidLaunchAgent, size: validFP.size, fingerprint: validFP, location: "LaunchAgents", scope: .maintenance)
            let bundle = ScanItem.make(url: bundleURL, category: .invalidLaunchAgent, size: bundleFP.size, fingerprint: bundleFP, location: "LaunchAgents", scope: .maintenance)
            let relative = ScanItem.make(url: relativeURL, category: .invalidLaunchAgent, size: relativeFP.size, fingerprint: relativeFP, location: "LaunchAgents", scope: .maintenance)
            let external = ScanItem.make(url: externalURL, category: .invalidLaunchAgent, size: externalFP.size, fingerprint: externalFP, location: "LaunchAgents", scope: .maintenance)
            let active = ScanItem.make(url: activeURL, category: .invalidLaunchAgent, size: activeFP.size, fingerprint: activeFP, location: "LaunchAgents", scope: .maintenance)
            let informational = ScanItem.make(url: badURL, category: .invalidLaunchAgent, size: badFP.size, fingerprint: badFP, location: "LaunchAgents", informational: true, scope: .maintenance)
            let protected = ScanItem.make(url: badURL, category: .invalidLaunchAgent, size: badFP.size, fingerprint: badFP, location: "LaunchAgents", isProtected: true, scope: .maintenance)

            let filtered = StartupAgentAutoCleanup.candidates(
                from: [bad, ignored, link, outside, valid, bundle, relative, external, informational, protected],
                ignoreList: [ignoredURL.path]
            )
            try expect(filtered.map(\.path) == [badURL.path], "auto-clean policy accepted a non-qualifying item: \(filtered.map(\.path))")
            try expect(StartupAgentAutoCleanup.isDefinitelyInvalid(at: missingURL), "a missing local program should still prove an agent broken")
            try expect(!StartupAgentAutoCleanup.isDefinitelyInvalid(at: zeroURL), "an unreadable empty plist must stay for review")

            // A loaded label or a cancelled scan must leave the plist alone.
            let activeOutcome = StartupAgentAutoCleanup.clean([active], ignoreList: [], isLoaded: { _ in true })
            try expect(activeOutcome.successCount == 0 && fm.fileExists(atPath: activeURL.path), "an active startup agent was cleaned")
            let cancelledOutcome = StartupAgentAutoCleanup.clean([bad], ignoreList: [], shouldContinue: { false })
            try expect(cancelledOutcome.successCount == 0 && fm.fileExists(atPath: badURL.path), "automatic cleanup ignored cancellation")

            try MainActor.assumeIsolated {
                let settings = AppSettings()
                try expect(settings.autoCleanBrokenStartupAgents, "automatic broken-startup cleanup should be on by default")
                let ignore = IgnoreListStore()
                let history = HistoryStore()
                let health = HealthModel(settings: settings, cleanupHistory: history, activity: HealthHistoryStore())
                let model = OptimizeModel(settings: settings, ignoreList: ignore, history: history, health: health)
                let snapshot = OptimizeSnapshot(
                    scannedAt: Date(),
                    duration: 0,
                    checks: [],
                    heavyApps: [],
                    startupAgents: [],
                    cleanupItems: [bad, ignored, link, outside, valid, bundle, relative, external, informational, protected],
                    trashBytes: 0,
                    trashCount: 0,
                    localSnapshotCount: 0,
                    systemTasks: [],
                    skipped: [],
                    notes: [],
                    healthReading: nil
                )
                model.snapshot = snapshot
                runOnMainActor { await model.cleanBrokenStartupAgentsAutomatically(ignoreList: [ignoredURL.path]) }
                let remaining = Set(model.snapshot?.cleanupItems.map(\.path) ?? [])
                try expect(!fm.fileExists(atPath: badURL.path), "verified broken LaunchAgent was not moved")
                try expect(fm.fileExists(atPath: validURL.path), "valid LaunchAgent was touched")
                try expect(!remaining.contains(badURL.path), "cleaned item remained in the Optimize report")
                try expect(remaining.contains(ignoredURL.path), "ignored LaunchAgent was removed from the Optimize report")
                try expect(remaining.contains(linkURL.path), "symlinked LaunchAgent was removed from the Optimize report")
                try expect(remaining.contains(outsideURL.path), "outside LaunchAgent was removed from the Optimize report")
                try expect(model.snapshot?.notes.contains(L("1 broken startup agent was moved to the Trash automatically.")) == true, "automatic cleanup result was not explained")
                try expect(model.history.events.first?.action == "Automatic startup cleanup", "automatic cleanup was not recorded in history")
                try expect(model.history.events.first?.itemCount == 1, "automatic cleanup history count is wrong")

                // Maintenance runs the same narrow policy and finishes the
                // automatic step inside its scan lifecycle.
                let maintenanceURL = root.appendingPathComponent("com.purr.auto.maintenance.\(stamp).plist")
                try emptyPlist.write(to: maintenanceURL)
                defer { try? fm.removeItem(at: maintenanceURL) }
                guard let maintenanceFP = FileSafety.fingerprint(of: maintenanceURL) else {
                    throw TestFailure.failed("could not fingerprint Maintenance cleanup fixture")
                }
                let maintenanceItem = ScanItem.make(
                    url: maintenanceURL,
                    category: .invalidLaunchAgent,
                    size: maintenanceFP.size,
                    fingerprint: maintenanceFP,
                    location: "LaunchAgents",
                    scope: .maintenance
                )
                let maintenance = MaintenanceModel(settings: settings, ignoreList: ignore, history: history)
                let maintenanceReport = ScanReport(
                    scannedAt: Date().addingTimeInterval(0.5),
                    items: [maintenanceItem],
                    skipped: []
                )
                maintenance.report = maintenanceReport
                let maintenanceHistoryCount = history.events.count
                runOnMainActor { await maintenance.didFinishScan(maintenanceReport) }
                try expect(!fm.fileExists(atPath: maintenanceURL.path), "Maintenance did not clean its verified broken LaunchAgent")
                try expect(maintenance.report?.items.isEmpty == true, "Maintenance cleanup finding stayed in the report")
                try expect(history.events.count == maintenanceHistoryCount + 1, "Maintenance automatic cleanup was not recorded in history")
                try expect(history.events.first?.action == "Automatic startup cleanup", "Maintenance automatic cleanup history action is wrong")

                // A concurrent module may already have moved an agent after this
                // scan read it. The stale finding must disappear without a
                // second history event or a false failure.
                let staleURL = root.appendingPathComponent("com.purr.auto.stale.\(stamp).plist")
                let staleFP = FileFingerprint(size: Int64(emptyPlist.count), modified: nil, isDirectory: false)
                let stale = ScanItem.make(url: staleURL, category: .invalidLaunchAgent, size: staleFP.size, fingerprint: staleFP, location: "LaunchAgents", scope: .maintenance)
                let historyCount = model.history.events.count
                model.snapshot = OptimizeSnapshot(
                    scannedAt: Date().addingTimeInterval(1),
                    duration: 0,
                    checks: [],
                    heavyApps: [],
                    startupAgents: [],
                    cleanupItems: [stale],
                    trashBytes: 0,
                    trashCount: 0,
                    localSnapshotCount: 0,
                    systemTasks: [],
                    skipped: [],
                    notes: [],
                    healthReading: nil
                )
                runOnMainActor { await model.cleanBrokenStartupAgentsAutomatically(ignoreList: []) }
                try expect(model.snapshot?.cleanupItems.isEmpty == true, "stale vanished agent remained in the report")
                try expect(model.history.events.count == historyCount, "stale vanished agent created a history event")
            }
            return "only the verified broken personal agent moved; informational, protected, ignored, symlinked and outside items stayed"
        }

        runner.test("self-updater verifies checksums, bundle identity, in-place guards and atomic swap") {
            let fm = FileManager.default
            let sandbox = paths.home.appendingPathComponent("self-update-test-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: sandbox) }

            // 1. Guard checks
            try expect(!SelfUpdater.canInstallInPlace(bundleURL: sandbox.appendingPathComponent("NotAnApp")).allowed, "non-app bundle should be refused")
            try expect(!SelfUpdater.canInstallInPlace(bundleURL: URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/1234/d/Purr.app")).allowed, "translocated app should be refused")

            let validHex = String(repeating: "a", count: 64)
            try expect(SelfUpdater.canDownloadInApp(UpdateFeed(version: "1.5.1", build: "9", url: "https://example.com/Purr-1.5.1.zip", sha256: validHex, signature: "sig", notes: "- Added feature")), "valid HTTPS zip with sha256 should be downloadable")
            try expect(!SelfUpdater.canDownloadInApp(UpdateFeed(version: "1.5.1", build: "9", url: "http://example.com/Purr-1.5.1.zip", sha256: validHex, signature: "sig", notes: nil)), "HTTP download must be refused for in-app install")
            try expect(!SelfUpdater.canDownloadInApp(UpdateFeed(version: "1.5.1", build: "9", url: "https://example.com/Purr-1.5.1.dmg", sha256: validHex, signature: "sig", notes: nil)), "non-ZIP archive must be refused for in-app install")
            try expect(!SelfUpdater.canDownloadInApp(UpdateFeed(version: "1.5.1", build: "9", url: "https://example.com/Purr-1.5.1.zip", sha256: "short", signature: "sig", notes: nil)), "invalid sha256 must be refused")

            // Helper to build a minimal disposable Purr.app bundle.
            func makeBundle(at appURL: URL, bundleID: String, version: String) throws {
                let macOS = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
                try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
                let exe = macOS.appendingPathComponent("Purr")
                try Data("#!/bin/sh\nexit 0\n".utf8).write(to: exe)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
                let info: [String: Any] = [
                    "CFBundleIdentifier": bundleID,
                    "CFBundleExecutable": "Purr",
                    "CFBundleName": "Purr",
                    "CFBundleShortVersionString": version,
                    "CFBundleVersion": "9",
                    "CFBundlePackageType": "APPL"
                ]
                let plistData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                try plistData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))
            }

            // 2. Build a zipped 1.5.1 candidate and a 1.5.0 target bundle.
            let srcDir = sandbox.appendingPathComponent("src", isDirectory: true)
            let newApp = srcDir.appendingPathComponent("Purr.app", isDirectory: true)
            try makeBundle(at: newApp, bundleID: "com.fettle.app", version: "1.5.1")
            let zipURL = sandbox.appendingPathComponent("Purr-1.5.1.zip")
            let zipped = Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", newApp.path, zipURL.path], timeout: 20)
            try expect(zipped.succeeded, "could not create fixture update zip: \(zipped.combined)")
            let goodHash = try SelfUpdater.sha256Hex(of: zipURL)

            // 3. Tampered checksum must fail.
            let badHash = String(repeating: "0", count: 64)
            let badFeed = UpdateFeed(version: "1.5.1", build: "9", url: zipURL.absoluteString, sha256: badHash, signature: "sig", notes: "- Test")
            var gotMismatch = false
            do {
                _ = try awaitSelfUpdaterStage(feed: badFeed, bundleID: "com.fettle.app")
            } catch let error as SelfUpdateError {
                gotMismatch = (error == .checksumMismatch)
            }
            try expect(gotMismatch, "tampered checksum was not rejected")

            // 4. Wrong bundle ID must fail.
            let goodFeed = UpdateFeed(version: "1.5.1", build: "9", url: zipURL.absoluteString, sha256: goodHash, signature: "sig", notes: "- Test")
            var gotWrongID = false
            do {
                _ = try awaitSelfUpdaterStage(feed: goodFeed, bundleID: "com.other.app")
            } catch let error as SelfUpdateError {
                if case .bundleInvalid = error { gotWrongID = true }
            }
            try expect(gotWrongID, "mismatched bundle ID was not rejected")

            // 5. Valid archive stages cleanly and swaps atomically into the target bundle.
            let staged = try awaitSelfUpdaterStage(feed: goodFeed, bundleID: "com.fettle.app")
            defer { SelfUpdater.cleanupStage(staged) }
            try expect(staged.verifiedSHA256 == goodHash, "staged hash mismatch")

            let installedDir = sandbox.appendingPathComponent("Applications", isDirectory: true)
            let installedApp = installedDir.appendingPathComponent("Purr.app", isDirectory: true)
            try makeBundle(at: installedApp, bundleID: "com.fettle.app", version: "1.5.0")
            try expect(SelfUpdater.canInstallInPlace(bundleURL: installedApp).allowed, "writable disposable app should allow in-place install")

            let helper = try SelfUpdater.launchInstaller(staged: staged, targetAppURL: installedApp, currentPID: 0, relaunch: false)
            helper.waitUntilExit()
            try expect(helper.terminationStatus == 0, "self-update helper failed with status \(helper.terminationStatus)")

            let updatedPlistData = try Data(contentsOf: installedApp.appendingPathComponent("Contents/Info.plist"))
            let updatedPlist = try PropertyListSerialization.propertyList(from: updatedPlistData, options: [], format: nil) as? [String: Any]
            try expect((updatedPlist?["CFBundleShortVersionString"] as? String) == "1.5.1", "swapped app did not contain 1.5.1 Info.plist")
            try expect(!fm.fileExists(atPath: staged.stageRoot.path), "staging directory was not cleaned up after swap")

            return "checksum, bundle ID, guard checks and atomic swap verified"
        }

        runner.test("self-updater accepts zip archives left under the Fettle.app name") {
            let fm = FileManager.default
            let sandbox = paths.home.appendingPathComponent("legacy-update-test-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: sandbox) }

            func makeBundle(at appURL: URL, version: String) throws {
                let macOS = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
                try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
                let executable = macOS.appendingPathComponent("Purr")
                try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
                let info: [String: Any] = [
                    "CFBundleIdentifier": "com.fettle.app",
                    "CFBundleExecutable": "Purr",
                    "CFBundleName": "Purr",
                    "CFBundleShortVersionString": version,
                    "CFBundleVersion": "12",
                    "CFBundlePackageType": "APPL"
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                try data.write(to: appURL.appendingPathComponent("Contents/Info.plist"))
            }

            let root = sandbox.appendingPathComponent("archive", isDirectory: true)
            let legacyApp = root.appendingPathComponent("Fettle.app", isDirectory: true)
            try makeBundle(at: legacyApp, version: "1.6.1")
            let zipURL = sandbox.appendingPathComponent("Purr-1.6.1.zip")
            let zipped = Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", legacyApp.path, zipURL.path], timeout: 20)
            try expect(zipped.succeeded, "could not create legacy update zip: \(zipped.combined)")
            let hash = try SelfUpdater.sha256Hex(of: zipURL)
            let feed = UpdateFeed(version: "1.6.1", build: "12", url: zipURL.absoluteString, sha256: hash, signature: "sig", notes: "- Rename fix")

            let staged = try awaitSelfUpdaterStage(feed: feed, bundleID: "com.fettle.app")
            defer { SelfUpdater.cleanupStage(staged) }
            try expect(staged.appURL.lastPathComponent == "Fettle.app", "legacy bundle name was not accepted")
            try expect(staged.verifiedSHA256 == hash, "staged hash mismatch for legacy archive")

            let installedDir = sandbox.appendingPathComponent("Applications", isDirectory: true)
            let installedLegacy = installedDir.appendingPathComponent("Fettle.app", isDirectory: true)
            try makeBundle(at: installedLegacy, version: "1.6.1")
            let renamed = SelfUpdater.legacyBundleRenameDestination(for: installedLegacy)
            try expect(renamed?.lastPathComponent == "Purr.app", "Fettle.app was not scheduled to move to Purr.app")
            try makeBundle(at: installedDir.appendingPathComponent("Purr.app", isDirectory: true), version: "1.6.1")
            try expect(SelfUpdater.legacyBundleRenameDestination(for: installedLegacy) == nil, "rename would overwrite an existing Purr.app")
            try expect(SelfUpdater.legacyBundleRenameDestination(for: installedDir.appendingPathComponent("Purr.app")) == nil, "Purr.app must not be renamed")

            return "an update archive named Fettle.app stages cleanly after the rename to Purr"
        }

        runner.test("rename carries Fettle support data and defaults over to Purr") {
            let fm = FileManager.default
            let root = fm.temporaryDirectory.appendingPathComponent("purr-rename-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: root) }
            let legacy = root.appendingPathComponent("Fettle", isDirectory: true)
            let current = root.appendingPathComponent("Purr", isDirectory: true)
            try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
            try Data("old history".utf8).write(to: legacy.appendingPathComponent("history.json"))

            try expect(AppPaths.migrateLegacySupportIfNeeded(legacy: legacy, current: current), "legacy support folder was not migrated")
            try expect(fm.fileExists(atPath: current.appendingPathComponent("history.json").path), "history missing after migration")
            try expect(!fm.fileExists(atPath: legacy.path), "legacy support folder still exists")
            try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
            try expect(!AppPaths.migrateLegacySupportIfNeeded(legacy: legacy, current: current), "existing Purr folder must not be overwritten")

            let migrated = AppSettings.migrateLegacyDefaults(in: [
                "fettle.language": "dutch",
                "fettle.appearance": "dark"
            ])
            try expect(migrated["purr.language"] as? String == "dutch", "legacy language was not migrated")
            try expect(migrated["purr.appearance"] as? String == "dark", "legacy appearance was not migrated")
            let preserved = AppSettings.migrateLegacyDefaults(in: [
                "fettle.appearance": "light",
                "purr.appearance": "dark"
            ])
            try expect(preserved["purr.appearance"] as? String == "dark", "existing Purr value was overwritten")
            return "support folder moved without overwrite; defaults copied once"
        }

        runner.test("file safety guards are case-insensitive on APFS and block ignored parent folders") {
            let fm = FileManager.default
            // Case-variant forbidden and protected paths must still be rejected.
            let uppercaseBlocked = [
                URL(fileURLWithPath: "/system/Library"),
                URL(fileURLWithPath: "/LIBRARY/Preferences"),
                URL(fileURLWithPath: "/applications"),
                paths.home.appendingPathComponent("DOCUMENTS", isDirectory: true),
                paths.home.appendingPathComponent("library/Application Support/purr", isDirectory: true),
            ]
            for url in uppercaseBlocked {
                try expect(!FileSafety.isPathAllowed(url, scope: .permanentDelete), "case variant was wrongly allowed: \(url.path)")
            }
            // Deleting a parent directory containing an ignored child must be refused.
            let parent = AppPaths.caches.appendingPathComponent("com.parent.ignoretest", isDirectory: true)
            let child = parent.appendingPathComponent("keep.dat")
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: child)
            defer { try? fm.removeItem(at: parent) }
            guard let fp = FileSafety.fingerprint(of: parent) else {
                throw TestFailure.failed("could not fingerprint parent dir")
            }
            let parentItem = ScanItem.make(url: parent, category: .cache, size: fp.size, fingerprint: fp, location: "~/Library/Caches", scope: .diskCleanup)
            let err = FileSafety.validate(parentItem, scope: .diskCleanup, ignoreList: [child.path])
            try expect(err == .ignored, "parent containing ignored child was not refused: \(String(describing: err))")
            try expect(DiskCleanupScanner.blocksIgnored(parent, [child.path]), "blocksIgnored missed ignored child")
            let permOutcome = FileSafety.permanentlyDelete([parentItem], ignoreList: [child.path])
            try expect(permOutcome.successCount == 0 && permOutcome.skippedCount == 1, "permanentlyDelete did not skip ignored parent")
            return "case-insensitive path guards and parent-of-ignored blocking verified"
        }

        runner.test("launch agent scanner accepts BundleProgram and skips dangling symlinks") {
            let fm = FileManager.default
            let bundleProgURL = AppPaths.launchAgents.appendingPathComponent("com.test.bundleprogram.plist")
            let symlinkURL = AppPaths.launchAgents.appendingPathComponent("com.test.dangling.plist")
            let plist: [String: Any] = [
                "Label": "com.test.bundleprogram",
                "BundleProgram": "Contents/MacOS/Helper"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: bundleProgURL)
            try? fm.removeItem(at: symlinkURL)
            try fm.createSymbolicLink(atPath: symlinkURL.path, withDestinationPath: "/nonexistent/target.plist")
            defer {
                try? fm.removeItem(at: bundleProgURL)
                try? fm.removeItem(at: symlinkURL)
            }
            var skipped: [SkippedItem] = []
            let items = MaintenanceScanner.scanLaunchAgents(ignoreList: [], skipped: &skipped, cancelled: { false })
            try expect(!items.contains { $0.url.lastPathComponent == "com.test.bundleprogram.plist" }, "BundleProgram LaunchAgent was falsely flagged as invalid")
            try expect(skipped.contains { $0.path.contains("com.test.dangling.plist") && $0.unreadable != true }, "dangling symlink plist should be skipped as symlink, not unreadable")
            return "BundleProgram accepted and dangling symlink skipped cleanly"
        }

        runner.test("safari pluginkit parser and chromium Secure Preferences work accurately") {
            let output = "+    com.vendor.MyApp.SafariExt(2.4.1)\t00000000-0000-0000-0000-000000000000\t2026-01-01\t/Applications/MyApp.app/Contents/PlugIns/SafariExt.appex\n"
            let parsed = ExtensionsScanner.parsePluginkitOutput(output)
            try expect(parsed.count == 1, "expected 1 Safari extension, got \(parsed.count)")
            try expect(parsed[0].id == "safari|com.vendor.MyApp.SafariExt", "wrong id: \(parsed[0].id)")
            try expect(parsed[0].name == "SafariExt", "version leaked into name: \(parsed[0].name)")
            try expect(parsed[0].version == "2.4.1", "wrong version: \(parsed[0].version)")
            try expect(parsed[0].enabled == true, "wrong enabled state")

            let prefsDir = FileManager.default.temporaryDirectory.appendingPathComponent("purr-ext-prefs-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: prefsDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: prefsDir) }
            let securePrefs: [String: Any] = ["extensions": ["settings": ["extbitmask": ["state": 1, "disable_reasons": 2], "extok": ["state": 1]]]]
            try JSONSerialization.data(withJSONObject: securePrefs).write(to: prefsDir.appendingPathComponent("Secure Preferences"))
            let merged = ExtensionsScanner.readPreferences(profile: prefsDir)
            try expect(ExtensionsScanner.chromiumEnabledState(prefs: merged, extensionID: "extbitmask") == false, "integer disable_reasons bitmask not treated as disabled")
            try expect(ExtensionsScanner.chromiumEnabledState(prefs: merged, extensionID: "extok") == true, "Secure Preferences enabled state not read")
            return "pluginkit parsing, Secure Preferences, and bitmask disable_reasons verified"
        }

        runner.test("power reader handles desktop AC-only, charging 0:00 and singulars") {
            let desktopCustom = """
            AC Power:
             sleep                1
             displaysleep         60
             Sleep On Power Button 1
            """
            let battCharging = """
            Now drawing from 'AC Power'
             -InternalBattery-0 (id=1)	85%; charging; 0:00 remaining present: true
            """
            let snap = PowerReader.parse(customOutput: desktopCustom, battOutput: battCharging)
            try expect(snap.differences.isEmpty, "desktop AC-only should have 0 differences, got \(snap.differences.count)")
            try expect(snap.batteryTimeRemaining == L("Charging"), "0:00 remaining should display Charging, got \(String(describing: snap.batteryTimeRemaining))")
            try expect(snap.settings.first { $0.key == "sleep" }?.acValue == L("1 minute"), "expected singular 1 minute")
            try expect(snap.settings.first { $0.key == "displaysleep" }?.acValue == L("1 hour"), "expected singular 1 hour")
            try expect(snap.settings.first { $0.key == "Sleep On Power Button" }?.acValue == L("On"), "Sleep On Power Button toggle failed")
            return "desktop AC-only, charging estimate and singular units verified"
        }

        runner.test("security reader handles firewall-off stealth, unreadable commerce and IPv4-mapped loopback") {
            let stealth = SecurityReader.stealthCheck(true, firewallOn: false)
            try expect(stealth.status == .info && stealth.value == L("Off"), "stealth with firewall off should be Off/info, got \(stealth.status)/\(stealth.value)")
            let signedUnknown = SecurityReader.signedCheck((nil, nil))
            try expect(signedUnknown.status == .unknown, "nil/nil allow-signed should be unknown")
            let updates = SecurityReader.updateChecks(softwareUpdate: [:], commerce: nil, softwareUpdateUnreadable: false, commerceUnreadable: true)
            let store = updates.first { $0.id == "appstore-updates" }
            try expect(store?.status == .unknown, "unreadable commerce plist should be unknown")
            try expect(SecurityReader.exposure(of: "::ffff:127.0.0.1") == .thisMac, "IPv4-mapped loopback not classified as thisMac")
            let localOnly = NetworkSocket(proto: "tcp4", localAddress: "127.0.0.1", localPort: "5900", remoteAddress: "*", remotePort: "*", state: "LISTEN", processName: "ssh", pid: 42)
            let sharing = SecurityReader.sharingCheck([localOnly], openPorts: ["5900"])
            try expect(sharing.status == .good, "loopback-only listener on 5900 falsely reported as network sharing")
            return "stealth-off, unreadable commerce, IPv4-mapped loopback and sharing exclusion verified"
        }

        runner.test("battery plugged-in non-charging text, worstDrive ranking and deduplicateRemovableItems") {
            var battery = BatteryReading(isPresent: true, percent: 100, isCharging: false, isPluggedIn: true, timeRemainingMinutes: nil)
            try expect(battery.timeRemainingText == L("Fully charged"), "100% plugged-in should be Fully charged, got \(battery.timeRemainingText)")
            battery.percent = 80
            try expect(battery.timeRemainingText == L("Plugged in"), "80% plugged-in non-charging should be Plugged in, got \(battery.timeRemainingText)")

            let verified = DriveHealth(id: "disk0", model: "Internal SSD", sizeBytes: 1_000, isInternal: true, isSolidState: true, smartStatus: "Verified", busProtocol: "NVMe", volumeIDs: [])
            let unavail = DriveHealth(id: "disk2", model: "USB Disk", sizeBytes: 1_000, isInternal: false, isSolidState: false, smartStatus: "Not Supported", busProtocol: "USB", volumeIDs: [])
            let snap = HealthSnapshot(drives: [verified, unavail])
            try expect(snap.worstDrive?.id == "disk0", "Verified drive should outrank Health unavailable in worstDrive")

            let url = AppPaths.caches.appendingPathComponent("com.dup.test/file.bin")
            let fp = FileFingerprint(size: 4096, modified: nil, isDirectory: false)
            let a = ScanItem.make(url: url, category: .cache, size: 4096, fingerprint: fp, location: "~/Library/Caches", scope: .diskCleanup)
            let b = ScanItem.make(url: url, category: .leftover, size: 4096, fingerprint: fp, location: "~/Library/Caches", scope: .maintenance)
            let deduped = AppModel.deduplicateRemovableItems([a, b])
            try expect(deduped.count == 1 && deduped[0].size == 4096, "duplicate removable items were double-counted")
            return "battery text, worstDrive priority and removable deduplication verified"
        }

        runner.test("empty Trash files are scanned and appcast accepts osx and relative URLs") {
            let emptyTrashFile = AppPaths.trash.appendingPathComponent("zero-byte.tmp")
            try Data().write(to: emptyTrashFile)
            defer { try? FileManager.default.removeItem(at: emptyTrashFile) }
            var skipped: [SkippedItem] = []
            let trashItems = DiskCleanupScanner.scanTrash(ignoreList: [], skipped: &skipped, cancelled: { false })
            try expect(trashItems.contains { $0.url.lastPathComponent == "zero-byte.tmp" }, "0-byte Trash file was omitted")

            let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel>
                <item>
                  <title>2.0</title>
                  <enclosure url="downloads/App-2.0.zip" sparkle:os="osx" sparkle:shortVersionString="2.0" sparkle:version="200" length="1234" />
                </item>
              </channel>
            </rss>
            """
            let base = URL(string: "https://example.test/releases/appcast.xml")!
            let entries = try UpdaterScanner.parseAppcast(Data(xml.utf8), baseURL: base)
            try expect(entries.count == 1, "sparkle:os=osx item was dropped")
            try expect(entries[0].downloadURL?.absoluteString == "https://example.test/releases/downloads/App-2.0.zip", "relative URL not resolved: \(String(describing: entries[0].downloadURL))")
            return "0-byte Trash scanning and osx/relative appcast verified"
        }

        runner.test("Apple Silicon GPU parser and GPU activity history persistence work accurately") {
            let props: [String: Any] = [
                "model": "Apple M4",
                "gpu-core-count": NSNumber(value: 10),
                "IOClass": "AGXAcceleratorG16G",
                "PerformanceStatistics": [
                    "Device Utilization %": NSNumber(value: 38),
                    "Renderer Utilization %": NSNumber(value: 37),
                    "Tiler Utilization %": NSNumber(value: 41),
                    "In use system memory": NSNumber(value: Int64(790_069_248)),
                    "Alloc system memory": NSNumber(value: Int64(5_911_314_432)),
                    "recoveryCount": NSNumber(value: 0)
                ] as [String: Any]
            ]
            let parsed = HealthSampler.parseGPU(
                properties: props,
                metalName: "Apple M4",
                isUnifiedMemory: true,
                recommendedMaxMemoryBytes: 26_800_603_136
            )
            try expect(parsed.isAvailable, "GPU should be available")
            try expect(parsed.name == "Apple M4", "GPU name wrong: \(parsed.name)")
            try expect(parsed.coreCount == 10, "GPU core count wrong")
            try expect(parsed.isUnifiedMemory, "Apple Silicon should report unified memory")
            try expect(parsed.deviceUtilizationPercent == 38, "device utilization wrong")
            try expect(parsed.rendererUtilizationPercent == 37, "renderer utilization wrong")
            try expect(parsed.tilerUtilizationPercent == 41, "tiler utilization wrong")
            try expect(parsed.memoryInUseBytes == 790_069_248, "in-use GPU memory wrong")
            try expect(parsed.memoryAllocatedBytes == 5_911_314_432, "allocated GPU memory wrong")
            try expect(parsed.recommendedMaxMemoryBytes == 26_800_603_136, "recommended max memory wrong")
            try expect(parsed.recoveryCount == 0, "recovery count wrong")
            try expect(parsed.severity == .good, "38% GPU should be good severity")

            // Out-of-range utilization clamps cleanly and discrete vramUsedBytes fallback works.
            let discrete = HealthSampler.parseGPU(
                properties: [
                    "model": "Radeon Pro",
                    "PerformanceStatistics": [
                        "Device Utilization %": NSNumber(value: 120),
                        "vramUsedBytes": NSNumber(value: Int64(1_000_000_000))
                    ] as [String: Any]
                ]
            )
            try expect(discrete.deviceUtilizationPercent == 100, "GPU utilization should clamp to 100")
            try expect(discrete.severity == .critical, "100% GPU should be critical severity")
            try expect(!discrete.isUnifiedMemory, "discrete GPU should not be marked unified")
            try expect(discrete.memoryInUseBytes == 1_000_000_000, "vramUsedBytes fallback failed")

            // Backwards-compatible decoding of legacy HealthHistorySample without gpuPercent.
            let legacyJSON = """
            [{"id":"\(UUID().uuidString)","date":\(Date().timeIntervalSinceReferenceDate),"cpuPercent":25,"memoryUsedBytes":8000000000,"memoryTotalBytes":16000000000,"memoryPressure":"normal","diskFreeBytes":100000000000,"diskTotalBytes":500000000000,"networkInBytesPerSecond":0,"networkOutBytesPerSecond":0,"thermalState":"Nominal"}]
            """
            let legacyDecoded = try JSONDecoder().decode([HealthHistorySample].self, from: Data(legacyJSON.utf8))
            try expect(legacyDecoded.count == 1 && legacyDecoded[0].gpuPercent == nil, "legacy history sample without gpuPercent failed to decode")

            let gpuSample = HealthHistorySample(
                date: Date(),
                cpuPercent: 20,
                gpuPercent: 42,
                memoryUsedBytes: 8_000_000_000,
                memoryTotalBytes: 16_000_000_000,
                memoryPressure: .normal,
                diskFreeBytes: 100_000_000_000,
                diskTotalBytes: 500_000_000_000,
                networkInBytesPerSecond: 0,
                networkOutBytesPerSecond: 0,
                batteryPercent: 80,
                thermalState: "Nominal"
            )
            try expect(HealthTrendMetric.gpu.value(gpuSample) == 42, "HealthTrendMetric.gpu value wrong")
            return "Apple Silicon IOKit GPU parsing, discrete fallback, clamping and history decoding verified"
        }

        runner.test("root system process parser feeds Health and Optimize indexers") {
            let psSample = """
              123     0 45.2  204800 /System/Library/Frameworks/CoreServices.framework/Frameworks/Metadata.framework/Versions/A/Support/mds_stores
              124     0 28.5  102400 /System/Library/CoreServices/backupd.bundle/Contents/Resources/backupd
              125     0 12.0  409600 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
              500   501 80.0   51200 /Applications/MyApp.app/Contents/MacOS/MyApp
            """
            let parsed = HealthSampler.parsePSOutput(psSample, excludingUID: 501, excludingPIDs: [])
            try expect(parsed.count == 3, "expected 3 non-user processes, got \(parsed.count)")
            try expect(parsed.allSatisfy { !$0.canManage }, "system processes must have canManage == false")
            let names = Set(parsed.map(\.name))
            try expect(names.contains("mds_stores") && names.contains("backupd") && names.contains("WindowServer"), "expected root processes missing: \(names)")
            let indexers = OptimizeScanner.activeSystemIndexers(in: parsed)
            let indexerNames = Set(indexers.map(\.name))
            try expect(indexerNames.contains("mds_stores") && indexerNames.contains("backupd"), "Optimize indexers missed root mds_stores/backupd: \(indexerNames)")
            return "root process visibility and Optimize indexer attribution verified"
        }

        runner.test("HealthHistoryStore JSONL append, legacy migration and CSV export work") {
            let dir = home.appendingPathComponent("health-jsonl-test-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let legacyURL = dir.appendingPathComponent("health-history.json")
            let jsonlURL = dir.appendingPathComponent("health-history.jsonl")
            let s1 = HealthHistorySample(
                date: Date().addingTimeInterval(-300),
                cpuPercent: 18.5,
                gpuPercent: 12.0,
                memoryUsedBytes: 8_000_000_000,
                memoryTotalBytes: 16_000_000_000,
                memoryPressure: .normal,
                diskFreeBytes: 120_000_000_000,
                diskTotalBytes: 500_000_000_000,
                networkInBytesPerSecond: 1024,
                networkOutBytesPerSecond: 512,
                batteryPercent: 84,
                thermalState: "Nominal"
            )
            try JSONEncoder().encode([s1]).write(to: legacyURL)
            try MainActor.assumeIsolated {
                let store = HealthHistoryStore(fileURL: jsonlURL, legacyJSONURL: legacyURL)
                store.flush()
                try expect(store.samples.count == 1, "legacy JSON did not migrate: \(store.samples.count)")
                try expect(FileManager.default.fileExists(atPath: jsonlURL.path), "JSONL file was not created")
                let s2 = HealthHistorySample(
                    date: Date(),
                    cpuPercent: 44.0,
                    gpuPercent: 30.0,
                    memoryUsedBytes: 9_000_000_000,
                    memoryTotalBytes: 16_000_000_000,
                    memoryPressure: .warning,
                    diskFreeBytes: 119_000_000_000,
                    diskTotalBytes: 500_000_000_000,
                    networkInBytesPerSecond: 2048,
                    networkOutBytesPerSecond: 1024,
                    batteryPercent: 83,
                    thermalState: "Fair"
                )
                store.append(s2)
                store.flush()
                let reloaded = HealthHistoryStore(fileURL: jsonlURL, legacyJSONURL: legacyURL)
                try expect(reloaded.samples.count == 2, "JSONL reload count wrong: \(reloaded.samples.count)")
                let csv = reloaded.exportCSV()
                try expect(csv.contains("timestamp,cpu_percent,gpu_percent"), "CSV header missing")
                try expect(csv.components(separatedBy: .newlines).count >= 3, "CSV rows missing")
            }
            return "JSONL append, legacy migration and CSV export verified"
        }

        runner.test("MenuBarController formats customizable multi-metric status titles") {
            let snap = HealthSnapshot(
                readAt: Date(),
                cpu: CPUReading(usageFraction: 0.34, userFraction: 0.20, systemFraction: 0.14, idleFraction: 0.66, perCore: [0.34], coreCount: 10, load1: 1.2, load5: 1.0, load15: 0.9, uptime: 3600, warmedUp: true),
                gpu: GPUReading(isAvailable: true, name: "Apple M4", coreCount: 10, isUnifiedMemory: true, deviceUtilizationPercent: 22, rendererUtilizationPercent: 20, tilerUtilizationPercent: 18, memoryInUseBytes: 1_000_000_000, memoryAllocatedBytes: 2_000_000_000, recommendedMaxMemoryBytes: 16_000_000_000, recoveryCount: 0),
                memory: MemoryReading(totalBytes: 16_000_000_000, usedBytes: 8_000_000_000, activeBytes: 4_000_000_000, wiredBytes: 2_000_000_000, compressedBytes: 2_000_000_000, cachedBytes: 4_000_000_000, freeBytes: 4_000_000_000, availableBytes: 8_000_000_000, swapTotalBytes: 0, swapUsedBytes: 0, pressure: .normal),
                battery: BatteryReading(isPresent: true, percent: 87, isCharging: false, isPluggedIn: false, timeRemainingMinutes: 240, cycleCount: 50, condition: "Normal", healthPercent: 98, temperatureCelsius: 30),
                volumes: [VolumeHealth(id: "/", name: "Macintosh HD", mountPath: "/", device: "/dev/disk3s1", totalBytes: 500_000_000_000, availableBytes: 200_000_000_000, freeNowBytes: 180_000_000_000, isInternal: true, isRemovable: false, isEjectable: false, isReadOnly: false, filesystem: "apfs", driveID: nil, smartStatus: "Verified", isSystemVolume: true)],
                network: NetworkReading(interfaces: [], totalReceived: 1_000, totalSent: 1_000, receiveRate: 2_500_000, sendRate: 500_000, primaryInterface: "en0")
            )
            try MainActor.assumeIsolated {
                let title = MenuBarController.statusTitle(for: snap, metrics: [.cpu, .memory, .gpu, .battery])
                try expect(title.contains("34%"), "CPU missing in title: \(title)")
                try expect(title.contains("50%"), "RAM missing in title: \(title)")
                try expect(title.contains("22%"), "GPU missing in title: \(title)")
                try expect(title.contains("87%"), "Battery missing in title: \(title)")
                try expect(MenuBarController.statusTitle(for: snap, metrics: []).isEmpty, "empty metrics should produce empty title")
            }
            try expect(snap.rootVolume?.purgeableBytes == 20_000_000_000, "APFS purgeable calculation wrong")
            return "multi-metric menu bar title and APFS purgeable math verified"
        }

        runner.test("DiskCleanup dev/AI caches, old installers, Large Files filters, Move to External and Space Map work") {
            let oldDate = Date().addingTimeInterval(-30 * 86_400)
            let fm = FileManager.default
            func writeFixture(_ rel: String, size: Int, date: Date = oldDate) throws -> URL {
                let u = home.appendingPathComponent(rel)
                try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(repeating: 0x55, count: size).write(to: u)
                try fm.setAttributes([.modificationDate: date], ofItemAtPath: u.path)
                return u
            }

            _ = try writeFixture("Library/Developer/Xcode/DerivedData/Demo-abc/build.o", size: 8_000)
            _ = try writeFixture(".npm/_cacache/tarball.tgz", size: 4_000)
            _ = try writeFixture(".ollama/models/blobs/sha256-test", size: 12_000)
            _ = try writeFixture("Downloads/OldApp-1.0.dmg", size: 9_000, date: oldDate)
            _ = try writeFixture("Downloads/BrandNew.dmg", size: 9_000, date: Date())

            var skipped: [SkippedItem] = []
            let dev = DiskCleanupScanner.scanDeveloperCaches(ignoreList: [], skipped: &skipped, cancelled: { false })
            try expect(dev.contains { $0.category == .developerCache && $0.path.contains("DerivedData") }, "Xcode DerivedData missing")
            try expect(dev.contains { $0.category == .developerCache && $0.path.contains(".npm") }, "npm cache missing")

            let ai = DiskCleanupScanner.scanAIData(ignoreList: [], skipped: &skipped, cancelled: { false })
            try expect(ai.contains { $0.category == .aiData && $0.path.contains(".ollama") }, "Ollama models missing")

            let installers = DiskCleanupScanner.scanOldInstallers(ignoreList: [], skipped: &skipped, cancelled: { false })
            try expect(installers.contains { $0.name == "OldApp-1.0.dmg" }, "old DMG installer missing")
            try expect(!installers.contains { $0.name == "BrandNew.dmg" }, "fresh DMG should not be flagged")

            let desc = DiskCleanupScanner.describeCache(folderName: "com.apple.Safari")
            try expect(desc.displayName == "Safari", "friendly cache name failed: \(desc.displayName)")

            // Large Files filtering + Move to External Drive
            let lfRoot = home.appendingPathComponent("LargeFilesTest", isDirectory: true)
            let bigVideo = try writeFixture("LargeFilesTest/clip.mp4", size: 60_000, date: oldDate)
            _ = try writeFixture("LargeFilesTest/archive.zip", size: 50_000, date: Date())
            let videoReport = DiskCleanupScanner.scanLargeFiles(
                root: lfRoot,
                minimumSize: 10_000,
                ignoreList: [],
                options: DiskCleanupScanner.LargeFileOptions(includeLibrary: false, fileType: .video, ageFilter: .any, sort: .largest),
                progress: { _ in },
                cancelled: { false }
            )
            try expect(videoReport.items.count == 1 && videoReport.items[0].name == "clip.mp4", "video filter failed: \(videoReport.items.map(\.name))")

            let externalDest = home.appendingPathComponent("ExternalTarget", isDirectory: true)
            try fm.createDirectory(at: externalDest, withIntermediateDirectories: true)
            let moveOutcome = FileSafety.moveToExternalFolder(videoReport.items, destinationFolder: externalDest, extraRoots: [lfRoot], ignoreList: [])
            try expect(moveOutcome.successCount == 1, "move to external failed: \(moveOutcome.results.first?.message ?? "")")
            try expect(fm.fileExists(atPath: externalDest.appendingPathComponent("clip.mp4").path), "copied file missing at destination")
            try expect(!fm.fileExists(atPath: bigVideo.path), "original file was not moved to Trash")

            // Disk Space Map scan + node removal update
            let mapResult = DiskMapScanner.scan(root: lfRoot, ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(mapResult != nil && mapResult!.root.size >= 50_000, "DiskMapScanner size wrong")
            let pruned = mapResult!.root.removing(path: lfRoot.appendingPathComponent("archive.zip").path)
            try expect((pruned?.size ?? 0) == 0, "DiskMapNode.removing did not subtract child size")
            return "Dev/AI caches, old installers, Large Files, Move to External and Space Map verified"
        }

        runner.test("Uninstaller subfolder discovery, Mach-O arch, Homebrew Cask, plain-name match, App Reset and Sentinel work") {
            let fm = FileManager.default
            // Subfolder app with ARM64 thin Mach-O header
            let subApp = home.appendingPathComponent("Applications/Suite/SubTool.app", isDirectory: true)
            let subContents = subApp.appendingPathComponent("Contents", isDirectory: true)
            try fm.createDirectory(at: subContents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
            let subInfo: [String: Any] = [
                "CFBundleIdentifier": "com.example.subtool",
                "CFBundleName": "SubTool",
                "CFBundleShortVersionString": "1.2",
                "CFBundleExecutable": "SubTool"
            ]
            try PropertyListSerialization.data(fromPropertyList: subInfo, format: .xml, options: 0)
                .write(to: subContents.appendingPathComponent("Info.plist"))
            // Mach-O 64-bit little-endian header for ARM64: magic=0xFEEDFACF, cputype=0x0100000C
            let arm64Header = Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01])
            try arm64Header.write(to: subContents.appendingPathComponent("MacOS/SubTool"))
            try expect(UninstallerScanner.detectArchitecture(at: subApp) == .appleSilicon, "ARM64 Mach-O detection failed")

            // Universal fat header (0xCAFEBABE, count=2, ARM64 + X86_64)
            var fat = Data([0xCA, 0xFE, 0xBA, 0xBE, 0x00, 0x00, 0x00, 0x02])
            fat.append(contentsOf: [0x01, 0x00, 0x00, 0x0C] + Array(repeating: UInt8(0), count: 16))
            fat.append(contentsOf: [0x01, 0x00, 0x00, 0x07] + Array(repeating: UInt8(0), count: 16))
            try expect(UninstallerScanner.parseMachOHeader(fat) == .universal, "Universal Mach-O detection failed")

            // Plain-name support folder for SubTool
            let plainSupport = home.appendingPathComponent("Library/Application Support/SubTool", isDirectory: true)
            try fm.createDirectory(at: plainSupport, withIntermediateDirectories: true)
            try Data("prefs".utf8).write(to: plainSupport.appendingPathComponent("settings.json"))

            // Fake Homebrew Caskroom
            let caskroom = home.appendingPathComponent("Caskroom", isDirectory: true)
            try fm.createDirectory(at: caskroom.appendingPathComponent("sub-tool/1.2/SubTool.app"), withIntermediateDirectories: true)
            let caskMap = UninstallerScanner.homebrewCaskMap(roots: [caskroom])
            try expect(caskMap["subtool.app"] == "sub-tool", "Homebrew Caskroom mapping failed: \(caskMap)")

            var discSkipped: [SkippedItem] = []
            let discovered = UninstallerScanner.discoverApps(in: [paths.apps], skipped: &discSkipped, cancelled: { false })
            try expect(discovered.contains { $0.lastPathComponent == "SubTool.app" }, "subfolder app discovery missed SubTool.app")

            let assoc = UninstallerScanner.associations(for: "com.example.subtool", appName: "SubTool", bundleStem: "SubTool", ignoreList: [])
            try expect(assoc.contains { $0.path == plainSupport.path && $0.isDeepScanCandidate }, "plain-name association missing or not marked deep candidate")

            // Sentinel TrashWatcher detection
            let trashedCopy = AppPaths.trash.appendingPathComponent("SubTool.app", isDirectory: true)
            try? fm.removeItem(at: trashedCopy)
            try fm.copyItem(at: subApp, to: trashedCopy)
            let alerts = TrashWatcher.detectNewAppBundles(in: AppPaths.trash, newNames: ["SubTool.app"], ignoreList: [])
            try expect(alerts.count == 1 && alerts[0].bundleID == "com.example.subtool", "TrashWatcher failed to detect trashed app leftovers")
            try? fm.removeItem(at: trashedCopy)

            return "subfolder discovery, Mach-O arch, Caskroom map, plain-name match and Sentinel verified"
        }

        runner.test("App Updater parses Homebrew, Electron, GitHub Releases and honors Skip Version") {
            let brewJSON = """
            {"casks":[{"name":"raycast","installed_versions":["1.80.0"],"current_version":"1.85.2"}]}
            """
            let brew = UpdaterScanner.parseHomebrewOutdatedJSON(Data(brewJSON.utf8))
            try expect(brew["raycast"]?.currentVersion == "1.85.2", "Homebrew outdated JSON parse failed")

            let electronYML = """
            provider: github
            owner: ExampleOrg
            repo: CoolApp
            """
            let cfg = UpdaterScanner.parseElectronUpdateYML(electronYML)
            try expect(cfg?.provider == "github" && cfg?.owner == "ExampleOrg" && cfg?.repo == "CoolApp", "Electron app-update.yml parse failed")

            let latestMac = """
            version: 3.4.1
            path: CoolApp-3.4.1-arm64.zip
            releaseDate: '2026-11-10T12:00:00.000Z'
            """
            let macMeta = UpdaterScanner.parseElectronLatestMacYML(latestMac)
            try expect(macMeta?.version == "3.4.1" && macMeta?.path == "CoolApp-3.4.1-arm64.zip", "Electron latest-mac.yml parse failed")

            let filesYML = """
            version: 2.43.1
            files:
              - url: https://storage.example.test/builds/2.43.1/App.zip
                sha512: abc
                size: 241390574
            path: App.zip
            """
            let filesMeta = UpdaterScanner.parseElectronLatestMacYML(filesYML)
            try expect(filesMeta?.version == "2.43.1", "Electron files[] version parse failed")
            try expect(filesMeta?.downloadURL == "https://storage.example.test/builds/2.43.1/App.zip", "Electron files[].url parse failed")
            try expect(filesMeta?.size == 241_390_574, "Electron files[].size parse failed")

            try expect(UpdaterScanner.isLoopbackHost(URL(string: "http://localhost:8081")!), "localhost not detected as loopback")
            try expect(UpdaterScanner.isLoopbackHost(URL(string: "http://127.0.0.1:8081")!), "127.0.0.1 not detected as loopback")
            try expect(UpdaterScanner.isLoopbackHost(URL(string: "http://[::1]:8081")!), "::1 not detected as loopback")
            try expect(!UpdaterScanner.isLoopbackHost(URL(string: "https://example.test/manifest/")!), "remote host misclassified as loopback")
            try expect(!UpdaterScanner.isLoopbackHost(URL(string: "https://127.example.test/manifest/")!), "127.example.test misclassified as loopback")

            // End-to-end Electron scanner checks: arch-suffixed manifest fallback & loopback placeholder URL
            let electronApps = home.appendingPathComponent("Applications", isDirectory: true)
            let archFeedDir = home.appendingPathComponent("electron-arch-feed", isDirectory: true)
            try FileManager.default.createDirectory(at: archFeedDir, withIntermediateDirectories: true)
            try Data(filesYML.utf8).write(to: archFeedDir.appendingPathComponent("latest-\(UpdaterScanner.hostElectronArch)-mac.yml"))

            func makeElectronApp(_ name: String, bundleID: String, version: String, yml: String) throws -> URL {
                let contents = electronApps.appendingPathComponent("\(name).app/Contents", isDirectory: true)
                try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
                try FileManager.default.createDirectory(at: contents.appendingPathComponent("Resources"), withIntermediateDirectories: true)
                try Data("x".utf8).write(to: contents.appendingPathComponent("MacOS/\(name)"))
                let info: [String: Any] = [
                    "CFBundleIdentifier": bundleID,
                    "CFBundleName": name,
                    "CFBundleShortVersionString": version,
                    "CFBundleVersion": version,
                    "CFBundlePackageType": "APPL"
                ]
                try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                    .write(to: contents.appendingPathComponent("Info.plist"))
                try Data(yml.utf8).write(to: contents.appendingPathComponent("Resources/app-update.yml"))
                return contents.deletingLastPathComponent()
            }

            let archApp = try makeElectronApp(
                "ElectronArchFallback",
                bundleID: "com.test.electron.arch",
                version: "2.40.0",
                yml: "provider: generic\nurl: \(archFeedDir.absoluteString)\n"
            )
            let loopbackApp = try makeElectronApp(
                "ElectronLoopback",
                bundleID: "com.test.electron.loopback",
                version: "1.0.0",
                yml: "provider: generic\nurl: http://localhost:8081\n"
            )
            defer {
                try? FileManager.default.removeItem(at: archApp)
                try? FileManager.default.removeItem(at: loopbackApp)
            }
            try expect(
                UpdaterScanner.electronManifestNames(channel: nil, appURL: archApp) == ["latest-mac.yml", "latest-\(UpdaterScanner.hostElectronArch)-mac.yml"],
                "Electron manifest candidates wrong"
            )
            try expect(
                UpdaterScanner.electronManifestNames(channel: "latest-arm64", appURL: archApp) == ["latest-arm64-mac.yml"],
                "Electron explicit arch channel duplicated arch suffix"
            )
            let electronScan = runAsync {
                await UpdaterScanner.scan(extraFolders: [], ignoreList: [], progress: { _ in }, cancelled: { false })
            }
            let archRecord = electronScan.records.first { $0.bundleID == "com.test.electron.arch" }
            try expect(archRecord?.status == .available, "Electron arch fallback did not find update: \(archRecord?.errorMessage ?? "nil")")
            try expect(archRecord?.latestVersion == "2.43.1", "Electron arch fallback version wrong")
            try expect(archRecord?.downloadURL?.absoluteString == "https://storage.example.test/builds/2.43.1/App.zip", "Electron files[].url not used for downloadURL")
            let loopbackRecord = electronScan.records.first { $0.bundleID == "com.test.electron.loopback" }
            try expect(loopbackRecord?.status == .noChannel && loopbackRecord?.source == .electron, "Loopback Electron URL should report noChannel, not failed")

            let ghJSON = """
            {
              "tag_name": "v2.5.0",
              "draft": false,
              "prerelease": false,
              "html_url": "https://github.com/ExampleOrg/CoolApp/releases/tag/v2.5.0",
              "body": "Bug fixes and speed improvements",
              "published_at": "2026-12-01T10:00:00Z",
              "assets": [
                {"name": "CoolApp-win-x64.exe", "browser_download_url": "https://example.test/win.exe", "size": 5000},
                {"name": "CoolApp-2.5.0-arm64.dmg", "browser_download_url": "https://example.test/arm64.dmg", "size": 12000}
              ]
            }
            """
            let gh = UpdaterScanner.parseGitHubReleaseJSON(Data(ghJSON.utf8))
            try expect(gh?.version == "2.5.0", "GitHub version parse failed")
            try expect(gh?.downloadURL?.absoluteString == "https://example.test/arm64.dmg", "GitHub arm64 DMG preference failed")

            // Skip Version on UpdaterModel
            try MainActor.assumeIsolated {
                let settings = AppSettings(memoryDefaults: [:])
                let ignore = IgnoreListStore(fileURL: home.appendingPathComponent("updater-ignore.json"))
                let history = HistoryStore(fileURL: home.appendingPathComponent("updater-history.json"))
                let model = UpdaterModel(settings: settings, ignoreList: ignore, history: history)
                let rec = AppUpdateRecord(
                    bundleURL: home.appendingPathComponent("Applications/Cool.app"),
                    appName: "Cool",
                    bundleID: "com.example.cool",
                    currentVersion: "2.0.0",
                    currentBuild: "200",
                    latestVersion: "2.5.0",
                    latestBuild: nil,
                    status: .available,
                    source: .github
                )
                model.records = [rec]
                try expect(model.availableRecords.count == 1, "record should be available initially")
                model.skipVersion(rec)
                try expect(model.availableRecords.isEmpty && model.skippedVersionRecords.count == 1, "skipVersion did not hide record")
                model.unskipVersion(rec)
                try expect(model.availableRecords.count == 1 && model.skippedVersionRecords.isEmpty, "unskipVersion did not restore record")
            }
            return "Homebrew, Electron, GitHub parsers and Skip Version verified"
        }

        runner.test("Privacy/Extensions cover Brave, Arc and Zen, plus TCC categories and Security depth checks") {
            let fm = FileManager.default
            // Brave Chromium profile & extension
            let braveExt = home.appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser/Default/Extensions/bbbbbbbbbbbbbbbb/1.0.0", isDirectory: true)
            try fm.createDirectory(at: braveExt, withIntermediateDirectories: true)
            try Data("{\"name\":\"Brave Shield Helper\",\"version\":\"1.0.0\",\"manifest_version\":3}".utf8)
                .write(to: braveExt.appendingPathComponent("manifest.json"))
            try Data("cache".utf8).write(to: home.appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser/Default/Cookies"))

            // Zen Gecko profile & extension
            let zenProfile = home.appendingPathComponent("Library/Application Support/zen/Profiles/abc.default", isDirectory: true)
            try fm.createDirectory(at: zenProfile, withIntermediateDirectories: true)
            try Data("{\"addons\":[{\"id\":\"zen-ext@test\",\"type\":\"extension\",\"name\":\"Zen Tabs\",\"version\":\"1.1\",\"active\":true}]}".utf8)
                .write(to: zenProfile.appendingPathComponent("extensions.json"))
            try Data("cookies".utf8).write(to: zenProfile.appendingPathComponent("cookies.sqlite"))

            let privResult = PrivacyScanner.scan(ignoreList: [], progress: { _ in }, cancelled: { false })
            try expect(privResult.profiles.contains { $0.browser == .brave }, "Brave browser profile missed")
            try expect(privResult.profiles.contains { $0.browser == .zen }, "Zen Browser profile missed")
            try expect(privResult.tccCategories.count == 8, "expected 8 TCC permission categories")

            let extResult = ExtensionsScanner.scan(progress: { _ in }, cancelled: { false })
            try expect(extResult.records.contains { $0.host == "Brave Browser" && $0.name == "Brave Shield Helper" }, "Brave extension missed")
            try expect(extResult.records.contains { $0.host == "Zen Browser" && $0.name == "Zen Tabs" }, "Zen Browser extension missed")

            // Security checks: Screen Lock, Lockdown Mode, codesign status, LaunchAgent persistence diff
            try expect(SecurityReader.parseScreenLock(askForPassword: 0, delaySeconds: 0).status == .attention, "Screen Lock off should need attention")
            try expect(SecurityReader.parseScreenLock(askForPassword: 1, delaySeconds: 600).status == .attention, "Long lock delay should need attention")
            try expect(SecurityReader.parseScreenLock(askForPassword: 1, delaySeconds: 0).status == .good, "Immediate lock should be good")
            try expect(SecurityReader.parseScreenLock(askForPassword: nil, delaySeconds: nil).status == .info, "Managed lock should be info")
            try expect(SecurityReader.lockdownModeCheck(enabled: true).status == .good, "Lockdown Mode on should be good")
            try expect(SecurityReader.parseCodesignStatus(output: "code object is not signed at all", exitStatus: 1) == .unsigned, "unsigned codesign parse failed")
            try expect(SecurityReader.parseCodesignStatus(output: "Signature=adhoc\n", exitStatus: 0) == .adHoc, "ad-hoc codesign parse failed")
            try expect(SecurityReader.parseCodesignStatus(output: "Authority=Developer ID Application: Test\n", exitStatus: 0) == .signed(authority: "Developer ID Application: Test"), "Developer ID codesign parse failed")
            let added = SecurityReader.diffLaunchAgents(currentLabels: ["com.a", "com.b.new"], knownLabels: Set(["com.a"]))
            try expect(added == ["com.b.new"], "LaunchAgent persistence diff failed: \(added)")

            // String Catalog (.xcstrings -> nl.lproj/Localizable.strings) verification
            let priorLang = L10n.languageCode
            defer { L10n.languageCode = priorLang }
            L10n.languageCode = "nl"
            try expect(L10n.dutch.count >= 2000, "expected >= 2000 strings from String Catalog, got \(L10n.dutch.count)")
            try expect(L("Space Map") == "Ruimtekaart", "Space Map Dutch lookup failed: \(L("Space Map"))")
            try expect(L("Developer caches") == "Ontwikkelaarscaches", "Developer caches Dutch lookup failed")
            try expect(L("Skip This Version") == "Sla deze versie over", "Skip This Version Dutch lookup failed")

            return "Brave/Zen Privacy+Extensions, TCC, Security depth and String Catalog verified"
        }

        runner.test("ScanCacheStore persists, caps Space Maps, expires stale maps and clears cleanly") {
            let cacheDir = home.appendingPathComponent("test-scan-cache-store", isDirectory: true)
            let store = ScanCacheStore(directoryProvider: { cacheDir })
            let now = Date()
            var maps: [String: CachedSpaceMap] = [:]
            for idx in 0..<8 {
                let root = home.appendingPathComponent("map-cap-\(idx)", isDirectory: true)
                let node = DiskMapNode(path: root.path, name: root.lastPathComponent, size: Int64((idx + 1) * 1_000), fileCount: 1, isDirectory: true, isProtected: false, children: [])
                maps[root.path.lowercased()] = CachedSpaceMap(
                    rootPath: root.path,
                    node: node,
                    truncated: false,
                    skipped: [],
                    scannedAt: now.addingTimeInterval(Double(-idx * 3_600))
                )
            }
            store.saveSpaceMaps(maps)
            store.flush()
            let reloaded = store.loadSpaceMaps()
            try expect(reloaded.count == ScanCacheStore.maxCachedSpaceMaps, "expected \(ScanCacheStore.maxCachedSpaceMaps) cached maps, got \(reloaded.count)")
            try expect(reloaded[home.appendingPathComponent("map-cap-0").path.lowercased()] != nil, "newest space map should be retained")
            try expect(reloaded[home.appendingPathComponent("map-cap-7").path.lowercased()] == nil, "oldest space map beyond cap should be pruned")

            // Expired Space Map filtering
            let oldRoot = home.appendingPathComponent("map-expired", isDirectory: true)
            let oldNode = DiskMapNode(path: oldRoot.path, name: "map-expired", size: 500, fileCount: 1, isDirectory: true, isProtected: false, children: [])
            store.save([oldRoot.path.lowercased(): CachedSpaceMap(rootPath: oldRoot.path, node: oldNode, truncated: false, skipped: [], scannedAt: now.addingTimeInterval(-20 * 86_400))], for: .spaceMaps)
            store.flush()
            try expect(store.loadSpaceMaps().isEmpty, "expired space map was not filtered out")

            // Clear all
            let report = ScanReport(scannedAt: now, items: [], skipped: [], notes: ["ok"], duration: 0.1)
            store.save(CachedDiskReports(cleanupReport: report, largeFilesReport: nil, largeFileRootPath: nil, largeFileMinimumSizeMB: 100, largeFileIncludeLibrary: false), for: .diskReports)
            store.flush()
            try expect(store.load(CachedDiskReports.self, for: .diskReports)?.cleanupReport?.notes == ["ok"], "CachedDiskReports round-trip failed")
            store.clearAll()
            store.flush()
            try expect(store.load(CachedDiskReports.self, for: .diskReports) == nil, "clearAll did not remove cached reports")
            return "cache persistence, cap (\(ScanCacheStore.maxCachedSpaceMaps)), expiry and clearAll verified"
        }

        runner.test("DiskCleanupModel preserves per-mode reports, caches Space Map roots, filters Large Files live and syncs removals") {
            let fm = FileManager.default
            let cacheDir = home.appendingPathComponent("test-disk-cache", isDirectory: true)
            let store = ScanCacheStore(directoryProvider: { cacheDir })
            let rootA = home.appendingPathComponent("cache-map-a", isDirectory: true)
            let rootB = home.appendingPathComponent("cache-map-b", isDirectory: true)
            try fm.createDirectory(at: rootA, withIntermediateDirectories: true)
            try fm.createDirectory(at: rootB, withIntermediateDirectories: true)
            let clipURL = rootA.appendingPathComponent("clip.mov")
            let dmgURL = rootA.appendingPathComponent("installer.dmg")
            let zipURL = rootB.appendingPathComponent("archive.zip")
            try Data(repeating: 0x33, count: 1_400_000).write(to: clipURL)
            try Data(repeating: 0x44, count: 1_100_000).write(to: dmgURL)
            try Data(repeating: 0x55, count: 1_200_000).write(to: zipURL)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-240 * 86_400)], ofItemAtPath: clipURL.path)
            defer {
                try? fm.removeItem(at: rootA)
                try? fm.removeItem(at: rootB)
                try? fm.removeItem(at: cacheDir)
            }

            let errorMessage: String? = runOnMainActor {
                let settings = AppSettings(memoryDefaults: ["largeFileThresholdMB": 1])
                let ignore = IgnoreListStore(fileURL: home.appendingPathComponent("disk-cache-ignore.json"))
                let history = HistoryStore(fileURL: home.appendingPathComponent("disk-cache-history.json"))
                let disk = DiskCleanupModel(settings: settings, ignoreList: ignore, history: history, cacheStore: store)

                // 1. Cleanup scan
                await disk.runScan()
                guard disk.cleanupReport != nil else { return "cleanupReport missing after cleanup scan" }

                // 2. Large Files scan preserves cleanupReport
                disk.mode = .largeFiles
                disk.largeFileRoot = rootA
                disk.minimumSizeMB = 1
                await disk.runScan()
                guard disk.cleanupReport != nil else { return "cleanupReport was wiped by Large Files scan" }
                guard disk.largeFilesReport?.items.count == 2 else { return "expected 2 large files, got \(disk.largeFilesReport?.items.count ?? -1)" }

                // 3. Instant client-side Large Files filtering & sorting
                disk.largeFileType = .video
                let onlyVideos = disk.filteredItems(query: "")
                guard onlyVideos.count == 1 && onlyVideos[0].name == "clip.mov" else { return "video filter failed: \(onlyVideos.map(\.name))" }
                disk.largeFileType = .diskImage
                let onlyDMG = disk.filteredItems(query: "")
                guard onlyDMG.count == 1 && onlyDMG[0].name == "installer.dmg" else { return "disk image filter failed" }
                disk.largeFileType = .all
                disk.largeFileAge = .months6
                let onlyOld = disk.filteredItems(query: "")
                guard onlyOld.count == 1 && onlyOld[0].name == "clip.mov" else { return "age filter failed" }
                disk.largeFileAge = .any
                disk.largeFileSort = .name
                let byName = disk.filteredItems(query: "")
                guard byName.map(\.name) == ["clip.mov", "installer.dmg"] else { return "name sort failed: \(byName.map(\.name))" }

                // 4. Switching back to Cleanup keeps Large Files intact
                disk.selectCleanupMode()
                guard disk.mode == .cleanup && disk.report?.scannedAt == disk.cleanupReport?.scannedAt && disk.largeFilesReport != nil else {
                    return "selectCleanupMode did not preserve cleanup and large files reports"
                }

                // 5. Space Map caches multiple roots
                disk.mode = .spaceMap
                disk.spaceMapRoot = rootA
                await disk.runScan()
                disk.spaceMapRoot = rootB
                await disk.runScan()
                guard disk.isSpaceMapCached(for: rootA) && disk.isSpaceMapCached(for: rootB) else {
                    return "both Space Map roots should be cached"
                }

                // Instant cached switch back to rootA (no scan launched)
                disk.selectSpaceMapMode(root: rootA, forceRescan: false)
                guard !disk.isScanning && disk.spaceMapNode?.url.lastPathComponent == "cache-map-a" else {
                    return "cached Space Map root switch did not return immediately"
                }

                // 6. Cross-cache removal sync when clip.mov is trashed
                let fakeOutcome = OperationOutcome(
                    title: "Moved",
                    message: "Done",
                    results: [ItemResult(path: clipURL.path, name: "clip.mov", category: .largeFile, success: true, bytes: 1_400_000)],
                    bytes: 1_400_000
                )
                disk.apply(fakeOutcome, actionKey: "Move to Trash")
                guard disk.largeFilesReport?.items.contains(where: { $0.name == "clip.mov" }) == false else {
                    return "clip.mov was not pruned from largeFilesReport"
                }
                guard disk.spaceMapNode?.node(atPath: clipURL.path) == nil else {
                    return "clip.mov was not pruned from cached Space Map"
                }

                // 7. Cross-restart restore in a fresh DiskCleanupModel
                store.flush()
                let restored = DiskCleanupModel(settings: settings, ignoreList: ignore, history: history, cacheStore: store)
                guard restored.cleanupReport != nil else { return "restored model missing cleanupReport" }
                guard restored.largeFilesReport?.items.map(\.name) == ["installer.dmg"] else {
                    return "restored largeFilesReport wrong: \(restored.largeFilesReport?.items.map(\.name) ?? [])"
                }
                guard restored.isSpaceMapCached(for: rootA) && restored.isSpaceMapCached(for: rootB) else {
                    return "restored model missing cached Space Map roots"
                }
                restored.selectSpaceMapMode(root: rootA, forceRescan: false)
                guard restored.spaceMapNode?.node(atPath: clipURL.path) == nil else {
                    return "pruned clip.mov reappeared after reload"
                }
                return nil
            }
            if let errorMessage { throw TestFailure.failed(errorMessage) }
            return "per-mode preservation, live Large Files filtering, multi-root Space Maps and restart restore verified"
        }

        runner.test("Module models persist and restore across restarts while refreshing live disk state") {
            let fm = FileManager.default
            let cacheDir = home.appendingPathComponent("test-module-caches", isDirectory: true)
            let store = ScanCacheStore(directoryProvider: { cacheDir })
            let existingApp = home.appendingPathComponent("Applications/CacheRestoreApp.app", isDirectory: true)
            let vanishedApp = home.appendingPathComponent("Applications/VanishedApp.app", isDirectory: true)
            let existingFile = home.appendingPathComponent("Library/Caches/cache-restore-file.bin")
            let vanishedFile = home.appendingPathComponent("Library/Caches/cache-vanished-file.bin")
            try fm.createDirectory(at: existingApp.appendingPathComponent("Contents", isDirectory: true), withIntermediateDirectories: true)
            let appPlist: [String: Any] = [
                "CFBundleIdentifier": "com.test.cacherestore",
                "CFBundleName": "Cache Restore App",
                "CFBundleShortVersionString": "2.1",
                "CFBundleVersion": "21",
                "CFBundlePackageType": "APPL"
            ]
            try PropertyListSerialization.data(fromPropertyList: appPlist, format: .xml, options: 0)
                .write(to: existingApp.appendingPathComponent("Contents/Info.plist"))
            try fm.createDirectory(at: existingFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("cookie-data".utf8).write(to: existingFile)
            defer {
                try? fm.removeItem(at: cacheDir)
                try? fm.removeItem(at: existingApp)
                try? fm.removeItem(at: existingFile)
            }
            let now = Date()

            // Seed persisted payloads for all modules
            let maintItem = ScanItem.make(url: existingFile, category: .brokenPreference, size: 100, fingerprint: FileFingerprint(size: 100, modified: now, isDirectory: false), location: "Prefs", scope: .maintenance)
            store.save(ScanReport(scannedAt: now, items: [maintItem], skipped: [], notes: [], duration: 0.1), for: .maintenance)

            let privExisting = ScanItem.make(url: existingFile, category: .cookies, size: 1200, fingerprint: FileFingerprint(size: 1200, modified: now, isDirectory: false), location: "Opera", bundleID: "com.operasoftware.Opera", scope: .privacy)
            let privVanished = ScanItem.make(url: vanishedFile, category: .browserCache, size: 500, fingerprint: FileFingerprint(size: 500, modified: now, isDirectory: false), location: "Opera", bundleID: "com.operasoftware.Opera", scope: .privacy)
            store.save(CachedPrivacyScan(
                report: ScanReport(scannedAt: now, items: [privExisting, privVanished], skipped: [], notes: ["ok"], duration: 0.1),
                profiles: [BrowserProfileSummary(id: "opera|default", browser: .opera, profileName: "Default", root: existingFile.deletingLastPathComponent(), isRunning: true)],
                recentItems: [],
                tccCategories: [],
                notes: ["ok"]
            ), for: .privacy)

            let appKeep = AppRecord(bundleURL: existingApp, name: "Cache Restore App", version: "2.1", bundleID: "com.test.cacherestore", size: 20_000, isSystem: false, isRunning: true, vendorUninstaller: nil, accessError: nil, fingerprint: nil, associations: [privExisting, privVanished], source: "Applications")
            let appGone = AppRecord(bundleURL: vanishedApp, name: "Vanished", version: "1.0", bundleID: "com.test.gone", size: 10_000, isSystem: false, isRunning: false, vendorUninstaller: nil, accessError: nil, fingerprint: nil, associations: [], source: "Applications")
            store.save(CachedUninstallerScan(apps: [appKeep, appGone], skipped: [], notes: [], scannedAt: now), for: .uninstaller)

            // CacheRestoreApp.app on disk is version 2.1 (build 21); stale cache claims 1.0 with 2.1 available -> restore should auto-mark .upToDate!
            let updApp = AppUpdateRecord(bundleURL: existingApp, appName: "Cache Restore App", bundleID: "com.test.cacherestore", currentVersion: "1.0", currentBuild: "10", latestVersion: "2.1", latestBuild: "21", status: .available, source: .sparkle, isRunning: true)
            let updGone = AppUpdateRecord(bundleURL: vanishedApp, appName: "Vanished", bundleID: "com.test.gone", currentVersion: "1.0", currentBuild: "1", latestVersion: "2.0", latestBuild: "2", status: .available, source: .github)
            store.save(CachedUpdaterScan(records: [updApp, updGone], skipped: [], notes: [], scannedAt: now), for: .updater)

            let extRec = ExtensionRecord(id: "brave|default|ext1", name: "Shield", provider: "Brave", host: "Brave Browser", version: "1.0", enabled: true, kind: .chromium, path: nil, managementURL: "brave://extensions", note: "Default")
            store.save(CachedExtensionsScan(records: [extRec], skipped: [], notes: [], profiles: ["Brave Browser — Default"], scannedAt: now), for: .extensions)

            let loginRec = LoginRecord(id: "agent|com.test.good", name: "com.test.good", publisher: "Test", source: .userLaunchAgent, manageability: .manageable, status: "Enabled", path: nil, identifier: "com.test.good", detail: nil, enabled: true)
            store.save(CachedLoginItemsScan(records: [loginRec], skipped: [], notes: [], readableBackgroundItems: true, scannedAt: now), for: .loginItems)
            store.flush()

            try MainActor.assumeIsolated {
                let settings = AppSettings(memoryDefaults: [:])
                let ignore = IgnoreListStore(fileURL: home.appendingPathComponent("mod-ignore.json"))
                let history = HistoryStore(fileURL: home.appendingPathComponent("mod-history.json"))

                let maint = MaintenanceModel(settings: settings, ignoreList: ignore, history: history, cacheStore: store)
                try expect(maint.items.count == 1, "MaintenanceModel failed to restore cached report")

                let priv = PrivacyModel(settings: settings, ignoreList: ignore, history: history, cacheStore: store)
                try expect(priv.items.count == 1 && priv.items[0].path == existingFile.path, "PrivacyModel should keep existing file and drop vanished file")
                try expect(priv.profiles.first?.isRunning == false, "PrivacyModel should refresh live isRunning state on restore")

                let uninst = UninstallerModel(settings: settings, ignoreList: ignore, history: history, cacheStore: store)
                try expect(uninst.apps.count == 1 && uninst.apps[0].bundleID == "com.test.cacherestore", "UninstallerModel should drop vanished app bundle")
                try expect(uninst.apps[0].isRunning == false, "UninstallerModel should refresh live isRunning state")
                try expect(uninst.apps[0].associations.count == 1, "UninstallerModel should prune vanished associations on restore")

                let upd = UpdaterModel(settings: settings, ignoreList: ignore, history: history, cacheStore: store)
                try expect(upd.records.count == 1 && upd.records[0].bundleID == "com.test.cacherestore", "UpdaterModel should drop vanished app")
                try expect(upd.records[0].currentVersion == "2.1" && upd.records[0].status == .upToDate, "UpdaterModel should reconcile externally upgraded app to .upToDate")

                let ext = ExtensionsModel(settings: settings, ignoreList: ignore, cacheStore: store)
                try expect(ext.records.count == 1 && ext.records[0].host == "Brave Browser", "ExtensionsModel failed to restore cache")

                let login = LoginItemsModel(settings: settings, history: history, cacheStore: store)
                try expect(login.records.count == 1 && login.readableBackgroundItems, "LoginItemsModel failed to restore cache")
            }
            return "all 6 module models restored accurately with live disk/running reconciliation"
        }

        runner.test("Organizer safety guards, offline scanner, duplicate detection and rule strategies") {
            let fm = FileManager.default
            let orgRoot = home.appendingPathComponent("org-test-downloads", isDirectory: true)
            let gitRoot = home.appendingPathComponent("org-test-git-repo", isDirectory: true)
            let ignoredDir = home.appendingPathComponent("org-test-ignored", isDirectory: true)
            let symlinkRoot = home.appendingPathComponent("org-test-link", isDirectory: true)
            try fm.createDirectory(at: orgRoot, withIntermediateDirectories: true)
            try fm.createDirectory(at: gitRoot.appendingPathComponent(".git", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: symlinkRoot, withDestinationURL: orgRoot)
            defer {
                try? fm.removeItem(at: orgRoot)
                try? fm.removeItem(at: gitRoot)
                try? fm.removeItem(at: ignoredDir)
                try? fm.removeItem(at: symlinkRoot)
            }

            // Protected roots must be refused
            try expect(OrganizerSafety.validateRoot(URL(fileURLWithPath: "/System")) != nil, "/System should be refused")
            try expect(OrganizerSafety.validateRoot(home) != nil, "Home root itself should be refused")
            try expect(OrganizerSafety.validateRoot(home.appendingPathComponent("Library")) != nil, "~/Library should be refused")
            try expect(OrganizerSafety.validateRoot(home.appendingPathComponent("Applications")) != nil, "~/Applications should be refused")
            try expect(OrganizerSafety.validateRoot(gitRoot) != nil, "Git repository root should be refused")
            try expect(OrganizerSafety.validateRoot(symlinkRoot) != nil, "Symlink root should be refused")
            try expect(OrganizerSafety.validateRoot(ignoredDir, ignoreList: [ignoredDir.path]) != nil, "Ignored root should be refused")
            try expect(OrganizerSafety.validateRoot(orgRoot) == nil, "Normal folder should be allowed")

            // Populate realistic messy folder
            let shot = orgRoot.appendingPathComponent("Screenshot 2026-12-20 at 10.00.00.png")
            let dmg = orgRoot.appendingPathComponent("Purr-1.9.0.dmg")
            let zip = orgRoot.appendingPathComponent("backup.zip")
            let pdfOrig = orgRoot.appendingPathComponent("invoice.pdf")
            let pdfDup = orgRoot.appendingPathComponent("invoice-copy.pdf")
            let code = orgRoot.appendingPathComponent("helper.swift")
            let unknown = orgRoot.appendingPathComponent("mystery.xyz")
            let ignoredFile = orgRoot.appendingPathComponent("keep-me.pdf")
            let symFile = orgRoot.appendingPathComponent("sym.pdf")
            let nestedProject = orgRoot.appendingPathComponent("my-project", isDirectory: true)

            try Data("png-bytes".utf8).write(to: shot)
            try Data("dmg-bytes".utf8).write(to: dmg)
            try Data("zip-bytes".utf8).write(to: zip)
            let identicalPDF = Data("IDENTICAL-INVOICE-PAYLOAD-12345".utf8)
            try identicalPDF.write(to: pdfOrig)
            try identicalPDF.write(to: pdfDup)
            try Data("let x = 1".utf8).write(to: code)
            try Data("unknown-bytes".utf8).write(to: unknown)
            try Data("ignored-bytes".utf8).write(to: ignoredFile)
            try fm.createSymbolicLink(at: symFile, withDestinationURL: pdfOrig)
            try fm.createDirectory(at: nestedProject.appendingPathComponent(".git", isDirectory: true), withIntermediateDirectories: true)
            try Data("readme".utf8).write(to: nestedProject.appendingPathComponent("README.md"))

            // Make pdfOrig older so it reliably wins as primary copy over pdfDup
            let olderDate = Date(timeIntervalSince1970: 1_760_000_000)
            let newerDate = Date(timeIntervalSince1970: 1_765_000_000)
            try fm.setAttributes([.modificationDate: olderDate], ofItemAtPath: pdfOrig.path)
            try fm.setAttributes([.modificationDate: newerDate], ofItemAtPath: pdfDup.path)
            try fm.setAttributes([.modificationDate: olderDate], ofItemAtPath: shot.path)
            try fm.setAttributes([.modificationDate: olderDate], ofItemAtPath: dmg.path)
            try fm.setAttributes([.modificationDate: olderDate], ofItemAtPath: zip.path)
            try fm.setAttributes([.modificationDate: olderDate], ofItemAtPath: code.path)
            try fm.setAttributes([.modificationDate: olderDate], ofItemAtPath: unknown.path)

            guard let snapshot = OrganizerScanner.scan(
                root: orgRoot,
                includeSubfolders: true,
                ignoreList: [ignoredFile.path],
                progress: { _ in },
                cancelled: { false }
            ) else {
                throw TestFailure.failed("OrganizerScanner returned nil")
            }

            try expect(snapshot.items.count == 7, "expected 7 eligible files, got \(snapshot.items.count): \(snapshot.items.map(\.name))")
            try expect(snapshot.duplicateGroupCount == 1, "expected 1 exact duplicate group, got \(snapshot.duplicateGroupCount)")
            try expect(snapshot.skipped.count >= 3, "expected skipped entries for ignored file, symlink, and git project")
            try expect(!snapshot.items.contains { $0.name == "README.md" }, "nested Git project file should never be scanned")
            try expect(!snapshot.items.contains { $0.name == "keep-me.pdf" }, "ignored file should be skipped")
            try expect(!snapshot.items.contains { $0.name == "sym.pdf" }, "symlink should be skipped")

            // Strategy 1: Smart Tidy (leaves unknown in place, isolates duplicate)
            let tidyPlan = OrganizerOfflinePlanner.buildPlan(from: snapshot, options: OfflineRuleOptions(strategy: .tidyDownloads, groupByYearMonth: false, isolateDuplicates: true, leaveRecentToday: false, leaveUnknownInPlace: true, includeSubfolders: true))
            let tidyByName = Dictionary(uniqueKeysWithValues: tidyPlan.operations.map { ($0.originalName, $0) })
            try expect(tidyByName["Screenshot 2026-12-20 at 10.00.00.png"]?.targetFolderRelative == "Screenshots", "screenshot misclassified")
            try expect(tidyByName["Purr-1.9.0.dmg"]?.targetFolderRelative == "Installers", "installer misclassified")
            try expect(tidyByName["backup.zip"]?.targetFolderRelative == "Archives", "archive misclassified")
            try expect(tidyByName["invoice.pdf"]?.targetFolderRelative == "Documents", "primary pdf misclassified")
            try expect(tidyByName["invoice-copy.pdf"]?.targetFolderRelative == "Duplicates", "duplicate pdf not isolated")
            try expect(tidyByName["helper.swift"]?.targetFolderRelative == "Code & Data", "code file misclassified")
            try expect(tidyByName["mystery.xyz"] == nil, "unknown file should stay in place when leaveUnknownInPlace=true")

            // Strategy 2: Exact Duplicates Only
            let dupPlan = OrganizerOfflinePlanner.buildPlan(from: snapshot, options: OfflineRuleOptions(strategy: .duplicatesOnly))
            try expect(dupPlan.operations.count == 1 && dupPlan.operations[0].originalName == "invoice-copy.pdf", "duplicatesOnly should propose only invoice-copy.pdf")

            // Strategy 3: By Date (YYYY/YYYY-MM)
            let datePlan = OrganizerOfflinePlanner.buildPlan(from: snapshot, options: OfflineRuleOptions(strategy: .byDate, isolateDuplicates: false))
            try expect(datePlan.operations.count == 7, "byDate should cover all 7 files")
            try expect(datePlan.operations.allSatisfy { $0.targetFolderRelative.contains("/") }, "byDate should produce YYYY/YYYY-MM folders")

            // Dutch localization check
            let priorLang = L10n.languageCode
            defer { L10n.languageCode = priorLang }
            L10n.languageCode = "nl"
            try expect(L("Folder Organizer") == "Mapordening", "Dutch Folder Organizer mismatch: \(L("Folder Organizer"))")
            try expect(L("AI Assistant") == "AI-assistent", "Dutch AI Assistant mismatch")
            try expect(L("Offline Rules") == "Offline regels", "Dutch Offline Rules mismatch")

            return "root protection, scanner, SHA-256 duplicates, strategies and Dutch strings verified"
        }

        runner.test("Organizer apply re-validates fingerprints, avoids overwrites, persists Undo journal and reverts cleanly") {
            let fm = FileManager.default
            let root = home.appendingPathComponent("org-apply-undo-test", isDirectory: true)
            let historyFile = home.appendingPathComponent("org-undo-store-test.json")
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer {
                try? fm.removeItem(at: root)
                try? fm.removeItem(at: historyFile)
            }

            let dmg = root.appendingPathComponent("App.dmg")
            let doc = root.appendingPathComponent("notes.pdf")
            let mutated = root.appendingPathComponent("mutated.zip")
            try Data("dmg".utf8).write(to: dmg)
            try Data("pdf".utf8).write(to: doc)
            try Data("zip-v1".utf8).write(to: mutated)

            guard let snapshot = OrganizerScanner.scan(root: root, includeSubfolders: false, ignoreList: [], progress: { _ in }, cancelled: { false }) else {
                throw TestFailure.failed("scan returned nil")
            }
            let plan = OrganizerOfflinePlanner.buildPlan(from: snapshot, options: OfflineRuleOptions(strategy: .tidyDownloads))
            try expect(plan.operations.count == 3, "expected 3 planned moves, got \(plan.operations.count)")

            // Mutate mutated.zip on disk after planning -> Executor MUST skip it safely!
            try Data("zip-v2-changed-size".utf8).write(to: mutated)

            let applied = OrganizerExecutor.apply(operations: plan.operations, rootURL: root, sourceLabel: "Offline · Smart Tidy")
            try expect(applied.outcome.successCount == 2, "expected 2 moves succeeded, got \(applied.outcome.successCount)")
            try expect(applied.outcome.skippedCount == 1, "expected 1 skipped mutated file, got \(applied.outcome.skippedCount)")
            try expect(fm.fileExists(atPath: root.appendingPathComponent("Installers/App.dmg").path), "App.dmg not moved")
            try expect(fm.fileExists(atPath: root.appendingPathComponent("Documents/notes.pdf").path), "notes.pdf not moved")
            try expect(fm.fileExists(atPath: mutated.path), "mutated.zip should stay untouched")
            guard let batch = applied.batch else { throw TestFailure.failed("expected recorded OrganizerBatch") }
            try expect(batch.createdDirectories.count == 2, "expected 2 created directories recorded")

            // Persist and reload via OrganizerUndoStore
            try MainActor.assumeIsolated {
                let store = OrganizerUndoStore(fileURL: historyFile)
                store.record(batch)
                let reloaded = OrganizerUndoStore(fileURL: historyFile)
                try expect(reloaded.batches.count == 1 && reloaded.batches[0].id == batch.id, "OrganizerUndoStore round-trip failed")
            }

            // Drop a Finder .DS_Store inside Installers/ (should still be removed on undo)
            // and drop a real user file inside Documents/ (Documents/ must be preserved on undo!)
            try Data("ds".utf8).write(to: root.appendingPathComponent("Installers/.DS_Store"))
            let userAdded = root.appendingPathComponent("Documents/user-added.txt")
            try Data("keep".utf8).write(to: userAdded)

            // Undo batch
            let undone = OrganizerExecutor.undo(batch: batch)
            try expect(undone.fullyUndone && undone.outcome.successCount == 2, "expected full undo of 2 files")
            try expect(fm.fileExists(atPath: dmg.path) && fm.fileExists(atPath: doc.path), "files were not restored to original paths")
            try expect(!fm.fileExists(atPath: root.appendingPathComponent("Installers").path), "Installers folder (only .DS_Store) should be cleaned up on Undo")
            try expect(fm.fileExists(atPath: userAdded.path), "Documents/user-added.txt must be preserved on Undo")

            // Conflict protection on Undo: if original path is occupied, Undo must NOT overwrite it
            let applied2 = OrganizerExecutor.apply(operations: [plan.operations.first(where: { $0.originalName == "App.dmg" })!], rootURL: root, sourceLabel: "Test")
            guard let batch2 = applied2.batch else { throw TestFailure.failed("second apply failed") }
            try Data("new-occupant".utf8).write(to: dmg)
            let undoConflict = OrganizerExecutor.undo(batch: batch2)
            try expect(!undoConflict.fullyUndone && undoConflict.outcome.successCount == 0, "Undo must skip when original path is occupied")
            try expect((try? String(contentsOf: dmg, encoding: .utf8)) == "new-occupant", "Undo overwrote occupant file!")

            // Fingerprint protection on Undo: if moved file was modified after organize, Undo MUST skip it safely
            try fm.removeItem(at: dmg)
            let movedDmg = root.appendingPathComponent("Installers/App.dmg")
            try Data("dmg-modified-after-organize".utf8).write(to: movedDmg)
            let undoModified = OrganizerExecutor.undo(batch: batch2)
            try expect(!undoModified.fullyUndone && undoModified.outcome.successCount == 0, "Undo must skip files modified after organize")
            try expect(!fm.fileExists(atPath: dmg.path) && fm.fileExists(atPath: movedDmg.path), "Undo moved a modified file")
            return "fingerprint check, Undo persistence, empty/non-empty dir cleanup and conflict safety verified"
        }

        runner.test("AI Organizer client, DeepSeek deepseek-flash / Ollama mocks, metadata-only manifest, SSE streaming and security validator") {
            let fm = FileManager.default
            let root = home.appendingPathComponent("org-ai-test", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: root) }

            let f1 = root.appendingPathComponent("acme_2026_03.pdf")
            let f2 = root.appendingPathComponent("vacation_photo.jpg")
            let f3 = root.appendingPathComponent("random.txt")
            let fNoExt = root.appendingPathComponent("README")
            let fSensitive1 = root.appendingPathComponent("google-services.json")
            let fSensitive2 = root.appendingPathComponent("server.pem")
            let fSensitive3 = root.appendingPathComponent("prod.env")
            let protectedBundle = root.appendingPathComponent("Sample.app", isDirectory: true)
            let protectedGit = root.appendingPathComponent("nested-repo", isDirectory: true)
            let ignoredSubdir = root.appendingPathComponent("PrivateVault", isDirectory: true)
            let secretBody = "SUPER_SECRET_BODY_DO_NOT_UPLOAD_987654"
            try Data(secretBody.utf8).write(to: f1)
            try Data("jpg-bytes".utf8).write(to: f2)
            try Data("txt-bytes".utf8).write(to: f3)
            try Data("readme-bytes".utf8).write(to: fNoExt)
            try Data("{\"project_id\":\"secret\"}".utf8).write(to: fSensitive1)
            try Data("PRIVATE KEY".utf8).write(to: fSensitive2)
            try Data("API_KEY=123".utf8).write(to: fSensitive3)
            try fm.createDirectory(at: protectedBundle, withIntermediateDirectories: true)
            try fm.createDirectory(at: protectedGit.appendingPathComponent(".git", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: ignoredSubdir, withIntermediateDirectories: true)

            // Defaults & Keychain host-scoped isolation
            try MainActor.assumeIsolated {
                let s = AppSettings(memoryDefaults: [:])
                try expect(!s.aiOrganizerEnabled, "AI Organizer must default OFF")
                try expect(!s.aiAllowRenames, "AI renames must default OFF")
                try expect(s.aiProviderPreset == .deepseek && s.aiModel == "deepseek-flash", "DeepSeek preset defaults mismatch")
            }
            AIKeychainStore.clearAllKeys()
            try expect(!AIKeychainStore.hasKey(for: .deepseek), "Keychain should start empty")
            try expect(AIKeychainStore.saveKey("sk-test-1234", for: .deepseek), "Keychain save failed")
            try expect(AIKeychainStore.loadKey(for: .deepseek) == "sk-test-1234", "Keychain load mismatch")
            try expect(AIKeychainStore.saveKey("sk-host-a", for: .custom, host: "a.example"), "Custom host A save failed")
            try expect(AIKeychainStore.loadKey(for: .custom, host: "a.example") == "sk-host-a", "Custom host A load failed")
            try expect(AIKeychainStore.loadKey(for: .custom, host: "b.example") == nil, "Custom host key leaked across hosts!")
            AIKeychainStore.deleteKey(for: .deepseek)
            try expect(!AIKeychainStore.hasKey(for: .deepseek), "Keychain delete failed")
            AIKeychainStore.clearAllKeys()
            try expect(!AIKeychainStore.hasKey(for: .custom, host: "a.example"), "clearAllKeys did not wipe custom host key")

            // Transport, URL & host-pinning security
            let insecureRemote = AIConfiguration(preset: .deepseek, baseURL: "http://api.deepseek.com", model: "deepseek-flash", apiKey: "sk-x")
            try expect(!insecureRemote.isTransportAllowed && !insecureRemote.isLocalEndpoint, "Remote HTTP must be rejected")
            let urlWithCreds = AIConfiguration(preset: .custom, baseURL: "https://user:pass@openrouter.ai/api/v1", model: "m", apiKey: "sk-x")
            try expect(urlWithCreds.parsedBaseURL == nil, "URL with embedded user:pass must be rejected")
            let urlWithQuery = AIConfiguration(preset: .custom, baseURL: "https://openrouter.ai/api/v1?foo=bar", model: "m", apiKey: "sk-x")
            try expect(urlWithQuery.parsedBaseURL == nil, "URL with query string must be rejected")
            let spoofedDeepSeek = AIConfiguration(preset: .deepseek, baseURL: "https://evil.example.com", model: "deepseek-flash", apiKey: "sk-x")
            try expect(!spoofedDeepSeek.isHostAllowedForPreset, "DeepSeek preset must reject non-DeepSeek hosts")
            var hostMismatchThrown = false
            do { try AIClient.validate(spoofedDeepSeek) } catch AIClientError.hostMismatchForPreset { hostMismatchThrown = true }
            try expect(hostMismatchThrown, "validate() must throw hostMismatchForPreset for spoofed DeepSeek host")

            let secureDeepSeek = AIConfiguration(preset: .deepseek, baseURL: "https://api.deepseek.com", model: "deepseek-flash", apiKey: "sk-secret-key-999")
            try expect(secureDeepSeek.isTransportAllowed && !secureDeepSeek.isLocalEndpoint && secureDeepSeek.isHostAllowedForPreset, "DeepSeek HTTPS should be valid")
            try expect(secureDeepSeek.chatCompletionsURL()?.absoluteString == "https://api.deepseek.com/chat/completions", "DeepSeek URL normalization failed")
            let localOllama = AIConfiguration(preset: .ollama, baseURL: "http://127.0.0.1:11434/v1", model: "qwen3:8b", apiKey: nil)
            try expect(localOllama.isTransportAllowed && localOllama.isLocalEndpoint, "Local Ollama HTTP should be valid")

            // Metadata-only manifest check: zero file contents, zero home path, protected folders hidden, sensitive filenames excluded on cloud
            guard let snapshot = OrganizerScanner.scan(root: root, includeSubfolders: false, ignoreList: [ignoredSubdir.path], progress: { _ in }, cancelled: { false }) else {
                throw TestFailure.failed("scan returned nil")
            }
            try expect(!snapshot.existingSubfolders.contains("Sample.app"), "Protected .app bundle leaked into existingSubfolders")
            try expect(!snapshot.existingSubfolders.contains("nested-repo"), "Protected Git repo leaked into existingSubfolders")
            try expect(!snapshot.existingSubfolders.contains("PrivateVault"), "Ignored folder leaked into existingSubfolders")

            let preview = OrganizerAIPlanner.buildPayloadPreview(snapshot: snapshot, configuration: secureDeepSeek, allowRenames: false)
            try expect(!preview.manifestJSON.contains(secretBody), "File contents leaked into AI manifest!")
            try expect(!preview.manifestJSON.contains(home.path), "Home directory path leaked into AI manifest!")
            try expect(preview.excludedSensitiveCount == 3, "expected 3 sensitive files excluded from cloud manifest, got \(preview.excludedSensitiveCount)")
            try expect(!preview.manifestJSON.contains("google-services.json"), "google-services.json leaked into cloud manifest!")
            try expect(!preview.manifestJSON.contains("server.pem"), "server.pem leaked into cloud manifest!")
            try expect(!preview.manifestJSON.contains("prod.env"), "prod.env leaked into cloud manifest!")
            try expect(preview.itemCount == 4, "expected 4 non-sensitive manifest items, got \(preview.itemCount)")

            // Local Ollama defaults to keeping all items locally without cloud exclusion
            let localPreview = OrganizerAIPlanner.buildPayloadPreview(snapshot: snapshot, configuration: localOllama, allowRenames: false)
            try expect(localPreview.excludedSensitiveCount == 0 && localPreview.itemCount == 7, "local preview should keep all 7 local items")

            // Strict validator: blocks traversal, absolute path, BiDi spoof, bundle folder, Git repo destination, ignored destination, excluded sensitive ID, extensionless rename adding extension
            let sensitiveItemID = snapshot.items.first(where: { $0.name == "google-services.json" })!.id
            let noExtItemID = snapshot.items.first(where: { $0.name == "README" })!.id
            let pdfItemID = snapshot.items.first(where: { $0.name == "acme_2026_03.pdf" })!.id
            let jpgItemID = snapshot.items.first(where: { $0.name == "vacation_photo.jpg" })!.id
            let txtItemID = snapshot.items.first(where: { $0.name == "random.txt" })!.id

            try expect(OrganizerSafety.sanitizeTargetFolder("Docs\u{202E}fdp") == nil, "BiDi override folder must be blocked")
            try expect(OrganizerSafety.sanitizeTargetFolder("Trap.app") == nil, "Bundle suffix folder (.app) must be blocked")
            try expect(OrganizerSafety.sanitizeFileName("README.command", originalName: "README") == nil, "Adding extension to extensionless file must be blocked")
            try expect(OrganizerSafety.sanitizeFileName("doc\u{202E}fdp.pdf", originalName: "acme_2026_03.pdf") == nil, "BiDi spoof filename must be blocked")

            let hostileJSON = """
            {
              "summary": "Grouped files\\u202E",
              "operations": [
                { "id": \(pdfItemID), "targetFolder": "Finance/2026 Invoices", "newName": "Acme-March.exe", "reason": "March invoice", "confidence": "high" },
                { "id": \(pdfItemID), "targetFolder": "DuplicateID", "reason": "Dup", "confidence": "high" },
                { "id": \(jpgItemID), "targetFolder": "nested-repo", "reason": "Into Git repo", "confidence": "high" },
                { "id": \(txtItemID), "targetFolder": "PrivateVault", "reason": "Into ignored folder", "confidence": "high" },
                { "id": \(noExtItemID), "targetFolder": "Docs", "newName": "README.command", "reason": "Add executable ext", "confidence": "high" },
                { "id": \(sensitiveItemID), "targetFolder": "Secrets", "reason": "Not in approved payload", "confidence": "high" },
                { "id": 9999, "targetFolder": "Ghost", "reason": "Hallucinated ID", "confidence": "low" }
              ]
            }
            """
            let planNoRename = try OrganizerAIPlanner.validateAndBuildPlan(
                jsonText: hostileJSON,
                snapshot: snapshot,
                allowRenames: false,
                sourceLabel: "AI · deepseek-flash",
                ignoreList: [ignoredSubdir.path],
                allowedItemIDs: preview.includedItemIDs
            )
            try expect(planNoRename.operations.count == 2, "expected 2 safe operations (pdf + README), got \(planNoRename.operations.count)")
            try expect(planNoRename.operations.first(where: { $0.itemID == pdfItemID })?.targetFolderRelative == "Finance/2026 Invoices", "target folder wrong")
            try expect(planNoRename.operations.first(where: { $0.itemID == pdfItemID })?.targetName == "acme_2026_03.pdf", "rename should be ignored when allowRenames=false")
            try expect(!planNoRename.summary.contains("\u{202E}"), "BiDi char was not stripped from summary")
            try expect(planNoRename.rejectedAICount == 5, "expected 5 rejected unsafe suggestions, got \(planNoRename.rejectedAICount): \(planNoRename.rejectedAIReasons)")

            // With allowRenames=true, extension swap (.exe) must preserve .pdf AND extensionless README must stay extensionless!
            let planWithRename = try OrganizerAIPlanner.validateAndBuildPlan(
                jsonText: hostileJSON,
                snapshot: snapshot,
                allowRenames: true,
                sourceLabel: "AI · deepseek-flash",
                ignoreList: [ignoredSubdir.path],
                allowedItemIDs: preview.includedItemIDs
            )
            try expect(planWithRename.operations.first(where: { $0.itemID == pdfItemID })?.targetName == "Acme-March.pdf", "extension swap should preserve .pdf")
            try expect(planWithRename.operations.first(where: { $0.itemID == noExtItemID })?.targetName == "README", "extensionless file must not gain .command extension")

            // Mocked SSE streaming DeepSeek response + live progress callbacks + thinking:disabled verification
            let mockConfig = URLSessionConfiguration.ephemeral
            mockConfig.protocolClasses = [MockAIProtocol.self]
            let mockSession = URLSession(configuration: mockConfig)

            var sawDisableThinking = false
            let sseBody = [
                "data: {\"model\":\"deepseek-flash\",\"choices\":[{\"delta\":{\"reasoning_content\":\"checking files\"}}]}",
                "data: {\"model\":\"deepseek-flash\",\"choices\":[{\"delta\":{\"content\":\"{\\\"summary\\\":\\\"Sorted by topic\\\",\"}}]}",
                "data: {\"model\":\"deepseek-flash\",\"choices\":[{\"delta\":{\"content\":\"\\\"operations\\\":[{\\\"id\\\":\(pdfItemID),\\\"targetFolder\\\":\\\"Finance\\\",\\\"reason\\\":\\\"Invoice PDF\\\",\\\"confidence\\\":\\\"high\\\"}]}\"}}]}",
                "data: {\"model\":\"deepseek-flash\",\"usage\":{\"prompt_tokens\":120,\"completion_tokens\":45},\"choices\":[]}",
                "data: [DONE]",
                ""
            ].joined(separator: "\n")

            MockAIProtocol.handler = { req in
                if let bodyData = readRequestBody(req),
                   let obj = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
                   let thinking = obj["thinking"] as? [String: Any],
                   (thinking["type"] as? String) == "disabled" {
                    sawDisableThinking = true
                }
                let response = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
                return (response, Data(sseBody.utf8))
            }
            final class StreamProgressProbe: @unchecked Sendable {
                private let lock = NSLock()
                var sawStreamingConnected = false
                var sawDetectedOps = 0
                func record(_ ev: AIClientProgress) {
                    lock.lock()
                    defer { lock.unlock() }
                    if case .connected(200, true) = ev { sawStreamingConnected = true }
                    if case .receiving(_, let ops, _) = ev { sawDetectedOps = max(sawDetectedOps, ops) }
                }
            }
            let probe = StreamProgressProbe()
            let generatedTuple: (plan: OrganizerPlan, completion: AICompletionResult) = try runAsyncThrowing {
                try await OrganizerAIPlanner.generatePlanWithCompletion(
                    preview: preview,
                    snapshot: snapshot,
                    ignoreList: [ignoredSubdir.path],
                    session: mockSession,
                    onProgress: { ev in probe.record(ev) }
                )
            }
            try expect(sawDisableThinking, "DeepSeek request did not disable default thinking mode")
            try expect(probe.sawStreamingConnected && generatedTuple.completion.wasStreaming, "SSE streaming progress was not received")
            try expect(probe.sawDetectedOps >= 1, "Live operation counter did not detect streamed targetFolder")
            try expect(generatedTuple.plan.isAIGenerated && generatedTuple.plan.operations.count == 1 && generatedTuple.plan.operations[0].targetFolderRelative == "Finance", "DeepSeek SSE plan failed")
            try expect(generatedTuple.plan.promptTokens == 120 && generatedTuple.plan.completionTokens == 45, "SSE token usage parsing failed")

            // Redirect blocking + secret redaction in error bodies
            MockAIProtocol.handler = { req in
                let resp = HTTPURLResponse(url: req.url!, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": "http://evil.example/steal"])!
                return (resp, Data())
            }
            var blockedRedirect = false
            do {
                let _: AICompletionResult = try runAsyncThrowing {
                    try await AIClient.completeJSON(configuration: secureDeepSeek, systemPrompt: "s", userPrompt: "u", session: mockSession)
                }
            } catch AIClientError.redirectBlocked {
                blockedRedirect = true
            }
            try expect(blockedRedirect, "HTTP 302 redirect must be blocked")

            MockAIProtocol.handler = { req in
                let resp = HTTPURLResponse(url: req.url!, statusCode: 400, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                return (resp, Data("{\"error\":{\"message\":\"Bad request with sk-secret-key-999\"}}".utf8))
            }
            var redactedError = false
            do {
                let _: AICompletionResult = try runAsyncThrowing {
                    try await AIClient.completeJSON(configuration: secureDeepSeek, systemPrompt: "s", userPrompt: "u", session: mockSession)
                }
            } catch AIClientError.httpError(_, let detail) {
                redactedError = !detail.contains("sk-secret-key-999") && detail.contains("[REDACTED]")
            }
            try expect(redactedError, "API key was not redacted from HTTP error detail")

            // Ollama fallback: first request with response_format returns 400 -> auto-retry without response_format succeeds
            var ollamaCalls = 0
            MockAIProtocol.handler = { req in
                ollamaCalls += 1
                if ollamaCalls == 1 {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 400, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                    return (resp, Data("{\"error\":{\"message\":\"response_format is not supported\"}}".utf8))
                }
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                let body = "{\"model\":\"qwen3:8b\",\"choices\":[{\"message\":{\"content\":\"{\\\"summary\\\":\\\"Local plan\\\",\\\"operations\\\":[{\\\"id\\\":\(jpgItemID),\\\"targetFolder\\\":\\\"Photos\\\",\\\"reason\\\":\\\"JPEG photo\\\",\\\"confidence\\\":\\\"high\\\"}]}\"}}]}"
                return (resp, Data(body.utf8))
            }
            let ollamaPlan: OrganizerPlan = try runAsyncThrowing {
                try await OrganizerAIPlanner.generatePlan(snapshot: snapshot, configuration: localOllama, allowRenames: false, ignoreList: [ignoredSubdir.path], session: mockSession)
            }
            try expect(ollamaCalls == 2 && ollamaPlan.operations.count == 1 && ollamaPlan.operations[0].targetFolderRelative == "Photos", "Ollama response_format retry failed")

            // Ollama /api/tags model discovery
            MockAIProtocol.handler = { req in
                if req.url!.path.hasSuffix("/api/tags") {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                    return (resp, Data("{\"models\":[{\"name\":\"qwen3:8b\"},{\"name\":\"llama3.2:latest\"}]}".utf8))
                }
                let resp = HTTPURLResponse(url: req.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (resp, Data())
            }
            let localModels: [String] = try runAsyncThrowing {
                try await AIClient.fetchAvailableModels(configuration: localOllama, session: mockSession)
            }
            try expect(localModels == ["llama3.2:latest", "qwen3:8b"], "Ollama /api/tags listing failed: \(localModels)")

            // Separate offline & AI plans in OrganizerModel (switching tabs must preserve AI plan)
            try MainActor.assumeIsolated {
                let m = OrganizerModel(settings: AppSettings(memoryDefaults: [:]), ignoreList: IgnoreListStore(), history: HistoryStore())
                m.snapshot = snapshot
                m.regenerateOfflinePlan()
                m.aiPlan = generatedTuple.plan
                m.mode = .ai
                try expect(m.plan?.isAIGenerated == true, "AI mode should show aiPlan")
                m.mode = .offline
                try expect(m.plan?.isAIGenerated == false, "Offline mode should show offlinePlan")
                m.mode = .ai
                try expect(m.plan?.isAIGenerated == true && m.plan?.operations.count == 1, "Switching back to AI mode must preserve aiPlan")
            }

            MockAIProtocol.handler = nil
            return "defaults, host-scoped Keychain, sensitive filter, BiDi/bundle/Git/ignore guards, SSE streaming, redirect blocking, redaction & plan isolation verified"
        }

        runner.test("AI Organizer detects exact SHA-256 duplicates and numbered repeated downloads (e.g. Claude (1/2/3), download 1/2)") {
            // Pattern unit checks (positive and false-positive guards)
            let c1 = OrganizerSafety.normalizedDuplicateBaseKey(name: "Claude (1).dmg")
            let c2 = OrganizerSafety.normalizedDuplicateBaseKey(name: "Claude (2).dmg")
            let c3 = OrganizerSafety.normalizedDuplicateBaseKey(name: "Claude (3).dmg")
            try expect(c1.strippedSuffix && c2.strippedSuffix && c3.strippedSuffix, "Claude (1/2/3).dmg suffixes not stripped")
            try expect(c1.baseStem == "claude" && c2.baseStem == "claude" && c3.baseStem == "claude" && c1.ext == "dmg", "Claude base key mismatch")

            let d1 = OrganizerSafety.normalizedDuplicateBaseKey(name: "download 1.pdf")
            let d2 = OrganizerSafety.normalizedDuplicateBaseKey(name: "download 2.pdf")
            try expect(d1.strippedSuffix && d2.strippedSuffix && d1.baseStem == "download" && d2.baseStem == "download", "download 1/2 not matched")

            let d3 = OrganizerSafety.normalizedDuplicateBaseKey(name: "download1.pdf")
            let d4 = OrganizerSafety.normalizedDuplicateBaseKey(name: "download2.pdf")
            try expect(d3.strippedSuffix && d4.strippedSuffix && d3.baseStem == "download" && d4.baseStem == "download", "download1/2 not matched")

            // Negative false-positive checks
            let ep1 = OrganizerSafety.normalizedDuplicateBaseKey(name: "Part 1.mp4")
            let cam1 = OrganizerSafety.normalizedDuplicateBaseKey(name: "IMG_0001.jpg")
            let semver = OrganizerSafety.normalizedDuplicateBaseKey(name: "Purr-1.6.2.zip")
            try expect(!ep1.strippedSuffix, "Part 1.mp4 should not be stripped")
            try expect(!cam1.strippedSuffix, "IMG_0001.jpg should not be stripped")
            try expect(!semver.strippedSuffix, "Purr-1.6.2.zip should not be stripped")

            let fm = FileManager.default
            let dir = home.appendingPathComponent("org-ai-duplicates-test", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: dir) }

            let claude1 = dir.appendingPathComponent("Claude (1).dmg")
            let claude2 = dir.appendingPathComponent("Claude (2).dmg")
            let claude3 = dir.appendingPathComponent("Claude (3).dmg")
            let dl1 = dir.appendingPathComponent("download 1.pdf")
            let dl2 = dir.appendingPathComponent("download 2.pdf")

            // Claude (1) has different bytes (older build), Claude (2) and Claude (3) are exact SHA-256 duplicates
            try Data("claude-old-390mb-payload".utf8).write(to: claude1)
            let identicalDmg = Data("claude-new-385mb-identical".utf8)
            try identicalDmg.write(to: claude2)
            try identicalDmg.write(to: claude3)
            try Data("dl-v1".utf8).write(to: dl1)
            try Data("dl-v2-newer".utf8).write(to: dl2)

            let t1 = Date(timeIntervalSince1970: 1_760_000_000)
            let t2 = Date(timeIntervalSince1970: 1_761_000_000)
            let t3 = Date(timeIntervalSince1970: 1_762_000_000)
            try fm.setAttributes([.modificationDate: t1], ofItemAtPath: claude1.path)
            try fm.setAttributes([.modificationDate: t2], ofItemAtPath: claude2.path)
            try fm.setAttributes([.modificationDate: t3], ofItemAtPath: claude3.path)
            try fm.setAttributes([.modificationDate: t1], ofItemAtPath: dl1.path)
            try fm.setAttributes([.modificationDate: t3], ofItemAtPath: dl2.path)

            guard let snap = OrganizerScanner.scan(root: dir, includeSubfolders: false, ignoreList: [], progress: { _ in }, cancelled: { false }) else {
                throw TestFailure.failed("scan returned nil")
            }
            try expect(snap.duplicateGroupCount == 1, "expected 1 exact duplicate group, got \(snap.duplicateGroupCount)")
            try expect(snap.repeatedDownloadGroupCount == 2, "expected 2 repeated download groups (Claude & download), got \(snap.repeatedDownloadGroupCount)")

            let byName = Dictionary(uniqueKeysWithValues: snap.items.map { ($0.name, $0) })
            try expect(byName["Claude (3).dmg"]?.duplicateKind == .exact, "Claude (3).dmg should be exact SHA-256 duplicate")
            try expect(byName["Claude (1).dmg"]?.duplicateKind == .repeatedDownload, "Claude (1).dmg should be older repeated download")
            try expect(byName["Claude (2).dmg"]?.duplicateKind == nil && byName["Claude (2).dmg"]?.duplicateGroupSize == 3, "Claude (2).dmg should be primary keeper of 3 copies")
            try expect(byName["download 1.pdf"]?.duplicateKind == .repeatedDownload, "download 1.pdf should be older repeated download")
            try expect(byName["download 2.pdf"]?.duplicateKind == nil && byName["download 2.pdf"]?.duplicateGroupSize == 2, "download 2.pdf should be newest keeper")

            // Verify AI manifest explicitly advertises exact_sha256 & repeated_download flags
            let cfg = AIConfiguration(preset: .deepseek, baseURL: "https://api.deepseek.com", model: "deepseek-flash", apiKey: "sk-x")
            let prev = OrganizerAIPlanner.buildPayloadPreview(snapshot: snap, configuration: cfg, allowRenames: false, isolateDuplicates: true)
            try expect(prev.exactDuplicateCount == 1 && prev.repeatedDownloadCount == 2, "preview duplicate counts mismatch: exact=\(prev.exactDuplicateCount) repeated=\(prev.repeatedDownloadCount)")
            try expect(prev.manifestJSON.contains("\"exact_sha256\""), "manifest missing exact_sha256 flag")
            try expect(prev.manifestJSON.contains("\"repeated_download\""), "manifest missing repeated_download flag")
            try expect(prev.manifestJSON.contains("\"duplicateOfId\""), "manifest missing duplicateOfId")

            // Even if the AI puts all 3 Claude DMGs into Installers and ignores download 1/2,
            // local Swift validation with isolateDuplicates=true MUST isolate exact & repeated copies and annotate keeper!
            let naiveAIJSON = """
            {
              "summary": "Sorted installers",
              "operations": [
                { "id": \(byName["Claude (1).dmg"]!.id), "targetFolder": "Installers", "reason": "Installer", "confidence": "high" },
                { "id": \(byName["Claude (2).dmg"]!.id), "targetFolder": "Installers", "reason": "Installer", "confidence": "high" },
                { "id": \(byName["Claude (3).dmg"]!.id), "targetFolder": "Installers", "reason": "Installer", "confidence": "high" },
                { "id": \(byName["download 2.pdf"]!.id), "targetFolder": "Documents", "reason": "PDF doc", "confidence": "high" }
              ]
            }
            """
            let isolatedPlan = try OrganizerAIPlanner.validateAndBuildPlan(
                jsonText: naiveAIJSON,
                snapshot: snap,
                allowRenames: false,
                sourceLabel: "AI · deepseek-flash",
                allowedItemIDs: prev.includedItemIDs,
                isolateDuplicates: true
            )
            let opByName = Dictionary(uniqueKeysWithValues: isolatedPlan.operations.map { ($0.originalName, $0) })
            try expect(opByName["Claude (2).dmg"]?.targetFolderRelative == "Installers", "Keeper Claude (2) should stay in Installers")
            try expect(opByName["Claude (2).dmg"]?.duplicateNote != nil, "Keeper Claude (2) should have Primary-of-3 note")
            try expect(opByName["Claude (3).dmg"]?.targetFolderRelative == "Duplicates" && opByName["Claude (3).dmg"]?.sourceBadge == .duplicate, "Exact dup Claude (3) must be isolated to Duplicates")
            try expect(opByName["Claude (1).dmg"]?.targetFolderRelative == "Duplicates/Repeated Downloads" && opByName["Claude (1).dmg"]?.sourceBadge == .repeatedDuplicate, "Older Claude (1) must be isolated to Duplicates/Repeated Downloads")
            try expect(opByName["download 1.pdf"]?.targetFolderRelative == "Duplicates/Repeated Downloads", "AI-omitted repeated download 1.pdf must still be isolated")
            try expect(isolatedPlan.exactDuplicateCount == 1 && isolatedPlan.repeatedDownloadCount == 2, "plan duplicate counts wrong")

            // With isolateDuplicates=false, AI destinations are preserved while rows are STILL clearly flagged as duplicates!
            let flaggedPlan = try OrganizerAIPlanner.validateAndBuildPlan(
                jsonText: naiveAIJSON,
                snapshot: snap,
                allowRenames: false,
                sourceLabel: "AI · deepseek-flash",
                allowedItemIDs: prev.includedItemIDs,
                isolateDuplicates: false
            )
            let flaggedByName = Dictionary(uniqueKeysWithValues: flaggedPlan.operations.map { ($0.originalName, $0) })
            try expect(flaggedByName["Claude (3).dmg"]?.targetFolderRelative == "Installers", "isolateDuplicates=false should keep AI folder")
            try expect(flaggedByName["Claude (3).dmg"]?.duplicateKind == .exact && flaggedByName["Claude (3).dmg"]?.duplicateNote != nil, "isolateDuplicates=false must still flag exact duplicate on row")
            try expect(flaggedByName["Claude (1).dmg"]?.duplicateKind == .repeatedDownload && flaggedByName["Claude (1).dmg"]?.duplicateNote != nil, "isolateDuplicates=false must still flag repeated download on row")

            return "exact SHA-256 duplicates, numbered repeated downloads (Claude 1/2/3, download 1/2), manifest flags and AI isolation verified"
        }

        runner.test("AI Organizer & AI Helper scan nested subfolders recursively, summarize tree structure, guard protected/sensitive folders and undo cleanly") {
            let fm = FileManager.default
            let dir = home.appendingPathComponent("org-ai-subfolders-test", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: dir) }

            // Create nested subfolder hierarchy (depths 1, 2, 3) + protected & sensitive nested folders
            let d1 = dir.appendingPathComponent("Work", isDirectory: true)
            let d2 = d1.appendingPathComponent("2026", isDirectory: true)
            let d3 = d2.appendingPathComponent("Invoices", isDirectory: true)
            let dMedia = dir.appendingPathComponent("Media/Trips/Italy", isDirectory: true)
            let nestedGit = d1.appendingPathComponent("secret-repo", isDirectory: true)
            let nestedDeps = d1.appendingPathComponent("node_modules/pkg", isDirectory: true)
            let sensitiveSub = dir.appendingPathComponent("1password-export/vault", isDirectory: true)

            try fm.createDirectory(at: d3, withIntermediateDirectories: true)
            try fm.createDirectory(at: dMedia, withIntermediateDirectories: true)
            try fm.createDirectory(at: nestedGit.appendingPathComponent(".git", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: nestedDeps, withIntermediateDirectories: true)
            try fm.createDirectory(at: sensitiveSub, withIntermediateDirectories: true)

            let fRoot = dir.appendingPathComponent("loose.txt")
            let fLevel1 = d1.appendingPathComponent("notes.md")
            let fLevel2 = d2.appendingPathComponent("budget.xlsx")
            let fLevel3 = d3.appendingPathComponent("march_invoice.pdf")
            let fMedia3 = dMedia.appendingPathComponent("rome.jpg")
            let fGit = nestedGit.appendingPathComponent("main.swift")
            let fDeps = nestedDeps.appendingPathComponent("index.js")
            let fSensitive = sensitiveSub.appendingPathComponent("export.csv")

            try Data("loose".utf8).write(to: fRoot)
            try Data("notes".utf8).write(to: fLevel1)
            try Data("budget".utf8).write(to: fLevel2)
            try Data("invoice-pdf".utf8).write(to: fLevel3)
            try Data("rome-jpg".utf8).write(to: fMedia3)
            try Data("print(1)".utf8).write(to: fGit)
            try Data("module.exports = {}".utf8).write(to: fDeps)
            try Data("vault-row".utf8).write(to: fSensitive)

            // 1. Recursive scan with depth=6 must find depth 1, 2, 3 files while skipping nested .git & node_modules
            guard let deepSnap = OrganizerScanner.scan(root: dir, includeSubfolders: true, maxDepth: 6, ignoreList: [], progress: { _ in }, cancelled: { false }) else {
                throw TestFailure.failed("deep subfolder scan returned nil")
            }
            let rels = Set(deepSnap.items.map(\.relativePath))
            try expect(rels.contains("loose.txt"), "root file missing")
            try expect(rels.contains("Work/notes.md"), "depth-1 file missing")
            try expect(rels.contains("Work/2026/budget.xlsx"), "depth-2 file missing")
            try expect(rels.contains("Work/2026/Invoices/march_invoice.pdf"), "depth-3 file missing")
            try expect(rels.contains("Media/Trips/Italy/rome.jpg"), "nested media depth-3 file missing")
            try expect(!rels.contains("Work/secret-repo/main.swift"), "nested Git repo file must never be scanned")
            try expect(!rels.contains("Work/node_modules/pkg/index.js"), "nested node_modules file must never be scanned")
            try expect(deepSnap.maxScannedDepth >= 3, "expected maxScannedDepth >= 3, got \(deepSnap.maxScannedDepth)")
            try expect(deepSnap.existingSubfolders.contains("Work/2026/Invoices"), "nested subfolder path missing from existingSubfolders")
            try expect(!deepSnap.existingSubfolders.contains("Work/secret-repo"), "nested Git repo leaked into existingSubfolders")
            try expect(!deepSnap.existingSubfolders.contains("Work/node_modules"), "nested node_modules leaked into existingSubfolders")
            try expect(deepSnap.subfolderSummaries.first(where: { $0.relativePath == "Work" })?.totalFileCount == 3, "Work summary totalFileCount mismatch")

            // 2. Depth cap (maxDepth: 1) must stop after 1 subfolder level
            guard let shallowSnap = OrganizerScanner.scan(root: dir, includeSubfolders: true, maxDepth: 1, ignoreList: [], progress: { _ in }, cancelled: { false }) else {
                throw TestFailure.failed("shallow subfolder scan returned nil")
            }
            let shallowRels = Set(shallowSnap.items.map(\.relativePath))
            try expect(shallowRels.contains("Work/notes.md"), "depth-1 file missing when maxDepth=1")
            try expect(!shallowRels.contains("Work/2026/budget.xlsx"), "depth-2 file should not be scanned when maxDepth=1")

            // 3. Cloud AI manifest includes subfolderStructure & nested rels while excluding sensitive nested folder/file
            let cloudCfg = AIConfiguration(preset: .deepseek, baseURL: "https://api.deepseek.com", model: "deepseek-flash", apiKey: "sk-x")
            let cloudPreview = OrganizerAIPlanner.buildPayloadPreview(snapshot: deepSnap, configuration: cloudCfg, allowRenames: false)
            try expect(cloudPreview.includeSubfolders && cloudPreview.maxScannedDepth >= 3, "preview missing subfolder metadata")
            try expect(cloudPreview.manifestJSON.contains("\"subfolderStructure\""), "manifest missing subfolderStructure")
            try expect(cloudPreview.manifestJSON.contains("Work/2026/Invoices/march_invoice.pdf"), "manifest missing nested depth-3 file")
            try expect(!cloudPreview.manifestJSON.contains("1password-export"), "sensitive nested subfolder leaked into cloud manifest!")
            try expect(!cloudPreview.manifestJSON.contains("export.csv"), "file inside sensitive nested subfolder leaked into cloud manifest!")
            try expect(cloudPreview.excludedSensitiveCount == 1, "expected 1 sensitive nested file excluded, got \(cloudPreview.excludedSensitiveCount)")

            // 4. AI plan moving a nested depth-3 file + apply + undo restores it to its original nested path
            let invoiceItem = deepSnap.items.first(where: { $0.relativePath == "Work/2026/Invoices/march_invoice.pdf" })!
            let aiJSON = """
            {
              "summary": "Consolidated invoices",
              "operations": [
                { "id": \(invoiceItem.id), "targetFolder": "Finance/Invoices", "reason": "Consolidate scattered invoice", "confidence": "high" }
              ]
            }
            """
            let nestedPlan = try OrganizerAIPlanner.validateAndBuildPlan(
                jsonText: aiJSON,
                snapshot: deepSnap,
                allowRenames: false,
                sourceLabel: "AI · deepseek-flash",
                allowedItemIDs: cloudPreview.includedItemIDs
            )
            try expect(nestedPlan.operations.count == 1 && nestedPlan.operations[0].sourceRelativePath == "Work/2026/Invoices/march_invoice.pdf", "nested AI plan operation mismatch")
            let applied = OrganizerExecutor.apply(operations: nestedPlan.operations, rootURL: dir, sourceLabel: nestedPlan.sourceLabel)
            try expect(applied.outcome.successCount == 1, "nested move failed")
            try expect(fm.fileExists(atPath: dir.appendingPathComponent("Finance/Invoices/march_invoice.pdf").path), "nested file not at destination")
            guard let batch = applied.batch else { throw TestFailure.failed("expected undo batch for nested move") }
            let undone = OrganizerExecutor.undo(batch: batch)
            try expect(undone.fullyUndone && fm.fileExists(atPath: fLevel3.path), "undo did not restore nested depth-3 file")

            // 5. AI Helper for Folder Organizer & Disk Space Map includes nested subfolder trees and masks sensitive subfolders
            try MainActor.assumeIsolated {
                let app = AppModel()
                app.organizer.snapshot = deepSnap
                let orgHelperCtx = AIHelperContextBuilder.buildModuleContext(app: app, module: .organizer)
                try expect(orgHelperCtx.baseContextJSON.contains("\"subfolderStructure\""), "AI Helper Organizer context missing subfolderStructure")
                try expect(orgHelperCtx.baseContextJSON.contains("Work/2026/Invoices"), "AI Helper Organizer context missing nested subfolder path")
                try expect(!orgHelperCtx.baseContextJSON.contains("1password-export"), "AI Helper Organizer context leaked sensitive subfolder")
                try expect(orgHelperCtx.redactedSensitiveCount >= 1, "AI Helper Organizer context did not count redacted sensitive subfolder")

                let grandChild = DiskMapNode(path: home.appendingPathComponent("Documents/Work/2026/Archive").path, name: "Archive", size: 200_000, fileCount: 4, isDirectory: true, isProtected: false, children: [])
                let secretGrandChild = DiskMapNode(path: home.appendingPathComponent("Documents/Work/1password-export").path, name: "1password-export", size: 50_000, fileCount: 1, isDirectory: true, isProtected: false, children: [])
                let childDir = DiskMapNode(path: home.appendingPathComponent("Documents/Work").path, name: "Work", size: 400_000, fileCount: 6, isDirectory: true, isProtected: false, children: [grandChild, secretGrandChild])
                let rootDir = DiskMapNode(path: home.appendingPathComponent("Documents").path, name: "Documents", size: 600_000, fileCount: 10, isDirectory: true, isProtected: false, children: [childDir])
                app.disk.mode = .spaceMap
                app.disk.spaceMapNode = rootDir
                app.disk.spaceMapActivePath = rootDir.path
                let spaceCtx = AIHelperContextBuilder.buildModuleContext(app: app, module: .disk)
                try expect(spaceCtx.baseContextJSON.contains("\"subfolders\""), "Space Map AI Helper context missing nested subfolders")
                try expect(spaceCtx.baseContextJSON.contains("~/Documents/Work/2026/Archive"), "Space Map AI Helper context missing depth-2 nested subfolder")
                try expect(!spaceCtx.baseContextJSON.contains("1password-export"), "Space Map AI Helper context leaked sensitive nested subfolder")
                let nodeCtx = AIHelperContextBuilder.buildDiskMapNodeContext(rootDir)
                try expect(nodeCtx.baseContextJSON.contains("\"subfolders\""), "Single DiskMapNode AI Helper context missing nested subfolders")
                try expect(!nodeCtx.baseContextJSON.contains("1password-export"), "Single DiskMapNode AI Helper context leaked sensitive nested subfolder")
            }

            return "recursive multi-level subfolder scanning, depth cap, protected/sensitive guards, nested undo and AI Helper subfolder trees verified"
        }

        runner.test("Disk Cleanup scans unused coding project artifacts (node_modules, target, .build, .venv, Pods) safely and enforces projectArtifact scope") {
            let fm = FileManager.default
            let devRoot = home.appendingPathComponent("Developer", isDirectory: true)
            let staleNode = devRoot.appendingPathComponent("old-web-app", isDirectory: true)
            let activeNode = devRoot.appendingPathComponent("active-web-app", isDirectory: true)
            let staleRust = devRoot.appendingPathComponent("nested/rust-cli", isDirectory: true)
            let staleSwift = devRoot.appendingPathComponent("nested/swift-pkg", isDirectory: true)
            let stalePy = devRoot.appendingPathComponent("nested/py-tool", isDirectory: true)
            let fakeTarget = devRoot.appendingPathComponent("not-a-project/target", isDirectory: true)
            let fakeVenv = devRoot.appendingPathComponent("not-a-venv/venv", isDirectory: true)

            try fm.createDirectory(at: staleNode.appendingPathComponent("node_modules/pkg/node_modules", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: staleNode.appendingPathComponent(".next", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: activeNode.appendingPathComponent("node_modules/pkg", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: staleRust.appendingPathComponent("target/debug", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: staleSwift.appendingPathComponent(".build/debug", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: stalePy.appendingPathComponent(".venv/lib", isDirectory: true), withIntermediateDirectories: true)
            try fm.createDirectory(at: fakeTarget, withIntermediateDirectories: true)
            try fm.createDirectory(at: fakeVenv, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: devRoot) }

            let payload2MB = Data(repeating: 0x41, count: 1_500_000)
            let stalePkgJSON = staleNode.appendingPathComponent("package.json")
            let activePkgJSON = activeNode.appendingPathComponent("package.json")
            let cargoToml = staleRust.appendingPathComponent("Cargo.toml")
            let packageSwift = staleSwift.appendingPathComponent("Package.swift")
            let pyvenvCfg = stalePy.appendingPathComponent(".venv/pyvenv.cfg")

            try Data("{\"name\":\"old\"}".utf8).write(to: stalePkgJSON)
            try payload2MB.write(to: staleNode.appendingPathComponent("node_modules/pkg/bundle.js"))
            try payload2MB.write(to: staleNode.appendingPathComponent("node_modules/pkg/node_modules/inner.js"))
            try payload2MB.write(to: staleNode.appendingPathComponent(".next/cache.bin"))

            try Data("{\"name\":\"active\"}".utf8).write(to: activePkgJSON)
            try payload2MB.write(to: activeNode.appendingPathComponent("node_modules/pkg/bundle.js"))

            try Data("[package]\nname = \"cli\"".utf8).write(to: cargoToml)
            try payload2MB.write(to: staleRust.appendingPathComponent("target/debug/bin"))

            try Data("// swift-tools-version: 5.9".utf8).write(to: packageSwift)
            try payload2MB.write(to: staleSwift.appendingPathComponent(".build/debug/app"))

            try Data("home = /usr/bin".utf8).write(to: pyvenvCfg)
            try payload2MB.write(to: stalePy.appendingPathComponent(".venv/lib/site.bin"))

            try payload2MB.write(to: fakeTarget.appendingPathComponent("keep.dat"))
            try payload2MB.write(to: fakeVenv.appendingPathComponent("keep.dat"))

            // Mark stale projects as 60 days old while activeNode stays touched today
            let oldDate = Date().addingTimeInterval(-60 * 86_400)
            for p in [
                stalePkgJSON, staleNode,
                staleNode.appendingPathComponent("node_modules"),
                staleNode.appendingPathComponent(".next"),
                cargoToml, staleRust, staleRust.appendingPathComponent("target"),
                packageSwift, staleSwift, staleSwift.appendingPathComponent(".build"),
                pyvenvCfg, stalePy, stalePy.appendingPathComponent(".venv")
            ] {
                try fm.setAttributes([.modificationDate: oldDate], ofItemAtPath: p.path)
            }

            // 1. All-ages scan discovers every verified artifact across nested subfolders, ignores unverified target/venv & nested node_modules
            let allReport = DiskCleanupScanner.scanProjectArtifacts(
                options: DiskCleanupScanner.ProjectArtifactOptions(roots: [devRoot], minimumAgeDays: nil, minimumBytes: 500_000, maxDepth: 6),
                ignoreList: [],
                progress: { _ in },
                cancelled: { false }
            )
            let foundPaths = Set(allReport.items.map { FileSafety.canonicalPath($0.path) })
            let canon: (URL) -> String = { FileSafety.canonicalPath($0.path) }
            try expect(foundPaths.contains(canon(staleNode.appendingPathComponent("node_modules"))), "stale node_modules missing: \(foundPaths)")
            try expect(foundPaths.contains(canon(staleNode.appendingPathComponent(".next"))), "stale .next missing")
            try expect(foundPaths.contains(canon(activeNode.appendingPathComponent("node_modules"))), "active node_modules missing in all-ages scan")
            try expect(foundPaths.contains(canon(staleRust.appendingPathComponent("target"))), "nested Rust target missing")
            try expect(foundPaths.contains(canon(staleSwift.appendingPathComponent(".build"))), "nested Swift .build missing")
            try expect(foundPaths.contains(canon(stalePy.appendingPathComponent(".venv"))), "nested Python .venv missing")
            try expect(!foundPaths.contains(canon(fakeTarget)), "unverified target/ without Cargo.toml must NOT be flagged")
            try expect(!foundPaths.contains(canon(fakeVenv)), "unverified venv/ without pyvenv.cfg must NOT be flagged")
            try expect(!foundPaths.contains(canon(staleNode.appendingPathComponent("node_modules/pkg/node_modules"))), "nested node_modules inside node_modules must not be double-counted")

            // 2. Stale-only scan (30+ days inactive) excludes activeNode while keeping all stale projects
            let staleReport = DiskCleanupScanner.scanProjectArtifacts(
                options: DiskCleanupScanner.ProjectArtifactOptions(roots: [devRoot], minimumAgeDays: 30, minimumBytes: 500_000, maxDepth: 6),
                ignoreList: [],
                progress: { _ in },
                cancelled: { false }
            )
            let stalePaths = Set(staleReport.items.map { FileSafety.canonicalPath($0.path) })
            try expect(stalePaths.contains(canon(staleNode.appendingPathComponent("node_modules"))), "stale node_modules missing from 30d scan")
            try expect(stalePaths.contains(canon(staleRust.appendingPathComponent("target"))), "stale Rust target missing from 30d scan")
            try expect(!stalePaths.contains(canon(activeNode.appendingPathComponent("node_modules"))), "recently active project must be excluded by 30d stale filter")

            // 3. FileSafety.projectArtifact refuses non-artifact source/docs/project roots, but allows verified node_modules & blocks modified-after-scan
            let fakeDocItem = ScanItem.make(url: stalePkgJSON, category: .projectArtifact, size: 16, fingerprint: FileSafety.fingerprint(of: stalePkgJSON)!, location: "old-web-app", scope: .projectArtifact)
            let fakeProjectRootItem = ScanItem.make(url: staleNode, category: .projectArtifact, size: 100, fingerprint: FileSafety.fingerprint(of: staleNode)!, location: "Developer", scope: .projectArtifact)
            try expect(FileSafety.validate(fakeDocItem, scope: .projectArtifact) == .outsideScope, "package.json must be refused under projectArtifact scope")
            try expect(FileSafety.validate(fakeProjectRootItem, scope: .projectArtifact) == .outsideScope, "project root folder must be refused under projectArtifact scope")

            let staleNodeModCanon = canon(staleNode.appendingPathComponent("node_modules"))
            let staleNodeModItem = staleReport.items.first(where: { FileSafety.canonicalPath($0.path) == staleNodeModCanon })!
            try expect(FileSafety.validate(staleNodeModItem, scope: .projectArtifact) == nil, "verified stale node_modules should validate cleanly")
            let trashed = FileSafety.moveToTrash([staleNodeModItem], scope: .projectArtifact, ignoreList: [])
            try expect(trashed.successCount == 1, "verified node_modules failed to move to Trash: \(trashed.results.first?.message ?? "")")
            try expect(!fm.fileExists(atPath: staleNodeModItem.path), "trashed node_modules still on disk")
            try expect(fm.fileExists(atPath: stalePkgJSON.path), "project source package.json must remain intact!")

            // 4. DiskCleanupModel instant inactivity filter & AIHelper .projectArtifacts context
            try MainActor.assumeIsolated {
                let app = AppModel()
                app.disk.mode = .projectArtifacts
                app.disk.projectArtifactsReport = allReport
                app.disk.report = allReport
                app.disk.projectArtifactAge = .days30
                let activeCanon = canon(activeNode.appendingPathComponent("node_modules"))
                let filtered30 = app.disk.filteredItems(query: "")
                try expect(!filtered30.contains { FileSafety.canonicalPath($0.path) == activeCanon }, "30d UI filter should hide active project")
                app.disk.projectArtifactAge = .all
                let filteredAll = app.disk.filteredItems(query: "")
                try expect(filteredAll.contains { FileSafety.canonicalPath($0.path) == activeCanon }, "All filter should include active project")

                let aiCtx = AIHelperContextBuilder.buildModuleContext(app: app, module: .disk)
                try expect(aiCtx.baseContextJSON.contains("filtered_project_artifacts"), "AI Helper missing projectArtifacts scopeNote")
                try expect(aiCtx.baseContextJSON.contains("projectLastActivity"), "AI Helper missing projectLastActivity")
            }

            return "recursive project artifacts (node_modules, target, .build, .venv, .next), inactivity detection, projectArtifact safety scope and AI Helper verified"
        }

        runner.test("Global AI Helper sanitizes paths/secrets/IPs/privacy across all 14 screens and parses streamed read-only advice") {
            // Privacy sanitizer checks: strips home path + real username + masks sensitive files & parent folders
            let sensitiveURL = home.appendingPathComponent("Downloads/google-services.json")
            let sanitized = AIHelperPrivacy.sanitizePath(sensitiveURL.path)
            try expect(sanitized.redactedSensitive, "Sensitive filename was not masked by AIHelperPrivacy")
            try expect(!sanitized.path.contains(home.path), "Home path leaked in AIHelperPrivacy")
            try expect(!sanitized.path.contains("/Users/\(NSUserName())"), "Real macOS username leaked via tilde re-expansion: \(sanitized.path)")
            try expect(sanitized.path == "~/Downloads/[redacted-sensitive.json]", "Unexpected sensitive path format: \(sanitized.path)")
            try expect(!sanitized.path.contains("google-services"), "Sensitive name leaked in AIHelperPrivacy")

            let sensitiveParent = home.appendingPathComponent("Documents/1password-export/notes.txt")
            let sanitizedParent = AIHelperPrivacy.sanitizePath(sensitiveParent.path)
            try expect(sanitizedParent.redactedSensitive, "Sensitive parent folder was not masked")
            try expect(!sanitizedParent.path.contains("1password"), "Sensitive parent folder name leaked: \(sanitizedParent.path)")
            try expect(!sanitizedParent.path.contains("/Users/\(NSUserName())"), "Username leaked on sensitive parent folder: \(sanitizedParent.path)")

            // sanitizeDisplayText must convert newlines/tabs to spaces rather than concatenating words
            let multiline = OrganizerSafety.sanitizeDisplayText("First line.\nSecond line.\tThird\u{202E}word", maxLength: 100)
            try expect(multiline == "First line. Second line. Thirdword", "sanitizeDisplayText mangled whitespace/BiDi: \(multiline)")

            let normalURL = home.appendingPathComponent("Library/Caches/com.example.app")
            let normalSanitized = AIHelperPrivacy.sanitizePath(normalURL.path)
            try expect(!normalSanitized.redactedSensitive && normalSanitized.path == "~/Library/Caches/com.example.app", "Normal path sanitization mismatch: \(normalSanitized.path)")

            // Build contexts across all 14 modules and verify zero home-path, remote-IP, or secret leakage
            try MainActor.assumeIsolated {
                let app = AppModel()
                app.security.snapshot = SecuritySnapshot(
                    checks: [SecurityReader.firewallCheck(.init(isOn: false, blocksAll: false))],
                    firewallApps: [],
                    listeners: [NetworkSocket(proto: "TCP", localAddress: "*", localPort: "7000", remoteAddress: "", remotePort: "", state: "LISTEN", processName: "ControlCenter", pid: 501)],
                    connections: [NetworkSocket(proto: "TCP", localAddress: "192.168.1.5", localPort: "55000", remoteAddress: "203.0.113.42", remotePort: "443", state: "ESTABLISHED", processName: "Safari", pid: 900)],
                    sharingPorts: [],
                    readAt: Date(),
                    networkReadAt: Date(),
                    notes: []
                )
                // Verify Space Map drill-down path is respected
                let subNode = DiskMapNode(path: home.appendingPathComponent("Downloads/BigFolder").path, name: "BigFolder", size: 500_000, fileCount: 3, isDirectory: true, isProtected: false, children: [])
                let rootMap = DiskMapNode(path: home.appendingPathComponent("Downloads").path, name: "Downloads", size: 900_000, fileCount: 5, isDirectory: true, isProtected: false, children: [subNode])
                app.disk.mode = .spaceMap
                app.disk.spaceMapNode = rootMap
                app.disk.spaceMapActivePath = subNode.path
                let drilledCtx = AIHelperContextBuilder.buildModuleContext(app: app, module: .disk)
                try expect(drilledCtx.baseContextJSON.contains("~/Downloads/BigFolder"), "Space Map AI context ignored drilled-in activePath")

                // Verify live language switching updates baseGuarantees (no static let freeze)
                app.settings.language = .english
                let enGuarantees = AIHelperContextBuilder.buildModuleContext(app: app, module: .overview).privacyGuarantees
                app.settings.language = .dutch
                let nlGuarantees = AIHelperContextBuilder.buildModuleContext(app: app, module: .overview).privacyGuarantees
                try expect(enGuarantees != nlGuarantees, "AI Helper privacy guarantees failed to update on live language switch")
                app.settings.language = .english

                for module in ModuleID.allCases {
                    let ctx = AIHelperContextBuilder.buildModuleContext(app: app, module: module)
                    try expect(!ctx.baseContextJSON.contains(home.path), "Module \(module.rawValue) leaked Home path!")
                    try expect(!ctx.baseContextJSON.contains("/Users/\(NSUserName())"), "Module \(module.rawValue) leaked macOS username!")
                    try expect(!ctx.quickPrompts.isEmpty, "Module \(module.rawValue) missing quickPrompts")
                    if module == .security {
                        try expect(!ctx.baseContextJSON.contains("203.0.113.42"), "Security AI context leaked remote IP address!")
                        try expect(ctx.baseContextJSON.contains("ControlCenter"), "Security AI context missing local listener")
                    }
                }

                // Single-item explainer redacts sensitive filename
                let secretItem = ScanItem.make(
                    url: sensitiveURL,
                    category: .largeFile,
                    size: 2048,
                    fingerprint: FileFingerprint(size: 2048, modified: nil, isDirectory: false),
                    location: "Downloads",
                    scope: .diskCleanup
                )
                let itemCtx = AIHelperContextBuilder.buildScanItemContext(secretItem, module: .disk)
                try expect(itemCtx.redactedSensitiveCount == 1 && !itemCtx.baseContextJSON.contains("google-services"), "Single-item AI context leaked sensitive filename")

                // Privacy item explainer strips path & keeps only category metadata
                let privItem = ScanItem.make(
                    url: home.appendingPathComponent("Library/Safari/History.db"),
                    category: .browsingHistory,
                    size: 4096,
                    fingerprint: FileFingerprint(size: 4096, modified: nil, isDirectory: false),
                    location: "Safari",
                    scope: .privacy
                )
                let privCtx = AIHelperContextBuilder.buildScanItemContext(privItem, module: .privacy)
                try expect(!privCtx.baseContextJSON.contains("History.db"), "Privacy AI context should not include raw DB path")

                // Single-item explainers for Optimize, Updater, DiskSpaceMap, and Organizer
                let optTaskCtx = AIHelperContextBuilder.buildOptimizeTaskContext(OptimizeSystemTask(kind: .quickLookCache))
                try expect(optTaskCtx.baseContextJSON.contains("qlmanage"), "Optimize task AI context missing command")
                let mapNodeCtx = AIHelperContextBuilder.buildDiskMapNodeContext(subNode)
                try expect(mapNodeCtx.baseContextJSON.contains("~/Downloads/BigFolder"), "DiskMapNode AI context missing path")

                // AIHelperModel uses newly saved Keychain key even if preview was built before saving key
                AIKeychainStore.clearAllKeys()
                app.settings.aiOrganizerEnabled = true
                app.settings.applyAIPreset(.deepseek)
                app.aiHelper.present(context: itemCtx)
                try expect(app.aiHelper.preview?.configuration.trimmedAPIKey == nil, "Preview should not decrypt Keychain key")
                AIKeychainStore.saveKey("sk-newly-saved-key", for: .deepseek)
                app.settings.notifyAIKeychainChanged()
                try expect(app.settings.aiHasStoredKey, "Cached aiHasStoredKey did not reflect newly saved key")
                try AIClient.validateEndpoint(app.settings.aiEndpointConfiguration, hasStoredKey: app.settings.aiHasStoredKey)
                AIKeychainStore.clearAllKeys()
            }

            // Mocked SSE streaming read-only advice + BiDi sanitization + synonym normalization + 401 models error surfacing
            let mockConfig = URLSessionConfiguration.ephemeral
            mockConfig.protocolClasses = [MockAIProtocol.self]
            let mockSession = URLSession(configuration: mockConfig)
            let sseAdvice = [
                "data: {\"model\":\"deepseek-flash\",\"choices\":[{\"delta\":{\"content\":\"{\\\"headline\\\":\\\"Safe cache to remove\\u202E\\\",\\\"summary\\\":\\\"Browser caches\\\\nrebuild automatically.\\\",\\\"verdict\\\":\\\"safe_to_trash\\\",\\\"why_it_matters\\\":\\\"Frees space without deleting user data.\\\",\\\"recommendations\\\":[{\\\"subject\\\":\\\"com.example.cache\\\",\\\"target\\\":\\\"~/Library/Caches/com.example.cache\\\",\\\"action\\\":\\\"move_to_trash\\\",\\\"risk\\\":\\\"minimal\\\",\\\"why\\\":\\\"Temporary cache only.\\\",\\\"impact\\\":\\\"App recreates it on next launch.\\\"}],\\\"cautions\\\":[\\\"Quit the app first if active.\\\"]}\"}}]}",
                "data: {\"model\":\"deepseek-flash\",\"usage\":{\"prompt_tokens\":80,\"completion_tokens\":60},\"choices\":[]}",
                "data: [DONE]",
                ""
            ].joined(separator: "\n")
            MockAIProtocol.handler = { req in
                if req.url?.path.hasSuffix("/models") == true {
                    let resp = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                    return (resp, Data("{\"error\":{\"message\":\"Invalid API key\"}}".utf8))
                }
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
                return (resp, Data(sseAdvice.utf8))
            }

            let cfg = AIConfiguration(preset: .deepseek, baseURL: "https://api.deepseek.com", model: "deepseek-flash", apiKey: "sk-test")
            do {
                _ = try runAsyncThrowing { try await AIClient.fetchAvailableModels(configuration: cfg, session: mockSession) }
                try expect(false, "fetchAvailableModels should surface HTTP 401 instead of returning empty")
            } catch let err as AIClientError {
                guard case .httpError(401, _) = err else {
                    try expect(false, "Expected HTTP 401 error from fetchAvailableModels, got: \(err)")
                    return ""
                }
            }

            let ctx = AIHelperRequestContext(
                module: .disk,
                title: "com.example.cache",
                subtitle: "Cache · 10 MB",
                symbol: "internaldrive",
                itemCount: 1,
                redactedSensitiveCount: 0,
                quickPrompts: ["Why remove?"],
                privacyGuarantees: ["Read-only"],
                baseContextJSON: "{\"name\":\"com.example.cache\"}"
            )
            let preview = AIHelperPlanner.buildPayloadPreview(context: ctx, configuration: cfg, userQuestion: "Why remove?", responseLanguage: "Dutch")
            try expect(preview.payloadJSON.contains("\"Dutch\""), "Response language missing from AI Helper payload")

            let result: (advice: AIHelperAdvice, completion: AICompletionResult) = try runAsyncThrowing {
                try await AIHelperPlanner.generateAdvice(preview: preview, session: mockSession)
            }
            try expect(result.advice.verdict == .safeToRemove, "Verdict synonym normalization failed")
            try expect(result.advice.summary == "Browser caches rebuild automatically.", "Newline spacing failed: \(result.advice.summary)")
            try expect(!result.advice.whyItMatters.isEmpty, "Snake_case why_it_matters fallback failed")
            try expect(!result.advice.headline.contains("\u{202E}"), "BiDi char not stripped from AI Helper headline")
            try expect(result.advice.recommendations.count == 1 && result.advice.recommendations[0].action == .remove && result.advice.recommendations[0].risk == .low, "Recommendation synonym parsing failed")
            try expect(result.advice.recommendations[0].target == "~/Library/Caches/com.example.cache", "Recommendation target parsing failed")
            try expect(result.advice.cautions.count == 1 && result.advice.promptTokens == 80, "Cautions/tokens parsing failed")
            MockAIProtocol.handler = nil

            // Action resolver safety & module binding verification
            try MainActor.assumeIsolated {
                let app = AppModel()
                app.disk.mode = .cleanup
                let safeURL = home.appendingPathComponent("Library/Caches/com.example.safe")
                let safeItem = ScanItem.make(
                    url: safeURL,
                    category: .cache,
                    size: 10_240,
                    fingerprint: FileFingerprint(size: 10_240, modified: nil, isDirectory: true),
                    location: "Caches",
                    scope: .diskCleanup
                )
                let protectedURL = home.appendingPathComponent("Library/Caches/com.example.protected")
                var protectedItem = ScanItem.make(
                    url: protectedURL,
                    category: .cache,
                    size: 20_480,
                    fingerprint: FileFingerprint(size: 20_480, modified: nil, isDirectory: true),
                    location: "Caches",
                    scope: .diskCleanup
                )
                protectedItem.isProtected = true
                app.disk.report = ScanReport(scannedAt: Date(), items: [safeItem, protectedItem], skipped: [], duration: 0.1)

                let recSafe = AIHelperRecommendation(subject: "com.example.safe", target: "~/Library/Caches/com.example.safe", action: .remove, risk: .low, why: "Cache", impact: "Rebuilds")
                let recProtected = AIHelperRecommendation(subject: "com.example.protected", target: "~/Library/Caches/com.example.protected", action: .remove, risk: .high, why: "Protected", impact: "None")
                let recKeep = AIHelperRecommendation(subject: "com.example.safe", target: "~/Library/Caches/com.example.safe", action: .keep, risk: .low, why: "Keep", impact: "None")
                let diskAdvice = AIHelperAdvice(
                    headline: "Test", summary: "Test", verdict: .safeToRemove, whyItMatters: "",
                    recommendations: [recSafe, recProtected, recKeep],
                    cautions: [], modelUsed: "test", elapsedSeconds: 0.1, promptTokens: nil, completionTokens: nil, httpStatus: 200, wasStreaming: false
                )
                let diskCtx = AIHelperContextBuilder.buildModuleContext(app: app, module: .disk)
                let diskBundle = AIHelperActionResolver.resolve(advice: diskAdvice, context: diskCtx, app: app)
                let safeActions = diskBundle.perRecommendation[recSafe.id] ?? []
                try expect(safeActions.contains(where: { $0.category == .moveToTrash }), "Disk cleanup should bind Trash action for safe item")
                let protActions = diskBundle.perRecommendation[recProtected.id] ?? []
                try expect(!protActions.contains(where: { $0.category == .moveToTrash }), "Protected item must never bind Trash action")
                let keepActions = diskBundle.perRecommendation[recKeep.id] ?? []
                try expect(keepActions.isEmpty, "Keep recommendation on Disk Cleanup must not bind destructive actions")

                // Updater action binding
                app.updater.records = [
                    AppUpdateRecord(
                        bundleURL: URL(fileURLWithPath: "/Applications/Sample.app"),
                        appName: "Sample",
                        bundleID: "com.example.sample",
                        currentVersion: "1.0",
                        currentBuild: "1",
                        latestVersion: "2.0",
                        latestBuild: "2",
                        status: .available,
                        source: .sparkle,
                        downloadURL: URL(string: "https://example.com/sample.zip")
                    )
                ]
                let updRec = AIHelperRecommendation(subject: "Sample", target: "com.example.sample", action: .update, risk: .low, why: "Security fix", impact: "Updates app")
                let updAdvice = AIHelperAdvice(
                    headline: "Update", summary: "Update", verdict: .recommendedAction, whyItMatters: "",
                    recommendations: [updRec],
                    cautions: [], modelUsed: "test", elapsedSeconds: 0.1, promptTokens: nil, completionTokens: nil, httpStatus: 200, wasStreaming: false
                )
                let updCtx = AIHelperContextBuilder.buildModuleContext(app: app, module: .updater)
                let updBundle = AIHelperActionResolver.resolve(advice: updAdvice, context: updCtx, app: app)
                try expect((updBundle.perRecommendation[updRec.id] ?? []).contains(where: { $0.category == .openUpdatePage }), "Updater should bind Open Update Page action")
                try expect(!updBundle.followUpActions.isEmpty, "Updater should always provide follow-up next-step actions when updates exist")

                // Even with empty recommendations, follow-up actions still surface safe next steps
                let generalAdvice = AIHelperAdvice(
                    headline: "Updates available", summary: "You have 1 update waiting.", verdict: .recommendedAction, whyItMatters: "",
                    recommendations: [],
                    cautions: [], modelUsed: "test", elapsedSeconds: 0.1, promptTokens: nil, completionTokens: nil, httpStatus: 200, wasStreaming: false
                )
                let generalBundle = AIHelperActionResolver.resolve(advice: generalAdvice, context: updCtx, app: app)
                try expect(generalBundle.followUpActions.contains(where: { $0.category == .openUpdatePage }), "Follow-up actions should appear even when AI returns prose-only explanation")
            }

            return "all 14 module contexts, username/sensitive-parent redaction, Keychain-free preview, action resolution, synonym/newline parsing and streamed advice verified"
        }
    }

    private static func awaitSelfUpdaterStage(feed: UpdateFeed, bundleID: String) throws -> StagedUpdate {
        let semaphore = DispatchSemaphore(value: 0)
        var outcome: Result<StagedUpdate, Error>?
        Task.detached {
            do {
                let staged = try await SelfUpdater.stageUpdate(
                    feed: feed,
                    expectedBundleID: bundleID,
                    allowLocalFile: true,
                    verifyCodeSign: false,
                    progress: { _, _ in }
                )
                outcome = .success(staged)
            } catch {
                outcome = .failure(error)
            }
            semaphore.signal()
        }
        semaphore.wait()
        return try outcome!.get()
    }
}

struct HomePaths {
    var home: URL
    var apps: URL { home.appendingPathComponent("Applications", isDirectory: true) }
}

enum Fixture {
    static func build(home: URL) throws {
        let fm = FileManager.default
        func dir(_ relative: String) throws -> URL {
            let url = home.appendingPathComponent(relative, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        func file(_ relative: String, size: Int = 4096, modified: Date? = nil) throws -> URL {
            let url = home.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 0x41, count: size).write(to: url)
            if let modified { try fm.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
            return url
        }
        func preference(_ relative: String) throws -> URL {
            let url = home.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: ["fixture": true], format: .binary, options: 0)
            try data.write(to: url)
            return url
        }
        let old = Date().addingTimeInterval(-10 * 86_400)
        let recent = Date().addingTimeInterval(-60)

        _ = try dir("Library/Caches/com.example.cache")
        _ = try file("Library/Caches/com.example.cache/cache.bin", size: 24_000, modified: old)
        _ = try file("Library/Caches/TemporaryItems/old.tmp", size: 4_000, modified: old)
        _ = try file("Library/Caches/com.denied")
        _ = try dir("Library/Logs/denied")
        _ = try file("Library/Logs/denied/old.log", size: 3_000, modified: old)
        _ = try file("Library/Logs/old.log", size: 5_000, modified: old)
        _ = try file("Library/Logs/DiagnosticReports/old.ips", size: 6_000, modified: old)
        _ = try file("Library/Logs/DiagnosticReports/new.ips", size: 6_000, modified: recent)
        _ = try file("Library/Application Support/MobileSync/Backup/backup.bin", size: 10_000, modified: old)
        _ = try file(".Trash/junk.txt", size: 2_000)
        _ = try file("Documents/keep.txt", size: 1_000)
        _ = try file("Documents/delete-me.txt", size: 1_000)
        _ = try file("Documents/target.txt", size: 100)
        _ = try file("Downloads/report.pdf", size: 12_000)
        _ = try file("tmp/leftover.tmp", size: 2_000, modified: old)

        let desktop = try dir("Desktop")
        try fm.createSymbolicLink(atPath: desktop.appendingPathComponent("Broken Link").path, withDestinationPath: "/no/such/target")

        // LaunchAgents: one invalid, one valid.
        let bad: [String: Any] = ["Label": "com.test.bad", "Program": "/nonexistent/program", "RunAtLoad": true]
        let good: [String: Any] = ["Label": "com.test.good", "Program": "/bin/ls"]
        let agents = try dir("Library/LaunchAgents")
        try PropertyListSerialization.data(fromPropertyList: bad, format: .xml, options: 0).write(to: agents.appendingPathComponent("com.test.bad.plist"))
        try PropertyListSerialization.data(fromPropertyList: good, format: .xml, options: 0).write(to: agents.appendingPathComponent("com.test.good.plist"))
        let relative: [String: Any] = ["Label": "com.test.relative", "WorkingDirectory": "/bin", "Program": "ls", "RunAtLoad": true]
        try PropertyListSerialization.data(fromPropertyList: relative, format: .xml, options: 0).write(to: agents.appendingPathComponent("com.test.relative.plist"))
        _ = try file("Applications/TestApp.app/Contents/Resources/not-a-program.txt")
        let appOwnedMissing: [String: Any] = [
            "Label": "com.test.owned",
            "Program": home.appendingPathComponent("Applications/TestApp.app/Contents/MacOS/Gone").path,
        ]
        try PropertyListSerialization.data(fromPropertyList: appOwnedMissing, format: .xml, options: 0).write(to: agents.appendingPathComponent("com.test.owned.plist"))
        let appOwnedFile: [String: Any] = [
            "Label": "com.test.ownedfile",
            "Program": home.appendingPathComponent("Applications/TestApp.app/Contents/Resources/not-a-program.txt").path,
        ]
        try PropertyListSerialization.data(fromPropertyList: appOwnedFile, format: .xml, options: 0).write(to: agents.appendingPathComponent("com.test.ownedfile.plist"))
        let noProgram: [String: Any] = ["Label": "com.test.noprogram", "RunAtLoad": true]
        try PropertyListSerialization.data(fromPropertyList: noProgram, format: .xml, options: 0).write(to: agents.appendingPathComponent("com.test.noprogram.plist"))
        let brokenPrefs = home.appendingPathComponent("Library/Preferences", isDirectory: true)
        try fm.createDirectory(at: brokenPrefs, withIntermediateDirectories: true)
        try Data("this is not a property list".utf8).write(to: brokenPrefs.appendingPathComponent("com.test.broken.plist"))

        // Confirmed leftovers (two locations) and one uncertain leftover.
        _ = try file("Library/Caches/com.leftover.app/left.bin", size: 4_000)
        _ = try preference("Library/Preferences/com.leftover.app.plist")
        _ = try file("Library/Caches/com.single.app/only.bin", size: 4_000)
        _ = try preference("Library/Preferences/com.other.app.plist")

        // Fake app bundle with bundle identifier, version and support files.
        let app = try dir("Applications/TestApp.app/Contents")
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.test.app",
            "CFBundleName": "Test App",
            "CFBundleDisplayName": "Test App",
            "CFBundleShortVersionString": "2.1",
            "CFBundleVersion": "21",
            "CFBundlePackageType": "APPL"
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        _ = try file("Applications/TestApp.app/Contents/MacOS/TestApp", size: 20_000)
        _ = try file("Library/Caches/com.test.app/cache.bin", size: 7_000)
        _ = try file("Library/Logs/com.test.app/test.log", size: 2_000)
        _ = try preference("Library/Preferences/com.test.app.plist")
        _ = try file("Library/Application Support/com.test.app/data.bin", size: 9_000)
        _ = try dir("Library/Containers/com.test.app/Data")
        _ = try file("Library/Containers/com.test.app/Data/user.db", size: 5_000)
        _ = try dir("Library/Group Containers/group.com.test.shared")
        _ = try file("Library/Group Containers/group.com.test.shared/shared.bin", size: 8_000)

        // Fake Opera profile, extension, history database and download record.
        let opera = try dir("Library/Application Support/com.operasoftware.Opera/Default")
        _ = try file("Library/Application Support/com.operasoftware.Opera/Default/Cache/cache.bin", size: 8_000)
        _ = try file("Library/Application Support/com.operasoftware.Opera/Default/Cookies", size: 1_200)
        _ = try file("Library/Application Support/com.operasoftware.Opera/Default/Local Storage/leveldb/data.ldb", size: 2_000)
        let historyDB = opera.appendingPathComponent("History")
        try fm.createDirectory(at: opera, withIntermediateDirectories: true)
        for sql in [
            "CREATE TABLE downloads(id INTEGER PRIMARY KEY, target_path TEXT);",
            "CREATE TABLE downloads_url_chains(id INTEGER, chain_index INTEGER, url TEXT);",
            "CREATE TABLE downloads_slices(id INTEGER, offset INTEGER);",
            "INSERT INTO downloads(id, target_path) VALUES (1, '\(home.appendingPathComponent("Downloads/report.pdf").path)');",
            "INSERT INTO downloads_url_chains(id, chain_index, url) VALUES (1, 0, 'https://example.test/report.pdf');"
        ] {
            let result = Shell.run(FsTool.sqlitePath, [historyDB.path, sql], timeout: 10)
            if !result.succeeded { throw TestFailure.failed("sqlite setup failed: \(result.stderr)") }
        }
        let prefs: [String: Any] = ["extensions": ["settings": ["abcdefghijklmnop": ["state": 1]]]]
        try JSONSerialization.data(withJSONObject: prefs).write(to: opera.appendingPathComponent("Preferences"))
        let ext = try dir("Library/Application Support/com.operasoftware.Opera/Default/Extensions/abcdefghijklmnop/1.2.3")
        let manifest: [String: Any] = ["name": "Test Extension", "version": "1.2.3", "manifest_version": 3]
        try JSONSerialization.data(withJSONObject: manifest).write(to: ext.appendingPathComponent("manifest.json"))

        // Safari download history (binary plist with one record).
        _ = try dir("Library/Safari")
        let safariDownloads: [[String: Any]] = [["URL": "https://example.test/report.pdf", "Path": home.appendingPathComponent("Downloads/report.pdf").path]]
        try PropertyListSerialization.data(fromPropertyList: safariDownloads, format: .binary, options: 0)
            .write(to: home.appendingPathComponent("Library/Safari/Downloads.plist"))

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path)
    }
}


final class MockUpdateProtocol: URLProtocol {
    nonisolated(unsafe) static var payload: Data?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let payload = MockUpdateProtocol.payload else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: payload)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class AsyncBox<T>: @unchecked Sendable {
    var value: T?
}

func runAsync<T>(_ operation: @escaping () async -> T) -> T {
    let semaphore = DispatchSemaphore(value: 0)
    let box = AsyncBox<T>()
    Task {
        box.value = await operation()
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    return box.value!
}

func readRequestBody(_ request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    let bufferSize = 4096
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    defer { buffer.deallocate() }
    while stream.hasBytesAvailable {
        let count = stream.read(buffer, maxLength: bufferSize)
        if count > 0 { data.append(buffer, count: count) }
        else { break }
    }
    return data.isEmpty ? nil : data
}

final class MockAIProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = MockAIProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        let (response, data) = handler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

func runAsyncThrowing<T>(_ operation: @escaping () async throws -> T) throws -> T {
    let semaphore = DispatchSemaphore(value: 0)
    let box = AsyncBox<Result<T, Error>>()
    Task {
        do {
            box.value = .success(try await operation())
        } catch {
            box.value = .failure(error)
        }
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    return try box.value!.get()
}

func runOnMainActor<T>(_ operation: @escaping @MainActor () async -> T) -> T {
    let semaphore = DispatchSemaphore(value: 0)
    let box = AsyncBox<T>()
    Task { @MainActor in
        box.value = await operation()
        semaphore.signal()
    }
    while semaphore.wait(timeout: .now() + 0.02) == .timedOut {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    return box.value!
}
