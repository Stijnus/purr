import Foundation

// MARK: - CLI & terminal tool models

enum CLIToolSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case standalone
    case npm
    case pnpm
    case uv
    case pipx

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standalone: return L("Standalone CLI")
        case .npm: return L("npm (global)")
        case .pnpm: return L("pnpm (global)")
        case .uv: return L("uv tool")
        case .pipx: return L("pipx")
        }
    }

    var shortTitle: String {
        switch self {
        case .standalone: return L("CLI")
        case .npm: return "npm"
        case .pnpm: return "pnpm"
        case .uv: return "uv"
        case .pipx: return "pipx"
        }
    }

    var symbol: String {
        switch self {
        case .standalone: return "terminal.fill"
        case .npm: return "shippingbox.fill"
        case .pnpm: return "cube.box.fill"
        case .uv: return "bolt.fill"
        case .pipx: return "cube.fill"
        }
    }

    var sortRank: Int {
        switch self {
        case .standalone: return 0
        case .npm: return 1
        case .pnpm: return 2
        case .uv: return 3
        case .pipx: return 4
        }
    }
}

struct CLIToolRecord: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(source.rawValue):\(identifier)" }
    /// Package name (for npm/pnpm/uv/pipx) or binary name (for standalone).
    var identifier: String
    /// Friendly name shown in the list.
    var name: String
    var source: CLIToolSource
    var currentVersion: String
    var latestVersion: String?
    var executablePath: String
    var description: String?
    var isOutdated: Bool
    var homepageURL: URL?
    /// Executable path used to run the update (e.g. `/Users/.../.local/bin/claude` or `/opt/homebrew/bin/npm`).
    var updateExecutable: String?
    /// Exact argument list passed to `updateExecutable` without a shell.
    var updateArguments: [String]
    /// Human-readable command shown in UI / copyable to clipboard.
    var updateCommand: String
    /// Optional uninstall executable & args (for package-manager tools).
    var uninstallExecutable: String? = nil
    var uninstallArguments: [String] = []
    var uninstallCommand: String? = nil

    var canUpdate: Bool {
        updateExecutable != nil && !updateArguments.isEmpty
    }

    var canUninstall: Bool {
        uninstallExecutable != nil && !uninstallArguments.isEmpty
    }

    var versionDisplay: String {
        if isOutdated, let latest = latestVersion, !latest.isEmpty, latest != currentVersion {
            return "\(currentVersion) → \(latest)"
        }
        return currentVersion
    }

    /// Standalone tools often only know whether an update exists when their
    /// own `update` command runs (no cheap offline outdated endpoint).
    var checksOnlineOnUpdate: Bool {
        source == .standalone && !isOutdated && latestVersion == nil
    }

    func matchesSearch(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return name.localizedCaseInsensitiveContains(q)
            || identifier.localizedCaseInsensitiveContains(q)
            || source.title.localizedCaseInsensitiveContains(q)
            || currentVersion.localizedCaseInsensitiveContains(q)
            || (latestVersion?.localizedCaseInsensitiveContains(q) ?? false)
            || executablePath.localizedCaseInsensitiveContains(q)
            || (description?.localizedCaseInsensitiveContains(q) ?? false)
    }
}

struct CLIToolsSnapshot: Codable, Sendable {
    var tools: [CLIToolRecord]
    var detectedManagers: [CLIToolSource]
    var scannedAt: Date

    var standaloneTools: [CLIToolRecord] {
        tools.filter { $0.source == .standalone }
    }

    var outdatedTools: [CLIToolRecord] {
        tools.filter { $0.isOutdated }
    }

    var managedTools: [CLIToolRecord] {
        tools.filter { $0.source != .standalone }
    }
}

enum CLIToolFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case outdated
    case standalone
    case npm
    case pnpm
    case uv
    case pipx

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("All")
        case .outdated: return L("Updates")
        case .standalone: return L("Standalone CLI")
        case .npm: return "npm"
        case .pnpm: return "pnpm"
        case .uv: return "uv"
        case .pipx: return "pipx"
        }
    }
}

enum CLIPendingAction: Identifiable, Sendable {
    case updateTools([CLIToolRecord])
    case uninstallTool(CLIToolRecord)

    var id: String {
        switch self {
        case .updateTools(let tools):
            return "cli-update-\(tools.map(\.id).joined(separator: ","))"
        case .uninstallTool(let tool):
            return "cli-uninstall-\(tool.id)"
        }
    }

    var title: String {
        switch self {
        case .updateTools(let tools):
            return tools.count == 1
                ? L("Update %@?", tools[0].name)
                : L("Update %d CLI tools?", tools.count)
        case .uninstallTool(let tool):
            return L("Uninstall %@?", tool.name)
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .updateTools(let tools):
            return tools.count == 1 ? L("Update") : L("Update All")
        case .uninstallTool:
            return L("Uninstall")
        }
    }

    var isDestructive: Bool {
        if case .uninstallTool = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .updateTools(let tools):
            if tools.count == 1 {
                return L("Purr will run `%@` directly without a shell.", tools[0].updateCommand)
            }
            let preview = tools.prefix(5).map(\.name).joined(separator: ", ")
            let suffix = tools.count > 5 ? " (+\(tools.count - 5))" : ""
            return L("Purr will update %d CLI tools: %@%@.", tools.count, preview, suffix)
        case .uninstallTool(let tool):
            return L("Purr will run `%@`.", tool.uninstallCommand ?? tool.identifier)
        }
    }
}
