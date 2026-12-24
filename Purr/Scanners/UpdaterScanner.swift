import Foundation
import AppKit

/// Reads installed apps and asks each app's own update feed whether a newer
/// version exists. Nothing is downloaded, installed or executed. App Store and
/// Apple apps are reported with a route to the store or Software Update instead
/// of a fabricated version.
enum UpdaterScanner {
    struct Result: Sendable {
        var records: [AppUpdateRecord]
        var skipped: [SkippedItem]
        var notes: [String]
        var duration: TimeInterval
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
            L("Purr reads each app's own update feed. It never installs an update itself; installation stays with the vendor, the App Store or Software Update."),
            L("Only app names, versions and feed addresses are used. No document, password or browsing data is read."),
        ]
        if appURLs.isEmpty {
            progress(ScanProgress(fraction: 1, message: L("No apps found")))
            return Result(records: [], skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started))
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
                fraction: 0.03 + 0.92 * Double(index) / Double(total),
                message: L("Checking %d of %d…", index + 1, total)
            ))
            let chunkOutcomes = await withTaskGroup(of: InspectOutcome.self) { group in
                for url in chunk {
                    group.addTask {
                        if cancelled() { return .skipped }
                        if DiskCleanupScanner.isIgnored(url, ignoreList) { return .ignored }
                        if let record = await inspect(appAt: url) { return .record(record) }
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
            notes.append(L("No newer versions were reported by the app feeds that could be reached."))
        }
        return Result(records: records, skipped: skipped, notes: notes, duration: Date().timeIntervalSince(started))
    }

    private static func inspect(appAt url: URL) async -> AppUpdateRecord? {
        guard let metadata = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any],
              let bundleID = metadata["CFBundleIdentifier"] as? String, !bundleID.isEmpty else { return nil }
        let build = metadata["CFBundleVersion"] as? String ?? ""
        let version = metadata["CFBundleShortVersionString"] as? String ?? build
        let name = metadata["CFBundleDisplayName"] as? String ?? metadata["CFBundleName"] as? String ?? url.deletingPathExtension().lastPathComponent
        let isSystem = bundleID.hasPrefix("com.apple.") || url.path.hasPrefix("/System/")
        let running = SystemActions.isRunning(appAt: url)
        let receipt = url.appendingPathComponent("Contents/_MASReceipt/receipt")
        let isMAS = FileManager.default.fileExists(atPath: receipt.path)
        let feedString = (metadata["SUFeedURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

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
            checkedAt: Date()
        )

        // An App Store receipt decides first: Apple apps such as Xcode that
        // came from the App Store update there, not through Software Update.
        if isMAS {
            record.status = .appStore
            record.source = .appStore
            record.errorMessage = L("This app is managed by the App Store.")
            return record
        }

        if isSystem {
            record.status = .appleSoftwareUpdate
            record.source = .appleSoftwareUpdate
            record.errorMessage = L("Apple apps update through Software Update.")
            return record
        }

        guard let feedString, !feedString.isEmpty, let feedURL = resolvedURL(feedString, relativeTo: url) else {
            record.status = .noChannel
            record.source = .none
            if usesSparkleWithoutPublishedFeed(url) {
                record.errorMessage = L("This app updates itself but keeps its feed address inside the app. Use the app's own Check for Updates command.")
            } else {
                record.errorMessage = L("This app does not publish a readable update feed.")
            }
            return record
        }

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

    /// Some apps ship Sparkle but set the feed address in code, so it is not
    /// in Info.plist. They still update themselves.
    static func usesSparkleWithoutPublishedFeed(_ appURL: URL) -> Bool {
        let frameworks = appURL.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        return FileManager.default.fileExists(atPath: frameworks.appendingPathComponent("Sparkle.framework").path)
    }

    // MARK: Feed loading

    static func loadFeed(_ url: URL) async throws -> Data {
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
              scheme == "https" || scheme == "http" else {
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
            complete(.failure(AppcastError.malformed(L("The update feed returned HTTP %d.", http.statusCode))))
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
                current?.enclosureURL = attribute(attributeDict, "url")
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
