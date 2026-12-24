import Foundation
import AppKit

enum ExtensionsScanner {
    struct Result: Sendable {
        var records: [ExtensionRecord]
        var skipped: [SkippedItem]
        var notes: [String]
        var duration: TimeInterval
        var browserProfiles: [String]
    }

    static func scan(
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> Result {
        let started = Date()
        var records: [ExtensionRecord] = []
        var skipped: [SkippedItem] = []
        var notes: [String] = []
        var profiles: [String] = []

        progress(ScanProgress(fraction: 0.15, message: L("Scanning %@…", L("System extensions"))))
        records += scanSystemExtensions(notes: &notes)
        if cancelled() { return result(records: records, skipped: skipped, notes: notes, profiles: profiles, started: started) }

        progress(ScanProgress(fraction: 0.4, message: L("Scanning %@…", L("Safari extensions"))))
        records += scanSafariExtensions(notes: &notes)
        if cancelled() { return result(records: records, skipped: skipped, notes: notes, profiles: profiles, started: started) }

        let chromiumBrowsers: [(bundleID: String, appName: String, relativePath: String, url: String, provider: String)] = [
            ("com.google.Chrome", "Google Chrome", "Google/Chrome", "chrome://extensions", "Google"),
            ("com.google.Chrome.beta", "Google Chrome Beta", "Google/Chrome Beta", "chrome://extensions", "Google"),
            ("com.google.Chrome.canary", "Google Chrome Canary", "Google/Chrome Canary", "chrome://extensions", "Google"),
            ("com.brave.Browser", "Brave Browser", "BraveSoftware/Brave-Browser", "brave://extensions", "Brave"),
            ("company.thebrowser.Browser", "Arc", "Arc/User Data", "arc://extensions", "The Browser Company"),
            ("com.vivaldi.Vivaldi", "Vivaldi", "Vivaldi", "vivaldi://extensions", "Vivaldi"),
            ("com.microsoft.edgemac", "Microsoft Edge", "Microsoft Edge", "edge://extensions", "Microsoft"),
            ("com.operasoftware.Opera", "Opera", "com.operasoftware.Opera", "opera://extensions", "Opera"),
        ]
        for (idx, browser) in chromiumBrowsers.enumerated() {
            let frac = 0.45 + 0.38 * Double(idx) / Double(chromiumBrowsers.count)
            progress(ScanProgress(fraction: frac, message: L("Scanning %@…", browser.appName)))
            records += scanChromium(
                bundleID: browser.bundleID,
                appName: browser.appName,
                profileRoot: AppPaths.applicationSupport.appendingPathComponent(browser.relativePath, isDirectory: true),
                managementURL: browser.url,
                provider: browser.provider,
                profiles: &profiles,
                skipped: &skipped,
                cancelled: cancelled
            )
            if cancelled() { return result(records: records, skipped: skipped, notes: notes, profiles: profiles, started: started) }
        }

        progress(ScanProgress(fraction: 0.88, message: L("Scanning %@…", L("Firefox"))))
        records += scanFirefox(profiles: &profiles, skipped: &skipped, cancelled: cancelled)
        if cancelled() { return result(records: records, skipped: skipped, notes: notes, profiles: profiles, started: started) }

        progress(ScanProgress(fraction: 0.94, message: L("Scanning %@…", "Zen Browser")))
        records += scanGeckoExtensions(
            host: "Zen Browser",
            idPrefix: "zen",
            defaultProvider: "Zen",
            profileRoot: AppPaths.applicationSupport.appendingPathComponent("zen/Profiles", isDirectory: true),
            profiles: &profiles,
            skipped: &skipped,
            cancelled: cancelled
        )
        if cancelled() { return result(records: records, skipped: skipped, notes: notes, profiles: profiles, started: started) }

        records.sort { lhs, rhs in
            if lhs.kind != rhs.kind { return kindOrder(lhs.kind) < kindOrder(rhs.kind) }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        notes.append(L("Extension information is limited to what the system exposes."))
        notes.append(L("Browser profiles (Chrome, Brave, Arc, Vivaldi, Edge, Opera, Firefox and Zen) are read only where installed."))
        return result(records: records, skipped: skipped, notes: notes, profiles: profiles, started: started)
    }

    private static func result(records: [ExtensionRecord], skipped: [SkippedItem], notes: [String], profiles: [String], started: Date) -> Result {
        Result(records: records, skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started), browserProfiles: Array(Set(profiles)).sorted())
    }

    static func kindOrder(_ kind: ExtensionRecord.Kind) -> Int {
        switch kind {
        case .system: return 0
        case .safari: return 1
        case .chromium: return 2
        case .firefox: return 3
        }
    }

    // MARK: System extensions

    static func scanSystemExtensions(notes: inout [String]) -> [ExtensionRecord] {
        let run = Shell.run(FsTool.systemExtensionsPath, ["list"], timeout: 15)
        guard run.succeeded else {
            notes.append(L("System extensions") + " — " + L("Unavailable"))
            return []
        }
        return parseSystemExtensions(run.stdout)
    }

    static func parseSystemExtensions(_ output: String) -> [ExtensionRecord] {
        var records: [ExtensionRecord] = []
        var category = ""
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("---") {
                if let id = trimmed.split(separator: " ").dropFirst().first {
                    category = String(id)
                }
                continue
            }
            if trimmed.isEmpty || trimmed.hasPrefix("enabled\t") || trimmed.contains("extension(s)") {
                continue
            }
            // Split before trimming whitespace so blank enabled/active columns
            // separated by leading tabs stay in their original column slots.
            let parts = line.components(separatedBy: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 4 else { continue }
            let enabledMarker = parts[0]
            let team = parts[2]
            let bundleAndVersion = parts[3]
            guard let bundleID = bundleAndVersion.split(separator: " ").first.map(String.init) else { continue }
            var version = ""
            if let start = bundleAndVersion.firstIndex(of: "("), let end = bundleAndVersion.firstIndex(of: ")"), start < end {
                version = String(bundleAndVersion[bundleAndVersion.index(after: start)..<end]).components(separatedBy: "/").first ?? ""
            }
            let name = parts.count > 4 ? parts[4] : bundleID
            let state = (parts.count > 5 ? parts[5] : "").lowercased()
            let enabled: Bool?
            if state.contains("disabled") || state.contains("terminated") || state.contains("waiting for user") || state.contains("waiting to uninstall") {
                enabled = false
            } else if enabledMarker == "*" || state.contains("activated enabled") {
                enabled = true
            } else if state.contains("activated") {
                enabled = true
            } else {
                enabled = nil
            }
            records.append(ExtensionRecord(
                id: "system|\(bundleID)|\(version)|\(state)",
                name: name,
                provider: team.isEmpty ? "Apple" : team,
                host: L("macOS"),
                version: version,
                enabled: enabled,
                kind: .system,
                path: nil,
                managementURL: "loginItems",
                note: category.components(separatedBy: ".").last?.replacingOccurrences(of: "_", with: " ").capitalized
            ))
        }
        return records
    }

    // MARK: Safari app extensions via pluginkit

    static func scanSafariExtensions(notes: inout [String]) -> [ExtensionRecord] {
        let safariPoints = [
            "com.apple.Safari.web-extension",
            "com.apple.Safari.extension",
            "com.apple.Safari.content-blocker"
        ]
        var records: [ExtensionRecord] = []
        var seenIDs = Set<String>()
        var anySucceeded = false
        for point in safariPoints {
            let run = Shell.run(FsTool.pluginkitPath, ["-m", "-v", "-p", point], timeout: 15)
            guard run.succeeded else { continue }
            anySucceeded = true
            for record in parsePluginkitOutput(run.stdout) {
                guard seenIDs.insert(record.id).inserted else { continue }
                records.append(record)
            }
        }
        if !anySucceeded {
            notes.append(L("Safari data needs permission"))
            return scanSafariAppExtensions(notes: &notes)
        }
        if records.isEmpty {
            return scanSafariAppExtensions(notes: &notes)
        }
        return records
    }

    static func parsePluginkitOutput(_ output: String) -> [ExtensionRecord] {
        var records: [ExtensionRecord] = []
        var seenIDs = Set<String>()
        for line in output.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let enabled: Bool?
            let body: String
            if trimmed.hasPrefix("+") {
                enabled = true
                body = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("-") {
                enabled = false
                body = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            } else {
                enabled = nil
                body = trimmed
            }
            let parts = body.components(separatedBy: "\t")
            let first = (parts.first ?? body).trimmingCharacters(in: .whitespaces)
            let identifier: String
            if let paren = first.firstIndex(of: "(") {
                identifier = String(first[..<paren]).trimmingCharacters(in: .whitespaces)
            } else {
                identifier = first.split(separator: " ").first.map(String.init) ?? ""
            }
            guard !identifier.isEmpty, identifier.contains(".") else { continue }
            guard seenIDs.insert(identifier).inserted else { continue }
            var path: String?
            if let range = body.range(of: #"/[^\t]+\.appex"#, options: .regularExpression) ?? body.range(of: #"/[^\t]+\.app"#, options: .regularExpression) {
                path = String(body[range])
            }
            let version = first.range(of: #"\(([^)]+)\)"#, options: .regularExpression).map {
                String(first[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            } ?? ""
            let bundleDisplayName: String? = path.flatMap { Bundle(path: $0) }.flatMap { bundle in
                (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            }
            let fallbackName = identifier.split(separator: ".").last.map(String.init) ?? identifier
            let name = (bundleDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? bundleDisplayName!.trimmingCharacters(in: .whitespacesAndNewlines)
                : fallbackName
            let provider: String = {
                if let path, let appComponent = path.components(separatedBy: "/").last(where: { $0.hasSuffix(".app") }) {
                    return String(appComponent.dropLast(4))
                }
                return "Safari"
            }()
            records.append(ExtensionRecord(
                id: "safari|\(identifier)",
                name: name,
                provider: provider,
                host: "Safari",
                version: version,
                enabled: enabled,
                kind: .safari,
                path: path,
                managementURL: "safari",
                note: L("System-managed")
            ))
        }
        return records
    }

    static func scanSafariAppExtensions(notes: inout [String]) -> [ExtensionRecord] {
        var records: [ExtensionRecord] = []
        let roots = [URL(fileURLWithPath: "/Applications"), AppPaths.applications]
        for root in roots {
            for appURL in FileSafety.children(of: root) where appURL.pathExtension.lowercased() == "app" {
                guard !FileSafety.isSymbolicLink(appURL) else { continue }
                let plugins = appURL.appendingPathComponent("Contents/PlugIns", isDirectory: true)
                for appex in FileSafety.children(of: plugins) where appex.pathExtension.lowercased() == "appex" {
                    guard let bundle = Bundle(url: appex) else { continue }
                    let extensionInfo = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any]
                    let point = (extensionInfo?["NSExtensionPointIdentifier"] as? String) ?? ""
                    guard point.localizedCaseInsensitiveContains("Safari") else { continue }
                    let identifier = bundle.bundleIdentifier ?? appex.deletingPathExtension().lastPathComponent
                    let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                        ?? identifier
                    let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
                        ?? (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "—"
                    let hostApp = FileSafety.appBundleInfo(at: appURL)?.name ?? appURL.deletingPathExtension().lastPathComponent
                    records.append(ExtensionRecord(
                        id: "safari|\(identifier)",
                        name: name,
                        provider: hostApp,
                        host: "Safari",
                        version: version,
                        enabled: nil,
                        kind: .safari,
                        path: PathDisplay.short(appex.path),
                        managementURL: "safari",
                        note: L("System-managed")
                    ))
                }
            }
        }
        return records
    }

    // MARK: Chromium browsers

    private static func readableBrowserDirectory(_ url: URL, skipped: inout [SkippedItem]) -> Bool {
        guard access(url.path, R_OK | X_OK) != 0 else { return true }
        if errno == EACCES || errno == EPERM {
            skipped.append(SkippedItem(path: PathDisplay.short(url.path), reason: L("Permission denied"), category: .browserExtension, unreadable: true))
        }
        return false
    }

    static func scanChromium(
        bundleID: String,
        appName: String,
        profileRoot: URL,
        managementURL: String,
        provider: String,
        profiles: inout [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ExtensionRecord] {
        guard readableBrowserDirectory(profileRoot, skipped: &skipped) else { return [] }
        var records: [ExtensionRecord] = []
        let profileDirectories = discoverChromiumProfiles(root: profileRoot)
        for profile in profileDirectories {
            if cancelled() { break }
            let profileName = profile.standardizedFileURL == profileRoot.standardizedFileURL ? "Default" : profile.lastPathComponent
            profiles.append("\(appName) — \(profileName)")
            let prefs = readPreferences(profile: profile)
            let extensionRoot = profile.appendingPathComponent("Extensions", isDirectory: true)
            for extensionDirectory in FileSafety.children(of: extensionRoot) {
                if cancelled() { break }
                let extensionID = extensionDirectory.lastPathComponent
                let versions = FileSafety.children(of: extensionDirectory).filter { FileSafety.isDirectory($0) }
                guard let versionDirectory = versions.max(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) else { continue }
                let manifestURL = versionDirectory.appendingPathComponent("manifest.json")
                guard let data = try? Data(contentsOf: manifestURL),
                      let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    skipped.append(SkippedItem(path: PathDisplay.short(manifestURL.path), reason: L("Could not read this profile"), category: .browserExtension))
                    continue
                }
                let rawName = (manifest["name"] as? String) ?? extensionID
                let name = resolveLocalizedName(rawName, manifest: manifest, extensionDirectory: versionDirectory)
                let version = (manifest["version"] as? String) ?? versionDirectory.lastPathComponent
                let enabled = chromiumEnabledState(prefs: prefs, extensionID: extensionID)
                records.append(ExtensionRecord(
                    id: "\(bundleID)|\(profileName)|\(extensionID)",
                    name: name,
                    provider: provider,
                    host: appName,
                    version: version,
                    enabled: enabled,
                    kind: .chromium,
                    path: PathDisplay.short(versionDirectory.path),
                    managementURL: managementURL,
                    note: profileName
                ))
            }
        }
        return records
    }

    static func discoverChromiumProfiles(root: URL) -> [URL] {
        let candidates = FileSafety.children(of: root).filter {
            FileSafety.isDirectory($0) && !["System Profile", "Guest Profile", "Crashpad", "ShaderCache", "GrShaderCache", "GraphiteDawnCache", "BrowserMetrics", "WidevineCdm", "OptimizationHints", "extensions_crx_cache"].contains($0.lastPathComponent)
        }
        let withData = candidates.filter {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("Preferences").path) ||
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("Extensions").path)
        }
        if withData.isEmpty {
            // Opera and some Chromium variants store the default profile at the root.
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("Extensions").path)
                || FileManager.default.fileExists(atPath: root.appendingPathComponent("Preferences").path)
                || FileManager.default.fileExists(atPath: root.appendingPathComponent("History").path) {
                return [root]
            }
        }
        return withData
    }

    static func readPreferences(profile: URL) -> [String: Any] {
        func loadSettings(_ filename: String) -> [String: Any] {
            let url = profile.appendingPathComponent(filename)
            guard let data = try? Data(contentsOf: url),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let extensions = object["extensions"] as? [String: Any],
                  let settings = extensions["settings"] as? [String: Any] else { return [:] }
            return settings
        }
        var merged = loadSettings("Preferences")
        for (key, value) in loadSettings("Secure Preferences") {
            merged[key] = value
        }
        return merged.isEmpty ? [:] : ["extensions": ["settings": merged]]
    }

    static func chromiumEnabledState(prefs: [String: Any], extensionID: String) -> Bool? {
        guard let extensions = prefs["extensions"] as? [String: Any],
              let settings = extensions["settings"] as? [String: Any],
              let entry = settings[extensionID] as? [String: Any] else { return nil }
        if let reasons = entry["disable_reasons"] as? [Any], !reasons.isEmpty { return false }
        if let reasonMask = entry["disable_reasons"] as? Int, reasonMask != 0 { return false }
        if let reasonMask = entry["disable_reasons"] as? NSNumber, reasonMask.intValue != 0 { return false }
        if let state = entry["state"] as? Int { return state == 1 }
        if let state = entry["state"] as? NSNumber { return state.intValue == 1 }
        return nil
    }

    static func resolveLocalizedName(_ raw: String, manifest: [String: Any], extensionDirectory: URL) -> String {
        guard raw.hasPrefix("__MSG_"), raw.hasSuffix("__") else { return raw }
        let key = String(raw.dropFirst(6).dropLast(2))
        let localesRoot = extensionDirectory.appendingPathComponent("_locales", isDirectory: true)
        let availableLocales = FileSafety.children(of: localesRoot)
        let preferred = [L10n.languageCode, (manifest["default_locale"] as? String) ?? "", "en", "en_US"].filter { !$0.isEmpty }
        var orderedDirs: [URL] = []
        for locale in preferred {
            if let exact = availableLocales.first(where: { $0.lastPathComponent.caseInsensitiveCompare(locale) == .orderedSame }) {
                orderedDirs.append(exact)
            } else if let prefix = availableLocales.first(where: { $0.lastPathComponent.lowercased().hasPrefix(locale.lowercased() + "_") }) {
                orderedDirs.append(prefix)
            }
        }
        let targetLower = key.lowercased()
        for dir in orderedDirs {
            let url = dir.appendingPathComponent("messages.json")
            if let data = try? Data(contentsOf: url),
               let messages = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let entry = messages[key] as? [String: Any], let message = entry["message"] as? String, !message.isEmpty {
                    return message
                }
                if let match = messages.first(where: { $0.key.lowercased() == targetLower })?.value as? [String: Any],
                   let message = match["message"] as? String, !message.isEmpty {
                    return message
                }
            }
        }
        return key
    }

    // MARK: Firefox & Zen (Gecko)

    static func scanFirefox(profiles: inout [String], skipped: inout [SkippedItem], cancelled: @escaping @Sendable () -> Bool) -> [ExtensionRecord] {
        scanGeckoExtensions(
            host: "Firefox",
            idPrefix: "firefox",
            defaultProvider: "Mozilla",
            profileRoot: AppPaths.applicationSupport.appendingPathComponent("Firefox/Profiles", isDirectory: true),
            profiles: &profiles,
            skipped: &skipped,
            cancelled: cancelled
        )
    }

    static func scanGeckoExtensions(
        host: String,
        idPrefix: String,
        defaultProvider: String,
        profileRoot: URL,
        profiles: inout [String],
        skipped: inout [SkippedItem],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [ExtensionRecord] {
        guard readableBrowserDirectory(profileRoot, skipped: &skipped) else { return [] }
        var records: [ExtensionRecord] = []
        for profile in FileSafety.children(of: profileRoot) where FileSafety.isDirectory(profile) {
            if cancelled() { break }
            let extensionsJSON = profile.appendingPathComponent("extensions.json")
            guard let data = try? Data(contentsOf: extensionsJSON),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let addons = object["addons"] as? [[String: Any]] else {
                continue
            }
            profiles.append("\(host) — \(profile.lastPathComponent)")
            for addon in addons {
                let type = (addon["type"] as? String) ?? ""
                guard type == "extension" else { continue }
                if addon["hidden"] as? Bool == true { continue }
                let location = (addon["location"] as? String) ?? ""
                if location == "app-builtin" || location == "app-system-defaults" { continue }
                let id = (addon["id"] as? String) ?? ""
                guard !id.isEmpty else { continue }
                let defaultLocale = addon["defaultLocale"] as? [String: Any]
                let name = (defaultLocale?["name"] as? String) ?? (addon["name"] as? String) ?? id
                let creator = (defaultLocale?["creator"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let version = (addon["version"] as? String) ?? ""
                let active = addon["active"] as? Bool
                let filePath = (addon["path"] as? String) ?? (addon["descriptor"] as? String)
                records.append(ExtensionRecord(
                    id: "\(idPrefix)|\(profile.lastPathComponent)|\(id)",
                    name: name,
                    provider: (creator?.isEmpty == false) ? creator! : defaultProvider,
                    host: host,
                    version: version,
                    enabled: active,
                    kind: .firefox,
                    path: (filePath?.isEmpty == false) ? filePath : nil,
                    managementURL: "about:addons",
                    note: location
                ))
            }
        }
        return records
    }
}
