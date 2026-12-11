import FileCueCore
import SwiftUI

struct PreviewPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let url = model.previewURL {
                PreviewContent(url: url)
                    .id(url)
            } else {
                ContentUnavailableView(
                    "\(model.selection.count) items selected", systemImage: "square.stack",
                    description: Text("Select one item to see it here."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.paper)
    }
}

struct PreviewContent: View {
    let url: URL
    @Environment(AppModel.self) private var model
    @State private var item: FileItem?
    @State private var summary: FolderSummary?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Group {
                    if let item, item.isDirectory {
                        FolderArt(color: model.color(for: url), isOpen: true)
                            .frame(width: 150)
                    } else {
                        FileThumbnail(url: url, side: 220)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))

                if let item {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.isDirectory ? model.displayName(for: url) : item.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .textSelection(.enabled)
                        Text(item.kindDescription)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.inkMuted)
                    }

                    HStack(spacing: 8) {
                        Button("Open") { model.open(url) }
                            .buttonStyle(.borderedProminent)
                        Button("Show in Finder") { model.reveal([url]) }
                    }
                    .controlSize(.regular)

                    Divider()

                    VStack(alignment: .leading, spacing: 10) {
                        if item.isDirectory {
                            InfoRow(label: "Contains", value: summary?.description ?? "Counting…")
                        } else {
                            InfoRow(label: "Size", value: Formatters.size(item.size))
                        }
                        InfoRow(label: "Created", value: Formatters.date(item.created))
                        InfoRow(label: "Modified", value: Formatters.date(item.modified))
                        InfoRow(label: "Where", value: model.location(ofParent: url.deletingLastPathComponent().plainPath))
                    }
                }
            }
            .padding(16)
        }
        .task {
            let target = self.url
            let includeHidden = model.showHiddenFiles
            let loaded = await Task.detached { FileItem(url: target) }.value
            item = loaded
            if loaded.isDirectory {
                summary = await Task.detached { DirectoryLister.summary(of: target, includeHidden: includeHidden) }.value
            }
        }
    }
}

struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.inkMuted)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
