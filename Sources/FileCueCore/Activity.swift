import Foundation

/// A folder with many recent changes, for the Home screen's Busy folders cards.
public struct BusyFolder: Identifiable, Hashable, Sendable {
    public let path: String
    public let rootID: UUID
    public let newCount: Int
    public let changedCount: Int
    /// Up to three of the newest files, for the card's thumbnails.
    public let recentFiles: [IndexEntry]

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var url: URL { .folder(path: path) }
    public var total: Int { newCount + changedCount }

    /// "22 new" or "3 changed"
    public var label: String {
        newCount > 0 ? "\(newCount.formatted()) new" : "\(changedCount.formatted()) changed"
    }
}

public enum Activity {
    /// Folders whose files changed most in the last `days` days.
    public static func busyFolders(
        in index: NameIndex, now: Date = Date(), days: Int = 30, limit: Int = 3
    ) -> [BusyFolder] {
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        var groups: [String: (root: UUID, new: Int, changed: Int, files: [IndexEntry])] = [:]
        for entry in index.entries where !entry.isDirectory {
            guard let modified = entry.modified, modified >= cutoff, modified <= now.addingTimeInterval(60) else { continue }
            var group = groups[entry.parentPath] ?? (root: entry.rootID, new: 0, changed: 0, files: [IndexEntry]())
            if let created = entry.created, created >= cutoff {
                group.new += 1
            } else {
                group.changed += 1
            }
            group.files.append(entry)
            groups[entry.parentPath] = group
        }
        return groups
            .map { path, group in
                BusyFolder(
                    path: path, rootID: group.root, newCount: group.new, changedCount: group.changed,
                    recentFiles: Array(group.files.sorted { $0.sortModified > $1.sortModified }.prefix(3)))
            }
            .sorted {
                if $0.total != $1.total { return $0.total > $1.total }
                return ($0.recentFiles.first?.sortModified ?? .distantPast) > ($1.recentFiles.first?.sortModified ?? .distantPast)
            }
            .prefix(limit)
            .map { $0 }
    }

    /// Files changed most recently, newest first.
    public static func recentFiles(in index: NameIndex, limit: Int = 200) -> [IndexEntry] {
        index.entries
            .filter { !$0.isDirectory && $0.modified != nil }
            .sorted { $0.sortModified > $1.sortModified }
            .prefix(limit)
            .map { $0 }
    }
}

public enum Greeting {
    public static func text(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        if (5..<12).contains(hour) { return "Good morning" }
        if (12..<17).contains(hour) { return "Good afternoon" }
        return "Good evening"
    }
}

public enum Formatters {
    public static func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "--" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// "Today, 3:42 PM", "Yesterday, 9:10 AM", "Nov 28", "Nov 28, 2025"
    public static func date(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "--" }
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "Today, \(time)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday, \(time)" }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    public static func items(_ count: Int) -> String {
        count == 1 ? "1 item" : "\(count.formatted()) items"
    }

    public static func files(_ count: Int) -> String {
        count == 1 ? "1 file" : "\(count.formatted()) files"
    }

    /// "~/Documents/Work"
    public static func abbreviated(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }
}
