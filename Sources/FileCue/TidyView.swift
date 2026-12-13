import AppKit
import FileCueCore
import SwiftUI

enum TidyTab: String, CaseIterable, Identifiable {
    case duplicates, sizes, compare, renames, activity
    var id: Self { self }

    var title: String {
        switch self {
        case .duplicates: return "Duplicates"
        case .sizes: return "Sizes"
        case .compare: return "Compare"
        case .renames: return "Renames"
        case .activity: return "Activity"
        }
    }
}

/// Tidy: where Cue finds copies, big folders, differences and unclear names,
/// and lists everything it changed, with Undo.
struct TidyView: View {
    @AppStorage("tidyTab") private var tab: TidyTab = .duplicates

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Tidy")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("Cue finds copies, big folders and unclear names. Every change goes to Activity, where you can undo it.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)

            Picker("Tidy", selection: $tab) {
                ForEach(TidyTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider()

            switch tab {
            case .duplicates: DuplicatesTab()
            case .sizes: SizesTab()
            case .compare: CompareTab()
            case .renames: RenamesTab()
            case .activity: ActivityTab()
            }
        }
    }
}

// MARK: - Duplicates

struct DuplicatesTab: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            if model.isScanningDuplicates || (model.duplicates == nil && model.indexStatus != .ready) {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Comparing files with the same size, byte by byte…")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.inkMuted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let groups = model.duplicates {
                if groups.isEmpty {
                    MessageView(systemImage: "checkmark.circle", tint: Palette.privateInk,
                                title: "No copies found",
                                message: "Cue compared every file with the same size, byte by byte. When it finds plain copies later, it moves them to the Trash on its own if that's turned on in Settings.") {
                        Button("Check Again") { Task { await model.scanDuplicates() } }
                    }
                } else {
                    summary(groups)
                    Divider()
                    List {
                        ForEach(groups) { group in
                            DuplicateGroupRow(group: group, isExpanded: expanded.contains(group.id)) {
                                if expanded.contains(group.id) { expanded.remove(group.id) } else { expanded.insert(group.id) }
                            }
                        }
                    }
                    .listStyle(.inset)
                    .scrollContentBackground(.hidden)
                }
            } else {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            if model.duplicates == nil && model.indexStatus == .ready { await model.scanDuplicates() }
        }
        .onChange(of: model.indexStatus) { _, status in
            if status == .ready && model.duplicates == nil { Task { await model.scanDuplicates() } }
        }
    }

    private func summary(_ groups: [DuplicateGroup]) -> some View {
        let bytes = groups.reduce(Int64(0)) { $0 + $1.wasted }
        let extras = groups.reduce(0) { $0 + $1.extras.count }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(extras.formatted()) extra cop\(extras == 1 ? "y" : "ies") in \(groups.count.formatted()) set\(groups.count == 1 ? "" : "s")")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("Moving the extras to the Trash frees \(Formatters.bytes(bytes)). One copy of each file always stays.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
            }
            Spacer()
            Button("Check Again") { Task { await model.scanDuplicates() } }
            Button("Move All Extras to Trash") { model.trashExtras(of: groups) }
                .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct DuplicateGroupRow: View {
    let group: DuplicateGroup
    let isExpanded: Bool
    let toggle: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(Palette.inkMuted)
                    .frame(width: 12)
                FileIcon(url: group.keep.url, isFolder: false, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.keep.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text("\(group.files.count) copies, \(Formatters.size(group.size)) each")
                        .font(.system(size: 11)).foregroundStyle(Palette.inkMuted)
                }
                Spacer()
                Text("Frees \(Formatters.bytes(group.wasted))")
                    .font(.system(size: 12)).foregroundStyle(Palette.inkMuted)
                Button("Move Extras to Trash") { model.trashExtras(of: [group]) }
                    .controlSize(.small)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: toggle)

            if isExpanded {
                ForEach(group.files) { file in
                    let keeping = file.path == group.keep.path
                    HStack(spacing: 8) {
                        Button { model.setKeeper(file, in: group) } label: {
                            Image(systemName: keeping ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(keeping ? Palette.link : Palette.inkMuted)
                        }
                        .buttonStyle(.plain)
                        .help("Keep this copy")
                        Text(keeping ? "Keep" : "Extra")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(keeping ? Palette.privateInk : Palette.inkMuted)
                            .frame(width: 40, alignment: .leading)
                        Text(file.name).font(.system(size: 12)).lineLimit(1)
                        Text(model.location(ofParent: file.parentPath))
                            .font(.system(size: 11)).foregroundStyle(Palette.inkMuted).lineLimit(1).truncationMode(.head)
                        Spacer()
                        Text(Formatters.date(file.modified)).font(.system(size: 11)).foregroundStyle(Palette.inkMuted)
                        Button { model.reveal([file.url]) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .help("Show in Finder")
                    }
                    .padding(.leading, 34)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Sizes

struct SizesTab: View {
    @Environment(AppModel.self) private var model
    @State private var tree: SizeTree?
    @State private var path: [String] = []
    @State private var pendingTrash: SizeItem?

    var body: some View {
        VStack(spacing: 0) {
            if model.library.roots.isEmpty {
                MessageView(systemImage: "folder", title: "No folders yet", message: "Add a folder to see what takes up space.") {
                    Button("Add Folder…") { model.addFolderWithPanel() }
                }
            } else if let tree {
                header(tree)
                Divider()
                let items = tree.items(in: current)
                let largest = max(items.first?.bytes ?? 1, 1)
                List(items) { item in
                    SizeRow(item: item, fraction: Double(item.bytes) / Double(largest)) {
                        if item.isDirectory { path.append(item.path) } else { model.open(item.url) }
                    } trash: {
                        pendingTrash = item
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: model.index.entries.count) {
            let snapshot = model.index
            tree = await Task.detached(priority: .utility) { SizeTree(index: snapshot) }.value
            if path.isEmpty, let first = model.library.roots.first { path = [first.path] }
        }
        .confirmationDialog("Move “\(pendingTrash?.name ?? "")” to the Trash?", isPresented: Binding(
            get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Move to Trash", role: .destructive) {
                if let item = pendingTrash { model.moveToTrash([item.url]) }
                pendingTrash = nil
            }
        } message: {
            Text("It frees \(Formatters.bytes(pendingTrash?.bytes ?? 0)). You can undo this in Activity.")
        }
    }

    private var current: String { path.last ?? model.library.roots.first?.path ?? "/" }

    private func header(_ tree: SizeTree) -> some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(model.library.roots) { root in
                    Button(root.name) { path = [root.path] }
                }
            } label: {
                Text(model.library.root(containingPath: current)?.name ?? "Folder")
            }
            .fixedSize()
            ForEach(Array(path.dropFirst().enumerated()), id: \.offset) { index, p in
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.inkMuted)
                Button((p as NSString).lastPathComponent) { path = Array(path.prefix(index + 2)) }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: index == path.count - 2 ? .semibold : .regular))
            }
            Spacer()
            Text("\(Formatters.bytes(tree.bytes(in: current))) in this folder")
                .font(.system(size: 12))
                .foregroundStyle(Palette.inkMuted)
            if path.count > 1 {
                Button("Up") { path.removeLast() }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

struct SizeRow: View {
    let item: SizeItem
    let fraction: Double
    let open: () -> Void
    let trash: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            FileIcon(url: item.url, isFolder: item.isDirectory, color: model.color(for: item.url), size: 20)
            Text(item.name).font(.system(size: 13)).lineLimit(1).frame(width: 220, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.surface2)
                    Capsule().fill(item.isDirectory ? model.color(for: item.url).back : Palette.mist)
                        .frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 8)
            Text(Formatters.bytes(item.bytes))
                .font(.system(size: 12)).monospacedDigit()
                .frame(width: 80, alignment: .trailing)
            Text(item.isDirectory ? Formatters.files(item.fileCount) : "")
                .font(.system(size: 11)).foregroundStyle(Palette.inkMuted)
                .frame(width: 90, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .contextMenu {
            Button(item.isDirectory ? "Open in Sizes" : "Open") { open() }
            Button("Show in Finder") { model.reveal([item.url]) }
            Divider()
            Button("Move to Trash…", role: .destructive) { trash() }
        }
    }
}

// MARK: - Compare

struct CompareTab: View {
    @Environment(AppModel.self) private var model
    @State private var left: URL?
    @State private var right: URL?
    @State private var rows: [CompareRow]?
    @State private var isComparing = false
    @State private var showSame = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                FolderChooser(title: "Left", url: $left)
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(Palette.inkMuted)
                FolderChooser(title: "Right", url: $right)
                Spacer()
                Button("Compare") { Task { await compare() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(left == nil || right == nil || left == right || isComparing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Divider()
            if isComparing {
                ProgressView("Comparing…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let rows, let left, let right {
                results(rows, left: left, right: right)
            } else {
                MessageView(systemImage: "arrow.left.arrow.right", title: "Compare two folders",
                            message: "Pick two folders, like a project and its backup. Cue shows what's only on one side and what's different, and copies files across when you ask.") {
                    EmptyView()
                }
            }
        }
    }

    private func compare() async {
        guard let left, let right else { return }
        isComparing = true
        let includeHidden = model.showHiddenFiles
        rows = await Task.detached(priority: .userInitiated) {
            FolderComparer.compare(left, right, includeHidden: includeHidden)
        }.value
        isComparing = false
    }

    @ViewBuilder
    private func results(_ rows: [CompareRow], left: URL, right: URL) -> some View {
        let onlyLeft = rows.filter { $0.status == .onlyLeft }
        let onlyRight = rows.filter { $0.status == .onlyRight }
        let different = rows.filter { $0.status == .different }
        let same = rows.filter { $0.status == .same }
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("\(onlyLeft.count) only in \(left.lastPathComponent)")
                Text("\(onlyRight.count) only in \(right.lastPathComponent)")
                Text("\(different.count) different")
                Toggle("Show \(same.count) the same", isOn: $showSame).toggleStyle(.checkbox)
                Spacer()
                if !onlyLeft.isEmpty {
                    Button("Copy \(onlyLeft.count) to \(right.lastPathComponent) →") { copy(onlyLeft, from: left, to: right) }
                }
                if !onlyRight.isEmpty {
                    Button("← Copy \(onlyRight.count) to \(left.lastPathComponent)") { copy(onlyRight, from: right, to: left) }
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
            if rows.isEmpty {
                MessageView(systemImage: "checkmark.circle", tint: Palette.privateInk, title: "Both folders are empty",
                            message: "There's nothing to compare yet.") { EmptyView() }
            } else if onlyLeft.isEmpty && onlyRight.isEmpty && different.isEmpty && !showSame {
                MessageView(systemImage: "checkmark.circle", tint: Palette.privateInk, title: "The folders match",
                            message: "All \(same.count) files are the same on both sides.") { EmptyView() }
            } else {
                List((onlyLeft + onlyRight + different + (showSame ? same : []))) { row in
                    CompareRowView(row: row, left: left, right: right) { pairs, title in
                        model.copy(pairs, title: title)
                        Task { await compare() }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func copy(_ rows: [CompareRow], from: URL, to: URL) {
        let pairs = rows.map { (from.appendingPathComponent($0.relativePath), to.appendingPathComponent($0.relativePath)) }
        model.copy(pairs, title: "Copied \(rows.count) file\(rows.count == 1 ? "" : "s") from \(from.lastPathComponent) to \(to.lastPathComponent)")
        Task { await compare() }
    }
}

struct CompareRowView: View {
    let row: CompareRow
    let left: URL
    let right: URL
    let copy: ([(URL, URL)], String) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(row.status == .same ? Palette.privateInk : Palette.link)
                .frame(width: 18)
            Text(row.relativePath).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(detail).font(.system(size: 11)).foregroundStyle(Palette.inkMuted)
            switch row.status {
            case .onlyLeft:
                Button("Copy →") { copy([pair(from: left, to: right)], "Copied “\(name)” to \(right.lastPathComponent)") }
                    .controlSize(.small)
            case .onlyRight:
                Button("← Copy") { copy([pair(from: right, to: left)], "Copied “\(name)” to \(left.lastPathComponent)") }
                    .controlSize(.small)
            case .different:
                if let newerLeft = row.newerIsLeft {
                    Button(newerLeft ? "Use Left →" : "← Use Right") {
                        let p = newerLeft ? pair(from: left, to: right) : pair(from: right, to: left)
                        copy([p], "Replaced “\(name)” with the newer copy")
                    }
                    .controlSize(.small)
                    .help("Copies the newer file over the older one. The older one goes to the Trash.")
                }
            case .same:
                EmptyView()
            }
        }
        .padding(.vertical, 2)
    }

    private var name: String { (row.relativePath as NSString).lastPathComponent }

    private func pair(from: URL, to: URL) -> (URL, URL) {
        (from.appendingPathComponent(row.relativePath), to.appendingPathComponent(row.relativePath))
    }

    private var icon: String {
        switch row.status {
        case .onlyLeft: return "arrow.left.square"
        case .onlyRight: return "arrow.right.square"
        case .different: return "notequal.square"
        case .same: return "equal.square"
        }
    }

    private var detail: String {
        switch row.status {
        case .onlyLeft: return "Only on the left, \(Formatters.size(row.leftSize))"
        case .onlyRight: return "Only on the right, \(Formatters.size(row.rightSize))"
        case .different:
            let newer = row.newerIsLeft.map { $0 ? "Left is newer" : "Right is newer" } ?? "Different contents"
            return "\(newer), \(Formatters.size(row.leftSize)) vs \(Formatters.size(row.rightSize))"
        case .same: return "Same, \(Formatters.size(row.leftSize))"
        }
    }
}

struct FolderChooser: View {
    let title: String
    @Binding var url: URL?
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(model.library.roots) { root in
                Button(root.name) { url = root.url }
            }
            if !model.library.saved.isEmpty {
                Divider()
                ForEach(model.library.saved) { pin in
                    Button(pin.name) { url = pin.url }
                }
            }
            Divider()
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.prompt = "Choose"
                if panel.runModal() == .OK, let chosen = panel.url { url = chosen }
            }
        } label: {
            Label(url?.lastPathComponent ?? "\(title) folder…", systemImage: "folder")
        }
        .fixedSize()
        .help(url.map { Formatters.abbreviated($0.plainPath) } ?? "Choose the \(title.lowercased()) folder")
    }
}

// MARK: - Renames

struct RenameProposal: Identifiable {
    let url: URL
    var newName: String
    var isOn = true
    var id: URL { url }
}

struct RenamesTab: View {
    @Environment(AppModel.self) private var model
    @State private var proposals: [RenameProposal] = []
    @State private var candidates: [IndexEntry] = []
    @State private var done = 0
    @State private var isWorking = false
    @State private var job: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isWorking ? "Reading \(done) of \(candidates.count)…" : headline)
                        .font(.system(size: 13, weight: .semibold))
                    Text(model.ai.status.isReady && model.aiMode == .privateAI
                         ? "Private AI reads each file on this Mac and suggests a name. Edit any name before renaming."
                         : "Without private AI, names come from the file's first line of text or what a picture shows.")
                        .font(.system(size: 12)).foregroundStyle(Palette.inkMuted)
                }
                Spacer()
                if isWorking {
                    Button("Stop") { job?.cancel() }
                } else {
                    Button(proposals.isEmpty ? "Find Unclear Names" : "Look Again") { start() }
                }
                Button("Rename \(selectedCount)") { apply() }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedCount == 0 || isWorking)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            if proposals.isEmpty && !isWorking {
                MessageView(systemImage: "text.cursor", title: "Give unclear files a clear name",
                            message: "Cue looks for names like IMG_3310.jpg, Scan 9.pdf or Untitled.docx, reads what's inside, and suggests a name. Nothing is renamed until you press Rename.") {
                    Button("Find Unclear Names") { start() }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                List($proposals) { $proposal in
                    HStack(spacing: 10) {
                        Toggle("", isOn: $proposal.isOn).labelsHidden().toggleStyle(.checkbox)
                        FileIcon(url: proposal.url, isFolder: false, size: 20)
                        Text(proposal.url.lastPathComponent)
                            .font(.system(size: 12)).foregroundStyle(Palette.inkMuted)
                            .lineLimit(1).truncationMode(.middle)
                            .frame(width: 200, alignment: .leading)
                        Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Palette.inkMuted)
                        TextField("New name", text: $proposal.newName)
                            .textFieldStyle(.roundedBorder)
                        Text(proposal.url.pathExtension.isEmpty ? "" : ".\(proposal.url.pathExtension)")
                            .font(.system(size: 12)).foregroundStyle(Palette.inkMuted)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .onDisappear { job?.cancel() }
    }

    private var headline: String {
        proposals.isEmpty ? "Unclear names" : "\(proposals.count) suggestion\(proposals.count == 1 ? "" : "s")"
    }

    private var selectedCount: Int { proposals.filter { $0.isOn && !$0.newName.isEmpty }.count }

    private func start() {
        proposals = []
        candidates = model.index.entries
            .filter { !$0.isDirectory && UnclearName.isUnclear($0.name) }
            .sorted { $0.sortModified > $1.sortModified }
            .prefix(150)
            .map { $0 }
        done = 0
        isWorking = true
        job = Task {
            for entry in candidates {
                if Task.isCancelled { break }
                if let stem = await model.suggestName(for: entry.url) {
                    proposals.append(RenameProposal(url: entry.url, newName: stem))
                }
                done += 1
            }
            isWorking = false
        }
    }

    private func apply() {
        let fm = FileManager.default
        let pairs = proposals.filter { $0.isOn && !$0.newName.isEmpty }.map { proposal in
            (proposal.url, UnclearName.destination(for: proposal.url, newStem: UnclearName.clean(proposal.newName)) { fm.fileExists(atPath: $0) })
        }
        model.rename(pairs)
        let renamed = Set(pairs.map(\.0))
        proposals.removeAll { renamed.contains($0.url) }
    }
}

// MARK: - Activity

struct ActivityTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.activity.isEmpty {
            MessageView(systemImage: "clock.arrow.circlepath", title: "Nothing changed yet",
                        message: "When Cue or you move, rename or copy files from FileCue, it's listed here with Undo.") {
                EmptyView()
            }
        } else {
            List(model.activity) { entry in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: entry.automatic ? "sparkles" : "person.crop.circle")
                        .foregroundStyle(entry.automatic ? AnyShapeStyle(Palette.cue) : AnyShapeStyle(Palette.inkMuted))
                        .frame(width: 18)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                            .font(.system(size: 13))
                            .foregroundStyle(entry.undone ? Palette.inkMuted : Palette.ink)
                            .strikethrough(entry.undone)
                        Text("\(entry.automatic ? "Cue, on its own" : "You") · \(Formatters.date(entry.date))\(entry.undone ? " · Undone" : "")")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.inkMuted)
                        if entry.changes.count > 1 {
                            Text(entry.changes.prefix(3).map { URL(fileURLWithPath: $0.from).lastPathComponent }.joined(separator: ", ")
                                 + (entry.changes.count > 3 ? " and \(entry.changes.count - 3) more" : ""))
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.inkMuted)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    if !entry.undone {
                        Button("Undo") { model.undo(entry.id) }
                            .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
    }
}
