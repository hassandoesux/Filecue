import FileCueCore
import SwiftUI

struct FolderView: View {
    let url: URL
    @Environment(AppModel.self) private var model
    @State private var state: LoadState = .loading

    enum LoadState {
        case loading
        case loaded([FileItem])
        case failed(ListingError)
    }

    var body: some View {
        content
            .task(id: model.reloadToken) { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let error):
            ProblemView(error: error, url: url)
        case .loaded(let items) where items.isEmpty:
            MessageView(
                systemImage: "folder",
                title: "\(model.displayName(for: url)) is empty",
                message: "Files you put in this folder in Finder will show up here."
            ) {
                Button("Show in Finder") { model.reveal([url]) }
            }
        case .loaded(let items):
            VStack(spacing: 0) {
                switch model.viewMode {
                case .grid: FolderGridView(items: model.arranged(items), color: model.color(for: url))
                case .list: FolderListView(items: items, color: model.color(for: url))
                }
            }
        }
    }

    @MainActor
    private func load() async {
        let folder = self.url
        let includeHidden = model.showHiddenFiles
        let result = await Task.detached(priority: .userInitiated) { () -> Result<[FileItem], ListingError> in
            do {
                return .success(try DirectoryLister.list(folder, includeHidden: includeHidden))
            } catch let error as ListingError {
                return .failure(error)
            } catch {
                return .failure(.other(error.localizedDescription))
            }
        }.value
        switch result {
        case .success(let items):
            state = .loaded(items)
            // Keep only selections that still exist.
            let present = Set(items.map(\.url))
            model.selection = model.selection.intersection(present)
        case .failure(let error):
            state = .failed(error)
        }
    }
}

struct FolderHeader: View {
    let url: URL
    let items: [FileItem]
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.displayName(for: url))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(Palette.inkMuted)
            }
            Spacer()
            HStack(spacing: 4) {
                ViewModeButton(mode: .grid, systemImage: "square.grid.2x2", help: "Show as grid (⌘1)")
                ViewModeButton(mode: .list, systemImage: "list.bullet", help: "Show as list (⌘2)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
    }

    /// "6 folders, 12 files"
    private var summary: String {
        let folders = items.filter(\.isDirectory).count
        let files = items.count - folders
        var parts: [String] = []
        if folders > 0 { parts.append(folders == 1 ? "1 folder" : "\(folders.formatted()) folders") }
        if files > 0 { parts.append(Formatters.files(files)) }
        return parts.isEmpty ? "Empty" : parts.joined(separator: ", ")
    }
}

struct ViewModeButton: View {
    let mode: ViewMode
    let systemImage: String
    let help: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let isOn = model.viewMode == mode
        Button { model.viewMode = mode } label: {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(isOn ? Palette.ink : Palette.inkMuted)
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isOn ? Palette.surface2 : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

// MARK: - Grid

struct FolderGridView: View {
    let items: [FileItem]
    let color: FolderColor
    @Environment(AppModel.self) private var model
    @FocusState private var isFocused: Bool

    private var columns: [GridItem] {
        let side = model.iconSize.side
        return [GridItem(.adaptive(minimum: side * 1.3 + 30, maximum: side * 1.3 + 70), spacing: 8, alignment: .top)]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(items) { item in
                    GridTile(
                        item: item, title: model.label(item.name, isFolder: item.isDirectory),
                        color: item.isDirectory ? model.color(for: item.url) : color, side: model.iconSize.side,
                        isSelected: model.selection.contains(item.url))
                        .onTapGesture(count: 2) { model.open(item.url) }
                        .simultaneousGesture(TapGesture().onEnded {
                            model.select(item.url, extending: NSEvent.modifierFlags.contains(.command))
                            isFocused = true
                        })
                        .contextMenu {
                            ItemMenu(urls: model.selection.contains(item.url) ? Array(model.selection) : [item.url])
                        }
                        .draggableFile(item.url)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FolderStatusBar(items: items)
        }
        .background(
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { model.selection = [] })
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.return) {
            guard !model.selection.isEmpty else { return .ignored }
            model.open(Array(model.selection))
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            moveSelection(by: press.key == .leftArrow ? -1 : 1)
        }
        .onAppear { isFocused = true }
    }

    private func moveSelection(by step: Int) -> KeyPress.Result {
        guard !items.isEmpty else { return .ignored }
        let current = items.firstIndex { model.selection.contains($0.url) }
        let next = current.map { min(max($0 + step, 0), items.count - 1) } ?? 0
        model.selection = [items[next].url]
        return .handled
    }
}

struct GridTile: View {
    let item: FileItem
    let title: String
    let color: FolderColor
    var side: CGFloat = 88
    let isSelected: Bool
    @State private var isHovering = false
    @State private var itemCount: Int?
    @State private var noAccess = false
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if item.isDirectory {
                    FolderArt(color: noAccess ? .stone : color, isOpen: (isHovering || isSelected) && !noAccess)
                        .frame(width: side * 1.1)
                        .overlay(alignment: .center) {
                            if noAccess {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: side * 0.14, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .offset(y: side * 0.12)
                            }
                        }
                } else {
                    FileThumbnail(url: item.url, side: side)
                }
            }
            .frame(width: side + 16, height: side + 8)
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : .clear))

            // Finder style: the selected name sits in an accent-coloured pill.
            Text(title)
                .font(.callout)
                .foregroundStyle(isSelected ? Color.white : Palette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(isSelected ? Color.accentColor : .clear))
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .task(id: model.reloadToken) {
            guard item.isDirectory else { return }
            let url = item.url
            let includeHidden = model.showHiddenFiles
            let result = await Task.detached { () -> Int? in
                (try? DirectoryLister.list(url, includeHidden: includeHidden))?.count
            }.value
            itemCount = result
            noAccess = result == nil
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.name), \(subtitle)")
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }

    private var subtitle: String {
        guard item.isDirectory else { return Formatters.size(item.size) }
        if noAccess { return "No access" }
        return itemCount.map(Formatters.items) ?? " "
    }
}

// MARK: - List

struct FolderListView: View {
    let items: [FileItem]
    let color: FolderColor
    @Environment(AppModel.self) private var model
    @State private var sortOrder = [KeyPathComparator(\FileItem.name, comparator: .localizedStandard)]

    var body: some View {
        @Bindable var model = model
        Table(model.arranged(items.sorted(using: sortOrder)), selection: $model.selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { item in
                HStack(spacing: 8) {
                    FileIcon(url: item.url, isFolder: item.isDirectory, color: color, size: 18)
                    Text(model.label(item.name, isFolder: item.isDirectory)).lineLimit(1).truncationMode(.middle)
                }
                .draggableFile(item.url)
            }
            .width(min: 200, ideal: 340)
            TableColumn("Date Modified", value: \.sortModified) { item in
                Text(Formatters.date(item.modified)).foregroundStyle(Palette.inkMuted)
            }
            .width(min: 120, ideal: 170)
            TableColumn("Size", value: \.sortSize) { item in
                Text(item.isDirectory ? "--" : Formatters.size(item.size)).foregroundStyle(Palette.inkMuted)
            }
            .width(min: 60, ideal: 90)
            TableColumn("Kind", value: \.kindDescription) { item in
                Text(item.kindDescription).foregroundStyle(Palette.inkMuted)
            }
            .width(min: 80, ideal: 150)
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            ItemMenu(urls: Array(urls))
        } primaryAction: { urls in
            model.open(Array(urls))
        }
    }
}

/// The quiet line at the bottom of a folder, like Finder's status bar.
struct FolderStatusBar: View {
    let items: [FileItem]
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack {
            Spacer()
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var text: String {
        let selected = model.selection.count
        let total = Formatters.items(items.count)
        return selected > 0 ? "\(selected) of \(total) selected" : total
    }
}
