import AppKit
import FileCueCore
import Foundation
import Security

/// The person's API key, in the macOS Keychain. Never written anywhere else.
enum Keychain {
    static let service = "app.filecue.FileCue.api-key"

    static func get(_ account: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
            kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(_ value: String, account: String) -> Bool {
        delete(account)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
            kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
            kSecAttrLabel: "FileCue API key (\(account))",
        ]
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ account: String) {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(query as CFDictionary)
    }
}

/// What FileCue is about to send to a cloud provider, shown before anything leaves.
struct ConsentRequest: Identifiable {
    let id = UUID()
    let provider: String
    /// "read your description", "find the answer"
    let purpose: String
    /// Exactly what will be sent, piece by piece.
    let items: [String]
    let resolve: (Bool) -> Void
}

/// Makes sure a continuation is resumed once, whichever way the sheet closes.
final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ body: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        done = true
        body()
    }
}

enum ContentStatus: Equatable {
    case off
    case reading(done: Int, total: Int)
    case ready(read: Int, withText: Int)
}

extension AppModel {
    // MARK: Backends

    var cloudBackend: CloudBackend? {
        guard aiMode == .ownKey, hasCloudKey, let key = Keychain.get(cloudProvider.rawValue) else { return nil }
        return CloudBackend(provider: cloudProvider, key: key, model: cloudModel)
    }

    var localBackend: LocalBackend? {
        guard aiMode == .privateAI, ai.status.isReady else { return nil }
        return ai.backend
    }

    /// True when Ask Cue can use some AI right now.
    var hasAI: Bool { localBackend != nil || cloudBackend != nil }

    func saveCloudKey(_ key: String, provider: CloudProvider) async -> CloudError? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalidKey }
        do {
            let best = try await CloudBackend(provider: provider, key: trimmed, model: "").validate()
            if let best, provider == .gemini { cloudModel = best }
            if provider != .gemini && cloudProvider != provider { cloudModel = "" }
        } catch let error as CloudError {
            return error
        } catch {
            return .unavailable(error.localizedDescription)
        }
        Keychain.set(trimmed, account: provider.rawValue)
        cloudProvider = provider
        hasCloudKey = true
        return nil
    }

    func removeCloudKey() {
        Keychain.delete(cloudProvider.rawValue)
        hasCloudKey = false
        if aiMode == .ownKey { aiMode = .privateAI }
    }

    /// Asks the person before anything goes to their cloud provider.
    func requestConsent(purpose: String, items: [String]) async -> Bool {
        guard askBeforeSending else { return true }
        let provider = cloudProvider.displayName
        return await withCheckedContinuation { continuation in
            let once = Once()
            pendingConsent = ConsentRequest(provider: provider, purpose: purpose, items: items) { approved in
                once.run { continuation.resume(returning: approved) }
            }
        }
    }

    // MARK: Reading inside files

    func startContentIndexing() {
        contentCancel?.cancel()
        guard readInsideFiles, let store = content else {
            contentStatus = .off
            return
        }
        let cancel = CancelToken()
        contentCancel = cancel
        let snapshot = index
        let includeImages = readPictures
        Task {
            await Task.detached(priority: .background) {
                ContentIndexer.run(index: snapshot, store: store, includeImages: includeImages, cancel: cancel) { done, total in
                    Task { @MainActor [weak self] in
                        if !cancel.isCancelled { self?.contentStatus = .reading(done: done, total: total) }
                    }
                }
            }.value
            guard !cancel.isCancelled else { return }
            let counts = store.counts()
            contentStatus = .ready(read: counts.read, withText: counts.withText)
        }
    }

    func readEverythingAgain() {
        contentCancel?.cancel()
        content?.removeAll()
        startContentIndexing()
    }

    /// Files whose text mentions each word, from FileCue's own index and Spotlight.
    func contentHits(for query: CueQuery) async -> [String: Set<String>] {
        let store = content
        let roots = library.roots.map(\.path)
        return await Task.detached(priority: .userInitiated) {
            var hits = SpotlightSearch.hits(for: query, roots: roots)
            if let store {
                for term in CueMatcher.contentTerms(for: query) {
                    hits[term, default: []].formUnion(store.paths(mentioning: term))
                }
            }
            return hits
        }.value
    }

    // MARK: Answers

    /// A one-sentence answer from the files, with its source, or nil if they don't say.
    func answer(_ question: String, reading: CueQuery) async -> (answer: CueAnswer?, sentTo: String?, excerpts: [ContentChunk]) {
        guard let store = content else { return (nil, nil, []) }
        let terms = CueAnswering.searchTerms(for: question, reading: reading)
        let excerpts = await Task.detached(priority: .userInitiated) { store.chunks(matching: terms, limit: 6) }.value
        guard !excerpts.isEmpty else { return (nil, nil, []) }
        let backend: AIBackend
        var sentTo: String?
        if let local = localBackend {
            backend = local
        } else if let cloud = cloudBackend {
            let items = ["Your question: “\(question)”"] + excerpts.map { chunk in
                let page = chunk.page.map { ", page \($0)" } ?? ""
                return "\(chunk.name)\(page): “\(chunk.text.prefix(240))…”"
            }
            guard await requestConsent(purpose: "find the answer in \(excerpts.count) short excerpt\(excerpts.count == 1 ? "" : "s") from your files", items: items) else {
                return (nil, nil, excerpts)
            }
            backend = cloud
            sentTo = cloud.providerName
        } else {
            return (nil, nil, excerpts)
        }
        do {
            let data = try await backend.json(system: CueAnswering.system(),
                                              user: CueAnswering.user(question: question, excerpts: excerpts),
                                              schemaJSON: CueAnswering.schemaJSON)
            return (CueAnswering.parse(data, excerpts: excerpts), sentTo, excerpts)
        } catch {
            notice = (error as? LocalizedError)?.errorDescription ?? "Cue couldn't get an answer."
            return (nil, sentTo, excerpts)
        }
    }

    /// Two sentences about a file. Private AI runs on its own; a cloud key asks first.
    func summary(for url: URL, allowCloud: Bool) async -> String? {
        let path = url.plainPath
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let cached = content?.summary(path: path, modified: modified) { return cached }
        let store = content
        let text = await Task.detached(priority: .userInitiated) { () -> String in
            let stored = store?.text(of: path) ?? ""
            if !stored.isEmpty { return stored }
            return TextExtractor.chunks(url, maxPages: 5).map(\.text).joined(separator: "\n")
        }.value
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 40 else { return nil }
        let user = "File: \(url.lastPathComponent)\n\n\(text.prefix(5_000))"
        let backend: AIBackend
        if let local = localBackend {
            backend = local
        } else if allowCloud, let cloud = cloudBackend,
                  await requestConsent(purpose: "summarise “\(url.lastPathComponent)”",
                                       items: ["The first \(min(text.count, 5_000).formatted()) characters of text from “\(url.lastPathComponent)”"]) {
            backend = cloud
        } else {
            return nil
        }
        guard let data = try? await backend.json(system: CueAnswering.summarySystem(), user: user,
                                                 schemaJSON: CueAnswering.summarySchemaJSON),
              let summary = CueAnswering.parseSummary(data) else { return nil }
        content?.setSummary(summary, path: path, modified: modified)
        return summary
    }
}
