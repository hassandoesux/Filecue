import AppKit
import FileCueCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            DetailView()
                .background(Palette.surface)
                .navigationTitle(model.windowTitle)
                .navigationSubtitle(model.windowSubtitle)
                .inspector(isPresented: previewShown) {
                    PreviewPane()
                        .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
                }
        }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search by name")
        .toolbar { WindowToolbar(model: model) }
        .tint(Palette.link)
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

    private var previewShown: Binding<Bool> {
        Binding(
            get: { model.showPreview && (model.destination.showsPreview || !model.searchText.isEmpty) },
            set: { model.showPreview = $0 })
    }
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
        ToolbarItem(placement: .navigation) {
            ControlGroup {
                Button { model.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                    .disabled(!model.canGoBack)
                    .help("Back")
                Button { model.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                    .disabled(!model.canGoForward)
                    .help("Forward")
            }
            .controlGroupStyle(.navigation)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.currentFolder != nil && model.searchText.isEmpty {
                ViewModePicker()
            }
            PrivacyBadge()
            Button { model.showPreview.toggle() } label: { Label("Inspector", systemImage: "sidebar.trailing") }
                .help(model.showPreview ? "Hide the inspector" : "Show the inspector")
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

/// Says where files are handled. Green means "stayed on this Mac".
struct PrivacyBadge: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let ownKey = model.aiMode == .ownKey && model.hasCloudKey
        HStack(spacing: 5) {
            Image(systemName: ownKey ? "key.fill" : "lock.fill")
                .font(.caption.weight(.semibold))
            Text(ownKey ? "Asks before sending" : "On this Mac")
                .font(.callout.weight(.medium))
        }
        .foregroundStyle(ownKey ? Palette.link : Palette.privateInk)
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(Capsule().fill(ownKey ? Palette.mist : Palette.privateSoft))
        .help(ownKey
              ? "Ask Cue can use your \(model.cloudProvider.displayName) key. FileCue shows what will be sent and asks first."
              : "FileCue reads your files on this Mac. Nothing is sent anywhere.")
        .accessibilityElement(children: .combine)
    }
}

struct NoticeBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let notice = model.notice {
            HStack(spacing: 10) {
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(Palette.ink)
                if let undo = model.noticeUndo {
                    Button("Undo") { model.undo(undo) }
                        .buttonStyle(.link)
                        .font(.callout.weight(.semibold))
                }
                Button("Dismiss") { model.notice = nil; model.noticeUndo = nil }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.line))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 5)
            .padding(.bottom, 16)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: notice) {
                try? await Task.sleep(for: .seconds(model.noticeUndo == nil ? 6 : 12))
                if model.notice == notice { model.notice = nil; model.noticeUndo = nil }
            }
        }
    }
}
