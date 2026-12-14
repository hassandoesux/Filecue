import FileCueCore
import SwiftUI

/// The sidebar from the Paper & Sky designs: quiet outline icons, plain counts,
/// a mist highlight for the open place, private AI status and Settings at the bottom.
struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // The system sidebar list keeps clicks and drawing in step under the toolbar;
        // a plain ScrollView here put every click one row too high.
        List {
            Group {
                SidebarRow(title: "Home", isSelected: selected == .home) {
                    Image(systemName: "house")
                } action: { model.go(.home) }
                SidebarRow(title: "Recent", isSelected: selected == .recent) {
                    Image(systemName: "clock")
                } action: { model.go(.recent) }
                SidebarRow(title: "Tidy", isSelected: selected == .tidy) {
                    Image(systemName: "wand.and.stars")
                } action: { model.go(.tidy) }
            }
            .sidebarListRow()

            if !model.library.saved.isEmpty {
                SidebarHeader(title: "Saved").sidebarListRow()
                ForEach(model.library.saved) { pin in
                    SavedRow(pin: pin, isSelected: selected == .saved(pin.id))
                        .sidebarListRow()
                }
            }

            SidebarHeader(title: "Folders").sidebarListRow()
            ForEach(model.library.roots) { root in
                FolderTreeRow(url: root.url, name: root.name, color: root.color,
                              tag: .root(root.id), depth: 0, root: root)
                    .sidebarListRow()
            }
            SidebarRow(title: "Add Folder…", isSelected: false, muted: true) {
                Image(systemName: "plus")
            } action: { model.addFolderWithPanel() }
            .sidebarListRow()
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                AIStatusCard()
                SettingsRow()
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .padding(.top, 6)
            .background(Palette.paper)
        }
        .background(Palette.paper.ignoresSafeArea())
        .dropDestination(for: URL.self) { urls, _ in
            let folders = urls.filter(\.isFolder)
            guard !folders.isEmpty else { return false }
            model.addFolders(folders)
            return true
        }
    }

    private var selected: SidebarItem? {
        model.searchText.isEmpty ? model.sidebarItem : nil
    }
}

extension View {
    /// A sidebar list row with no system background, separator or extra insets.
    func sidebarListRow() -> some View {
        self
            .listRowInsets(EdgeInsets(top: 1, leading: 0, bottom: 1, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

struct SidebarHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.inkMuted)
            .padding(.horizontal, 8)
            .padding(.top, 18)
            .padding(.bottom, 6)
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
                        .font(.system(size: 9, weight: .semibold))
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
                        .font(.system(size: 13, weight: .regular))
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
                            .font(.system(size: 12))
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
    let isSelected: Bool
    @Environment(AppModel.self) private var model
    @State private var count: Int?

    var body: some View {
        SidebarRow(title: pin.name, count: model.showSidebarCounts ? count : nil, isSelected: isSelected) {
            ColorFolderGlyph(color: pin.color)
        } action: {
            model.go(.folder(pin.url))
        }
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
    var depth: Int = 0
    /// Set for the top row of an added folder.
    var root: Place?

    @Environment(AppModel.self) private var model
    @State private var isExpanded = false
    @State private var subfolders: [URL]?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            SidebarRow(
                title: name, count: rootCount, isSelected: isSelected,
                indent: CGFloat(depth) * 14,
                disclosure: (subfolders?.isEmpty == false) ? isExpanded : nil
            ) {
                Image(systemName: isSelected ? "folder.fill" : "folder")
            } action: {
                model.go(.folder(url))
            } toggle: {
                withAnimation(.snappy) { isExpanded.toggle() }
            }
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

            if isExpanded, let subfolders {
                ForEach(subfolders, id: \.self) { child in
                    FolderTreeRow(url: child, name: child.lastPathComponent, color: color,
                                  tag: .folder(child), depth: depth + 1)
                }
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

    private var isSelected: Bool {
        model.searchText.isEmpty && model.sidebarItem == tag
    }

    private var rootCount: Int? {
        guard let root, model.showSidebarCounts, model.indexStatus == .ready else { return nil }
        return model.index.fileCount(in: root.id)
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
