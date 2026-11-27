import AgentWorldKit
import AppKit
import Foundation
import SwiftUI

/// A test hook, off unless `AGENTWORLD_DEBUG_CONTROL=<file>` is set: the app
/// reads one command per line from that file (then empties it), so scripts
/// can drive it and take window snapshots without Screen Recording access.
///
///     snapshot /tmp/shot.png     launch <profile name>     launcher
///     inspector on|off           folder <path>       type <text>
///     launch-many <name>,<name>…  layout grid|columns|rows|main
///     broadcast <text>           zoom <pane index>|off
///     hittest <x> <y> <file>     which view a click there lands on
///     settings                   open Settings; snapshot-key <png> shoots it
@MainActor
enum DebugControl {
    static func start(model: AppModel) {
        guard let path = ProcessInfo.processInfo.environment["AGENTWORLD_DEBUG_CONTROL"] else { return }
        FileManager.default.createFile(atPath: path, contents: Data())
        if ProcessInfo.processInfo.environment["AGENTWORLD_DEBUG_QUIET"] != nil {
            // Windows far off screen: they still draw, so snapshots work, and nobody sees them.
            Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { _ in
                for window in NSApp.windows where window.isVisible && window.frame.origin.x > -4000 {
                    window.setFrameOrigin(NSPoint(x: -9000, y: 200))
                }
            }
        }
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            Task { @MainActor in poll(path: path, model: model) }
        }
    }

    private static func poll(path: String, model: AppModel) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8), !text.isEmpty else { return }
        try? "".write(toFile: path, atomically: true, encoding: .utf8)
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            let argument = parts.count > 1 ? parts[1] : ""
            switch parts.first {
            case "snapshot": snapshot(to: argument)
            case "panel": if argument == "off" { model.leavePanel() } else { model.enterPanel() }
            case "commit": model.showsCommit = true
            case "render-stories":
                if let image = Stories.contactSheet().cgImage(factor: 4) {
                    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: argument))
                }
            case "map": model.openProjectMap()
            case "notes": model.openNotes(argument.isEmpty ? nil : argument)
            case "notes-graph":
                UserDefaults.standard.set(argument == "off" ? "note" : "graph", forKey: "notesMode")
                model.openNotes()
            case "notes-close": model.showsNotes = false
            case "panel-section":
                if let section = PanelNavigator.Section.allCases.first(where: {
                    $0.title.lowercased() == argument.lowercased() || (argument.lowercased() == "crew" && $0 == .crew)
                }) {
                    model.showsInspector = true
                    model.panel.section = section
                }
            case "preview":
                if argument == "off" {
                    model.showsPreview = false
                } else {
                    if !argument.isEmpty && argument != "on" { model.previewURL = argument }
                    model.showsPreview = true
                }
            case "map-select": model.mapFocus = argument
            case "island":
                // island expand | collapse | shot <png>: the menu bar icon's list.
                if argument == "expand" { MenuBarStatus.shared.setOpen(true) }
                else if argument == "collapse" { MenuBarStatus.shared.setOpen(false) }
                else if argument.hasPrefix("icon ") { MenuBarStatus.shared.snapshotIcon(to: String(argument.dropFirst(5))) }
                else if argument.hasPrefix("shot ") { MenuBarStatus.shared.snapshot(to: String(argument.dropFirst(5))) }
            case "map-close": model.showsMap = false
            case "map-camera": model.mapCamera = argument.split(separator: " ").compactMap { Double($0) }
            case "palette":
                model.paletteSeed = argument
                model.showsPalette = false
                DispatchQueue.main.async { model.showsPalette = true }
            case "grid":
                // grid <rows> <columns> <profile name>: what the grid picker does on a click.
                let words = argument.split(separator: " ", maxSplits: 2).map(String.init)
                if words.count == 3, let rows = Int(words[0]), let columns = Int(words[1]),
                   let profile = model.profiles.first(where: { $0.name == words[2] }) {
                    model.launchGrid(profile, rows: rows, columns: columns, in: model.selectedFolder)
                }
            case "resume": model.resume(in: model.selectedFolder)
            case "size":
                // size <width> <height>: resize the main window (points).
                let numbers = argument.split(separator: " ").compactMap { Double($0) }
                if numbers.count == 2, let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
                    var frame = window.frame
                    frame.origin.y += frame.height - numbers[1]
                    frame.size = NSSize(width: numbers[0], height: numbers[1])
                    window.setFrame(frame, display: true)
                }
            case "rename-tab": model.selectedTab?.customTitle = argument.isEmpty ? nil : argument
            case "render-meta":
                // render-meta <png>: the context meter of a stage card, drawn offscreen at the panel's width.
                let store = SessionStore()
                store.apply(TranscriptEvent(timestamp: Date(), kind: .context(SessionContext(model: "claude-sonnet-5-5", gitBranch: "main"))))
                store.apply(TranscriptEvent(timestamp: Date(), kind: .usage(messageId: "a", TokenUsage(input: 2, cacheRead: 28_897, cacheCreation: 34_528, output: 26))))
                store.apply(TranscriptEvent(timestamp: Date(), kind: .usage(messageId: "b", TokenUsage(input: 3, cacheRead: 60_000, cacheCreation: 2_000, output: 400))))
                let card = SessionMeta(store: store, isAgent: true, now: Date()).frame(width: 300, height: 30)
                    .padding(12).background(Palette.panel).environmentObject(model)
                let renderer = ImageRenderer(content: card)
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: argument))
                }
            case "render-usage":
                // render-usage <png>: the usage popover, drawn offscreen.
                if let usage = model.usage {
                    let renderer = ImageRenderer(content: UsagePopover(usage: usage).environmentObject(model))
                    renderer.scale = 2
                    if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: argument))
                    }
                }
            case "keys":
                // keys <text>: typed through the key router; {esc} {bs} {down} {up} {ret} {tab} for the rest.
                keys(argument, model: model)
            case "settings":
                // settings [tab]: general, terminal, clis, notifications, integrations, shortcuts
                if !argument.isEmpty { UserDefaults.standard.set(argument, forKey: "settingsTab") }
                model.openSettings()
            case "snapshot-key":
                // The key window (Settings, a sheet's window) instead of the main one.
                let main = NSApp.windows.first { $0.isVisible && $0.contentView != nil }
                if let window = NSApp.windows.last(where: { $0.isVisible && $0 !== main && $0.frame.width > 200 }) ?? NSApp.keyWindow, let view = window.contentView?.superview ?? window.contentView,
                   let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: argument))
                }
            case "snapshot-layers": snapshotLayers(to: argument)
            case "snapshot-window": snapshotWindow(to: argument)
            case "dump": dump(model: model, to: argument)
            case "windows":
                let list = NSApp.windows.map { "\($0.title) visible=\($0.isVisible) key=\($0.isKeyWindow) \(Int($0.frame.width))x\(Int($0.frame.height))" }
                let menu = (NSApp.mainMenu?.items.first?.submenu?.items ?? []).map { "menu: \($0.title) \($0.action.map(NSStringFromSelector) ?? "-")" }
                try? (list + menu).joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            case "hittest":
                // hittest <x> <y> <file>: which view a click at x, y (points from the top left) lands on.
                let words = argument.split(separator: " ").map(String.init)
                if words.count == 3, let x = Double(words[0]), let y = Double(words[1]),
                   let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                   let frame = window.contentView?.superview {
                    let point = NSPoint(x: x, y: frame.bounds.height - y)
                    let hit = frame.hitTest(point)
                    var chain: [String] = []
                    var view = hit
                    while let current = view, chain.count < 6 { chain.append(String(describing: type(of: current))); view = current.superview }
                    try? chain.joined(separator: " < ").write(toFile: words[2], atomically: true, encoding: .utf8)
                }
            case "act":
                // act <pane index> <status> [action text], e.g. `act 0 running Bash swift test`
                let words = argument.split(separator: " ", maxSplits: 2).map(String.init)
                if words.count >= 2, let index = Int(words[0]), model.allSessions.indices.contains(index),
                   let status = ActorStatus(rawValue: words[1]) ?? (words[1] == "waiting" ? .waitingForUser : nil) {
                    model.allSessions[index].forcedActivity = (status, words.count > 2 ? words[2] : nil)
                    model.allSessions[index].refresh(now: Date())
                }
            case "activate":
                if ProcessInfo.processInfo.environment["AGENTWORLD_DEBUG_QUIET"] == nil {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first?.makeKeyAndOrderFront(nil)
                }
            case "launcher": model.showsLauncher = true
            case "inspector": model.showsInspector = argument != "off"
            case "folder": model.select(folder: argument)
            case "launch":
                if let profile = model.profiles.first(where: { $0.name == argument }) { model.launch(profile, in: model.selectedFolder) }
            case "launch-many":
                let names = argument.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                model.launchTogether(names.compactMap { name in model.profiles.first { $0.name == name } }, in: model.selectedFolder)
            case "layout":
                if let layout = TileLayout(rawValue: argument) { model.selectedTab?.layout = layout }
            case "broadcast":
                if let tab = model.selectedTab { model.broadcast(argument, to: tab, submit: true) }
            case "zoom":
                let tab = model.selectedTab
                tab?.zoomedID = Int(argument).flatMap { tab?.sessions.indices.contains($0) == true ? tab?.sessions[$0].id : nil }
            case "render-card":
                // render-card <skill or agent name> <png>: the detail popover, drawn offscreen.
                let words = argument.split(separator: " ", maxSplits: 1).map(String.init)
                if words.count == 2 { renderCard(named: words[0], to: words[1], model: model) }
            case "press":
                // press down down return | esc | u… : fed to the key router like real presses.
                for name in argument.split(separator: " ").map(String.init) { press(name, model: model) }
            case "menus":
                // menus <file>: every menu item with its shortcut, to find clashes.
                func symbol(_ item: NSMenuItem) -> String {
                    guard !item.keyEquivalent.isEmpty else { return "" }
                    let m = item.keyEquivalentModifierMask
                    return (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "")
                        + (m.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
                }
                func dump(_ menu: NSMenu, _ path: String) -> [String] {
                    menu.items.flatMap { item -> [String] in
                        if item.isSeparatorItem { return [] }
                        var rows = [String(format: "%@ > %@  %@", path, item.title, symbol(item))]
                        if let sub = item.submenu { rows = dump(sub, path + " > " + item.title) }
                        return rows
                    }
                }
                try? dump(NSApp.mainMenu ?? NSMenu(), "").joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            case "menu":
                // menu <title>: press that menu item, as a click would.
                func find(_ menu: NSMenu?) -> NSMenuItem? {
                    for item in menu?.items ?? [] {
                        if item.title == argument { return item }
                        if let inner = find(item.submenu) { return inner }
                    }
                    return nil
                }
                if let item = find(NSApp.mainMenu), let menu = item.menu, let index = menu.items.firstIndex(of: item) { menu.performActionForItem(at: index) }
            case "resizes":
                // resizes <file>: how many times each terminal was resized so far (each one redraws a full-screen CLI).
                let lines = model.allSessions.map { "\($0.label): resizes=\($0.resizeCount)" }
                try? lines.joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            case "profiles":
                // profiles <file>: each launch profile, its CLI kind and whether it was found.
                let lines = model.profiles.map { "\($0.name): kind=\($0.provider.kind) exec=\(model.executable(for: $0) ?? "nil")" }
                try? lines.joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            case "keychord":
                // keychord <modifiers> <character> [keyCode]: e.g. `keychord cmd+shift d 2`, a real key press through the app.
                let words = argument.split(separator: " ").map(String.init)
                guard words.count >= 2 else { break }
                var flags: NSEvent.ModifierFlags = []
                for name in words[0].split(separator: "+") {
                    switch name { case "cmd": flags.insert(.command); case "shift": flags.insert(.shift); case "opt": flags.insert(.option); case "ctrl": flags.insert(.control); case "caps": flags.insert(.capsLock); default: break }
                }
                let window = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.contentView != nil }
                window?.makeKeyAndOrderFront(nil)
                // charactersIgnoringModifiers keeps Shift: "T" for ⇧⌘T (a letter pressed with ⇧ down is uppercase).
                let characters = flags.contains(.shift) ? words[1].uppercased() : words[1]
                if let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters,
                                               charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(words.count > 2 ? words[2] : "0") ?? 0) {
                    // The menu bar is asked directly, as AppKit does first with a real key press.
                    let handled = NSApp.mainMenu?.performKeyEquivalent(with: down) ?? false
                    FileHandle.standardError.write(Data("keychord \(argument): menu handled it = \(handled)\n".utf8))
                }
            case "cmd":
                // cmd <key>: a real ⌘-key press sent through the app, as the keyboard would
                // (menus and SwiftUI shortcuts, then the focused view).
                let window = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.contentView != nil }
                NSApp.activate(ignoringOtherApps: true)
                window?.makeKeyAndOrderFront(nil)
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window?.windowNumber ?? 0, context: nil, characters: argument,
                                                    charactersIgnoringModifiers: argument, isARepeat: false,
                                                    keyCode: argument.first.flatMap { Self.digitKeyCodes[$0] } ?? 0) {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            case "state":
                // state <file>: which tab is selected and which view has the keys.
                let tabs = model.tabs(in: model.selectedFolder)
                let line = "selected=\(tabs.firstIndex { $0.id == model.selectedTabID }.map { $0 + 1 } ?? 0)/\(tabs.count) "
                    + "panelProvider=\(model.panelProvider.id) "
                    + "inspector=\(model.showsInspector) panelFocused=\(model.panel.isFocused) searching=\(model.panel.searching) query=\(model.panel.query.replacingOccurrences(of: " ", with: "_")) detail=\(model.panel.openDetail ?? "none") editing=\(model.panel.editing) "
                    + "launcher=\(model.showsLauncher) responder=\(String(describing: NSApp.keyWindow?.firstResponder.map { type(of: $0) }))\n"
                try? line.write(toFile: argument, atomically: true, encoding: .utf8)
            case "palette-close": model.showsPalette = false
            case "diff":
                // diff <path>: open that changed file's diff (the first one when no path).
                let files = model.changes[model.selectedFolder]?.files ?? []
                if let change = files.first(where: { $0.path == argument || argument.isEmpty }) { model.openDiff(change, in: model.selectedFolder) }
            case "diff-close": model.openChange = nil
            case "mouse-mode":
                // mouse-mode <file>: what each open terminal's program asked for: .off, or it wants clicks and drags.
                let zoomed = model.selectedTab?.zoomedID != nil
                let lines = model.allSessions.map { "\($0.label): mouseMode=\($0.terminal.terminal.mouseMode) zoomed=\(zoomed)" }
                try? lines.joined(separator: "\n").write(toFile: argument, atomically: true, encoding: .utf8)
            case "drag-check":
                // drag-check <file>: whether a mouse drag in a terminal could move the window.
                let session = model.selectedTab?.sessions.first
                let line = "terminal.mouseDownCanMoveWindow=\(session?.terminal.mouseDownCanMoveWindow ?? false) "
                    + "window.isMovableByWindowBackground=\(session?.terminal.window?.isMovableByWindowBackground ?? false) "
                    + "window.isOpaque=\(session?.terminal.window?.isOpaque ?? true)\n"
                try? line.write(toFile: argument, atomically: true, encoding: .utf8)
            case "look":
                // look <glass 0…1> <clean|mono> [accent]: what the Appearance settings do.
                let words = argument.split(separator: " ").map(String.init)
                if let first = words.first, let glass = Double(first) { Preferences.shared.glass = glass }
                if words.count > 1 { Preferences.shared.cleanInterface = words[1] == "clean" }
                if words.count > 2, let accent = Accent(rawValue: words[2]) { Preferences.shared.accent = accent }
            case "diff-edit":
                // diff-edit: the Edit button; again: Save.   diff-type <text>: replace what is typed in the editor.
                NotificationCenter.default.post(name: .debugDiffEdit, object: nil)
            case "diff-type":
                NotificationCenter.default.post(name: .debugDiffEdit, object: argument.replacingOccurrences(of: "\\n", with: "\n"))
            case "isolate": UserDefaults.standard.set(argument != "off", forKey: AppModel.isolateKey)
            case "worktree-apply", "worktree-remove", "worktree-update":
                // worktree-apply|update|remove <name>: what the card's buttons do.
                if let state = model.worktrees[model.selectedFolder]?.first(where: { $0.worktree.name == argument }) {
                    switch parts.first {
                    case "worktree-apply": model.applyWorktree(state, in: model.selectedFolder)
                    case "worktree-update": model.updateWorktree(state, in: model.selectedFolder)
                    default: model.removeWorktree(state, in: model.selectedFolder)
                    }
                }
            case "discard-quiet":
                // discard-quiet: discard every change without asking (nothing to the Trash), as the toast would follow.
                if let work = model.changes[model.selectedFolder] {
                    let root = work.root
                    _ = GitChanges.discard(work.files, root: root, toTrash: false)
                    model.refreshChanges(model.selectedFolder)
                    model.offerUndo(root: root)
                }
            case "undo-last": model.undoLastDiscard()
            case "shortcuts": model.showsShortcuts = argument != "off"
            case "type":
                model.selectedTab?.sessions.first?.type(argument)
            default: break
            }
        }
    }

    static let digitKeyCodes: [Character: UInt16] = ["1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25]

    private static func press(_ name: String, model: AppModel) {
        let codes: [String: (UInt16, String)] = [
            "down": (125, ""), "up": (126, ""), "right": (124, ""), "left": (123, ""),
            "return": (36, "\r"), "esc": (53, "\u{1b}"), "tab": (48, "\t"),
        ]
        // "cmd+return": a modifier in front.
        var key = name
        var flags: NSEvent.ModifierFlags = []
        if key.hasPrefix("cmd+") { flags.insert(.command); key = String(key.dropFirst(4)) }
        let (code, characters) = codes[key] ?? (0, key)
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                           windowNumber: NSApp.windows.first?.windowNumber ?? 0, context: nil,
                                           characters: characters, charactersIgnoringModifiers: characters,
                                           isARepeat: false, keyCode: code) else { return }
        _ = model.route(event)
    }

    private static func renderCard(named name: String, to path: String, model: AppModel) {
        let config = model.config(.claude, in: model.selectedFolder)
        let item: KitItem? = config.skills.first { $0.name == name }.map(KitItem.skill)
            ?? config.agents.first { $0.name == name }.map(KitItem.agent)
        guard let item else { return }
        let card = KitDetailCard(item: item, session: model.selectedTab?.sessions.first, provider: .claude, use: {}, isPresented: .constant(true))
            .environmentObject(model)
            .preferredColorScheme(.dark)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    private static func keys(_ text: String, model: AppModel) {
        let named: [String: (UInt16, String)] = ["esc": (53, "\u{1b}"), "bs": (51, "\u{7f}"), "down": (125, "\u{F701}"),
                                                 "up": (126, "\u{F700}"), "ret": (36, "\r"), "tab": (48, "\t"),
                                                 "right": (124, "\u{F703}"), "left": (123, "\u{F702}"),
                                                 "ctab": (48, "\t"), "release": (0, "")]
        var tokens: [(UInt16, String)] = []
        var controlled = Set<Int>()
        var rest = Substring(text)
        while let first = rest.first {
            if first == "{", let close = rest.firstIndex(of: "}"), let key = named[String(rest[rest.index(after: rest.startIndex)..<close])] {
                let name = String(rest[rest.index(after: rest.startIndex)..<close])
                if name == "ctab" { controlled.insert(tokens.count) }
                if name == "release" { controlled.insert(-tokens.count - 1) }
                tokens.append(key)
                rest = rest[rest.index(after: close)...]
            } else {
                tokens.append((first == " " ? 49 : 0, String(first)))
                rest = rest.dropFirst()
            }
        }
        for (index, (code, characters)) in tokens.enumerated() {
            // {release}: letting go of ⌃ while the switcher is up.
            if controlled.contains(-index - 1) {
                if model.switcher?.holdingControl == true { model.commitSwitcher() }
                continue
            }
            let flags: NSEvent.ModifierFlags = controlled.contains(index) ? [.control] : []
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                               context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) else { continue }
            if model.routeSwitcher(event) { continue }
            _ = model.route(event)
        }
    }

    private static func snapshot(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// The window as the window server composites it (our own window needs
    /// no Screen Recording permission). Looked up at runtime: the call is
    /// deprecated and hidden from newer SDKs.
    private static func snapshotWindow(to path: String) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // .optionIncludingWindow = 1 << 3; .boundsIgnoreFraming = 1 << 0, .bestResolution = 1 << 3.
        guard let image = capture(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// Each pane's text and look, for checking terminals without pixels.
    private static func dump(model: AppModel, to path: String) {
        var out = "occlusion visible: \(NSApp.windows.first?.occlusionState.contains(.visible) ?? false) badge: \(NSApp.dockTile.badgeLabel ?? "none") active: \(NSApp.isActive)\n"
        for (index, session) in model.allSessions.enumerated() {
            let view = session.terminal
            let text = String(decoding: view.getTerminal().getBufferAsData(), as: UTF8.self)
                .split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(4).joined(separator: " ⏎ ")
            out += "[\(index)] \(session.label) frame=\(view.frame.size) bg=\(view.nativeBackgroundColor) layerBg=\(view.layer?.backgroundColor.map { "\($0)" } ?? "nil") window=\(view.window != nil)\n    \(text)\n"
        }
        try? out.write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// Renders the layer tree instead: catches layer backgrounds (which
    /// `cacheDisplay` skips) as the window really composites them.
    private static func snapshotLayers(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
              let view = window.contentView, let layer = view.layer else { return }
        let scale = window.backingScaleFactor
        let size = view.bounds.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.scaleBy(x: scale, y: scale)
        if !view.isFlipped {
            // Layers render top-down.
        }
        layer.render(in: context)
        guard let image = context.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
