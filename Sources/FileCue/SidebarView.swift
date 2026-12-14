import FileCueCore
import SwiftUI

/// A native macOS sidebar: system selection, badges and disclosure, with Paper & Sky
/// folder colours. Private AI status and Settings sit at the bottom.
struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: selection) {
            Label("Home", systemImage: "house").tag(SidebarItem.home)
            Label("Recent", systemImage: "clock").tag(SidebarItem.recent)
            Label("Tidy", systemImage: "wand.and.stars").tag(SidebarItem.tidy)

            if !model.library.saved.isEmpty {
                Section("Saved") {
                    ForEach(model.library.saved) { pin in
                        SavedRow(pin: pin).tag(SidebarItem.saved(pin.id))
                    }
                }
            }

            Section("Folders") {
                ForEach(model.library.roots) { root in
                    FolderTreeRow(url: root.url, name: root.name, color: root.color,
                                  tag: .root(root.id), root: root)
                }
                Button {
                    model.addFolderWithPanel()
                } label: {
                    Label("Add Folder…", systemImage: "plus")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                AIStatusCard()
                SettingsRow()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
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

/// The small coloured folder used for saved folders, as in the design.
struct ColorFolderGlyph: View {
    let color: FolderColor

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2).fill(color.back).frame(width: 16, height: 11)
            RoundedRectangle(cornerRadius: 2).fill(color.front).frame(width: 16, height: 8)
        }
        .frame(width: 16, height: 12)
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
            ColorFolderGlyph(color: pin.color)
        }
        .badge(model.showSidebarCounts ? count ?? 0 : 0)
        .help(Formatters.abbreviated(pin.path))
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

/// A folder in the sidebar that opens to show its subfolders.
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
                            FolderTreeRow(url: child, name: child.lastPathComponent, color: color, tag: .folder(child))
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
            if let folder, folder.plainPath.hasPrefix(url.plainPath + "/") { isExpanded = true }
        }
    }

    private var label: some View {
        Label {
            Text(name).lineLimit(1).truncationMode(.tail)
        } icon: {
            Image(systemName: "folder")
        }
        .badge(rootBadge)
        .help(name)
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

    private var rootBadge: Int {
        guard let root, model.showSidebarCounts, model.indexStatus == .ready else { return 0 }
        return model.index.fileCount(in: root.id)
    }
}

/// One sidebar line: icon, name, optional count. Selected rows get the mist fill.
struct SidebarRow<Icon: View>: View {
    let title: String
    var count: Int?
    let isSelected: Bool
    var muted = false
    var indent: CGFloat = 0
    /// nil: no disclosure arrow. true/false: open or closed.
    var disclosure: Bool?
    @ViewBuilder let icon: () -> Icon
    let action: () -> Void
    var toggle: (() -> Void)?

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 4) {
            if let disclosure {
                Button { toggle?() } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(disclosure ? 90 : 0))
                        .foregroundStyle(Palette.inkMuted)
                        .frame(width: 14, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(disclosure ? "Collapse \(title)" : "Expand \(title)")
            } else if indent > 0 || toggle != nil {
                Color.clear.frame(width: 14, height: 1)
            }

            Button(action: action) {
                HStack(spacing: 8) {
                    icon()
                        .font(.body)
                        .foregroundStyle(isSelected ? Palette.ink : Palette.inkMuted)
                        .frame(width: 18)
                    Text(title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(muted ? Palette.inkMuted : Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if let count {
                        Text(count.formatted())
                            .font(.callout)
                            .foregroundStyle(Palette.inkMuted)
                            .monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(title)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        }
        .padding(.leading, 8 + indent)
        .padding(.trailing, 10)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Palette.mist : isHovering ? Palette.surface2.opacity(0.7) : .clear))
        .onHover { isHovering = $0 }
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

/// Settings, at the bottom of the sidebar.
struct SettingsRow: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        SidebarRow(title: "Settings", isSelected: false) {
            Image(systemName: "gearshape")
        } action: {
            openSettings()
        }
        .help("Settings (⌘,)")
    }
}
