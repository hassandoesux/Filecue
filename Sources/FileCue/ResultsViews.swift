import FileCueCore
import SwiftUI

/// Search results from the toolbar field or the Ask Cue bar.
struct SearchResultsView: View {
    let query: String
    @Environment(AppModel.self) private var model
    @State private var hits: [SearchHit] = []
    @State private var isSearching = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Results for “\(query)”")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(caption)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Button { model.ask(query) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles").foregroundStyle(Palette.cue)
                    Text("Ask Cue about “\(query)”").foregroundStyle(Palette.ink)
                    Text("Finds files by what's in them, when and what kind.")
                        .foregroundStyle(Palette.inkMuted)
                    Spacer()
                }
                .font(.system(size: 12))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.paper))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            if !isSearching && hits.isEmpty {
                MessageView(
                    systemImage: "magnifyingglass",
                    title: "No files named like “\(query)”",
                    message: "Try fewer letters, or check the spelling. FileCue searches the names of files in your \(model.library.roots.count == 1 ? "folder" : "\(model.library.roots.count) folders")."
                ) {
                    Button("Clear Search") { model.searchText = "" }
                }
            } else {
                EntryTable(rows: hits.map(\.entry))
            }
        }
        .task(id: "\(query)|\(model.index.entries.count)") {
            isSearching = true
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            hits = await model.search(query, limit: 500)
            isSearching = false
        }
    }

    private var caption: String {
        if case .reading = model.indexStatus { return "Still reading your folders, so some files may be missing." }
        if isSearching { return "Searching…" }
        let count = hits.count == 500 ? "500+" : hits.count.formatted()
        return "\(count) matched by name."
    }
}

/// Files changed most recently across all added folders.
struct RecentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recent")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("The files you changed most recently, newest first.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 10)

            if model.recentFiles.isEmpty {
                if case .reading = model.indexStatus {
                    ProgressView("Reading your folders…")
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    MessageView(
                        systemImage: "clock", title: "Nothing recent yet",
                        message: "Files you change in your added folders will show up here."
                    ) { EmptyView() }
                }
            } else {
                EntryTable(rows: model.recentFiles)
            }
        }
    }
}

/// A table of index entries with where each one lives.
struct EntryTable: View {
    let rows: [IndexEntry]
    @Environment(AppModel.self) private var model
    @State private var sortOrder: [KeyPathComparator<IndexEntry>] = []

    var body: some View {
        @Bindable var model = model
        Table(sorted, selection: $model.selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { entry in
                HStack(spacing: 8) {
                    FileIcon(url: entry.url, isFolder: entry.isDirectory, color: model.color(for: entry.url), size: 18)
                    Text(model.label(entry.name, isFolder: entry.isDirectory)).lineLimit(1).truncationMode(.middle)
                }
                .draggableFile(entry.url)
            }
            .width(min: 200, ideal: 320)
            TableColumn("Where", value: \.parentPath) { entry in
                Text(model.location(ofParent: entry.parentPath))
                    .foregroundStyle(Palette.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .width(min: 120, ideal: 240)
            TableColumn("Date Modified", value: \.sortModified) { entry in
                Text(Formatters.date(entry.modified)).foregroundStyle(Palette.inkMuted)
            }
            .width(min: 120, ideal: 170)
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            ItemMenu(urls: Array(urls))
        } primaryAction: { urls in
            model.open(Array(urls))
        }
    }

    /// Unsorted keeps the order given: best match first, or newest first.
    private var sorted: [IndexEntry] {
        sortOrder.isEmpty ? rows : rows.sorted(using: sortOrder)
    }
}
