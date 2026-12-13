import AppKit
import FileCueCore
import SwiftUI

@main
struct FileCueApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("FileCue", id: "main") {
            RootView()
                .environment(model)
                .environment(\.animatesFolders, model.animateFolders)
                .task {
                    if model.aiMode == .privateAI { await model.ai.refresh(downloadIfNeeded: true) }
                }
                .onAppear {
                    model.applyTheme()
                    // Used by the screenshot job: `-FileCueOpenSettings YES -settingsTab appearance`.
                    if UserDefaults.standard.bool(forKey: "FileCueOpenSettings") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    // Pick up changes made in Finder while FileCue was in the background.
                    model.reloadListings()
                    Task { await model.ai.refresh(downloadIfNeeded: model.aiMode == .privateAI) }
                }
        }
        .defaultSize(width: 1240, height: 780)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands { FileCueCommands(model: model) }

        Settings {
            SettingsView()
                .environment(model)
                .environment(\.animatesFolders, model.animateFolders)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when running the bare executable (swift run, or Xcode with Package.swift).
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stop FileCue's own AI engine. A separately installed Ollama is left alone.
        AIEngine.shared.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct FileCueCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Folder…") { model.addFolderWithPanel() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(after: .toolbar) {
            Button("as Grid") { model.viewMode = .grid }
                .keyboardShortcut("1", modifiers: .command)
            Button("as List") { model.viewMode = .list }
                .keyboardShortcut("2", modifiers: .command)
            Divider()
            Button("Show or Hide Preview") { model.showPreview.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("Refresh") { model.refresh() }
                .keyboardShortcut("r", modifiers: .command)
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { model.goBack() }
                .keyboardShortcut("[", modifiers: .command)
            Button("Forward") { model.goForward() }
                .keyboardShortcut("]", modifiers: .command)
            Button("Enclosing Folder") { model.goUp() }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Divider()
            Button("Home") { model.go(.home) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Recent") { model.go(.recent) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }
    }
}
