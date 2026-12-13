import Foundation

/// One file or folder found under a root.
public struct IndexEntry: Identifiable, Hashable, Sendable {
    public let path: String
    public let name: String
    /// The name folded for matching: lowercase, no accents.
    public let key: String
    public let isDirectory: Bool
    public let modified: Date?
    public let created: Date?
    public let rootID: UUID
    /// File size in bytes; nil for folders.
    public let size: Int64?

    public init(path: String, name: String, isDirectory: Bool, modified: Date?, created: Date?, rootID: UUID,
                size: Int64? = nil) {
        self.path = path
        self.name = name
        self.key = NameMatcher.fold(name)
        self.isDirectory = isDirectory
        self.modified = modified
        self.created = created
        self.rootID = rootID
        self.size = size
    }

    public var id: URL { url }
    public var url: URL { isDirectory ? .folder(path: path) : URL(fileURLWithPath: path, isDirectory: false) }
    public var parentPath: String { (path as NSString).deletingLastPathComponent }
    public var sortModified: Date { modified ?? .distantPast }
}

public struct SearchHit: Identifiable, Hashable, Sendable {
    public let entry: IndexEntry
    public let score: Int
    public var id: URL { entry.url }
}

/// Lets a long index build stop early when the folders change.
public final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    public func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

/// Every file and folder name under the added folders, for search by name.
/// It lives in memory and is rebuilt on launch and when folders change.
public struct NameIndex: Sendable {
    public let entries: [IndexEntry]
    public let fileCount: Int
    private let countsByRoot: [UUID: Int]
    /// True when the build stopped at `limit` entries.
    public let isTruncated: Bool

    public init(entries: [IndexEntry], isTruncated: Bool = false) {
        self.entries = entries
        self.isTruncated = isTruncated
        var counts: [UUID: Int] = [:]
        var files = 0
        for entry in entries where !entry.isDirectory {
            files += 1
            counts[entry.rootID, default: 0] += 1
        }
        self.fileCount = files
        self.countsByRoot = counts
    }

    public static let empty = NameIndex(entries: [])

    /// Files (not folders) under one root.
    public func fileCount(in rootID: UUID) -> Int { countsByRoot[rootID] ?? 0 }

    /// Folders that are slow to walk and never what people are looking for.
    public static let skippedFolderNames: Set<String> = [
        "node_modules", "DerivedData", "Pods", ".build", "__pycache__", "venv", ".venv",
    ]

    public static func build(
        roots: [Place],
        includeHidden: Bool = false,
        skipping skippedNames: Set<String> = NameIndex.skippedFolderNames,
        limit: Int = 500_000,
        cancel: CancelToken? = nil,
        progress: ((Int) -> Void)? = nil
    ) -> NameIndex {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey, .creationDateKey, .fileSizeKey]
        var entries: [IndexEntry] = []
        var truncated = false

        rootLoop: for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root.url, includingPropertiesForKeys: keys,
                options: includeHidden
                    ? FileManager.DirectoryEnumerationOptions([.skipsPackageDescendants])
                    : [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }

            while let url = enumerator.nextObject() as? URL {
                if cancel?.isCancelled == true { return NameIndex(entries: entries) }
                let values = try? url.resourceValues(forKeys: Set(keys))
                let isFolder = values?.isDirectory == true && values?.isPackage != true
                let name = url.lastPathComponent
                if isFolder && skippedNames.contains(name) {
                    enumerator.skipDescendants()
                    continue
                }
                entries.append(IndexEntry(
                    path: url.plainPath, name: name, isDirectory: isFolder,
                    modified: values?.contentModificationDate, created: values?.creationDate,
                    rootID: root.id, size: isFolder ? nil : values?.fileSize.map { Int64($0) }))
                if entries.count % 2_000 == 0 { progress?(entries.count) }
                if entries.count >= limit {
                    truncated = true
                    break rootLoop
                }
            }
        }
        return NameIndex(entries: entries, isTruncated: truncated)
    }

    /// Best matches first; ties go to the most recently changed.
    public func search(_ query: String, limit: Int = 50) -> [SearchHit] {
        let tokens = NameMatcher.tokens(query)
        guard !tokens.isEmpty else { return [] }
        var hits: [SearchHit] = []
        for entry in entries {
            if let score = NameMatcher.score(tokens: tokens, key: entry.key) {
                hits.append(SearchHit(entry: entry, score: score))
            }
        }
        hits.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.entry.sortModified > $1.entry.sortModified
        }
        return Array(hits.prefix(limit))
    }
}

/// Scores how well a typed query matches a file name.
public enum NameMatcher {
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }

    public static func tokens(_ query: String) -> [String] {
        fold(query).split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// nil when any word of the query is missing from the name.
    public static func score(tokens: [String], key: String) -> Int? {
        guard !tokens.isEmpty else { return nil }
        let stem = stemOf(key)
        var total = 0
        for token in tokens {
            if key == token || stem == token {
                total += 1_000
            } else if key.hasPrefix(token) {
                total += 800
            } else if let atBoundary = substringMatch(token, in: key) {
                total += atBoundary ? 600 : 400
            } else if tokens.count == 1, token.count >= 3, let gaps = subsequenceGaps(token, in: key) {
                total += max(20, 200 - gaps * 12)
            } else {
                return nil
            }
        }
        // Shorter names are a closer match for the same words.
        return total - min(key.count, 120)
    }

    /// The name without its extension: "invoice.pdf" → "invoice".
    static func stemOf(_ key: String) -> String {
        guard let dot = key.lastIndex(of: "."), dot != key.startIndex else { return key }
        return String(key[..<dot])
    }

    /// nil when not found; true when some occurrence starts a word.
    static func substringMatch(_ token: String, in key: String) -> Bool? {
        var searchRange = key.startIndex..<key.endIndex
        var found = false
        while let range = key.range(of: token, range: searchRange) {
            found = true
            if range.lowerBound == key.startIndex { return true }
            let before = key[key.index(before: range.lowerBound)]
            if !before.isLetter && !before.isNumber { return true }
            guard range.lowerBound < key.endIndex else { break }
            searchRange = key.index(after: range.lowerBound)..<key.endIndex
        }
        return found ? false : nil
    }

    /// Letters of `token` appear in order in `key`; returns how many letters were skipped between them.
    static func subsequenceGaps(_ token: String, in key: String) -> Int? {
        var tokenIndex = token.startIndex
        var gaps = 0
        var started = false
        for char in key {
            guard tokenIndex < token.endIndex else { break }
            if char == token[tokenIndex] {
                started = true
                tokenIndex = token.index(after: tokenIndex)
            } else if started {
                gaps += 1
            }
        }
        return tokenIndex == token.endIndex ? gaps : nil
    }
}
