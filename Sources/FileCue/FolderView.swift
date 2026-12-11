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
                FolderHeader(url: url, items: items)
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
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(model.displayName(for: url))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Text(Formatters.items(items.count))
                .font(.system(size: 12))
                .foregroundStyle(Palette.inkMuted)
            Spacer()
            if model.library.isSaved(url) {
                Label("Saved", systemImage: "star.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.inkMuted)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 10)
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
        return [GridItem(.adaptive(minimum: side + 44, maximum: side + 80), spacing: 16, alignment: .top)]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                ForEach(items) { item in
                    GridTile(
                        item: item, title: model.label(item.name, isFolder: item.isDirectory),
                        color: color, side: model.iconSize.side,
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
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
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

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if item.isDirectory {
                    FolderArt(color: color, isOpen: isHovering || isSelected)
                        .frame(width: side * 1.05)
                } else {
                    FileThumbnail(url: item.url, side: side)
                }
            }
            .frame(width: side + 24, height: side + 8)
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? Palette.mist : .clear))

            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(isSelected ? Color.white : Palette.ink)
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(isSelected ? Palette.link : .clear))

            if !item.isDirectory {
                Text(Formatters.size(item.size))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.inkMuted)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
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
