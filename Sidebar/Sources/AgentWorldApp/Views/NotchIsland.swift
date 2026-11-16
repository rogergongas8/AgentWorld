import AgentWorldArt
import AppKit
import Combine
import SwiftUI

/// A panel that may sit over the menu bar: AppKit otherwise pushes it below.
final class IslandPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Little z's drifting up from a sleeping agent.
struct SleepZ: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.2)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let phase = (t * 0.45 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Text("z")
                        .font(.system(size: 6 + 5 * phase, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.75 * (1 - phase)))
                        .offset(x: 4 + 9 * phase, y: -2 - 14 * phase)
                }
            }
            .frame(width: 22, height: 22)
        }
    }
}

/// What the island shows and whether it is open. Shared by the panel and the view.
@MainActor
final class IslandState: ObservableObject {
    @Published var expanded = false
    @Published var geometry = NotchIsland.geometry()
}

/// A small floating panel at the top-center of the screen that grows out of
/// the notch (a pill where there is none). At rest: the character of the
/// agent that needs you most on one side of the notch and a count on the
/// other. Hovered: every session of every project, with what it is doing; a
/// click jumps to it.
///
/// The panel never changes size and lets every click through while closed, so
/// the menu bar under it keeps working; the mouse is followed by position
/// rather than by hover events, which a window that resizes under the pointer
/// reports unreliably.
@MainActor
final class NotchIsland {
    static let shared = NotchIsland()

    private let state = IslandState()
    private var panel: NSPanel?
    private var model: AppModel?
    private var bag = Set<AnyCancellable>()
    private var mouseTimer: Timer?
    /// Consecutive ticks the pointer has spent inside (positive) or outside (negative) the island.
    private var dwell = 0
    /// Held open by the test hook, whatever the pointer does.
    private var pinned = false
    private var simulatedMouse: NSPoint?

    func start(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        Preferences.shared.$showsIsland
            .receive(on: DispatchQueue.main)
            .sink { [weak self] shown in shown ? self?.show() : self?.hide() }
            .store(in: &bag)
        state.$expanded
            .removeDuplicates()
            .sink { [weak self] open in self?.panel?.ignoresMouseEvents = !open }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.reposition() }
            .store(in: &bag)
    }

    /// Test hook (DebugControl `island expand|collapse`).
    func setExpanded(_ open: Bool) {
        pinned = open
        state.expanded = open
    }

    /// Test hook (DebugControl `island mouse <dx> <dy>` | `island mouse off`): pretend the pointer
    /// is `dx` points right of the notch's center and `dy` below the top of the screen, until turned off.
    func simulateMouse(dx: CGFloat, dy: CGFloat) {
        guard let screen = state.geometry.screen else { return }
        pinned = false
        simulatedMouse = NSPoint(x: screen.frame.midX + dx, y: screen.frame.maxY - dy)
    }

    func stopSimulatingMouse() { simulatedMouse = nil }

    func snapshot(to path: String) {
        guard let view = panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    // MARK: Panel

    private func show() {
        guard let model else { return }
        if panel == nil {
            let panel = IslandPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .popUpMenu
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let host = NSHostingView(rootView: IslandView(state: state) { [weak self] in self?.setExpanded(false) }.environmentObject(model))
            host.layer?.backgroundColor = .clear
            panel.contentView = host
            self.panel = panel
        }
        reposition()
        panel?.orderFrontRegardless()
        mouseTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let point = self.simulatedMouse { self.track(mouse: point, buttonsDown: false) }
                else { self.track(mouse: NSEvent.mouseLocation, buttonsDown: NSEvent.pressedMouseButtons != 0) }
            }
        }
        timer.tolerance = 0.04
        RunLoop.main.add(timer, forMode: .common)
        mouseTimer = timer
    }

    private func hide() {
        mouseTimer?.invalidate()
        mouseTimer = nil
        panel?.orderOut(nil)
        pinned = false
        state.expanded = false
    }

    /// The panel is always as large as the island can get: only its drawing grows.
    private func reposition() {
        var geometry = Self.geometry()
        geometry.wing = Geometry.wing(faces: model?.allSessions.count ?? 0)
        state.geometry = geometry
        guard let panel, let screen = geometry.screen else { return }
        // Sized for the fullest island, so it never has to change.
        geometry.wing = Geometry.wing(faces: Geometry.maxFaces)
        let size = NSSize(width: geometry.openWidth + 24, height: geometry.openHeight(rows: IslandView.maxRows, overflow: true) + 24)
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    // MARK: Pointer

    /// Opens after the pointer rests on the notch for a moment, closes once it has left the open island.
    private func track(mouse: NSPoint, buttonsDown: Bool) {
        guard panel?.isVisible == true, !pinned, let model else { return }
        let count = model.allSessions.count
        // One more agent, one more face in the notch.
        let wing = Geometry.wing(faces: count)
        if state.geometry.wing != wing { state.geometry.wing = wing }
        let geometry = state.geometry
        guard let screen = geometry.screen else { return }
        let size = state.expanded
            ? NSSize(width: geometry.openWidth + 16, height: geometry.openHeight(rows: min(count, IslandView.maxRows), overflow: count > IslandView.maxRows) + 8)
            : NSSize(width: geometry.restWidth, height: geometry.height)
        // Two points taller than the screen: the pointer pushed against the top edge still counts.
        let zone = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height + 2)
        if zone.contains(mouse) {
            dwell = max(dwell, 0) + 1
            // Not while dragging something across the top of the screen.
            if !state.expanded, dwell >= 2, !buttonsDown { state.expanded = true }
        } else {
            dwell = min(dwell, 0) - 1
            if state.expanded, dwell <= -3 { state.expanded = false }
        }
    }

    // MARK: Geometry

    struct Geometry {
        var screen: NSScreen?
        var notchWidth: CGFloat
        var height: CGFloat
        var hasNotch: Bool

        /// How far the black grows past each side of the notch: room for the
        /// characters on the left and, as wide, the count on the right.
        var wing: CGFloat = Geometry.wing(faces: 1)

        /// The little outward curve where the island meets the top of the screen, like the notch's own.
        static let flare: CGFloat = 6
        static let maxFaces = 4
        /// Nobody open: nothing beside the notch.
        static func wing(faces: Int) -> CGFloat { faces == 0 ? 0 : 14 + CGFloat(min(faces, maxFaces)) * 26 }

        var restWidth: CGFloat { notchWidth + 2 * wing + 2 * Self.flare }
        var openWidth: CGFloat { max(420, restWidth + 40) }
        func openHeight(rows: Int, overflow: Bool) -> CGFloat {
            height + 6 + CGFloat(max(rows, 1)) * IslandView.rowHeight + (overflow ? IslandView.footerHeight : 0) + 10
        }
    }

    static func geometry() -> Geometry {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return Geometry(screen: nil, notchWidth: 0, height: 24, hasNotch: false) }
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return Geometry(screen: screen, notchWidth: screen.frame.width - left.width - right.width,
                            height: screen.safeAreaInsets.top, hasNotch: true)
        }
        // No notch: a pill as tall as the menu bar.
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        return Geometry(screen: screen, notchWidth: 0, height: menuBar > 0 ? menuBar : 24, hasNotch: false)
    }
}

// MARK: - View

/// The notch's outline: flush with the top of the screen, curving outwards where it
/// meets it and rounded at the bottom.
struct NotchShape: Shape {
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(radius, rect.height - flare, (rect.width - 2 * flare) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + flare, y: rect.minY + flare), control: CGPoint(x: rect.minX + flare, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + flare, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + flare + radius, y: rect.maxY), control: CGPoint(x: rect.minX + flare, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - flare - radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - flare, y: rect.maxY - radius), control: CGPoint(x: rect.maxX - flare, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - flare, y: rect.minY + flare))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - flare, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

struct IslandView: View {
    nonisolated static let maxRows = 8
    nonisolated static let rowHeight: CGFloat = 40
    nonisolated static let footerHeight: CGFloat = 22

    @ObservedObject var state: IslandState
    var close: () -> Void
    @EnvironmentObject var model: AppModel
    @State private var hoveredRow: TerminalSession.ID?

    private var geometry: NotchIsland.Geometry { state.geometry }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let sessions = ordered(model.allSessions)
            let open = state.expanded
            // One black shape that hangs from the top of the screen around the notch, so it
            // reads as the notch itself: a little wider at rest, to hold the characters, and
            // growing downwards into the list when the pointer is on it.
            let shape = NotchShape(flare: NotchIsland.Geometry.flare, radius: open ? 20 : 10)
            VStack(spacing: 0) {
                header(sessions)
                    .frame(width: geometry.restWidth, height: geometry.height)
                if open {
                    list(sessions)
                        .padding(.horizontal, NotchIsland.Geometry.flare)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .frame(width: open ? geometry.openWidth : geometry.restWidth)
            .background(Color.black)
            .clipShape(shape)
            .shadow(color: .black.opacity(open ? 0.45 : 0), radius: 10, y: 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: open)
            .animation(.spring(response: 0.34, dampingFraction: 0.82), value: geometry.wing)
        }
    }

    /// The ones that need you first, then the busy ones, then the rest.
    private func ordered(_ sessions: [TerminalSession]) -> [TerminalSession] {
        func rank(_ s: TerminalSession) -> Int {
            switch s.status.tone {
            case .needsYou: return 0
            case .busy: return 1
            case .idle: return 2
            case .ended: return 3
            }
        }
        return sessions.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// Every agent's character, in its own colors, to the left of the notch (the one that
    /// needs you nearest to it); what they are up to, as a count, to the right.
    private func header(_ sessions: [TerminalSession]) -> some View {
        let waiting = sessions.filter { $0.status.tone == .needsYou }.count
        let working = sessions.filter { $0.status.tone == .busy }.count
        let faces = Array(sessions.prefix(NotchIsland.Geometry.maxFaces).reversed())
        return HStack(spacing: 0) {
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                ForEach(faces) { session in
                    let tone = session.status.tone
                    FaceView(figure: session.provider.figure, scale: 2, busy: tone == .busy, sleeping: tone == .idle,
                             seed: session.label.count)
                        .opacity(tone == .idle || tone == .ended ? 0.75 : 1)
                }
            }
            .padding(.trailing, 8)
            .frame(width: geometry.wing)
            Spacer(minLength: 0).frame(width: geometry.notchWidth)
            HStack(spacing: 5) {
                if waiting > 0 {
                    Circle().fill(Palette.warning).frame(width: 7, height: 7)
                    Text("\(waiting)").foregroundStyle(Palette.warning)
                } else if working > 0 {
                    Circle().fill(Palette.live).frame(width: 7, height: 7)
                    Text("\(working)").foregroundStyle(Palette.live)
                } else if !sessions.isEmpty {
                    Text("\(sessions.count)").foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
            }
            .font(.mono(12, .semibold))
            .padding(.leading, 9)
            .frame(width: geometry.wing)
        }
    }

    private func list(_ sessions: [TerminalSession]) -> some View {
        VStack(spacing: 0) {
            if sessions.isEmpty {
                Button { activate(); close() } label: {
                    HStack(spacing: 8) {
                        Text("No sessions open").foregroundStyle(.white.opacity(0.55))
                        Text("Open AgentWorld").foregroundStyle(Palette.claude)
                    }
                    .font(.mono(11.5))
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ForEach(sessions.prefix(Self.maxRows)) { session in
                Button { open(session) } label: { row(session) }
                    .buttonStyle(.plain)
            }
            if sessions.count > Self.maxRows {
                Text("+\(sessions.count - Self.maxRows) more in AgentWorld")
                    .font(.mono(10.5))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(height: Self.footerHeight)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private func row(_ session: TerminalSession) -> some View {
        let tone = session.status.tone
        return HStack(spacing: 6) {
            // The z's get their own room beside the face, never over the name.
            FaceView(figure: session.provider.figure, scale: 2, busy: tone == .busy, sleeping: tone == .idle)
                .frame(width: 44, alignment: .leading)
                .overlay(alignment: .topLeading) { if tone == .idle { SleepZ().offset(x: 12, y: -10) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.workspaceName(session.folder))
                    .font(.mono(12, .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(session.label)
                    .font(.mono(10.5))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 10)
            Text(session.doing ?? session.status.text)
                .font(.mono(11))
                .foregroundStyle(tone == .idle ? Color.white.opacity(0.45) : tone.color)
                .lineLimit(1)
                .truncationMode(.tail)
            Circle().fill(tone.color).frame(width: 7, height: 7)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(hoveredRow == session.id ? 0.1 : 0)))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hoveredRow = session.id } else if hoveredRow == session.id { hoveredRow = nil }
        }
    }

    private func activate() {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeMain { window.makeKeyAndOrderFront(nil) }
    }

    private func open(_ session: TerminalSession) {
        activate()
        model.reveal(session)
        close()
    }
}
