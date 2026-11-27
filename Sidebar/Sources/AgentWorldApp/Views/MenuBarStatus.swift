import AgentWorldArt
import AppKit
import Combine
import SwiftUI

/// An icon in the menu bar, top right, that says how the agents are doing: the
/// character of the one that needs you most and a count. A click opens the list
/// of every session of every project; picking one jumps to it. It leaves the
/// notch and the menu bar as they are.
@MainActor
final class MenuBarStatus: NSObject {
    static let shared = MenuBarStatus()

    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var model: AppModel?
    private var bag = Set<AnyCancellable>()
    private var timer: Timer?

    func start(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        popover.behavior = .transient
        popover.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView: StatusList { [weak self] in self?.popover.performClose(nil) }.environmentObject(model))
        // The popover follows the list's height as sessions come and go.
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        Preferences.shared.$showsIsland
            .receive(on: DispatchQueue.main)
            .sink { [weak self] shown in shown ? self?.show() : self?.hide() }
            .store(in: &bag)
    }

    /// Test hooks (DebugControl `island`).
    func setOpen(_ open: Bool) {
        guard let button = item?.button else { return }
        if open, !popover.isShown { popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY) }
        if !open { popover.performClose(nil) }
    }

    /// The icon itself (what the menu bar draws), for DebugControl `island icon <png>`.
    func snapshotIcon(to path: String) {
        guard let button = item?.button, let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) else { return }
        button.cacheDisplay(in: button.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func snapshot(to path: String) {
        guard let view = popover.contentViewController?.view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    // MARK: Status item

    private func show() {
        if item == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.target = self
            item.button?.action = #selector(toggle)
            item.button?.imagePosition = .imageLeft
            item.autosaveName = "AgentWorldStatus"
            self.item = item
        }
        refresh()
        timer?.invalidate()
        // Twice a second: the character moves while an agent works.
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func hide() {
        timer?.invalidate()
        timer = nil
        popover.performClose(nil)
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    @objc private func toggle() {
        guard let button = item?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func refresh() {
        guard let button = item?.button, let model else { return }
        let sessions = Self.ordered(model.allSessions)
        let waiting = sessions.filter { $0.status.tone == .needsYou }.count
        let working = sessions.filter { $0.status.tone == .busy }.count
        guard let lead = sessions.first else {
            let image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "AgentWorld")
            image?.isTemplate = true
            button.image = image
            button.attributedTitle = NSAttributedString(string: "")
            button.toolTip = "AgentWorld: no sessions open"
            return
        }
        let tone = lead.status.tone
        if Palette.showsPixelAvatars {
            button.image = Self.faceImage(lead.provider.figure, busy: tone == .busy, sleeping: tone == .idle,
                                          t: Date().timeIntervalSinceReferenceDate, seed: lead.label.count)
        } else {
            let image = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: "AgentWorld")
            image?.isTemplate = true
            button.image = image
        }
        let (text, color): (String, NSColor) = waiting > 0 ? ("\(waiting)", NSColor(rgb: Theme.warning))
            : working > 0 ? ("\(working)", NSColor(rgb: Theme.live))
            : ("\(sessions.count)", .secondaryLabelColor)
        button.attributedTitle = NSAttributedString(string: " " + text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: color])
        button.toolTip = "\(sessions.count) open · \(working) working · \(waiting) waiting for you"
    }

    /// The ones that need you first, then the busy ones, then the rest.
    static func ordered(_ sessions: [TerminalSession]) -> [TerminalSession] {
        func rank(_ s: TerminalSession) -> Int {
            switch s.status.tone {
            case .needsYou: 0
            case .busy: 1
            case .idle: 2
            case .ended: 3
            }
        }
        return sessions.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    private static func faceImage(_ figure: CharacterFigure, busy: Bool, sleeping: Bool, t: TimeInterval, seed: Int) -> NSImage? {
        let pose = busy ? Animator.pose(status: .running, elapsed: 1, t: t, seed: seed, recentError: false)
            : Animator.pose(status: .idle, elapsed: sleeping ? Animator.sleepAfter + 1 : 0, t: t, seed: seed, recentError: false)
        guard let image = Face.render(figure, pose: pose).cgImage(factor: 4) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: 20, height: 12))
    }
}

// MARK: - The list

struct StatusList: View {
    static let rowHeight: CGFloat = 46
    static let maxRows = 8

    @EnvironmentObject private var model: AppModel
    var close: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let sessions = MenuBarStatus.ordered(model.allSessions)
            VStack(spacing: 0) {
                summary(sessions)
                Rectangle().fill(Palette.border).frame(height: 1)
                if sessions.isEmpty {
                    Button { open(nil) } label: {
                        HStack(spacing: 8) {
                            Text("No sessions open").foregroundStyle(Palette.muted)
                            Text("Open AgentWorld").foregroundStyle(Palette.accent)
                        }
                        .font(.mono(11.5))
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(sessions) { session in StatusRow(session: session) { open(session) } }
                        }
                        .padding(6)
                    }
                    .frame(height: CGFloat(min(sessions.count, Self.maxRows)) * (Self.rowHeight + 2) + 12)
                }
            }
            .frame(width: 400)
            .background(Palette.panel)
        }
    }

    private func summary(_ sessions: [TerminalSession]) -> some View {
        let waiting = sessions.filter { $0.status.tone == .needsYou }.count
        let working = sessions.filter { $0.status.tone == .busy }.count
        return HStack(spacing: 10) {
            Text("AGENTS").font(.mono(10.5, .semibold)).tracking(1.2).foregroundStyle(Palette.muted)
            Spacer()
            if working > 0 { Label("\(working) working", systemImage: "circle.fill").foregroundStyle(Palette.live) }
            if waiting > 0 { Label("\(waiting) need you", systemImage: "circle.lefthalf.filled").foregroundStyle(Palette.warning) }
            if working == 0, waiting == 0 { Text("\(sessions.count) open").foregroundStyle(Palette.faint) }
        }
        .labelStyle(.titleAndIcon)
        .font(.mono(11))
        .imageScale(.small)
        .padding(.horizontal, 14)
        .frame(height: 34)
    }

    private func open(_ session: TerminalSession?) {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeMain { window.makeKeyAndOrderFront(nil) }
        if let session { model.reveal(session) }
        close()
    }
}

private struct StatusRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let tone = session.status.tone
        Button(action: action) {
            HStack(spacing: 10) {
                ProviderMark(provider: session.provider, size: 22, busy: tone == .busy, sleeping: tone == .idle, framed: !Palette.showsPixelAvatars)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.workspaceName(session.folder)).font(.mono(12, .semibold)).foregroundStyle(Palette.cream).lineLimit(1)
                    Text(session.worktree.map { "\(session.label) · \($0.name)" } ?? session.label)
                        .font(.mono(10.5)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                Text(session.doing ?? session.status.text)
                    .font(.mono(11))
                    .foregroundStyle(tone == .idle ? Palette.faint : tone.color)
                    .lineLimit(1)
                Circle().fill(tone.color).frame(width: 7, height: 7)
            }
            .padding(.horizontal, 10)
            .frame(height: StatusList.rowHeight)
            .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Palette.hover : Palette.raised.opacity(0.5)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Jump to this terminal")
    }
}
