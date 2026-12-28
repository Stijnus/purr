import Foundation

// MARK: - Homebrew package model

enum HomebrewPackageKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case formula
    case cask

    var id: String { rawValue }

    var title: String {
        switch self {
        case .formula: return L("Formula (CLI)")
        case .cask: return L("Cask (App)")
        }
    }

    var shortTitle: String {
        switch self {
        case .formula: return L("CLI")
        case .cask: return L("Cask")
        }
    }

    var pluralTitle: String {
        switch self {
        case .formula: return L("Formulae")
        case .cask: return L("Casks")
        }
    }

    var symbol: String {
        switch self {
        case .formula: return "terminal.fill"
        case .cask: return "shippingbox.fill"
        }
    }

    var brewFlag: String {
        switch self {
        case .formula: return "--formula"
        case .cask: return "--cask"
        }
    }
}

struct HomebrewPackage: Identifiable, Hashable, Codable, Sendable {
    var id: String { "\(kind.rawValue):\(name)" }
    var name: String
    var fullName: String
    var displayName: String?
    var kind: HomebrewPackageKind
    var desc: String?
    var homepage: URL?
    var tap: String?
    var installedVersion: String?
    var latestVersion: String?
    var isInstalled: Bool
    var isOutdated: Bool
    var isPinned: Bool = false
    var isDeprecated: Bool = false
    var isDisabled: Bool = false
    var installedOnRequest: Bool = true
    var autoUpdates: Bool = false
    var caveats: String? = nil
    var dependencies: [String] = []
    var installedAt: Date? = nil

    var title: String {
        if let displayName, !displayName.isEmpty { return displayName }
        return name
    }

    var versionDisplay: String {
        if isOutdated, let installed = installedVersion, !installed.isEmpty,
           let latest = latestVersion, !latest.isEmpty, installed != latest {
            return "\(installed) → \(latest)"
        }
        return installedVersion ?? latestVersion ?? "—"
    }

    var brewPageURL: URL? {
        let segment = kind == .formula ? "formula" : "cask"
        return URL(string: "https://formulae.brew.sh/\(segment)/\(name)")
    }

    var installCommand: String {
        kind == .cask ? "brew install --cask \(name)" : "brew install \(name)"
    }

    var upgradeCommand: String {
        kind == .cask ? "brew upgrade --cask \(name)" : "brew upgrade \(name)"
    }

    var uninstallCommand: String {
        kind == .cask ? "brew uninstall --cask \(name)" : "brew uninstall \(name)"
    }

    var reinstallCommand: String {
        kind == .cask ? "brew reinstall --cask \(name)" : "brew reinstall \(name)"
    }

    func matchesSearch(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return name.localizedCaseInsensitiveContains(q)
            || fullName.localizedCaseInsensitiveContains(q)
            || (displayName?.localizedCaseInsensitiveContains(q) ?? false)
            || (desc?.localizedCaseInsensitiveContains(q) ?? false)
            || (tap?.localizedCaseInsensitiveContains(q) ?? false)
            || (installedVersion?.localizedCaseInsensitiveContains(q) ?? false)
            || (latestVersion?.localizedCaseInsensitiveContains(q) ?? false)
            || kind.title.localizedCaseInsensitiveContains(q)
    }
}

struct HomebrewSnapshot: Codable, Sendable {
    var brewPath: String
    var brewVersion: String
    var brewPrefix: String
    var packages: [HomebrewPackage]
    var scannedAt: Date

    var formulae: [HomebrewPackage] {
        packages.filter { $0.kind == .formula }
    }

    var casks: [HomebrewPackage] {
        packages.filter { $0.kind == .cask }
    }

    var outdated: [HomebrewPackage] {
        packages.filter { $0.isOutdated && !$0.isPinned }
    }

    var pinned: [HomebrewPackage] {
        packages.filter { $0.isPinned }
    }
}

enum HomebrewSubTab: String, CaseIterable, Identifiable, Sendable {
    case updates
    case installed
    case install

    var id: String { rawValue }

    var title: String {
        switch self {
        case .updates: return L("Updates")
        case .installed: return L("Installed")
        case .install: return L("Install")
        }
    }

    var symbol: String {
        switch self {
        case .updates: return "arrow.down.circle"
        case .installed: return "tray.full"
        case .install: return "plus.circle"
        }
    }
}

enum HomebrewInstalledFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case formulae
    case casks
    case topLevel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("All")
        case .formulae: return L("Formulae (CLI)")
        case .casks: return L("Casks (Apps)")
        case .topLevel: return L("Explicitly Installed")
        }
    }
}

enum HomebrewSearchScope: String, CaseIterable, Identifiable, Sendable {
    case all
    case formulae
    case casks

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("All")
        case .formulae: return L("Formulae (CLI)")
        case .casks: return L("Casks (Apps)")
        }
    }
}

enum HomebrewPendingAction: Identifiable, Sendable {
    case updateHomebrew
    case upgradeAll(outdatedCount: Int)
    case upgradePackages([HomebrewPackage])
    case installPackage(HomebrewPackage)
    case reinstallPackage(HomebrewPackage)
    case uninstallPackage(HomebrewPackage)
    case cleanup
    case autoremove

    var id: String {
        switch self {
        case .updateHomebrew: return "update-homebrew"
        case .upgradeAll(let count): return "upgrade-all-\(count)"
        case .upgradePackages(let pkgs): return "upgrade-\(pkgs.map(\.id).joined(separator: ","))"
        case .installPackage(let pkg): return "install-\(pkg.id)"
        case .reinstallPackage(let pkg): return "reinstall-\(pkg.id)"
        case .uninstallPackage(let pkg): return "uninstall-\(pkg.id)"
        case .cleanup: return "cleanup"
        case .autoremove: return "autoremove"
        }
    }

    var title: String {
        switch self {
        case .updateHomebrew:
            return L("Update Homebrew?")
        case .upgradeAll:
            return L("Upgrade all Homebrew packages?")
        case .upgradePackages(let pkgs):
            return pkgs.count == 1
                ? L("Upgrade %@?", pkgs[0].title)
                : L("Upgrade %d Homebrew packages?", pkgs.count)
        case .installPackage(let pkg):
            return L("Install %@?", pkg.title)
        case .reinstallPackage(let pkg):
            return L("Reinstall %@?", pkg.title)
        case .uninstallPackage(let pkg):
            return L("Uninstall %@?", pkg.title)
        case .cleanup:
            return L("Clean up Homebrew cache?")
        case .autoremove:
            return L("Remove unused dependencies?")
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .updateHomebrew: return L("Update Homebrew")
        case .upgradeAll: return L("Upgrade All")
        case .upgradePackages: return L("Upgrade")
        case .installPackage: return L("Install")
        case .reinstallPackage: return L("Reinstall")
        case .uninstallPackage: return L("Uninstall")
        case .cleanup: return L("Clean Up")
        case .autoremove: return L("Remove Unused")
        }
    }

    var isDestructive: Bool {
        if case .uninstallPackage = self { return true }
        return false
    }

    var message: String {
        switch self {
        case .updateHomebrew:
            return L("Purr will run `brew update` to update Homebrew itself and refresh all formulae and cask definitions.")
        case .upgradeAll(let count):
            return L("Purr will run `brew upgrade` to update %d outdated packages. Quit any running cask apps first if prompted by Homebrew.", count)
        case .upgradePackages(let pkgs):
            let names = pkgs.map(\.name).joined(separator: ", ")
            return L("Purr will upgrade %@ with Homebrew. Quit any running app first if prompted.", names)
        case .installPackage(let pkg):
            return L("Purr will run `%@`.", pkg.installCommand)
        case .reinstallPackage(let pkg):
            return L("Purr will run `%@`.", pkg.reinstallCommand)
        case .uninstallPackage(let pkg):
            return L("Purr will run `%@`. Other packages that depend on it may be affected.", pkg.uninstallCommand)
        case .cleanup:
            return L("Purr will run `brew cleanup` to remove stale lock files, outdated downloads, and old formula versions.")
        case .autoremove:
            return L("Purr will run `brew autoremove` to uninstall formulae that were only installed as dependencies and are no longer needed.")
        }
    }
}

struct HomebrewDiagnosticsReport: Identifiable, Sendable {
    var id = UUID()
    var title: String
    var succeeded: Bool
    var output: String
    var ranAt: Date = Date()
}

/// Curated list of popular Homebrew CLI tools and casks shown on the Install
/// tab before the user types a search query.
enum HomebrewFeaturedCatalog {
    static let packages: [HomebrewPackage] = [
        HomebrewPackage(name: "git", fullName: "git", displayName: "Git", kind: .formula, desc: "Distributed revision control system", homepage: URL(string: "https://git-scm.com"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "gh", fullName: "gh", displayName: "GitHub CLI", kind: .formula, desc: "GitHub command-line tool", homepage: URL(string: "https://cli.github.com/"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "node", fullName: "node", displayName: "Node.js", kind: .formula, desc: "Open-source, cross-platform JavaScript runtime environment", homepage: URL(string: "https://nodejs.org/"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "python", fullName: "python@3.13", displayName: "Python", kind: .formula, desc: "Interpreted, interactive, object-oriented programming language", homepage: URL(string: "https://www.python.org/"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "jq", fullName: "jq", displayName: "jq", kind: .formula, desc: "Lightweight and flexible command-line JSON processor", homepage: URL(string: "https://jqlang.github.io/jq/"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "ripgrep", fullName: "ripgrep", displayName: "ripgrep (rg)", kind: .formula, desc: "Search tool like grep and The Silver Searcher", homepage: URL(string: "https://github.com/BurntSushi/ripgrep"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "fzf", fullName: "fzf", displayName: "fzf", kind: .formula, desc: "Command-line fuzzy finder written in Go", homepage: URL(string: "https://github.com/junegunn/fzf"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "ffmpeg", fullName: "ffmpeg", displayName: "FFmpeg", kind: .formula, desc: "Play, record, convert, and stream audio and video", homepage: URL(string: "https://ffmpeg.org/"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "wget", fullName: "wget", displayName: "wget", kind: .formula, desc: "Internet file retriever", homepage: URL(string: "https://www.gnu.org/software/wget/"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "bat", fullName: "bat", displayName: "bat", kind: .formula, desc: "Clone of cat(1) with syntax highlighting and Git integration", homepage: URL(string: "https://github.com/sharkdp/bat"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "htop", fullName: "htop", displayName: "htop", kind: .formula, desc: "Improved top (interactive process viewer)", homepage: URL(string: "https://htop.dev/"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "uv", fullName: "uv", displayName: "uv", kind: .formula, desc: "Extremely fast Python package installer and resolver", homepage: URL(string: "https://docs.astral.sh/uv/"), tap: "homebrew/core", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "visual-studio-code", fullName: "visual-studio-code", displayName: "Visual Studio Code", kind: .cask, desc: "Open-source code editor", homepage: URL(string: "https://code.visualstudio.com/"), tap: "homebrew/cask", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "iterm2", fullName: "iterm2", displayName: "iTerm2", kind: .cask, desc: "Terminal emulator as alternative to Apple's Terminal app", homepage: URL(string: "https://iterm2.com/"), tap: "homebrew/cask", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "raycast", fullName: "raycast", displayName: "Raycast", kind: .cask, desc: "Control your tools with a few keystrokes", homepage: URL(string: "https://raycast.com/"), tap: "homebrew/cask", isInstalled: false, isOutdated: false),
        HomebrewPackage(name: "ghostty", fullName: "ghostty", displayName: "Ghostty", kind: .cask, desc: "Terminal emulator that uses platform-native UI and GPU acceleration", homepage: URL(string: "https://ghostty.org/"), tap: "homebrew/cask", isInstalled: false, isOutdated: false),
    ]
}
