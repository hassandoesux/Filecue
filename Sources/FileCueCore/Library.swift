import Foundation

/// The five folder colours from the Paper & Sky design system.
public enum FolderColor: String, Codable, CaseIterable, Sendable {
    case mist, butter, blush, mint, stone

    public var displayName: String { rawValue.capitalized }

    /// The colour used least so far, so new folders spread across the set.
    public static func next(after used: [FolderColor]) -> FolderColor {
        var counts: [FolderColor: Int] = [:]
        for color in used { counts[color, default: 0] += 1 }
        return allCases.min { (counts[$0] ?? 0) < (counts[$1] ?? 0) } ?? .mist
    }
}

public extension URL {
    /// A folder URL in one canonical form, so URLs for the same folder compare equal.
    static func folder(path: String) -> URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Absolute path with symlinks resolved and no trailing slash.
    var canonicalPath: String {
        let path = resolvingSymlinksInPath().standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Plain path with no trailing slash, without touching the disk.
    var plainPath: String {
        let path = standardizedFileURL.path
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// True for real folders. Packages such as apps count as files.
    var isFolder: Bool {
        guard let values = try? resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isPackage != true
    }
}

/// Whether `path` is `ancestor` itself or somewhere inside it.
public func isPath(_ path: String, within ancestor: String) -> Bool {
    if ancestor == "/" { return true }
    return path == ancestor || path.hasPrefix(ancestor + "/")
}

/// A folder the person added (a root) or saved to the sidebar (a pin).
public struct Place: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var path: String
    public var name: String
    public var color: FolderColor

    public init(id: UUID = UUID(), url: URL, name: String? = nil, color: FolderColor) {
        self.id = id
        self.path = url.canonicalPath
        self.name = name ?? url.lastPathComponent
        self.color = color
    }

    public var url: URL { .folder(path: path) }
}

/// The folders FileCue shows: roots are added folders (and are searched),
/// saved places are quick-access pins in the sidebar.
public struct Library: Codable, Equatable, Sendable {
    public var roots: [Place]
    public var saved: [Place]

    public init(roots: [Place] = [], saved: [Place] = []) {
        self.roots = roots
        self.saved = saved
    }

    public enum AddResult: Equatable, Sendable {
        case added(Place)
        /// The folder is already shown, as this root or inside it.
        case alreadyIncluded(Place)
    }

    /// Adds a folder as a root. A folder that contains existing roots replaces them.
    @discardableResult
    public mutating func addRoot(_ url: URL) -> AddResult {
        let path = url.canonicalPath
        if let existing = root(containingPath: path) {
            return .alreadyIncluded(existing)
        }
        let replaced = roots.filter { isPath($0.path, within: path) }
        roots.removeAll { isPath($0.path, within: path) }
        let color = replaced.first?.color ?? FolderColor.next(after: roots.map(\.color))
        let place = Place(url: url, color: color)
        roots.append(place)
        return .added(place)
    }

    /// Removes a root and any saved places inside it. Nothing on disk changes.
    public mutating func removeRoot(id: UUID) {
        guard let root = roots.first(where: { $0.id == id }) else { return }
        roots.removeAll { $0.id == id }
        saved.removeAll { isPath($0.path, within: root.path) }
    }

    /// Points a root at a new location, keeping its name and colour.
    public mutating func relocateRoot(id: UUID, to url: URL) {
        guard let index = roots.firstIndex(where: { $0.id == id }) else { return }
        let oldPath = roots[index].path
        let newPath = url.canonicalPath
        roots[index].path = newPath
        for i in saved.indices where isPath(saved[i].path, within: oldPath) {
            saved[i].path = newPath + saved[i].path.dropFirst(oldPath.count)
        }
    }

    public func isSaved(_ url: URL) -> Bool {
        let path = url.plainPath
        return saved.contains { $0.path == path }
    }

    /// Pins a folder to the Saved section, or unpins it if it's already there.
    public mutating func toggleSaved(_ url: URL) {
        let path = url.plainPath
        if let index = saved.firstIndex(where: { $0.path == path }) {
            saved.remove(at: index)
        } else {
            saved.append(Place(url: .folder(path: path), color: color(forPath: path)))
        }
    }

    public mutating func setColor(_ color: FolderColor, for id: UUID) {
        if let i = roots.firstIndex(where: { $0.id == id }) { roots[i].color = color }
        if let i = saved.firstIndex(where: { $0.id == id }) { saved[i].color = color }
    }

    public func root(containingPath path: String) -> Place? {
        roots
            .filter { isPath(path, within: $0.path) }
            .max { $0.path.count < $1.path.count }
    }

    public func root(containing url: URL) -> Place? {
        root(containingPath: url.plainPath)
    }

    /// A saved pin's own colour, else the colour of the root it's in.
    public func color(forPath path: String) -> FolderColor {
        if let pin = saved.first(where: { $0.path == path }) { return pin.color }
        return root(containingPath: path)?.color ?? .mist
    }
}

/// Reads and writes the library as JSON in Application Support.
public struct LibraryStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static var standard: LibraryStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return LibraryStore(fileURL: base.appendingPathComponent("FileCue/library.json"))
    }

    public func load() -> Library {
        guard let data = try? Data(contentsOf: fileURL) else { return Library() }
        do {
            return try JSONDecoder().decode(Library.self, from: data)
        } catch {
            // Keep the unreadable file so nothing is lost, then start fresh.
            let backup = fileURL.deletingPathExtension().appendingPathExtension("unreadable.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            return Library()
        }
    }

    public func save(_ library: Library) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(library).write(to: fileURL, options: .atomic)
    }
}
