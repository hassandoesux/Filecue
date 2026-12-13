import AppKit
import Foundation
import PDFKit
import SQLite3

/// A piece of a file's text: a page of a PDF, or part of a document.
public struct ContentChunk: Hashable, Sendable {
    public let path: String
    /// 1-based page number for PDFs; nil for other files.
    public let page: Int?
    public let text: String

    public init(path: String, page: Int?, text: String) {
        self.path = path
        self.page = page
        self.text = text
    }

    public var name: String { (path as NSString).lastPathComponent }
}

public struct ContentHit: Hashable, Sendable {
    public let path: String
    public let page: Int?
    /// A short piece of text around the match, with the matched words in [brackets].
    public let snippet: String
    public let score: Double
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// FileCue's own record of the text inside your files, kept in an SQLite
/// full-text index in Application Support. It never leaves this Mac.
public final class ContentStore: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    /// FTS5 ranks matches; older SQLite builds fall back to FTS4 without ranking.
    public private(set) var usesFTS5 = true

    public static var standardURL: URL {
        LibraryStore.standard.fileURL.deletingLastPathComponent().appendingPathComponent("content.sqlite")
    }

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw NSError(domain: "FileCue.ContentStore", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "FileCue couldn't open its content index."])
        }
        exec("PRAGMA journal_mode=WAL")
        exec("CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY, modified REAL, size INTEGER, characters INTEGER)")
        exec("CREATE TABLE IF NOT EXISTS summaries(path TEXT PRIMARY KEY, modified REAL, text TEXT)")
        if !exec("CREATE VIRTUAL TABLE IF NOT EXISTS chunks USING fts5(text, path UNINDEXED, page UNINDEXED, tokenize = 'unicode61 remove_diacritics 2')") {
            usesFTS5 = false
            exec("CREATE VIRTUAL TABLE IF NOT EXISTS chunks USING fts4(text, path, page, notindexed=path, notindexed=page, tokenize=unicode61 \"remove_diacritics=2\")")
        }
    }

    deinit {
        sqlite3_close(db)
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func withStatement<T>(_ sql: String, _ body: (OpaquePointer) -> T) -> T? {
        lock.lock(); defer { lock.unlock() }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }
        return body(statement)
    }

    private func bind(_ statement: OpaquePointer, _ index: Int32, _ value: Any?) {
        switch value {
        case let text as String: sqlite3_bind_text(statement, index, text, -1, SQLITE_TRANSIENT)
        case let number as Int: sqlite3_bind_int64(statement, index, Int64(number))
        case let number as Int64: sqlite3_bind_int64(statement, index, number)
        case let number as Double: sqlite3_bind_double(statement, index, number)
        default: sqlite3_bind_null(statement, index)
        }
    }

    private func string(_ statement: OpaquePointer, _ column: Int32) -> String? {
        guard let text = sqlite3_column_text(statement, column) else { return nil }
        return String(cString: text)
    }

    private func optionalInt(_ statement: OpaquePointer, _ column: Int32) -> Int? {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_NULL: return nil
        case SQLITE_TEXT: return string(statement, column).flatMap(Int.init)
        default: return Int(sqlite3_column_int64(statement, column))
        }
    }

    // MARK: Files

    /// True when the file is new or changed since FileCue last read it.
    public func needsIndexing(path: String, modified: Date?) -> Bool {
        let stored = withStatement("SELECT modified FROM files WHERE path = ?") { statement -> Double? in
            bind(statement, 1, path)
            return sqlite3_step(statement) == SQLITE_ROW ? sqlite3_column_double(statement, 0) : nil
        } ?? nil
        guard let stored else { return true }
        return abs(stored - (modified?.timeIntervalSince1970 ?? 0)) > 1
    }

    /// Replaces what FileCue knows about a file. An empty list still records the file as read.
    public func replace(path: String, modified: Date?, size: Int64?, chunks: [ContentChunk]) {
        lock.lock()
        exec("BEGIN")
        lock.unlock()
        _ = withStatement("DELETE FROM chunks WHERE path = ?") { statement in
            bind(statement, 1, path)
            return sqlite3_step(statement)
        }
        for chunk in chunks where !chunk.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            _ = withStatement("INSERT INTO chunks(text, path, page) VALUES(?, ?, ?)") { statement in
                bind(statement, 1, chunk.text)
                bind(statement, 2, path)
                bind(statement, 3, chunk.page)
                return sqlite3_step(statement)
            }
        }
        _ = withStatement("INSERT OR REPLACE INTO files(path, modified, size, characters) VALUES(?, ?, ?, ?)") { statement in
            bind(statement, 1, path)
            bind(statement, 2, modified?.timeIntervalSince1970 ?? 0)
            bind(statement, 3, size ?? 0)
            bind(statement, 4, chunks.reduce(0) { $0 + $1.text.count })
            return sqlite3_step(statement)
        }
        lock.lock()
        exec("COMMIT")
        lock.unlock()
    }

    /// Forgets files that are no longer in the added folders.
    public func prune(keeping paths: Set<String>) {
        let known = withStatement("SELECT path FROM files") { statement -> [String] in
            var paths: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW { if let p = string(statement, 0) { paths.append(p) } }
            return paths
        } ?? []
        for path in known where !paths.contains(path) {
            for sql in ["DELETE FROM chunks WHERE path = ?", "DELETE FROM files WHERE path = ?", "DELETE FROM summaries WHERE path = ?"] {
                _ = withStatement(sql) { statement in
                    bind(statement, 1, path)
                    return sqlite3_step(statement)
                }
            }
        }
    }

    public func removeAll() {
        lock.lock(); defer { lock.unlock() }
        exec("DELETE FROM chunks")
        exec("DELETE FROM files")
        exec("DELETE FROM summaries")
    }

    /// Files read so far, and how many had text.
    public func counts() -> (read: Int, withText: Int) {
        withStatement("SELECT COUNT(*), SUM(CASE WHEN characters > 0 THEN 1 ELSE 0 END) FROM files") { statement in
            guard sqlite3_step(statement) == SQLITE_ROW else { return (0, 0) }
            return (Int(sqlite3_column_int64(statement, 0)), Int(sqlite3_column_int64(statement, 1)))
        } ?? (0, 0)
    }

    // MARK: Search

    /// Letters and digits only, so a word can't change the meaning of the search.
    static func clean(_ term: String) -> String {
        String(term.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
            .split(separator: " ").joined(separator: " ")
    }

    func matchExpression(_ terms: [String], any: Bool) -> String? {
        let parts: [String] = terms.compactMap { raw in
            let term = Self.clean(raw)
            guard !term.isEmpty else { return nil }
            if term.contains(" ") { return "\"\(term)\"" }
            if usesFTS5 { return term.count >= 4 ? "\"\(term)\"*" : "\"\(term)\"" }
            return term.count >= 4 ? "\(term)*" : term
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: any ? " OR " : " ")
    }

    /// Pieces of text that mention any of the words, best first.
    public func search(_ terms: [String], limit: Int = 50) -> [ContentHit] {
        guard let match = matchExpression(terms, any: true) else { return [] }
        let sql = usesFTS5
            ? "SELECT path, page, snippet(chunks, 0, '[', ']', '…', 14), bm25(chunks) FROM chunks WHERE chunks MATCH ? ORDER BY bm25(chunks) LIMIT ?"
            : "SELECT path, page, snippet(chunks, '[', ']', '…', 0, 14), 0 FROM chunks WHERE chunks MATCH ? LIMIT ?"
        return withStatement(sql) { statement -> [ContentHit] in
            bind(statement, 1, match)
            bind(statement, 2, limit)
            var hits: [ContentHit] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                hits.append(ContentHit(path: string(statement, 0) ?? "", page: optionalInt(statement, 1),
                                       snippet: string(statement, 2) ?? "", score: -sqlite3_column_double(statement, 3)))
            }
            return hits
        } ?? []
    }

    /// The full pieces of text that best match, for answering a question.
    public func chunks(matching terms: [String], limit: Int = 6) -> [ContentChunk] {
        guard let match = matchExpression(terms, any: true) else { return [] }
        let sql = usesFTS5
            ? "SELECT path, page, text FROM chunks WHERE chunks MATCH ? ORDER BY bm25(chunks) LIMIT ?"
            : "SELECT path, page, text FROM chunks WHERE chunks MATCH ? LIMIT ?"
        return withStatement(sql) { statement -> [ContentChunk] in
            bind(statement, 1, match)
            bind(statement, 2, limit)
            var chunks: [ContentChunk] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                chunks.append(ContentChunk(path: string(statement, 0) ?? "", page: optionalInt(statement, 1),
                                           text: string(statement, 2) ?? ""))
            }
            return chunks
        } ?? []
    }

    /// Every file whose text contains the word or phrase.
    public func paths(mentioning phrase: String, limit: Int = 5_000) -> Set<String> {
        guard let match = matchExpression([phrase], any: false) else { return [] }
        return withStatement("SELECT DISTINCT path FROM chunks WHERE chunks MATCH ? LIMIT ?") { statement -> Set<String> in
            bind(statement, 1, match)
            bind(statement, 2, limit)
            var paths = Set<String>()
            while sqlite3_step(statement) == SQLITE_ROW { if let p = string(statement, 0) { paths.insert(p) } }
            return paths
        } ?? []
    }

    /// The text FileCue read from one file, in page order.
    public func text(of path: String, maxCharacters: Int = 6_000) -> String {
        withStatement("SELECT text FROM chunks WHERE path = ?") { statement -> String in
            bind(statement, 1, path)
            var text = ""
            while sqlite3_step(statement) == SQLITE_ROW, text.count < maxCharacters {
                text += (string(statement, 0) ?? "") + "\n"
            }
            return String(text.prefix(maxCharacters))
        } ?? ""
    }

    // MARK: Summaries

    public func summary(path: String, modified: Date?) -> String? {
        withStatement("SELECT text, modified FROM summaries WHERE path = ?") { statement -> String? in
            bind(statement, 1, path)
            guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
            guard abs(sqlite3_column_double(statement, 1) - (modified?.timeIntervalSince1970 ?? 0)) <= 1 else { return nil }
            return string(statement, 0)
        } ?? nil
    }

    public func setSummary(_ text: String, path: String, modified: Date?) {
        _ = withStatement("INSERT OR REPLACE INTO summaries(path, modified, text) VALUES(?, ?, ?)") { statement in
            bind(statement, 1, path)
            bind(statement, 2, modified?.timeIntervalSince1970 ?? 0)
            bind(statement, 3, text)
            return sqlite3_step(statement)
        }
    }
}

// MARK: - Reading files into the store

extension TextExtractor {
    /// A file's text in pieces: one or more per PDF page, about 1,200 characters each otherwise.
    public static func chunks(_ url: URL, maxPages: Int = 60) -> [ContentChunk] {
        let path = url.plainPath
        let kinds = CueKind.kinds(forExtension: url.pathExtension)
        if kinds.contains(.pdf) {
            guard let document = PDFDocument(url: url) else { return [] }
            var chunks: [ContentChunk] = []
            for index in 0..<min(document.pageCount, maxPages) {
                var text = document.page(at: index)?.string ?? ""
                if text.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 && index < 5,
                   let page = document.page(at: index) {
                    let image = page.thumbnail(of: CGSize(width: 1600, height: 1600), for: .mediaBox)
                    if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        text = recognizeText(in: cgImage)
                    }
                }
                for piece in split(text) {
                    chunks.append(ContentChunk(path: path, page: index + 1, text: piece))
                }
            }
            return chunks
        }
        let extract = extract(url, maxCharacters: 60_000)
        var text = extract.text
        if !extract.labels.isEmpty {
            text += "\nPicture shows: " + extract.labels.joined(separator: ", ")
        }
        return split(text).map { ContentChunk(path: path, page: nil, text: $0) }
    }

    /// Splits text at paragraph or line breaks into pieces of about `size` characters.
    public static func split(_ text: String, size: Int = 1_200) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var pieces: [String] = []
        var current = ""
        for line in trimmed.components(separatedBy: .newlines) {
            if current.count + line.count + 1 > size && !current.isEmpty {
                pieces.append(current)
                current = ""
            }
            if line.count > size {
                var rest = Substring(line)
                while rest.count > size {
                    pieces.append(String(rest.prefix(size)))
                    rest = rest.dropFirst(size)
                }
                current = String(rest)
            } else {
                current += current.isEmpty ? line : "\n" + line
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pieces.append(current) }
        return pieces
    }
}

/// Reads text from the files in the added folders into the store, newest first,
/// skipping files that haven't changed.
public enum ContentIndexer {
    public static func candidates(in index: NameIndex, includeImages: Bool) -> [IndexEntry] {
        index.entries.filter { entry in
            guard !entry.isDirectory, let size = entry.size, size > 0 else { return false }
            let kinds = CueKind.kinds(of: entry)
            if kinds.contains(.pdf) { return size <= 150_000_000 }
            if kinds.contains(.image) { return includeImages && size <= 40_000_000 }
            if kinds.contains(.document) || kinds.contains(.spreadsheet) {
                let ext = (entry.name as NSString).pathExtension.lowercased()
                guard !["pages", "numbers", "key", "xlsx", "xls", "ods"].contains(ext) else { return false }
                return size <= 20_000_000
            }
            return false
        }
        .sorted { $0.sortModified > $1.sortModified }
    }

    /// Returns how many files were read this time.
    @discardableResult
    public static func run(index: NameIndex, store: ContentStore, includeImages: Bool, cancel: CancelToken? = nil,
                           progress: ((Int, Int) -> Void)? = nil) -> Int {
        let files = candidates(in: index, includeImages: includeImages)
        store.prune(keeping: Set(files.map(\.path)))
        let pending = files.filter { store.needsIndexing(path: $0.path, modified: $0.modified) }
        var done = 0
        progress?(0, pending.count)
        for entry in pending {
            if cancel?.isCancelled == true { break }
            autoreleasepool {
                let chunks = TextExtractor.chunks(entry.url)
                store.replace(path: entry.path, modified: entry.modified, size: entry.size, chunks: chunks)
            }
            done += 1
            if done % 5 == 0 || done == pending.count { progress?(done, pending.count) }
        }
        return done
    }
}
