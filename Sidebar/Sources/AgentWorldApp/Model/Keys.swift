import SwiftUI

/// One shortcut: the key and the modifiers, and how to print it.
struct Chord {
    let key: KeyEquivalent
    let modifiers: EventModifiers
    /// The key as it is printed: "T", "→", "↩".
    let glyph: String

    init(_ character: Character, _ modifiers: EventModifiers = .command) {
        key = KeyEquivalent(character)
        self.modifiers = modifiers
        glyph = String(character).uppercased()
    }

    init(_ key: KeyEquivalent, _ modifiers: EventModifiers, glyph: String) {
        self.key = key
        self.modifiers = modifiers
        self.glyph = glyph
    }

    /// In Apple's order: ⌃ ⌥ ⇧ ⌘, then the key.
    var label: String {
        (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
            + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "") + glyph
    }
}

extension View {
    func keyboardShortcut(_ chord: Chord) -> some View {
        keyboardShortcut(chord.key, modifiers: chord.modifiers)
    }
}

/// Every shortcut of the app in one place: the menus, the shortcuts sheet and the tooltips all
/// read from here, so they can't disagree. The rules they follow:
///
/// - Letters, digits, arrows, return and escape only. A punctuation key moves around between
///   keyboard layouts (on a Spanish one ⌘⇧[ is not where it looks), a letter doesn't.
/// - The letter is the first of the action: Tab, New, Duplicate, Open, Project, Find, Explore,
///   Browse, Map, Remember, Commit, Undo, Help, Zoom. Each letter is used once, so no shortcut
///   is ever the same key as another with Shift added (⌘T and ⇧⌘T, say).
/// - ⌘ + letter for what you do all the time; ⇧⌘ + letter for the bigger or rarer variant or
///   a whole view; ⌥⌘ + arrows for moving around, one step each way.
enum Keys {
    // Open and create
    static let openCLI = Chord("t")                      // a new Tab: a CLI
    static let terminalBeside = Chord("n")               // New: a plain terminal beside
    static let duplicate = Chord("d")                    // Duplicate the CLI you are in, beside it
    static let addWorkspace = Chord("o")                 // Open a folder
    static let newProject = Chord("p", [.command, .shift])       // Project
    static let closeTab = Chord("w")

    // Find and command
    static let palette = Chord("k")                      // the command palette
    static let kit = Chord("b", [.command, .shift])      // Browse the Kit: every skill, MCP, plugin
    static let find = Chord("f")                         // Find in the panel
    static let explore = Chord("e")                      // Explore the panel with the keyboard

    // Move around
    static let nextTab = Chord(.rightArrow, [.command, .shift], glyph: "→")
    static let previousTab = Chord(.leftArrow, [.command, .shift], glyph: "←")
    static let nextPane = Chord(.rightArrow, [.command, .option], glyph: "→")
    static let previousPane = Chord(.leftArrow, [.command, .option], glyph: "←")
    static let nextWorkspace = Chord(.downArrow, [.command, .option], glyph: "↓")
    static let previousWorkspace = Chord(.upArrow, [.command, .option], glyph: "↑")
    static let zoom = Chord("z", [.command, .option])    // Zoom one pane (⇧⌘Z is macOS's Redo)

    // Views and actions
    static let map = Chord("m", [.command, .shift])      // Map
    static let memory = Chord("r", [.command, .shift])   // Remember: the notes the agents share
    static let preview = Chord("l", [.command, .shift])  // Live web preview pane
    static let commit = Chord("c", [.command, .shift])   // Commit
    static let undoDiscard = Chord("u", [.command, .shift])      // Undo the last discard
    static let panel = Chord("i", [.command, .option])   // the Inspector: show or hide the panel
    static let sidebar = Chord("s", [.command, .control])        // show or hide the workspaces (macOS's own)
    static let shortcuts = Chord("h", [.command, .shift])        // Help: this list
    static let broadcast = Chord(.return, [.command, .shift], glyph: "↩")   // one prompt to every pane
    static let settings = Chord(",")

    /// The shortcuts sheet, from the same chords.
    static let sheet: [(title: String, rows: [(keys: String, what: String)])] = [
        ("Open and create", [
            (openCLI.label, "Open a CLI in a new tab"), (terminalBeside.label, "Add a plain terminal beside"),
            (duplicate.label, "Add the same CLI beside"), (addWorkspace.label, "Add a workspace (folder)"),
            (newProject.label, "New project…"), (closeTab.label, "Close the tab")]),
        ("Find and command", [
            (palette.label, "Command palette: terminals, CLIs, files, skills, prompts, history"),
            (kit.label, "Kit: every CLI's skills, MCP and plugins"), (find.label, "Find in the right panel (again: close it)"),
            (explore.label, "Browse the right panel with the keyboard")]),
        ("Move around", [
            ("⇧⌘→ / ←", "Next / previous tab"),
            ("⌃⇥", "Switch terminal (hold ⌃, tab, let go)"), ("⌘1…9", "Go to tab 1…9"),
            ("⌥⌘→ / ←", "Next / previous pane"),
            ("⌥⌘1…9", "Go to pane 1…9"), ("⌥⌘↓ / ↑", "Next / previous workspace"), (zoom.label, "Zoom one pane")]),
        ("Views and actions", [
            (map.label, "Project map"), (memory.label, "Memory: the notes your agents share"),
            (preview.label, "Live web preview (localhost)"), (commit.label, "Commit the changes"),
            (undoDiscard.label, "Undo the last discard"), (panel.label, "Show or hide the right panel"),
            (sidebar.label, "Show or hide the workspaces"), (broadcast.label, "Send one prompt to every pane"),
            (settings.label, "Settings"), (shortcuts.label, "This list")]),
        ("In the right panel", [
            ("type", "Start filtering (after ⌘F)"), ("↑ ↓", "Move"), ("← →  or  tab", "Agents · Skills · Tools · Changes · Memory"),
            ("↩", "Open the card; again: use it in the terminal"), ("⌘↩", "Edit it"), ("esc", "Back, then out"),
            ("1–6", "Jump to a section"), ("n", "New agent or skill")]),
    ]
}
