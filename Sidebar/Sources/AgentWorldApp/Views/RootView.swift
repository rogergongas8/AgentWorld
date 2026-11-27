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
        let base = (Int(preferences.glass * 20) * 2 + (preferences.cleanInterface ? 1 : 0)) * 8 + (Accent.allCases.firstIndex(of: preferences.accent) ?? 0)
        return base * 2 + (preferences.showsPixelAvatars ? 1 : 0)
    }

    /// Which sheet overlays are up, as one number, so occasional modals ease in smoothly.
    /// Command Palette (⌘K) and Switcher (⌃Tab) are intentionally excluded — keyboard-initiated
    /// 100×/day surfaces snap instantly with zero animation latency.
    private var overlayState: Int {
        let flags = [model.showsNewProject, model.openChange != nil, model.showsMap, model.showsNotes,
                     model.showsCommit, model.showsShortcuts, model.showsKit]
        return flags.enumerated().reduce(0) { $0 | ($1.element ? 1 << $1.offset : 0) }
    }

    var body: some View {
        HStack(spacing: 0) {
            if model.showsSidebar {
                LeftColumn()
                    .modifier(FolderDrop())
                    .frame(width: 244)
                    .background(Palette.panel)
                    .background { if Palette.glass > 0 { BlurBehindWindow(material: .sidebar) } }

                Rectangle().fill(Palette.border).frame(width: 1)
            }
            CodeArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.background)
        }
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
        .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.22), value: overlayState)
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
        if model.showsPalette {
            ZStack(alignment: .top) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { model.showsPalette = false }
                CommandPalette(isPresented: $model.showsPalette).padding(.top, 90)
            }
        }
        if model.showsKit {
            ZStack(alignment: .top) {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { model.showsKit = false }
                KitBrowser(isPresented: $model.showsKit).padding(.top, 60)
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
            window.backgroundColor = glass == 0 ? NSColor(rgb: RGB(hex: 0x0B0C10)) : .clear
        }
    }
}

/// Keyboard shortcuts that don't belong in a menu, as invisible buttons.
struct Shortcuts: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ZStack {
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
        ChromeButton(symbol: "sidebar.left", active: model.showsSidebar, help: "Show or hide workspaces (\(Keys.sidebar.label))") {
            // No animation: a changing width resizes every terminal at each frame, and a full-screen CLI redraws each time.
            model.showsSidebar.toggle()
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
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? Palette.cream : hovering ? Palette.cream : Palette.muted)
                .frame(width: 28, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(active ? Palette.selected : hovering ? Palette.hover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressStyle(scale: 0.95))
        .onHover { hovering = $0 }
        .animation(StudioMotion.fast, value: hovering)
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
        HStack(spacing: 6) {
            if busy > 0 {
                HStack(spacing: 5) {
                    Circle().fill(Palette.live).frame(width: 6, height: 6)
                    Text(compact ? "\(busy)" : "\(busy) active")
                        .fixedSize()
                }
                .foregroundStyle(Palette.live)
                .padding(.horizontal, compact ? 7 : 8)
                .frame(height: 22)
                .background(Capsule().fill(Palette.live.opacity(0.12)))
            }
            if waiting > 0 {
                HStack(spacing: 5) {
                    Circle().fill(Palette.warning).frame(width: 6, height: 6)
                    Text(compact ? "\(waiting)" : "\(waiting) input")
                        .fixedSize()
                }
                .foregroundStyle(Palette.warning)
                .padding(.horizontal, compact ? 7 : 8)
                .frame(height: 22)
                .background(Capsule().fill(Palette.warning.opacity(0.14)))
            }
            if busy == 0, waiting == 0 {
                Text(sessions.isEmpty ? "idle" : "\(sessions.count) open")
                    .fixedSize()
                    .foregroundStyle(Palette.faint)
            }
        }
        .font(.mono(11, .medium))
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .frame(minWidth: compact ? 52 : 76, alignment: .trailing)
        .help("\(busy) working · \(waiting) waiting for you · \(sessions.count) open")
    }
}
