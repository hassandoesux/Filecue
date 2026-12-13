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
    @State private var aiSummary: String?
    @State private var isSummarizing = false
    @State private var summaryTried = false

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

                        if !item.isDirectory {
                            SummaryBlock(summary: aiSummary, isWorking: isSummarizing, tried: summaryTried,
                                         canAsk: model.localBackend != nil || model.cloudBackend != nil,
                                         provider: model.localBackend != nil ? nil : model.cloudBackend?.providerName) {
                                Task { await summarize(allowCloud: true) }
                            }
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
            guard loaded.isDirectory else {
                if model.localBackend != nil { await summarize(allowCloud: false) }
                return
            }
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
    private func summarize(allowCloud: Bool) async {
        guard !isSummarizing else { return }
        isSummarizing = true
        aiSummary = await model.summary(for: url, allowCloud: allowCloud)
        isSummarizing = false
        summaryTried = true
    }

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

/// "Summary" in the preview card, written by private AI or, when asked, your own key.
struct SummaryBlock: View {
    let summary: String?
    let isWorking: Bool
    let tried: Bool
    let canAsk: Bool
    /// The cloud provider's name when the summary would be sent there.
    let provider: String?
    let summarize: () -> Void

    var body: some View {
        if summary != nil || isWorking || canAsk {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(Palette.cue)
                    Text("Summary").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.inkMuted)
                }
                if let summary {
                    Text(summary)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else if isWorking {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Reading…").font(.system(size: 12)).foregroundStyle(Palette.inkMuted)
                    }
                } else if tried && provider == nil {
                    Text("There isn't enough text in this file to summarise.")
                        .font(.system(size: 12)).foregroundStyle(Palette.inkMuted)
                } else {
                    Button(provider.map { "Summarise with \($0)…" } ?? "Summarise", action: summarize)
                        .controlSize(.small)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.paper))
        }
    }
}
