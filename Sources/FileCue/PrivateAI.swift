import AppKit
import FileCueCore
import Observation

/// Which AI Ask Cue uses to read descriptions. Search by name never uses AI.
enum AIMode: String, CaseIterable, Identifiable {
    case privateAI
    case off
    var id: Self { self }

    var title: String {
        switch self {
        case .privateAI: return "Private AI on this Mac"
        case .off: return "No AI"
        }
    }

    var detail: String {
        switch self {
        case .privateAI: return "Nothing leaves your Mac. Runs in Ollama, a free app, with a model of about 1.9 GB."
        case .off: return "Ask Cue reads your words with simple rules for dates, kinds and folders."
        }
    }
}

/// The private AI's setup state, and the actions that move it along.
@MainActor
@Observable
final class PrivateAI {
    enum Status: Equatable {
        case checking
        /// Ollama isn't on this Mac.
        case notInstalled
        /// Ollama is installed but not answering.
        case notRunning
        /// Ollama runs, but FileCue's model isn't downloaded.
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
    private let client = OllamaClient()
    private var download: Task<Void, Never>?

    init() {
        model = UserDefaults.standard.string(forKey: "aiModel") ?? OllamaClient.defaultModel
    }

    var isDownloading: Bool {
        if case .downloading = status { return true }
        return false
    }

    func refresh() async {
        guard !isDownloading else { return }
        guard let models = await client.models() else {
            status = OllamaClient.installedPath == nil ? .notInstalled : .notRunning
            return
        }
        if let installed = models.first(where: { OllamaClient.matches($0.name, model) }) {
            status = .ready(diskBytes: installed.size)
        } else {
            status = .needsModel
        }
    }

    func getOllama() {
        if let url = URL(string: "https://ollama.com/download/mac") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Opens the Ollama app, or starts `ollama serve` if only the command is installed.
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
        status = .needsModel
    }

    func removeModel() async {
        do {
            try await client.delete(model)
        } catch {
            status = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            return
        }
        await refresh()
    }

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
