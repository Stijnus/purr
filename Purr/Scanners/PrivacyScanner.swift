import Foundation
import AppKit

enum BrowserKind: String, Codable, CaseIterable, Sendable {
    case safari
    case chrome
    case chromeBeta
    case chromeCanary
    case brave
    case arc
    case vivaldi
    case edge
    case opera
    case firefox
    case firefoxDev
    case zen
    case orion

    var displayName: String {
        switch self {
        case .safari: return "Safari"
        case .chrome: return "Google Chrome"
        case .chromeBeta: return "Google Chrome Beta"
        case .chromeCanary: return "Google Chrome Canary"
        case .brave: return "Brave Browser"
        case .arc: return "Arc"
        case .vivaldi: return "Vivaldi"
        case .edge: return "Microsoft Edge"
        case .opera: return "Opera"
        case .firefox: return "Firefox"
        case .firefoxDev: return "Firefox Developer Edition"
        case .zen: return "Zen Browser"
        case .orion: return "Orion"
        }
    }

    var bundleID: String {
        switch self {
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .chromeBeta: return "com.google.Chrome.beta"
        case .chromeCanary: return "com.google.Chrome.canary"
        case .brave: return "com.brave.Browser"
        case .arc: return "company.thebrowser.Browser"
        case .vivaldi: return "com.vivaldi.Vivaldi"
        case .edge: return "com.microsoft.edgemac"
        case .opera: return "com.operasoftware.Opera"
        case .firefox: return "org.mozilla.firefox"
        case .firefoxDev: return "org.mozilla.firefoxdeveloperedition"
        case .zen: return "app.zen-browser.zen"
        case .orion: return "com.kagi.kagimacOS"
        }
    }

    var isChromium: Bool {
        switch self {
        case .chrome, .chromeBeta, .chromeCanary, .brave, .arc, .vivaldi, .edge, .opera:
            return true
        default:
            return false
        }
    }

    var isGecko: Bool {
        switch self {
        case .firefox, .firefoxDev, .zen:
            return true
        default:
            return false
        }
    }

    var passwordURL: String {
        switch self {
        case .safari: return "x-apple.systempreferences:com.apple.Passwords-Settings.extension"
        case .chrome, .chromeBeta, .chromeCanary: return "chrome://settings/passwords"
        case .brave: return "brave://password-manager/passwords"
        case .arc: return "arc://settings/passwords"
        case .vivaldi: return "vivaldi://settings/passwords"
        case .edge: return "edge://settings/passwords"
        case .opera: return "opera://settings/passwords"
        case .firefox, .firefoxDev, .zen: return "about:logins"
        case .orion: return "orion://settings"
        }
    }

    var extensionsURL: String {
        switch self {
        case .safari: return "safari"
        case .chrome, .chromeBeta, .chromeCanary: return "chrome://extensions"
        case .brave: return "brave://extensions"
        case .arc: return "arc://extensions"
        case .vivaldi: return "vivaldi://extensions"
        case .edge: return "edge://extensions"
        case .opera: return "opera://extensions"
        case .firefox, .firefoxDev, .zen: return "about:addons"
        case .orion: return "orion://extensions"
        }
    }
}

struct BrowserProfileSummary: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var browser: BrowserKind
    var profileName: String
    var root: URL
    var isRunning: Bool

    var hasProfile: Bool { !id.hasSuffix("|no-profile") }
}

struct RecentItemSummary: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var name: String
    var count: Int
    var path: String
}

struct TCCPermissionCategory: Identifiable, Hashable, Codable, Sendable {
    var id: String
    var title: String
    var symbol: String
    var settingsURL: String
    var tccServiceKey: String
    var grantedApps: [String]
    var readable: Bool
}

enum PrivacyScanner {
    struct Result: Sendable {
        var report: ScanReport
        var profiles: [BrowserProfileSummary]
        var recentItems: [RecentItemSummary]
        var tccCategories: [TCCPermissionCategory]
        var notes: [String]
    }

    static func scan(
        ignoreList: [String],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> Result {
        let started = Date()
        var items: [ScanItem] = []
        var skipped: [SkippedItem] = []
        var profiles: [BrowserProfileSummary] = []
        var notes: [String] = []

        let browsers = BrowserKind.allCases
        for (index, browser) in browsers.enumerated() {
            if cancelled() { break }
            progress(ScanProgress(fraction: 0.05 + 0.78 * Double(index) / Double(browsers.count), message: L("Scanning %@…", browser.displayName)))
            switch browser {
            case .safari:
                let safari = scanSafari(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                items += safari.items
                if let profile = safari.profile { profiles.append(profile) }
            case .chrome, .chromeBeta, .chromeCanary, .brave, .arc, .vivaldi, .edge, .opera:
                let chromium = scanChromium(
                    browser: browser,
                    ignoreList: ignoreList,
                    skipped: &skipped,
                    cancelled: cancelled
                )
                items += chromium.items
                profiles += chromium.profiles
            case .firefox, .firefoxDev, .zen:
                let gecko = scanGecko(browser: browser, ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                items += gecko.items
                profiles += gecko.profiles
            case .orion:
                let orion = scanOrion(ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                items += orion.items
                profiles += orion.profiles
            }
        }

        let knownBrowsers = Set(profiles.map { $0.browser })
        for browser in BrowserKind.allCases where !knownBrowsers.contains(browser) && SystemActions.isInstalled(browser.bundleID) {
            profiles.append(BrowserProfileSummary(
                id: "\(browser.rawValue)|no-profile",
                browser: browser,
                profileName: L("No profile yet"),
                root: URL(fileURLWithPath: "/"),
                isRunning: SystemActions.isRunning(bundleID: browser.bundleID)
            ))
        }

        progress(ScanProgress(fraction: 0.88, message: L("Scanning %@…", L("Recent items"))))
        let recents = recentItemSummaries()
        if !recents.isEmpty {
            for recent in recents {
                var item = ScanItem.make(
                    url: URL(fileURLWithPath: recent.path),
                    category: .recentItems,
                    size: 0,
                    fingerprint: FileFingerprint(size: 0, modified: nil, isDirectory: false),
                    location: PathDisplay.short(recent.path),
                    detail: L("Recent items are managed by macOS. Open Finder or the Apple menu to review and clear them."),
                    informational: true,
                    scope: .none
                )
                item.name = recent.name
                items.append(item)
            }
        }

        let tcc = tccPermissionCategories()

        notes.append(L("Cookies and site data sign you out"))
        notes.append(L("Clearing cache does not sign you out."))
        notes.append(L("Downloaded files are kept. Only the list of downloads is cleared."))
        notes.append(L("Close the browser before clearing history or cookies."))
        notes.append(L("Passwords, autofill data and payment cards are never touched by Purr."))
        notes.append(L("Browsers are read where their profiles are available. Safari data is protected by macOS and may require permission."))

        var seen = Set<String>()
        items = items.filter { seen.insert($0.id).inserted }
        items.sort { lhs, rhs in
            if lhs.location != rhs.location { return lhs.location < rhs.location }
            if lhs.category != rhs.category { return categoryOrder(lhs.category) < categoryOrder(rhs.category) }
            return lhs.size > rhs.size
        }
        return Result(
            report: ScanReport(scannedAt: Date(), items: items, skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started)),
            profiles: profiles,
            recentItems: recents,
            tccCategories: tcc,
            notes: notes
        )
    }

    static func categoryOrder(_ category: ItemCategory) -> Int {
        switch category {
        case .browserCache: return 0
        case .cookies: return 1
        case .websiteData: return 2
        case .browsingHistory: return 3
        case .downloadHistory: return 4
        case .recentItems: return 5
        default: return 9
        }
    }

    // MARK: TCC Privacy Permissions overview (read-only)

    static func tccPermissionCategories() -> [TCCPermissionCategory] {
        let definitions: [(id: String, title: String, symbol: String, anchor: String, service: String)] = [
            ("fda", L("Full Disk Access"), "internaldrive.fill", "Privacy_AllFiles", "kTCCServiceSystemPolicyAllFiles"),
            ("camera", L("Camera"), "camera.fill", "Privacy_Camera", "kTCCServiceCamera"),
            ("microphone", L("Microphone"), "mic.fill", "Privacy_Microphone", "kTCCServiceMicrophone"),
            ("screen", L("Screen Recording"), "rectangle.dashed.badge.record", "Privacy_ScreenCapture", "kTCCServiceScreenCapture"),
            ("accessibility", L("Accessibility"), "figure.walk.circle.fill", "Privacy_Accessibility", "kTCCServiceAccessibility"),
            ("location", L("Location Services"), "location.fill", "Privacy_LocationServices", "kTCCServiceLocation"),
            ("automation", L("Automation"), "gearshape.2.fill", "Privacy_Automation", "kTCCServiceAppleEvents"),
            ("localnet", L("Local Network"), "network", "Privacy_LocalNetwork", "kTCCServiceLocalNetwork"),
        ]

        // Best-effort read of user TCC database only if already readable (never forces FDA).
        let userTCC = AppPaths.applicationSupport.appendingPathComponent("com.apple.TCC/TCC.db")
        var grantedByService: [String: [String]] = [:]
        var readable = false
        if FileManager.default.isReadableFile(atPath: userTCC.path) {
            let query = "SELECT service, client FROM access WHERE auth_value = 2;"
            let run = Shell.run(FsTool.sqlitePath, ["-readonly", "-separator", "\t", userTCC.path, query], timeout: 5)
            if run.succeeded {
                readable = true
                for line in run.stdout.components(separatedBy: .newlines) {
                    let parts = line.components(separatedBy: "\t")
                    guard parts.count >= 2 else { continue }
                    let service = parts[0].trimmingCharacters(in: .whitespaces)
                    let client = parts[1].trimmingCharacters(in: .whitespaces)
                    guard !service.isEmpty, !client.isEmpty else { continue }
                    var list = grantedByService[service] ?? []
                    if !list.contains(client) { list.append(client) }
                    grantedByService[service] = list
                }
            }
        }

        return definitions.map { def in
            TCCPermissionCategory(
                id: def.id,
                title: def.title,
                symbol: def.symbol,
                settingsURL: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(def.anchor)",
                tccServiceKey: def.service,
                grantedApps: (grantedByService[def.service] ?? []).sorted(),
                readable: readable
            )
        }
    }

    // MARK: Safari

    static func scanSafari(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> (items: [ScanItem], profile: BrowserProfileSummary?) {
        let running = SystemActions.isRunning(bundleID: BrowserKind.safari.bundleID)
        var items: [ScanItem] = []
        let root = AppPaths.safari
        let container = AppPaths.containers.appendingPathComponent("com.apple.Safari/Data", isDirectory: true)
        let profile = BrowserProfileSummary(
            id: "safari|default",
            browser: .safari,
            profileName: "Safari",
            root: root,
            isRunning: running
        )
        let safariLocation = "Safari"

        items += add(file: root.appendingPathComponent("History.db"), category: .browsingHistory, browser: .safari, profile: "Safari", running: running, location: safariLocation, detail: L("Clearing history removes the list of sites you visited. You stay signed in."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        items += add(file: root.appendingPathComponent("Downloads.plist"), category: .downloadHistory, browser: .safari, profile: "Safari", running: running, location: safariLocation, detail: L("Downloaded files are kept. Only the list of downloads is cleared."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        items += add(file: container.appendingPathComponent("Library/Cookies/Cookies.binarycookies"), category: .cookies, browser: .safari, profile: "Safari", running: running, location: safariLocation, detail: L("Cookies and site data sign you out"), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        items += add(file: AppPaths.safariCaches, category: .browserCache, browser: .safari, profile: "Safari", running: running, location: safariLocation, detail: L("Clearing cache does not sign you out."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        items += add(file: AppPaths.caches.appendingPathComponent("com.apple.Safari.SafeBrowsing"), category: .browserCache, browser: .safari, profile: "Safari", running: running, location: safariLocation, detail: L("Clearing cache does not sign you out."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        for name in ["LocalStorage", "WebsiteData"] {
            items += add(file: root.appendingPathComponent(name), category: .websiteData, browser: .safari, profile: "Safari", running: running, location: safariLocation, detail: L("Clearing this data will sign you out of websites."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        }
        let hasProfile = !items.isEmpty || FileManager.default.fileExists(atPath: root.path) || FileManager.default.fileExists(atPath: container.path)
        return (items, hasProfile ? profile : nil)
    }

    // MARK: Orion (WebKit)

    static func scanOrion(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> (items: [ScanItem], profiles: [BrowserProfileSummary]) {
        let root = AppPaths.applicationSupport.appendingPathComponent("Orion/Defaults", isDirectory: true)
        guard readableProfileDirectory(root, skipped: &skipped) else { return ([], []) }
        let running = SystemActions.isRunning(bundleID: BrowserKind.orion.bundleID)
        var items: [ScanItem] = []
        let location = "Orion"
        items += add(file: AppPaths.caches.appendingPathComponent("com.kagi.kagimacOS"), category: .browserCache, browser: .orion, profile: "Default", running: running, location: location, detail: L("Clearing cache does not sign you out."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        items += add(file: root.appendingPathComponent("history"), category: .browsingHistory, browser: .orion, profile: "Default", running: running, location: location, detail: L("Clearing history removes the list of sites you visited. You stay signed in."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        items += add(file: root.appendingPathComponent("cookies"), category: .cookies, browser: .orion, profile: "Default", running: running, location: location, detail: L("Clearing this data will sign you out of websites."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        items += add(file: root.appendingPathComponent("WebsiteData"), category: .websiteData, browser: .orion, profile: "Default", running: running, location: location, detail: L("Clearing this data will sign you out of websites."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
        let profile = BrowserProfileSummary(id: "orion|\(root.path)", browser: .orion, profileName: "Default", root: root, isRunning: running)
        return (items, [profile])
    }

    // MARK: Chromium

    static func chromiumProfileRoot(for browser: BrowserKind) -> URL? {
        switch browser {
        case .chrome:
            return AppPaths.applicationSupport.appendingPathComponent("Google/Chrome", isDirectory: true)
        case .chromeBeta:
            return AppPaths.applicationSupport.appendingPathComponent("Google/Chrome Beta", isDirectory: true)
        case .chromeCanary:
            return AppPaths.applicationSupport.appendingPathComponent("Google/Chrome Canary", isDirectory: true)
        case .brave:
            return AppPaths.applicationSupport.appendingPathComponent("BraveSoftware/Brave-Browser", isDirectory: true)
        case .arc:
            return AppPaths.applicationSupport.appendingPathComponent("Arc/User Data", isDirectory: true)
        case .vivaldi:
            return AppPaths.applicationSupport.appendingPathComponent("Vivaldi", isDirectory: true)
        case .edge:
            return AppPaths.applicationSupport.appendingPathComponent("Microsoft Edge", isDirectory: true)
        case .opera:
            return AppPaths.applicationSupport.appendingPathComponent("com.operasoftware.Opera", isDirectory: true)
        default:
            return nil
        }
    }

    static func scanChromium(
        browser: BrowserKind,
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> (items: [ScanItem], profiles: [BrowserProfileSummary]) {
        guard let root = chromiumProfileRoot(for: browser) else { return ([], []) }
        var items: [ScanItem] = []
        var profiles: [BrowserProfileSummary] = []
        let running = SystemActions.isRunning(bundleID: browser.bundleID)
        if readableProfileDirectory(root, skipped: &skipped) {
            for profileURL in ExtensionsScanner.discoverChromiumProfiles(root: root) {
                if cancelled() { break }
                let profileName = profileURL.standardizedFileURL == root.standardizedFileURL ? "Default" : profileURL.lastPathComponent
                profiles.append(BrowserProfileSummary(
                    id: "\(browser.rawValue)|\(profileURL.path)",
                    browser: browser,
                    profileName: profileName,
                    root: profileURL,
                    isRunning: running
                ))
                let location = "\(browser.displayName) — \(profileName)"
                let caches = ["Cache", "Code Cache", "GPUCache", "ShaderCache", "GrShaderCache", "GraphiteDawnCache", "DawnCache"]
                for cache in caches {
                    items += add(file: profileURL.appendingPathComponent(cache), category: .browserCache, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing cache does not sign you out."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                }
                for macCache in chromiumSystemCachePaths(browser: browser, profileName: profileName) {
                    items += add(file: macCache, category: .browserCache, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing cache does not sign you out."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                }
                let cookies = ["Cookies", "Network/Cookies"]
                for cookie in cookies {
                    items += add(file: profileURL.appendingPathComponent(cookie), category: .cookies, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing this data will sign you out of websites."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                }
                for website in ["Local Storage", "Session Storage", "IndexedDB", "WebSQL", "Service Worker", "CacheStorage", "File System"] {
                    items += add(file: profileURL.appendingPathComponent(website), category: .websiteData, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing this data will sign you out of websites."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                }
                for history in ["History", "Top Sites", "Visited Links"] {
                    items += add(file: profileURL.appendingPathComponent(history), category: .browsingHistory, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing history removes the list of sites you visited. You stay signed in."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
                }
                items += add(file: profileURL.appendingPathComponent("History"), category: .downloadHistory, browser: browser, profile: profileName, running: running, location: location, detail: L("Downloaded files are kept. Only the list of downloads is cleared."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            }
        }
        return (items, profiles)
    }

    private static func chromiumSystemCachePaths(browser: BrowserKind, profileName: String) -> [URL] {
        let base: URL
        switch browser {
        case .chrome:
            base = AppPaths.caches.appendingPathComponent("Google/Chrome/\(profileName)", isDirectory: true)
            return [base.appendingPathComponent("Cache"), base.appendingPathComponent("Code Cache")]
        case .chromeBeta:
            base = AppPaths.caches.appendingPathComponent("Google/Chrome Beta/\(profileName)", isDirectory: true)
            return [base.appendingPathComponent("Cache"), base.appendingPathComponent("Code Cache")]
        case .chromeCanary:
            base = AppPaths.caches.appendingPathComponent("Google/Chrome Canary/\(profileName)", isDirectory: true)
            return [base.appendingPathComponent("Cache"), base.appendingPathComponent("Code Cache")]
        case .brave:
            base = AppPaths.caches.appendingPathComponent("BraveSoftware/Brave-Browser/\(profileName)", isDirectory: true)
            return [base.appendingPathComponent("Cache"), base.appendingPathComponent("Code Cache")]
        case .arc:
            base = AppPaths.caches.appendingPathComponent("Arc/\(profileName)", isDirectory: true)
            let alt = AppPaths.caches.appendingPathComponent("company.thebrowser.Browser", isDirectory: true)
            return [base.appendingPathComponent("Cache"), base.appendingPathComponent("Code Cache"), alt.appendingPathComponent("Cache")]
        case .vivaldi:
            base = AppPaths.caches.appendingPathComponent("Vivaldi/\(profileName)", isDirectory: true)
            return [base.appendingPathComponent("Cache"), base.appendingPathComponent("Code Cache")]
        case .edge:
            base = AppPaths.caches.appendingPathComponent("Microsoft Edge/\(profileName)", isDirectory: true)
            return [base.appendingPathComponent("Cache"), base.appendingPathComponent("Code Cache")]
        case .opera:
            let root = AppPaths.caches.appendingPathComponent("com.operasoftware.Opera", isDirectory: true)
            return [root.appendingPathComponent("Cache"), root.appendingPathComponent("\(profileName)/Cache")]
        default:
            return []
        }
    }

    // MARK: Gecko (Firefox, Firefox Developer Edition, Zen Browser)

    private static func readableProfileDirectory(_ url: URL, skipped: inout [SkippedItem]) -> Bool {
        guard access(url.path, R_OK | X_OK) != 0 else { return true }
        if errno == EACCES || errno == EPERM {
            skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Permission denied"), category: nil, unreadable: true))
        }
        return false
    }

    static func scanFirefox(
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> (items: [ScanItem], profiles: [BrowserProfileSummary]) {
        scanGecko(browser: .firefox, ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
    }

    static func scanGecko(
        browser: BrowserKind,
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> (items: [ScanItem], profiles: [BrowserProfileSummary]) {
        let root: URL
        let cacheRoot: URL
        switch browser {
        case .firefox, .firefoxDev:
            root = AppPaths.applicationSupport.appendingPathComponent("Firefox/Profiles", isDirectory: true)
            cacheRoot = AppPaths.caches.appendingPathComponent("Firefox/Profiles", isDirectory: true)
        case .zen:
            root = AppPaths.applicationSupport.appendingPathComponent("zen/Profiles", isDirectory: true)
            cacheRoot = AppPaths.caches.appendingPathComponent("zen/Profiles", isDirectory: true)
        default:
            return ([], [])
        }
        guard readableProfileDirectory(root, skipped: &skipped) else { return ([], []) }
        let running = SystemActions.isRunning(bundleID: browser.bundleID)
        var items: [ScanItem] = []
        var profiles: [BrowserProfileSummary] = []
        for profileURL in FileSafety.children(of: root) where FileSafety.isDirectory(profileURL) {
            if cancelled() { break }
            let profileName = profileURL.lastPathComponent
            let isDevProfile = profileName.lowercased().contains("dev-edition")
            if browser == .firefoxDev && !isDevProfile { continue }
            if browser == .firefox && isDevProfile { continue }
            profiles.append(BrowserProfileSummary(
                id: "\(browser.rawValue)|\(profileURL.path)",
                browser: browser,
                profileName: profileName,
                root: profileURL,
                isRunning: running
            ))
            let location = "\(browser.displayName) — \(profileName)"
            let macGeckoCache = cacheRoot.appendingPathComponent("\(profileName)/cache2", isDirectory: true)
            items += add(file: macGeckoCache, category: .browserCache, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing cache does not sign you out."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            items += add(file: profileURL.appendingPathComponent("cache2"), category: .browserCache, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing cache does not sign you out."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            items += add(file: profileURL.appendingPathComponent("cookies.sqlite"), category: .cookies, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing this data will sign you out of websites."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            items += add(file: profileURL.appendingPathComponent("places.sqlite"), category: .browsingHistory, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing history removes the list of sites you visited. You stay signed in."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            items += add(file: profileURL.appendingPathComponent("places.sqlite"), category: .downloadHistory, browser: browser, profile: profileName, running: running, location: location, detail: L("Downloaded files are kept. Only the list of downloads is cleared."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            for website in ["storage", "IndexedDB"] {
                items += add(file: profileURL.appendingPathComponent(website), category: .websiteData, browser: browser, profile: profileName, running: running, location: location, detail: L("Clearing this data will sign you out of websites."), ignoreList: ignoreList, skipped: &skipped, cancelled: cancelled)
            }
        }
        return (items, profiles)
    }

    // MARK: Item helper

    static func add(
        file: URL,
        category: ItemCategory,
        browser: BrowserKind,
        profile: String,
        running: Bool,
        location: String,
        detail: String,
        ignoreList: [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ScanItem] {
        guard !cancelled() else { return [] }
        var metadata = stat()
        guard lstat(file.path, &metadata) == 0 else {
            if errno == EACCES || errno == EPERM {
                skipped.append(SkippedItem(path: PathDisplay.short(file.path), reason: L("Permission denied"), category: category, unreadable: true))
            }
            return []
        }
        if FileSafety.isSymbolicLink(file) {
            skipped.append(SkippedItem(path: PathDisplay.short(file.path), reason: L("Symbolic links"), category: category))
            return []
        }
        if DiskCleanupScanner.blocksIgnored(file, ignoreList) {
            skipped.append(SkippedItem(path: PathDisplay.short(file.path), reason: L("This folder is on the ignore list."), category: category))
            return []
        }
        guard FileManager.default.isReadableFile(atPath: file.path), let fingerprint = FileSafety.fingerprint(of: file) else {
            skipped.append(SkippedItem(path: PathDisplay.short(file.path), reason: L("Permission denied"), category: category, unreadable: true))
            return []
        }
        var item = ScanItem.make(
            url: file,
            category: category,
            size: fingerprint.size,
            fingerprint: fingerprint,
            location: location,
            detail: detail,
            evidence: [L("Profile: %@", profile)],
            bundleID: browser.bundleID,
            appName: browser.displayName,
            scope: .privacy
        )
        item.isRunningApp = running
        if category == .browsingHistory || category == .cookies || category == .websiteData || category == .downloadHistory {
            item.isProtected = running
        }
        if category == .downloadHistory {
            item.id = "\(category.rawValue)|downloads|\(file.path)"
            item.size = 0
        }
        return [item]
    }

    static func sidecarItems(for item: ScanItem) -> [ScanItem] {
        guard item.category == .cookies || item.category == .browsingHistory || item.category == .websiteData else { return [] }
        if isFirefoxHistory(item) { return [] }
        var result: [ScanItem] = []
        for suffix in ["-wal", "-shm"] {
            let url = URL(fileURLWithPath: item.path + suffix)
            guard FileManager.default.fileExists(atPath: url.path), !FileSafety.isSymbolicLink(url) else { continue }
            guard let fp = FileSafety.fingerprint(of: url) else { continue }
            var side = ScanItem.make(
                url: url,
                category: item.category,
                size: fp.size,
                fingerprint: fp,
                location: item.location,
                detail: item.detail,
                bundleID: item.bundleID,
                appName: item.appName,
                scope: .privacy
            )
            side.isProtected = item.isProtected
            side.isRunningApp = item.isRunningApp
            result.append(side)
        }
        return result
    }

    // MARK: Recent items

    static func recentItemSummaries() -> [RecentItemSummary] {
        let root = AppPaths.sharedFileLists
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let mapping: [(prefix: String, name: String)] = [
            ("com.apple.LSSharedFileList.RecentApplications", L("Recent applications")),
            ("com.apple.LSSharedFileList.RecentDocuments", L("Recent documents")),
            ("com.apple.LSSharedFileList.RecentServers", L("Recent servers")),
            ("com.apple.LSSharedFileList.RecentHosts", L("Recent servers")),
            ("com.apple.LSSharedFileList.RecentFolders", L("Recent items")),
        ]
        var seenNames = Set<String>()
        var summaries: [RecentItemSummary] = []
        for url in FileSafety.children(of: root) {
            guard let match = mapping.first(where: { url.lastPathComponent.hasPrefix($0.prefix) }) else { continue }
            guard seenNames.insert(match.name).inserted else { continue }
            var count = 0
            if let data = try? Data(contentsOf: url),
               let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
                if let array = plist as? [Any] { count = array.count }
                if let dict = plist as? [String: Any], let items = dict["items"] as? [Any] { count = items.count }
            }
            summaries.append(RecentItemSummary(id: match.name, name: match.name, count: count, path: url.path))
        }
        return summaries.sorted { $0.name < $1.name }
    }

    // MARK: Clearing Gecko history (Firefox, Firefox Dev, Zen)

    static func isFirefoxHistory(_ item: ScanItem) -> Bool {
        guard item.category == .browsingHistory,
              let bundleID = item.bundleID,
              let browser = BrowserKind.allCases.first(where: { $0.bundleID == bundleID }) else { return false }
        return browser.isGecko
    }

    static func clearFirefoxHistory(item: ScanItem, ignoreList: [String] = []) -> ItemResult {
        let bundleID = item.bundleID ?? BrowserKind.firefox.bundleID
        if SystemActions.isRunning(bundleID: bundleID) {
            return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: L("This browser is running. Quit it and rescan before clearing history or cookies."), bytes: 0)
        }
        if let error = FileSafety.validate(item, scope: .privacy, ignoreList: ignoreList), error != .changed {
            return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: error.localizedDescription, bytes: 0)
        }
        let sql = "PRAGMA busy_timeout=3000; BEGIN; DELETE FROM moz_historyvisits; DELETE FROM moz_inputhistory; DELETE FROM moz_places WHERE foreign_count = 0 AND id NOT IN (SELECT fk FROM moz_bookmarks WHERE fk IS NOT NULL); COMMIT;"
        let run = Shell.run(FsTool.sqlitePath, [item.path, sql], timeout: 12)
        return ItemResult(path: item.path, name: item.name, category: item.category, success: run.succeeded, skipped: false, message: run.succeeded ? nil : run.stderr, bytes: 0)
    }

    // MARK: Clearing download history

    static func clearDownloadHistory(item: ScanItem, ignoreList: [String] = []) -> ItemResult {
        guard let browser = BrowserKind.allCases.first(where: { $0.bundleID == item.bundleID }) else {
            return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: L("Unsupported"), bytes: 0)
        }
        if SystemActions.isRunning(bundleID: browser.bundleID) {
            return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: L("This browser is running. Quit it and rescan before clearing history or cookies."), bytes: 0)
        }
        if let error = FileSafety.validate(item, scope: .privacy, ignoreList: ignoreList) {
            return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: error.localizedDescription, bytes: 0)
        }
        if browser.isChromium {
            let auxiliary = [
                "PRAGMA busy_timeout=3000; DELETE FROM downloads_url_chains;",
                "PRAGMA busy_timeout=3000; DELETE FROM downloads_slices;"
            ]
            for statement in auxiliary {
                _ = Shell.run(FsTool.sqlitePath, [item.path, statement], timeout: 12)
            }
            let primary = Shell.run(FsTool.sqlitePath, [item.path, "PRAGMA busy_timeout=3000; DELETE FROM downloads;"], timeout: 12)
            let success = primary.succeeded
            return ItemResult(path: item.path, name: item.name, category: item.category, success: success, skipped: false, message: success ? nil : (primary.stderr.isEmpty ? L("One or more browser files could not be cleared. Quit the browser and try again.") : primary.stderr), bytes: 0)
        }
        if browser.isGecko {
            let sql = "PRAGMA busy_timeout=3000; DELETE FROM moz_annos WHERE anno_attribute_id IN (SELECT id FROM moz_anno_attributes WHERE name LIKE 'downloads/%');"
            let run = Shell.run(FsTool.sqlitePath, [item.path, sql], timeout: 12)
            return ItemResult(path: item.path, name: item.name, category: item.category, success: run.succeeded, skipped: false, message: run.succeeded ? nil : run.stderr, bytes: 0)
        }
        if browser == .safari {
            guard let data = try? Data(contentsOf: item.url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
                return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: L("Safari data was not readable. Grant Full Disk Access only if you want Safari history and cookies included."), bytes: 0)
            }
            let cleared: Any
            if var dict = plist as? [String: Any] {
                dict["DownloadHistory"] = [Any]()
                cleared = dict
            } else if plist is [Any] {
                cleared = [Any]()
            } else {
                return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: L("Unsupported"), bytes: 0)
            }
            guard let newData = try? PropertyListSerialization.data(fromPropertyList: cleared, format: .binary, options: 0) else {
                return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: L("One or more browser files could not be cleared. Quit the browser and try again."), bytes: 0)
            }
            do {
                try newData.write(to: item.url, options: .atomic)
                return ItemResult(path: item.path, name: item.name, category: item.category, success: true, bytes: 0)
            } catch {
                return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: false, message: (error as NSError).localizedDescription, bytes: 0)
            }
        }
        return ItemResult(path: item.path, name: item.name, category: item.category, success: false, skipped: true, message: L("Unsupported"), bytes: 0)
    }
}
