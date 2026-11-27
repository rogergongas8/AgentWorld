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
                Image(systemName: isolated ? "arrow.triangle.branch" : "square.on.square.dashed").font(.system(size: 11.5))
                Text(isolated ? "Isolated: a worktree each" : "Isolate agents").font(.mono(11.5, isolated ? .semibold : .medium)).lineLimit(1)
            }
            .foregroundStyle(isolated ? Palette.live : hovering ? Palette.cream : Palette.muted)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isolated ? Palette.live.opacity(0.12) : hovering ? Palette.hover : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(isolated ? Palette.live.opacity(0.45) : hovering ? Palette.borderStrong : Palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .help("Each agent you open gets its own copy of the project on its own branch (a git worktree), so two never edit the same file. "
              + "Their work comes back from the Changes panel as ordinary changes to review and commit.")
    }
}

/// The gear beside the switch: what a new worktree needs that git doesn't carry.
struct WorktreeSetupButton: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 12))
                .foregroundStyle(hovering || showing ? Palette.cream : Palette.muted)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering || showing ? Palette.hover : Palette.raised))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(hovering || showing ? Palette.borderStrong : Palette.border))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .help("What each isolated agent's worktree needs: files to copy, a setup command")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            WorktreeSetupForm(folder: folder).environmentObject(model)
        }
    }
}

struct WorktreeSetupForm: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    @State private var copy = ""
    @State private var setup = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New worktrees in \(model.workspaceName(folder))").font(.mono(12.5, .semibold)).foregroundStyle(Palette.cream)
            Text("A worktree only has what git tracks. List what else an agent needs.")
                .font(.mono(10.5)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Text("COPY OR LINK FROM THE PROJECT").font(.mono(9.5, .semibold)).tracking(1).foregroundStyle(Palette.faint)
            TextEditor(text: $copy)
                .font(.mono(11.5))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 78)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.terminalBackground))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.border))
            Text("One path per line: .env is copied; node_modules/ (ending in a slash) is linked, not duplicated.")
                .font(.mono(10)).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
            Text("RUN BEFORE THE AGENT STARTS").font(.mono(9.5, .semibold)).tracking(1).foregroundStyle(Palette.faint)
            TextField("npm install", text: $setup)
                .textFieldStyle(.plain)
                .font(.mono(11.5))
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.terminalBackground))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.border))
            Text("It runs in the new worktree, in the agent's terminal, where you can see it.")
                .font(.mono(10)).foregroundStyle(Palette.faint)
        }
        .padding(16)
        .frame(width: 340)
        .background(Palette.panel)
        .onAppear {
            let info = model.workspaceInfo[folder]
            copy = (info?.worktreeCopy ?? []).joined(separator: "\n")
            setup = info?.worktreeSetup ?? ""
        }
        .onChange(of: copy) { _ in save() }
        .onChange(of: setup) { _ in save() }
    }

    private func save() {
        var info = model.workspaceInfo[folder] ?? SavedWorkspace(path: folder)
        let entries = copy.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        info.worktreeCopy = entries.isEmpty ? nil : entries
        info.worktreeSetup = setup.trimmingCharacters(in: .whitespaces).isEmpty ? nil : setup
        model.workspaceInfo[folder] = info
        model.saveWorkspaces()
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

/// The branch's pull request in the Changes panel: its checks at a glance, a click to open it,
/// or the way to start one.
struct PullRequestCard: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    @State private var hovering = false

    var body: some View {
        if model.canOpenPullRequest(in: folder), GitHub.executable() != nil {
            if let pr = model.pullRequests[folder] {
                Button { if let url = URL(string: pr.url) { NSWorkspace.shared.open(url) } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: pr.state == "MERGED" ? "arrow.triangle.merge" : "arrow.triangle.pull")
                            .font(.system(size: 12)).foregroundStyle(stateColor(pr)).frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#\(pr.number) \(pr.title)").font(.mono(11.5, .semibold)).foregroundStyle(Palette.cream).lineLimit(1)
                            Text(detail(pr)).font(.mono(10)).foregroundStyle(checkColor(pr)).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right").font(.system(size: 9)).foregroundStyle(Palette.faint)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Palette.hover : Palette.raised))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.border))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("Open the pull request on GitHub")
            } else {
                Button { model.openPullRequest(in: folder) } label: {
                    Label("Open a pull request…", systemImage: "arrow.triangle.pull")
                        .font(.mono(11.5))
                        .foregroundStyle(hovering ? Palette.cream : Palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Palette.hover : Palette.raised))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.border))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("Push this branch and open GitHub's page for a new pull request")
            }
        }
    }

    private func detail(_ pr: PullRequest) -> String {
        let base = pr.state == "MERGED" ? "merged" : pr.state == "CLOSED" ? "closed" : pr.isDraft ? "draft" : "open"
        switch pr.checks {
        case .none: return base + " · no checks"
        case .passing: return base + " · ✓ checks passed (\(pr.passed))"
        case .pending: return base + " · ● checks running (\(pr.passed)/\(pr.total))"
        case .failing: return base + " · ✗ checks failing"
        }
    }

    private func stateColor(_ pr: PullRequest) -> Color {
        pr.state == "MERGED" ? Palette.agent : pr.state == "CLOSED" ? Palette.error : Palette.live
    }

    private func checkColor(_ pr: PullRequest) -> Color {
        switch pr.checks {
        case .passing: Palette.live
        case .pending: Palette.warning
        case .failing: Palette.error
        case .none: Palette.muted
        }
    }
}

/// The workspace's worktrees in the Changes panel: what each agent has done
/// apart, with the way to bring it into the project or throw it away.
struct WorktreeList: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    @State private var showsAll = false

    private static let visible = 4

    var body: some View {
        // The ones with an agent in them first, then the ones with work; closed ones last.
        let states = (model.worktrees[folder] ?? []).sorted { a, b in
            let (x, y) = (rank(a), rank(b))
            return x != y ? x < y : a.worktree.name < b.worktree.name
        }
        if !states.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "Working apart · \(states.count)", color: Palette.faint)
                ForEach(showsAll ? states : Array(states.prefix(Self.visible))) { state in WorktreeCard(state: state, folder: folder) }
                if states.count > Self.visible {
                    Button { showsAll.toggle() } label: {
                        Text(showsAll ? "Show fewer" : "Show \(states.count - Self.visible) more")
                            .font(.mono(10.5)).foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity, minHeight: 22)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func rank(_ state: WorktreeState) -> Int {
        !model.sessions(in: state.worktree).isEmpty ? 0 : state.summary.isEmpty ? 2 : 1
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
            if summary.behind > 0 {
                CardAction(symbol: "arrow.triangle.2.circlepath",
                           help: "Your project has \(summary.behind) new commit\(summary.behind == 1 ? "" : "s") this worktree lacks: bring them in so the agent builds on them") {
                    model.updateWorktree(state, in: folder)
                }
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
            CardAction(symbol: summary.inProject ? "checkmark.circle" : "trash",
                       help: summary.inProject ? "Done: its work is in the project, remove this worktree" + (sessions.isEmpty ? "" : " (closes its agent)")
                       : "Delete this worktree and its branch" + (sessions.isEmpty ? "" : " (closes its agent)")) {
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
        if summary.inProject { return "✓ in the project · \(summary.files) file\(summary.files == 1 ? "" : "s")" }
        var parts: [String] = []
        if summary.isEmpty {
            parts.append("no changes")
        } else {
            parts.append("\(summary.files) file\(summary.files == 1 ? "" : "s")")
            if summary.commits > 0 { parts.append("\(summary.commits) commit\(summary.commits == 1 ? "" : "s")") }
        }
        // Behind comes before the rest of the line, which a narrow panel cuts.
        if summary.behind > 0 { parts.insert("\(summary.behind) behind", at: min(1, parts.count)) }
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
