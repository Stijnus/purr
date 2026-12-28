import Foundation

/// Auto-detects standalone CLI coding/terminal agents (`agy`, `codex`, `claude`,
/// `opencode`, `aider`, `goose`, etc.) and global package managers (`npm`,
/// `pnpm`, `uv`, `pipx`), checks versions and available updates, and executes
/// updates directly without a shell.
enum CLIToolScanner {
    struct StandaloneSpec: Sendable {
        var binary: String
        var displayName: String
        var description: String
        var versionArgs: [String]
        var updateArgs: [String]
        var homepage: String?
    }

    /// Well-known standalone CLI coding and developer terminal tools.
    static let knownStandaloneSpecs: [StandaloneSpec] = [
        StandaloneSpec(
            binary: "agy",
            displayName: "Antigravity CLI (agy)",
            description: "Google Antigravity terminal agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://antigravity.google"
        ),
        StandaloneSpec(
            binary: "codex",
            displayName: "Codex CLI",
            description: "OpenAI Codex coding agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://github.com/openai/codex"
        ),
        StandaloneSpec(
            binary: "claude",
            displayName: "Claude Code",
            description: "Anthropic Claude terminal coding agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://docs.anthropic.com/en/docs/claude-code"
        ),
        StandaloneSpec(
            binary: "opencode",
            displayName: "OpenCode",
            description: "Terminal AI coding agent",
            versionArgs: ["--version"],
            updateArgs: ["upgrade"],
            homepage: "https://opencode.ai"
        ),
        StandaloneSpec(
            binary: "gemini",
            displayName: "Gemini CLI",
            description: "Google Gemini terminal agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://github.com/google-gemini/gemini-cli"
        ),
        StandaloneSpec(
            binary: "cursor-agent",
            displayName: "Cursor Agent CLI",
            description: "Cursor terminal coding agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://cursor.com"
        ),
        StandaloneSpec(
            binary: "aider",
            displayName: "Aider",
            description: "AI pair programming in the terminal",
            versionArgs: ["--version"],
            updateArgs: ["--upgrade"],
            homepage: "https://aider.chat"
        ),
        StandaloneSpec(
            binary: "amp",
            displayName: "Amp CLI",
            description: "Sourcegraph Amp coding agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://ampcode.com"
        ),
        StandaloneSpec(
            binary: "goose",
            displayName: "Goose",
            description: "Open-source extensible AI agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://block.github.io/goose"
        ),
        StandaloneSpec(
            binary: "droid",
            displayName: "Droid CLI",
            description: "Factory terminal coding agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://factory.ai"
        ),
        StandaloneSpec(
            binary: "crush",
            displayName: "Crush",
            description: "Charm terminal AI coding agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://github.com/charmbracelet/crush"
        ),
        StandaloneSpec(
            binary: "qwen",
            displayName: "Qwen Code",
            description: "Qwen terminal coding agent",
            versionArgs: ["--version"],
            updateArgs: ["update"],
            homepage: "https://github.com/QwenLM/qwen-code"
        ),
        StandaloneSpec(
            binary: "bun",
            displayName: "Bun",
            description: "Fast JavaScript runtime, bundler and package manager",
            versionArgs: ["--version"],
            updateArgs: ["upgrade"],
            homepage: "https://bun.sh"
        ),
        StandaloneSpec(
            binary: "deno",
            displayName: "Deno",
            description: "Modern JavaScript and TypeScript runtime",
            versionArgs: ["--version"],
            updateArgs: ["upgrade"],
            homepage: "https://deno.land"
        ),
        StandaloneSpec(
            binary: "rustup",
            displayName: "rustup",
            description: "Rust toolchain installer and updater",
            versionArgs: ["--version"],
            updateArgs: ["self", "update"],
            homepage: "https://rustup.rs"
        ),
    ]

    /// Standard search directories for macOS GUI apps where shell init files aren't loaded.
    static func searchDirectories(home: URL = AppPaths.home) -> [String] {
        let h = home.path
        var dirs = [
            "\(h)/.local/bin",
            "\(h)/.opencode/bin",
            "\(h)/.npm-global/bin",
            "\(h)/.bun/bin",
            "\(h)/.deno/bin",
            "\(h)/.cargo/bin",
            "\(h)/.volta/bin",
            "\(h)/Library/pnpm",
            "\(h)/.asdf/shims",
            "\(h)/.nvm/current/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        if let envPath = ProcessInfo.processInfo.environment["PATH"], !envPath.isEmpty {
            for component in envPath.split(separator: ":").map(String.init) where !component.isEmpty {
                if !dirs.contains(component) {
                    dirs.insert(component, at: 0)
                }
            }
        }
        return dirs
    }

    static func enrichedEnvironment(extraDir: String? = nil, home: URL = AppPaths.home) -> [String: String] {
        var dirs = searchDirectories(home: home)
        if let extraDir, !extraDir.isEmpty, !dirs.contains(extraDir) {
            dirs.insert(extraDir, at: 0)
        }
        return [
            "PATH": dirs.joined(separator: ":"),
            "NO_COLOR": "1",
            "FORCE_COLOR": "0",
            "TERM": "dumb",
            "CI": "1",
        ]
    }

    static func findExecutable(_ name: String, home: URL = AppPaths.home) -> String? {
        let fm = FileManager.default
        for dir in searchDirectories(home: home) {
            let candidate = "\(dir)/\(name)"
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Returns true if a resolved path is actually managed by Homebrew or npm/pnpm
    /// so we don't list the same tool twice across tabs.
    static func isManagedByPackageManager(resolvedPath: String) -> Bool {
        let lower = resolvedPath.lowercased()
        return lower.contains("/cellar/")
            || lower.contains("/caskroom/")
            || lower.contains("/node_modules/")
            || lower.contains("/.npm-global/")
            || lower.contains("/library/pnpm/")
            || lower.contains("/pipx/venvs/")
            || lower.contains("/uv/tools/")
    }

    /// Validates an npm/pnpm/uv/pipx package identifier before passing it to a CLI command.
    static func isValidPackageName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 160, !trimmed.hasPrefix("-") else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "@._+-/"))
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    // MARK: - Main scan

    static func scan(
        progress: @escaping @Sendable (ScanProgress) -> Void,
        cancelled: @escaping @Sendable () -> Bool
    ) -> CLIToolsSnapshot {
        // Respect test isolation when PURR_HOME is set.
        if ProcessInfo.processInfo.environment["PURR_HOME"] != nil,
           ProcessInfo.processInfo.environment["PURR_CLI_SCAN_ENABLE"] != "1" {
            return CLIToolsSnapshot(tools: [], detectedManagers: [], scannedAt: Date())
        }

        var tools: [CLIToolRecord] = []
        var detectedManagers: [CLIToolSource] = []

        // 1. Standalone CLI tools
        progress(ScanProgress(fraction: 0.1, message: L("Scanning standalone CLI coding tools…")))
        var foundStandalone = false
        for spec in knownStandaloneSpecs {
            if cancelled() { break }
            guard let path = findExecutable(spec.binary) else { continue }
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            if isManagedByPackageManager(resolvedPath: resolved) {
                continue
            }
            foundStandalone = true
            let env = enrichedEnvironment(extraDir: URL(fileURLWithPath: path).deletingLastPathComponent().path)
            let verRun = Shell.run(path, spec.versionArgs, timeout: 6, extraEnvironment: env, cancelled: cancelled)
            let version = parseVersionOutput(verRun.combined)
            tools.append(CLIToolRecord(
                identifier: spec.binary,
                name: spec.displayName,
                source: .standalone,
                currentVersion: version,
                latestVersion: nil,
                executablePath: path,
                description: spec.description,
                isOutdated: false,
                homepageURL: spec.homepage.flatMap(URL.init(string:)),
                updateExecutable: path,
                updateArguments: spec.updateArgs,
                updateCommand: ([spec.binary] + spec.updateArgs).joined(separator: " ")
            ))
        }
        if foundStandalone {
            detectedManagers.append(.standalone)
        }

        if cancelled() {
            return CLIToolsSnapshot(tools: tools, detectedManagers: detectedManagers, scannedAt: Date())
        }

        // 2. npm global packages
        if let npmPath = findExecutable("npm") {
            progress(ScanProgress(fraction: 0.4, message: L("Scanning global npm packages…")))
            let npmTools = scanNPM(npmPath: npmPath, cancelled: cancelled)
            if !npmTools.isEmpty {
                detectedManagers.append(.npm)
                tools.append(contentsOf: npmTools)
            }
        }

        if cancelled() {
            return CLIToolsSnapshot(tools: tools, detectedManagers: detectedManagers, scannedAt: Date())
        }

        // 3. pnpm global packages
        if let pnpmPath = findExecutable("pnpm") {
            progress(ScanProgress(fraction: 0.65, message: L("Scanning global pnpm packages…")))
            let pnpmTools = scanPNPM(pnpmPath: pnpmPath, cancelled: cancelled)
            if !pnpmTools.isEmpty {
                detectedManagers.append(.pnpm)
                tools.append(contentsOf: pnpmTools)
            }
        }

        if cancelled() {
            return CLIToolsSnapshot(tools: tools, detectedManagers: detectedManagers, scannedAt: Date())
        }

        // 4. uv tools
        if let uvPath = findExecutable("uv") {
            progress(ScanProgress(fraction: 0.8, message: L("Scanning uv tools…")))
            let uvTools = scanUV(uvPath: uvPath, cancelled: cancelled)
            if !uvTools.isEmpty {
                detectedManagers.append(.uv)
                tools.append(contentsOf: uvTools)
            }
        }

        if cancelled() {
            return CLIToolsSnapshot(tools: tools, detectedManagers: detectedManagers, scannedAt: Date())
        }

        // 5. pipx tools
        if let pipxPath = findExecutable("pipx") {
            progress(ScanProgress(fraction: 0.9, message: L("Scanning pipx packages…")))
            let pipxTools = scanPipx(pipxPath: pipxPath, cancelled: cancelled)
            if !pipxTools.isEmpty {
                detectedManagers.append(.pipx)
                tools.append(contentsOf: pipxTools)
            }
        }

        tools.sort { lhs, rhs in
            if lhs.isOutdated != rhs.isOutdated { return lhs.isOutdated && !rhs.isOutdated }
            if lhs.source.sortRank != rhs.source.sortRank { return lhs.source.sortRank < rhs.source.sortRank }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        progress(ScanProgress(fraction: 1.0, message: L("CLI tools scan complete")))
        return CLIToolsSnapshot(tools: tools, detectedManagers: detectedManagers, scannedAt: Date())
    }

    // MARK: - Package manager scanners

    private static func scanNPM(npmPath: String, cancelled: @escaping @Sendable () -> Bool) -> [CLIToolRecord] {
        let env = enrichedEnvironment(extraDir: URL(fileURLWithPath: npmPath).deletingLastPathComponent().path)
        let lsRun = Shell.run(npmPath, ["ls", "-g", "--depth=0", "--json"], timeout: 15, extraEnvironment: env, cancelled: cancelled)
        guard let lsData = lsRun.stdout.data(using: .utf8) else { return [] }
        let installed = parseNPMLSJSON(lsData)
        guard !installed.isEmpty, !cancelled() else { return [] }

        // Note: `npm outdated -g --json` exits 1 whenever ANY package is outdated!
        let outRun = Shell.run(npmPath, ["outdated", "-g", "--json"], timeout: 25, extraEnvironment: env, cancelled: cancelled)
        let outdated: [String: String]
        if let outData = outRun.stdout.data(using: .utf8) {
            outdated = parseNPMOutdatedJSON(outData)
        } else {
            outdated = [:]
        }

        return installed.map { entry in
            let latest = outdated[entry.name]
            let isOutdated = latest.map { !$0.isEmpty && $0 != entry.version } ?? false
            return CLIToolRecord(
                identifier: entry.name,
                name: entry.name,
                source: .npm,
                currentVersion: entry.version,
                latestVersion: latest,
                executablePath: entry.location ?? npmPath,
                description: L("Global npm package"),
                isOutdated: isOutdated,
                homepageURL: URL(string: "https://www.npmjs.com/package/\(entry.name)"),
                updateExecutable: npmPath,
                updateArguments: ["install", "-g", "\(entry.name)@latest"],
                updateCommand: "npm install -g \(entry.name)@latest",
                uninstallExecutable: npmPath,
                uninstallArguments: ["uninstall", "-g", entry.name],
                uninstallCommand: "npm uninstall -g \(entry.name)"
            )
        }
    }

    private static func scanPNPM(pnpmPath: String, cancelled: @escaping @Sendable () -> Bool) -> [CLIToolRecord] {
        let env = enrichedEnvironment(extraDir: URL(fileURLWithPath: pnpmPath).deletingLastPathComponent().path)
        let lsRun = Shell.run(pnpmPath, ["ls", "-g", "--depth=0", "--json"], timeout: 15, extraEnvironment: env, cancelled: cancelled)
        guard let lsData = lsRun.stdout.data(using: .utf8) else { return [] }
        let installed = parsePNPMLSJSON(lsData)
        guard !installed.isEmpty else { return [] }
        return installed.map { entry in
            CLIToolRecord(
                identifier: entry.name,
                name: entry.name,
                source: .pnpm,
                currentVersion: entry.version,
                latestVersion: nil,
                executablePath: entry.location ?? pnpmPath,
                description: L("Global pnpm package"),
                isOutdated: false,
                homepageURL: URL(string: "https://www.npmjs.com/package/\(entry.name)"),
                updateExecutable: pnpmPath,
                updateArguments: ["add", "-g", "\(entry.name)@latest"],
                updateCommand: "pnpm add -g \(entry.name)@latest",
                uninstallExecutable: pnpmPath,
                uninstallArguments: ["remove", "-g", entry.name],
                uninstallCommand: "pnpm remove -g \(entry.name)"
            )
        }
    }

    private static func scanUV(uvPath: String, cancelled: @escaping @Sendable () -> Bool) -> [CLIToolRecord] {
        let env = enrichedEnvironment(extraDir: URL(fileURLWithPath: uvPath).deletingLastPathComponent().path)
        let run = Shell.run(uvPath, ["tool", "list"], timeout: 15, extraEnvironment: env, cancelled: cancelled)
        guard run.succeeded else { return [] }
        let entries = parseUVToolList(run.stdout)
        return entries.map { entry in
            CLIToolRecord(
                identifier: entry.name,
                name: entry.name,
                source: .uv,
                currentVersion: entry.version,
                latestVersion: nil,
                executablePath: uvPath,
                description: L("uv tool"),
                isOutdated: false,
                homepageURL: URL(string: "https://pypi.org/project/\(entry.name)/"),
                updateExecutable: uvPath,
                updateArguments: ["tool", "upgrade", entry.name],
                updateCommand: "uv tool upgrade \(entry.name)",
                uninstallExecutable: uvPath,
                uninstallArguments: ["tool", "uninstall", entry.name],
                uninstallCommand: "uv tool uninstall \(entry.name)"
            )
        }
    }

    private static func scanPipx(pipxPath: String, cancelled: @escaping @Sendable () -> Bool) -> [CLIToolRecord] {
        let env = enrichedEnvironment(extraDir: URL(fileURLWithPath: pipxPath).deletingLastPathComponent().path)
        let run = Shell.run(pipxPath, ["list", "--json"], timeout: 15, extraEnvironment: env, cancelled: cancelled)
        guard run.succeeded, let data = run.stdout.data(using: .utf8) else { return [] }
        let entries = parsePipxListJSON(data)
        return entries.map { entry in
            CLIToolRecord(
                identifier: entry.name,
                name: entry.name,
                source: .pipx,
                currentVersion: entry.version,
                latestVersion: nil,
                executablePath: pipxPath,
                description: L("pipx package"),
                isOutdated: false,
                homepageURL: URL(string: "https://pypi.org/project/\(entry.name)/"),
                updateExecutable: pipxPath,
                updateArguments: ["upgrade", entry.name],
                updateCommand: "pipx upgrade \(entry.name)",
                uninstallExecutable: pipxPath,
                uninstallArguments: ["uninstall", entry.name],
                uninstallCommand: "pipx uninstall \(entry.name)"
            )
        }
    }

    // MARK: - Execution

    static func runUpdate(tool: CLIToolRecord) -> ProcessResult {
        guard let exec = tool.updateExecutable, !tool.updateArguments.isEmpty else {
            return ProcessResult(status: -1, stdout: "", stderr: L("No update command available for this tool."), timedOut: false)
        }
        if tool.source != .standalone && !isValidPackageName(tool.identifier) {
            return ProcessResult(status: -1, stdout: "", stderr: L("Invalid package name."), timedOut: false)
        }
        let env = enrichedEnvironment(extraDir: URL(fileURLWithPath: exec).deletingLastPathComponent().path)
        return Shell.run(exec, tool.updateArguments, timeout: 300, extraEnvironment: env)
    }

    static func runUninstall(tool: CLIToolRecord) -> ProcessResult {
        guard let exec = tool.uninstallExecutable, !tool.uninstallArguments.isEmpty else {
            return ProcessResult(status: -1, stdout: "", stderr: L("Uninstall is not supported for this tool."), timedOut: false)
        }
        guard isValidPackageName(tool.identifier) else {
            return ProcessResult(status: -1, stdout: "", stderr: L("Invalid package name."), timedOut: false)
        }
        let env = enrichedEnvironment(extraDir: URL(fileURLWithPath: exec).deletingLastPathComponent().path)
        return Shell.run(exec, tool.uninstallArguments, timeout: 120, extraEnvironment: env)
    }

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
            return lower.contains("error")
                || lower.contains("failed")
                || lower.contains("permission")
                || lower.contains("eacces")
                || lower.contains("enotfound")
                || lower.contains("ssl")
                || lower.contains("certificate")
                || lower.contains("404")
                || lower.contains("403")
        }
        let chosen = important.isEmpty ? Array(lines.suffix(6)) : Array(important.prefix(6))
        let joined = chosen.joined(separator: "\n")
        return joined.count > 700 ? String(joined.prefix(700)) + "…" : joined
    }

    // MARK: - Pure parsers

    struct ParsedPackage: Equatable, Sendable {
        var name: String
        var version: String
        var location: String?
    }

    /// Extracts a clean semantic-like version token from CLI `--version` output
    /// (e.g. `"codex-cli 0.180.0"` -> `"0.180.0"`, `"2.1.358 (Claude Code)"` -> `"2.1.358"`).
    static func parseVersionOutput(_ output: String) -> String {
        let line = output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        guard !line.isEmpty else { return "—" }
        let pattern = #"v?(\d+\.\d+(?:\.\d+)?(?:-[0-9A-Za-z.\-]+)?)"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let range = Range(match.range(at: 1), in: line) {
            return String(line[range])
        }
        return String(line.prefix(32))
    }

    static func parseNPMLSJSON(_ data: Data) -> [ParsedPackage] {
        guard let root = try? JSONSerialization.jsonObject(with: HomebrewScanner.extractJSONObject(from: data)) as? [String: Any],
              let deps = root["dependencies"] as? [String: [String: Any]] else {
            return []
        }
        return deps.compactMap { name, info in
            guard isValidPackageName(name) else { return nil }
            let version = (info["version"] as? String) ?? "—"
            let resolved = info["resolved"] as? String
            return ParsedPackage(name: name, version: version, location: resolved)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func parseNPMOutdatedJSON(_ data: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: HomebrewScanner.extractJSONObject(from: data)) as? [String: [String: Any]] else {
            return [:]
        }
        var out: [String: String] = [:]
        for (name, info) in root {
            if let latest = info["latest"] as? String, !latest.isEmpty {
                out[name] = latest
            }
        }
        return out
    }

    static func parsePNPMLSJSON(_ data: Data) -> [ParsedPackage] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        var out: [ParsedPackage] = []
        for entry in arr {
            guard let deps = entry["dependencies"] as? [String: [String: Any]] else { continue }
            for (name, info) in deps {
                guard isValidPackageName(name), seen.insert(name).inserted else { continue }
                let version = (info["version"] as? String) ?? "—"
                let path = info["path"] as? String
                out.append(ParsedPackage(name: name, version: version, location: path))
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func parseUVToolList(_ output: String) -> [ParsedPackage] {
        var out: [ParsedPackage] = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("-"), !line.lowercased().hasPrefix("no tools installed") else { continue }
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2 else { continue }
            let name = String(parts[0])
            guard isValidPackageName(name) else { continue }
            var version = String(parts[1])
            if version.hasPrefix("v") || version.hasPrefix("V") {
                version.removeFirst()
            }
            out.append(ParsedPackage(name: name, version: version, location: nil))
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func parsePipxListJSON(_ data: Data) -> [ParsedPackage] {
        guard let root = try? JSONSerialization.jsonObject(with: HomebrewScanner.extractJSONObject(from: data)) as? [String: Any],
              let venvs = root["venvs"] as? [String: [String: Any]] else {
            return []
        }
        return venvs.compactMap { name, info in
            guard isValidPackageName(name) else { return nil }
            let metadata = info["metadata"] as? [String: Any]
            let mainPkg = metadata?["main_package"] as? [String: Any]
            let version = (mainPkg?["package_version"] as? String) ?? "—"
            return ParsedPackage(name: name, version: version, location: nil)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
