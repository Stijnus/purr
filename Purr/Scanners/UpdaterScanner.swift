import Foundation
import AppKit

/// Reads installed apps and checks their published update channels:
/// Sparkle appcasts (`SUFeedURL`), Homebrew Casks (`brew outdated --cask`),
/// Electron auto-updater configs (`app-update.yml`), and GitHub Releases.
/// App Store and Apple apps route to their supported system pages.
enum UpdaterScanner {
    struct Result: Sendable {
        var records: [AppUpdateRecord]
        var skipped: [SkippedItem]
        var notes: [String]
        var duration: TimeInterval
    }

    struct HomebrewOutdatedCask: Sendable, Equatable {
        var token: String
        var installedVersions: [String]
        var currentVersion: String
        var pinned: Bool = false
    }

    struct HomebrewCaskMetadata: Sendable, Equatable {
        var token: String
        var homepage: URL?
        var autoUpdates: Bool
    }

    struct ElectronUpdateConfig: Sendable, Equatable {
        var provider: String
        var owner: String?
        var repo: String?
        var url: String?
        var channel: String?
    }

    struct ElectronLatestMac: Sendable, Equatable {
        var version: String
        var path: String?
        var downloadURL: String? = nil
        var releaseDate: Date?
        var size: Int64?
    }

    struct GitHubReleaseInfo: Sendable, Equatable {
        var version: String
        var rawTag: String
        var htmlURL: URL?
        var downloadURL: URL?
        var releaseNotes: String?
        var releaseDate: Date?
        var updateSize: Int64?
    }

    private static let maximumFeedBytes = 4 * 1024 * 1024
    private static let maximumConcurrentChecks = 6

    static func scan(
        extraFolders: [String],
        ignoreList: [String],
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) async -> Result {
        let started = Date()
        var skipped: [SkippedItem] = []
        let roots = UninstallerScanner.roots(extraFolders: extraFolders)
        let appURLs = UninstallerScanner.discoverApps(in: roots, skipped: &skipped, cancelled: cancelled)
        var notes: [String] = [
            L("Purr checks Sparkle appcasts, Homebrew Casks, Electron update manifests and GitHub Releases. App Store and Apple apps route to their system pages."),
            L("Only app names, versions and feed addresses are used. No document, password or browsing data is read."),
        ]
        if appURLs.isEmpty {
            progress(ScanProgress(fraction: 1, message: L("No apps found")))
            return Result(records: [], skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started))
        }

        progress(ScanProgress(fraction: 0.04, message: L("Checking Homebrew Casks…")))
        let caskMap = UninstallerScanner.homebrewCaskMap()
        let brewState = fetchHomebrewOutdated(caskMap: caskMap, cancelled: cancelled)
        let caskMeta = brewState.available ? fetchHomebrewCaskMetadata(cancelled: cancelled) : [:]
        if brewState.available && !caskMap.isEmpty {
            notes.append(L("Homebrew Cask metadata detected %d managed apps.", caskMap.count))
        }

        enum InspectOutcome: Sendable {
            case record(AppUpdateRecord)
            case ignored
            case skipped
        }

        var records: [AppUpdateRecord] = []
        var ignoredCount = 0
        let total = appURLs.count
        var index = 0
        while index < appURLs.count {
            if cancelled() { break }
            let end = min(index + maximumConcurrentChecks, appURLs.count)
            let chunk = Array(appURLs[index..<end])
            progress(ScanProgress(
                fraction: 0.08 + 0.87 * Double(index) / Double(total),
                message: L("Checking %d of %d…", index + 1, total)
            ))
            let chunkOutcomes = await withTaskGroup(of: InspectOutcome.self) { group in
                for url in chunk {
                    group.addTask {
                        if cancelled() { return .skipped }
                        if DiskCleanupScanner.isIgnored(url, ignoreList) { return .ignored }
                        if let record = await inspect(
                            appAt: url,
                            caskMap: caskMap,
                            brewOutdated: brewState.outdated,
                            brewCaskMeta: caskMeta,
                            brewChecked: brewState.available
                        ) {
                            return .record(record)
                        }
                        return .skipped
                    }
                }
                var output: [InspectOutcome] = []
                for await outcome in group {
                    output.append(outcome)
                }
                return output
            }
            for outcome in chunkOutcomes {
                switch outcome {
                case .record(let record): records.append(record)
                case .ignored: ignoredCount += 1
                case .skipped: break
                }
            }
            index = end
        }

        if cancelled() {
            progress(ScanProgress(fraction: 0.98, message: L("Scan cancelled")))
        } else {
            progress(ScanProgress(fraction: 0.98, message: L("Preparing…")))
        }

        records.sort { lhs, rhs in
            if lhs.status.sortRank != rhs.status.sortRank { return lhs.status.sortRank < rhs.status.sortRank }
            return lhs.appName.localizedStandardCompare(rhs.appName) == .orderedAscending
        }
        if ignoredCount > 0 {
            notes.append(L("%d apps were skipped because they are on the ignore list.", ignoredCount))
        }
        let available = records.filter { $0.status == .available }.count
        if available == 0 && !cancelled() {
            notes.append(L("No newer versions were reported by the update channels that could be reached."))
        }
        return Result(records: records, skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started))
    }

    private static func inspect(
        appAt url: URL,
        caskMap: [String: String],
        brewOutdated: [String: HomebrewOutdatedCask],
        brewCaskMeta: [String: HomebrewCaskMetadata],
        brewChecked: Bool
    ) async -> AppUpdateRecord? {
        guard let metadata = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any],
              let bundleID = metadata["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        let build = metadata["CFBundleVersion"] as? String ?? ""
        let version = metadata["CFBundleShortVersionString"] as? String ?? build
        let name = metadata["CFBundleDisplayName"] as? String ?? metadata["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
        let isSystem = bundleID.hasPrefix("com.apple.") || url.path.hasPrefix("/System/")
        let running = SystemActions.isRunning(appAt: url)
        let receipt = url.appendingPathComponent("Contents/_MASReceipt/receipt")
        let isMAS = FileManager.default.fileExists(atPath: receipt.path)
        let caskToken = caskMap[url.lastPathComponent.lowercased()]

        var record = AppUpdateRecord(
            bundleURL: url,
            appName: name,
            bundleID: bundleID,
            currentVersion: version,
            currentBuild: build,
            latestVersion: nil,
            latestBuild: nil,
            status: .noChannel,
            source: .none,
            feedURL: nil,
            downloadURL: nil,
            releaseNotes: nil,
            releaseDate: nil,
            updateSize: nil,
            minimumSystemVersion: nil,
            errorMessage: nil,
            isRunning: running,
            isSystem: isSystem,
            checkedAt: Date(),
            homebrewCaskToken: caskToken
        )

        // 1. Mac App Store
        if isMAS {
            record.status = .appStore
            record.source = .appStore
            record.errorMessage = L("This app is managed by the App Store.")
            return record
        }

        // 2. Apple system apps
        if isSystem {
            record.status = .appleSoftwareUpdate
            record.source = .appleSoftwareUpdate
            record.errorMessage = L("Apple apps update through Software Update.")
            return record
        }

        // 3. Sparkle appcast (SUFeedURL)
        let feedString = (metadata["SUFeedURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let feedString, !feedString.isEmpty, let feedURL = resolvedURL(feedString, relativeTo: url) {
            record = await checkSparkle(record: record, feedURL: feedURL)
            // If Sparkle succeeded or found an update, return it (retaining homebrewCaskToken if any).
            if record.status != .failed && record.status != .noChannel {
                return record
            }
            // If Sparkle failed/empty but Homebrew Cask tracks this app, fall through to Homebrew!
            if caskToken == nil || !brewChecked {
                return record
            }
        }

        // 4. Homebrew Cask
        if let token = caskToken, brewChecked {
            record.source = .homebrew
            let isCoreCask = !token.contains("/")
            let caskPage = isCoreCask ? URL(string: "https://formulae.brew.sh/cask/\(token)") : nil
            let meta = brewCaskMeta[token]
            record.feedURL = caskPage ?? meta?.homepage
            record.downloadURL = meta?.homepage ?? caskPage
            if let outdated = brewOutdated[token] {
                if outdated.pinned {
                    record.latestVersion = version
                    record.status = .upToDate
                    record.errorMessage = L("This Homebrew cask is pinned.")
                } else {
                    let latest = outdated.currentVersion.split(separator: ",").first.map(String.init) ?? outdated.currentVersion
                    let cmp = VersionOrder.compare(latest, version)
                    let isLatestTag = latest.lowercased() == "latest"
                    record.latestVersion = latest
                    if !isLatestTag && !latest.isEmpty && cmp == .orderedDescending {
                        record.status = .available
                        record.errorMessage = nil
                    } else if !isLatestTag && !latest.isEmpty && cmp == .orderedAscending {
                        // The app bundle on disk is already newer than Homebrew's cask metadata
                        // (for example after an in-app auto-update). Don't offer a downgrade.
                        record.latestVersion = version
                        record.status = .upToDate
                        record.errorMessage = L("Installed app is newer than the Homebrew cask metadata.")
                    } else if isLatestTag {
                        record.status = .upToDate
                        record.errorMessage = L("Homebrew reports this cask uses a floating 'latest' version.")
                    } else {
                        record.status = .upToDate
                        record.errorMessage = L("Homebrew reports this cask is current.")
                    }
                }
            } else {
                record.latestVersion = version
                record.status = .upToDate
                record.errorMessage = L("Homebrew reports this cask is current.")
            }
            return record
        }

        // 5. Electron auto-updater (Contents/Resources/app-update.yml)
        let electronURL = url.appendingPathComponent("Contents/Resources/app-update.yml")
        if let ymlText = try? String(contentsOf: electronURL, encoding: .utf8),
           let config = parseElectronUpdateYML(ymlText) {
            return await checkElectron(record: record, config: config, appURL: url)
        }

        // 6. Explicit GitHub repository metadata (Info.plist)
        if let repo = githubRepoFromInfoPlist(metadata) {
            return await checkGitHub(record: record, repo: repo, source: .github)
        }

        // Fallback: no readable channel
        record.status = .noChannel
        record.source = .none
        if usesSparkleWithoutPublishedFeed(url) {
            record.errorMessage = L("This app updates itself but keeps its feed address inside the app. Use the app's own Check for Updates command.")
        } else if caskToken != nil {
            record.errorMessage = L("Installed via Homebrew Cask (%@), but `brew` was not available during this scan.", caskToken!)
        } else {
            record.errorMessage = L("This app does not publish a readable update feed.")
        }
        return record
    }

    // MARK: Sparkle channel

    private static func checkSparkle(record initial: AppUpdateRecord, feedURL: URL) async -> AppUpdateRecord {
        var record = initial
        record.feedURL = feedURL
        do {
            let data = try await loadFeed(feedURL)
            let entries = try parseAppcast(data, baseURL: feedURL)
            let compatible = entries.filter { entry in
                guard let minimum = entry.minimumSystemVersion else { return true }
                return MacOSVersion.isAtLeast(minimum)
            }
            guard let latest = compatible.max(by: Self.isOlder) else {
                if let newest = entries.max(by: Self.isOlder), let minimum = newest.minimumSystemVersion, !MacOSVersion.isAtLeast(minimum) {
                    record.status = .incompatible
                    record.minimumSystemVersion = minimum
                    record.latestVersion = newest.shortVersion ?? newest.buildVersion
                    record.errorMessage = L("This update requires macOS %@ or later.", minimum)
                } else {
                    record.status = .noChannel
                    record.errorMessage = L("The update feed did not contain a usable version.")
                }
                return record
            }

            let latestVersion = latest.shortVersion ?? latest.buildVersion ?? ""
            record.latestVersion = latestVersion
            record.latestBuild = latest.buildVersion
            record.downloadURL = latest.downloadURL ?? latest.link
            record.releaseNotes = latest.releaseNotes
            record.releaseDate = latest.releaseDate
            record.updateSize = latest.updateSize
            record.minimumSystemVersion = latest.minimumSystemVersion
            record.source = .sparkle

            let version = record.currentVersion
            let build = record.currentBuild
            let isNewer: Bool
            if let latestShort = latest.shortVersion, !latestShort.isEmpty, !version.isEmpty {
                let cmp = VersionOrder.compare(latestShort, version)
                if cmp == .orderedDescending {
                    isNewer = true
                } else if cmp == .orderedSame, let latestBuild = latest.buildVersion, !latestBuild.isEmpty, !build.isEmpty {
                    let mismatchedScheme = (build == version || latestBuild == latestShort) && (build.contains(".") != latestBuild.contains("."))
                    isNewer = !mismatchedScheme && VersionOrder.isNewer(latestBuild, than: build)
                } else {
                    isNewer = false
                }
            } else if let latestBuild = latest.buildVersion, !latestBuild.isEmpty, !build.isEmpty {
                isNewer = VersionOrder.isNewer(latestBuild, than: build)
            } else {
                isNewer = !latestVersion.isEmpty && !version.isEmpty && VersionOrder.isNewer(latestVersion, than: version)
            }

            if latestVersion.isEmpty || (version.isEmpty && build.isEmpty) {
                record.status = .noChannel
                record.errorMessage = L("The update feed did not contain a usable version.")
            } else if isNewer {
                record.status = .available
                record.errorMessage = nil
            } else {
                record.status = .upToDate
                record.errorMessage = L("The app's feed reports this version is current.")
            }
        } catch {
            record.status = .failed
            record.source = .sparkle
            record.errorMessage = error.localizedDescription
        }
        return record
    }

    // MARK: Homebrew channel

    private static func fetchHomebrewOutdated(
        caskMap: [String: String],
        cancelled: @escaping @Sendable () -> Bool
    ) -> (available: Bool, outdated: [String: HomebrewOutdatedCask]) {
        guard !caskMap.isEmpty, !cancelled() else { return (false, [:]) }
        if ProcessInfo.processInfo.environment["PURR_HOME"] != nil,
           ProcessInfo.processInfo.environment["PURR_BREW_PATH"] == nil {
            return (false, [:])
        }
        guard let brew = FsTool.brewPath else { return (false, [:]) }
        let run = Shell.run(brew, ["outdated", "--cask", "--greedy", "--json=v2"], timeout: 25, extraEnvironment: HomebrewScanner.brewEnv, cancelled: cancelled)
        guard run.succeeded, let data = run.stdout.data(using: .utf8) else {
            return (false, [:])
        }
        return (true, parseHomebrewOutdatedJSON(data))
    }

    private static func fetchHomebrewCaskMetadata(
        cancelled: @escaping @Sendable () -> Bool
    ) -> [String: HomebrewCaskMetadata] {
        guard !cancelled() else { return [:] }
        if ProcessInfo.processInfo.environment["PURR_HOME"] != nil,
           ProcessInfo.processInfo.environment["PURR_BREW_PATH"] == nil {
            return [:]
        }
        guard let brew = FsTool.brewPath else { return [:] }
        let run = Shell.run(brew, ["info", "--cask", "--installed", "--json=v2"], timeout: 20, extraEnvironment: HomebrewScanner.brewEnv, cancelled: cancelled)
        guard run.succeeded, let data = run.stdout.data(using: .utf8) else {
            return [:]
        }
        return parseHomebrewCaskMetadataJSON(data)
    }

    static func parseHomebrewCaskMetadataJSON(_ data: Data) -> [String: HomebrewCaskMetadata] {
        guard let obj = try? JSONSerialization.jsonObject(with: HomebrewScanner.extractJSONObject(from: data)) as? [String: Any],
              let casks = obj["casks"] as? [[String: Any]] else {
            return [:]
        }
        var result: [String: HomebrewCaskMetadata] = [:]
        for entry in casks {
            guard let token = entry["token"] as? String, !token.isEmpty else { continue }
            let homepage = (entry["homepage"] as? String).flatMap { URL(string: $0) }
            let autoUpdates = (entry["auto_updates"] as? Bool) ?? false
            result[token] = HomebrewCaskMetadata(token: token, homepage: homepage, autoUpdates: autoUpdates)
        }
        return result
    }

    /// Pure parser for `brew outdated --cask --greedy --json=v2` output.
    static func parseHomebrewOutdatedJSON(_ data: Data) -> [String: HomebrewOutdatedCask] {
        guard let obj = try? JSONSerialization.jsonObject(with: HomebrewScanner.extractJSONObject(from: data)) as? [String: Any],
              let casks = obj["casks"] as? [[String: Any]] else {
            return [:]
        }
        var result: [String: HomebrewOutdatedCask] = [:]
        for entry in casks {
            guard let name = entry["name"] as? String, !name.isEmpty,
                  let current = entry["current_version"] as? String, !current.isEmpty else {
                continue
            }
            let installed = entry["installed_versions"] as? [String] ?? []
            let pinned = (entry["pinned"] as? Bool) ?? false
            result[name] = HomebrewOutdatedCask(
                token: name,
                installedVersions: installed,
                currentVersion: current,
                pinned: pinned
            )
        }
        return result
    }

    // MARK: Electron channel

    /// Pure parser for Electron `Contents/Resources/app-update.yml`.
    static func parseElectronUpdateYML(_ text: String) -> ElectronUpdateConfig? {
        var values: [String: String] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            var value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty && !value.isEmpty {
                values[key] = value
            }
        }
        guard let provider = values["provider"]?.lowercased(), !provider.isEmpty else { return nil }
        return ElectronUpdateConfig(
            provider: provider,
            owner: values["owner"],
            repo: values["repo"],
            url: values["url"],
            channel: values["channel"]
        )
    }

    /// Pure parser for Electron `latest-mac.yml`.
    static func parseElectronLatestMacYML(_ text: String) -> ElectronLatestMac? {
        var version: String?
        var path: String?
        var fileURLs: [String] = []
        var releaseDate: Date?
        var size: Int64?
        var inFilesSection = false
        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let isIndented = rawLine.first == " " || rawLine.first == "\t"
            let normalized: String
            if trimmed.hasPrefix("- ") {
                normalized = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else {
                if !isIndented { inFilesSection = false }
                normalized = trimmed
            }
            guard let colon = normalized.firstIndex(of: ":") else { continue }
            let key = String(normalized[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            var value = String(normalized[normalized.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            if !isIndented && key == "files" {
                inFilesSection = true
                continue
            }
            switch key {
            case "version":
                if !isIndented, version == nil, !value.isEmpty { version = value }
            case "path":
                if !isIndented, path == nil, !value.isEmpty { path = value }
            case "url":
                if inFilesSection, !value.isEmpty { fileURLs.append(value) }
            case "size":
                if size == nil { size = Int64(value) }
            case "releasedate":
                if releaseDate == nil {
                    let iso = ISO8601DateFormatter()
                    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                    releaseDate = iso.date(from: value) ?? ISO8601DateFormatter().date(from: value)
                }
            default:
                break
            }
        }
        guard let version else { return nil }
        let absoluteFileURLs = fileURLs.filter { candidate in
            let lower = candidate.lowercased()
            return lower.hasPrefix("https://") || lower.hasPrefix("http://")
        }
        let resolvedDownloadURL: String?
        if let path,
           case let targetName = URL(fileURLWithPath: path).lastPathComponent,
           !targetName.isEmpty,
           let matched = absoluteFileURLs.first(where: { URL(string: $0)?.lastPathComponent == targetName }) {
            resolvedDownloadURL = matched
        } else {
            resolvedDownloadURL = absoluteFileURLs.first
        }
        return ElectronLatestMac(
            version: version,
            path: path ?? fileURLs.first,
            downloadURL: resolvedDownloadURL,
            releaseDate: releaseDate,
            size: size
        )
    }

    static var hostElectronArch: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x64"
        #endif
    }

    /// Candidate Electron macOS manifest filenames for a channel and app bundle.
    /// Most Electron apps publish `<channel>-mac.yml`, while some override
    /// `autoUpdater.channel` at runtime with the CPU architecture
    /// (e.g. `latest-arm64-mac.yml` or `latest-x64-mac.yml`).
    static func electronManifestNames(channel: String?, appURL: URL) -> [String] {
        let trimmed = channel?.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseChannel = (trimmed?.isEmpty == false) ? trimmed! : "latest"
        var candidates = ["\(baseChannel)-mac.yml"]
        let lower = baseChannel.lowercased()
        if !lower.contains("arm64") && !lower.contains("x64") {
            let arch: String
            switch UninstallerScanner.detectArchitecture(at: appURL) {
            case .appleSilicon:
                arch = "arm64"
            case .intel:
                arch = "x64"
            case .universal, .unknown:
                arch = hostElectronArch
            }
            candidates.append("\(baseChannel)-\(arch)-mac.yml")
        }
        return candidates
    }

    private static func checkElectron(
        record initial: AppUpdateRecord,
        config: ElectronUpdateConfig,
        appURL: URL
    ) async -> AppUpdateRecord {
        if config.provider == "github",
           let owner = config.owner, !owner.isEmpty,
           let repo = config.repo, !repo.isEmpty {
            return await checkGitHub(record: initial, repo: "\(owner)/\(repo)", source: .electron)
        }
        var record = initial
        record.source = .electron
        guard config.provider == "generic", let baseString = config.url,
              let baseURL = resolvedURL(baseString, relativeTo: appURL) else {
            record.status = .noChannel
            record.errorMessage = L("This Electron app uses a private update provider.")
            return record
        }
        let manifestNames = electronManifestNames(channel: config.channel, appURL: appURL)
        var primaryError: Error?
        var lastError: Error?
        var fetchedData: Data?
        var resolvedManifestURL: URL?

        for (index, manifestName) in manifestNames.enumerated() {
            let candidateURL = baseURL.appendingPathComponent(manifestName)
            if index == 0 {
                record.feedURL = candidateURL
            }
            do {
                fetchedData = try await loadFeed(candidateURL)
                resolvedManifestURL = candidateURL
                break
            } catch {
                if index == 0 { primaryError = error }
                lastError = error
                let isNotFound: Bool
                if case AppcastError.httpStatus(404) = error {
                    isNotFound = true
                } else if candidateURL.isFileURL && !FileManager.default.fileExists(atPath: candidateURL.path) {
                    isNotFound = true
                } else {
                    isNotFound = false
                }
                if !isNotFound {
                    break
                }
            }
        }

        guard let manifestURL = resolvedManifestURL, let data = fetchedData else {
            record.status = .failed
            record.errorMessage = (primaryError ?? lastError)?.localizedDescription
                ?? L("The Electron update manifest could not be read.")
            return record
        }

        record.feedURL = manifestURL
        guard let text = String(data: data, encoding: .utf8),
              let latest = parseElectronLatestMacYML(text) else {
            record.status = .failed
            record.errorMessage = L("The Electron update manifest could not be read.")
            return record
        }
        record.latestVersion = latest.version
        record.releaseDate = latest.releaseDate
        record.updateSize = latest.size
        if let explicit = latest.downloadURL,
           let url = URL(string: explicit),
           let scheme = url.scheme?.lowercased(),
           scheme == "https" || scheme == "http" {
            record.downloadURL = url
        } else if let relPath = latest.path {
            record.downloadURL = URL(string: relPath, relativeTo: baseURL)?.absoluteURL ?? baseURL
        } else {
            record.downloadURL = baseURL
        }
        if !record.currentVersion.isEmpty && VersionOrder.isNewer(latest.version, than: record.currentVersion) {
            record.status = .available
            record.errorMessage = nil
        } else {
            record.status = .upToDate
            record.errorMessage = L("The app's Electron manifest reports this version is current.")
        }
        return record
    }

    // MARK: GitHub Releases channel

    private static func githubRepoFromInfoPlist(_ metadata: [String: Any]) -> String? {
        for key in ["PurrGitHubRepo", "GitHubRepository", "GitHubRepo"] {
            if let value = metadata[key] as? String {
                let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.split(separator: "/").count == 2 { return cleaned }
            }
        }
        return nil
    }

    static func normalizeReleaseTag(_ tag: String) -> String {
        var trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = trimmed.firstIndex(where: { $0.isNumber }) {
            let prefix = trimmed[..<idx].lowercased()
            if prefix == "v" || prefix == "release-" || prefix == "release/" || prefix.hasSuffix("-v") || prefix.hasSuffix("_v") {
                trimmed = String(trimmed[idx...])
            }
        }
        return trimmed
    }

    /// Pure parser for GitHub Releases `/releases/latest` JSON payload.
    static func parseGitHubReleaseJSON(_ data: Data) -> GitHubReleaseInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTag = obj["tag_name"] as? String, !rawTag.isEmpty else {
            return nil
        }
        if (obj["draft"] as? Bool) == true || (obj["prerelease"] as? Bool) == true {
            return nil
        }
        let version = normalizeReleaseTag(rawTag)
        let htmlURL = (obj["html_url"] as? String).flatMap(URL.init(string:))
        let body = (obj["body"] as? String).map { plainText($0) }
        var releaseDate: Date?
        if let published = obj["published_at"] as? String {
            releaseDate = ISO8601DateFormatter().date(from: published)
        }
        var preferredDownload: URL?
        var preferredSize: Int64?
        if let assets = obj["assets"] as? [[String: Any]] {
            let ranked = assets.compactMap { asset -> (score: Int, url: URL, size: Int64?)? in
                guard let name = asset["name"] as? String,
                      let urlStr = asset["browser_download_url"] as? String,
                      let url = URL(string: urlStr) else { return nil }
                let lower = name.lowercased()
                guard lower.hasSuffix(".dmg") || lower.hasSuffix(".zip") || lower.hasSuffix(".pkg") else { return nil }
                // Strip "darwin" before checking for Windows tokens so macOS assets like
                // "MyApp-darwin-arm64.dmg" aren't mistakenly rejected.
                let withoutDarwin = lower.replacingOccurrences(of: "darwin", with: "")
                let isNonMacOS = withoutDarwin.contains("windows")
                    || withoutDarwin.contains("win32")
                    || withoutDarwin.contains("win64")
                    || withoutDarwin.contains("-win-")
                    || withoutDarwin.contains("_win_")
                    || withoutDarwin.contains(".win.")
                    || withoutDarwin.contains("-win.")
                    || withoutDarwin.contains("_win.")
                    || lower.contains("linux")
                    || lower.contains("x86_64-pc")
                    || lower.contains(".blockmap")
                if isNonMacOS {
                    return nil
                }
                var score = 0
                if lower.contains("arm64") || lower.contains("aarch64") || lower.contains("apple") { score += 4 }
                if lower.contains("universal") { score += 3 }
                if lower.contains("mac") || lower.contains("darwin") || lower.contains("osx") { score += 2 }
                if lower.hasSuffix(".dmg") { score += 2 }
                else if lower.hasSuffix(".zip") { score += 1 }
                let size = (asset["size"] as? NSNumber)?.int64Value
                return (score, url, size)
            }.sorted { $0.score > $1.score }
            if let best = ranked.first {
                preferredDownload = best.url
                preferredSize = best.size
            }
        }
        return GitHubReleaseInfo(
            version: version,
            rawTag: rawTag,
            htmlURL: htmlURL,
            downloadURL: preferredDownload ?? htmlURL,
            releaseNotes: body,
            releaseDate: releaseDate,
            updateSize: preferredSize
        )
    }

    private static func checkGitHub(
        record initial: AppUpdateRecord,
        repo: String,
        source: AppUpdateSource
    ) async -> AppUpdateRecord {
        var record = initial
        record.source = source
        record.githubRepo = repo
        let apiURL: URL?
        if let base = ProcessInfo.processInfo.environment["PURR_GITHUB_API_BASE"], !base.isEmpty {
            apiURL = URL(fileURLWithPath: base).appendingPathComponent(repo.replacingOccurrences(of: "/", with: "_") + ".json")
        } else {
            apiURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")
        }
        guard let url = apiURL else {
            record.status = .noChannel
            return record
        }
        record.feedURL = URL(string: "https://github.com/\(repo)/releases")
        do {
            let data = try await loadFeed(url, acceptHeader: "application/vnd.github+json")
            guard let release = parseGitHubReleaseJSON(data) else {
                record.status = .noChannel
                record.errorMessage = L("No stable GitHub release was found.")
                return record
            }
            record.latestVersion = release.version
            record.downloadURL = release.downloadURL ?? release.htmlURL
            record.releaseNotes = release.releaseNotes
            record.releaseDate = release.releaseDate
            record.updateSize = release.updateSize
            if !record.currentVersion.isEmpty && VersionOrder.isNewer(release.version, than: record.currentVersion) {
                record.status = .available
                record.errorMessage = nil
            } else {
                record.status = .upToDate
                record.errorMessage = L("GitHub Releases reports this version is current.")
            }
        } catch {
            record.status = .failed
            record.errorMessage = error.localizedDescription
        }
        return record
    }

    /// Some apps ship Sparkle but set the feed address in code, so it is not
    /// in Info.plist. They still update themselves.
    static func usesSparkleWithoutPublishedFeed(_ appURL: URL) -> Bool {
        let frameworks = appURL.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        return FileManager.default.fileExists(atPath: frameworks.appendingPathComponent("Sparkle.framework").path)
    }

    // MARK: Feed loading

    static func loadFeed(_ url: URL, acceptHeader: String? = nil) async throws -> Data {
        let data: Data
        if url.isFileURL {
            var st = stat()
            let ok = url.withUnsafeFileSystemRepresentation { path -> Bool in
                guard let path else { return false }
                return stat(path, &st) == 0
            }
            guard ok, (st.st_mode & S_IFMT) == S_IFREG else {
                throw AppcastError.malformed(L("The update feed could not be read."))
            }
            guard st.st_size <= Int64(maximumFeedBytes) else {
                throw AppcastError.tooLarge
            }
            data = try Data(contentsOf: url)
        } else {
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("Purr/\(UpdateChecker.currentVersion) (macOS)", forHTTPHeaderField: "User-Agent")
            if let acceptHeader {
                request.setValue(acceptHeader, forHTTPHeaderField: "Accept")
            }
            data = try await BoundedFeedLoader.fetch(request: request, maxBytes: maximumFeedBytes)
        }
        guard !data.isEmpty else { throw AppcastError.empty }
        guard data.count <= maximumFeedBytes else { throw AppcastError.tooLarge }
        return data
    }

    // MARK: Appcast parsing

    static func parseAppcast(_ data: Data, baseURL: URL? = nil) throws -> [AppcastEntry] {
        let parser = XMLParser(data: data)
        let delegate = AppcastDelegate(baseURL: baseURL)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? L("The update feed could not be read.")
            throw AppcastError.malformed(reason)
        }
        guard !delegate.items.isEmpty else { throw AppcastError.empty }
        return delegate.items.filter { ($0.shortVersion ?? $0.buildVersion) != nil }
    }

    private static func isOlder(_ lhs: AppcastEntry, _ rhs: AppcastEntry) -> Bool {
        if let ls = lhs.shortVersion, let rs = rhs.shortVersion, !ls.isEmpty, !rs.isEmpty {
            let cmp = VersionOrder.compare(ls, rs)
            if cmp != .orderedSame { return cmp == .orderedAscending }
        }
        if let lb = lhs.buildVersion, let rb = rhs.buildVersion, !lb.isEmpty, !rb.isEmpty {
            let cmp = VersionOrder.compare(lb, rb)
            if cmp != .orderedSame { return cmp == .orderedAscending }
        }
        let left = lhs.shortVersion ?? lhs.buildVersion ?? ""
        let right = rhs.shortVersion ?? rhs.buildVersion ?? ""
        return VersionOrder.compare(left, right) == .orderedAscending
    }

    // MARK: Helpers

    static func isLoopbackHost(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        let bare = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        if bare == "localhost"
            || bare.hasSuffix(".localhost")
            || bare == "::1"
            || bare == "::"
            || bare == "0.0.0.0"
            || bare.hasPrefix("::ffff:127.") {
            return true
        }
        if bare.hasPrefix("127.") {
            let octets = bare.split(separator: ".", omittingEmptySubsequences: false)
            if octets.count == 4, octets.allSatisfy({ UInt8($0) != nil }) {
                return true
            }
        }
        return false
    }

    private static func resolvedURL(_ value: String, relativeTo appURL: URL) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let allowLocalFixtures = ProcessInfo.processInfo.environment["PURR_HOME"] != nil
        if allowLocalFixtures {
            if trimmed.hasPrefix("file://") {
                return URL(string: trimmed)
            }
            if trimmed.hasPrefix("/") {
                return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
            }
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              !isLoopbackHost(url) else {
            return nil
        }
        return url
    }
}

// MARK: - Chunked bounded HTTP loader

private final class BoundedFeedLoader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let maxBytes: Int
    private let lock = NSLock()
    private var collected = Data()
    private var continuation: CheckedContinuation<Data, Error>?
    private var session: URLSession?
    private var dataTask: URLSessionDataTask?
    private var finished = false

    private init(maxBytes: Int) {
        self.maxBytes = maxBytes
    }

    static func fetch(request: URLRequest, maxBytes: Int) async throws -> Data {
        let loader = BoundedFeedLoader(maxBytes: maxBytes)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                loader.start(request: request, continuation: continuation)
            }
        } onCancel: {
            loader.cancel()
        }
    }

    private func start(request: URLRequest, continuation: CheckedContinuation<Data, Error>) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        lock.lock()
        if finished {
            lock.unlock()
            session.invalidateAndCancel()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        self.session = session
        let task = session.dataTask(with: request)
        self.dataTask = task
        lock.unlock()
        task.resume()
    }

    private func cancel() {
        lock.lock()
        let task = dataTask
        let activeSession = session
        let cont = finishLocked()
        lock.unlock()
        task?.cancel()
        activeSession?.invalidateAndCancel()
        cont?.resume(throwing: CancellationError())
    }

    private func finishLocked() -> CheckedContinuation<Data, Error>? {
        guard !finished else { return nil }
        finished = true
        let cont = continuation
        continuation = nil
        return cont
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            complete(.failure(AppcastError.httpStatus(http.statusCode)))
            completionHandler(.cancel)
            return
        }
        if response.expectedContentLength > Int64(maxBytes) {
            complete(.failure(AppcastError.tooLarge))
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        if collected.count + data.count > maxBytes {
            lock.unlock()
            dataTask.cancel()
            complete(.failure(AppcastError.tooLarge))
            return
        }
        collected.append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            complete(.failure(error))
        } else {
            lock.lock()
            let data = collected
            lock.unlock()
            complete(.success(data))
        }
    }

    private func complete(_ result: Result<Data, Error>) {
        lock.lock()
        let activeSession = session
        let cont = finishLocked()
        session = nil
        dataTask = nil
        lock.unlock()
        activeSession?.finishTasksAndInvalidate()
        cont?.resume(with: result)
    }
}

// MARK: - XML delegate

private struct RawAppcastItem {
    var shortVersion: String?
    var buildVersion: String?
    var title: String?
    var link: String?
    var enclosureURL: String?
    var enclosureShortVersion: String?
    var enclosureBuildVersion: String?
    var enclosureLength: String?
    var notes: String?
    var releaseDate: Date?
    var minimumSystemVersion: String?
    var channel: String?
    var excludedByOS: Bool = false
}

private final class AppcastDelegate: NSObject, XMLParserDelegate {
    var items: [AppcastEntry] = []
    private let baseURL: URL?
    private var current: RawAppcastItem?
    private var text = ""
    private var inItem = false
    private var inDeltas = false

    init(baseURL: URL? = nil) {
        self.baseURL = baseURL
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = (qName ?? elementName).lowercased()
        if name == "item" {
            inItem = true
            inDeltas = false
            current = RawAppcastItem()
            text = ""
            return
        }
        guard inItem else { return }
        if name == "sparkle:deltas" || name == "deltas" {
            inDeltas = true
            return
        }
        if name == "enclosure", !inDeltas, attribute(attributeDict, "sparkle:deltaFrom") == nil {
            if let os = attribute(attributeDict, "sparkle:os")?.lowercased(), !os.isEmpty, os != "macos", os != "osx" {
                if current?.enclosureURL == nil { current?.excludedByOS = true }
            } else {
                current?.excludedByOS = false
                current?.enclosureURL = attribute(attributeDict, "url")?.trimmingCharacters(in: .whitespacesAndNewlines)
                current?.enclosureShortVersion = attribute(attributeDict, "sparkle:shortVersionString")
                current?.enclosureBuildVersion = attribute(attributeDict, "sparkle:version")
                current?.enclosureLength = attribute(attributeDict, "length")
            }
        }
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        text += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard inItem else { return }
        text += String(data: CDATABlock, encoding: .utf8) ?? ""
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = (qName ?? elementName).lowercased()
        guard inItem else { return }
        if name == "sparkle:deltas" || name == "deltas" {
            inDeltas = false
            text = ""
            return
        }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == "item" {
            if let current, !current.excludedByOS, (current.channel ?? "").isEmpty {
                let notes = current.notes.map { plainText($0) }
                items.append(AppcastEntry(
                    shortVersion: current.shortVersion ?? current.enclosureShortVersion,
                    buildVersion: current.buildVersion ?? current.enclosureBuildVersion,
                    title: current.title,
                    link: current.link.flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL },
                    downloadURL: current.enclosureURL.flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL },
                    releaseNotes: notes,
                    releaseDate: current.releaseDate,
                    updateSize: current.enclosureLength.flatMap { Int64($0) },
                    minimumSystemVersion: current.minimumSystemVersion
                ))
            }
            current = nil
            inItem = false
            inDeltas = false
            text = ""
            return
        }
        guard current != nil, !inDeltas else { return }
        switch name {
        case "sparkle:shortversionstring", "shortversionstring":
            current?.shortVersion = value.isEmpty ? nil : value
        case "sparkle:version", "version":
            current?.buildVersion = value.isEmpty ? nil : value
        case "sparkle:channel", "channel":
            current?.channel = value.isEmpty ? nil : value
        case "title":
            current?.title = value.isEmpty ? nil : value
        case "link":
            current?.link = value.isEmpty ? nil : value
        case "description":
            current?.notes = value.isEmpty ? nil : value
        case "pubdate":
            current?.releaseDate = Self.parseDate(value)
        case "sparkle:minimumsystemversion", "minimumsystemversion":
            current?.minimumSystemVersion = value.isEmpty ? nil : value
        case "sparkle:releasenoteslink", "releasenoteslink":
            if current?.notes == nil, !value.isEmpty {
                current?.notes = value
            }
        default:
            break
        }
        text = ""
    }

    private func attribute(_ attributes: [String: String], _ name: String) -> String? {
        if let exact = attributes[name] { return exact }
        let target = name.lowercased()
        if let ci = attributes.first(where: { $0.key.lowercased() == target }) {
            return ci.value
        }
        let localName = target.split(separator: ":").last.map(String.init) ?? target
        return attributes.first { key, _ in
            let lower = key.lowercased()
            return lower == localName || lower.hasSuffix(":" + localName)
        }?.value
    }

    private static func parseDate(_ value: String) -> Date? {
        guard !value.isEmpty else { return nil }
        let formats = ["EEE, dd MMM yyyy HH:mm:ss Z", "yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd HH:mm:ss Z"]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}

// MARK: - Text helpers

func plainText(_ html: String) -> String {
    var text = html
    text = text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
    text = text.replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
    text = text.replacingOccurrences(of: "<li[^>]*>", with: "\n• ", options: [.regularExpression, .caseInsensitive])
    text = text.replacingOccurrences(of: "</(li|ul|ol|div|h[1-6])>", with: "\n", options: [.regularExpression, .caseInsensitive])
    text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    let entities = [
        "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
        "&#39;": "'", "&apos;": "'", "&nbsp;": " ",
    ]
    for (entity, replacement) in entities {
        text = text.replacingOccurrences(of: entity, with: replacement)
    }
    text = text.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    let joined = lines.filter { !$0.isEmpty }.joined(separator: "\n")
    if joined.count > 4_000 {
        return String(joined.prefix(4_000)) + "…"
    }
    return joined
}
