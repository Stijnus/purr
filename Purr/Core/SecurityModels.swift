import Foundation
import SwiftUI

// MARK: - Values

enum SecurityStatus: String, Sendable {
    case good, attention, info, unknown
}

/// Where a check's setting lives. Purr only opens the page; macOS changes it.
enum SecurityRoute: String, Sendable {
    case firewall, privacySecurity, fileVault, softwareUpdate, sharing, lockScreen, loginItems

    var title: String {
        switch self {
        case .firewall: return L("Open Firewall Settings")
        case .privacySecurity: return L("Open Privacy & Security")
        case .fileVault: return L("Open FileVault Settings")
        case .softwareUpdate: return L("Open Software Update")
        case .sharing: return L("Open Sharing Settings")
        case .lockScreen: return L("Open Lock Screen Settings")
        case .loginItems: return L("Open Login Items Settings")
        }
    }

    var urls: [String] {
        switch self {
        case .firewall:
            return ["x-apple.systempreferences:com.apple.Network-Settings.extension?Firewall",
                    "x-apple.systempreferences:com.apple.Network-Settings.extension"]
        case .privacySecurity:
            return [SystemSettingsPane.privacy.rawValue]
        case .fileVault:
            return ["x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?FileVault",
                    SystemSettingsPane.privacy.rawValue]
        case .softwareUpdate:
            return ["x-apple.systempreferences:com.apple.Software-Update-Settings.extension"]
        case .sharing:
            return ["x-apple.systempreferences:com.apple.Sharing-Settings.extension"]
        case .lockScreen:
            return ["x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension",
                    SystemSettingsPane.privacy.rawValue]
        case .loginItems:
            return [SystemSettingsPane.loginItems.rawValue]
        }
    }
}

struct SecurityCheck: Identifiable, Sendable, Equatable {
    var id: String
    var title: String
    var value: String
    var detail: String
    var status: SecurityStatus
    var route: SecurityRoute?
}

struct FirewallApp: Identifiable, Sendable, Equatable {
    var id: String { path }
    var path: String
    var allowsIncoming: Bool

    var name: String { SecurityReader.displayName(forExecutable: path) ?? path }
}

enum SocketExposure: String, Sendable {
    case thisMac, localLink, network

    var rank: Int {
        switch self {
        case .thisMac: return 0
        case .localLink: return 1
        case .network: return 2
        }
    }

    var title: String {
        switch self {
        case .thisMac: return L("This Mac only")
        case .localLink: return L("Nearby devices")
        case .network: return L("Network")
        }
    }
}

struct NetworkSocket: Identifiable, Sendable, Equatable {
    var proto: String
    var localAddress: String
    var localPort: String
    var remoteAddress: String
    var remotePort: String
    var state: String
    var processName: String
    var pid: Int32
    var appBundlePath: String? = nil

    var id: String { "\(pid)|\(proto)|\(localAddress).\(localPort)|\(remoteAddress).\(remotePort)" }
    var listenerKey: String { "\(pid):\(localPort)" }
    var exposure: SocketExposure { SecurityReader.exposure(of: localAddress) }
    var boundTo: String { localAddress == "*" ? L("All interfaces") : localAddress }
    var service: String? { SecurityReader.sharingService(port: localPort) }

    func matches(_ query: String, resolvedHost: String? = nil) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        return [processName, localAddress, localPort, remoteAddress, remotePort, String(pid), service ?? "", resolvedHost ?? ""]
            .contains { $0.lowercased().contains(q) }
    }
}

struct SecuritySnapshot: Sendable {
    var checks: [SecurityCheck]
    var firewallApps: [FirewallApp]
    var listeners: [NetworkSocket]
    var connections: [NetworkSocket]
    /// Sharing ports that accepted a loopback connection at the last full refresh.
    var sharingPorts: [String]
    var readAt: Date
    var networkReadAt: Date
    var notes: [String]
    var newLaunchAgents: [String] = []

    var attentionChecks: [SecurityCheck] { checks.filter { $0.status == .attention } }
    var attentionCount: Int { attentionChecks.count }
    var unknownChecks: [SecurityCheck] { checks.filter { $0.status == .unknown } }
    var unknownCount: Int { unknownChecks.count }
    var goodCount: Int { checks.filter { $0.status == .good }.count }
    var networkListeners: [NetworkSocket] { listeners.filter { $0.exposure != .thisMac } }

    /// Attention findings take priority over unreadable checks in summaries.
    /// A check that macOS did not report must never turn into an all-clear.
    enum CheckupState: Equatable, Sendable {
        case clear, attention, unreadable
    }

    var checkupState: CheckupState {
        if attentionCount > 0 { return .attention }
        if unknownCount > 0 { return .unreadable }
        return .clear
    }

    /// The shared wording for a check-up that found something to review.
    var attentionSummary: String {
        switch attentionCount {
        case 0: return L("All protections on")
        case 1: return L("1 security item needs attention")
        default: return L("%d security items need attention", attentionCount)
        }
    }

    /// Names of the checks that need attention, ready for a concise list.
    var attentionDetail: String {
        attentionChecks.map(\.title).joined(separator: " · ")
    }

    var unknownSummary: String {
        unknownCount == 1
            ? L("1 security check could not be read")
            : L("%d security checks could not be read", unknownCount)
    }

    /// The headline for Overview and module summaries. The all-clear wording
    /// is used only when every check was actually read.
    var checkupSummary: String {
        switch checkupState {
        case .attention: return attentionSummary
        case .unreadable: return unknownSummary
        case .clear: return attentionSummary
        }
    }

    var unknownDetail: String {
        unknownChecks.map(\.title).joined(separator: " · ")
    }

    /// Names the attention checks, or the checks that could not be read.
    var checkupDetail: String {
        if attentionCount > 0 {
            return unknownCount > 0 ? attentionDetail + " · " + unknownSummary : attentionDetail
        }
        return unknownDetail
    }
}

// MARK: - Model

@MainActor
final class SecurityModel: ObservableObject {
    @Published var snapshot: SecuritySnapshot?
    @Published var isReading = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var phase: String = ""
    @Published var isLive = true
    /// Listener keys that appeared after the first reading in this session.
    @Published private(set) var newListenerKeys: Set<String> = []
    /// Cached reverse-DNS hostnames for remote IP addresses (opt-in only).
    @Published private(set) var resolvedHostnames: [String: String] = [:]

    private var knownListenerKeys: Set<String>?
    private var hostnameTask: Task<Void, Never>?
    private var resolvingIPs = Set<String>()
    private var liveTask: Task<Void, Never>?
    private var liveCancelFlag: CancelFlag?
    private var activeFlag: CancelFlag?
    private var refreshTask: Task<Void, Never>?
    static let liveInterval: UInt64 = 5
    /// How old a cached check-up may be before a view reads again.
    static let automaticRefreshInterval: TimeInterval = 60

    /// Whether Overview or Security should start a read when it appears. This
    /// keeps a cached all-clear from outliving a change in System Settings.
    func needsRefresh(at now: Date = Date()) -> Bool {
        guard !isReading else { return false }
        guard let snapshot else { return true }
        return now.timeIntervalSince(snapshot.readAt) >= Self.automaticRefreshInterval
    }

    func refresh() async {
        await beginRefresh().value
    }

    /// Starts a reading synchronously so a global scan can include it in its
    /// active-work check before the first await. A second caller joins the
    /// reading that is already in flight.
    @discardableResult
    func beginRefresh() -> Task<Void, Never> {
        if let refreshTask { return refreshTask }
        liveCancelFlag?.cancel()
        liveCancelFlag = nil
        let flag = CancelFlag()
        activeFlag = flag
        isReading = true
        progress = 0
        phase = L("Checking firewall and stealth mode…")
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performRefresh(flag: flag)
        }
        refreshTask = task
        return task
    }

    private func performRefresh(flag: CancelFlag) async {
        let onProgress: @Sendable (Double, String) -> Void = { [weak self] fraction, message in
            Task { @MainActor [weak self] in
                guard let self, self.activeFlag === flag, !flag.isCancelled else { return }
                guard fraction >= self.progress else { return }
                self.progress = min(1, fraction)
                self.phase = message
            }
        }
        let result = await Task.detached(priority: .userInitiated) {
            SecurityReader.read(
                progress: onProgress,
                cancelled: { flag.isCancelled }
            )
        }.value
        guard activeFlag === flag else { return }
        activeFlag = nil
        refreshTask = nil
        isReading = false
        guard let result, !flag.isCancelled else {
            progress = 0
            return
        }
        noteListeners(result.listeners)
        snapshot = result
        progress = 1
        phase = L("Security check-up complete")
    }

    /// Stops a reading in progress. A late result from the cancelled reading
    /// is ignored, so the previous complete snapshot stays in place.
    func cancelRefresh() {
        guard isReading else { return }
        activeFlag?.cancel()
        activeFlag = nil
        refreshTask = nil
        isReading = false
        progress = 0
        phase = L("Scan cancelled")
    }

    func refreshNetwork() async {
        guard snapshot != nil, !isReading else { return }
        let flag = CancelFlag()
        liveCancelFlag?.cancel()
        liveCancelFlag = flag
        let network = await Task.detached(priority: .utility) {
            SecurityReader.readNetwork(cancelled: { flag.isCancelled })
        }.value
        guard liveCancelFlag === flag else { return }
        liveCancelFlag = nil
        guard !flag.isCancelled, network.error == nil, var current = snapshot, !isReading else { return }
        noteListeners(network.listeners)
        current.listeners = network.listeners
        current.connections = network.connections
        current.networkReadAt = Date()
        let errorPrefix = L("Network sockets could not be read.")
        current.notes.removeAll { $0.hasPrefix(errorPrefix) }
        if let index = current.checks.firstIndex(where: { $0.id == "sharing" }) {
            current.checks[index] = SecurityReader.sharingCheck(network.listeners, openPorts: current.sharingPorts)
        }
        snapshot = current
    }

    private func noteListeners(_ listeners: [NetworkSocket]) {
        let keys = Set(listeners.map(\.listenerKey))
        if let known = knownListenerKeys {
            newListenerKeys.formUnion(keys.subtracting(known))
            newListenerKeys.formIntersection(keys)
            knownListenerKeys = known.union(keys)
        } else {
            knownListenerKeys = keys
        }
    }

    /// Refreshes sockets every few seconds while the Security page is visible.
    func startLive() {
        stopLive()
        guard isLive else { return }
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: SecurityModel.liveInterval * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                await self.refreshNetwork()
            }
        }
    }

    func stopLive() {
        liveCancelFlag?.cancel()
        liveCancelFlag = nil
        liveTask?.cancel()
        liveTask = nil
    }

    func setLive(_ on: Bool) {
        isLive = on
        if on { startLive() } else { stopLive() }
    }

    func open(_ route: SecurityRoute) {
        for url in route.urls where SystemActions.open(url) { return }
        SystemActions.openSettings(.privacy)
    }

    func acknowledgeNewLaunchAgents() {
        SecurityReader.saveCurrentLaunchAgentBaseline()
        if var current = snapshot {
            current.newLaunchAgents = []
            if let idx = current.checks.firstIndex(where: { $0.id == "new-persistence" }) {
                current.checks[idx] = SecurityCheck(
                    id: "new-persistence",
                    title: L("Startup agent changes"),
                    value: L("Baseline updated"),
                    detail: L("Current personal LaunchAgents were saved as your baseline. Future scans will highlight new entries."),
                    status: .good,
                    route: .loginItems
                )
            }
            snapshot = current
        }
    }

    func resolveHostnamesIfNeeded(enabled: Bool) {
        guard enabled, let connections = snapshot?.connections else { return }
        let uniqueIPs = Array(Set(connections.map(\.remoteAddress))).filter { ip in
            !ip.isEmpty && ip != "*" && resolvedHostnames[ip] == nil && !resolvingIPs.contains(ip)
        }
        guard !uniqueIPs.isEmpty else { return }
        let batch = Array(uniqueIPs.prefix(40))
        resolvingIPs.formUnion(batch)
        hostnameTask = Task.detached(priority: .utility) { [weak self] in
            var found: [String: String] = [:]
            for ip in batch {
                if Task.isCancelled { break }
                if let host = SecurityReader.reverseDNS(ip: ip) {
                    found[ip] = host
                }
            }
            let resolved = found
            await MainActor.run { [weak self] in
                guard let self else { return }
                for (ip, host) in resolved {
                    self.resolvedHostnames[ip] = host
                }
                self.resolvingIPs.subtract(batch)
            }
        }
    }
}
