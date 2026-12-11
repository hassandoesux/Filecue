import Foundation
import UniformTypeIdentifiers

/// A broad grouping used for folder summaries and icons.
public enum FileCategory: String, Sendable, CaseIterable {
    case folder, image, video, audio, document, code, archive, other

    public init(contentType: UTType?, isFolder: Bool) {
        if isFolder { self = .folder; return }
        guard let type = contentType else { self = .other; return }
        if type.conforms(to: .image) { self = .image }
        else if type.conforms(to: .movie) || type.conforms(to: .video) { self = .video }
        else if type.conforms(to: .audio) { self = .audio }
        else if type.conforms(to: .sourceCode) || type.conforms(to: .script) { self = .code }
        else if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .presentation)
                    || type.conforms(to: .spreadsheet) || type.conforms(to: .compositeContent) { self = .document }
        else if type.conforms(to: .archive) { self = .archive }
        else { self = .other }
    }
}

/// One entry in a folder, read from the file system.
public struct FileItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    /// True for real folders. Packages (apps, Keynote files) are files.
    public let isDirectory: Bool
    public let size: Int64?
    public let modified: Date?
    public let created: Date?
    public let kindDescription: String
    public let category: FileCategory

    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey,
        .creationDateKey, .contentTypeKey, .localizedTypeDescriptionKey,
    ]

    public init(url: URL) {
        let values = try? url.resourceValues(forKeys: Set(Self.resourceKeys))
        let isFolder = values?.isDirectory == true && values?.isPackage != true
        self.url = isFolder ? URL.folder(path: url.plainPath) : url
        self.name = url.lastPathComponent
        self.isDirectory = isFolder
        self.size = isFolder ? nil : values?.fileSize.map { Int64($0) }
        self.modified = values?.contentModificationDate
        self.created = values?.creationDate
        self.kindDescription = values?.localizedTypeDescription ?? (isFolder ? "Folder" : "Document")
        self.category = FileCategory(contentType: values?.contentType, isFolder: isFolder)
    }

    // Non-optional keys for table sorting.
    public var sortSize: Int64 { size ?? -1 }
    public var sortModified: Date { modified ?? .distantPast }
}

public enum ListingError: Error, Equatable, Sendable {
    /// The folder isn't there any more.
    case missing
    /// macOS hasn't given FileCue access.
    case noAccess
    case notAFolder
    case other(String)
}

/// Counts of what a folder holds, one level deep.
public struct FolderSummary: Equatable, Sendable {
    public var folders = 0
    public var images = 0
    public var documents = 0
    public var other = 0
    public var total: Int { folders + images + documents + other }

    public init() {}

    /// "3 folders, 12 images, 4 documents, 2 other"
    public var description: String {
        var parts: [String] = []
        func add(_ n: Int, _ one: String, _ many: String) {
            if n > 0 { parts.append("\(n.formatted()) \(n == 1 ? one : many)") }
        }
        add(folders, "folder", "folders")
        add(images, "image", "images")
        add(documents, "document", "documents")
        add(other, "other", "other")
        return parts.isEmpty ? "Empty" : parts.joined(separator: ", ")
    }
}

public enum DirectoryLister {
    /// The folder's visible contents, sorted by name the way Finder sorts.
    public static func list(_ url: URL, includeHidden: Bool = false) throws -> [FileItem] {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { throw ListingError.missing }
        guard isDir.boolValue else { throw ListingError.notAFolder }
        do {
            let urls = try fm.contentsOfDirectory(
                at: url, includingPropertiesForKeys: FileItem.resourceKeys,
                options: includeHidden ? FileManager.DirectoryEnumerationOptions() : [.skipsHiddenFiles])
            return urls.map(FileItem.init(url:)).sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        } catch {
            throw classify(error)
        }
    }

    /// Only the subfolders, for the sidebar tree.
    public static func subfolders(of url: URL, includeHidden: Bool = false) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: includeHidden ? FileManager.DirectoryEnumerationOptions() : [.skipsHiddenFiles])) ?? []
        return urls
            .filter(\.isFolder)
            .map { URL.folder(path: $0.plainPath) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public static func summary(of url: URL, includeHidden: Bool = false) -> FolderSummary {
        var summary = FolderSummary()
        for item in (try? list(url, includeHidden: includeHidden)) ?? [] {
            switch item.category {
            case .folder: summary.folders += 1
            case .image: summary.images += 1
            case .document, .code: summary.documents += 1
            default: summary.other += 1
            }
        }
        return summary
    }

    static func classify(_ error: Error) -> ListingError {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            if ns.code == NSFileReadNoPermissionError { return .noAccess }
            if ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError { return .missing }
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain,
           underlying.code == Int(EPERM) || underlying.code == Int(EACCES) {
            return .noAccess
        }
        return .other(ns.localizedDescription)
    }
}
