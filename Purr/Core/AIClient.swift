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

    /// Official host pinned to this preset so its Keychain key can never be sent elsewhere.
    var pinnedHost: String? {
        switch self {
        case .deepseek: return "api.deepseek.com"
        default: return nil
        }
    }

    /// DeepSeek V4 models default to high-effort thinking mode, which adds 30-60s latency
    /// and can interfere with strict JSON output. Disabling thinking keeps folder sorting fast.
    var disablesThinkingByDefault: Bool {
        self == .deepseek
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
        guard !trimmedBaseURL.isEmpty,
              let components = URLComponents(string: trimmedBaseURL),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            return nil
        }
        // Reject embedded credentials, query strings, or fragments in the base URL.
        guard components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            return nil
        }
        guard !host.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return components.url
    }

    var normalizedHost: String? {
        parsedBaseURL?.host?.lowercased()
    }

    var endpointHost: String {
        guard let url = parsedBaseURL, let host = url.host else { return trimmedBaseURL }
        if let port = url.port { return "\(host):\(port)" }
        return host
    }

    var endpointURLDisplay: String {
        chatCompletionsURL()?.absoluteString ?? trimmedBaseURL
    }

    /// True only when the actual resolved URL targets loopback on this Mac.
    var isLocalEndpoint: Bool {
        guard let host = normalizedHost else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    var isTransportAllowed: Bool {
        guard let scheme = parsedBaseURL?.scheme?.lowercased() else { return false }
        if scheme == "https" { return true }
        return scheme == "http" && isLocalEndpoint
    }

    /// Ensures pinned provider presets (like DeepSeek) never transmit their API key to another host.
    var isHostAllowedForPreset: Bool {
        guard let pinned = preset.pinnedHost else { return true }
        return normalizedHost == pinned
    }

    /// Keychain host scope for `.custom` endpoints so changing Base URL never leaks an old key.
    var keychainHostScope: String? {
        guard preset == .custom else { return nil }
        return normalizedHost
    }

    var shouldDisableThinking: Bool {
        preset.disablesThinkingByDefault || normalizedHost == "api.deepseek.com"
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
        components?.query = nil
        components?.fragment = nil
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
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }

    func ollamaTagsURL() -> URL? {
        guard let base = parsedBaseURL, isLocalEndpoint else { return nil }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.path = "/api/tags"
        components?.query = nil
        components?.fragment = nil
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
    private static var hasKeyCache: [String: Bool] = [:]

    /// Tests run with `PURR_DEFAULTS_SUITE` set so they never touch the user's real Keychain.
    private static var useMemoryStore: Bool {
        if let suite = ProcessInfo.processInfo.environment["PURR_DEFAULTS_SUITE"], !suite.isEmpty {
            return true
        }
        return false
    }

    private static func account(for preset: AIProviderPreset, host: String? = nil) -> String {
        if preset == .custom, let rawHost = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawHost.isEmpty {
            return "api-key.custom.\(rawHost)"
        }
        return "api-key.\(preset.rawValue)"
    }

    @discardableResult
    static func saveKey(_ key: String, for preset: AIProviderPreset, host: String? = nil) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteKey(for: preset, host: host)
            return true
        }
        let acct = account(for: preset, host: host)
        if useMemoryStore {
            lock.lock()
            memoryKeys[acct] = trimmed
            hasKeyCache[acct] = true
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
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            lock.lock()
            hasKeyCache[acct] = true
            lock.unlock()
            return true
        }
        if updateStatus != errSecItemNotFound {
            // Remove any conflicting legacy entry before re-adding with hardened attributes.
            SecItemDelete(query as CFDictionary)
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        addQuery[kSecAttrSynchronizable as String] = kCFBooleanFalse!
        let ok = SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        if ok {
            lock.lock()
            hasKeyCache[acct] = true
            lock.unlock()
        }
        return ok
    }

    static func loadKey(for preset: AIProviderPreset, host: String? = nil) -> String? {
        let acct = account(for: preset, host: host)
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
        lock.lock()
        hasKeyCache[acct] = true
        lock.unlock()
        return key
    }

    /// Checks whether a Keychain item exists without decrypting secret data (`kSecReturnAttributes` only)
    /// and caches the boolean in memory so SwiftUI view redraws never spam `securityd`.
    static func hasKey(for preset: AIProviderPreset, host: String? = nil, forceRefresh: Bool = false) -> Bool {
        let acct = account(for: preset, host: host)
        if useMemoryStore {
            lock.lock()
            defer { lock.unlock() }
            return memoryKeys[acct] != nil
        }
        if !forceRefresh {
            lock.lock()
            if let cached = hasKeyCache[acct] {
                lock.unlock()
                return cached
            }
            lock.unlock()
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let exists = SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
        lock.lock()
        hasKeyCache[acct] = exists
        lock.unlock()
        return exists
    }

    static func deleteKey(for preset: AIProviderPreset, host: String? = nil) {
        let acct = account(for: preset, host: host)
        if useMemoryStore {
            lock.lock()
            memoryKeys.removeValue(forKey: acct)
            hasKeyCache[acct] = false
            lock.unlock()
            return
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct
        ]
        SecItemDelete(query as CFDictionary)
        lock.lock()
        hasKeyCache[acct] = false
        lock.unlock()
    }

    static func clearAllKeys() {
        if useMemoryStore {
            lock.lock()
            memoryKeys.removeAll()
            hasKeyCache.removeAll()
            lock.unlock()
            return
        }
        // Delete all keys stored under Purr's AI Keychain service (including host-scoped custom keys).
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
        lock.lock()
        hasKeyCache.removeAll()
        lock.unlock()
    }
}

// MARK: - Hardened URLSession delegate (blocks redirects & cross-host credential leaks)

private final class HardenedAISessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = HardenedAISessionDelegate()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Never follow HTTP redirects for AI endpoints: prevents silently forwarding
        // file metadata or Bearer keys to an unapproved host, HTTP downgrade, or SSRF.
        completionHandler(nil)
    }
}

// MARK: - OpenAI-compatible HTTP client (DeepSeek, Ollama, LM Studio, Custom)

enum AIClientError: LocalizedError, Equatable, Sendable {
    case disabled
    case invalidURL
    case insecureEndpoint
    case hostMismatchForPreset(String, String)
    case missingAPIKey(String)
    case missingModel
    case cancelled
    case redirectBlocked(String)
    case responseTooLarge(Int)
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
        case .hostMismatchForPreset(let expected, let actual):
            return L("For security, this provider's API key can only be sent to %@ (not %@). Switch to Custom to use another endpoint.", expected, actual)
        case .missingAPIKey(let provider):
            return L("Add your %@ API key in Settings → AI Assistant first.", provider)
        case .missingModel:
            return L("Choose or enter a model name in Settings → AI Assistant.")
        case .cancelled:
            return L("AI request cancelled.")
        case .redirectBlocked(let host):
            return L("Blocked an unexpected HTTP redirect from %@. Purr never forwards AI requests or API keys across redirects.", host)
        case .responseTooLarge(let limit):
            return L("The AI response exceeded Purr's safety size limit (%@).", Fmt.bytes(Int64(limit)))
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

enum AIClientProgress: Sendable {
    case connecting(url: String, payloadBytes: Int)
    case connected(statusCode: Int, streaming: Bool)
    case reasoning(characters: Int, preview: String)
    case receiving(characters: Int, detectedOperations: Int, detectedFolders: [String])
    case retrying(reason: String)
}

struct AICompletionResult: Sendable {
    var rawText: String
    var reasoningText: String = ""
    var jsonText: String
    var modelUsed: String
    var endpointURL: String = ""
    var httpStatus: Int = 200
    var wasStreaming: Bool = false
    var elapsedSeconds: TimeInterval = 0
    var requestBytes: Int = 0
    var responseBytes: Int = 0
    var promptTokens: Int?
    var completionTokens: Int?
}

enum AIClient {
    static let maxCompletionResponseBytes = 12 * 1024 * 1024
    static let maxCompletionContentChars = 2 * 1024 * 1024
    static let maxModelsResponseBytes = 2 * 1024 * 1024
    static let maxErrorBodyBytes = 16 * 1024

    private static func makeDefaultSession(timeout: TimeInterval = 90) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.tlsMinimumSupportedProtocolVersion = .TLSv12
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 30
        return URLSession(configuration: config, delegate: HardenedAISessionDelegate.shared, delegateQueue: nil)
    }

    static func validate(_ config: AIConfiguration) throws {
        try validateEndpoint(config, hasStoredKey: config.trimmedAPIKey != nil)
    }

    /// Validates URL, TLS transport, host pinning, model name and key availability
    /// without requiring the caller to decrypt the secret API key from Keychain.
    static func validateEndpoint(_ config: AIConfiguration, hasStoredKey: Bool) throws {
        guard config.parsedBaseURL != nil, config.chatCompletionsURL() != nil else {
            throw AIClientError.invalidURL
        }
        guard config.isTransportAllowed else {
            throw AIClientError.insecureEndpoint
        }
        guard config.isHostAllowedForPreset else {
            throw AIClientError.hostMismatchForPreset(config.preset.pinnedHost ?? "", config.endpointHost)
        }
        guard !config.trimmedModel.isEmpty else {
            throw AIClientError.missingModel
        }
        if config.preset.requiresAPIKey && !hasStoredKey {
            throw AIClientError.missingAPIKey(config.preset.title)
        }
    }

    static func buildRequestBodyObject(
        configuration: AIConfiguration,
        systemPrompt: String,
        userPrompt: String,
        includeResponseFormat: Bool,
        includeStream: Bool,
        includeStreamOptions: Bool,
        includeDisableThinking: Bool,
        maxTokens: Int?
    ) -> [String: Any] {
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
        if includeStream {
            body["stream"] = true
            if includeStreamOptions {
                body["stream_options"] = ["include_usage": true]
            }
        }
        if includeDisableThinking {
            body["thinking"] = ["type": "disabled"]
        }
        if let maxTokens {
            body["max_tokens"] = maxTokens
        }
        return body
    }

    /// Produces a pretty-printed copy of the exact HTTP JSON request body (excluding the Authorization header)
    /// so users can inspect every field sent to the endpoint.
    static func buildPreviewRequestJSON(
        configuration: AIConfiguration,
        systemPrompt: String,
        userPrompt: String,
        preferStreaming: Bool = true
    ) -> String {
        let body = buildRequestBodyObject(
            configuration: configuration,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            includeResponseFormat: true,
            includeStream: preferStreaming,
            includeStreamOptions: preferStreaming,
            includeDisableThinking: configuration.shouldDisableThinking,
            maxTokens: nil
        )
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    static func completeJSON(
        configuration: AIConfiguration,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int? = nil,
        preferStreaming: Bool = true,
        session: URLSession? = nil,
        onProgress: (@Sendable (AIClientProgress) -> Void)? = nil
    ) async throws -> AICompletionResult {
        try validate(configuration)
        guard let url = configuration.chatCompletionsURL() else {
            throw AIClientError.invalidURL
        }
        let ownedSession = session == nil
        let clientSession = session ?? makeDefaultSession()
        defer {
            if ownedSession { clientSession.finishTasksAndInvalidate() }
        }

        var includeResponseFormat = true
        var includeStream = preferStreaming
        var includeStreamOptions = preferStreaming
        var includeDisableThinking = configuration.shouldDisableThinking

        for attempt in 0..<4 {
            do {
                return try await sendChatCompletion(
                    url: url,
                    configuration: configuration,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    includeResponseFormat: includeResponseFormat,
                    includeStream: includeStream,
                    includeStreamOptions: includeStreamOptions,
                    includeDisableThinking: includeDisableThinking,
                    maxTokens: maxTokens,
                    session: clientSession,
                    onProgress: onProgress
                )
            } catch let error as AIClientError {
                guard attempt < 3, case .httpError(let code, let detail) = error, (code == 400 || code == 422) else {
                    throw error
                }
                if includeStreamOptions && detail.localizedCaseInsensitiveContains("stream_options") {
                    includeStreamOptions = false
                    onProgress?(.retrying(reason: L("Server rejected stream_options — retrying cleanly…")))
                    continue
                }
                if includeDisableThinking && detail.localizedCaseInsensitiveContains("thinking") {
                    includeDisableThinking = false
                    onProgress?(.retrying(reason: L("Server rejected thinking parameter — retrying cleanly…")))
                    continue
                }
                if includeResponseFormat && (detail.localizedCaseInsensitiveContains("response_format") || detail.localizedCaseInsensitiveContains("json_object")) {
                    includeResponseFormat = false
                    onProgress?(.retrying(reason: L("Server rejected response_format — retrying cleanly…")))
                    continue
                }
                if includeStream && detail.localizedCaseInsensitiveContains("stream") {
                    includeStream = false
                    includeStreamOptions = false
                    onProgress?(.retrying(reason: L("Server rejected streaming — retrying in standard mode…")))
                    continue
                }
                throw error
            }
        }
        throw AIClientError.emptyResponse
    }

    private static func sendChatCompletion(
        url: URL,
        configuration: AIConfiguration,
        systemPrompt: String,
        userPrompt: String,
        includeResponseFormat: Bool,
        includeStream: Bool,
        includeStreamOptions: Bool,
        includeDisableThinking: Bool,
        maxTokens: Int?,
        session: URLSession,
        onProgress: (@Sendable (AIClientProgress) -> Void)?
    ) async throws -> AICompletionResult {
        let started = Date()
        let body = buildRequestBodyObject(
            configuration: configuration,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            includeResponseFormat: includeResponseFormat,
            includeStream: includeStream,
            includeStreamOptions: includeStreamOptions,
            includeDisableThinking: includeDisableThinking,
            maxTokens: maxTokens
        )
        let bodyData = try JSONSerialization.data(withJSONObject: body)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(includeStream ? "text/event-stream, application/json" : "application/json", forHTTPHeaderField: "Accept")
        if let key = configuration.trimmedAPIKey,
           configuration.isHostAllowedForPreset,
           configuration.isTransportAllowed {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = bodyData

        onProgress?(.connecting(url: url.absoluteString, payloadBytes: bodyData.count))

        let asyncBytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (asyncBytes, response) = try await session.bytes(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw AIClientError.cancelled
        } catch is CancellationError {
            throw AIClientError.cancelled
        } catch {
            throw AIClientError.networkError(redactSecret(error.localizedDescription, key: configuration.trimmedAPIKey))
        }

        guard let http = response as? HTTPURLResponse else {
            throw AIClientError.networkError(L("Unexpected response from server."))
        }
        if (300..<400).contains(http.statusCode) {
            throw AIClientError.redirectBlocked(configuration.endpointHost)
        }
        guard (200..<300).contains(http.statusCode) else {
            let errData = try await collectBoundedBytes(from: asyncBytes, maxBytes: maxErrorBodyBytes, apiKey: configuration.trimmedAPIKey)
            let detail = redactSecret(extractErrorMessage(from: errData), key: configuration.trimmedAPIKey)
            throw AIClientError.httpError(http.statusCode, detail)
        }

        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let expectsSSE = contentType.contains("text/event-stream")
        onProgress?(.connected(statusCode: http.statusCode, streaming: expectsSSE))

        if expectsSSE {
            return try await consumeSSEStream(
                bytes: asyncBytes,
                httpStatus: http.statusCode,
                endpointURL: url.absoluteString,
                configuration: configuration,
                requestBytes: bodyData.count,
                startedAt: started,
                onProgress: onProgress
            )
        }

        // Standard JSON response (or a server that returned SSE without setting text/event-stream).
        let data = try await collectBoundedBytes(from: asyncBytes, maxBytes: maxCompletionResponseBytes, apiKey: configuration.trimmedAPIKey)
        if let text = String(data: data, encoding: .utf8),
           text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("data:") {
            return try parseBufferedSSE(
                text: text,
                httpStatus: http.statusCode,
                endpointURL: url.absoluteString,
                configuration: configuration,
                requestBytes: bodyData.count,
                responseBytes: data.count,
                startedAt: started,
                onProgress: onProgress
            )
        }

        return try parseStandardCompletionJSON(
            data: data,
            httpStatus: http.statusCode,
            endpointURL: url.absoluteString,
            configuration: configuration,
            requestBytes: bodyData.count,
            startedAt: started,
            onProgress: onProgress
        )
    }

    private static func collectBoundedBytes(
        from asyncBytes: URLSession.AsyncBytes,
        maxBytes: Int,
        apiKey: String?
    ) async throws -> Data {
        var buffer = Data()
        buffer.reserveCapacity(min(maxBytes, 16_384))
        do {
            for try await byte in asyncBytes {
                try Task.checkCancellation()
                if buffer.count >= maxBytes {
                    throw AIClientError.responseTooLarge(maxBytes)
                }
                buffer.append(byte)
            }
        } catch let error as AIClientError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw AIClientError.cancelled
        } catch is CancellationError {
            throw AIClientError.cancelled
        } catch {
            throw AIClientError.networkError(redactSecret(error.localizedDescription, key: apiKey))
        }
        return buffer
    }

    private static func consumeSSEStream(
        bytes: URLSession.AsyncBytes,
        httpStatus: Int,
        endpointURL: String,
        configuration: AIConfiguration,
        requestBytes: Int,
        startedAt: Date,
        onProgress: (@Sendable (AIClientProgress) -> Void)?
    ) async throws -> AICompletionResult {
        var totalBytes = 0
        var lineBuffer: [UInt8] = []
        lineBuffer.reserveCapacity(1024)

        var contentBuffer = ""
        var reasoningBuffer = ""
        var modelUsed = configuration.trimmedModel
        var promptTokens: Int?
        var completionTokens: Int?
        var lastProgressEmit = Date.distantPast
        var streamError: AIClientError?

        func processLine(_ rawLine: String) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix(":") else { return }
            guard trimmed.hasPrefix("data:") else { return }
            let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty || payload == "[DONE]" { return }

            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return
            }
            if let errObj = obj["error"] as? [String: Any], let msg = errObj["message"] as? String {
                let clean = redactSecret(String(msg.prefix(240)), key: configuration.trimmedAPIKey)
                streamError = .httpError(httpStatus, clean)
                return
            }
            if let model = obj["model"] as? String, !model.isEmpty {
                modelUsed = model
            }
            if let usage = obj["usage"] as? [String: Any] {
                if let p = usage["prompt_tokens"] as? Int { promptTokens = p }
                if let c = usage["completion_tokens"] as? Int { completionTokens = c }
            }
            if let choices = obj["choices"] as? [[String: Any]], let first = choices.first {
                let delta = (first["delta"] as? [String: Any]) ?? (first["message"] as? [String: Any])
                if let delta {
                    if let r = delta["reasoning_content"] as? String, !r.isEmpty {
                        reasoningBuffer += r
                    }
                    let piece = extractMessageContent(delta["content"])
                    if !piece.isEmpty {
                        contentBuffer += piece
                    }
                }
            }
            if contentBuffer.count + reasoningBuffer.count > maxCompletionContentChars {
                streamError = .responseTooLarge(maxCompletionContentChars)
                return
            }

            let now = Date()
            if now.timeIntervalSince(lastProgressEmit) >= 0.18 {
                lastProgressEmit = now
                emitStreamSnapshot(content: contentBuffer, reasoning: reasoningBuffer, onProgress: onProgress)
            }
        }

        do {
            for try await byte in bytes {
                try Task.checkCancellation()
                totalBytes += 1
                if totalBytes > maxCompletionResponseBytes {
                    throw AIClientError.responseTooLarge(maxCompletionResponseBytes)
                }
                if byte == 0x0A { // '\n'
                    if let line = String(bytes: lineBuffer, encoding: .utf8) {
                        processLine(line)
                    }
                    lineBuffer.removeAll(keepingCapacity: true)
                    if let streamError {
                        throw streamError
                    }
                } else if byte != 0x0D { // ignore '\r'
                    lineBuffer.append(byte)
                }
            }
            if !lineBuffer.isEmpty, let trailing = String(bytes: lineBuffer, encoding: .utf8) {
                processLine(trailing)
            }
            if let streamError {
                throw streamError
            }
        } catch let error as AIClientError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw AIClientError.cancelled
        } catch is CancellationError {
            throw AIClientError.cancelled
        } catch {
            throw AIClientError.networkError(redactSecret(error.localizedDescription, key: configuration.trimmedAPIKey))
        }

        emitStreamSnapshot(content: contentBuffer, reasoning: reasoningBuffer, onProgress: onProgress)

        guard !contentBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIClientError.emptyResponse
        }
        guard let extracted = extractJSONObject(from: contentBuffer) else {
            throw AIClientError.invalidJSON(L("No JSON object found in model reply."))
        }
        return AICompletionResult(
            rawText: contentBuffer,
            reasoningText: reasoningBuffer,
            jsonText: extracted,
            modelUsed: modelUsed,
            endpointURL: endpointURL,
            httpStatus: httpStatus,
            wasStreaming: true,
            elapsedSeconds: Date().timeIntervalSince(startedAt),
            requestBytes: requestBytes,
            responseBytes: totalBytes,
            promptTokens: promptTokens,
            completionTokens: completionTokens
        )
    }

    private static func parseBufferedSSE(
        text: String,
        httpStatus: Int,
        endpointURL: String,
        configuration: AIConfiguration,
        requestBytes: Int,
        responseBytes: Int,
        startedAt: Date,
        onProgress: (@Sendable (AIClientProgress) -> Void)?
    ) throws -> AICompletionResult {
        var contentBuffer = ""
        var reasoningBuffer = ""
        var modelUsed = configuration.trimmedModel
        var promptTokens: Int?
        var completionTokens: Int?

        for rawLine in text.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }
            let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload.isEmpty || payload == "[DONE]" { continue }
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let errObj = obj["error"] as? [String: Any], let msg = errObj["message"] as? String {
                throw AIClientError.httpError(httpStatus, redactSecret(String(msg.prefix(240)), key: configuration.trimmedAPIKey))
            }
            if let model = obj["model"] as? String, !model.isEmpty { modelUsed = model }
            if let usage = obj["usage"] as? [String: Any] {
                if let p = usage["prompt_tokens"] as? Int { promptTokens = p }
                if let c = usage["completion_tokens"] as? Int { completionTokens = c }
            }
            if let choices = obj["choices"] as? [[String: Any]], let first = choices.first,
               let delta = (first["delta"] as? [String: Any]) ?? (first["message"] as? [String: Any]) {
                if let r = delta["reasoning_content"] as? String { reasoningBuffer += r }
                contentBuffer += extractMessageContent(delta["content"])
            }
            if contentBuffer.count + reasoningBuffer.count > maxCompletionContentChars {
                throw AIClientError.responseTooLarge(maxCompletionContentChars)
            }
        }
        emitStreamSnapshot(content: contentBuffer, reasoning: reasoningBuffer, onProgress: onProgress)
        guard !contentBuffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIClientError.emptyResponse
        }
        guard let extracted = extractJSONObject(from: contentBuffer) else {
            throw AIClientError.invalidJSON(L("No JSON object found in model reply."))
        }
        return AICompletionResult(
            rawText: contentBuffer,
            reasoningText: reasoningBuffer,
            jsonText: extracted,
            modelUsed: modelUsed,
            endpointURL: endpointURL,
            httpStatus: httpStatus,
            wasStreaming: true,
            elapsedSeconds: Date().timeIntervalSince(startedAt),
            requestBytes: requestBytes,
            responseBytes: responseBytes,
            promptTokens: promptTokens,
            completionTokens: completionTokens
        )
    }

    private static func parseStandardCompletionJSON(
        data: Data,
        httpStatus: Int,
        endpointURL: String,
        configuration: AIConfiguration,
        requestBytes: Int,
        startedAt: Date,
        onProgress: (@Sendable (AIClientProgress) -> Void)?
    ) throws -> AICompletionResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any] else {
            throw AIClientError.invalidJSON(L("Missing choices payload."))
        }

        let rawContent = extractMessageContent(message["content"])
        let reasoning = (message["reasoning_content"] as? String) ?? ""
        emitStreamSnapshot(content: rawContent, reasoning: reasoning, onProgress: onProgress)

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
            reasoningText: reasoning,
            jsonText: extracted,
            modelUsed: modelUsed,
            endpointURL: endpointURL,
            httpStatus: httpStatus,
            wasStreaming: false,
            elapsedSeconds: Date().timeIntervalSince(startedAt),
            requestBytes: requestBytes,
            responseBytes: data.count,
            promptTokens: usage?["prompt_tokens"] as? Int,
            completionTokens: usage?["completion_tokens"] as? Int
        )
    }

    private static func emitStreamSnapshot(
        content: String,
        reasoning: String,
        onProgress: (@Sendable (AIClientProgress) -> Void)?
    ) {
        guard let onProgress else { return }
        if !content.isEmpty {
            let (opsCount, folders) = inspectStreamingOperations(in: content)
            onProgress(.receiving(characters: content.count, detectedOperations: opsCount, detectedFolders: folders))
        } else if !reasoning.isEmpty {
            let cleanPreview = reasoning
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            onProgress(.reasoning(characters: reasoning.count, preview: String(cleanPreview.suffix(120))))
        }
    }

    /// Lightweight live parser for in-flight JSON streams to report drafted moves and target folders.
    static func inspectStreamingOperations(in text: String) -> (count: Int, folders: [String]) {
        guard let regex = try? NSRegularExpression(pattern: #""targetFolder"\s*:\s*"([^"\\]{1,80})""#) else {
            return (0, [])
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: range)
        var seen = Set<String>()
        var folders: [String] = []
        for match in matches {
            if match.numberOfRanges >= 2, let r = Range(match.range(at: 1), in: text) {
                let raw = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty, seen.insert(raw.lowercased()).inserted {
                    folders.append(raw)
                    if folders.count >= 12 { break }
                }
            }
        }
        return (matches.count, folders)
    }

    static func fetchAvailableModels(
        configuration: AIConfiguration,
        session: URLSession? = nil
    ) async throws -> [String] {
        guard configuration.parsedBaseURL != nil else { throw AIClientError.invalidURL }
        guard configuration.isTransportAllowed else { throw AIClientError.insecureEndpoint }
        guard configuration.isHostAllowedForPreset else {
            throw AIClientError.hostMismatchForPreset(configuration.preset.pinnedHost ?? "", configuration.endpointHost)
        }
        let ownedSession = session == nil
        let clientSession = session ?? makeDefaultSession(timeout: 15)
        defer {
            if ownedSession { clientSession.finishTasksAndInvalidate() }
        }

        if let modelsURL = configuration.modelsListURL() {
            var request = URLRequest(url: modelsURL)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if let key = configuration.trimmedAPIKey,
               configuration.isHostAllowedForPreset,
               configuration.isTransportAllowed {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            do {
                let (asyncBytes, response) = try await clientSession.bytes(for: request)
                if let http = response as? HTTPURLResponse {
                    if (300..<400).contains(http.statusCode) {
                        throw AIClientError.redirectBlocked(configuration.endpointHost)
                    }
                    if http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 429 {
                        let errData = (try? await collectBoundedBytes(from: asyncBytes, maxBytes: maxErrorBodyBytes, apiKey: configuration.trimmedAPIKey)) ?? Data()
                        let detail = redactSecret(extractErrorMessage(from: errData), key: configuration.trimmedAPIKey)
                        throw AIClientError.httpError(http.statusCode, detail)
                    }
                    if (200..<300).contains(http.statusCode),
                       let data = try? await collectBoundedBytes(from: asyncBytes, maxBytes: maxModelsResponseBytes, apiKey: configuration.trimmedAPIKey),
                       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let items = root["data"] as? [[String: Any]] {
                        let ids = items.compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
                        if !ids.isEmpty { return ids.sorted() }
                    } else if !configuration.isLocalEndpoint && !(200..<300).contains(http.statusCode) {
                        let errData = (try? await collectBoundedBytes(from: asyncBytes, maxBytes: maxErrorBodyBytes, apiKey: configuration.trimmedAPIKey)) ?? Data()
                        let detail = redactSecret(extractErrorMessage(from: errData), key: configuration.trimmedAPIKey)
                        throw AIClientError.httpError(http.statusCode, detail)
                    }
                }
            } catch let error as AIClientError {
                throw error
            } catch {
                if !configuration.isLocalEndpoint {
                    throw AIClientError.networkError(redactSecret(error.localizedDescription, key: configuration.trimmedAPIKey))
                }
            }
        }

        if let tagsURL = configuration.ollamaTagsURL() {
            var request = URLRequest(url: tagsURL)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            do {
                let (asyncBytes, response) = try await clientSession.bytes(for: request)
                if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    let data = try await collectBoundedBytes(from: asyncBytes, maxBytes: maxModelsResponseBytes, apiKey: configuration.trimmedAPIKey)
                    if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let models = root["models"] as? [[String: Any]] {
                        return models.compactMap { $0["name"] as? String }.filter { !$0.isEmpty }.sorted()
                    }
                }
            } catch let error as AIClientError {
                throw error
            } catch {
                throw AIClientError.networkError(redactSecret(error.localizedDescription, key: configuration.trimmedAPIKey))
            }
        }

        throw AIClientError.networkError(L("Could not list models from %@.", configuration.endpointHost))
    }

    static func testConnection(
        configuration: AIConfiguration,
        session: URLSession? = nil
    ) async throws -> String {
        try validate(configuration)
        let ownedSession = session == nil
        let clientSession = session ?? makeDefaultSession(timeout: 25)
        defer {
            if ownedSession { clientSession.finishTasksAndInvalidate() }
        }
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
            maxTokens: 256,
            preferStreaming: false,
            session: clientSession
        )
        return L("Connected to %@ (%@ · %@).", configuration.endpointHost, result.modelUsed, Fmt.duration(result.elapsedSeconds))
    }

    // MARK: Parsing & redaction helpers

    static func redactSecret(_ text: String, key: String?) -> String {
        guard let key, key.count >= 6 else { return text }
        return text.replacingOccurrences(of: key, with: "[REDACTED]")
    }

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
    var aiKeyHostScope: String? {
        guard aiProviderPreset == .custom else { return nil }
        return AIConfiguration(preset: aiProviderPreset, baseURL: aiBaseURL, model: aiModel, apiKey: nil).normalizedHost
    }

    /// Fast, Keychain-free endpoint configuration for SwiftUI views, badges and previews.
    /// Never invokes `SecItemCopyMatching` so redraws never block the main thread or trigger Keychain prompts.
    var aiEndpointConfiguration: AIConfiguration {
        AIConfiguration(
            preset: aiProviderPreset,
            baseURL: aiBaseURL,
            model: aiModel,
            apiKey: nil,
            customInstructions: aiCustomInstructions
        )
    }

    /// Cached Keychain key-existence check (`kSecReturnAttributes` only — never decrypts the key).
    var aiHasStoredKey: Bool {
        let base = aiEndpointConfiguration
        guard base.isHostAllowedForPreset else { return false }
        return AIKeychainStore.hasKey(for: aiProviderPreset, host: base.keychainHostScope)
    }

    /// Full AI configuration including the decrypted Keychain API key.
    /// Call only immediately before sending a network request or testing a connection.
    var aiConfiguration: AIConfiguration {
        let base = aiEndpointConfiguration
        let storedKey: String? = base.isHostAllowedForPreset
            ? AIKeychainStore.loadKey(for: aiProviderPreset, host: base.keychainHostScope)
            : nil
        return AIConfiguration(
            preset: aiProviderPreset,
            baseURL: aiBaseURL,
            model: aiModel,
            apiKey: storedKey,
            customInstructions: aiCustomInstructions
        )
    }

    func applyAIPreset(_ preset: AIProviderPreset) {
        aiProviderPreset = preset
        aiBaseURL = preset.defaultBaseURL
        aiModel = preset.defaultModel
    }
}
