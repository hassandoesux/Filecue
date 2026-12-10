import FileCueCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            FoldersSettings()
                .tabItem { Label("Folders", systemImage: "folder") }
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
            AboutSettings()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 580, height: 400)
    }
}

struct FoldersSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("FileCue shows and searches only these folders. Removing one here doesn't delete anything.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            List {
                ForEach(model.library.roots) { root in
                    HStack(spacing: 10) {
                        MiniFolder(color: root.color, size: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(root.name)
                                .font(.system(size: 13, weight: .medium))
                            Text(Formatters.abbreviated(root.path))
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.inkMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Text(Formatters.files(model.index.fileCount(in: root.id)))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.inkMuted)
                        Picker("Colour", selection: colorBinding(for: root)) {
                            ForEach(FolderColor.allCases, id: \.self) { color in
                                Text(color.displayName).tag(color)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 90)
                        Button {
                            model.removeRoot(root)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove \(root.name) from FileCue")
                    }
                    .padding(.vertical, 3)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .overlay {
                if model.library.roots.isEmpty {
                    Text("No folders yet")
                        .foregroundStyle(Palette.inkMuted)
                }
            }

            HStack {
                Button("Add Folder…") { model.addFolderWithPanel() }
                Spacer()
                Button("Read Folders Again") { model.refresh() }
                    .help("Rebuild the list of file names used for search")
            }
        }
        .padding(20)
    }

    private func colorBinding(for root: Place) -> Binding<FolderColor> {
        Binding(
            get: { model.library.roots.first { $0.id == root.id }?.color ?? root.color },
            set: { model.setColor($0, for: root) })
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Picker("Show folders as", selection: $model.viewMode) {
                Text("Grid").tag(ViewMode.grid)
                Text("List").tag(ViewMode.list)
            }
            Toggle("Show the preview pane", isOn: $model.showPreview)
        }
        .formStyle(.grouped)
        .padding(8)
    }
}

struct AboutSettings: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "dev"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "Version \(short) (\($0))" } ?? "Version \(short)"
    }

    var body: some View {
        VStack(spacing: 10) {
            FolderArt(color: .mist, isOpen: true)
                .frame(width: 72)
            Text("FileCue")
                .font(.system(size: 20, weight: .semibold))
            Text(version)
                .font(.system(size: 12))
                .foregroundStyle(Palette.inkMuted)
            Text("Find the file you mean, privately, on your Mac.\nFree and open source under the MIT License.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.inkMuted)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
            PrivacyBadge()
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
