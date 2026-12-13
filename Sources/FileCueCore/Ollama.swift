import Foundation

/// Talks to Ollama on this Mac (127.0.0.1:11434). Nothing here reaches the internet,
/// except a model download, which Ollama itself fetches when asked.
public struct OllamaClient: Sendable {
    public struct Model: Decodable, Equatable, Sendable {
        public let name: String
        public let size: Int64?
    }

    public struct PullProgress: Equatable, Sendable {
        public var completed: Int64
        public var total: Int64
        public var status: String
    }

    public enum Failure: Error, LocalizedError, Equatable {
        case notRunning
        case badAnswer
        case server(String)

        public var errorDescription: String? {
            switch self {
            case .notRunning: return "Ollama isn't running."
            case .badAnswer: return "The private AI gave an answer FileCue couldn't read."
            case .server(let message): return message
            }
        }
    }

    public let baseURL: URL
    public let session: URLSession

    public init(baseURL: URL = URL(string: "http://127.0.0.1:11434")!, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    /// The default model: small, fast on Apple silicon, and good at following a JSON format.
    public static let defaultModel = "qwen2.5:3b"
    /// Roughly what the default model takes on disk, shown before downloading.
    public static let defaultModelBytes: Int64 = 1_930_000_000

    public static let installLocations = [
        "/Applications/Ollama.app", "~/Applications/Ollama.app",
        "/opt/homebrew/bin/ollama", "/usr/local/bin/ollama",
    ].map { NSString(string: $0).expandingTildeInPath }

    public static var installedPath: String? {
        installLocations.first { FileManager.default.fileExists(atPath: $0) }
    }

    /// Installed models, or nil if Ollama isn't answering.
    public func models() async -> [Model]? {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/tags"))
        request.timeoutInterval = 2
        struct Tags: Decodable { let models: [Model] }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let tags = try? JSONDecoder().decode(Tags.self, from: data) else { return nil }
        return tags.models
    }

    public static func matches(_ installed: String, _ wanted: String) -> Bool {
        installed == wanted || installed == wanted + ":latest" || installed + ":latest" == wanted
    }

    /// Downloads a model, reporting progress until Ollama says it's done.
    public func pull(_ model: String, progress: @Sendable (PullProgress) async -> Void) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/pull"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60 * 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": true])

        let bytes: URLSession.AsyncBytes
        do {
            let result = try await session.bytes(for: request)
            bytes = result.0
        } catch {
            throw Failure.notRunning
        }
        struct Line: Decodable {
            let status: String?
            let digest: String?
            let total: Int64?
            let completed: Int64?
            let error: String?
        }
        var layers: [String: (Int64, Int64)] = [:]
        for try await raw in bytes.lines {
            try Task.checkCancellation()
            guard let line = try? JSONDecoder().decode(Line.self, from: Data(raw.utf8)) else { continue }
            if let error = line.error { throw Failure.server(error) }
            if let digest = line.digest, let total = line.total {
                layers[digest] = (line.completed ?? 0, total)
            }
            let completed = layers.values.reduce(0) { $0 + $1.0 }
            let total = layers.values.reduce(0) { $0 + $1.1 }
            await progress(PullProgress(completed: completed, total: total, status: line.status ?? ""))
            if line.status == "success" { return }
        }
    }

    public func delete(_ model: String) async throws {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/delete"))
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model])
        let (_, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 && code != 404 { throw Failure.server("Ollama couldn't remove the model (\(code)).") }
    }

    /// Reads a description into filters with the model, checked and merged with the rules.
    public func interpret(_ text: String, model: String, folders: [String], rules: CueQuery,
                          now: Date = Date(), calendar: Calendar = .current) async throws -> CueQuery {
        let schema = try JSONSerialization.jsonObject(with: Data(CuePrompt.schemaJSON().utf8))
        let body: [String: Any] = [
            "model": model,
            "stream": false,
            "format": schema,
            "keep_alive": "15m",
            "options": ["temperature": 0],
            "messages": [
                ["role": "system", "content": CuePrompt.system(today: now, calendar: calendar, folders: folders)],
                ["role": "user", "content": text],
            ],
        ]
        var request = URLRequest(url: baseURL.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            let result = try await session.data(for: request)
            data = result.0
            response = result.1
        } catch let error as URLError where error.code == .cannotConnectToHost || error.code == .networkConnectionLost {
            throw Failure.notRunning
        }
        struct Reply: Decodable {
            struct Message: Decodable { let content: String }
            let message: Message?
            let error: String?
        }
        let reply = try? JSONDecoder().decode(Reply.self, from: data)
        if let error = reply?.error { throw Failure.server(error) }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let content = reply?.message?.content,
              let query = CuePrompt.parse(Data(content.utf8), text: text, rules: rules, folders: folders, calendar: calendar)
        else { throw Failure.badAnswer }
        return query
    }
}

/// Finds files whose contents mention a word, using the Spotlight index macOS already keeps.
public enum SpotlightSearch {
    public static func paths(containing term: String, in roots: [String], timeout: TimeInterval = 6) -> Set<String> {
        let cleaned = term.filter { !"\"\\*'".contains($0) }.trimmingCharacters(in: .whitespaces)
        guard cleaned.count >= 2, FileManager.default.isExecutableFile(atPath: "/usr/bin/mdfind") else { return [] }
        let query = "kMDItemTextContent == \"*\(cleaned)*\"cd"
        var found = Set<String>()
        for root in roots {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
            process.arguments = ["-onlyin", root, query]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { continue }
            let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            deadline.cancel()
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                found.insert(String(line))
            }
        }
        return found
    }

    /// Content hits for every term of a query, keyed the way CueMatcher expects.
    public static func hits(for query: CueQuery, roots: [String]) -> [String: Set<String>] {
        var hits: [String: Set<String>] = [:]
        for term in CueMatcher.contentTerms(for: query) where hits[term] == nil {
            hits[term] = paths(containing: term, in: roots)
        }
        return hits
    }
}
