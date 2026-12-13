import FileCueCore
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.library.roots.isEmpty {
            WelcomeView()
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    VStack(spacing: 6) {
                        Text(Greeting.text())
                            .font(.system(size: 34, weight: .regular))
                            .foregroundStyle(Palette.ink)
                        Text(subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.inkMuted)
                            .contentTransition(.numericText())
                    }
                    .padding(.top, 52)

                    AskBar()
                        .padding(.top, 22)
                        .zIndex(2)

                    SuggestionChips()
                        .padding(.top, 14)

                    if !model.busyFolders.isEmpty {
                        BusyFoldersSection()
                            .padding(.top, 40)
                    }
                    if !model.recentFiles.isEmpty {
                        PickUpSection()
                            .padding(.top, 32)
                    }
                }
                .frame(maxWidth: 900)
                .padding(.horizontal, 32)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var subtitle: String {
        switch model.indexStatus {
        case .reading(let count):
            return count == 0 ? "Reading your folders…" : "Reading your folders… \(count.formatted()) so far"
        case .idle, .ready:
            let folders = model.library.roots.count
            let base = "Ask Cue about \(Formatters.files(model.index.fileCount)) in \(folders == 1 ? "1 folder" : "\(folders) folders")."
            if case .reading(let done, let total) = model.contentStatus, total > 0 {
                return base + " Reading inside them: \(done.formatted()) of \(total.formatted())."
            }
            return base + (model.aiMode == .ownKey ? " Asks before anything is sent." : " It runs on this Mac.")
        }
    }
}

/// The search bar at the centre of Home. Typing shows name matches;
/// Return or Ask Cue reads the whole description.
struct AskBar: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var matches: [SearchHit] = []
    @State private var highlighted: Int?
    @State private var dismissed = false
    @FocusState private var isFocused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.cue)
            TextField("Ask Cue about your files, or find one by name", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($isFocused)
                .onSubmit(submit)
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.escape) {
                    if text.isEmpty { return .ignored }
                    dismissed = true
                    return .handled
                }
            CueButton(action: submit)
                .disabled(trimmed.isEmpty)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isFocused ? Palette.link.opacity(0.35) : Palette.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.07), radius: 16, y: 6)
        .frame(maxWidth: 680)
        .overlay(alignment: .top) {
            if showsDropdown {
                MatchDropdown(query: trimmed, matches: matches, highlighted: highlighted, askCue: submitAll) { hit in
                    model.open(hit.entry.url)
                }
                .frame(maxWidth: 680)
                .offset(y: 56)
                .transition(.opacity)
            }
        }
        .onChange(of: text) { _, _ in dismissed = false }
        .task(id: trimmed) {
            guard !trimmed.isEmpty else { matches = []; return }
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            matches = await model.search(trimmed, limit: 5)
            highlighted = nil
        }
        .onAppear { isFocused = true }
    }

    private var showsDropdown: Bool {
        !trimmed.isEmpty && !dismissed && isFocused
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard showsDropdown, !matches.isEmpty else { return .ignored }
        let next = (highlighted ?? -1) + step
        highlighted = next < 0 ? nil : min(next, matches.count - 1)
        return .handled
    }

    private func submit() {
        if let highlighted, matches.indices.contains(highlighted) {
            model.open(matches[highlighted].entry.url)
        } else {
            submitAll()
        }
    }

    /// Asks Cue about the whole description.
    private func submitAll() {
        guard !trimmed.isEmpty else { return }
        model.ask(trimmed)
    }
}

struct MatchDropdown: View {
    let query: String
    let matches: [SearchHit]
    let highlighted: Int?
    let askCue: () -> Void
    let open: (SearchHit) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: askCue) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Palette.cue)
                        .frame(width: 18)
                    Text("Ask Cue: “\(query)”")
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer()
                    Text("Return")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.inkMuted)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(highlighted == nil ? Palette.mist : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !matches.isEmpty {
                Text("Or open by name")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.inkMuted)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                ForEach(Array(matches.enumerated()), id: \.element.id) { index, hit in
                    Button { open(hit) } label: {
                        HStack(spacing: 10) {
                            FileIcon(url: hit.entry.url, isFolder: hit.entry.isDirectory,
                                     color: model.color(for: hit.entry.url), size: 18)
                            Text(model.label(hit.entry.name, isFolder: hit.entry.isDirectory))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 12)
                            Text(model.location(ofParent: hit.entry.parentPath))
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.inkMuted)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                        .font(.system(size: 13))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(highlighted == index ? Palette.mist : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
        .shadow(color: .black.opacity(0.12), radius: 18, y: 8)
    }
}

struct SuggestionChips: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            if let busiest = model.busyFolders.first {
                Chip(title: "What's new in \(model.busyName(busiest))?") { model.go(.folder(busiest.url)) }
            }
            if !model.recentFiles.isEmpty {
                Chip(title: "What did I work on this week?") { model.go(.recent) }
            }
        }
    }
}

struct SectionHeader<Trailing: View>: View {
    let title: String
    var caption: String?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
            if let caption {
                Text(caption)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
            }
            Spacer()
            trailing()
        }
    }
}

struct BusyFoldersSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Busy folders", caption: "Most changes in the last 30 days") { EmptyView() }
            HStack(alignment: .top, spacing: 14) {
                ForEach(model.busyFolders) { folder in
                    BusyFolderCard(folder: folder)
                }
                ForEach(0..<max(0, 3 - model.busyFolders.count), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity)
                }
            }
        }
    }
}

struct BusyFolderCard: View {
    let folder: BusyFolder
    @Environment(AppModel.self) private var model
    @State private var isHovering = false

    var body: some View {
        let color = model.color(for: folder.url)
        let name = model.busyName(folder)
        Button { model.go(.folder(folder.url)) } label: {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let gap: CGFloat = 8
                    let count = CGFloat(max(folder.recentFiles.count, 1))
                    let width = (geo.size.width - 28 - gap * (count - 1)) / count
                    HStack(spacing: gap) {
                        ForEach(folder.recentFiles) { file in
                            FileThumbnail(url: file.url, side: width, height: geo.size.height - 28,
                                          fill: true, cornerRadius: 8)
                        }
                    }
                    .padding(14)
                }
                .frame(height: 120)
                .background(color.front.opacity(0.6))

                HStack(spacing: 10) {
                    FolderArt(color: color, isOpen: isHovering, showsPapers: false)
                        .frame(width: 30)
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer(minLength: 6)
                    Text(folder.label)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.inkMuted)
                }
                .padding(.horizontal, 14)
                .frame(height: 52)
            }
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isHovering ? Palette.lineStrong.opacity(0.6) : Palette.line))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .onHover { isHovering = $0 }
        .help(model.location(ofParent: folder.path))
    }
}

struct PickUpSection: View {
    @Environment(AppModel.self) private var model
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Pick up where you left off") {
                Button("See all") { model.go(.recent) }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(model.recentFiles.prefix(6)) { file in
                    RecentTile(entry: file)
                }
            }
        }
    }
}

struct RecentTile: View {
    let entry: IndexEntry
    @Environment(AppModel.self) private var model
    @State private var isHovering = false

    var body: some View {
        Button { model.open(entry.url) } label: {
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { geo in
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface2)
                        if CueKind.kinds(of: entry).contains(.image) {
                            FileThumbnail(url: entry.url, side: geo.size.width, height: geo.size.height,
                                          fill: true, cornerRadius: 10)
                        } else {
                            FileThumbnail(url: entry.url, side: min(geo.size.width, geo.size.height) * 0.72)
                        }
                    }
                }
                .aspectRatio(1.36, contentMode: .fit)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isHovering ? Palette.lineStrong.opacity(0.5) : .clear))
                .padding(.bottom, 4)
                Text(model.label(entry.name, isFolder: false))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\((entry.parentPath as NSString).lastPathComponent) · \(Formatters.date(entry.modified))")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .contextMenu { ItemMenu(urls: [entry.url]) }
        .draggableFile(entry.url)
        .help(model.location(ofParent: entry.parentPath))
    }
}

/// Home before any folder is added.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            FolderArt(color: .mist, isOpen: true)
                .frame(width: 112)
                .padding(.bottom, 8)
            Text("Add a folder to get started")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Palette.ink)
            Text("FileCue shows and searches only the folders you add. Nothing leaves this Mac.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.inkMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button("Choose Folder…") { model.addFolderWithPanel() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 6)
            HStack(spacing: 8) {
                Button("Add Documents") { model.addStandardFolder(.documentDirectory) }
                Button("Add Desktop") { model.addStandardFolder(.desktopDirectory) }
                Button("Add Downloads") { model.addStandardFolder(.downloadsDirectory) }
            }
            .controlSize(.small)
            Text("You can also drag a folder onto the sidebar.")
                .font(.system(size: 11))
                .foregroundStyle(Palette.inkMuted)
                .padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
