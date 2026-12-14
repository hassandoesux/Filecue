import AppKit
import FileCueCore
import Observation
import SwiftUI

enum Destination: Hashable {
    case home
    case recent
    case folder(URL)
    /// Ask Cue results for a description.
    case cue(String)
    /// Duplicates, sizes, compare, renames and the Activity list.
    case tidy

    var showsPreview: Bool {
        switch self {
        case .home, .tidy: return false
        default: return true
        }
    }
}

enum ViewMode: String, CaseIterable {
    case grid, list
}

enum Theme: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }

    var title: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum IconSize: String, CaseIterable, Identifiable {
    case small, medium, large
    var id: Self { self }
    var title: String { rawValue.capitalized }

    /// Thumbnail side in the grid.
    var side: CGFloat {
        switch self {
        case .small: return 64
        case .medium: return 88
        case .large: return 124
        }
    }
}

enum StartScreen: String, CaseIterable, Identifiable {
    case home, lastFolder
    var id: Self { self }

    var title: String {
        switch self {
        case .home: return "Home"
        case .lastFolder: return "The last folder you had open"
        }
    }
}

/// Stored preferences. Each key is read once at launch and written on change.
private enum Pref {
    static let theme = "theme"
    static let iconSize = "iconSize"
    static let startScreen = "startScreen"
    static let lastFolder = "lastFolder"
    static let showExtensions = "showExtensions"
    static let showHiddenFiles = "showHiddenFiles"
    static let foldersFirst = "foldersFirst"
    static let animateFolders = "animateFolders"
    static let showSidebarCounts = "showSidebarCounts"
    static let skipDependencyFolders = "skipDependencyFolders"
    static let searchIncludesFolders = "searchIncludesFolders"

    static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    static func value<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
        UserDefaults.standard.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
    }

    static func set(_ value: Any?, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}

enum SidebarItem: Hashable {
    case home, recent, tidy
    case saved(UUID)
    case root(UUID)
    case folder(URL)
}

/// A description waiting for the person to read the Ask Cue introduction.
struct PendingCue: Identifiable {
    let id = UUID()
    let text: String
}

/// What Ask Cue found for a reading of a description.
struct CueOutcome {
    var results: [CueResult]
    var relaxation: CueRelaxation?
    var sizes: [String: Int64]
    /// True when nothing matched every filter and these match only some words.
    var isLoose = false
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

    // MARK: Preferences (Settings window)

    var theme: Theme {
        didSet { Pref.set(theme.rawValue, Pref.theme); applyTheme() }
    }
    var iconSize: IconSize {
        didSet { Pref.set(iconSize.rawValue, Pref.iconSize) }
    }
    var startScreen: StartScreen {
        didSet { Pref.set(startScreen.rawValue, Pref.startScreen) }
    }
    var showExtensions: Bool {
        didSet { Pref.set(showExtensions, Pref.showExtensions) }
    }
    var showHiddenFiles: Bool {
        didSet { Pref.set(showHiddenFiles, Pref.showHiddenFiles); refresh() }
    }
    var foldersFirst: Bool {
        didSet { Pref.set(foldersFirst, Pref.foldersFirst) }
    }
    var animateFolders: Bool {
        didSet { Pref.set(animateFolders, Pref.animateFolders) }
    }
    var showSidebarCounts: Bool {
        didSet { Pref.set(showSidebarCounts, Pref.showSidebarCounts) }
    }
    var skipDependencyFolders: Bool {
        didSet { Pref.set(skipDependencyFolders, Pref.skipDependencyFolders); rebuildIndex() }
    }
    var searchIncludesFolders: Bool {
        didSet { Pref.set(searchIncludesFolders, Pref.searchIncludesFolders) }
    }

    // MARK: Ask Cue

    let ai = PrivateAI()
    var aiMode: AIMode {
        didSet {
            Pref.set(aiMode.rawValue, "aiMode")
            cueCache.removeAll()
            if aiMode == .privateAI {
                Task { await ai.refresh(downloadIfNeeded: true) }
            } else {
                AIEngine.shared.stop()
            }
        }
    }
    /// Off once the person ticks "Don't show this again" in the introduction.
    var cueIntroSeen: Bool {
        didSet { Pref.set(cueIntroSeen, "cueIntroSeen") }
    }
    var pendingCue: PendingCue?
    private var cueCache: [String: CueQuery] = [:]

    // MARK: Own key and reading inside files

    var cloudProvider: CloudProvider {
        didSet { Pref.set(cloudProvider.rawValue, "cloudProvider"); hasCloudKey = Keychain.get(cloudProvider.rawValue) != nil }
    }
    var cloudModel: String {
        didSet { Pref.set(cloudModel, "cloudModel") }
    }
    /// Show what will be sent and ask, every time. On by default.
    var askBeforeSending: Bool {
        didSet { Pref.set(askBeforeSending, "askBeforeSending") }
    }
    var hasCloudKey = false
    var pendingConsent: ConsentRequest?

    let content: ContentStore? = try? ContentStore(url: ContentStore.standardURL)
    var readInsideFiles: Bool {
        didSet { Pref.set(readInsideFiles, "readInsideFiles"); startContentIndexing() }
    }
    var readPictures: Bool {
        didSet { Pref.set(readPictures, "readPictures"); startContentIndexing() }
    }
    var contentStatus: ContentStatus = .off
    var contentCancel: CancelToken?

    // MARK: Tidy (the agent's file changes)

    /// Cue moves plain copies ("Invoice (1).pdf") to the Trash on its own.
    var autoTrashCopies: Bool {
        didSet { Pref.set(autoTrashCopies, "autoTrashCopies") }
    }
    /// Cue renames unclear files (IMG_3310.jpg) on its own, with private AI.
    var autoRename: Bool {
        didSet { Pref.set(autoRename, "autoRename") }
    }
    private(set) var activity: [ActivityEntry] = []
    /// The activity entry the notice offers to undo.
    var noticeUndo: UUID?
    private(set) var duplicates: [DuplicateGroup]?
    private(set) var isScanningDuplicates = false
    private let activityStore = ActivityStore.standard
    private var didAutoTidy = false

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
        self.theme = Pref.value(Pref.theme, Theme.system)
        self.iconSize = Pref.value(Pref.iconSize, IconSize.medium)
        self.startScreen = Pref.value(Pref.startScreen, StartScreen.home)
        self.showExtensions = Pref.bool(Pref.showExtensions, true)
        self.showHiddenFiles = Pref.bool(Pref.showHiddenFiles, false)
        self.foldersFirst = Pref.bool(Pref.foldersFirst, true)
        self.animateFolders = Pref.bool(Pref.animateFolders, true)
        self.showSidebarCounts = Pref.bool(Pref.showSidebarCounts, true)
        self.skipDependencyFolders = Pref.bool(Pref.skipDependencyFolders, true)
        self.searchIncludesFolders = Pref.bool(Pref.searchIncludesFolders, true)
        self.aiMode = Pref.value("aiMode", AIMode.privateAI)
        self.cueIntroSeen = Pref.bool("cueIntroSeen", false)
        self.cloudProvider = Pref.value("cloudProvider", CloudProvider.anthropic)
        self.cloudModel = defaults.string(forKey: "cloudModel") ?? ""
        self.askBeforeSending = Pref.bool("askBeforeSending", true)
        self.readInsideFiles = Pref.bool("readInsideFiles", true)
        self.readPictures = Pref.bool("readPictures", true)
        self.autoTrashCopies = Pref.bool("autoTrashCopies", true)
        self.autoRename = Pref.bool("autoRename", false)
        self.activity = activityStore.load()
        self.hasCloudKey = Keychain.get(cloudProvider.rawValue) != nil
        if defaults.bool(forKey: "FileCueStartTidy") { destination = .tidy }
        if let cue = defaults.string(forKey: "FileCueStartCue") {
            destination = .cue(cue)
        }
        if startScreen == .lastFolder, let last = defaults.string(forKey: Pref.lastFolder),
           library.root(containingPath: last) != nil, FileManager.default.fileExists(atPath: last) {
            destination = .folder(.folder(path: last))
        }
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
        rememberFolder()
    }

    private func rememberFolder() {
        if let folder = currentFolder { Pref.set(folder.plainPath, Pref.lastFolder) }
    }

    /// Puts the window in light, dark or the system's appearance.
    func applyTheme() {
        NSApplication.shared.appearance = theme.appearance
    }

    /// Settings back to how FileCue first opens. Folders are kept.
    func resetPreferences() {
        theme = .system
        iconSize = .medium
        startScreen = .home
        viewMode = .grid
        showPreview = true
        showExtensions = true
        foldersFirst = true
        animateFolders = true
        showSidebarCounts = true
        searchIncludesFolders = true
        if showHiddenFiles { showHiddenFiles = false }
        if !skipDependencyFolders { skipDependencyFolders = true }
    }

    /// A file's name as shown, without its extension if that's turned off.
    func label(_ name: String, isFolder: Bool) -> String {
        guard !showExtensions, !isFolder else { return name }
        let stem = (name as NSString).deletingPathExtension
        return stem.isEmpty ? name : stem
    }

    /// Folders before files when that's turned on; otherwise the order given.
    func arranged(_ items: [FileItem]) -> [FileItem] {
        guard foldersFirst else { return items }
        return items.filter(\.isDirectory) + items.filter { !$0.isDirectory }
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(destination)
        destination = previous
        selection = []
        searchText = ""
        rememberFolder()
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(destination)
        destination = next
        selection = []
        searchText = ""
        rememberFolder()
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
        case .cue: return nil
        case .tidy: return .tidy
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
        case .tidy: go(.tidy)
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
        case .cue: return [Crumb(name: "Ask Cue", url: nil)]
        case .tidy: return [Crumb(name: "Tidy", url: nil)]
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

    /// The window title in the toolbar, as macOS apps show it.
    var windowTitle: String {
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty { return "Search" }
        switch destination {
        case .home: return "Home"
        case .recent: return "Recent"
        case .tidy: return "Tidy"
        case .cue: return "Ask Cue"
        case .folder(let url): return displayName(for: url)
        }
    }

    /// Under the title: where a folder is, or what a page is about.
    var windowSubtitle: String {
        if !searchText.trimmingCharacters(in: .whitespaces).isEmpty { return "Matched by name" }
        switch destination {
        case .folder(let url):
            let crumbs = breadcrumbs.dropLast().map(\.name)
            return crumbs.isEmpty ? Formatters.abbreviated((url.plainPath as NSString).deletingLastPathComponent) : crumbs.joined(separator: " › ")
        case .home: return library.roots.isEmpty ? "" : "\(Formatters.files(index.fileCount)) in \(library.roots.count) folder\(library.roots.count == 1 ? "" : "s")"
        case .recent: return "Newest first"
        case .tidy: return "Copies, sizes and names"
        case .cue: return "Private search"
        }
    }

    /// The name shown for a folder: the root's own name, else the folder's.
    func displayName(for url: URL) -> String {
        let path = url.plainPath
        return library.roots.first(where: { $0.path == path })?.name ?? url.lastPathComponent
    }

    /// A saved folder's or added folder's own colour; other folders get a steady
    /// colour from their name, so a folder of folders looks like the design.
    func color(for url: URL) -> FolderColor {
        let path = url.plainPath
        if let pin = library.saved.first(where: { $0.path == path }) { return pin.color }
        if let root = library.roots.first(where: { $0.path == path }) { return root.color }
        let name = url.lastPathComponent.lowercased()
        let sum = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        return FolderColor.allCases[sum % FolderColor.allCases.count]
    }

    /// A busy folder's name, with its parent when another busy folder has the same name
    /// ("09 NOV › ALL" and "10 NOV › ALL").
    func busyName(_ folder: BusyFolder) -> String {
        let clashes = busyFolders.filter { $0.name == folder.name }.count > 1
        guard clashes else { return folder.name }
        let parent = (folder.path as NSString).deletingLastPathComponent
        return "\((parent as NSString).lastPathComponent) › \(folder.name)"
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

    // MARK: Ask Cue

    /// Runs Ask Cue for a description, after the introduction the first time.
    func ask(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !cueIntroSeen && aiMode == .privateAI {
            pendingCue = PendingCue(text: text)
        } else {
            go(.cue(text))
        }
    }

    func confirmIntro(_ pending: PendingCue, dontShowAgain: Bool) {
        if dontShowAgain { cueIntroSeen = true }
        pendingCue = nil
        go(.cue(pending.text))
    }

    /// How Ask Cue reads a description: with private AI when it's ready, else with rules.
    func interpret(_ text: String) async -> CueQuery {
        if let cached = cueCache[text] { return cached }
        let folders = CueMatcher.folderNames(index: index, library: library)
        let rules = RuleReader(folderNames: folders).read(text)
        if let cloud = cloudBackend {
            let items = ["Your words: “\(text)”", "The names of your folders, so it can tell which one you mean: \(folders.prefix(12).joined(separator: ", "))\(folders.count > 12 ? "…" : "")"]
            guard await requestConsent(purpose: "read your description", items: items) else { return rules }
            do {
                let query = try await CueReading.interpret(text, backend: cloud, folders: folders, rules: rules)
                cueCache[text] = query
                return query
            } catch {
                notice = ((error as? LocalizedError)?.errorDescription ?? "Your provider couldn't read that.") + " FileCue used simple rules instead."
                return rules
            }
        }
        guard aiMode == .privateAI, ai.status.isReady else { return rules }
        do {
            let query = try await ai.interpret(text, folders: folders, rules: rules)
            cueCache[text] = query
            return query
        } catch OllamaClient.Failure.notRunning {
            await ai.refresh()
            return rules
        } catch {
            notice = "Private AI couldn't read that, so FileCue used simple rules instead."
            return rules
        }
    }

    /// Matches a reading against the folders, with Spotlight for words inside files.
    func match(_ query: CueQuery) async -> CueOutcome {
        let index = self.index
        let library = self.library
        let content = await contentHits(for: query)
        return await Task.detached(priority: .userInitiated) {
            var results = CueMatcher.match(query, in: index, library: library, content: content)
            var isLoose = false
            if results.isEmpty {
                results = CueMatcher.matchLoosely(query, in: index, library: library, content: content)
                isLoose = !results.isEmpty
            }
            let relaxation = results.isEmpty
                ? CueMatcher.relaxation(for: query, in: index, library: library, content: content)
                : nil
            var sizes: [String: Int64] = [:]
            for result in results.prefix(300) where !result.entry.isDirectory {
                if let size = try? result.entry.url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    sizes[result.entry.path] = Int64(size)
                }
            }
            return CueOutcome(results: results, relaxation: relaxation, sizes: sizes, isLoose: isLoose)
        }.value
    }

    // MARK: Tidy

    private func record(_ entry: ActivityEntry, notice text: String) {
        activity.insert(entry, at: 0)
        activityStore.save(activity)
        notice = text
        noticeUndo = entry.id
        reloadListings()
        rebuildIndex()
    }

    func moveToTrash(_ urls: [URL], title: String? = nil, automatic: Bool = false) {
        guard !urls.isEmpty else { return }
        let result = FileChanges.trash(urls)
        guard !result.changes.isEmpty else {
            notice = "FileCue couldn't move \(urls.count == 1 ? urls[0].lastPathComponent : "those files") to the Trash."
            return
        }
        let count = result.changes.count
        let name = count == 1 ? "“\(URL(fileURLWithPath: result.changes[0].from).lastPathComponent)”" : "\(count) files"
        let entry = ActivityEntry(title: title ?? "Moved \(name) to the Trash", detail: nil,
                                  automatic: automatic, changes: result.changes)
        record(entry, notice: entry.title + ".")
        if let groups = duplicates {
            let gone = Set(result.changes.map(\.from))
            duplicates = groups.compactMap { group in
                let left = group.files.filter { !gone.contains($0.path) }
                guard left.count > 1 else { return nil }
                var copy = DuplicateGroup(files: left, size: group.size, keep: group.keep)
                if gone.contains(group.keep.path) { copy.keep = DuplicateFinder.chooseKeeper(left) }
                return copy
            }
        }
    }

    func rename(_ pairs: [(URL, URL)], automatic: Bool = false) {
        guard !pairs.isEmpty else { return }
        let result = FileChanges.rename(pairs)
        guard !result.changes.isEmpty else {
            notice = "FileCue couldn't rename those files. A file with the new name may already exist."
            return
        }
        let count = result.changes.count
        let title = count == 1
            ? "Renamed “\(URL(fileURLWithPath: result.changes[0].from).lastPathComponent)” to “\(URL(fileURLWithPath: result.changes[0].to).lastPathComponent)”"
            : "Renamed \(count) files"
        record(ActivityEntry(title: title, automatic: automatic, changes: result.changes), notice: title + ".")
    }

    func copy(_ pairs: [(URL, URL)], title: String) {
        guard !pairs.isEmpty else { return }
        let result = FileChanges.copy(pairs)
        guard !result.changes.isEmpty else {
            notice = "FileCue couldn't copy those files."
            return
        }
        record(ActivityEntry(title: title, automatic: false, changes: result.changes), notice: title + ".")
    }

    func undo(_ id: UUID) {
        guard let index = activity.firstIndex(where: { $0.id == id }), !activity[index].undone else { return }
        let problems = FileChanges.undo(activity[index].changes)
        activity[index].undone = true
        activityStore.save(activity)
        noticeUndo = nil
        notice = problems == 0
            ? "Undone: \(activity[index].title.prefix(1).lowercased() + activity[index].title.dropFirst())."
            : "Undone, except \(problems) file\(problems == 1 ? "" : "s") that had moved or been replaced since."
        duplicates = nil
        reloadListings()
        rebuildIndex()
    }

    func scanDuplicates() async {
        guard !isScanningDuplicates else { return }
        isScanningDuplicates = true
        let snapshot = index
        let groups = await Task.detached(priority: .utility) {
            DuplicateFinder.find(in: snapshot, minimumSize: 1)
        }.value
        duplicates = groups
        isScanningDuplicates = false
    }

    func setKeeper(_ entry: IndexEntry, in group: DuplicateGroup) {
        guard var groups = duplicates, let i = groups.firstIndex(where: { $0.id == group.id }) else { return }
        groups[i].keep = entry
        duplicates = groups
    }

    func trashExtras(of groups: [DuplicateGroup]) {
        let extras = groups.flatMap(\.extras).map(\.url)
        let bytes = groups.reduce(Int64(0)) { $0 + $1.wasted }
        moveToTrash(extras, title: "Moved \(extras.count) extra cop\(extras.count == 1 ? "y" : "ies") to the Trash, freeing \(Formatters.bytes(bytes))")
    }

    /// What Cue does on its own after reading the folders: plain copies to the Trash, and,
    /// if turned on, clear names for unclear files. Everything lands in Activity with Undo.
    func autoTidy() async {
        if autoTrashCopies {
            await scanDuplicates()
            let recent = Date().addingTimeInterval(-10 * 60)
            var extras: [URL] = []
            var bytes: Int64 = 0
            for group in duplicates ?? [] where FileManager.default.fileExists(atPath: group.keep.path) {
                for extra in group.extras where DuplicateFinder.isSafeToRemoveAutomatically(extra, keeping: group.keep)
                    && (extra.modified ?? .distantPast) < recent {
                    extras.append(extra.url)
                    bytes += group.size
                }
            }
            if !extras.isEmpty {
                moveToTrash(extras, title: "Cue moved \(extras.count) cop\(extras.count == 1 ? "y" : "ies") to the Trash, freeing \(Formatters.bytes(bytes))",
                            automatic: true)
            }
        }
        if autoRename && ai.status.isReady {
            let candidates = index.entries
                .filter { !$0.isDirectory && UnclearName.isUnclear($0.name) && ($0.modified ?? .distantPast) < Date().addingTimeInterval(-10 * 60) }
                .sorted { $0.sortModified > $1.sortModified }
                .prefix(20)
            var pairs: [(URL, URL)] = []
            for entry in candidates {
                guard let stem = await suggestName(for: entry.url, useAI: true, allowRules: false) else { continue }
                let target = UnclearName.destination(for: entry.url, newStem: stem) { FileManager.default.fileExists(atPath: $0) }
                pairs.append((entry.url, target))
            }
            if !pairs.isEmpty { rename(pairs, automatic: true) }
        }
    }

    /// A clear name for a file, read from what's inside it. Private AI when ready, else simple rules.
    func suggestName(for url: URL, useAI: Bool = true, allowRules: Bool = true) async -> String? {
        let extract = await Task.detached(priority: .utility) { TextExtractor.extract(url) }.value
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        if useAI, aiMode == .privateAI, ai.status.isReady,
           let name = await ai.suggestName(currentName: url.lastPathComponent, extract: extract, date: date) {
            return name
        }
        guard allowRules else { return nil }
        return RenameSuggester.heuristic(for: url.lastPathComponent, extract: extract, date: date)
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
        let includeHidden = showHiddenFiles
        let skipped = skipDependencyFolders ? NameIndex.skippedFolderNames : []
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
                let built = NameIndex.build(
                    roots: roots, includeHidden: includeHidden, skipping: skipped, cancel: cancel
                ) { count in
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
            duplicates = nil
            startContentIndexing()
            if !didAutoTidy {
                didAutoTidy = true
                Task { await autoTidy() }
            }
        }
    }

    func search(_ query: String, limit: Int) async -> [SearchHit] {
        let snapshot = self.index
        let includeFolders = searchIncludesFolders
        return await Task.detached(priority: .userInitiated) {
            let hits = snapshot.search(query, limit: includeFolders ? limit : limit * 4)
            return Array((includeFolders ? hits : hits.filter { !$0.entry.isDirectory }).prefix(limit))
        }.value
    }
}
