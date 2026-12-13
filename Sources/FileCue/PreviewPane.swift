import FileCueCore
import SwiftUI

/// The preview card beside folders and results (right card in the designs).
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
    }
}

struct PreviewContent: View {
    let url: URL
    @Environment(AppModel.self) private var model
    @State private var item: FileItem?
    @State private var summary: FolderSummary?
    @State private var folderBytes: Int64?
    @State private var images: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Palette.surface2)
                        if let item, item.isDirectory {
                            FolderPeek(color: model.color(for: url), images: images)
                                .frame(width: 190, height: 170)
                        } else {
                            FileThumbnail(url: url, side: 230, height: 190)
                        }
                    }
                    .frame(height: 220)

                    if let item {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.isDirectory ? model.displayName(for: url) : item.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(description(for: item))
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.inkMuted)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(Formatters.abbreviated(url.plainPath))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Palette.inkMuted)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            InfoRow(label: "Modified", value: Formatters.date(item.modified))
                            InfoRow(label: "Created", value: Formatters.date(item.created))
                            if item.isDirectory, let summary {
                                InfoRow(label: "Contains", value: summary.description)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(12)
            }

            if let item {
                HStack(spacing: 8) {
                    Button { model.open(url) } label: {
                        Text(item.isDirectory ? "Open Folder" : "Open")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: 0x1F2A4D)))
                    }
                    .buttonStyle(.plain)
                    Button { model.reveal([url]) } label: {
                        Text("Show in Finder")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.mist))
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
                .padding(16)
            }
        }
        .task {
            let target = self.url
            let includeHidden = model.showHiddenFiles
            let loaded = await Task.detached { FileItem(url: target) }.value
            item = loaded
            guard loaded.isDirectory else { return }
            let details = await Task.detached { () -> (FolderSummary, Int64, [URL]) in
                let items = (try? DirectoryLister.list(target, includeHidden: includeHidden)) ?? []
                var summary = FolderSummary()
                var bytes: Int64 = 0
                var pictures: [URL] = []
                for entry in items {
                    switch entry.category {
                    case .folder: summary.folders += 1
                    case .image:
                        summary.images += 1
                        if pictures.count < 3 { pictures.append(entry.url) }
                    case .document, .code: summary.documents += 1
                    default: summary.other += 1
                    }
                    bytes += entry.size ?? 0
                }
                return (summary, bytes, pictures)
            }.value
            summary = details.0
            folderBytes = details.1
            images = details.2
        }
    }

    /// "Folder, 4 items, 8.9 MB." or "PNG image, 2.1 MB."
    private func description(for item: FileItem) -> String {
        if item.isDirectory {
            var parts = ["Folder"]
            if let summary { parts.append(Formatters.items(summary.total)) }
            if let folderBytes, folderBytes > 0 { parts.append(Formatters.size(folderBytes)) }
            return parts.joined(separator: ", ") + "."
        }
        return "\(item.kindDescription), \(Formatters.size(item.size))."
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
