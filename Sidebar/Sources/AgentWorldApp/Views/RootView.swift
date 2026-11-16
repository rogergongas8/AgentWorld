import AgentWorldArt
import AgentWorldKit
import AppKit
import SwiftUI
import TerminalUI

/// The window: a top bar, the workspaces column, and the terminals.
struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var preferences = Preferences.shared

    /// Changes when the look does, so every view picks up the new colors and fonts.
    private var lookID: Int {
        (Int(preferences.glass * 20) * 2 + (preferences.cleanInterface ? 1 : 0)) * 8 + (Accent.allCases.firstIndex(of: preferences.accent) ?? 0)
    }

    /// Which sheets and overlays are up, as one number, so they ease in and out together.
    private var overlayState: Int {
        let flags = [model.showsNewProject, model.openChange != nil, model.switcher != nil, model.showsMap, model.showsNotes,
                     model.showsCommit, model.showsShortcuts, model.showsPalette, model.showsKit]
        return flags.enumerated().reduce(0) { $0 | ($1.element ? 1 << $1.offset : 0) }
    }

    var body: some View {
        HStack(spacing: 0) {
            if model.showsSidebar {
                LeftColumn()
                    .modifier(FolderDrop())
                    .frame(width: 250)
                    .background(Palette.panel)
                    .background { if Palette.glass > 0 { BlurBehindWindow(material: .sidebar) } }
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Rectangle().fill(Palette.border).frame(width: 1)
            }
            CodeArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background)
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: model.showsSidebar)
        .id(lookID)
        .background(Palette.background)
        .background { if preferences.glass > 0 { BlurBehindWindow().ignoresSafeArea() } }
        .background { WindowGlass(glass: preferences.glass) }
        .overlay(alignment: .top) {
            // The edge of the glass catching light along the top of the window.
            if preferences.glass > 0 {
                LinearGradient(colors: [.clear, .white.opacity(0.22 * preferences.glass), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { UndoToast().padding(.bottom, 64) }
        .overlay { overlays }
        .animation(.spring(response: 0.3, dampingFraction: 0.88), value: overlayState)
        .background { Shortcuts() }
        .background { TrafficLightAligner() }
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder private var overlays: some View {
        if model.showsNewProject {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { model.showsNewProject = false }
                NewProjectSheet(isPresented: $model.showsNewProject)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
        if let open = model.openChange {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { model.openChange = nil }
                DiffSheet(open: open)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
        if let state = model.switcher {
            ZStack {
                Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { model.switcher = nil }
                SwitcherView(state: state)
            }
        }
        if model.showsMap {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { model.showsMap = false }
                GeometryReader { geometry in
                    ProjectMapView()
                        .frame(width: geometry.size.width - 60, height: geometry.size.height - 70)
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2 + 10)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
        if model.showsNotes {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { model.showsNotes = false }
                GeometryReader { geometry in
                    NotesView()
                        .frame(width: geometry.size.width - 60, height: geometry.size.height - 70)
                        .position(x: geometry.size.width / 2, y: geometry.size.height / 2 + 10)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
        if model.showsCommit {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { model.showsCommit = false }
                CommitSheet(isPresented: $model.showsCommit)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
        if model.showsShortcuts {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { model.showsShortcuts = false }
                ShortcutsSheet(isPresented: $model.showsShortcuts)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
        if model.showsPalette || model.showsKit {
            ZStack(alignment: .top) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture {
                        model.showsPalette = false
                        model.showsKit = false
                    }
                if model.showsPalette {
                    CommandPalette(isPresented: $model.showsPalette).padding(.top, 90)
                } else {
                    KitBrowser(isPresented: $model.showsKit).padding(.top, 60)
                }
            }
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        }
    }
}

/// The desktop behind the window, blurred: what shows through when the surfaces are glass.
struct BlurBehindWindow: NSViewRepresentable {
    /// `.hudWindow` is the dark body of the window; `.sidebar` is a lighter, livelier glass for the side columns.
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Makes the window itself see-through (or solid again) with the glass setting.
struct WindowGlass: NSViewRepresentable {
    let glass: Double

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let glass = glass
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            window.isOpaque = glass == 0
            window.backgroundColor = glass == 0 ? NSColor(rgb: RGB(hex: 0x0D1014)) : .clear
        }
    }
}

/// Keyboard shortcuts that don't belong in a menu, as invisible buttons.
struct Shortcuts: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
            shortcut("k") { model.showsPalette.toggle(); model.showsKit = false }
            shortcut("k", [.command, .shift]) { model.showsKit.toggle(); model.showsPalette = false }
            shortcut("z", [.command, .shift]) {
                guard let tab = model.selectedTab, let session = model.focusedSession ?? tab.sessions.first, tab.sessions.count > 1 else { return }
                tab.zoomedID = tab.zoomedID == session.id ? nil : session.id
                DispatchQueue.main.async { session.focus() }
            }
            shortcut("d") {
                guard let tab = model.selectedTab, !model.showsLauncher else { return }
                let profile = (model.focusedSession ?? tab.sessions.last)?.profile
                if let profile { model.addPane(profile, to: tab) }
            }
            // A plain terminal beside whatever is open (⌘D opens another of the same).
            shortcut("d", [.command, .shift]) {
                guard let tab = model.selectedTab, !model.showsLauncher,
                      let shell = model.profiles.first(where: { $0.provider.kind == .terminal && model.executable(for: $0) != nil }) else { return }
                model.addPane(shell, to: tab)
            }
            // ⌘1…9: tabs, like a browser. ⌥⌘1…9: panes in this tab.
            ForEach(1..<10) { index in
                shortcut(KeyEquivalent(Character("\(index)"))) { model.selectTab(number: index) }
                shortcut(KeyEquivalent(Character("\(index)")), [.command, .option]) {
                    let sessions = model.selectedTab.map(\.sessions) ?? []
                    if sessions.indices.contains(index - 1) { model.reveal(sessions[index - 1]) }
                }
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
    }

    private func shortcut(_ key: KeyEquivalent, _ modifiers: EventModifiers = .command, action: @escaping () -> Void) -> some View {
        Button("", action: action).keyboardShortcut(key, modifiers: modifiers)
    }
}

/// Shows or hides the workspaces column (⌃⌘S).
struct SidebarToggle: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ChromeButton(symbol: "sidebar.left", active: model.showsSidebar, help: "Show or hide workspaces (⌃⌘S)") {
            withAnimation(.easeOut(duration: 0.18)) { model.showsSidebar.toggle() }
        }
    }
}

/// A plain icon button for the window chrome, with a hover state.
struct ChromeButton: View {
    let symbol: String
    var active = false
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(active || hovering ? Palette.cream : Palette.muted)
                .frame(width: 28, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Palette.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// Empty chrome that moves the window, and zooms it on a double-click, the
/// way a title bar does.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct RunningSummary: View {
    @EnvironmentObject private var model: AppModel
    /// A narrow window: numbers and dots only, in a smaller slot, so the tabs keep their names.
    var compact = false

    var body: some View {
        let sessions = model.allSessions
        let busy = sessions.filter { $0.status.tone == .busy }.count
        let waiting = sessions.filter { $0.status.tone == .needsYou }.count
        HStack(spacing: 10) {
            if busy > 0 { Label(compact ? "\(busy)" : "\(busy) working", systemImage: "circle.fill").foregroundStyle(Palette.live) }
            if waiting > 0 { Label(compact ? "\(waiting)" : "\(waiting) need you", systemImage: "circle.lefthalf.filled").foregroundStyle(Palette.warning) }
            if busy == 0, waiting == 0 {
                Text(sessions.isEmpty ? (compact ? "idle" : "nothing running") : "\(sessions.count) open").foregroundStyle(Palette.faint)
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.mono(11))
        .imageScale(.small)
        .lineLimit(1)
        // A fixed slot: "1 open" → "1 working" → "1 need you" would otherwise
        // shove every title-bar control beside it each time a status changes.
        .frame(width: compact ? 64 : 180, alignment: .trailing)
        .help("\(busy) working · \(waiting) waiting for you · \(sessions.count) open")
    }
}
