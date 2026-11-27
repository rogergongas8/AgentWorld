import AgentWorldArt
import AgentWorldKit
import SwiftUI

/// A tab's terminals: a slim toolbar (layout, add a pane, send to all) over
/// up to six panes, each with a title bar you can zoom or close from.
struct TileGrid: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var tab: TerminalTab
    @ObservedObject private var preferences = Preferences.shared

    var body: some View {
        VStack(spacing: 0) {
            panes
                .background(Palette.border)
            if tab.sessions.count > 1 {
                Rectangle().fill(Palette.border).frame(height: 1)
                BroadcastBar(tab: tab)
            }
        }
    }

    @ViewBuilder private var panes: some View {
        let sessions = tab.sessions
        if let zoomed = sessions.first(where: { $0.id == tab.zoomedID }) {
            TilePane(tab: tab, session: zoomed, showsHeader: sessions.count > 1)
        } else if sessions.count == 1, let only = sessions.first {
            // A lone terminal gets its little theater beside it, room permitting.
            GeometryReader { geometry in
                HStack(spacing: 1) {
                    TilePane(tab: tab, session: only, showsHeader: false)
                    if preferences.showsStories, geometry.size.width > 900 {
                        StoryStage(session: only)
                            .frame(width: CGFloat(Stories.width * 4) + 24)
                            .overlay(alignment: .topTrailing) {
                                PaneButton(symbol: "xmark", help: "Hide the stories (Settings › General brings them back)") {
                                    preferences.showsStories = false
                                }
                                .padding(6)
                            }
                            .transition(.move(edge: .trailing))
                    }
                }
            }
        } else if tab.layout == .main {
            let lead = model.focusedSession.flatMap { focused in sessions.first { $0.id == focused.id } } ?? sessions[0]
            let rest = sessions.filter { $0.id != lead.id }
            GeometryReader { geometry in
                HStack(spacing: 1) {
                    TilePane(tab: tab, session: lead, showsHeader: true)
                        .frame(width: geometry.size.width * 0.62)
                    VStack(spacing: 1) {
                        ForEach(rest) { session in TilePane(tab: tab, session: session, showsHeader: true) }
                    }
                }
            }
        } else {
            VStack(spacing: 1) {
                ForEach(Array(tab.layout.rows(for: sessions.count, columns: tab.gridColumns).enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 1) {
                        ForEach(row, id: \.self) { index in
                            TilePane(tab: tab, session: sessions[index], showsHeader: true)
                        }
                    }
                }
            }
        }
    }
}

/// The composer under the panes: one prompt, typed into every one of them.
struct BroadcastBar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var tab: TerminalTab
    @State private var message = ""
    @State private var submit = true
    @FocusState private var typing: Bool

    var body: some View {
        let running = tab.sessions.filter { $0.health == .running }
        let canSend = !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !running.isEmpty
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(running.prefix(AppModel.maxPanes)) { session in
                    ProviderMark(provider: session.provider, size: 15, busy: session.status.tone == .busy, seed: session.label.count)
                }
            }
            .padding(.leading, 2)
            TextField("Broadcast one prompt to all \(running.count) agents…", text: $message, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.mono(12))
                .foregroundStyle(Palette.cream)
                .lineLimit(1...4)
                .focused($typing)
                .onSubmit(send)
            Toggle(isOn: $submit) { Text("send ⏎").font(.mono(10.5)) }
                .toggleStyle(.checkbox)
                .foregroundStyle(Palette.muted)
                .help("On: each pane gets the prompt and runs it. Off: it's only typed, so you can tweak it pane by pane.")
            Button(action: send) {
                HStack(spacing: 5) {
                    Image(systemName: "paperplane.fill").font(.system(size: 10))
                    Text("Send to \(running.count)").font(.mono(11, .semibold))
                }
                .foregroundStyle(canSend ? Palette.background : Palette.muted)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(canSend ? Palette.accent : Palette.hover))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: [.command, .shift])
            .disabled(!canSend)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.background))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(typing ? Palette.accent.opacity(0.65) : Palette.border, lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Palette.panel)
        .help("Broadcast: the same prompt to every agent in this tab (\(Keys.broadcast.label)). Compare how each one does it.")
    }

    private func send() {
        model.broadcast(message, to: tab, submit: submit)
        message = ""
    }
}

struct LayoutPicker: View {
    @ObservedObject var tab: TerminalTab

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TileLayout.allCases) { layout in
                let selected = tab.layout == layout && tab.zoomedID == nil
                Button {
                    tab.layout = layout
                    tab.zoomedID = nil
                    tab.gridColumns = nil
                } label: {
                    Image(systemName: layout.symbol)
                        .font(.system(size: 11.5))
                        .foregroundStyle(selected ? Palette.cream : Palette.muted)
                        .frame(width: 26, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5).fill(selected ? Palette.selected : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(layout.title)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Palette.background))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.border))
    }
}

struct AddPaneMenu: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var tab: TerminalTab

    var body: some View {
        let full = tab.sessions.count >= AppModel.maxPanes
        Menu {
            ForEach(model.profiles.filter { model.executable(for: $0) != nil }, id: \.id) { profile in
                Button(profile.isCustom ? profile.name : profile.provider.name) { model.addPane(profile, to: tab) }
            }
        } label: {
            Image(systemName: "rectangle.split.2x1")
                .font(.system(size: 13))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(Palette.muted)
        .disabled(full)
        .help(full ? "\(AppModel.maxPanes) panes at most" : "Split: open another CLI in this tab, next to these (\(Keys.duplicate.label) adds the same one)")
    }
}

// MARK: - Pane

struct TilePane: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var tab: TerminalTab
    @ObservedObject var session: TerminalSession
    let showsHeader: Bool

    var body: some View {
        let focused = showsHeader && session.hasFocus
        let needsInput = session.status.tone == .needsYou
        let busy = session.status.tone == .busy
        // One highlight for every CLI: the interface doesn't change color with what runs in it.
        let accent = Palette.accent
        VStack(spacing: 0) {
            if showsHeader {
                HStack(spacing: 8) {
                    ProviderMark(provider: session.provider, size: 14, busy: busy)
                    Text(session.label).font(.mono(11, .semibold)).foregroundStyle(needsInput ? Palette.warning : focused ? accent : Palette.text)
                        .lineLimit(1).layoutPriority(1)
                    StatusDot(tone: session.status.tone)
                        .help(session.status.text)
                    // In a narrow pane the dot alone says it: better than a lone "…".
                    let status = Text(session.status.text)
                        .font(.mono(10))
                        .foregroundStyle(session.status.tone == .idle ? Palette.faint : session.status.tone.color)
                        .lineLimit(1)
                        .fixedSize()
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            status
                            if let worktree = session.worktree { WorktreeChip(worktree: worktree) }
                        }
                        if let worktree = session.worktree { WorktreeChip(worktree: worktree) }
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 4)
                    if needsInput {
                        Button { session.focus() } label: {
                            HStack(spacing: 4) {
                                Circle().fill(Palette.warning).frame(width: 5, height: 5)
                                Text("Input").font(.mono(9.5, .semibold))
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(Palette.warning)
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(Capsule().fill(Palette.warning.opacity(0.16)))
                            .overlay(Capsule().stroke(Palette.warning.opacity(0.45), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("This agent is waiting for your input — click to focus")
                    }
                    PaneButton(symbol: tab.zoomedID == session.id ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                               help: tab.zoomedID == session.id ? "Back to all panes (\(Keys.zoom.label))" : "Zoom this pane (\(Keys.zoom.label))") {
                        tab.zoomedID = tab.zoomedID == session.id ? nil : session.id
                        DispatchQueue.main.async { session.focus() }
                    }
                    PaneButton(symbol: "xmark", help: "Close this pane: ends its session") { model.requestClose(session) }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(needsInput ? Palette.raised : focused ? Palette.raised : Palette.panel)
                .overlay(needsInput ? Palette.warning.opacity(0.06) : .clear)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(needsInput ? Palette.warning.opacity(0.35) : Palette.border).frame(height: 1)
                }
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(needsInput ? Palette.warning : focused ? accent.opacity(0.9) : busy ? Palette.live.opacity(0.75) : .clear)
                        .frame(height: needsInput ? 2 : 1.5)
                }
                .contentShape(Rectangle())
                .onTapGesture { session.focus() }
                .onTapGesture(count: 2) {
                    tab.zoomedID = tab.zoomedID == session.id ? nil : session.id
                }
            }
            ZStack {
                Palette.terminalBackground
                TerminalHost(view: session.terminal)
                    // Its own identity: a reused host would keep showing the previous tab's terminal.
                    .id(session.id)
                    .padding(.leading, 8)
                    .padding(.top, 4)
                if case .exited = session.health {
                    EndedOverlay(session: session)
                }
                if let lead = session.openedBy {
                    ArrivalOverlay(session: session, lead: lead)
                }
            }
        }
        .background(Palette.terminalBackground)
        .overlay {
            if needsInput {
                Rectangle()
                    .stroke(Palette.warning.opacity(0.85), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct PaneButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(hovering ? Palette.cream : Palette.faint)
                .frame(width: 18, height: 18)
                .background(RoundedRectangle(cornerRadius: 4).fill(hovering ? Palette.hover : .clear))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// A helper opened by another pane walks in over its terminal for a moment:
/// who it is and who called it.
struct ArrivalOverlay: View {
    @ObservedObject var session: TerminalSession
    let lead: TerminalSession
    static let lasts: TimeInterval = 3.2

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { context in
            let elapsed = context.date.timeIntervalSince(session.startedAt)
            if elapsed < Self.lasts {
                let walk = min(1, elapsed / 2.2)
                let fade = elapsed > Self.lasts - 0.5 ? (Self.lasts - elapsed) / 0.5 : 1
                GeometryReader { geometry in
                    HStack(alignment: .center, spacing: 10) {
                        if Palette.showsPixelAvatars {
                            PixelImage(canvas: StageActor.canvas(session.provider.figure,
                                                                 pose: walk < 1 ? Animator.walking(frame: Int(elapsed * 8)) : Animator.waving(t: elapsed)),
                                       scale: 3)
                        } else {
                            ProviderMark(provider: session.provider, size: 30, framed: true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#\(session.number) \(session.label)").font(.mono(12, .semibold)).foregroundStyle(Palette.cream)
                            Text("opened by \(lead.label)").font(.mono(10.5)).foregroundStyle(Palette.muted)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Palette.panel.opacity(0.92)))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.border))
                    .offset(x: -220 + CGFloat(walk) * (220 + 16), y: geometry.size.height - 110)
                }
                .opacity(fade)
            }
        }
        // It walks in from this pane's edge, not over its neighbor.
        .clipped()
        .allowsHitTesting(false)
    }
}
