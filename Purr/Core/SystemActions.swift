import Foundation
import AppKit
import CryptoKit
import UserNotifications

enum SystemSettingsPane: String {
    case loginItems = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    case battery = "x-apple.systempreferences:com.apple.Battery-Settings.extension"
    case energySaver = "x-apple.systempreferences:com.apple.preferences.EnergySaverPrefPane"
    case privacy = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"
    case desktopDock = "x-apple.systempreferences:com.apple.Desktop-Settings.extension"
    case notifications = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
}

enum SystemActions {
    @discardableResult
    static func open(_ url: URL) -> Bool {
        NSWorkspace.shared.open(url)
    }

    @discardableResult
    static func open(_ string: String) -> Bool {
        guard let url = URL(string: string) else { return false }
        return NSWorkspace.shared.open(url)
    }

    static func openSettings(_ pane: SystemSettingsPane) {
        _ = open(pane.rawValue)
    }

    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func openFolder(_ url: URL) {
        _ = NSWorkspace.shared.open(url)
    }

    static func appURL(for bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static func isInstalled(_ bundleID: String) -> Bool {
        appURL(for: bundleID) != nil
    }

    static func runningApplication(bundleID: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == bundleID && !$0.isTerminated }
    }

    static func isRunning(bundleID: String) -> Bool {
        runningApplication(bundleID: bundleID) != nil
    }

    static func isRunning(appAt url: URL) -> Bool {
        let target = url.standardizedFileURL.resolvingSymlinksInPath().path
        return NSWorkspace.shared.runningApplications.contains { app in
            guard let bundleURL = app.bundleURL else { return false }
            return bundleURL.standardizedFileURL.resolvingSymlinksInPath().path == target && !app.isTerminated
        }
    }

    @discardableResult
    static func quit(bundleID: String) -> Bool {
        guard let app = runningApplication(bundleID: bundleID) else { return true }
        return app.terminate()
    }

    /// Launches a browser with one of its internal URLs. If LaunchServices refuses
    /// the scheme, the app opens and the URL is copied so the person can paste it.
    static func openBrowserSettings(
        bundleID: String,
        urlString: String,
        onCopiedFallback: (@Sendable () -> Void)? = nil
    ) -> Bool {
        guard let appURL = appURL(for: bundleID) else { return false }
        if let target = URL(string: urlString) {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([target], withApplicationAt: appURL, configuration: configuration) { _, error in
                if error != nil {
                    DispatchQueue.main.async {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(urlString, forType: .string)
                        let fallbackConfig = NSWorkspace.OpenConfiguration()
                        fallbackConfig.activates = true
                        NSWorkspace.shared.openApplication(at: appURL, configuration: fallbackConfig)
                        onCopiedFallback?()
                    }
                }
            }
            return true
        }
        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    static func openVendorUninstaller(_ url: URL) {
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    static func openFinderHome() {
        _ = NSWorkspace.shared.open(AppPaths.home)
    }

    static func openLoginItemsSettings() {
        openSettings(.loginItems)
    }

    static func openPrivacySettings() {
        openSettings(.privacy)
    }
}

// MARK: - Updates

struct UpdateFeed: Codable, Sendable, Equatable {
    var version: String
    var build: String?
    var url: String
    var sha256: String?
    var signature: String
    var notes: String?
}

enum UpdateCheckResult: Sendable {
    case notConfigured
    case upToDate(String)
    case available(UpdateFeed)
    case invalidSignature
    case unreachable(String)
    case invalidFeed(String)
}

struct StagedUpdate: Equatable, Sendable {
    var feed: UpdateFeed
    var stageRoot: URL
    var appURL: URL
    var verifiedSHA256: String
}

enum SelfUpdateError: Error, Equatable {
    case missingChecksum
    case unsupportedURL
    case notWritable(String)
    case downloadFailed(String)
    case downloadTooLarge
    case checksumMismatch
    case extractionFailed(String)
    case bundleNotFound
    case bundleInvalid(String)
    case signatureInvalid(String)
    case launchFailed(String)
    case cancelled

    var localizedDescription: String {
        switch self {
        case .missingChecksum:
            return L("This release does not include a signed SHA-256 checksum, so it cannot be installed automatically.")
        case .unsupportedURL:
            return L("In-app install requires an HTTPS ZIP release archive. Use Open Download Page instead.")
        case .notWritable(let reason):
            return reason
        case .downloadFailed(let reason):
            return L("The update could not be downloaded.") + (reason.isEmpty ? "" : " \(reason)")
        case .downloadTooLarge:
            return L("The update archive is larger than expected and was stopped for safety.")
        case .checksumMismatch:
            return L("The downloaded update did not match its signed SHA-256 checksum and was discarded.")
        case .extractionFailed(let reason):
            return L("The update archive could not be unpacked.") + (reason.isEmpty ? "" : " \(reason)")
        case .bundleNotFound:
            return L("The app bundle was not found inside the downloaded archive.")
        case .bundleInvalid(let reason):
            return L("The downloaded app bundle failed verification.") + (reason.isEmpty ? "" : " \(reason)")
        case .signatureInvalid(let reason):
            return L("The downloaded app signature could not be verified.") + (reason.isEmpty ? "" : " \(reason)")
        case .launchFailed(let reason):
            return L("Could not start the update helper.") + (reason.isEmpty ? "" : " \(reason)")
        case .cancelled:
            return L("Update download cancelled.")
        }
    }
}

enum SelfUpdater {
    static let maxArchiveBytes: Int64 = 150_000_000 // 150 MB

    static func canInstallInPlace(bundleURL: URL = Bundle.main.bundleURL) -> (allowed: Bool, reason: String?) {
        let standardized = bundleURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else {
            return (false, L("Purr is not running from an application bundle. Use Open Download Page instead."))
        }
        if standardized.path.contains("/AppTranslocation/") {
            return (false, L("Move Purr to Applications first to install updates inside the app."))
        }
        if let values = try? standardized.resourceValues(forKeys: [.volumeIsReadOnlyKey]),
           values.volumeIsReadOnly == true {
            return (false, L("Purr is running from a read-only disk image. Copy it to Applications first."))
        }
        let parent = standardized.deletingLastPathComponent()
        let fm = FileManager.default
        guard fm.isWritableFile(atPath: standardized.path), fm.isWritableFile(atPath: parent.path) else {
            return (false, L("This location is not writable without an administrator password. Use Open Download Page instead."))
        }
        return (true, nil)
    }

    static func isValidSHA256Hex(_ value: String?) -> Bool {
        guard let value else { return false }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 64 else { return false }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            ("0"..."9").contains(scalar) || ("a"..."f").contains(scalar) || ("A"..."F").contains(scalar)
        }
    }

    static func canDownloadInApp(_ feed: UpdateFeed) -> Bool {
        guard isValidSHA256Hex(feed.sha256),
              let url = URL(string: feed.url),
              url.scheme?.lowercased() == "https",
              url.pathExtension.lowercased() == "zip" else {
            return false
        }
        return true
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 65_536) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads, checksum-verifies, extracts and validates an update archive
    /// into a temporary staging folder without touching the installed app.
    static func stageUpdate(
        feed: UpdateFeed,
        expectedBundleID: String = Bundle.main.bundleIdentifier ?? "com.fettle.app",
        allowLocalFile: Bool = false,
        verifyCodeSign: Bool = true,
        cancelled: (@Sendable () -> Bool)? = nil,
        progress: @escaping @Sendable (Double, String) -> Void
    ) async throws -> StagedUpdate {
        guard let rawExpected = feed.sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              isValidSHA256Hex(rawExpected) else {
            throw SelfUpdateError.missingChecksum
        }
        guard let downloadURL = URL(string: feed.url) else {
            throw SelfUpdateError.unsupportedURL
        }
        let isAllowedScheme = downloadURL.scheme?.lowercased() == "https" || (allowLocalFile && downloadURL.isFileURL)
        guard isAllowedScheme, downloadURL.pathExtension.lowercased() == "zip" else {
            throw SelfUpdateError.unsupportedURL
        }

        let fm = FileManager.default
        let stageRoot = fm.temporaryDirectory.appendingPathComponent("purr-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stageRoot, withIntermediateDirectories: true)
        var succeeded = false
        defer {
            if !succeeded {
                try? fm.removeItem(at: stageRoot)
            }
        }

        let zipURL = stageRoot.appendingPathComponent("Purr-\(feed.version).zip")
        let actualHash: String

        if allowLocalFile && downloadURL.isFileURL {
            progress(0.4, L("Reading update archive…"))
            try fm.copyItem(at: downloadURL, to: zipURL)
            actualHash = try sha256Hex(of: zipURL)
        } else {
            progress(0.04, L("Downloading Purr %@…", feed.version))
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 180
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }

            var request = URLRequest(url: downloadURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData

            let bytes: URLSession.AsyncBytes
            let response: URLResponse
            do {
                (bytes, response) = try await session.bytes(for: request)
            } catch is CancellationError {
                throw SelfUpdateError.cancelled
            } catch {
                if (error as NSError).code == NSURLErrorCancelled { throw SelfUpdateError.cancelled }
                throw SelfUpdateError.downloadFailed(error.localizedDescription)
            }

            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw SelfUpdateError.downloadFailed("HTTP \(code)")
            }
            let expectedLength = http.expectedContentLength
            if expectedLength > maxArchiveBytes {
                throw SelfUpdateError.downloadTooLarge
            }

            fm.createFile(atPath: zipURL.path, contents: nil)
            let handle = try FileHandle(forWritingTo: zipURL)
            defer { try? handle.close() }

            var hasher = SHA256()
            var buffer = Data()
            buffer.reserveCapacity(65_536)
            var received: Int64 = 0
            var lastProgressReport = Date.distantPast

            do {
                for try await byte in bytes {
                    if Task.isCancelled { throw SelfUpdateError.cancelled }
                    buffer.append(byte)
                    if buffer.count >= 65_536 {
                        hasher.update(data: buffer)
                        try handle.write(contentsOf: buffer)
                        received += Int64(buffer.count)
                        buffer.removeAll(keepingCapacity: true)
                        if received > maxArchiveBytes {
                            throw SelfUpdateError.downloadTooLarge
                        }
                        let now = Date()
                        if now.timeIntervalSince(lastProgressReport) >= 0.12 {
                            lastProgressReport = now
                            if expectedLength > 0 {
                                let frac = min(0.76, 0.05 + 0.71 * Double(received) / Double(expectedLength))
                                progress(frac, L("Downloading Purr %@… (%@ / %@)", feed.version, Fmt.bytes(received), Fmt.bytes(expectedLength)))
                            } else {
                                progress(0.4, L("Downloading Purr %@… (%@)", feed.version, Fmt.bytes(received)))
                            }
                        }
                    }
                }
                if !buffer.isEmpty {
                    hasher.update(data: buffer)
                    try handle.write(contentsOf: buffer)
                    received += Int64(buffer.count)
                    if received > maxArchiveBytes {
                        throw SelfUpdateError.downloadTooLarge
                    }
                }
            } catch let error as SelfUpdateError {
                throw error
            } catch is CancellationError {
                throw SelfUpdateError.cancelled
            } catch {
                if (error as NSError).code == NSURLErrorCancelled { throw SelfUpdateError.cancelled }
                throw SelfUpdateError.downloadFailed(error.localizedDescription)
            }
            actualHash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        }

        if Task.isCancelled || cancelled?() == true { throw SelfUpdateError.cancelled }

        progress(0.80, L("Verifying SHA-256 checksum…"))
        guard actualHash == rawExpected else {
            throw SelfUpdateError.checksumMismatch
        }

        progress(0.86, L("Unpacking update…"))
        let extractDir = stageRoot.appendingPathComponent("extract", isDirectory: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        let isCancelled: @Sendable () -> Bool = { cancelled?() == true }
        let unpack = Shell.run("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractDir.path], timeout: 60, cancelled: isCancelled)
        if Task.isCancelled || cancelled?() == true { throw SelfUpdateError.cancelled }
        guard unpack.succeeded else {
            throw SelfUpdateError.extractionFailed(unpack.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        try? fm.removeItem(at: zipURL)

        guard let extractedApp = preferredAppBundle(in: extractDir) else {
            throw SelfUpdateError.bundleNotFound
        }

        progress(0.92, L("Verifying app bundle…"))
        let infoURL = extractedApp.appendingPathComponent("Contents/Info.plist")
        guard let infoData = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: infoData, options: [], format: nil) as? [String: Any] else {
            throw SelfUpdateError.bundleInvalid("Info.plist")
        }
        let bundleID = (plist["CFBundleIdentifier"] as? String) ?? ""
        guard bundleID == expectedBundleID else {
            throw SelfUpdateError.bundleInvalid(L("Unexpected bundle identifier."))
        }
        let shortVersion = (plist["CFBundleShortVersionString"] as? String) ?? ""
        guard shortVersion == feed.version else {
            throw SelfUpdateError.bundleInvalid(L("Version inside archive does not match feed."))
        }
        let executableName = (plist["CFBundleExecutable"] as? String) ?? ""
        let executablePath = extractedApp.appendingPathComponent("Contents/MacOS/\(executableName)").path
        guard !executableName.isEmpty, fm.isExecutableFile(atPath: executablePath) else {
            throw SelfUpdateError.bundleInvalid(L("Missing app executable."))
        }

        if verifyCodeSign {
            if Task.isCancelled || cancelled?() == true { throw SelfUpdateError.cancelled }
            progress(0.96, L("Verifying code signature…"))
            let verify = Shell.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", extractedApp.path], timeout: 25, cancelled: isCancelled)
            if Task.isCancelled || cancelled?() == true { throw SelfUpdateError.cancelled }
            guard verify.succeeded else {
                throw SelfUpdateError.signatureInvalid(verify.stderr.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        progress(1.0, L("Ready to install Purr %@", feed.version))
        succeeded = true
        return StagedUpdate(feed: feed, stageRoot: stageRoot, appURL: extractedApp, verifiedSHA256: actualHash)
    }

    /// Release archives can change the bundle's filename when the app is
    /// renamed. Pick the top-level app by the name this process is running
    /// under, falling back to Purr.app and then the only app in the archive.
    static func preferredAppBundle(
        in directory: URL,
        bundleName: String = Bundle.main.bundleURL.lastPathComponent
    ) -> URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let bundles = entries
            .filter { url in
                url.pathExtension.lowercased() == "app"
                    && !FileSafety.isSymbolicLink(url)
                    && FileSafety.isDirectory(url)
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return bundles.first { $0.lastPathComponent == bundleName }
            ?? bundles.first { $0.lastPathComponent == "Purr.app" }
            ?? bundles.first
    }

    /// Launches a detached helper that waits for the current process to quit,
    /// swaps the verified new bundle into place (rolling back on failure), and
    /// optionally relaunches Purr. Every path is passed as an argument, never
    /// interpolated into the script.
    @discardableResult
    static func launchInstaller(
        staged: StagedUpdate,
        targetAppURL: URL = Bundle.main.bundleURL,
        currentPID: pid_t = getpid(),
        relaunch: Bool = true
    ) throws -> Process {
        let check = canInstallInPlace(bundleURL: targetAppURL)
        guard check.allowed else {
            throw SelfUpdateError.notWritable(check.reason ?? L("Cannot update in place."))
        }
        guard FileManager.default.fileExists(atPath: staged.appURL.path) else {
            throw SelfUpdateError.bundleNotFound
        }
        let target = targetAppURL.standardizedFileURL
        let backup = target.deletingLastPathComponent().appendingPathComponent(".Purr-backup-\(UUID().uuidString).app")

        let script = """
        pid="$1"
        target="$2"
        staged="$3"
        backup="$4"
        stage_root="$5"
        relaunch="$6"

        i=0
        while [ "$pid" -gt 0 ] && /bin/kill -0 "$pid" 2>/dev/null && [ "$i" -lt 150 ]; do
          /bin/sleep 0.1
          i=$((i + 1))
        done

        if [ "$pid" -gt 0 ] && /bin/kill -0 "$pid" 2>/dev/null; then
          exit 1
        fi

        if ! /bin/mv "$target" "$backup"; then
          exit 1
        fi

        if ! /bin/mv "$staged" "$target" 2>/dev/null; then
          if ! /usr/bin/ditto "$staged" "$target"; then
            /bin/rm -rf "$target" 2>/dev/null || true
            /bin/mv "$backup" "$target" 2>/dev/null || true
            exit 1
          fi
        fi

        /bin/rm -rf "$backup" "$stage_root" 2>/dev/null || true
        if [ "$relaunch" = "1" ]; then
          i=0
          while [ "$i" -lt 20 ]; do
            if /usr/bin/open -n "$target" 2>/dev/null; then
              exit 0
            fi
            i=$((i + 1))
            /bin/sleep 0.5
          done
          exit 1
        fi
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "purr-self-updater",
            String(currentPID),
            target.path,
            staged.appURL.path,
            backup.path,
            staged.stageRoot.path,
            relaunch ? "1" : "0"
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            return process
        } catch {
            throw SelfUpdateError.launchFailed(error.localizedDescription)
        }
    }

    static func cleanupStage(_ staged: StagedUpdate?) {
        guard let staged else { return }
        try? FileManager.default.removeItem(at: staged.stageRoot)
    }

    /// Fettle's updater replaced the bundle at its existing path, so an update
    /// installed by 1.5.x leaves this process running from Fettle.app. Let a
    /// small helper wait for this process to exit, move the bundle to its new
    /// name, and reopen it. An existing Purr.app is never overwritten.
    @discardableResult
    static func renameLegacyBundleIfNeeded(
        bundleURL: URL = Bundle.main.bundleURL,
        currentPID: pid_t = getpid()
    ) -> Bool {
        guard let destination = legacyBundleRenameDestination(for: bundleURL) else { return false }
        let source = bundleURL.standardizedFileURL
        // Let LaunchServices finish the launch before the helper closes this
        // instance. Starting the handoff during applicationDidFinishLaunching
        // can make macOS discard the pending reopen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            _ = relaunchAfterRenamingLegacyBundle(source: source, destination: destination, pid: currentPID)
        }
        return true
    }

    private static func relaunchAfterRenamingLegacyBundle(
        source: URL,
        destination: URL,
        pid: pid_t
    ) -> Bool {
        guard !FileManager.default.fileExists(atPath: destination.path) else { return false }
        let script = """
        pid="$1"
        source="$2"
        destination="$3"
        i=0
        while [ "$pid" -gt 0 ] && /bin/kill -0 "$pid" 2>/dev/null && [ "$i" -lt 150 ]; do
          /bin/sleep 0.1
          i=$((i + 1))
        done
        if /bin/mv "$source" "$destination" 2>/dev/null; then
          app="$destination"
        else
          app="$source"
        fi
        i=0
        while [ "$i" -lt 20 ]; do
          if /usr/bin/open -n "$app" 2>/dev/null; then
            exit 0
          fi
          i=$((i + 1))
          /bin/sleep 0.5
        done
        exit 1
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c", script, "purr-bundle-rename",
            String(pid),
            source.path,
            destination.path
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            // Keep running under the old name; the next launch can try again.
            return false
        }
        NSApp.terminate(nil)
        return true
    }

    static func legacyBundleRenameDestination(for bundleURL: URL) -> URL? {
        let source = bundleURL.standardizedFileURL
        guard source.lastPathComponent == "Fettle.app" else { return nil }
        guard canInstallInPlace(bundleURL: source).allowed else { return nil }
        let destination = source.deletingLastPathComponent().appendingPathComponent("Purr.app", isDirectory: true)
        guard !FileManager.default.fileExists(atPath: destination.path) else { return nil }
        return destination
    }
}

enum UpdateChecker {
    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0"
    }

    static var currentBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "1"
    }

    static func isConfigured(feedURL: String, publicKeyBase64: String) -> Bool {
        let trimmed = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              ["https", "http"].contains(url.scheme?.lowercased() ?? "") else {
            return false
        }
        return !publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A launch gets one silent check when the signed feed is configured.
    /// Manual checks still work afterwards and are not limited by this gate.
    static func shouldAutoCheck(
        isEnabled: Bool,
        feedURL: String,
        publicKeyBase64: String,
        alreadyCheckedThisLaunch: Bool
    ) -> Bool {
        guard isEnabled, !alreadyCheckedThisLaunch else { return false }
        return isConfigured(feedURL: feedURL, publicKeyBase64: publicKeyBase64)
    }

    static func cacheBustedURL(from url: URL, timestamp: Int = Int(Date().timeIntervalSince1970)) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = (components.queryItems ?? []).filter { $0.name != "_ts" }
        items.append(URLQueryItem(name: "_ts", value: String(timestamp)))
        components.queryItems = items
        return components.url ?? url
    }

    static func check(feedURL: String, publicKeyBase64: String, session: URLSession = .shared) async -> UpdateCheckResult {
        let trimmed = feedURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConfigured(feedURL: trimmed, publicKeyBase64: publicKeyBase64),
              let url = URL(string: trimmed) else {
            return .notConfigured
        }
        let keyString = publicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            var request = URLRequest(url: cacheBustedURL(from: url))
            request.timeoutInterval = 15
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return .unreachable(L("HTTP error"))
            }
            let feed = try JSONDecoder().decode(UpdateFeed.self, from: data)
            let payload = "\(feed.version)|\(feed.build ?? "")|\(feed.url)|\(feed.sha256 ?? "")"
            guard let signatureData = Data(base64Encoded: feed.signature, options: .ignoreUnknownCharacters),
                  let keyData = Data(base64Encoded: keyString, options: .ignoreUnknownCharacters),
                  let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
                return .invalidSignature
            }
            guard publicKey.isValidSignature(signatureData, for: Data(payload.utf8)) else {
                return .invalidSignature
            }
            guard let downloadURL = URL(string: feed.url),
                  ["https", "http"].contains(downloadURL.scheme?.lowercased() ?? "") else {
                return .invalidFeed("Unsupported download URL scheme")
            }
            if isNewer(feed.version, than: currentVersion) {
                return .available(feed)
            }
            return .upToDate(currentVersion)
        } catch is DecodingError {
            return .invalidFeed("Malformed feed")
        } catch {
            return .unreachable(error.localizedDescription)
        }
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        VersionOrder.isNewer(candidate, than: current)
    }
}

// MARK: - Notifications

@MainActor
final class NotificationService {
    static let shared = NotificationService()
    private let center = UNUserNotificationCenter.current()
    private var didRequest = false

    private init() {
        registerCategories()
    }

    /// Registers the cleanup reminder category. No custom actions are added;
    /// tapping the reminder simply opens Purr.
    private func registerCategories() {
        let category = UNNotificationCategory(
            identifier: Rules.Reminder.notificationCategory,
            actions: [],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            didRequest = true
            return granted
        } catch {
            return false
        }
    }

    func scheduleReminders(cleanup: Bool, trash: Bool, intervalDays: Int, trashThresholdMB: Int) {
        center.removePendingNotificationRequests(withIdentifiers: ["purr.cleanup", "purr.trash"])
        // The Trash reminder is sent by notifyTrashSize only when the measured
        // Trash is over the threshold, never on a blind weekly timer.
        guard cleanup else { return }
        if cleanup {
            let content = UNMutableNotificationContent()
            content.title = L("Purr")
            content.body = L("It has been a while since your last checkup. A quick scan can keep things tidy.")
            content.sound = .default
            // Intervals come from the fixed option table in `Rules.Reminder`.
            let interval = Rules.Reminder.intervalSeconds(forDays: intervalDays)
            content.categoryIdentifier = Rules.Reminder.notificationCategory
            let trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1, interval),
                repeats: Rules.Reminder.notificationRepeats
            )
            center.add(UNNotificationRequest(identifier: "purr.cleanup", content: content, trigger: trigger))
        }
    }

    func notifyTrashSize(bytes: Int64, thresholdMB: Int) {
        let thresholdBytes = Int64(thresholdMB) * 1_000_000
        guard bytes > thresholdBytes else { return }
        let content = UNMutableNotificationContent()
        content.title = L("Trash reminder")
        content.body = L("Your Trash is larger than %@. Review it in Disk Cleanup.", Fmt.bytes(thresholdBytes))
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        center.add(UNNotificationRequest(identifier: "purr.trash.now", content: content, trigger: trigger))
    }

    func notifyLowDiskSpace(freeSpace: Int64, thresholdBytes: Int64) {
        // A readable zero is a real free-space value: the automatic rule
        // maps it to the smallest 2 GB option, and 0 is below
        // every option, so it must still alert. Only the threshold itself has
        // to be positive.
        guard thresholdBytes > 0, freeSpace < thresholdBytes else { return }
        let content = UNMutableNotificationContent()
        content.title = L("Low disk space")
        content.body = L("Only %@ is free, below the %@ alert level. Open Purr to reclaim space.", Fmt.bytes(freeSpace), Fmt.bytes(thresholdBytes))
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        center.add(UNNotificationRequest(identifier: "purr.disk.now", content: content, trigger: trigger))
    }

    func notifyScanComplete(bytes: Int64) {
        let content = UNMutableNotificationContent()
        content.title = L("Scan complete")
        content.body = L("Purr found %@ of estimated removable files. Nothing has been changed.", Fmt.bytes(bytes))
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        center.add(UNNotificationRequest(identifier: "purr.scan.done", content: content, trigger: trigger))
    }

    func notifyHealthAlert(identifier: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.5, repeats: false)
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    func notifyTrashedAppLeftovers(appName: String, count: Int, bytes: Int64) {
        let content = UNMutableNotificationContent()
        content.title = L("%@ moved to Trash", appName)
        content.body = count == 1
            ? L("Found 1 associated file (%@). Open Purr to review and clean up.", Fmt.bytes(bytes))
            : L("Found %d associated files (%@). Open Purr to review and clean up.", count, Fmt.bytes(bytes))
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.5, repeats: false)
        center.add(UNNotificationRequest(identifier: "purr.trashwatcher.\(appName)", content: content, trigger: trigger))
    }
}
