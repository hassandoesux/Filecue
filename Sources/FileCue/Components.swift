import AppKit
import FileCueCore
import SwiftUI

/// The gradient Ask Cue button.
struct CueButton: View {
    var title = "Ask Cue"
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(CueGradientFill())
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.16)))
                .shadow(color: Color(hex: 0x4B55D9).opacity(isEnabled ? 0.32 : 0), radius: 6, y: 2)
                .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
    }
}

/// Open, Show in Finder and the rest, for any selection of files and folders.
struct ItemMenu: View {
    let urls: [URL]
    @Environment(AppModel.self) private var model

    var body: some View {
        if !urls.isEmpty {
            Button("Open") { model.open(urls) }
            Button("Show in Finder") { model.reveal(urls) }
            Button(urls.count == 1 ? "Copy Path" : "Copy Paths") { model.copyPaths(urls) }
            if urls.count == 1, let url = urls.first, url.isFolder {
                Divider()
                Button(model.library.isSaved(url) ? "Remove from Saved" : "Save to Sidebar") {
                    model.toggleSaved(url)
                }
            }
        }
    }
}

/// A centred message with an icon and the buttons that fix the situation
/// (macOS's standard empty state).
struct MessageView<Actions: View>: View {
    let systemImage: String
    var tint: Color = .secondary
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
            }
        } description: {
            Text(message)
        } actions: {
            actions()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What to show when a folder can't be read.
struct ProblemView: View {
    let error: ListingError
    let url: URL
    @Environment(AppModel.self) private var model

    var body: some View {
        let name = model.displayName(for: url)
        let root = model.library.roots.first { $0.path == url.plainPath }
        switch error {
        case .noAccess:
            MessageView(
                systemImage: "lock.fill", tint: Palette.problem,
                title: "FileCue can't open \(name)",
                message: "macOS hasn't given FileCue access to this folder. Turn it on in Privacy & Security, then try again."
            ) {
                Button("Open Privacy Settings") {
                    if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
                        NSWorkspace.shared.open(settings)
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("Try Again") { model.refresh() }
            }
        case .missing, .notAFolder:
            MessageView(
                systemImage: "questionmark.folder", tint: Palette.problem,
                title: "\(name) isn't where it was",
                message: "It may have been moved, renamed or deleted. FileCue last saw it at \(Formatters.abbreviated(url.plainPath))."
            ) {
                if let root {
                    Button("Find It…") { model.relocateRoot(root) }
                        .buttonStyle(.borderedProminent)
                    Button("Remove from FileCue") { model.removeRoot(root) }
                } else {
                    Button("Go Back") { model.goBack() }
                        .buttonStyle(.borderedProminent)
                }
            }
        case .other(let message):
            MessageView(
                systemImage: "exclamationmark.triangle", tint: Palette.problem,
                title: "FileCue couldn't read \(name)", message: message
            ) {
                Button("Try Again") { model.refresh() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

/// A suggestion on Home, as a native capsule button.
struct Chip: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
    }
}

/// Finder-style drag of a file out of FileCue.
extension View {
    func draggableFile(_ url: URL) -> some View {
        onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
    }
}
