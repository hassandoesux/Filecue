import AppKit
import FileCueCore
import Foundation

/// One change Cue or the person made through FileCue, with what's needed to undo it.
struct ActivityEntry: Codable, Identifiable, Hashable {
    struct Change: Codable, Hashable {
        enum Kind: String, Codable { case trashed, renamed, copied }
        var kind: Kind
        var from: String
        var to: String
    }

    var id = UUID()
    var date = Date()
    var title: String
    var detail: String?
    /// True when Cue did it on its own.
    var automatic: Bool
    var changes: [Change]
    var undone = false
}

/// The Activity list, saved in Application Support so Undo survives a restart.
struct ActivityStore {
    let fileURL: URL

    static var standard: ActivityStore {
        ActivityStore(fileURL: LibraryStore.standard.fileURL.deletingLastPathComponent().appendingPathComponent("activity.json"))
    }

    func load() -> [ActivityEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ActivityEntry].self, from: data)) ?? []
    }

    func save(_ entries: [ActivityEntry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(Array(entries.prefix(500))).write(to: fileURL, options: .atomic)
    }
}

/// File changes, each recorded so it can be undone.
enum FileChanges {
    /// Moves files to the Trash. Returns what moved, skipping files that are gone.
    static func trash(_ urls: [URL]) -> (changes: [ActivityEntry.Change], failed: [URL]) {
        var changes: [ActivityEntry.Change] = []
        var failed: [URL] = []
        for url in urls {
            var resulting: NSURL?
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
                changes.append(.init(kind: .trashed, from: url.path, to: (resulting as URL?)?.path ?? ""))
            } catch {
                failed.append(url)
            }
        }
        return (changes, failed)
    }

    static func rename(_ pairs: [(URL, URL)]) -> (changes: [ActivityEntry.Change], failed: [URL]) {
        var changes: [ActivityEntry.Change] = []
        var failed: [URL] = []
        for (from, to) in pairs {
            guard !FileManager.default.fileExists(atPath: to.path) else { failed.append(from); continue }
            do {
                try FileManager.default.moveItem(at: from, to: to)
                changes.append(.init(kind: .renamed, from: from.path, to: to.path))
            } catch {
                failed.append(from)
            }
        }
        return (changes, failed)
    }

    /// Copies files, making folders as needed. An existing file at the destination goes to the Trash first.
    static func copy(_ pairs: [(URL, URL)]) -> (changes: [ActivityEntry.Change], failed: [URL]) {
        var changes: [ActivityEntry.Change] = []
        var failed: [URL] = []
        let fm = FileManager.default
        for (from, to) in pairs {
            do {
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: to.path) {
                    let trashed = trash([to])
                    guard trashed.failed.isEmpty else { failed.append(from); continue }
                    changes += trashed.changes
                }
                try fm.copyItem(at: from, to: to)
                changes.append(.init(kind: .copied, from: from.path, to: to.path))
            } catch {
                failed.append(from)
            }
        }
        return (changes, failed)
    }

    /// Reverses changes, newest first. Returns how many couldn't be reversed.
    static func undo(_ changes: [ActivityEntry.Change]) -> Int {
        let fm = FileManager.default
        var problems = 0
        for change in changes.reversed() {
            do {
                switch change.kind {
                case .trashed, .renamed:
                    guard fm.fileExists(atPath: change.to), !fm.fileExists(atPath: change.from) else { problems += 1; continue }
                    try fm.createDirectory(at: URL(fileURLWithPath: change.from).deletingLastPathComponent(),
                                           withIntermediateDirectories: true)
                    try fm.moveItem(atPath: change.to, toPath: change.from)
                case .copied:
                    guard fm.fileExists(atPath: change.to) else { continue }
                    try fm.trashItem(at: URL(fileURLWithPath: change.to), resultingItemURL: nil)
                }
            } catch {
                problems += 1
            }
        }
        return problems
    }
}
