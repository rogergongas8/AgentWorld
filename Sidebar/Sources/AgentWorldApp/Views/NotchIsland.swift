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
}

/// A small floating panel at the top-center of the screen, around the notch
/// (a pill where there is none). At rest: the character of the agent that
/// needs you most plus a count. Hovered: every session of every project,
/// with what it is doing; a click jumps to it.
@MainActor
final class NotchIsland {
    static let shared = NotchIsland()

    private let state = IslandState()
    private var panel: NSPanel?
    private var model: AppModel?
    private var bag = Set<AnyCancellable>()
    private var shrinkTask: Task<Void, Never>?

    func start(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        Preferences.shared.$showsIsland
            .receive(on: DispatchQueue.main)
            .sink { [weak self] shown in shown ? self?.show() : self?.hide() }
            .store(in: &bag)
        state.$expanded
            .removeDuplicates()
            .sink { [weak self] open in self?.resize(open: open) }
            .store(in: &bag)
        model.$tabs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.state.expanded else { return }
                self.resize(open: true)
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.reposition() }
            .store(in: &bag)
    }

    /// Test hook (DebugControl `island`).
    func setExpanded(_ open: Bool) { state.expanded = open }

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
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let host = NSHostingView(rootView: IslandView(geometry: Self.geometry(), state: state).environmentObject(model))
            host.layer?.backgroundColor = .clear
            panel.contentView = host
            self.panel = panel
        }
        resize(open: state.expanded)
        panel?.orderFrontRegardless()
    }

    private func hide() {
        panel?.orderOut(nil)
        state.expanded = false
    }

    private func reposition() { resize(open: state.expanded) }

    private func resize(open: Bool) {
        guard let panel, let model else { return }
        let geometry = Self.geometry()
        let rows = min(model.allSessions.count, IslandView.maxRows)
        let size = open ? geometry.openSize(rows: rows) : geometry.restSize
        shrinkTask?.cancel()
        let apply = { [weak self] in
            guard let self, let screen = geometry.screen else { return }
            let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                               width: size.width, height: size.height)
            if self.panel?.frame != frame { self.panel?.setFrame(frame, display: true) }
        }
        if open {
            apply()
        } else {
            // Let the content fold first, then shrink the panel so it never covers the menu bar.
            shrinkTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 260_000_000)
                if !Task.isCancelled { apply() }
            }
        }
    }

    // MARK: Geometry

    struct Geometry {
        var screen: NSScreen?
        var notchWidth: CGFloat
        var height: CGFloat
        var hasNotch: Bool

        var restSize: NSSize { NSSize(width: notchWidth + 2 * 74, height: height) }
        func openSize(rows: Int) -> NSSize {
            NSSize(width: max(400, notchWidth + 2 * 74), height: height + 14 + CGFloat(max(rows, 1)) * IslandView.rowHeight + 12)
        }
    }

    static func geometry() -> Geometry {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return Geometry(screen: nil, notchWidth: 150, height: 28, hasNotch: false) }
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return Geometry(screen: screen, notchWidth: screen.frame.width - left.width - right.width,
                            height: screen.safeAreaInsets.top, hasNotch: true)
        }
        return Geometry(screen: screen, notchWidth: 120, height: 28, hasNotch: false)
    }
}

// MARK: - View

struct IslandView: View {
    static let maxRows = 8
    static let rowHeight: CGFloat = 40

    let geometry: NotchIsland.Geometry
    @ObservedObject var state: IslandState
    @EnvironmentObject var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let sessions = ordered(model.allSessions)
            VStack(spacing: 0) {
                header(sessions)
                    .frame(height: geometry.height)
                if state.expanded {
                    list(sessions)
                        .transition(.opacity)
                }
            }
            .frame(width: state.expanded ? max(400, geometry.notchWidth + 148) : geometry.notchWidth + 148)
            .background(
                // At rest there is no shape at all: just the character beside the
                // notch, so it never looks like a bigger notch.
                UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18)
                    .fill(Color.black)
                    .opacity(state.expanded ? 1 : 0)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .onHover { inside in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { state.expanded = inside }
            }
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

    private func header(_ sessions: [TerminalSession]) -> some View {
        let lead = sessions.first
        let waiting = sessions.filter { $0.status.tone == .needsYou }.count
        let working = sessions.filter { $0.status.tone == .busy }.count
        return HStack(spacing: 0) {
            HStack {
                if let lead {
                    FaceView(figure: lead.provider.figure, scale: 2, busy: lead.status.tone == .busy,
                             sleeping: lead.status.tone == .idle)
                    if lead.status.tone == .idle { SleepZ() }
                } else {
                    Image(systemName: "person.2").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 74)
            Spacer(minLength: 0).frame(width: geometry.notchWidth)
            HStack(spacing: 5) {
                Spacer(minLength: 0)
                if waiting > 0 {
                    Circle().fill(Color.orange).frame(width: 7, height: 7)
                    Text("\(waiting)").foregroundStyle(.orange)
                } else if working > 0 {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                    Text("\(working)").foregroundStyle(.green)
                } else {
                    Text("\(sessions.count)").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .shadow(color: .black.opacity(0.6), radius: 2)
            .frame(width: 74)
        }
        .padding(.horizontal, 12)
    }

    private func list(_ sessions: [TerminalSession]) -> some View {
        VStack(spacing: 0) {
            if sessions.isEmpty {
                Text("No sessions open")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(height: Self.rowHeight)
            }
            ForEach(sessions.prefix(Self.maxRows)) { session in
                Button { open(session) } label: { row(session) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private func row(_ session: TerminalSession) -> some View {
        let tone = session.status.tone
        return HStack(spacing: 10) {
            FaceView(figure: session.provider.figure, scale: 2, busy: tone == .busy, sleeping: tone == .idle)
                .frame(width: 30)
                .overlay(alignment: .topTrailing) { if tone == .idle { SleepZ().offset(x: 10, y: -6) } }
            VStack(alignment: .leading, spacing: 1) {
                Text((session.folder as NSString).lastPathComponent)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(session.label)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(session.doing ?? session.status.text)
                .font(.system(size: 11))
                .foregroundStyle(color(tone))
                .lineLimit(1)
            Circle().fill(color(tone)).frame(width: 7, height: 7)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.rowHeight)
        .contentShape(Rectangle())
    }

    private func color(_ tone: TerminalSession.Status.Tone) -> Color {
        switch tone {
        case .needsYou: return .orange
        case .busy: return .green
        case .idle: return .gray
        case .ended: return .red.opacity(0.7)
        }
    }

    private func open(_ session: TerminalSession) {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeMain { window.makeKeyAndOrderFront(nil) }
        model.reveal(session)
        state.expanded = false
    }
}
