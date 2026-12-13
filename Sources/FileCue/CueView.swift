import FileCueCore
import SwiftUI

/// Ask Cue results: how the description was read, as removable filters, and the files that match.
struct CueView: View {
    let text: String
    @Environment(AppModel.self) private var model

    @State private var reading: CueQuery?
    @State private var removed: [CueFilter.Part] = []
    @State private var outcome: CueOutcome?
    @State private var isMatching = false
    @State private var answer: CueAnswer?
    @State private var isAnswering = false
    @State private var answerTried = false
    @State private var sentTo: String?
    @State private var excerpts: [ContentChunk] = []

    private var isQuestion: Bool { CueAnswering.isQuestion(text) }

    private var query: CueQuery? {
        reading.map { base in removed.reduce(base) { $0.removing($1) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isQuestion && reading != nil && (isAnswering || answerTried) {
                AnswerCard(answer: answer, isAnswering: isAnswering, hasAI: model.hasAI, readingFiles: isReadingFiles)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }
            if model.aiMode == .privateAI && !model.ai.status.isReady && model.ai.status != .checking {
                AISetupCard()
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }
            if let query {
                FilterChips(filters: query.filters()) { part in
                    removed.append(part)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                Divider()
                content(for: query)
            } else {
                ReadingView()
            }
            Divider()
            footer
        }
        .task(id: "\(text)|\(model.ai.status.isReady)|\(model.aiMode.rawValue)") {
            reading = nil
            outcome = nil
            removed = []
            answer = nil
            answerTried = false
            sentTo = nil
            excerpts = []
            reading = await model.interpret(text)
        }
        .task(id: reading == nil ? "" : "answer|\(text)") {
            guard let reading, isQuestion, !answerTried else { return }
            isAnswering = true
            let result = await model.answer(text, reading: reading)
            answer = result.answer
            sentTo = result.sentTo
            excerpts = result.excerpts
            isAnswering = false
            answerTried = true
        }
        .task(id: matchKey) {
            guard let query else { return }
            isMatching = true
            let found = await model.match(query)
            guard !Task.isCancelled else { return }
            outcome = found
            isMatching = false
        }
    }

    private var matchKey: String {
        guard let query else { return "" }
        return "\(query.filters().map(\.label))|\(model.index.entries.count)|\(query.reader.rawValue)"
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("“\(text)”")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
            Text(reading == nil ? "Reading your request…" : "How FileCue read your request. Remove a filter to widen the results.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.inkMuted)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func content(for query: CueQuery) -> some View {
        if query.isEmpty {
            MessageView(
                systemImage: "text.magnifyingglass",
                title: "Nothing to search for yet",
                message: "Try naming a kind of file, a time, a person or a word from its name, like “invoices from last month”."
            ) {
                Button("Search by Name Instead") { model.searchText = text }
            }
        } else if let outcome {
            if outcome.results.isEmpty && !sourceResults.isEmpty {
                CueResultsTable(results: sourceResults, sizes: outcome.sizes)
            } else if outcome.results.isEmpty {
                NoMatchesView(query: query, relaxation: outcome.relaxation) { part in
                    removed.append(part)
                }
            } else {
                if outcome.isLoose {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(Palette.link)
                        Text("No file matched every filter, so these match some of your words.")
                            .foregroundStyle(Palette.ink)
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.mist.opacity(0.5))
                }
                CueResultsTable(results: outcome.results, sizes: outcome.sizes)
            }
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.privateInk)
            Text(privacyLine)
                .font(.system(size: 12))
                .foregroundStyle(Palette.privateInk)
            Spacer()
            if let outcome, query != nil {
                Text(outcome.results.count == 1 ? "1 result" : "\(outcome.results.count.formatted()) results")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 36)
        .background(Palette.paper)
    }

    private var isReadingFiles: Bool {
        if case .reading = model.contentStatus { return true }
        return false
    }

    /// For a question with no matching files: the files the answer was looked for in.
    private var sourceResults: [CueResult] {
        guard isQuestion, !excerpts.isEmpty else { return [] }
        var seen = Set<String>()
        let byPath = Dictionary(model.index.entries.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        return excerpts.compactMap { chunk in
            guard seen.insert(chunk.path).inserted, let entry = byPath[chunk.path] else { return nil }
            let page = chunk.page.map { " on page \($0)" } ?? ""
            return CueResult(entry: entry, reasons: ["Mentions words from your question\(page)"], score: 0)
        }
    }

    private var privacyLine: String {
        if let sentTo {
            return "Sent to \(sentTo): your question and \(excerpts.count) short excerpt\(excerpts.count == 1 ? "" : "s"). No whole files."
        }
        let fallback: CueQuery.Reader = model.aiMode == .privateAI && model.ai.status.isReady ? .privateAI : .rules
        switch query?.reader ?? fallback {
        case .privateAI: return "Handled on this Mac by private AI. Nothing was sent."
        case .rules: return "Read on this Mac with simple rules, without AI. Nothing was sent."
        case .cloud: return "Your words were sent to \(model.cloudProvider.displayName) to read them. Your files were not."
        }
    }
}

struct ReadingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.regular)
            Text("Reading your request…")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.ink)
            Button("Stop") { model.goBack() }
                .keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FilterChips: View {
    let filters: [CueFilter]
    let remove: (CueFilter.Part) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(filters) { filter in
                HStack(spacing: 6) {
                    Text(filter.label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Button {
                        withAnimation(.snappy) { remove(filter.part) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Palette.inkMuted)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove “\(filter.label)”")
                    .accessibilityLabel("Remove \(filter.label)")
                }
                .padding(.leading, 11)
                .padding(.trailing, 5)
                .frame(height: 28)
                .background(Capsule().fill(Palette.mist))
                .fixedSize()
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lays views out left to right, wrapping onto new rows.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width && !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

struct NoMatchesView: View {
    let query: CueQuery
    let relaxation: CueRelaxation?
    let remove: (CueFilter.Part) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = query.filters().count
        let title = count == 1 ? "No files match this filter" : "No files match all \(count == 2 ? "two" : count == 3 ? "three" : "\(count)") filters"
        MessageView(systemImage: "line.3.horizontal.decrease.circle", title: title, message: message) {
            if let relaxation {
                Button("Remove “\(relaxation.filter.label)”") { remove(relaxation.filter.part) }
                    .buttonStyle(.borderedProminent)
            }
            if query.folder != nil {
                Button("Search All Folders") { remove(.folder) }
            }
        }
    }

    private var message: String {
        var parts: [String] = []
        if let relaxation {
            let files = relaxation.count == 1 ? "1 file matches" : "\(relaxation.count.formatted()) files match"
            parts.append("Without “\(relaxation.filter.label)”, \(files).")
        }
        parts.append("The file might also be in a folder FileCue can't read yet.")
        return parts.joined(separator: " ")
    }
}

struct CueResultsTable: View {
    let results: [CueResult]
    let sizes: [String: Int64]
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Table(results, selection: $model.selection) {
            TableColumn("Name") { result in
                HStack(spacing: 10) {
                    FileIcon(url: result.entry.url, isFolder: result.entry.isDirectory,
                             color: model.color(for: result.entry.url), size: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.label(result.entry.name, isFolder: result.entry.isDirectory))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let reason = result.reasons.first {
                            Text(reason)
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.inkMuted)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 3)
                .draggableFile(result.entry.url)
            }
            .width(min: 220, ideal: 340)
            TableColumn("Folder") { result in
                Text(model.location(ofParent: result.entry.parentPath))
                    .foregroundStyle(Palette.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            .width(min: 110, ideal: 200)
            TableColumn("Size") { result in
                Text(result.entry.isDirectory ? "--" : Formatters.size(sizes[result.entry.path]))
                    .foregroundStyle(Palette.inkMuted)
            }
            .width(min: 60, ideal: 80)
            TableColumn("Date Modified") { result in
                Text(Formatters.date(result.entry.modified))
                    .foregroundStyle(Palette.inkMuted)
            }
            .width(min: 110, ideal: 160)
        }
        .contextMenu(forSelectionType: URL.self) { urls in
            ItemMenu(urls: Array(urls))
        } primaryAction: { urls in
            model.open(Array(urls))
        }
    }
}

/// Tells the person what private AI needs, with the one button that moves it along.
struct AISetupCard: View {
    var compact = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let ai = model.ai
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.cue)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 6) {
                Text(title(ai.status))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(message(ai.status, model: ai.model))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if case .downloading(let done, let total) = ai.status {
                    ProgressView(value: Double(done), total: Double(max(total, 1)))
                        .progressViewStyle(.linear)
                        .frame(maxWidth: 320)
                }
                HStack(spacing: 8) {
                    switch ai.status {
                    case .notInstalled:
                        Button("Get Ollama") { ai.getOllama() }
                            .buttonStyle(.borderedProminent)
                        Button("Check Again") { Task { await ai.refresh() } }
                    case .notRunning:
                        Button("Start Ollama") { Task { await ai.startOllama() } }
                            .buttonStyle(.borderedProminent)
                        Button("Check Again") { Task { await ai.refresh() } }
                    case .needsModel:
                        Button("Download (\(Formatters.bytes(OllamaClient.defaultModelBytes)))") { ai.downloadModel() }
                            .buttonStyle(.borderedProminent)
                    case .downloading:
                        Button("Cancel Download") { ai.cancelDownload() }
                    case .failed:
                        Button("Try Again") { Task { await ai.refresh() } }
                            .buttonStyle(.borderedProminent)
                    case .checking, .starting, .ready:
                        EmptyView()
                    }
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Palette.paper))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
    }

    private func title(_ status: PrivateAI.Status) -> String {
        switch status {
        case .notInstalled: return "Private AI isn't set up yet"
        case .notRunning: return "Ollama isn't running"
        case .needsModel: return "Private AI needs a one-time download"
        case .downloading: return "Private AI is still getting ready"
        case .failed: return "Private AI couldn't start"
        case .checking: return "Checking private AI…"
        case .starting: return "Starting private AI…"
        case .ready: return "Private AI ready"
        }
    }

    private func message(_ status: PrivateAI.Status, model: String) -> String {
        let fallback = compact ? "" : " For now, FileCue reads your request with simple rules."
        switch status {
        case .notInstalled:
            return "This development build doesn't include the AI engine. Install Ollama, a free app for Mac, and open it once, or use a build from GitHub Actions." + fallback
        case .notRunning:
            return "Ollama is installed but closed. Start it and FileCue will connect." + fallback
        case .needsModel:
            return "Private AI is built into FileCue. It needs its model, \(model), about \(Formatters.bytes(OllamaClient.defaultModelBytes)), once. After that it works offline." + fallback
        case .downloading(let done, let total):
            return "\(Formatters.bytes(done)) of \(Formatters.bytes(total)) downloaded. Ask Cue will use it as soon as it's ready."
        case .failed(let reason):
            return reason + fallback
        case .starting:
            return "FileCue's AI engine is starting. This takes a few seconds."
        case .checking, .ready:
            return ""
        }
    }
}

/// The first time Ask Cue runs: what happens to the description.
struct CueIntroSheet: View {
    let pending: PendingCue
    @Environment(AppModel.self) private var model
    @State private var dontShowAgain = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Palette.cue)
                Text("Ask Cue with private AI")
                    .font(.system(size: 17, weight: .semibold))
            }
            Text("You can ask for files the way you remember them. Here is what happens when you press Ask Cue.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                IntroPoint(systemImage: "lock.fill", tint: Palette.privateInk,
                           title: "Your words are read on this Mac",
                           text: "Private AI runs on your Mac. Nothing is sent, and no account is needed.")
                IntroPoint(systemImage: "line.3.horizontal.decrease.circle", tint: Palette.link,
                           title: "They become filters you can see",
                           text: "Dates, kinds and topics show as chips above the results. Remove one to widen the search.")
                IntroPoint(systemImage: "folder", tint: Palette.link,
                           title: "Results come from your folders only",
                           text: "FileCue looks in \(folderList), and nowhere else.")
            }
            HStack {
                Toggle("Don't show this again", isOn: $dontShowAgain)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                Spacer()
                Button("Cancel") { model.pendingCue = nil }
                    .keyboardShortcut(.cancelAction)
                CueButton { model.confirmIntro(pending, dontShowAgain: dontShowAgain) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 460)
    }

    private var folderList: String {
        let names = model.library.roots.map(\.name)
        switch names.count {
        case 0: return "the folders you add"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }
}

struct IntroPoint: View {
    let systemImage: String
    let tint: Color
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Bottom of the sidebar: whether private AI is ready (the green card in the design).
struct AIStatusCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if model.aiMode == .ownKey {
            Button {
                UserDefaults.standard.set("ai", forKey: "settingsTab")
                openSettings()
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "key")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.link)
                        .frame(width: 14)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.hasCloudKey ? "Using your \(model.cloudProvider.displayName) key" : "Add your API key")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Text(model.hasCloudKey ? (model.askBeforeSending ? "Asks before sending" : "Sends without asking") : "In Settings › AI")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.inkMuted)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface2))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else if model.aiMode == .privateAI && model.ai.status != .checking {
            let status = model.ai.status
            let ready = status.isReady
            Button {
                if !ready {
                    UserDefaults.standard.set("ai", forKey: "settingsTab")
                    openSettings()
                }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: ready ? "lock" : "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ready ? AnyShapeStyle(Palette.privateInk) : AnyShapeStyle(Palette.cue))
                        .frame(width: 14)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title(status))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ready ? Palette.privateInk : Palette.ink)
                        if case .downloading(let done, let total) = status {
                            ProgressView(value: Double(done), total: Double(max(total, 1)))
                                .progressViewStyle(.linear)
                                .controlSize(.mini)
                                .tint(Palette.link)
                            Text("\(Formatters.bytes(done)) of \(Formatters.bytes(total))")
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.inkMuted)
                        } else {
                            Text(subtitle(status))
                                .font(.system(size: 12))
                                .foregroundStyle(ready ? Palette.privateInk.opacity(0.85) : Palette.inkMuted)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(ready ? Palette.privateSoft : Palette.surface2))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(ready ? "Ask Cue reads descriptions on this Mac. Nothing is sent." : "Open AI settings")
        }
    }

    private func title(_ status: PrivateAI.Status) -> String {
        switch status {
        case .ready: return "Private AI ready"
        case .downloading: return "Getting private AI ready"
        case .starting: return "Starting private AI…"
        default: return "Private AI isn't set up"
        }
    }

    private func subtitle(_ status: PrivateAI.Status) -> String {
        switch status {
        case .ready: return "Runs on this Mac"
        case .starting: return "Built into FileCue"
        default: return "Set up in Settings"
        }
    }
}

/// The answer to a question, with where it came from.
struct AnswerCard: View {
    let answer: CueAnswer?
    let isAnswering: Bool
    let hasAI: Bool
    let readingFiles: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Palette.cue)
                .frame(width: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 8) {
                if isAnswering {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Finding the answer in your files…")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.inkMuted)
                    }
                } else if let answer {
                    Text(answer.text)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if let quote = answer.quote {
                        Text("“\(quote)”")
                            .font(.system(size: 12))
                            .italic()
                            .foregroundStyle(Palette.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let source = answer.source {
                        Button {
                            model.selection = [URL(fileURLWithPath: source.path)]
                            model.showPreview = true
                        } label: {
                            HStack(spacing: 6) {
                                FileIcon(url: URL(fileURLWithPath: source.path), isFolder: false, size: 16)
                                Text(source.name).lineLimit(1)
                                if let page = source.page { Text("page \(page)").foregroundStyle(Palette.inkMuted) }
                            }
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Capsule().fill(Palette.mist))
                        }
                        .buttonStyle(.plain)
                        .help("Show this file")
                        .contextMenu {
                            Button("Open") { model.open(URL(fileURLWithPath: source.path)) }
                            Button("Show in Finder") { model.reveal([URL(fileURLWithPath: source.path)]) }
                        }
                    }
                } else {
                    Text(message)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.paper))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line))
    }

    private var message: String {
        if !hasAI {
            return "To answer questions, Ask Cue needs private AI or your own key (Settings › AI). These files mention your words:"
        }
        if readingFiles {
            return "Cue couldn't find the answer yet. It's still reading inside your files, so try again in a little while."
        }
        return "Cue couldn't find the answer in your files. These files mention your words:"
    }
}

/// Shown before anything goes to the person's cloud provider: exactly what will be sent.
struct ConsentSheet: View {
    let request: ConsentRequest
    @Environment(AppModel.self) private var model
    @State private var dontAsk = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.forward.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(Palette.link)
                Text("Send to \(request.provider)?")
                    .font(.system(size: 17, weight: .semibold))
            }
            Text("To \(request.purpose), FileCue would send this to \(request.provider) with your key. Nothing else leaves your Mac.")
                .font(.system(size: 13))
                .foregroundStyle(Palette.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(request.items.enumerated()), id: \.offset) { _, item in
                        Text(item)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface2))
                    }
                }
            }
            .frame(maxHeight: 260)
            HStack {
                Toggle("Don't ask again", isOn: $dontAsk)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                Spacer()
                Button("Don't Send") {
                    request.resolve(false)
                    model.pendingConsent = nil
                }
                .keyboardShortcut(.cancelAction)
                Button("Send") {
                    if dontAsk { model.askBeforeSending = false }
                    request.resolve(true)
                    model.pendingConsent = nil
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 500)
        .onDisappear { request.resolve(false) }
    }
}
