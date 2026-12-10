import AppKit
import FileCueCore
import Observation
import SwiftUI

enum Destination: Hashable {
    case home
    case recent
    case folder(URL)

    var showsPreview: Bool {
        if case .home = self { return false }
        return true
    }
}

enum ViewMode: String, CaseIterable {
    case grid, list
}

enum SidebarItem: Hashable {
    case home, recent
    case saved(UUID)
    case root(UUID)
    case folder(URL)
}

enum IndexStatus: Equatable {
    case idle
    case reading(Int)
    case ready
}

struct Crumb: Hashable {
    let name: String
    let url: URL?
}

/// App state: the folders, where the window is, what's selected, and the name index.
@MainActor
@Observable
final class AppModel {
    var library: Library {
        didSet { persist() }
    }

    private(set) var destination: Destination = .home
    private var backStack: [Destination] = []
    private var forwardStack: [Destination] = []

    var viewMode: ViewMode {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "viewMode") }
    }

    var showPreview: Bool {
        didSet { UserDefaults.standard.set(showPreview, forKey: "showPreview") }
    }

    var selection: Set<URL> = []
    /// The toolbar search field. When it has text, the window shows results.
    var searchText = ""
    /// Bumped to make open folders read the disk again.
    private(set) var reloadToken = UUID()
    /// A short message for the person, shown at the bottom of the window.
    var notice: String?

    private(set) var index: NameIndex = .empty
    private(set) var indexStatus: IndexStatus = .idle
    private(set) var busyFolders: [BusyFolder] = []
    private(set) var recentFiles: [IndexEntry] = []

    private let store: LibraryStore
    private var indexCancel: CancelToken?

    init(store: LibraryStore = .standard) {
        self.store = store
        self.library = store.load()
        let defaults = UserDefaults.standard
        self.viewMode = ViewMode(rawValue: defaults.string(forKey: "viewMode") ?? "") ?? .grid
        self.showPreview = defaults.object(forKey: "showPreview") as? Bool ?? true
        // Launch arguments used by the screenshot job, e.g. `-FileCueStartFolder /path`.
        if let start = defaults.string(forKey: "FileCueStartFolder") {
            destination = .folder(.folder(path: start))
        }
        if let query = defaults.string(forKey: "FileCueStartSearch") {
            searchText = query
        }
        if let select = defaults.string(forKey: "FileCueSelect") {
            selection = [URL(fileURLWithPath: select)]
        }
        rebuildIndex()
    }

    private func persist() {
        do {
            try store.save(library)
        } catch {
            notice = "FileCue couldn't save your folder list: \(error.localizedDescription)"
        }
    }

    // MARK: Navigation

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func go(_ target: Destination) {
        var target = target
        if case .folder(let url) = target { target = .folder(.folder(path: url.plainPath)) }
        searchText = ""
        guard target != destination else { return }
        backStack.append(destination)
        forwardStack.removeAll()
        destination = target
        selection = []
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(destination)
        destination = previous
        selection = []
        searchText = ""
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(destination)
        destination = next
        selection = []
        searchText = ""
    }

    /// Up to the enclosing folder, but not above the folder that was added.
    func goUp() {
        guard case .folder(let url) = destination,
              let root = library.root(containing: url),
              url.plainPath != root.path else { return }
        go(.folder(url.deletingLastPathComponent()))
    }

    var currentFolder: URL? {
        if case .folder(let url) = destination { return url }
        return nil
    }

    var sidebarItem: SidebarItem? {
        switch destination {
        case .home: return .home
        case .recent: return .recent
        case .folder(let url):
            let path = url.plainPath
            if let pin = library.saved.first(where: { $0.path == path }) { return .saved(pin.id) }
            if let root = library.roots.first(where: { $0.path == path }) { return .root(root.id) }
            return .folder(url)
        }
    }

    func select(sidebar item: SidebarItem) {
        switch item {
        case .home: go(.home)
        case .recent: go(.recent)
        case .saved(let id):
            if let pin = library.saved.first(where: { $0.id == id }) { go(.folder(pin.url)) }
        case .root(let id):
            if let root = library.roots.first(where: { $0.id == id }) { go(.folder(root.url)) }
        case .folder(let url): go(.folder(url))
        }
    }

    var breadcrumbs: [Crumb] {
        switch destination {
        case .home: return [Crumb(name: "Home", url: nil)]
        case .recent: return [Crumb(name: "Recent", url: nil)]
        case .folder(let url):
            guard let root = library.root(containing: url) else {
                return [Crumb(name: url.lastPathComponent, url: url)]
            }
            var crumbs = [Crumb(name: root.name, url: root.url)]
            var current = root.url
            for part in url.plainPath.dropFirst(root.path.count).split(separator: "/") {
                current = current.appendingPathComponent(String(part), isDirectory: true)
                crumbs.append(Crumb(name: String(part), url: .folder(path: current.plainPath)))
            }
            return crumbs
        }
    }

    /// The name shown for a folder: the root's own name, else the folder's.
    func displayName(for url: URL) -> String {
        let path = url.plainPath
        return library.roots.first(where: { $0.path == path })?.name ?? url.lastPathComponent
    }

    func color(for url: URL) -> FolderColor {
        library.color(forPath: url.plainPath)
    }

    /// "Work › Invoices", for search results and Recent.
    func location(ofParent path: String) -> String {
        guard let root = library.root(containingPath: path) else { return Formatters.abbreviated(path) }
        let rest = path.dropFirst(root.path.count).split(separator: "/").map(String.init)
        return ([root.name] + rest).joined(separator: " › ")
    }

    // MARK: Selection and opening

    func select(_ url: URL, extending: Bool) {
        if extending {
            if selection.contains(url) { selection.remove(url) } else { selection.insert(url) }
        } else {
            selection = [url]
        }
    }

    /// What the preview pane shows: the one selected item, else the open folder.
    var previewURL: URL? {
        if selection.count == 1, let url = selection.first { return url }
        if selection.isEmpty { return currentFolder }
        return nil
    }

    func open(_ urls: [URL]) {
        if let folder = urls.first(where: \.isFolder) {
            go(.folder(folder))
        }
        for url in urls where !url.isFolder {
            NSWorkspace.shared.open(url)
        }
    }

    func open(_ url: URL) { open([url]) }

    func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyPaths(_ urls: [URL]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    // MARK: Folders

    func addFolderWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Folder"
        panel.message = "Choose folders for FileCue to show and search. Nothing leaves this Mac."
        if panel.runModal() == .OK {
            addFolders(panel.urls)
        }
    }

    func addFolders(_ urls: [URL]) {
        var added: Place?
        var existing: Place?
        for url in urls where url.isFolder {
            switch library.addRoot(url) {
            case .added(let place): added = place
            case .alreadyIncluded(let place): existing = place
            }
        }
        if let added {
            rebuildIndex()
            go(.folder(added.url))
        } else if let existing, let url = urls.first {
            notice = "\(url.lastPathComponent) is already in FileCue, inside \(existing.name)."
            go(.folder(url))
        }
    }

    func addStandardFolder(_ directory: FileManager.SearchPathDirectory) {
        if let url = FileManager.default.urls(for: directory, in: .userDomainMask).first {
            addFolders([url])
        }
    }

    func removeRoot(_ root: Place) {
        library.removeRoot(id: root.id)
        if let folder = currentFolder, isPath(folder.plainPath, within: root.path) {
            backStack.removeAll()
            forwardStack.removeAll()
            destination = .home
        }
        rebuildIndex()
    }

    func relocateRoot(_ root: Place) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use This Folder"
        panel.message = "Find where \(root.name) is now."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        library.relocateRoot(id: root.id, to: url)
        backStack.removeAll()
        forwardStack.removeAll()
        destination = .folder(.folder(path: url.canonicalPath))
        refresh()
    }

    func toggleSaved(_ url: URL) {
        library.toggleSaved(url)
    }

    func setColor(_ color: FolderColor, for place: Place) {
        library.setColor(color, for: place.id)
    }

    // MARK: Index

    func refresh() {
        reloadToken = UUID()
        rebuildIndex()
    }

    /// Folders open in the window read the disk again; the index is left alone.
    func reloadListings() {
        reloadToken = UUID()
    }

    func rebuildIndex() {
        indexCancel?.cancel()
        let cancel = CancelToken()
        indexCancel = cancel
        let roots = library.roots
        guard !roots.isEmpty else {
            index = .empty
            busyFolders = []
            recentFiles = []
            indexStatus = .ready
            return
        }
        indexStatus = .reading(0)
        Task {
            let result = await Task.detached(priority: .utility) {
                let built = NameIndex.build(roots: roots, cancel: cancel) { count in
                    Task { @MainActor [weak self] in
                        if !cancel.isCancelled { self?.indexStatus = .reading(count) }
                    }
                }
                return (built, Activity.busyFolders(in: built), Activity.recentFiles(in: built, limit: 200))
            }.value
            guard !cancel.isCancelled else { return }
            index = result.0
            busyFolders = result.1
            recentFiles = result.2
            indexStatus = .ready
        }
    }

    func search(_ query: String, limit: Int) async -> [SearchHit] {
        let snapshot = self.index
        return await Task.detached(priority: .userInitiated) {
            snapshot.search(query, limit: limit)
        }.value
    }
}
