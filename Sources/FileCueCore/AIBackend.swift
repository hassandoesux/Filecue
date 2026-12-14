import Foundation

/// Something that can answer with one JSON object: FileCue's private AI, or a cloud
/// provider with the person's own key.
public protocol AIBackend: Sendable {
    /// True when nothing leaves this Mac.
    var isLocal: Bool { get }
    /// "Private AI", "Anthropic", "OpenAI"
    var providerName: String { get }
    func json(system: String, user: String, schemaJSON: String) async throws -> Data
}

public struct LocalBackend: AIBackend {
    public let client: OllamaClient
    public let model: String

    public init(client: OllamaClient, model: String) {
        self.client = client
        self.model = model
    }

    public var isLocal: Bool { true }
    public var providerName: String { "Private AI" }

    public func json(system: String, user: String, schemaJSON: String) async throws -> Data {
        try await client.json(system: system, user: user, schemaJSON: schemaJSON, model: model)
    }
}

public enum CloudProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case anthropic, openai, gemini
    public var id: Self { self }

    public var displayName: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        }
    }

    /// Used until the key check picks a newer model from the account's own list.
    public var defaultModel: String {
        switch self {
        case .anthropic: return "claude-haiku-4-5"
        case .openai: return "gpt-5.4-mini"
        case .gemini: return "gemini-flash-latest"
        }
    }

    /// Where people get a key.
    public var keysPage: URL {
        switch self {
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")!
        case .openai: return URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")!
        }
    }
}

public enum CloudError: Error, LocalizedError, Equatable {
    case invalidKey
    case rateLimited
    case noCredit
    case unavailable(String)
    case badAnswer

    public var errorDescription: String? {
        switch self {
        case .invalidKey: return "The key wasn't accepted. Check it in Settings › AI."
        case .rateLimited: return "The provider asked FileCue to slow down. Try again in a minute."
        case .noCredit: return "The account for this key is out of credit."
        case .unavailable(let message): return message
        case .badAnswer: return "The answer came back in a form FileCue couldn't read."
        }
    }
}

/// Anthropic or OpenAI, called with the person's own key. Only what the caller passes is sent.
public struct CloudBackend: AIBackend {
    public let provider: CloudProvider
    public let key: String
    public let model: String
    public let session: URLSession

    public init(provider: CloudProvider, key: String, model: String, session: URLSession = .shared) {
        self.provider = provider
        self.key = key
        self.model = model.isEmpty ? provider.defaultModel : model
        self.session = session
    }

    public var isLocal: Bool { false }
    public var providerName: String { provider.displayName }

    public func json(system: String, user: String, schemaJSON: String) async throws -> Data {
        let instruction = system + "\nReply with one JSON object matching this schema, and nothing else: " + schemaJSON
        var request: URLRequest
        switch provider {
        case .anthropic:
            request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": model, "max_tokens": 600, "system": instruction,
                "messages": [["role": "user", "content": user]],
            ])
        case .openai:
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "model": model,
                "response_format": ["type": "json_object"],
                "messages": [["role": "system", "content": instruction], ["role": "user", "content": user]],
            ])
        case .gemini:
            let name = model.hasPrefix("models/") ? String(model.dropFirst(7)) : model
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encoded):generateContent")!)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "systemInstruction": ["parts": [["text": instruction]]],
                "contents": [["role": "user", "parts": [["text": user]]]],
                "generationConfig": ["responseMimeType": "application/json"],
            ])
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await send(request)
        try Self.check(response, data)
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let text: String?
        switch provider {
        case .anthropic:
            text = ((object?["content"] as? [[String: Any]])?.first { $0["type"] as? String == "text" })?["text"] as? String
        case .openai:
            text = (((object?["choices"] as? [[String: Any]])?.first)?["message"] as? [String: Any])?["content"] as? String
        case .gemini:
            let parts = (((object?["candidates"] as? [[String: Any]])?.first)?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
            text = parts?.compactMap { $0["text"] as? String }.joined()
        }
        guard let text, let json = JSONText.firstObject(in: text) else { throw CloudError.badAnswer }
        return json
    }

    /// Checks the key with a request that sends none of the person's files.
    /// For Gemini, returns the newest Flash model the key can use.
    @discardableResult
    public func validate() async throws -> String? {
        var request: URLRequest
        switch provider {
        case .gemini:
            request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200")!)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .anthropic:
            request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=1")!)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openai:
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 20
        let (data, response) = try await send(request)
        try Self.check(response, data)
        guard provider == .gemini else { return nil }
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let models = (object?["models"] as? [[String: Any]] ?? []).compactMap { model -> (String, [String])? in
            guard let name = model["name"] as? String else { return nil }
            return (name, model["supportedGenerationMethods"] as? [String] ?? [])
        }
        return Self.newestFlash(models)
    }

    /// "models/gemini-3.8-flash" over "models/gemini-3.5-flash"; skips lite, image, audio and preview variants.
    public static func newestFlash(_ models: [(name: String, methods: [String])]) -> String? {
        let candidates = models.compactMap { model -> (String, [Int])? in
            let name = model.name.hasPrefix("models/") ? String(model.name.dropFirst(7)) : model.name
            guard model.methods.contains("generateContent"), name.hasPrefix("gemini-"), name.contains("flash"),
                  !["lite", "image", "tts", "audio", "live", "preview", "exp", "thinking", "8b"].contains(where: name.contains)
            else { return nil }
            let version = name.dropFirst("gemini-".count).prefix { $0.isNumber || $0 == "." }
            let numbers = version.split(separator: ".").compactMap { Int($0) }
            guard !numbers.isEmpty else { return nil }
            return (name, numbers)
        }
        return candidates.max { a, b in a.1.lexicographicallyPrecedes(b.1) }?.0
    }

    private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw CloudError.unavailable("FileCue couldn't reach \(provider.displayName). Check your internet connection.")
        }
    }

    static func check(_ response: URLResponse, _ data: Data) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: return
        case 401, 403: throw CloudError.invalidKey
        case 402: throw CloudError.noCredit
        case 429: throw CloudError.rateLimited
        default:
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = ((object?["error"] as? [String: Any])?["message"] as? String) ?? "The provider answered with error \(code)."
            if message.lowercased().contains("credit") || message.lowercased().contains("quota") { throw CloudError.noCredit }
            throw CloudError.unavailable(message)
        }
    }
}

public enum JSONText {
    /// The first complete {...} object in a reply that may have words around it.
    public static func firstObject(in text: String) -> Data? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while index < text.endIndex {
            let char = text[index]
            if inString {
                if escaped { escaped = false }
                else if char == "\\" { escaped = true }
                else if char == "\"" { inString = false }
            } else if char == "\"" {
                inString = true
            } else if char == "{" {
                depth += 1
            } else if char == "}" {
                depth -= 1
                if depth == 0 {
                    let data = Data(text[start...index].utf8)
                    return (try? JSONSerialization.jsonObject(with: data)) != nil ? data : nil
                }
            }
            index = text.index(after: index)
        }
        return nil
    }
}

// MARK: - Reading descriptions with any backend

public enum CueReading {
    public static func interpret(_ text: String, backend: AIBackend, folders: [String], rules: CueQuery,
                                 now: Date = Date(), calendar: Calendar = .current) async throws -> CueQuery {
        let data = try await backend.json(
            system: CuePrompt.system(today: now, calendar: calendar, folders: folders),
            user: text, schemaJSON: CuePrompt.schemaJSON())
        guard var query = CuePrompt.parse(data, text: text, rules: rules, folders: folders, calendar: calendar) else {
            throw CloudError.badAnswer
        }
        query.reader = backend.isLocal ? .privateAI : .cloud
        return query
    }
}

// MARK: - Answering questions

/// A one-sentence answer read from the person's files, with where it came from.
public struct CueAnswer: Equatable, Sendable {
    public var text: String
    public var source: ContentChunk?
    /// The words in the file that answer it.
    public var quote: String?
}

public enum CueAnswering {
    static let questionStarts: Set<String> = [
        "how", "what", "whats", "what's", "when", "which", "who", "whom", "whose", "where", "why",
        "did", "do", "does", "is", "are", "was", "were", "can", "could", "should", "has", "have", "had", "will",
    ]

    /// "How much did I pay…?", "What's my car's VIN" — questions get an answer, not just files.
    public static func isQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("?") { return true }
        guard let first = trimmed.split(separator: " ").first else { return false }
        return questionStarts.contains(NameMatcher.fold(String(first)))
            && trimmed.split(separator: " ").count >= 3
    }

    /// Words to look up in the content index: the reading's words plus the question's own.
    /// Words that every money or count question has; they find the wrong files.
    static let generic: Set<String> = ["much", "many", "pay", "paid", "total", "amount", "number", "price", "cost",
                                       "buy", "bought", "get", "got", "give", "gave", "last", "year", "time"]

    public static func searchTerms(for question: String, reading: CueQuery) -> [String] {
        var terms: [String] = []
        func add(_ raw: String) {
            let word = RuleReader.singular(NameMatcher.fold(raw))
            guard word.count >= 2, !RuleReader.stopwords.contains(word), !questionStarts.contains(word),
                  !generic.contains(word), !terms.contains(word) else { return }
            terms.append(word)
        }
        for phrase in reading.mentions { add(phrase) }
        for word in reading.keywords { add(word) }
        for word in RuleReader.words(question) where word.count >= 3 || word.contains(where: \.isNumber) { add(word) }
        if terms.isEmpty {
            // Nothing specific: fall back to the general words after all.
            for word in RuleReader.words(question) {
                let folded = NameMatcher.fold(word)
                if word.count >= 3 && !RuleReader.stopwords.contains(folded) && !terms.contains(folded) { terms.append(folded) }
            }
        }
        return Array(terms.prefix(8))
    }

    public static func system() -> String {
        """
        You answer questions about a person's own files, using only the numbered excerpts given.
        Reply with JSON only: {"answer": "...", "source": N, "quote": "..."}.
        - answer: one short sentence that answers every part of the question directly, with the exact figures, dates or names. Speak to the person as "you" ("You paid…").
        - source: the number of the excerpt the answer comes from.
        - quote: the few words from that excerpt that show it (at most 20 words, copied exactly).
        If the excerpts don't answer the question, reply {"answer": "", "source": 0, "quote": ""}. Never guess.
        """
    }

    public static func user(question: String, excerpts: [ContentChunk]) -> String {
        var text = "Question: \(question)\n\nExcerpts:\n"
        for (index, chunk) in excerpts.enumerated() {
            let page = chunk.page.map { ", page \($0)" } ?? ""
            text += "[\(index + 1)] \(chunk.name)\(page):\n\(chunk.text.prefix(1_400))\n\n"
        }
        return text
    }

    public static let schemaJSON = #"{"type":"object","properties":{"answer":{"type":"string"},"source":{"type":"integer"},"quote":{"type":"string"}},"required":["answer","source","quote"]}"#

    public static func parse(_ data: Data, excerpts: [ContentChunk]) -> CueAnswer? {
        struct Reply: Decodable {
            let answer: String
            let source: Int?
            let quote: String?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return nil }
        let text = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let number = reply.source, excerpts.indices.contains(number - 1) else { return nil }
        let source = excerpts[number - 1]
        var quote = reply.quote?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
        // Keep the quote only if it really is in the excerpt.
        if let q = quote, !NameMatcher.fold(source.text).contains(NameMatcher.fold(q).prefix(40)) { quote = nil }
        return CueAnswer(text: text, source: source, quote: quote?.isEmpty == true ? nil : quote)
    }

    // MARK: Summaries

    public static func summarySystem() -> String {
        """
        You summarise one file for its owner in at most two short sentences: what it is, and the key facts
        (who, amounts, dates). Reply with JSON only: {"summary": "..."}. If the text is empty or unreadable, reply {"summary": ""}.
        """
    }

    public static let summarySchemaJSON = #"{"type":"object","properties":{"summary":{"type":"string"}},"required":["summary"]}"#

    public static func parseSummary(_ data: Data) -> String? {
        struct Reply: Decodable { let summary: String }
        let text = (try? JSONDecoder().decode(Reply.self, from: data))?.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}
