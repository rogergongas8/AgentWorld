import AgentWorldKit
import AppKit
import Combine
import Foundation

/// The keyboard follows you: going into a chat, closing a sheet or coming back to the app
/// leaves the cursor in the terminal you are looking at, so you can type at once.
extension AppModel {
    func followFocus() {
        guard focusFollower == nil else { return }
        let triggers: [AnyPublisher<Void, Never>] = [
            $selectedTabID.map { _ in () }.eraseToAnyPublisher(),
            $showsLauncher.map { _ in () }.eraseToAnyPublisher(),
            $showsPalette.map { _ in () }.eraseToAnyPublisher(),
            $showsKit.map { _ in () }.eraseToAnyPublisher(),
            $showsCommit.map { _ in () }.eraseToAnyPublisher(),
            $showsMap.map { _ in () }.eraseToAnyPublisher(),
            $showsNotes.map { _ in () }.eraseToAnyPublisher(),
            $showsShortcuts.map { _ in () }.eraseToAnyPublisher(),
            $showsNewProject.map { _ in () }.eraseToAnyPublisher(),
            $openChange.map { _ in () }.eraseToAnyPublisher(),
            $switcher.map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).map { _ in () }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification).map { _ in () }.eraseToAnyPublisher(),
        ]
        // A beat after the change: the views it brings on screen need to exist first.
        focusFollower = Publishers.MergeMany(triggers)
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.giveKeyboardToTerminal(retry: true) }
    }

    /// Puts the cursor in the visible terminal, unless you are doing something else with the keys.
    func giveKeyboardToTerminal(retry: Bool) {
        guard !showsLauncher, let tab = selectedTab, tab.folder == selectedFolder, !panel.isFocused,
              !showsPalette, !showsKit, !showsCommit, !showsMap, !showsNotes, !showsShortcuts, !showsNewProject,
              openChange == nil, switcher == nil else { return }
        let target = tab.sessions.first { $0.id == tab.zoomedID } ?? tab.sessions.first { $0 === lastPanelSession } ?? tab.sessions.first
        guard let target else { return }
        guard let window = target.terminal.window else {
            // Just opened: its view isn't on screen yet.
            if retry { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.giveKeyboardToTerminal(retry: false) } }
            return
        }
        guard window.isKeyWindow, window.attachedSheet == nil else { return }
        // Typing in a field (the panel's search, a rename) or already in one of this tab's panes: leave it.
        if window.firstResponder is NSText { return }
        if tab.sessions.contains(where: { window.firstResponder === $0.terminal }) { return }
        window.makeFirstResponder(target.terminal)
    }
}
