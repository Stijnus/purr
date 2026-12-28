import Foundation
import AppKit

/// Diagnoses real macOS laptop slowdowns and gathers safe, non-administrator
/// optimizations. Never asks for sudo, never runs fake RAM purges, and never
/// touches system files.
enum OptimizeScanner {
    static let highSwapAttentionBytes: UInt64 = 2_000_000_000   // 2 GB
    static let highSwapCriticalBytes: UInt64 = 6_000_000_000    // 6 GB
    static let lowDiskAttentionBytes: Int64 = 25_000_000_000    // 25 GB
    static let lowDiskCriticalBytes: Int64 = 10_000_000_000     // 10 GB
    static let lowDiskAttentionFraction: Double = 0.15
    static let lowDiskCriticalFraction: Double = 0.05
    static let reclaimableAttentionBytes: Int64 = 1_000_000_000 // 1 GB
    static let trashAttentionBytes: Int64 = 2_000_000_000       // 2 GB
    static let startupAgentAttentionCount: Int = 5
    static let longUptimeDays: Int = 14
    static let heavyAppMemoryThreshold: UInt64 = 500_000_000    // 500 MB
    static let heavyAppCPUThreshold: Double = 15.0

    struct DiagnosticInput: Sendable {
        var health: HealthSnapshot?
        var isLowPowerMode: Bool
        var thermalState: ProcessInfo.ThermalState
        var uptime: TimeInterval
        var enabledUserAgents: Int
        var invalidAgents: Int
        var reclaimableBytes: Int64
        var trashBytes: Int64
        var localSnapshotCount: Int?
        var heavyApps: [ProcessReading] = []
    }

    // MARK: - Full scan

    static func scan(
        health: HealthSnapshot?,
        ignoreList: [String],
        extraAppFolders: [String] = [],
        reusing: OptimizeScanReuse? = nil,
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> OptimizeSnapshot {
        let started = Date()
        var skipped: [SkippedItem] = []
        var notes: [String] = []

        // 1. User caches, logs, crash reports, temp files and Trash size.
        let diskReport: ScanReport
        if let reusedDisk = reusing?.diskReport {
            diskReport = reusedDisk
        } else {
            progress(ScanProgress(fraction: 0.15, message: L("Scanning caches and temporary files…")))
            diskReport = DiskCleanupScanner.scan(
                options: DiskCleanupScanner.Options(includeTrash: true, includeTemporary: true, includeProjectArtifacts: false),
                ignoreList: ignoreList,
                progress: { update in
                    progress(ScanProgress(fraction: 0.15 + update.fraction * 0.35, message: update.message))
                },
                cancelled: cancelled
            )
        }
        if cancelled() {
            return emptySnapshot(started: started, health: health)
        }
        skipped.append(contentsOf: diskReport.skipped)
        let trashItems = diskReport.items.filter { $0.category == .trash }
        let trashBytes = trashItems.reduce(0) { $0 + $1.size }
        let cleanableDisk = diskReport.items.filter {
            $0.category != .trash && !$0.isInformational && !$0.isProtected && !$0.isAppData
        }

        // 2. Invalid personal LaunchAgents (respawn churn).
        let invalidAgents: [ScanItem]
        if let reusedInvalid = reusing?.invalidAgents {
            invalidAgents = reusedInvalid.filter { !$0.isInformational && !$0.isProtected }
        } else {
            progress(ScanProgress(fraction: 0.55, message: L("Checking startup definitions…")))
            var agentSkipped: [SkippedItem] = []
            invalidAgents = MaintenanceScanner.scanLaunchAgents(
                ignoreList: ignoreList,
                skipped: &agentSkipped,
                cancelled: cancelled
            ).filter { !$0.isInformational && !$0.isProtected }
            skipped.append(contentsOf: agentSkipped)
        }
        if cancelled() {
            return emptySnapshot(started: started, health: health)
        }
        let invalidAgentPaths = Set(invalidAgents.map { FileSafety.canonicalPathPreservingLastComponent($0.url.standardizedFileURL.path) })

        // 3. Enabled user LaunchAgents (excluding already-invalid plists so nothing is duplicated).
        let allUserAgents: [LoginRecord]
        if let reusedAgents = reusing?.userLaunchAgents {
            allUserAgents = reusedAgents
        } else {
            progress(ScanProgress(fraction: 0.72, message: L("Checking startup agents…")))
            var loginNotes: [String] = []
            var loginSkipped: [SkippedItem] = []
            allUserAgents = LoginItemsScanner.scanLaunchAgents(
                notes: &loginNotes,
                skipped: &loginSkipped,
                cancelled: cancelled
            )
            skipped.append(contentsOf: loginSkipped)
        }
        let enabledUserAgents = allUserAgents.filter { record in
            guard record.manageability == .manageable, record.enabled == true else { return false }
            if let path = record.path {
                let canonical = FileSafety.canonicalPathPreservingLastComponent(URL(fileURLWithPath: path).standardizedFileURL.path)
                if invalidAgentPaths.contains(canonical) { return false }
            }
            return true
        }
        if cancelled() {
            return emptySnapshot(started: started, health: health)
        }

        // 4. Local Time Machine snapshots (read-only).
        progress(ScanProgress(fraction: 0.85, message: L("Checking disk snapshots and power state…")))
        let snapshotCount = readLocalSnapshotCount(cancelled: cancelled)
        if cancelled() {
            return emptySnapshot(started: started, health: health)
        }

        // 5. Combine cleanup items (invalid LaunchAgents first, then largest caches/logs/temp).
        let cleanupItems = (invalidAgents + cleanableDisk).sorted { lhs, rhs in
            if (lhs.category == .invalidLaunchAgent) != (rhs.category == .invalidLaunchAgent) {
                return lhs.category == .invalidLaunchAgent
            }
            if lhs.size != rhs.size { return lhs.size > rhs.size }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        // 6. Heavy / background app candidates from live health snapshot.
        let heavyApps = heavyAppCandidates(from: health?.applications ?? [])

        // 7. Evaluate honest diagnostic checks.
        progress(ScanProgress(fraction: 0.94, message: L("Evaluating performance checks…")))
        let reclaimableBytes = cleanupItems.reduce(0) { $0 + $1.size }
        let checks = evaluateChecks(DiagnosticInput(
            health: health,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState,
            uptime: ProcessInfo.processInfo.systemUptime,
            enabledUserAgents: enabledUserAgents.count,
            invalidAgents: invalidAgents.count,
            reclaimableBytes: reclaimableBytes,
            trashBytes: trashBytes,
            localSnapshotCount: snapshotCount,
            heavyApps: heavyApps
        ))

        notes.append(L("Purr only runs safe, non-administrator optimizations: quitting apps you choose, reversibly disabling user LaunchAgents, moving caches to the Trash, and refreshing user-level caches."))
        notes.append(L("System-wide memory purges, kernel tweaks and SSD defragmentation are deliberately omitted — macOS manages virtual memory and SSDs itself, and Purr never asks for an administrator password."))

        return OptimizeSnapshot(
            scannedAt: Date(),
            duration: Date().timeIntervalSince(started),
            checks: checks,
            heavyApps: heavyApps,
            startupAgents: enabledUserAgents,
            cleanupItems: cleanupItems,
            trashBytes: trashBytes,
            trashCount: trashItems.count,
            localSnapshotCount: snapshotCount,
            systemTasks: OptimizeSystemTask.all,
            skipped: skipped,
            notes: notes,
            healthReading: health
        )
    }

    private static func emptySnapshot(started: Date, health: HealthSnapshot?) -> OptimizeSnapshot {
        OptimizeSnapshot(
            scannedAt: Date(),
            duration: Date().timeIntervalSince(started),
            checks: [],
            heavyApps: [],
            startupAgents: [],
            cleanupItems: [],
            trashBytes: 0,
            trashCount: 0,
            localSnapshotCount: nil,
            systemTasks: OptimizeSystemTask.all,
            skipped: [],
            notes: [],
            healthReading: health
        )
    }

    // MARK: - Pure evaluators and parsers (covered by SelfTest)

    static func heavyAppCandidates(from applications: [ProcessReading]) -> [ProcessReading] {
        applications
            .filter { $0.canManage && !$0.isOwnProcess }
            .filter { $0.bundleID != "com.apple.finder" && $0.bundleID != "com.apple.dock" }
            .sorted { lhs, rhs in
                if lhs.stillLaunching != rhs.stillLaunching { return lhs.stillLaunching }
                let lhsImpact = impactScore(lhs)
                let rhsImpact = impactScore(rhs)
                if lhsImpact != rhsImpact { return lhsImpact > rhsImpact }
                if lhs.memoryBytes != rhs.memoryBytes { return lhs.memoryBytes > rhs.memoryBytes }
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
    }

    static func impactScore(_ process: ProcessReading) -> Double {
        let memoryGB = Double(process.memoryBytes) / 1_000_000_000
        let cpuWeight = process.cpuPercent / 15.0
        let frontmostPenalty = process.isFrontmost ? -0.5 : 0.0
        return memoryGB + cpuWeight + frontmostPenalty
    }

    static func isHeavyApp(_ process: ProcessReading) -> Bool {
        process.memoryBytes >= heavyAppMemoryThreshold || process.cpuPercent >= heavyAppCPUThreshold || process.stillLaunching
    }

    private static let indexerProcessNames: Set<String> = [
        "mds", "mds_stores", "mdworker", "mdworker_shared",
        "backupd", "photoanalysisd", "mediaanalysisd"
    ]

    static func activeSystemIndexers(in processes: [ProcessReading]) -> [ProcessReading] {
        processes
            .filter { process in
                let name = (process.kernelName.isEmpty ? process.name : process.kernelName).lowercased()
                return indexerProcessNames.contains(name) && process.cpuPercent >= 25.0
            }
            .sorted { $0.cpuPercent > $1.cpuPercent }
    }

    static func parseLocalSnapshots(_ output: String) -> [String] {
        output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("com.apple.") }
    }

    static func readLocalSnapshotCount(cancelled: @escaping @Sendable () -> Bool = { false }) -> Int? {
        if ProcessInfo.processInfo.environment["PURR_HOME"] != nil { return nil }
        let result = Shell.run(FsTool.tmutilPath, ["listlocalsnapshots", "/"], timeout: 6, cancelled: cancelled)
        guard result.succeeded else { return nil }
        return parseLocalSnapshots(result.stdout).count
    }

    static func evaluateChecks(_ input: DiagnosticInput) -> [OptimizeCheck] {
        var checks: [OptimizeCheck] = []

        // 1. Memory pressure & swap
        if let memory = input.health?.memory, memory.totalBytes > 0 {
            let pct = HealthFormat.percent(memory.usedFraction)
            let swap = Fmt.bytes(Int64(memory.swapUsedBytes))
            let status: OptimizeStatus
            let detail: String
            if memory.pressure == .critical || memory.swapUsedBytes >= highSwapCriticalBytes {
                status = .critical
                detail = L("Memory pressure is %@ with %@ swapped to disk. Quitting heavy background apps below helps right away.", memory.pressure.title.lowercased(), swap)
            } else if memory.pressure == .warning || memory.swapUsedBytes >= highSwapAttentionBytes || memory.usedFraction >= 0.85 {
                status = .attention
                detail = L("%@ of %@ is in use (%@ swap). Closing unused apps lowers swap and speeds up app switching.", Fmt.bytes(Int64(memory.usedBytes)), Fmt.bytes(Int64(memory.totalBytes)), swap)
            } else {
                status = .good
                detail = L("Memory pressure is normal (%@ of %@ used, %@ swap).", Fmt.bytes(Int64(memory.usedBytes)), Fmt.bytes(Int64(memory.totalBytes)), swap)
            }
            checks.append(OptimizeCheck(
                id: "memory",
                title: L("Memory & swap"),
                value: "\(pct) · \(memory.pressure.title)",
                detail: detail,
                status: status,
                route: .healthMemory
            ))
        } else {
            checks.append(OptimizeCheck(
                id: "memory",
                title: L("Memory & swap"),
                value: L("Unavailable"),
                detail: L("Memory readings are not available yet. Refresh to read them."),
                status: .info,
                route: .healthMemory
            ))
        }

        // 2. Processor load & thermal throttling
        let indexers = activeSystemIndexers(in: input.health?.processes ?? [])
        let cpu = input.health?.cpu
        let thermal = input.thermalState
        let thermalNote: String? = {
            switch thermal {
            case .critical: return L("macOS is heavily throttling performance because the Mac is very hot.")
            case .serious: return L("Thermal throttling is active. Letting the Mac cool down or quitting busy apps restores speed.")
            case .fair: return L("The Mac is warm, though not heavily throttled.")
            case .nominal: return nil
            @unknown default: return nil
            }
        }()

        if thermal == .critical || (cpu?.warmedUp == true && (cpu?.usagePercent ?? 0) >= 90) {
            let value = thermal == .critical ? L("Throttling") : HealthFormat.percent(cpu?.usageFraction ?? 0)
            var detail = thermalNote ?? L("Processor use is very high (%@). Review busy apps below or in Mac Health.", HealthFormat.percent(cpu?.usageFraction ?? 0))
            if let indexer = indexers.first {
                detail += " " + L("macOS background task \"%@\" is currently using %@ CPU.", indexer.displayName, indexer.cpuText)
            }
            checks.append(OptimizeCheck(id: "cpu_thermal", title: L("CPU & thermal"), value: value, detail: detail, status: .critical, route: .healthCPU))
        } else if thermal == .serious || (cpu?.warmedUp == true && (cpu?.usagePercent ?? 0) >= 75) || ((cpu?.coreCount ?? 0) > 0 && (cpu?.load1 ?? 0) > Double(cpu?.coreCount ?? 1) * 1.5) {
            let value = thermal == .serious ? L("Warm · throttling") : (cpu?.warmedUp == true ? HealthFormat.percent(cpu?.usageFraction ?? 0) : L("Busy"))
            var detail = thermalNote ?? L("Processor load is elevated. Quitting busy background apps frees CPU time.")
            if let indexer = indexers.first {
                detail += " " + L("macOS background task \"%@\" is temporarily busy (%@ CPU).", indexer.displayName, indexer.cpuText)
            }
            checks.append(OptimizeCheck(id: "cpu_thermal", title: L("CPU & thermal"), value: value, detail: detail, status: .attention, route: .healthCPU))
        } else {
            let value = cpu?.warmedUp == true ? HealthFormat.percent(cpu?.usageFraction ?? 0) : L("Calm")
            var detail = thermalNote ?? L("Processor load and thermal state are normal.")
            if let indexer = indexers.first {
                detail = L("macOS background task \"%@\" is running (%@ CPU); this usually settles on its own.", indexer.displayName, indexer.cpuText)
            }
            checks.append(OptimizeCheck(id: "cpu_thermal", title: L("CPU & thermal"), value: value, detail: detail, status: .good, route: .healthCPU))
        }

        // 3. Low Power Mode (laptop throttling)
        if input.isLowPowerMode {
            checks.append(OptimizeCheck(
                id: "low_power_mode",
                title: L("Low Power Mode"),
                value: L("On"),
                detail: L("Low Power Mode reduces CPU and GPU speeds to save battery. Turn it off in Battery Settings when you want full speed."),
                status: .attention,
                route: .batterySettings
            ))
        } else {
            checks.append(OptimizeCheck(
                id: "low_power_mode",
                title: L("Low Power Mode"),
                value: L("Off"),
                detail: L("Full processor performance is available; Low Power Mode is not throttling this Mac."),
                status: .good,
                route: .batterySettings
            ))
        }

        // 4. Disk headroom & APFS snapshots
        if let root = input.health?.rootVolume ?? FileSafety.rootVolume().map({
            VolumeHealth(
                id: $0.id, name: $0.name, mountPath: $0.url.path, device: "",
                totalBytes: $0.total, availableBytes: $0.available,
                freeNowBytes: $0.freeNow > 0 ? $0.freeNow : nil,
                isInternal: !$0.isExternal, isRemovable: $0.isRemovable, isEjectable: false,
                isReadOnly: false, filesystem: "APFS", driveID: nil, smartStatus: nil, isSystemVolume: true
            )
        }), root.totalBytes > 0 {
            let freeFraction = Double(root.availableBytes) / Double(root.totalBytes)
            let freeText = Fmt.bytes(root.availableBytes)
            let purgeableNote = root.purgeableBytes >= 500_000_000
                ? " " + L("Includes %@ of macOS purgeable space.", Fmt.bytes(root.purgeableBytes))
                : ""
            let snapshotNote: String
            if let count = input.localSnapshotCount, count > 0 {
                snapshotNote = " " + (count == 1
                    ? L("1 local Time Machine snapshot is stored; macOS purges snapshots automatically when space runs low.")
                    : L("%d local Time Machine snapshots are stored; macOS purges snapshots automatically when space runs low.", count))
            } else {
                snapshotNote = ""
            }
            let status: OptimizeStatus
            let detail: String
            if root.availableBytes < lowDiskCriticalBytes || freeFraction < lowDiskCriticalFraction {
                status = .critical
                detail = L("Only %@ is free on %@. Very low free space slows macOS swap and SSD writes. Clear caches or large files soon.", freeText, root.name) + purgeableNote + snapshotNote
            } else if root.availableBytes < lowDiskAttentionBytes || freeFraction < lowDiskAttentionFraction {
                status = .attention
                detail = L("%@ is free on %@ (%@). Keeping at least 15%% free helps APFS and virtual memory stay fast.", freeText, root.name, HealthFormat.percent(freeFraction)) + purgeableNote + snapshotNote
            } else {
                status = .good
                detail = L("%@ is free on %@ (%@) — plenty of headroom for macOS swap and caching.", freeText, root.name, HealthFormat.percent(freeFraction)) + purgeableNote + snapshotNote
            }
            checks.append(OptimizeCheck(
                id: "disk_headroom",
                title: L("Disk headroom"),
                value: "\(freeText) \(L("free"))",
                detail: detail,
                status: status,
                route: .diskCleanup
            ))
        }

        // 5. Startup load & broken startup definitions
        if input.invalidAgents > 0 {
            checks.append(OptimizeCheck(
                id: "startup_load",
                title: L("Startup & background load"),
                value: L("%d active · %d broken", input.enabledUserAgents, input.invalidAgents),
                detail: L("Broken startup agents point to missing programs and can cause repeated background launch attempts. Move them to the Trash below."),
                status: .attention,
                route: .loginItems
            ))
        } else if input.enabledUserAgents >= startupAgentAttentionCount {
            checks.append(OptimizeCheck(
                id: "startup_load",
                title: L("Startup & background load"),
                value: L("%d active agents", input.enabledUserAgents),
                detail: L("%d personal LaunchAgents start automatically at login. Disabling ones you do not need speeds up login and saves memory.", input.enabledUserAgents),
                status: .attention,
                route: .loginItems
            ))
        } else {
            checks.append(OptimizeCheck(
                id: "startup_load",
                title: L("Startup & background load"),
                value: input.enabledUserAgents == 0 ? L("None active") : L("%d active", input.enabledUserAgents),
                detail: L("Personal LaunchAgents look light. System-managed login items can also be reviewed in System Settings."),
                status: .good,
                route: .loginItemsSettings
            ))
        }

        // 6. Caches, logs & Trash
        let totalClutter = input.reclaimableBytes
        let trashNote = input.trashBytes > 0
            ? " " + L("Your Trash also holds %@ (emptied separately in Disk Cleanup).", Fmt.bytes(input.trashBytes))
            : ""
        if totalClutter >= reclaimableAttentionBytes || input.trashBytes >= trashAttentionBytes {
            checks.append(OptimizeCheck(
                id: "caches_trash",
                title: L("Caches & temporary files"),
                value: Fmt.bytes(totalClutter),
                detail: L("Safe caches, old logs and temporary files can be moved to the Trash below to free space.") + trashNote,
                status: .attention,
                route: .diskCleanup
            ))
        } else {
            checks.append(OptimizeCheck(
                id: "caches_trash",
                title: L("Caches & temporary files"),
                value: Fmt.bytes(totalClutter),
                detail: L("User caches and temporary files are modest right now.") + trashNote,
                status: .good,
                route: .diskCleanup
            ))
        }

        // 7. Running & heavy apps
        let apps = input.heavyApps
        let stalled = apps.filter(\.stillLaunching)
        let heavyBackground = apps.filter { !$0.isFrontmost && isHeavyApp($0) }
        let backgroundMem = apps.filter { !$0.isFrontmost }.reduce(UInt64(0)) { $0 + $1.memoryBytes }
        let totalMem = input.health?.memory.totalBytes ?? 0
        let pressureElevated = input.health?.memory.pressure == .warning || input.health?.memory.pressure == .critical
        if !stalled.isEmpty {
            checks.append(OptimizeCheck(
                id: "running_apps",
                title: L("Running apps"),
                value: stalled.count == 1 ? L("1 stuck launching") : L("%d stuck launching", stalled.count),
                detail: L("An app has taken a long time to finish launching. Review it below or in Mac Health."),
                status: .attention,
                route: .healthCPU
            ))
        } else if heavyBackground.count >= 3 || (pressureElevated && backgroundMem > 0 && totalMem > 0 && Double(backgroundMem) / Double(totalMem) >= 0.35) {
            checks.append(OptimizeCheck(
                id: "running_apps",
                title: L("Running apps"),
                value: L("%d heavy in background", heavyBackground.count),
                detail: L("Background apps currently hold %@ of memory. Quitting ones you are not using below frees resources right away.", Fmt.bytes(Int64(backgroundMem))),
                status: .attention,
                route: .activityMonitor
            ))
        } else {
            checks.append(OptimizeCheck(
                id: "running_apps",
                title: L("Running apps"),
                value: apps.isEmpty ? L("None") : L("%d running", apps.count),
                detail: apps.isEmpty
                    ? L("No other user apps are running right now.")
                    : L("Background apps use %@ of memory. You can still quit unused apps below anytime.", Fmt.bytes(Int64(backgroundMem))),
                status: .good,
                route: .activityMonitor
            ))
        }

        // 8. System uptime (honest restart advice)
        let uptimeDays = Int(input.uptime / 86_400)
        if uptimeDays >= longUptimeDays {
            checks.append(OptimizeCheck(
                id: "uptime",
                title: L("Restart freshness"),
                value: L("%d days", uptimeDays),
                detail: L("This Mac has run for %d days without a restart. A restart cleanly resets system daemons, WindowServer memory and temporary kernel caches.", uptimeDays),
                status: .attention,
                route: nil
            ))
        } else {
            checks.append(OptimizeCheck(
                id: "uptime",
                title: L("Restart freshness"),
                value: HealthFormat.uptime(input.uptime),
                detail: L("Recent uptime looks healthy. No restart is needed for routine performance."),
                status: .good,
                route: nil
            ))
        }

        return checks
    }

    // MARK: - Safe user-level maintenance commands

    static func runSystemTask(_ kind: SystemRefreshTaskKind) -> (Bool, String) {
        switch kind {
        case .quickLookCache:
            let result = Shell.run(FsTool.qlmanagePath, ["-r", "cache"], timeout: 15)
            if result.succeeded {
                return (true, L("Quick Look thumbnail cache was reset."))
            }
            return (false, result.combined.isEmpty ? L("Could not reset the Quick Look cache.") : result.combined)
        case .directoryServiceCache:
            let result = Shell.run(FsTool.dscacheutilPath, ["-flushcache"], timeout: 10)
            if result.succeeded {
                return (true, L("User Directory Service cache was flushed."))
            }
            return (false, result.combined.isEmpty ? L("Could not flush the Directory Service cache.") : result.combined)
        case .launchServicesUser:
            let result = Shell.run(FsTool.lsregisterPath, ["-r", "-domain", "user"], timeout: 30)
            if result.succeeded {
                return (true, L("User Launch Services database was rebuilt."))
            }
            return (false, result.combined.isEmpty ? L("Could not rebuild the Launch Services database.") : result.combined)
        case .userFontCache:
            let result = Shell.run(FsTool.atsutilPath, ["databases", "-removeUser"], timeout: 15)
            if result.succeeded {
                return (true, L("User font cache was reset."))
            }
            return (false, result.combined.isEmpty ? L("Could not reset the user font cache.") : result.combined)
        }
    }
}
