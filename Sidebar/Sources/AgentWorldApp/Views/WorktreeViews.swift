import AgentWorldArt
import AgentWorldKit
import SwiftUI

/// The launcher's switch: new agents each get a worktree of their own.
struct IsolateToggle: View {
    @AppStorage(AppModel.isolateKey) private var isolated = false
    @State private var hovering = false

    var body: some View {
        Button { isolated.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: isolated ? "arrow.triangle.branch" : "square.on.square.dashed").font(.system(size: 11))
                Text(isolated ? "Isolated: a worktree each" : "Isolate agents").font(.mono(12, isolated ? .semibold : .regular))
            }
            .foregroundStyle(isolated ? Palette.live : hovering ? Palette.cream : Palette.muted)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(isolated ? Palette.live.opacity(0.12) : hovering ? Palette.hover : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(isolated ? Palette.live.opacity(0.5) : Palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Each agent you open gets its own copy of the project on its own branch (a git worktree), so two never edit the same file. "
              + "Their work comes back from the Changes panel as ordinary changes to review and commit.")
    }
}

/// "⑂ claude-1" beside a session that works in its own worktree.
struct WorktreeChip: View {
    let worktree: GitWorktree

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 8, weight: .semibold))
            Text(worktree.name).font(.mono(9.5)).lineLimit(1)
        }
        .foregroundStyle(Palette.live.opacity(0.85))
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(Capsule().fill(Palette.live.opacity(0.1)))
        .fixedSize()
        .help("Works in its own worktree, on the branch \(worktree.branch):\n\(worktree.path)")
    }
}

/// The workspace's worktrees in the Changes panel: what each agent has done
/// apart, with the way to bring it into the project or throw it away.
struct WorktreeList: View {
    @EnvironmentObject private var model: AppModel
    let folder: String

    var body: some View {
        let states = model.worktrees[folder] ?? []
        if !states.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "Working apart · \(states.count)", color: Palette.faint)
                ForEach(states) { state in WorktreeCard(state: state, folder: folder) }
            }
        }
    }
}

struct WorktreeCard: View {
    @EnvironmentObject private var model: AppModel
    let state: WorktreeState
    let folder: String
    @State private var hovering = false

    var body: some View {
        let summary = state.summary
        let sessions = model.sessions(in: state.worktree)
        let busy = sessions.contains { $0.status.tone == .busy }
        HStack(spacing: 8) {
            if let session = sessions.first {
                FaceView(figure: session.provider.figure, scale: 2, busy: busy, sleeping: session.status.tone == .idle)
                    .frame(width: 22)
            } else {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 11)).foregroundStyle(Palette.faint).frame(width: 22)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(state.worktree.name).font(.mono(11.5, .semibold)).foregroundStyle(Palette.cream).lineLimit(1)
                Text(detail(summary, open: !sessions.isEmpty))
                    .font(.mono(10)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            if summary.added + summary.removed > 0, !summary.inProject {
                HStack(spacing: 4) {
                    Text("+\(summary.added)").foregroundStyle(Palette.live.opacity(0.9))
                    Text("−\(summary.removed)").foregroundStyle(Palette.error.opacity(0.9))
                }
                .font(.mono(9.5))
            }
            CardAction(symbol: "arrow.down.to.line", help: summary.isEmpty ? "Nothing to bring in yet"
                       : summary.inProject ? "Its work is already in the project"
                       : "Bring its work into the project as changes to review and commit" + (busy ? " (it is still working: you'll get what it has so far)" : "")) {
                model.applyWorktree(state, in: folder)
            }
            .disabled(summary.isEmpty || summary.inProject)
            .opacity(summary.isEmpty || summary.inProject ? 0.35 : 1)
            CardAction(symbol: "folder", help: "Show the worktree in Finder") {
                NSWorkspace.shared.open(URL(fileURLWithPath: state.worktree.path))
            }
            CardAction(symbol: "trash", help: "Delete this worktree and its branch" + (sessions.isEmpty ? "" : " (closes its agent)")) {
                model.removeWorktree(state, in: folder)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Palette.hover : Palette.raised))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.border))
        .onHover { hovering = $0 }
    }

    private func detail(_ summary: WorktreeSummary, open: Bool) -> String {
        if summary.isEmpty { return open ? "no changes yet" : "no changes · its agent is closed" }
        if summary.inProject { return "✓ in the project · \(summary.files) file\(summary.files == 1 ? "" : "s")" }
        var parts = ["\(summary.files) file\(summary.files == 1 ? "" : "s")"]
        if summary.commits > 0 { parts.append("\(summary.commits) commit\(summary.commits == 1 ? "" : "s")") }
        if !open { parts.append("agent closed") }
        return parts.joined(separator: " · ")
    }
}

private struct CardAction: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(hovering ? Palette.cream : Palette.muted)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(hovering ? Palette.selected : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// The Changes panel's "undo" button: everything, or only what one agent did.
struct DiscardMenu: View {
    @EnvironmentObject private var model: AppModel
    let folder: String

    var body: some View {
        let files = model.changes[folder]?.files ?? []
        let sessions = model.tabs(in: folder).flatMap(\.sessions)
        Menu {
            ForEach(sessions) { session in
                let theirs = model.changedFiles(by: session, in: folder)
                if !theirs.isEmpty {
                    Button("Only what \(session.label) #\(session.number) changed (\(theirs.count))…") {
                        model.discardChanges(theirs, in: folder)
                    }
                }
            }
            Button("All \(files.count) changed files…") { model.discardChanges(files, in: folder) }
        } label: {
            Image(systemName: "arrow.uturn.backward")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Discard changes: all of them, or only one agent's")
    }
}
