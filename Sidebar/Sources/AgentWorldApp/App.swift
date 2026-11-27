import AppKit
import SwiftUI

@main
struct AgentWorldApp: App {
    @StateObject private var model: AppModel

    init() {
        if let index = CommandLine.arguments.firstIndex(of: "--render-icon"), CommandLine.arguments.indices.contains(index + 1) {
            AppIcon.renderIconset(to: CommandLine.arguments[index + 1])
            exit(0)
        }
        // Launched as a bare executable (or from the bundle): be a regular app
        // with a Dock icon and a key window.
        // A scripted test run (AGENTWORLD_DEBUG_QUIET) has no Dock icon and keeps its window off
        // screen, so checking a change never puts a second AgentWorld in front of you.
        let quiet = ProcessInfo.processInfo.environment["AGENTWORLD_DEBUG_QUIET"] != nil
        NSApplication.shared.setActivationPolicy(quiet ? .accessory : .regular)
        let arguments = CommandLine.arguments
        let folder = arguments.firstIndex(of: "--cwd").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
            // `--cwd ..` or a relative path: the workspace is the real folder, named after it.
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        _model = StateObject(wrappedValue: AppModel(folder: folder))
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        WindowGroup("AgentWorld") {
            RootView()
                .environmentObject(model)
                .onAppear {
                    DebugControl.start(model: model)
                    ControlServer.start(model: model)
                    MenuBarStatus.shared.start(model: model)
                    model.followFocus()
                    model.refreshLastDiscard()
                }
                .frame(minWidth: 980, minHeight: 620)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1360, height: 860)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open a CLI…") {
                    model.showsLauncher = true
                    model.panel.isFocused = false
                }
                .keyboardShortcut(Keys.openCLI)
                Button("Add a Terminal Beside") { model.addTerminalBeside() }.keyboardShortcut(Keys.terminalBeside)
                Button("Add the Same CLI Beside") { model.duplicateBeside() }.keyboardShortcut(Keys.duplicate)
                Divider()
                Button("Add Workspace…") { model.chooseFolder() }.keyboardShortcut(Keys.addWorkspace)
                Button("New Project…") { model.showsNewProject = true }.keyboardShortcut(Keys.newProject)
                Divider()
                Button("Close Tab") {
                    if let tab = model.selectedTab { model.requestClose(tab) }
                }
                .keyboardShortcut(Keys.closeTab)
            }
            CommandMenu("Go") {
                Button("Command Palette…") { model.showsPalette.toggle(); model.showsKit = false }.keyboardShortcut(Keys.palette)
                Button("Kit…") { model.showsKit.toggle(); model.showsPalette = false }.keyboardShortcut(Keys.kit)
                Button("Search the Panel") { model.searchPanel() }.keyboardShortcut(Keys.find)
                Button("Browse the Panel") {
                    if model.panel.isFocused { model.leavePanel() } else { model.enterPanel() }
                }
                .keyboardShortcut(Keys.explore)
                Divider()
                Button("Switch Terminal…  ⌃Tab") { model.openSwitcher(holdingControl: false) }
                Button("Next Tab") { model.selectTab(offset: 1) }.keyboardShortcut(Keys.nextTab)
                Button("Previous Tab") { model.selectTab(offset: -1) }.keyboardShortcut(Keys.previousTab)
                Button("Next Pane") { model.focusPane(offset: 1) }.keyboardShortcut(Keys.nextPane)
                Button("Previous Pane") { model.focusPane(offset: -1) }.keyboardShortcut(Keys.previousPane)
                Button("Zoom the Pane") { model.zoomPane() }.keyboardShortcut(Keys.zoom)
                Button("Next Workspace") { model.selectWorkspace(offset: 1) }.keyboardShortcut(Keys.nextWorkspace)
                Button("Previous Workspace") { model.selectWorkspace(offset: -1) }.keyboardShortcut(Keys.previousWorkspace)
                Divider()
                Button("Project Map") { if model.showsMap { model.showsMap = false } else { model.openProjectMap() } }
                    .keyboardShortcut(Keys.map)
                Button("Memory") { if model.showsNotes { model.showsNotes = false } else { model.openNotes() } }
                    .keyboardShortcut(Keys.memory)
                Button("Commit Changes…") { model.showsCommit = true }
                    .keyboardShortcut(Keys.commit)
                    .disabled(model.changes[model.selectedFolder]?.files.isEmpty != false)
                Button("Undo the Last Discard") { model.undoLastDiscard() }
                    .keyboardShortcut(Keys.undoDiscard)
                    .disabled(model.lastDiscard == nil)
            }
            CommandMenu("View") {
                Button(model.showsSidebar ? "Hide Workspaces" : "Show Workspaces") {
                    // No animation: a changing width resizes every terminal at each frame.
                    model.showsSidebar.toggle()
                }
                .keyboardShortcut(Keys.sidebar)
                Button(model.showsInspector ? "Hide Panel" : "Show Panel") { model.showsInspector.toggle() }
                    .keyboardShortcut(Keys.panel)
                Button(model.showsPreview ? "Hide Live Preview" : "Live Web Preview") { model.showsPreview.toggle() }
                    .keyboardShortcut(Keys.preview)
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { model.showsShortcuts.toggle() }
                    .keyboardShortcut(Keys.shortcuts)
            }
        }
        Settings {
            SettingsView().environmentObject(model)
        }
    }
}
