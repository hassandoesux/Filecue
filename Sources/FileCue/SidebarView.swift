import FileCueCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: selection) {
            Label("Home", systemImage: "house")
                .tag(SidebarItem.home)
            Label("Recent", systemImage: "clock")
                .tag(SidebarItem.recent)

            if !model.library.saved.isEmpty {
                Section("Saved") {
                    ForEach(model.library.saved) { pin in
                        SavedRow(pin: pin)
                            .tag(SidebarItem.saved(pin.id))
                    }
                }
            }

            Section("Folders") {
                ForEach(model.library.roots) { root in
                    FolderTreeRow(
                        url: root.url, name: root.name, color: root.color,
                        tag: .root(root.id), root: root)
                }
                Button {
                    model.addFolderWithPanel()
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                        .foregroundStyle(Palette.inkMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AIStatusRow()
        }
        .dropDestination(for: URL.self) { urls, _ in
            let folders = urls.filter(\.isFolder)
            guard !folders.isEmpty else { return false }
            model.addFolders(folders)
            return true
        }
    }

    private var selection: Binding<SidebarItem?> {
        Binding(
            get: { model.searchText.isEmpty ? model.sidebarItem : nil },
            set: { if let item = $0 { model.select(sidebar: item) } })
    }
}

struct SavedRow: View {
    let pin: Place
    @Environment(AppModel.self) private var model
    @State private var count: Int?

    var body: some View {
        Label {
            Text(pin.name)
        } icon: {
            MiniFolder(color: pin.color)
        }
        .badge(model.showSidebarCounts ? count.map { Text($0.formatted()) } : nil)
        .task(id: model.reloadToken) {
            let url = pin.url
            let includeHidden = model.showHiddenFiles
            count = await Task.detached { (try? DirectoryLister.list(url, includeHidden: includeHidden))?.count }.value
        }
        .contextMenu {
            Button("Remove from Saved") { model.toggleSaved(pin.url) }
            Button("Show in Finder") { model.reveal([pin.url]) }
            ColorMenu(current: pin.color) { model.setColor($0, for: pin) }
        }
    }
}

/// A folder in the sidebar that can be opened to show its subfolders.
struct FolderTreeRow: View {
    let url: URL
    let name: String
    let color: FolderColor
    let tag: SidebarItem
    /// Set for the top row of an added folder.
    var root: Place?

    @Environment(AppModel.self) private var model
    @State private var isExpanded = false
    @State private var subfolders: [URL]?

    var body: some View {
        Group {
            if let subfolders, !subfolders.isEmpty {
                DisclosureGroup(isExpanded: $isExpanded) {
                    if isExpanded {
                        ForEach(subfolders, id: \.self) { child in
                            FolderTreeRow(
                                url: child, name: child.lastPathComponent, color: color,
                                tag: .folder(child))
                        }
                    }
                } label: {
                    label.tag(tag)
                }
            } else {
                label.tag(tag)
            }
        }
        .task(id: model.reloadToken) {
            let folder = self.url
            let includeHidden = model.showHiddenFiles
            subfolders = await Task.detached { DirectoryLister.subfolders(of: folder, includeHidden: includeHidden) }.value
        }
        .onChange(of: model.currentFolder) { _, folder in
            // Open the tree down to the folder being shown.
            if let folder, folder.plainPath.hasPrefix(url.plainPath + "/") { isExpanded = true }
        }
    }

    private var label: some View {
        Label {
            Text(name).lineLimit(1)
        } icon: {
            MiniFolder(color: color)
        }
        .badge(rootBadge)
        .contextMenu {
            Button("Show in Finder") { model.reveal([url]) }
            Button(model.library.isSaved(url) ? "Remove from Saved" : "Save to Sidebar") {
                model.toggleSaved(url)
            }
            if let root {
                ColorMenu(current: root.color) { model.setColor($0, for: root) }
                Divider()
                Button("Remove from FileCue") { model.removeRoot(root) }
            }
        }
    }

    private var rootBadge: Text? {
        guard let root, model.showSidebarCounts, model.indexStatus == .ready else { return nil }
        return Text(model.index.fileCount(in: root.id).formatted())
    }
}

struct ColorMenu: View {
    let current: FolderColor
    let choose: (FolderColor) -> Void

    var body: some View {
        Menu("Colour") {
            ForEach(FolderColor.allCases, id: \.self) { color in
                Button {
                    choose(color)
                } label: {
                    if color == current {
                        Label(color.displayName, systemImage: "checkmark")
                    } else {
                        Text(color.displayName)
                    }
                }
            }
        }
    }
}
