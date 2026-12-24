import Foundation
import Darwin

/// Represents an `.app` bundle recently moved to `~/.Trash` that still has
/// matching support files in the user's Library.
struct TrashedAppAlert: Identifiable, Sendable {
    var id: String { "\(bundleID)|\(appTrashURL.path)" }
    var appName: String
    var bundleID: String
    var appTrashURL: URL
    var associations: [ScanItem]

    var totalBytes: Int64 { associations.reduce(0) { $0 + $1.size } }
}

/// Lightweight event-driven watcher ("Sentinel") over `~/.Trash`.
/// Uses a kernel `vnode` file-descriptor dispatch source — zero polling,
/// negligible RAM — and never deletes anything automatically.
final class TrashWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.purr.trash-watcher", qos: .utility)
    private let lock = NSLock()
    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var knownApps = Set<String>()
    private var ignoreListProvider: (@Sendable () -> [String])?
    private var onDetect: (@Sendable (TrashedAppAlert) -> Void)?
    private var debounceWork: DispatchWorkItem?
    private var isRunning = false

    func start(
        trashURL: URL = AppPaths.trash,
        ignoreListProvider: @escaping @Sendable () -> [String],
        onDetect: @escaping @Sendable (TrashedAppAlert) -> Void
    ) {
        stop()
        lock.lock()
        self.ignoreListProvider = ignoreListProvider
        self.onDetect = onDetect
        self.knownApps = Self.currentAppNames(in: trashURL)
        let descriptor = open(trashURL.path, O_EVTONLY)
        guard descriptor >= 0 else {
            lock.unlock()
            return
        }
        self.fd = descriptor
        self.isRunning = true
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .rename],
            queue: queue
        )
        src.setEventHandler { [weak self] in
            self?.scheduleCheck(trashURL: trashURL)
        }
        src.setCancelHandler {
            close(descriptor)
        }
        self.source = src
        lock.unlock()
        src.resume()
    }

    func stop() {
        lock.lock()
        isRunning = false
        debounceWork?.cancel()
        debounceWork = nil
        let src = source
        source = nil
        fd = -1
        lock.unlock()
        src?.cancel()
    }

    deinit {
        stop()
    }

    private func scheduleCheck(trashURL: URL) {
        lock.lock()
        guard isRunning else { lock.unlock(); return }
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.checkNow(trashURL: trashURL)
        }
        debounceWork = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func checkNow(trashURL: URL) {
        lock.lock()
        guard isRunning else { lock.unlock(); return }
        let known = knownApps
        let ignoreList = ignoreListProvider?() ?? []
        let callback = onDetect
        lock.unlock()

        let current = Self.currentAppNames(in: trashURL)
        let added = current.subtracting(known)

        lock.lock()
        knownApps = current
        lock.unlock()

        guard !added.isEmpty, let callback else { return }
        let alerts = Self.detectNewAppBundles(in: trashURL, newNames: added, ignoreList: ignoreList)
        for alert in alerts {
            callback(alert)
        }
    }

    static func currentAppNames(in trashURL: URL) -> Set<String> {
        let children = FileSafety.children(of: trashURL)
        return Set(children.filter {
            $0.pathExtension.lowercased() == "app" && !FileSafety.isSymbolicLink($0)
        }.map(\.lastPathComponent))
    }

    /// Pure helper for scanning newly trashed `.app` bundles for leftover
    /// associations. Covered directly by `--self-test`.
    static func detectNewAppBundles(
        in trashURL: URL,
        newNames: Set<String>,
        ignoreList: [String]
    ) -> [TrashedAppAlert] {
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()
        var alerts: [TrashedAppAlert] = []
        for name in newNames.sorted() {
            let appURL = trashURL.appendingPathComponent(name, isDirectory: true)
            guard !FileSafety.isSymbolicLink(appURL),
                  FileSafety.isDirectory(appURL),
                  let info = FileSafety.appBundleInfo(at: appURL) else { continue }
            if info.id.hasPrefix("com.apple.") || info.id.lowercased() == ownBundleID { continue }
            // Do not prompt if another copy of the same app is still installed.
            if SystemActions.isRunning(bundleID: info.id) { continue }
            let associations = UninstallerScanner.associations(for: info.id, appName: info.name, ignoreList: ignoreList)
            guard !associations.isEmpty else { continue }
            alerts.append(TrashedAppAlert(
                appName: info.name,
                bundleID: info.id,
                appTrashURL: appURL,
                associations: associations
            ))
        }
        return alerts
    }
}
