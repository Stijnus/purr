import Foundation
import Security

// MARK: - AI provider configuration (opt-in BYOK / local Ollama)

enum AIProviderPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case deepseek
    case ollama
    case lmStudio
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepseek: return L("DeepSeek")
        case .ollama: return L("Local Ollama")
        case .lmStudio: return L("Local LM Studio")
        case .custom: return L("Custom")
        }
    }

    var subtitle: String {
        switch self {
        case .deepseek: return L("DeepSeek-V4.1-Flash-1214 (deepseek-flash) · 1M context, cloud API")
        case .ollama: return L("Runs locally on this Mac via Ollama · nothing leaves your Mac")
        case .lmStudio: return L("Runs locally on this Mac via LM Studio · nothing leaves your Mac")
        case .custom: return L("Any OpenAI-compatible /chat/completions endpoint")
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .lmStudio: return "http://127.0.0.1:1234/v1"
        case .custom: return "https://openrouter.ai/api/v1"
        }
    }

    var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-flash"
        case .ollama: return "qwen3:8b"
        case .lmStudio: return "local-model"
        case .custom: return "deepseek/deepseek-flash"
        }
    }

    var suggestedModels: [String] {
        switch self {
        case .deepseek: return ["deepseek-flash", "deepseek-v4-pro"]
        case .ollama: return ["qwen3:8b", "qwen3:14b", "llama3.2", "deepseek-r1:8b"]
        case .lmStudio: return ["local-model"]
        case .custom: return []
        }
    }

    var requiresAPIKey: Bool {
        self == .deepseek
    }

    var isLocalByDefault: Bool {
        self == .ollama || self == .lmStudio
    }

    var symbol: String {
        switch self {
        case .deepseek: return "sparkles"
        case .ollama: return "desktopcomputer"
        case .lmStudio: return "cpu"
        case .custom: return "server.rack"
        }
    }
}

struct AIConfiguration: Equatable, Sendable {
    var preset: AIProviderPreset
    var baseURL: String
    var model: String
    var apiKey: String?
    var customInstructions: String = ""

    var trimmedBaseURL: String {
        baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedModel: String {
        model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedAPIKey: String? {
        guard let raw = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return raw
    }

    var parsedBaseURL: URL? {
        guard !trimmedBaseURL.isEmpty, let url = URL(string: trimmedBaseURL), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    var endpointHost: String {
        guard let url = parsedBaseURL, let host = url.host else { return trimmedBaseURL }
        if let port = url.port { return "\(host):\(port)" }
        return host
    }

    /// True only when the actual resolved URL targets loopback on this Mac.
    var isLocalEndpoint: Bool {
        guard let host = parsedBaseURL?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    var isTransportAllowed: Bool {
        guard let scheme = parsedBaseURL?.scheme?.lowercased() else { return false }
        if scheme == "https" { return true }
        return scheme == "http" && isLocalEndpoint
    }

    func chatCompletionsURL() -> URL? {
        guard let base = parsedBaseURL else { return nil }
        var path = base.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/chat/completions") {
            return base
        }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.path = path + "/chat/completions"
        return components?.url
    }

    func modelsListURL() -> URL? {
        guard let base = parsedBaseURL else { return nil }
        var path = base.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/chat/completions") {
            path = String(path.dropLast("/chat/completions".count))
        }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.path = path + "/models"
        return components?.url
    }

    func ollamaTagsURL() -> URL? {
        guard let base = parsedBaseURL, isLocalEndpoint else { return nil }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.path = "/api/tags"
        return components?.url
    }

    var displaySummary: String {
        "\(preset.title) · \(trimmedModel.isEmpty ? preset.defaultModel : trimmedModel)"
    }
}

// MARK: - Keychain storage for BYOK keys (never written to UserDefaults or JSON)

enum AIKeychainStore {
    private static let service = "com.fettle.app.ai-organizer"
    private static let lock = NSLock()
    private static var memoryKeys: [String: String] = [:]

    /// Tests run with `PURR_DEFAULTS_SUITE` set so they never touch the user's real Keychain.
    private static var useMemoryStore: Bool {
        if let suite = ProcessInfo.processInfo.environment["PURR_DEFAULTS_SUITE"], !suite.isEmpty {
            return true
        }
        return false
    }

    private static func account(for preset: AIProviderPreset) -> String {
        "api-key.\(preset.rawValue)"
    }

    @discardableResult
    static func saveKey(_ key: String, for preset: AIProviderPreset) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteKey(for: preset)
            return true
        }
        let acct = account(for: preset)
        if useMemoryStore {
            lock.lock()
            memoryKeys[acct] = trimmed
            lock.unlock()
            return true
        }
        guard let data = trimmed.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    static func loadKey(for preset: AIProviderPreset) -> String? {
        let acct = account(for: preset)
        if useMemoryStore {
            lock.lock()
            defer { lock.unlock() }
            return memoryKeys[acct]
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            return nil
        }
        return key
    }

    static func hasKey(for preset: AIProviderPreset) -> Bool {
        loadKey(for: preset) != nil
    }

    static func deleteKey(for preset: AIProviderPreset) {
        let acct = account(for: preset)
        if useMemoryStore {
            lock.lock()
            memoryKeys.removeValue(forKey: acct)
            lock.unlock()
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func clearAllKeys() {
        for preset in AIProviderPreset.allCases {
            deleteKey(for: preset)
        }
    }
}

// MARK: - OpenAI-compatible HTTP client (DeepSeek, Ollama, LM Studio, Custom)

enum AIClientError: LocalizedError, Equatable, Sendable {
    case disabled
    case invalidURL
    case insecureEndpoint
    case missingAPIKey(String)
    case missingModel
    case cancelled
    case httpError(Int, String)
    case networkError(String)
    case emptyResponse
    case invalidJSON(String)

    var errorDescription: String? {
        switch self {
        case .disabled:
            return L("AI Organizer is turned off in Settings.")
        case .invalidURL:
            return L("The AI endpoint URL is not valid.")
        case .insecureEndpoint:
            return L("Remote AI endpoints must use HTTPS. Plain HTTP is allowed only for local servers on this Mac.")
        case .missingAPIKey(let provider):
            return L("Add your %@ API key in Settings → AI Assistant first.", provider)
        case .missingModel:
            return L("Choose or enter a model name in Settings → AI Assistant.")
        case .cancelled:
            return L("AI request cancelled.")
        case .httpError(let status, let detail):
            if status == 401 || status == 403 {
                return L("Authentication failed (HTTP %d). Check your API key in Settings → AI Assistant.", status)
            }
            if status == 429 {
                return L("Rate limit or quota reached (HTTP 429). Try again shortly.")
            }
            return detail.isEmpty
                ? L("The AI endpoint returned HTTP %d.", status)
                : L("The AI endpoint returned HTTP %d: %@", status, detail)
        case .networkError(let detail):
            return L("Could not reach the AI endpoint: %@", detail)
        case .emptyResponse:
            return L("The AI model returned an empty response.")
        case .invalidJSON(let detail):
            return L("Could not parse structured JSON from the AI response: %@", detail)
        }
    }
}

struct AICompletionResult: Sendable {
    var rawText: String
    var jsonText: String
    var modelUsed: String
    var promptTokens: Int?
    var completionTokens: Int?
}

enum AIClient {
    private static func makeDefaultSession(timeout: TimeInterval = 90) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 30
        return URLSession(configuration: config)
    }

    static func validate(_ config: AIConfiguration) throws {
        guard config.parsedBaseURL != nil, config.chatCompletionsURL() != nil else {
            throw AIClientError.invalidURL
        }
        guard config.isTransportAllowed else {
            throw AIClientError.insecureEndpoint
        }
        guard !config.trimmedModel.isEmpty else {
            throw AIClientError.missingModel
        }
        if config.preset.requiresAPIKey && config.trimmedAPIKey == nil {
            throw AIClientError.missingAPIKey(config.preset.title)
        }
    }

    static func completeJSON(
        configuration: AIConfiguration,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int? = nil,
        session: URLSession? = nil
    ) async throws -> AICompletionResult {
        try validate(configuration)
        guard let url = configuration.chatCompletionsURL() else {
            throw AIClientError.invalidURL
        }
        let clientSession = session ?? makeDefaultSession()
        do {
            return try await sendChatCompletion(
                url: url,
                configuration: configuration,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                includeResponseFormat: true,
                maxTokens: maxTokens,
                session: clientSession
            )
        } catch let error as AIClientError {
            // Some local OpenAI-compatible servers reject `response_format: json_object`;
            // retry cleanly once without it and extract the JSON object from the reply.
            if case .httpError(let code, let detail) = error,
               code == 400 || code == 422,
               detail.localizedCaseInsensitiveContains("response_format") {
                return try await sendChatCompletion(
                    url: url,
                    configuration: configuration,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    includeResponseFormat: false,
                    maxTokens: maxTokens,
                    session: clientSession
                )
            }
            throw error
        }
    }

    private static func sendChatCompletion(
        url: URL,
        configuration: AIConfiguration,
        systemPrompt: String,
        userPrompt: String,
        includeResponseFormat: Bool,
        maxTokens: Int?,
        session: URLSession
    ) async throws -> AICompletionResult {
        var body: [String: Any] = [
            "model": configuration.trimmedModel,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        if includeResponseFormat {
            body["response_format"] = ["type": "json_object"]
        }
        if let maxTokens {
            body["max_tokens"] = maxTokens
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let key = configuration.trimmedAPIKey {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw AIClientError.cancelled
        } catch is CancellationError {
            throw AIClientError.cancelled
        } catch {
            throw AIClientError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.networkError(L("Unexpected response from server."))
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = extractErrorMessage(from: data)
            throw AIClientError.httpError(http.statusCode, detail)
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AIClientError.invalidJSON(L("Missing choices payload."))
        }

        let rawContent = extractMessageContent(message["content"])
        guard !rawContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIClientError.emptyResponse
        }
        guard let extracted = extractJSONObject(from: rawContent) else {
            throw AIClientError.invalidJSON(L("No JSON object found in model reply."))
        }
        let usage = root["usage"] as? [String: Any]
        let modelUsed = (root["model"] as? String) ?? configuration.trimmedModel
        return AICompletionResult(
            rawText: rawContent,
            jsonText: extracted,
            modelUsed: modelUsed,
            promptTokens: usage?["prompt_tokens"] as? Int,
            completionTokens: usage?["completion_tokens"] as? Int
        )
    }

    static func fetchAvailableModels(
        configuration: AIConfiguration,
        session: URLSession? = nil
    ) async throws -> [String] {
        guard configuration.parsedBaseURL != nil else { throw AIClientError.invalidURL }
        guard configuration.isTransportAllowed else { throw AIClientError.insecureEndpoint }
        let clientSession = session ?? makeDefaultSession(timeout: 15)

        if let modelsURL = configuration.modelsListURL() {
            var request = URLRequest(url: modelsURL)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if let key = configuration.trimmedAPIKey {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            if let (data, response) = try? await clientSession.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = root["data"] as? [[String: Any]] {
                let ids = items.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
                if !ids.isEmpty { return ids.sorted() }
            }
        }

        if let tagsURL = configuration.ollamaTagsURL() {
            var request = URLRequest(url: tagsURL)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await clientSession.data(for: request)
                if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                   let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let models = root["models"] as? [[String: Any]] {
                    return models.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }.sorted()
                }
            } catch {
                throw AIClientError.networkError(error.localizedDescription)
            }
        }

        throw AIClientError.networkError(L("Could not list models from %@.", configuration.endpointHost))
    }

    static func testConnection(
        configuration: AIConfiguration,
        session: URLSession? = nil
    ) async throws -> String {
        try validate(configuration)
        let clientSession = session ?? makeDefaultSession(timeout: 25)
        if configuration.isLocalEndpoint {
            let models = try await fetchAvailableModels(configuration: configuration, session: clientSession)
            if models.isEmpty {
                return L("Connected to %@, but no local models are installed yet.", configuration.endpointHost)
            }
            if models.contains(configuration.trimmedModel) {
                return L("Connected to %@ — %@ is ready (%d models installed).", configuration.endpointHost, configuration.trimmedModel, models.count)
            }
            return L("Connected to %@ (%d models found; %@ not listed yet).", configuration.endpointHost, models.count, configuration.trimmedModel)
        }
        let result = try await completeJSON(
            configuration: configuration,
            systemPrompt: "Return valid JSON only.",
            userPrompt: "Respond with {\"ok\":true}.",
            maxTokens: 32,
            session: clientSession
        )
        return L("Connected to %@ (%@).", configuration.endpointHost, result.modelUsed)
    }

    // MARK: Parsing helpers

    static func extractJSONObject(from text: String) -> String? {
        // Strip <think>...</think> reasoning tags emitted by some local models.
        var cleaned = text
        while let open = cleaned.range(of: "<think>", options: .caseInsensitive),
              let close = cleaned.range(of: "</think>", options: .caseInsensitive, range: open.upperBound..<cleaned.endIndex) {
            cleaned.removeSubrange(open.lowerBound..<close.upperBound)
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip markdown code fences if present.
        if cleaned.hasPrefix("```") {
            let lines = cleaned.components(separatedBy: .newlines)
            if lines.count >= 2 {
                var inner = lines.dropFirst()
                if let last = inner.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    inner = inner.dropLast()
                }
                cleaned = inner.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if let data = cleaned.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) is [String: Any] {
            return cleaned
        }

        // Fallback: extract balanced outermost {...} object while respecting string literals.
        var depth = 0
        var inString = false
        var escaped = false
        var startIndex: String.Index?

        for idx in cleaned.indices {
            let ch = cleaned[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }
            if ch == "\"" {
                inString = true
            } else if ch == "{" {
                if depth == 0 { startIndex = idx }
                depth += 1
            } else if ch == "}" {
                if depth > 0 {
                    depth -= 1
                    if depth == 0, let start = startIndex {
                        let slice = String(cleaned[start...idx])
                        if let data = slice.data(using: .utf8),
                           (try? JSONSerialization.jsonObject(with: data)) is [String: Any] {
                            return slice
                        }
                        startIndex = nil
                    }
                }
            }
        }
        return nil
    }

    private static func extractMessageContent(_ raw: Any?) -> String {
        if let str = raw as? String { return str }
        if let parts = raw as? [[String: Any]] {
            return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        return ""
    }

    private static func extractErrorMessage(from data: Data) -> String {
        if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errorObj = root["error"] as? [String: Any], let msg = errorObj["message"] as? String {
                return String(msg.prefix(240))
            }
            if let msg = root["message"] as? String {
                return String(msg.prefix(240))
            }
            if let msg = root["error"] as? String {
                return String(msg.prefix(240))
            }
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return String(text.prefix(200))
        }
        return ""
    }
}

@MainActor
extension AppSettings {
    var aiConfiguration: AIConfiguration {
        AIConfiguration(
            preset: aiProviderPreset,
            baseURL: aiBaseURL,
            model: aiModel,
            apiKey: AIKeychainStore.loadKey(for: aiProviderPreset),
            customInstructions: aiCustomInstructions
        )
    }

    func applyAIPreset(_ preset: AIProviderPreset) {
        aiProviderPreset = preset
        aiBaseURL = preset.defaultBaseURL
        aiModel = preset.defaultModel
    }
}

