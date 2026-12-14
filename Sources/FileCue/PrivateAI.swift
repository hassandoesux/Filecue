import AppKit
import FileCueCore
import Observation

/// Which AI Ask Cue uses to read descriptions. Search by name never uses AI.
enum AIMode: String, CaseIterable, Identifiable {
    case privateAI
    case ownKey
    case off
    var id: Self { self }

    var title: String {
        switch self {
        case .privateAI: return "Private AI on this Mac"
        case .ownKey: return "Your own API key"
        case .off: return "No AI"
        }
    }

    var detail: String {
        switch self {
        case .privateAI: return "Built into FileCue. Nothing leaves your Mac. Downloads a model of about 1.9 GB once."
        case .ownKey: return "Anthropic, OpenAI or Google Gemini, for harder questions. FileCue shows what will be sent and asks first."
        case .off: return "Ask Cue reads your words with simple rules for dates, kinds and folders."
        }
    }
}

/// The AI engine that ships inside FileCue.app (Ollama's command-line server).
/// FileCue runs its own copy on its own port, with models in its own folder,
/// so it never touches an Ollama the person may have installed separately.
final class AIEngine: @unchecked Sendable {
    static let shared = AIEngine()
    static let port = 11435

    private let lock = NSLock()
    private var process: Process?

    /// Contents/Helpers/ollama/ollama, when FileCue runs as a built app.
    static var bundledExecutable: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ollama/ollama")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    static var supportDirectory: URL {
        LibraryStore.standard.fileURL.deletingLastPathComponent()
    }

    static var modelsDirectory: URL { supportDirectory.appendingPathComponent("Models", isDirectory: true) }
    static var logFile: URL { supportDirectory.appendingPathComponent("ai-engine.log") }

    var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return process?.isRunning == true
    }

    func start() throws {
        lock.lock(); defer { lock.unlock() }
        guard process?.isRunning != true, let executable = Self.bundledExecutable else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: Self.modelsDirectory, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: Self.logFile.path) { fm.createFile(atPath: Self.logFile.path, contents: nil) }
        let log = try FileHandle(forWritingTo: Self.logFile)
        log.seekToEndOfFile()

        let process = Process()
        process.executableURL = executable
        process.arguments = ["serve"]
        var environment = ProcessInfo.processInfo.environment
        environment["OLLAMA_HOST"] = "127.0.0.1:\(Self.port)"
        environment["OLLAMA_MODELS"] = Self.modelsDirectory.path
        environment["OLLAMA_KEEP_ALIVE"] = "15m"
        environment["OLLAMA_NOHISTORY"] = "1"
        process.environment = environment
        process.standardOutput = log
        process.standardError = log
        try process.run()
        self.process = process
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        if process?.isRunning == true { process?.terminate() }
        process = nil
    }
}

/// The private AI's setup state, and the actions that move it along.
@MainActor
@Observable
final class PrivateAI {
    enum Status: Equatable {
        case checking
        /// FileCue's built-in engine is starting.
        case starting
        /// No built-in engine (a development build) and no Ollama on this Mac.
        case notInstalled
        /// No built-in engine, and Ollama is installed but closed.
        case notRunning
        /// The engine runs, but the model isn't downloaded yet.
        case needsModel
        case downloading(completed: Int64, total: Int64)
        case ready(diskBytes: Int64?)
        case failed(String)

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    private(set) var status: Status = .checking
    let model: String
    /// True when the engine ships inside FileCue.app.
    let isBuiltIn: Bool
    private let client: OllamaClient
    private var download: Task<Void, Never>?

    /// Off after the person cancels a download, so it doesn't start again by itself.
    var autoDownload: Bool {
        get { UserDefaults.standard.object(forKey: "aiAutoDownload") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "aiAutoDownload") }
    }

    init() {
        model = UserDefaults.standard.string(forKey: "aiModel") ?? OllamaClient.defaultModel
        isBuiltIn = AIEngine.bundledExecutable != nil
        let port = isBuiltIn ? AIEngine.port : 11434
        client = OllamaClient(baseURL: URL(string: "http://127.0.0.1:\(port)")!)
    }

    var isDownloading: Bool {
        if case .downloading = status { return true }
        return false
    }

    /// Checks the engine and model; starts the built-in engine if needed, and the
    /// first-time model download when `downloadIfNeeded` is set.
    func refresh(downloadIfNeeded: Bool = false) async {
        guard !isDownloading else { return }
        var models = await client.models()
        if models == nil && isBuiltIn {
            status = .starting
            do {
                try AIEngine.shared.start()
            } catch {
                status = .failed("FileCue's AI engine couldn't start: \(error.localizedDescription)")
                return
            }
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(500))
                models = await client.models()
                if models != nil { break }
            }
        }
        guard let models else {
            if isBuiltIn {
                status = .failed("FileCue's AI engine didn't start. Press Check Again, or restart FileCue.")
            } else {
                status = OllamaClient.installedPath == nil ? .notInstalled : .notRunning
            }
            return
        }
        if let installed = models.first(where: { OllamaClient.matches($0.name, model) }) {
            status = .ready(diskBytes: installed.size)
        } else {
            status = .needsModel
            if downloadIfNeeded && autoDownload { downloadModel() }
        }
    }

    func getOllama() {
        if let url = URL(string: "https://ollama.com/download/mac") {
            NSWorkspace.shared.open(url)
        }
    }

    /// For development builds without the built-in engine: opens a separately installed Ollama.
    func startOllama() async {
        guard let path = OllamaClient.installedPath else {
            status = .notInstalled
            return
        }
        status = .checking
        if path.hasSuffix(".app") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration)
        } else {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = ["serve"]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
        }
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(750))
            if await client.models() != nil { break }
        }
        await refresh()
        if case .notRunning = status {
            status = .failed("Ollama didn't start. Open it from Applications, then try again.")
        }
    }

    func downloadModel() {
        guard !isDownloading else { return }
        autoDownload = true
        status = .downloading(completed: 0, total: OllamaClient.defaultModelBytes)
        let client = client
        let model = model
        download = Task {
            do {
                try await client.pull(model) { progress in
                    await MainActor.run {
                        let total = max(progress.total, progress.completed, 1)
                        self.status = .downloading(completed: progress.completed, total: total)
                    }
                }
                self.status = .checking
                await self.refresh()
            } catch is CancellationError {
                self.status = .needsModel
            } catch {
                self.status = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    func cancelDownload() {
        download?.cancel()
        download = nil
        autoDownload = false
        status = .needsModel
    }

    func removeModel() async {
        do {
            try await client.delete(model)
        } catch {
            status = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            return
        }
        autoDownload = false
        await refresh()
    }

    func suggestName(currentName: String, extract: FileExtract, date: Date?) async -> String? {
        guard let data = try? await client.json(
            system: RenameSuggester.system(),
            user: RenameSuggester.user(name: currentName, extract: extract, date: date),
            schemaJSON: RenameSuggester.schemaJSON, model: model) else { return nil }
        return RenameSuggester.parse(data, currentName: currentName)
    }

    var backend: LocalBackend { LocalBackend(client: client, model: model) }

    func interpret(_ text: String, folders: [String], rules: CueQuery) async throws -> CueQuery {
        try await client.interpret(text, model: model, folders: folders, rules: rules)
    }
}

extension Formatters {
    /// "1.4 GB"
    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
