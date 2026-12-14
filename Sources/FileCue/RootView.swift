import AppKit
import FileCueCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 300)
        } detail: {
            // Paper & Sky: paper window, content on white cards.
            HStack(spacing: 8) {
                DetailView()
                    .card()
                if previewShown {
                    PreviewPane()
                        .frame(width: 300)
                        .card()
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(.trailing, 8)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.paper)
            .animation(.snappy, value: previewShown)
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search by name")
        .toolbar { WindowToolbar(model: model) }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .background(WindowStyler())
        .overlay(alignment: .bottom) { NoticeBanner() }
        .sheet(item: $model.pendingConsent) { request in
            ConsentSheet(request: request)
                .environment(model)
        }
        .sheet(item: $model.pendingCue) { pending in
            CueIntroSheet(pending: pending)
                .environment(model)
        }
        .frame(minWidth: 880, minHeight: 560)
    }

    private var previewShown: Bool {
        model.showPreview && (model.destination.showsPreview || !model.searchText.isEmpty)
    }
}

extension View {
    /// A white rounded card on the paper window, as in the designs.
    func card() -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.surface)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line.opacity(0.7)))
    }
}

/// Gives the window the paper colour behind a transparent title bar.
struct WindowStyler: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            // Only the colour: changing the title bar after SwiftUI has laid out the
            // window can shift where clicks land (the sidebar hit the row below).
            window.backgroundColor = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: 0x1C1B19) : NSColor(hex: 0xF5F3EF)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct DetailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            let query = model.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty {
                SearchResultsView(query: query)
            } else {
                switch model.destination {
                case .home: HomeView()
                case .recent: RecentView()
                case .folder(let url): FolderView(url: url).id(url)
                case .cue(let text): CueView(text: text).id(text)
                case .tidy: TidyView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WindowToolbar: ToolbarContent {
    let model: AppModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!model.canGoBack)
                .help("Back")
            Button { model.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(!model.canGoForward)
                .help("Forward")
        }
        ToolbarItem(placement: .navigation) {
            BreadcrumbBar()
        }
        ToolbarItemGroup(placement: .primaryAction) {
            PrivacyBadge()
            Button { model.showPreview.toggle() } label: { Label("Preview", systemImage: "sidebar.right") }
                .help(model.showPreview ? "Hide preview" : "Show preview")
                .disabled(!model.destination.showsPreview && model.searchText.isEmpty)
        }
    }
}

struct ViewModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Picker("View", selection: $model.viewMode) {
            Label("Grid", systemImage: "square.grid.2x2").tag(ViewMode.grid)
            Label("List", systemImage: "list.bullet").tag(ViewMode.list)
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .help("Show as grid or list")
    }
}

struct BreadcrumbBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let crumbs = model.searchText.isEmpty ? model.breadcrumbs : [Crumb(name: "Search", url: nil)]
        // Deep paths keep the first crumb and the last three.
        let shown: [Crumb?] = crumbs.count > 4 ? [crumbs[0], nil] + crumbs.suffix(3).map { Optional($0) } : crumbs.map { $0 }
        HStack(spacing: 5) {
            ForEach(Array(shown.enumerated()), id: \.offset) { index, crumb in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.inkMuted)
                }
                if let crumb {
                    let isLast = index == shown.count - 1
                    Button(crumb.name) {
                        if let url = crumb.url { model.go(.folder(url)) }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 13, weight: isLast ? .semibold : .regular))
                    .foregroundStyle(isLast ? Palette.ink : Palette.inkMuted)
                    .disabled(crumb.url == nil || isLast)
                    .lineLimit(1)
                } else {
                    Text("…").foregroundStyle(Palette.inkMuted)
                }
            }
        }
        .padding(.leading, 6)
    }
}

/// Says where files are handled. Green means "stayed on this Mac".
struct PrivacyBadge: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "lock.fill")
                .font(.system(size: 10, weight: .semibold))
            Text("On this Mac")
                .font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Palette.privateInk)
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Capsule().fill(Palette.privateSoft))
        .help("FileCue reads your files on this Mac. Nothing is sent anywhere.")
        .accessibilityElement(children: .combine)
    }
}

struct NoticeBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let notice = model.notice {
            HStack(spacing: 10) {
                Text(notice)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
                if let undo = model.noticeUndo {
                    Button("Undo") { model.undo(undo) }
                        .buttonStyle(.link)
                        .font(.system(size: 12, weight: .semibold))
                }
                Button("Dismiss") { model.notice = nil; model.noticeUndo = nil }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line))
            .shadow(color: .black.opacity(0.1), radius: 12, y: 4)
            .padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: notice) {
                try? await Task.sleep(for: .seconds(model.noticeUndo == nil ? 6 : 12))
                if model.notice == notice { model.notice = nil; model.noticeUndo = nil }
            }
        }
    }
}
