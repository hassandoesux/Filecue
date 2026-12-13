import CryptoKit
import Foundation

// MARK: - Duplicates

/// Files with exactly the same bytes. One stays (`keep`); the rest are extras.
public struct DuplicateGroup: Identifiable, Hashable, Sendable {
    public let files: [IndexEntry]
    public let size: Int64
    public var keep: IndexEntry

    public init(files: [IndexEntry], size: Int64, keep: IndexEntry) {
        self.files = files
        self.size = size
        self.keep = keep
    }

    public var id: String { files.map(\.path).sorted().joined(separator: "|") }
    public var extras: [IndexEntry] { files.filter { $0.path != keep.path } }
    /// Space freed by moving the extras to the Trash.
    public var wasted: Int64 { size * Int64(max(files.count - 1, 0)) }
}

public enum DuplicateFinder {
    /// Finds byte-identical files: same size, then the same start and end, then the same full hash.
    public static func find(in index: NameIndex, minimumSize: Int64 = 1, cancel: CancelToken? = nil,
                            progress: ((Int, Int) -> Void)? = nil) -> [DuplicateGroup] {
        var bySize: [Int64: [IndexEntry]] = [:]
        for entry in index.entries where !entry.isDirectory {
            guard let size = entry.size, size >= minimumSize else { continue }
            bySize[size, default: []].append(entry)
        }
        let candidates = bySize.filter { $0.value.count > 1 }
        var groups: [DuplicateGroup] = []
        var done = 0
        for (size, files) in candidates {
            if cancel?.isCancelled == true { break }
            done += 1
            progress?(done, candidates.count)
            let byEnds = Dictionary(grouping: files) { quickSignature($0.path, size: size) ?? "?\($0.path)" }
            for (_, sameEnds) in byEnds where sameEnds.count > 1 {
                let byHash = Dictionary(grouping: sameEnds) { fullHash($0.path) ?? "?\($0.path)" }
                for (_, same) in byHash where same.count > 1 {
                    groups.append(DuplicateGroup(files: same, size: size, keep: chooseKeeper(same)))
                }
            }
        }
        return groups.sorted { $0.wasted > $1.wasted }
    }

    /// The copy to keep: not named like a copy, not in Downloads, nearest the top, oldest.
    public static func chooseKeeper(_ files: [IndexEntry]) -> IndexEntry {
        files.min { a, b in
            let ka = (looksLikeCopy(a.name) ? 1 : 0, inDownloads(a.path) ? 1 : 0, depth(a.path), a.created ?? .distantFuture, a.path)
            let kb = (looksLikeCopy(b.name) ? 1 : 0, inDownloads(b.path) ? 1 : 0, depth(b.path), b.created ?? .distantFuture, b.path)
            if ka.0 != kb.0 { return ka.0 < kb.0 }
            if ka.1 != kb.1 { return ka.1 < kb.1 }
            if ka.2 != kb.2 { return ka.2 < kb.2 }
            if ka.3 != kb.3 { return ka.3 < kb.3 }
            return ka.4 < kb.4
        } ?? files[0]
    }

    /// True when Cue may move this extra to the Trash on its own: its keeper stays,
    /// and the extra is plainly a copy ("Invoice (1).pdf", "Report copy.pdf") or a second download.
    public static func isSafeToRemoveAutomatically(_ extra: IndexEntry, keeping keep: IndexEntry) -> Bool {
        guard extra.path != keep.path else { return false }
        return looksLikeCopy(extra.name) || (inDownloads(extra.path) && !inDownloads(keep.path))
    }

    static let copyPattern = try! NSRegularExpression(
        pattern: #"(\s?\(\d+\)|\s+copy(\s\d+)?|[-_]copy)$"#, options: [.caseInsensitive])

    /// "Invoice (1).pdf", "Report copy.pdf", "Report copy 2.pdf". Not "Lisbon day 3.png".
    public static func looksLikeCopy(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension
        let range = NSRange(location: 0, length: (stem as NSString).length)
        return copyPattern.firstMatch(in: stem, range: range) != nil
    }

    static func inDownloads(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0 == "Downloads" }
    }

    static func depth(_ path: String) -> Int { path.split(separator: "/").count }

    static func quickSignature(_ path: String, size: Int64) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let chunk = 16 * 1024
        var hasher = SHA256()
        if let start = try? handle.read(upToCount: chunk) { hasher.update(data: start) }
        if size > Int64(chunk * 2) {
            try? handle.seek(toOffset: UInt64(size) - UInt64(chunk))
            if let end = try? handle.read(upToCount: chunk) { hasher.update(data: end) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullHash(_ path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            guard let data = try? handle.read(upToCount: 1 << 20), !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Sizes

public struct SizeItem: Identifiable, Hashable, Sendable {
    public let path: String
    public let name: String
    public let isDirectory: Bool
    public let bytes: Int64
    public let fileCount: Int
    public var id: String { path }
    public var url: URL { isDirectory ? .folder(path: path) : URL(fileURLWithPath: path) }
}

/// Folder sizes, added up from the index.
public struct SizeTree: Sendable {
    private let totals: [String: (bytes: Int64, files: Int)]
    private let children: [String: [IndexEntry]]

    public init(index: NameIndex) {
        var totals: [String: (bytes: Int64, files: Int)] = [:]
        var children: [String: [IndexEntry]] = [:]
        for entry in index.entries {
            children[entry.parentPath, default: []].append(entry)
            guard !entry.isDirectory, let size = entry.size else { continue }
            var path = entry.parentPath
            while path.count > 1 {
                let current = totals[path] ?? (0, 0)
                totals[path] = (current.bytes + size, current.files + 1)
                path = (path as NSString).deletingLastPathComponent
            }
        }
        self.totals = totals
        self.children = children
    }

    public func bytes(in path: String) -> Int64 { totals[path]?.bytes ?? 0 }

    /// What's directly inside a folder, biggest first.
    public func items(in path: String) -> [SizeItem] {
        (children[path] ?? []).map { entry in
            entry.isDirectory
                ? SizeItem(path: entry.path, name: entry.name, isDirectory: true,
                           bytes: totals[entry.path]?.bytes ?? 0, fileCount: totals[entry.path]?.files ?? 0)
                : SizeItem(path: entry.path, name: entry.name, isDirectory: false, bytes: entry.size ?? 0, fileCount: 1)
        }
        .sorted { $0.bytes > $1.bytes }
    }

    /// The biggest single files under a folder.
    public func largestFiles(under path: String, in index: NameIndex, limit: Int = 50) -> [IndexEntry] {
        index.entries
            .filter { !$0.isDirectory && isPath($0.path, within: path) }
            .sorted { ($0.size ?? 0) > ($1.size ?? 0) }
            .prefix(limit)
            .map { $0 }
    }
}

// MARK: - Compare

public struct CompareRow: Identifiable, Hashable, Sendable {
    public enum Status: String, Sendable, CaseIterable {
        case onlyLeft, onlyRight, different, same
    }

    public let relativePath: String
    public let status: Status
    public let leftSize: Int64?
    public let rightSize: Int64?
    public let leftModified: Date?
    public let rightModified: Date?
    public var id: String { relativePath }

    /// Which side is newer, for a "different" row.
    public var newerIsLeft: Bool? {
        guard let l = leftModified, let r = rightModified, abs(l.timeIntervalSince(r)) > 2 else { return nil }
        return l > r
    }
}

public enum FolderComparer {
    struct Info { let size: Int64; let modified: Date? }

    /// Compares two folders by relative path, file by file.
    public static func compare(_ left: URL, _ right: URL, includeHidden: Bool = false,
                               cancel: CancelToken? = nil) -> [CompareRow] {
        let l = files(in: left, includeHidden: includeHidden, cancel: cancel)
        let r = files(in: right, includeHidden: includeHidden, cancel: cancel)
        var rows: [CompareRow] = []
        for path in Set(l.keys).union(r.keys) {
            let a = l[path], b = r[path]
            let status: CompareRow.Status
            switch (a, b) {
            case (nil, _): status = .onlyRight
            case (_, nil): status = .onlyLeft
            case let (a?, b?):
                if a.size != b.size {
                    status = .different
                } else if let am = a.modified, let bm = b.modified, abs(am.timeIntervalSince(bm)) > 2,
                          !sameContents(left.appendingPathComponent(path), right.appendingPathComponent(path)) {
                    status = .different
                } else {
                    status = .same
                }
            }
            rows.append(CompareRow(relativePath: path, status: status, leftSize: a?.size, rightSize: b?.size,
                                   leftModified: a?.modified, rightModified: b?.modified))
        }
        return rows.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    static func files(in folder: URL, includeHidden: Bool, cancel: CancelToken?) -> [String: Info] {
        var found: [String: Info] = [:]
        let root = URL.folder(path: folder.canonicalPath)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [.skipsPackageDescendants] : [.skipsHiddenFiles, .skipsPackageDescendants]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: options,
                                                              errorHandler: { _, _ in true }) else { return [:] }
        let base = root.plainPath
        while let url = enumerator.nextObject() as? URL {
            if cancel?.isCancelled == true { break }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  !(values.isDirectory == true && values.isPackage != true) else { continue }
            let path = url.plainPath
            guard path.hasPrefix(base + "/") else { continue }
            found[String(path.dropFirst(base.count + 1))] = Info(
                size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate)
        }
        return found
    }

    static func sameContents(_ a: URL, _ b: URL) -> Bool {
        DuplicateFinder.fullHash(a.path) == DuplicateFinder.fullHash(b.path)
    }
}

// MARK: - Unclear names

public enum UnclearName {
    static let patterns: [NSRegularExpression] = [
        #"^(img|dsc|dscf|dscn|pxl|mvimg|gopr|dji|p|photo|image|pic)[_\- ]?\d{2,}.*$"#,
        #"^(screenshot|screen shot|screen recording|scan|scanned|untitled|document|doc|file|download|new document|attachment)( \d.*|[_\- ]?\(?\d*\)?)$"#,
        #"^[0-9a-f]{8,}(-[0-9a-f]{4,})*$"#,
        #"^[\d _\-\.]+$"#,
        #"^(whatsapp (image|video|document)|signal-\d|telegram).*$"#,
    ].map { try! NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }

    /// Names that say nothing about the file: IMG_3310.jpg, Scan 9.pdf, Untitled.docx, 8f3a2c91.pdf.
    public static func isUnclear(_ name: String) -> Bool {
        let stem = (name as NSString).deletingPathExtension.trimmingCharacters(in: .whitespaces)
        guard !stem.isEmpty else { return false }
        let range = NSRange(location: 0, length: (stem as NSString).length)
        return patterns.contains { $0.firstMatch(in: stem, range: range) != nil }
    }

    /// Makes a suggested name safe for macOS: no slashes or colons, no leading dot, at most 80 characters.
    public static func clean(_ suggestion: String) -> String {
        var text = suggestion
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".\"'“”")))
        while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        if text.count > 80 { text = String(text.prefix(80)).trimmingCharacters(in: .whitespaces) }
        return text
    }

    /// The new file name with the original extension, numbered if the name is taken.
    public static func destination(for url: URL, newStem: String, exists: (String) -> Bool) -> URL {
        let ext = url.pathExtension
        let folder = url.deletingLastPathComponent()
        var candidate = newStem
        var n = 2
        func full(_ stem: String) -> URL {
            folder.appendingPathComponent(ext.isEmpty ? stem : "\(stem).\(ext)")
        }
        while exists(full(candidate).path) && full(candidate).path != url.path {
            candidate = "\(newStem) \(n)"
            n += 1
        }
        return full(candidate)
    }
}
