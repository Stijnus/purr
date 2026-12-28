import Foundation

/// Interfaces with the local Homebrew CLI (`brew`) to inspect installed
/// formulae and casks, check for updates, search the catalog, and execute
/// package operations without a shell.
enum HomebrewScanner {
    struct OutdatedInfo: Sendable, Equatable {
        var name: String
        var kind: HomebrewPackageKind
        var installedVersions: [String]
        var currentVersion: String
        var pinned: Bool
    }

    static let installCommand = "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""

    /// Returns the brew executable path, respecting test isolation (`PURR_HOME`).
    static func resolvedBrewPath() -> String? {
        if ProcessInfo.processInfo.environment["PURR_HOME"] != nil,
           ProcessInfo.processInfo.environment["PURR_BREW_PATH"] == nil {
            return nil
        }
        return FsTool.brewPath
    }

    /// Validates that a package token/name is safe to pass as a positional argument to `brew`.
    static func isValidPackageToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 160, !trimmed.hasPrefix("-") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "@._+-/"))
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    static let brewEnv: [String: String] = ["HOMEBREW_NO_ENV_HINTS": "1"]

    /// Strips any leading non-JSON banner lines (e.g. Homebrew API download notices)
    /// so `JSONSerialization` can parse `brew ... --json=v2` reliably.
    static func extractJSONObject(from data: Data) -> Data {
        if (try? JSONSerialization.jsonObject(with: data)) != nil {
            return data
        }
        guard let brace = data.firstIndex(of: UInt8(ascii: "{")) else {
            return data
        }
        return data[brace...]
    }

    /// Detects whether `brew upgrade` exited 0 while actually skipping a package
    /// (e.g. "already installed" or "Not upgrading").
    static func upgradeOutputSkipped(_ run: ProcessResult) -> Bool {
        let lower = run.combined.lowercased()
        return lower.contains("not upgrading") || lower.contains("already installed")
    }

    /// Produces a readable, non-mangled error summary for Homebrew failures by
    /// prioritizing `Error:` and `curl:` root-cause lines instead of cutting
    /// off mid-URL at 240 characters.
    static func summarizeOutput(_ run: ProcessResult, fallback: String) -> String {
        let text = (run.succeeded ? run.stdout : run.combined)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return fallback }

        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        if run.succeeded {
            return String(lines.suffix(4).joined(separator: "\n").prefix(500))
        }

        let important = lines.filter { line in
            let lower = line.lowercased()
            return lower.hasPrefix("error:")
                || lower.hasPrefix("warning:")
                || lower.hasPrefix("curl:")
                || lower.contains("ssl:")
                || lower.contains("certificate")
                || lower.contains("permission denied")
                || lower.contains("not found")
                || lower.contains("404")
                || lower.contains("403")
                || lower.contains("timed out")
                || lower.contains("quit")
                || lower.contains("running")
        }
        let chosen = important.isEmpty ? Array(lines.suffix(6)) : Array(important.prefix(6))
        let joined = chosen.joined(separator: "\n")
        return joined.count > 700 ? String(joined.prefix(700)) + "…" : joined
    }

    // MARK: - Scan installed & outdated

    static func scan(
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> HomebrewSnapshot? {
        guard let brew = resolvedBrewPath(), !cancelled() else { return nil }

        progress(ScanProgress(fraction: 0.1, message: L("Reading Homebrew CLI version…")))
        let versionRun = Shell.run(brew, ["--version"], timeout: 10, extraEnvironment: brewEnv, cancelled: cancelled)
        let brewVersion = parseBrewVersion(versionRun.stdout)
        let prefixRun = Shell.run(brew, ["--prefix"], timeout: 10, extraEnvironment: brewEnv, cancelled: cancelled)
        let brewPrefix = prefixRun.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty ? URL(fileURLWithPath: brew).deletingLastPathComponent().deletingLastPathComponent().path
                     : prefixRun.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        if cancelled() { return nil }

        progress(ScanProgress(fraction: 0.35, message: L("Reading installed Homebrew packages…")))
        let infoRun = Shell.run(brew, ["info", "--installed", "--json=v2"], timeout: 45, extraEnvironment: brewEnv, cancelled: cancelled)
        if cancelled() { return nil }

        var packages: [HomebrewPackage] = []
        if infoRun.succeeded, let data = infoRun.stdout.data(using: .utf8) {
            packages = parseInstalledInfoJSON(data)
        }

        progress(ScanProgress(fraction: 0.72, message: L("Checking outdated Homebrew packages…")))
        let outdatedRun = Shell.run(brew, ["outdated", "--greedy", "--json=v2"], timeout: 35, extraEnvironment: brewEnv, cancelled: cancelled)
        if cancelled() { return nil }

        if outdatedRun.succeeded, let data = outdatedRun.stdout.data(using: .utf8) {
            let outdatedMap = parseOutdatedJSON(data)
            packages = mergeOutdated(packages: packages, outdated: outdatedMap)
        }

        packages.sort { lhs, rhs in
            if lhs.isOutdated != rhs.isOutdated { return lhs.isOutdated && !rhs.isOutdated }
            if lhs.kind != rhs.kind { return lhs.kind == .formula }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        progress(ScanProgress(fraction: 1.0, message: L("Homebrew scan complete")))
        return HomebrewSnapshot(
            brewPath: brew,
            brewVersion: brewVersion,
            brewPrefix: brewPrefix,
            packages: packages,
            scannedAt: Date()
        )
    }

    // MARK: - Search catalog

    static func search(
        query: String,
        scope: HomebrewSearchScope,
        installedByID: [String: HomebrewPackage],
        cancelled: @escaping @Sendable () -> Bool
    ) -> [HomebrewPackage] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let brew = resolvedBrewPath(), !cancelled() else { return [] }
        guard !trimmed.hasPrefix("-") else { return [] }

        var formulaNames: [String] = []
        var caskNames: [String] = []

        if scope == .all || scope == .formulae {
            let run = Shell.run(brew, ["search", "--formula", trimmed], timeout: 20, cancelled: cancelled)
            if run.succeeded {
                formulaNames = parseSearchOutput(run.stdout)
            }
        }
        if cancelled() { return [] }

        if scope == .all || scope == .casks {
            let run = Shell.run(brew, ["search", "--cask", trimmed], timeout: 20, cancelled: cancelled)
            if run.succeeded {
                caskNames = parseSearchOutput(run.stdout)
            }
        }
        if cancelled() { return [] }

        // Prioritize exact matches first, then prefix matches, then alphabetical.
        let lowerQuery = trimmed.lowercased()
        let sortNames: ([String]) -> [String] = { names in
            names.sorted { a, b in
                let la = a.lowercased()
                let lb = b.lowercased()
                let aExact = la == lowerQuery
                let bExact = lb == lowerQuery
                if aExact != bExact { return aExact }
                let aPrefix = la.hasPrefix(lowerQuery)
                let bPrefix = lb.hasPrefix(lowerQuery)
                if aPrefix != bPrefix { return aPrefix }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
        }

        let topFormulae = Array(sortNames(formulaNames).prefix(20))
        let topCasks = Array(sortNames(caskNames).prefix(20))

        var enriched: [HomebrewPackage] = []

        if !topFormulae.isEmpty && !cancelled() {
            let run = Shell.run(brew, ["info", "--json=v2", "--formula"] + topFormulae, timeout: 25, cancelled: cancelled)
            if run.succeeded, let data = run.stdout.data(using: .utf8) {
                let parsed = parseCatalogInfoJSON(data, installedByID: installedByID)
                enriched.append(contentsOf: parsed)
            } else {
                for name in topFormulae {
                    let key = "formula:\(name)"
                    enriched.append(installedByID[key] ?? HomebrewPackage(
                        name: name, fullName: name, kind: .formula, isInstalled: false, isOutdated: false
                    ))
                }
            }
        }

        if !topCasks.isEmpty && !cancelled() {
            let run = Shell.run(brew, ["info", "--json=v2", "--cask"] + topCasks, timeout: 25, cancelled: cancelled)
            if run.succeeded, let data = run.stdout.data(using: .utf8) {
                let parsed = parseCatalogInfoJSON(data, installedByID: installedByID)
                enriched.append(contentsOf: parsed)
            } else {
                for name in topCasks {
                    let key = "cask:\(name)"
                    enriched.append(installedByID[key] ?? HomebrewPackage(
                        name: name, fullName: name, kind: .cask, isInstalled: false, isOutdated: false
                    ))
                }
            }
        }

        // Keep exact matches at the top of combined results.
        enriched.sort { a, b in
            let la = a.name.lowercased()
            let lb = b.name.lowercased()
            let aExact = la == lowerQuery
            let bExact = lb == lowerQuery
            if aExact != bExact { return aExact }
            let aPrefix = la.hasPrefix(lowerQuery)
            let bPrefix = lb.hasPrefix(lowerQuery)
            if aPrefix != bPrefix { return aPrefix }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        return enriched
    }

    // MARK: - CLI Operations

    static func runBrewUpdate(brew: String) -> ProcessResult {
        Shell.run(brew, ["update"], timeout: 120, extraEnvironment: brewEnv)
    }

    static func runBrewUpgradeAll(brew: String, kind: HomebrewPackageKind? = nil) -> ProcessResult {
        var args = ["upgrade"]
        if let kind { args.append(kind.brewFlag) }
        return Shell.run(brew, args, timeout: 600, extraEnvironment: brewEnv)
    }

    static func runBrewUpgrade(brew: String, package: HomebrewPackage) -> ProcessResult {
        guard isValidPackageToken(package.name) else {
            return ProcessResult(status: -1, stdout: "", stderr: L("Invalid package name."), timedOut: false)
        }
        return Shell.run(brew, ["upgrade", package.kind.brewFlag, package.name], timeout: 360, extraEnvironment: brewEnv)
    }

    static func runBrewInstall(brew: String, package: HomebrewPackage) -> ProcessResult {
        guard isValidPackageToken(package.name) else {
            return ProcessResult(status: -1, stdout: "", stderr: L("Invalid package name."), timedOut: false)
        }
        return Shell.run(brew, ["install", package.kind.brewFlag, package.name], timeout: 360, extraEnvironment: brewEnv)
    }

    static func runBrewReinstall(brew: String, package: HomebrewPackage) -> ProcessResult {
        guard isValidPackageToken(package.name) else {
            return ProcessResult(status: -1, stdout: "", stderr: L("Invalid package name."), timedOut: false)
        }
        return Shell.run(brew, ["reinstall", package.kind.brewFlag, package.name], timeout: 360, extraEnvironment: brewEnv)
    }

    static func runBrewUninstall(brew: String, package: HomebrewPackage) -> ProcessResult {
        guard isValidPackageToken(package.name) else {
            return ProcessResult(status: -1, stdout: "", stderr: L("Invalid package name."), timedOut: false)
        }
        return Shell.run(brew, ["uninstall", package.kind.brewFlag, package.name], timeout: 180, extraEnvironment: brewEnv)
    }

    static func runBrewPin(brew: String, name: String, pin: Bool) -> ProcessResult {
        guard isValidPackageToken(name) else {
            return ProcessResult(status: -1, stdout: "", stderr: L("Invalid package name."), timedOut: false)
        }
        return Shell.run(brew, [pin ? "pin" : "unpin", name], timeout: 30, extraEnvironment: brewEnv)
    }

    static func runBrewCleanup(brew: String) -> ProcessResult {
        Shell.run(brew, ["cleanup"], timeout: 180, extraEnvironment: brewEnv)
    }

    static func runBrewAutoremove(brew: String) -> ProcessResult {
        Shell.run(brew, ["autoremove"], timeout: 180, extraEnvironment: brewEnv)
    }

    static func runBrewDoctor(brew: String) -> ProcessResult {
        Shell.run(brew, ["doctor"], timeout: 60, extraEnvironment: brewEnv)
    }

    // MARK: - Pure parsers

    static func parseBrewVersion(_ stdout: String) -> String {
        let firstLine = stdout.components(separatedBy: .newlines).first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if firstLine.hasPrefix("Homebrew ") {
            return String(firstLine.dropFirst("Homebrew ".count))
        }
        return firstLine.isEmpty ? "—" : firstLine
    }

    static func parseSearchOutput(_ stdout: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for rawLine in stdout.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("==>"), !line.hasPrefix("Warning:") else { continue }
            // `brew search` when not a TTY outputs one token per line, occasionally with whitespace.
            for token in line.split(whereSeparator: { $0.isWhitespace }) {
                let name = String(token)
                guard isValidPackageToken(name), seen.insert(name).inserted else { continue }
                result.append(name)
            }
        }
        return result
    }

    /// Parses `brew info --installed --json=v2`.
    static func parseInstalledInfoJSON(_ data: Data) -> [HomebrewPackage] {
        parseInfoJSON(data, assumeInstalled: true, installedByID: [:])
    }

    /// Parses `brew info --json=v2 <names...>` for search / catalog enrichment.
    static func parseCatalogInfoJSON(_ data: Data, installedByID: [String: HomebrewPackage]) -> [HomebrewPackage] {
        parseInfoJSON(data, assumeInstalled: false, installedByID: installedByID)
    }

    private static func parseInfoJSON(
        _ data: Data,
        assumeInstalled: Bool,
        installedByID: [String: HomebrewPackage]
    ) -> [HomebrewPackage] {
        guard let root = try? JSONSerialization.jsonObject(with: extractJSONObject(from: data)) as? [String: Any] else {
            return []
        }
        var out: [HomebrewPackage] = []

        if let formulae = root["formulae"] as? [[String: Any]] {
            for entry in formulae {
                guard let name = entry["name"] as? String, !name.isEmpty else { continue }
                let fullName = (entry["full_name"] as? String) ?? name
                let desc = entry["desc"] as? String
                let homepage = (entry["homepage"] as? String).flatMap(URL.init(string:))
                let tap = entry["tap"] as? String
                let versions = entry["versions"] as? [String: Any]
                let latestVersion = versions?["stable"] as? String
                let installedEntries = entry["installed"] as? [[String: Any]] ?? []
                let lastInstalled = installedEntries.last
                let installedVersion = lastInstalled?["version"] as? String
                let installedOnRequest = (lastInstalled?["installed_on_request"] as? Bool) ?? true
                let installedTime = (lastInstalled?["time"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) }
                let isInstalled = assumeInstalled || !installedEntries.isEmpty || installedByID["formula:\(name)"] != nil
                let isOutdated = (entry["outdated"] as? Bool) ?? installedByID["formula:\(name)"]?.isOutdated ?? false
                let isPinned = (entry["pinned"] as? Bool) ?? false
                let isDeprecated = (entry["deprecated"] as? Bool) ?? false
                let isDisabled = (entry["disabled"] as? Bool) ?? false
                let caveats = (entry["caveats"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let dependencies = entry["dependencies"] as? [String] ?? []

                out.append(HomebrewPackage(
                    name: name,
                    fullName: fullName,
                    displayName: nil,
                    kind: .formula,
                    desc: desc,
                    homepage: homepage,
                    tap: tap,
                    installedVersion: installedVersion ?? installedByID["formula:\(name)"]?.installedVersion,
                    latestVersion: latestVersion,
                    isInstalled: isInstalled,
                    isOutdated: isOutdated,
                    isPinned: isPinned,
                    isDeprecated: isDeprecated,
                    isDisabled: isDisabled,
                    installedOnRequest: installedOnRequest,
                    autoUpdates: false,
                    caveats: caveats?.isEmpty == true ? nil : caveats,
                    dependencies: dependencies,
                    installedAt: installedTime
                ))
            }
        }

        if let casks = root["casks"] as? [[String: Any]] {
            for entry in casks {
                guard let token = entry["token"] as? String, !token.isEmpty else { continue }
                let fullToken = (entry["full_token"] as? String) ?? token
                let names = entry["name"] as? [String] ?? []
                let displayName = names.first
                let desc = entry["desc"] as? String
                let homepage = (entry["homepage"] as? String).flatMap(URL.init(string:))
                let tap = entry["tap"] as? String
                let rawVersion = entry["version"] as? String
                let latestVersion = rawVersion?.split(separator: ",").first.map(String.init) ?? rawVersion
                let rawInstalled = entry["installed"] as? String
                let installedVersion = rawInstalled?.split(separator: ",").first.map(String.init) ?? rawInstalled
                let installedTime = (entry["installed_time"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) }
                let isInstalled = assumeInstalled || (rawInstalled != nil && !rawInstalled!.isEmpty) || installedByID["cask:\(token)"] != nil
                let isOutdated = (entry["outdated"] as? Bool) ?? installedByID["cask:\(token)"]?.isOutdated ?? false
                let isPinned = (entry["pinned"] as? Bool) ?? false
                let isDeprecated = (entry["deprecated"] as? Bool) ?? false
                let isDisabled = (entry["disabled"] as? Bool) ?? false
                let autoUpdates = (entry["auto_updates"] as? Bool) ?? false
                let caveats = (entry["caveats"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

                out.append(HomebrewPackage(
                    name: token,
                    fullName: fullToken,
                    displayName: displayName,
                    kind: .cask,
                    desc: desc,
                    homepage: homepage,
                    tap: tap,
                    installedVersion: installedVersion ?? installedByID["cask:\(token)"]?.installedVersion,
                    latestVersion: latestVersion,
                    isInstalled: isInstalled,
                    isOutdated: isOutdated,
                    isPinned: isPinned,
                    isDeprecated: isDeprecated,
                    isDisabled: isDisabled,
                    installedOnRequest: true,
                    autoUpdates: autoUpdates,
                    caveats: caveats?.isEmpty == true ? nil : caveats,
                    dependencies: [],
                    installedAt: installedTime
                ))
            }
        }

        return out
    }

    /// Parses `brew outdated --greedy --json=v2` for both formulae and casks.
    static func parseOutdatedJSON(_ data: Data) -> [String: OutdatedInfo] {
        guard let root = try? JSONSerialization.jsonObject(with: extractJSONObject(from: data)) as? [String: Any] else {
            return [:]
        }
        var out: [String: OutdatedInfo] = [:]

        if let formulae = root["formulae"] as? [[String: Any]] {
            for entry in formulae {
                guard let name = entry["name"] as? String, !name.isEmpty,
                      let current = entry["current_version"] as? String, !current.isEmpty else { continue }
                let installed = entry["installed_versions"] as? [String] ?? []
                let pinned = (entry["pinned"] as? Bool) ?? false
                out["formula:\(name)"] = OutdatedInfo(
                    name: name,
                    kind: .formula,
                    installedVersions: installed,
                    currentVersion: current,
                    pinned: pinned
                )
            }
        }

        if let casks = root["casks"] as? [[String: Any]] {
            for entry in casks {
                guard let name = entry["name"] as? String, !name.isEmpty,
                      let current = entry["current_version"] as? String, !current.isEmpty else { continue }
                let installed = entry["installed_versions"] as? [String] ?? []
                let pinned = (entry["pinned"] as? Bool) ?? false
                let cleanCurrent = current.split(separator: ",").first.map(String.init) ?? current
                out["cask:\(name)"] = OutdatedInfo(
                    name: name,
                    kind: .cask,
                    installedVersions: installed,
                    currentVersion: cleanCurrent,
                    pinned: pinned
                )
            }
        }

        return out
    }

    /// Merges `brew outdated --greedy` results into installed packages so
    /// auto-updating casks and latest versions are accurately marked outdated.
    static func mergeOutdated(packages: [HomebrewPackage], outdated: [String: OutdatedInfo]) -> [HomebrewPackage] {
        var result = packages
        var seen = Set<String>()
        for idx in result.indices {
            let key = result[idx].id
            seen.insert(key)
            if let info = outdated[key] {
                result[idx].isOutdated = !info.pinned
                result[idx].isPinned = result[idx].isPinned || info.pinned
                result[idx].latestVersion = info.currentVersion
                if result[idx].installedVersion == nil, let first = info.installedVersions.first {
                    result[idx].installedVersion = first.split(separator: ",").first.map(String.init) ?? first
                }
            }
        }
        // Include any outdated entries not returned by `brew info --installed`
        for (key, info) in outdated where !seen.contains(key) {
            let installed = info.installedVersions.first.map { $0.split(separator: ",").first.map(String.init) ?? $0 }
            result.append(HomebrewPackage(
                name: info.name,
                fullName: info.name,
                kind: info.kind,
                installedVersion: installed,
                latestVersion: info.currentVersion,
                isInstalled: true,
                isOutdated: !info.pinned,
                isPinned: info.pinned
            ))
        }
        return result
    }
}
