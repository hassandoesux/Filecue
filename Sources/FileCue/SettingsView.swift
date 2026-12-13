import FileCueCore
import SwiftUI

struct SettingsView: View {
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag("general")
            AppearanceSettings()
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
                .tag("appearance")
            FoldersSettings()
                .tabItem { Label("Folders", systemImage: "folder") }
                .tag("folders")
            AISettings()
                .tabItem { Label("AI", systemImage: "sparkles") }
                .tag("ai")
            TidySettings()
                .tabItem { Label("Tidy", systemImage: "wand.and.stars") }
                .tag("tidy")
            SearchSettings()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag("search")
            AboutSettings()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag("about")
        }
        .frame(width: 600)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmReset = false

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Open FileCue to", selection: $model.startScreen) {
                    ForEach(StartScreen.allCases) { Text($0.title).tag($0) }
                }
                Picker("Show folders as", selection: $model.viewMode) {
                    Text("Grid").tag(ViewMode.grid)
                    Text("List").tag(ViewMode.list)
                }
                Toggle("Show the preview pane", isOn: $model.showPreview)
            }
            Section {
                Toggle("Keep folders above files", isOn: $model.foldersFirst)
                Toggle("Show file extensions", isOn: $model.showExtensions)
                Toggle(isOn: $model.showHiddenFiles) {
                    Text("Show hidden files")
                    Text("Files whose names start with a dot, like .env. Finder hides them too.")
                }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Reset All Settings…") { confirmReset = true }
                }
            } footer: {
                Text("Resetting keeps your folders. Only these preferences go back to how FileCue first opens.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.inkMuted)
            }
        }
        .formStyle(.grouped)
        .frame(height: 420)
        .confirmationDialog("Reset all settings?", isPresented: $confirmReset) {
            Button("Reset Settings", role: .destructive) { model.resetPreferences() }
        } message: {
            Text("Theme, icon size, view and search options go back to their defaults. Your folders stay as they are.")
        }
    }
}

// MARK: - Appearance

struct AppearanceSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Theme") {
                HStack(spacing: 14) {
                    ForEach(Theme.allCases) { theme in
                        ThemeCard(theme: theme, isSelected: model.theme == theme) {
                            model.theme = theme
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            Section("Folders and files") {
                Picker("Icon size", selection: $model.iconSize) {
                    ForEach(IconSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                IconSizePreview(side: model.iconSize.side)
                Toggle(isOn: $model.animateFolders) {
                    Text("Open folders on hover")
                    Text("Folders tip open when the pointer is over them. Off when Reduce Motion is on in System Settings.")
                }
            }
            Section("Sidebar") {
                Toggle("Show file counts next to folders", isOn: $model.showSidebarCounts)
            }
        }
        .formStyle(.grouped)
        .frame(height: 520)
    }
}

/// A small window sketch in light, dark, or split for Match System.
struct ThemeCard: View {
    let theme: Theme
    let isSelected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                ZStack {
                    switch theme {
                    case .light: WindowSketch(dark: false)
                    case .dark: WindowSketch(dark: true)
                    case .system:
                        WindowSketch(dark: false)
                            .overlay(alignment: .trailing) {
                                WindowSketch(dark: true)
                                    .mask(alignment: .trailing) {
                                        Rectangle().frame(width: 59)
                                    }
                            }
                    }
                }
                .frame(width: 118, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .inset(by: -3)
                        .strokeBorder(isSelected ? Palette.link : .clear, lineWidth: 3))
                Text(theme.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Palette.ink : Palette.inkMuted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// A tiny FileCue window: sidebar, toolbar, and two folders.
struct WindowSketch: View {
    let dark: Bool

    var body: some View {
        let paper = Color(hex: dark ? 0x1C1B19 : 0xF5F3EF)
        let surface = Color(hex: dark ? 0x252421 : 0xFFFFFF)
        let line = Color(hex: dark ? 0x35322E : 0xE3DFD8)
        let ink = Color(hex: dark ? 0x6F695F : 0xD6D2CB)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    ForEach([0xFF5F57, 0xFEBC2E, 0x28C840], id: \.self) { Circle().fill(Color(hex: UInt32($0))).frame(width: 4, height: 4) }
                }
                .padding(.bottom, 3)
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(i == 1 ? Color(hex: dark ? 0x2C3456 : 0xDDE2F8) : ink.opacity(0.6))
                        .frame(width: 24, height: 4)
                }
                Spacer()
            }
            .padding(6)
            .frame(width: 38)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(paper)
            Rectangle().fill(line).frame(width: 1)
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(ink).frame(width: 30, height: 4)
                HStack(spacing: 8) {
                    FolderArt(color: .mist, showsPapers: false).frame(width: 22)
                    FolderArt(color: .butter, showsPapers: false).frame(width: 22)
                    RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.5)).frame(width: 16, height: 18)
                }
                Spacer()
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(surface)
        }
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}

/// Shows the chosen grid size with one folder and one file.
struct IconSizePreview: View {
    let side: CGFloat

    var body: some View {
        HStack(alignment: .bottom, spacing: 18) {
            VStack(spacing: 4) {
                FolderArt(color: .mist).frame(width: side * 1.05)
                Text("Invoices").font(.system(size: 11)).foregroundStyle(Palette.ink)
            }
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Palette.surface)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.line))
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: side * 0.06) {
                            ForEach(0..<4, id: \.self) { i in
                                Capsule().fill(Palette.line).frame(width: side * (i == 0 ? 0.42 : 0.55), height: max(2, side * 0.04))
                            }
                        }
                        .padding(side * 0.1)
                    }
                    .frame(width: side * 0.78, height: side)
                Text("Budget.pdf").font(.system(size: 11)).foregroundStyle(Palette.ink)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 150)
        .animation(.snappy, value: side)
    }
}

// MARK: - Folders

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
            }
        }
        .padding(20)
        .frame(height: 400)
    }

    private func colorBinding(for root: Place) -> Binding<FolderColor> {
        Binding(
            get: { model.library.roots.first { $0.id == root.id }?.color ?? root.color },
            set: { model.setColor($0, for: root) })
    }
}

// MARK: - AI

struct AISettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmRemove = false

    var body: some View {
        @Bindable var model = model
        let ai = model.ai
        Form {
            Section {
                Picker("Ask Cue uses", selection: $model.aiMode) {
                    ForEach(AIMode.allCases) { mode in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.title)
                            Text(mode.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.inkMuted)
                        }
                        .tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("AI for descriptions")
            } footer: {
                Text("Searching by name never uses AI. Reading inside your files always happens on this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.inkMuted)
            }

            if model.aiMode == .ownKey {
                OwnKeySection()
            }

            if model.aiMode == .privateAI {
                Section("Private AI") {
                    LabeledContent("Status") {
                        Text(statusText(ai.status))
                            .foregroundStyle(ai.status.isReady ? Palette.privateInk : Palette.inkMuted)
                    }
                    LabeledContent("Model", value: ai.model)
                    LabeledContent("Engine", value: ai.isBuiltIn ? "Built into FileCue (Ollama)" : "Ollama on this Mac")
                    if case .ready(let bytes?) = ai.status {
                        LabeledContent("Disk used", value: Formatters.bytes(bytes))
                    }
                    if !ai.status.isReady && ai.status != .checking {
                        AISetupCard(compact: true)
                    }
                    HStack {
                        Button("Check Again") { Task { await ai.refresh() } }
                            .disabled(ai.isDownloading)
                        Spacer()
                        if ai.status.isReady {
                            Button("Remove Private AI…", role: .destructive) { confirmRemove = true }
                        }
                    }
                }
            }

            Section {
                Toggle("Show the Ask Cue introduction", isOn: Binding(
                    get: { !model.cueIntroSeen }, set: { model.cueIntroSeen = !$0 }))
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
        .task { await ai.refresh() }
        .confirmationDialog("Remove the private AI model?", isPresented: $confirmRemove) {
            Button("Remove Model", role: .destructive) { Task { await ai.removeModel() } }
        } message: {
            Text("This deletes \(ai.model) and frees its disk space. Ask Cue uses simple rules until you download it again from this tab.")
        }
    }

    private func statusText(_ status: PrivateAI.Status) -> String {
        switch status {
        case .checking: return "Checking…"
        case .starting: return "Starting…"
        case .notInstalled: return "Ollama isn't installed"
        case .notRunning: return "Ollama isn't running"
        case .needsModel: return "Model not downloaded"
        case .downloading(let done, let total): return "Downloading, \(Formatters.bytes(done)) of \(Formatters.bytes(total))"
        case .ready: return "Ready"
        case .failed(let reason): return reason
        }
    }
}

// MARK: - Tidy

struct TidySettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(isOn: $model.autoTrashCopies) {
                    Text("Move plain copies to the Trash")
                    Text("Exact, byte-for-byte copies named like “Invoice (1).pdf” or “Report copy.pdf”, or a second copy in Downloads. One copy always stays.")
                }
                Toggle(isOn: $model.autoRename) {
                    Text("Rename unclear files")
                    Text("Files named like IMG_3310.jpg or Scan 9.pdf get a clear name from what's inside them. Needs private AI.")
                }
                .disabled(model.aiMode != .privateAI)
            } header: {
                Text("What Cue does on its own")
            } footer: {
                Text("Cue checks when FileCue opens. Everything it changes is listed in Tidy › Activity, where you can undo it. Files changed in the last 10 minutes are left alone.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.inkMuted)
            }
            Section {
                HStack {
                    Text("\(model.activity.count) change\(model.activity.count == 1 ? "" : "s") in Activity")
                    Spacer()
                    Button("Open Activity") {
                        UserDefaults.standard.set(TidyTab.activity.rawValue, forKey: "tidyTab")
                        model.go(.tidy)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 360)
    }
}

// MARK: - Own key

struct OwnKeySection: View {
    @Environment(AppModel.self) private var model
    @State private var provider: CloudProvider = .anthropic
    @State private var key = ""
    @State private var checking = false
    @State private var problem: String?
    @State private var confirmRemove = false

    var body: some View {
        @Bindable var model = model
        Section {
            if model.hasCloudKey {
                LabeledContent("Provider", value: model.cloudProvider.displayName)
                LabeledContent("Key") {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.privateInk)
                        Text("Saved in your Keychain").foregroundStyle(Palette.inkMuted)
                    }
                }
                TextField("Model", text: $model.cloudModel, prompt: Text(model.cloudProvider.defaultModel))
                Toggle(isOn: $model.askBeforeSending) {
                    Text("Ask before sending anything")
                    Text("Shows exactly what will be sent each time. Only your words, folder names and a few short excerpts are ever sent, never whole files.")
                }
                HStack {
                    Spacer()
                    Button("Remove Key…", role: .destructive) { confirmRemove = true }
                }
            } else {
                Picker("Provider", selection: $provider) {
                    ForEach(CloudProvider.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
                SecureField("Paste your \(provider.displayName) API key", text: $key)
                    .textFieldStyle(.roundedBorder)
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.problem)
                }
                HStack {
                    Link("Get a key", destination: provider.keysPage)
                        .font(.system(size: 12))
                    Spacer()
                    if checking { ProgressView().controlSize(.small) }
                    Button("Check and Save") {
                        checking = true
                        problem = nil
                        Task {
                            let error = await model.saveCloudKey(key, provider: provider)
                            checking = false
                            if let error {
                                problem = error.errorDescription
                            } else {
                                key = ""
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty || checking)
                }
            }
        } header: {
            Text("Your own key")
        } footer: {
            Text("The key stays in your Mac's Keychain. FileCue checks it with a request that sends none of your files. Your provider bills you directly.")
                .font(.system(size: 11))
                .foregroundStyle(Palette.inkMuted)
        }
        .onAppear { provider = model.cloudProvider }
        .confirmationDialog("Remove your \(model.cloudProvider.displayName) key?", isPresented: $confirmRemove) {
            Button("Remove Key", role: .destructive) { model.removeCloudKey() }
        } message: {
            Text("FileCue deletes it from your Keychain and Ask Cue goes back to private AI on this Mac.")
        }
    }
}

// MARK: - Search

struct SearchSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(isOn: $model.readInsideFiles) {
                    Text("Read inside files")
                    Text("PDFs, documents and text files, so Ask Cue can find files by what they say and answer questions. On this Mac only.")
                }
                Toggle(isOn: $model.readPictures) {
                    Text("Read text in photos and scans")
                    Text("Uses Apple's text recognition on this Mac. Slower on large photo folders.")
                }
                .disabled(!model.readInsideFiles)
                LabeledContent("Read so far") {
                    Text(readingText).foregroundStyle(Palette.inkMuted)
                }
                HStack {
                    Spacer()
                    Button("Read Everything Again") { model.readEverythingAgain() }
                        .disabled(!model.readInsideFiles)
                }
            } header: {
                Text("Inside files")
            }
            Section {
                Toggle("Include folders in results", isOn: $model.searchIncludesFolders)
                Toggle(isOn: $model.skipDependencyFolders) {
                    Text("Skip code dependency folders")
                    Text("Leaves out node_modules, Pods, DerivedData and similar folders, which are large and rarely what you're looking for.")
                }
            }
            Section {
                LabeledContent("Files FileCue can search") {
                    Text(statusText)
                        .foregroundStyle(Palette.inkMuted)
                }
                HStack {
                    Spacer()
                    Button("Read Folders Again") { model.refresh() }
                        .disabled(isReading)
                }
            } footer: {
                Text("FileCue keeps a list of file names in memory to search by name. It's rebuilt when FileCue opens or your folders change, and it never leaves this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.inkMuted)
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
    }

    private var readingText: String {
        switch model.contentStatus {
        case .off: return model.readInsideFiles ? "Waiting for your folders" : "Off"
        case .reading(let done, let total): return "Reading \(done.formatted()) of \(total.formatted()) new or changed files…"
        case .ready(let read, let withText): return "\(Formatters.files(read)), \(withText.formatted()) with text"
        }
    }

    private var isReading: Bool {
        if case .reading = model.indexStatus { return true }
        return false
    }

    private var statusText: String {
        switch model.indexStatus {
        case .reading(let count): return "Reading… \(count.formatted()) so far"
        case .idle, .ready:
            let files = Formatters.files(model.index.fileCount)
            return model.index.isTruncated ? "\(files) (limit reached)" : files
        }
    }
}

// MARK: - About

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
            Link("Source code on GitHub", destination: URL(string: "https://github.com/hassandoesux/Filecue")!)
                .font(.system(size: 12))
            Text("Private AI runs on Ollama, included under the MIT License.")
                .font(.system(size: 11))
                .foregroundStyle(Palette.inkMuted)
            PrivacyBadge()
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 320)
    }
}
