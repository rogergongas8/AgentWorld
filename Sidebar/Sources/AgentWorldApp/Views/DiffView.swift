import AgentWorldArt
import AgentWorldKit
import AppKit
import SwiftUI

/// One changed file's diff over the window: added lines green, removed red,
/// who touched it, and a way to open it or hand it to the agent.
struct DiffSheet: View {
    @EnvironmentObject private var model: AppModel
    let open: OpenChange
    @State private var lines: [DiffLine] = []
    @State private var loading = true
    /// Editing the file as plain text, in place of reading its diff.
    @State private var editing = false
    @State private var draft = ""
    @State private var original = ""
    /// Inline Conductor-style hunk review composer: which hunk index is open for an agent prompt.
    @State private var activeHunk: Int?
    @State private var hunkPrompt = ""

    private var targetAgent: TerminalSession? {
        model.panelSession
            ?? model.focusedSession
            ?? model.allSessions.first { $0.folder == open.folder }
            ?? model.allSessions.first
    }

    var body: some View {
        let change = open.change
        let root = model.changes[open.folder]?.root ?? open.folder
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                ChangeBadge(kind: change.kind)
                VStack(alignment: .leading, spacing: 2) {
                    Text(change.name).font(.mono(13, .semibold)).foregroundStyle(Palette.cream)
                    Text(change.folder.isEmpty ? "repository root" : change.folder).font(.mono(10.5)).foregroundStyle(Palette.muted)
                }
                LineCounts(change: change).padding(.leading, 6)
                touchedBy
                Spacer()
                Button { model.stepDiff(-1) } label: { Image(systemName: "chevron.up") }
                    .disabled(editing)
                    .help("Previous file (↑ or k)")
                Button { model.stepDiff(1) } label: { Image(systemName: "chevron.down") }
                    .disabled(editing)
                    .help("Next file (↓ or j)")
                Button { model.showOnMap(change, in: open.folder) } label: { Image(systemName: "point.3.connected.trianglepath.dotted") }
                    .help("Show it on the project map: what it uses and what uses it")
                if editing {
                    Button("Cancel") { stopEditing() }
                    Button("Save") { save(root: root) }
                        .keyboardShortcut("s", modifiers: .command)
                        .disabled(draft == original)
                        .help("Write the file (⌘S)")
                } else {
                    if let agent = targetAgent {
                        Button {
                            agent.type("Review the diff in \(change.path) for bugs, edge cases, and regressions.")
                            model.openChange = nil
                            model.reveal(agent)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "sparkles").font(.system(size: 10.5))
                                Text("Review").font(.mono(11, .semibold))
                            }
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.accent.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .help("Ask \(agent.label) to review this file's diff")
                    }
                    Button("Edit") { startEditing(root: root) }
                        .disabled(![.modified, .added, .untracked].contains(change.kind))
                        .help("Change the file here, as plain text")
                    Button("Discard") { model.discardChanges([change], in: open.folder) }
                        .disabled(change.kind == .renamed)
                        .help("Undo this file's changes: back to the last commit (a new file goes to the Trash)")
                    OpenInEditorButton(path: URL(fileURLWithPath: root).appendingPathComponent(change.path).path)
                        .disabled(change.kind == .deleted)
                }
                Button { if editing { stopEditing() } else { model.openChange = nil } } label: { Image(systemName: "xmark") }
                    .keyboardShortcut(.cancelAction)
                    .help(editing ? "Stop editing (esc)" : "Close (esc)")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .frame(height: 56)
            Rectangle().fill(Palette.border).frame(height: 1)
            if editing {
                TextEditor(text: $draft)
                    .font(.code(12))
                    .foregroundStyle(Palette.text)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Palette.terminalBackground)
            } else if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lines.isEmpty {
                Text(change.kind == .deleted ? "Deleted." : "No text changes (a binary file, or only its mode changed).")
                    .font(.mono(11)).foregroundStyle(Palette.faint).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    ScrollView([.vertical, .horizontal]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(lines) { line in
                                DiffLineRow(
                                    line: line,
                                    onAsk: line.kind == .hunk && targetAgent != nil ? {
                                        if activeHunk == line.hunk {
                                            activeHunk = nil
                                        } else {
                                            activeHunk = line.hunk
                                            hunkPrompt = ""
                                        }
                                    } : nil,
                                    onDiscard: change.kind == .modified ? { discard(block: line.hunk, root: root) } : nil
                                )
                                if line.kind == .hunk, activeHunk == line.hunk, let agent = targetAgent {
                                    HunkAskComposer(
                                        agentName: agent.label,
                                        hunkHeader: line.text,
                                        text: $hunkPrompt,
                                        onCancel: { activeHunk = nil; hunkPrompt = "" },
                                        onSend: {
                                            let trimmed = hunkPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                                            guard !trimmed.isEmpty else { return }
                                            agent.send("In \(change.path) (\(line.text)): \(trimmed)", submit: true)
                                            activeHunk = nil
                                            hunkPrompt = ""
                                            model.openChange = nil
                                            model.reveal(agent)
                                        }
                                    )
                                }
                            }
                        }
                        .padding(.vertical, 8)
                        // Short diffs start at the top left, not floating in the middle.
                        .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .topLeading)
                    }
                }
            }
        }
        .frame(width: 880, height: 600)
        .studioSheet(cornerRadius: 14)
        // Test hooks (DebugControl `diff-edit` / `diff-type`): what the Edit button and typing do.
        .onReceive(NotificationCenter.default.publisher(for: .debugDiffEdit)) { note in
            if let text = note.object as? String {
                if !editing { startEditing(root: root) }
                draft = text
            } else if editing {
                save(root: root)
            } else {
                startEditing(root: root)
            }
        }
        .task(id: open.change) {
            editing = false
            await load(root: root)
        }
        .background {
            // j/k and the arrows step through the files, like the panel.
            // Off while editing: j, k and the arrows are text then.
            Group {
                Button("") { model.stepDiff(1) }.keyboardShortcut(.downArrow, modifiers: [])
                Button("") { model.stepDiff(-1) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("") { model.stepDiff(1) }.keyboardShortcut("j", modifiers: [])
                Button("") { model.stepDiff(-1) }.keyboardShortcut("k", modifiers: [])
            }
            .opacity(0)
            .disabled(editing)
        }
    }

    @ViewBuilder private var touchedBy: some View {
        let sessions = model.sessions(touching: open.change.path, in: open.folder)
        if !sessions.isEmpty {
            HStack(spacing: 5) {
                ForEach(sessions) { session in
                    ProviderMark(provider: session.provider, size: 13)
                }
                Text("by " + sessions.map(\.label).joined(separator: ", "))
                    .font(.mono(10.5)).foregroundStyle(Palette.muted).lineLimit(1)
            }
            .padding(.leading, 8)
        }
    }

    private func startEditing(root: String) {
        switch QuickEdit.read(URL(fileURLWithPath: root).appendingPathComponent(open.change.path)) {
        case .success(let text):
            original = text
            draft = text
            editing = true
        case .failure(let refusal):
            model.tell("This file can't be edited here", refusal.message)
        }
    }

    /// Leaves editing, asking first when there is something typed that wasn't saved.
    private func stopEditing() {
        if draft != original {
            let alert = NSAlert()
            alert.messageText = "Discard your edits?"
            alert.informativeText = "What you typed in this file hasn't been saved."
            alert.addButton(withTitle: "Discard edits")
            alert.addButton(withTitle: "Keep editing")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        editing = false
    }

    private func save(root: String) {
        let url = URL(fileURLWithPath: root).appendingPathComponent(open.change.path)
        if let failure = QuickEdit.write(draft, to: url) {
            model.tell("The file wasn't saved", failure)
            return
        }
        original = draft
        editing = false
        model.refreshChanges(open.folder)
        Task { await load(root: root) }
    }

    /// Undoes one block after asking, then shows what is left of the file.
    private func discard(block: Int, root: String) {
        guard model.confirmsDiscardingBlock() else { return }
        let change = open.change
        Task {
            let failure = await Task.detached(priority: .userInitiated) { GitChanges.discardHunk(block, of: change, root: root) }.value
            if let failure { model.tell("That block couldn't be discarded", failure) }
            model.refreshChanges(open.folder)
            model.offerUndo(root: root)
            await load(root: root)
            if lines.isEmpty { model.openChange = nil }
        }
    }

    private func load(root: String) async {
        loading = true
        let change = open.change
        let text = await Task.detached(priority: .userInitiated) { GitChanges.diff(change, root: root) }.value
        lines = DiffLine.parse(text)
        loading = false
    }
}

extension Notification.Name {
    static let debugDiffEdit = Notification.Name("AgentWorldDebugDiffEdit")
}

struct DiffLine: Identifiable {
    enum Kind { case header, hunk, added, removed, context }
    let id: Int
    let kind: Kind
    let text: String
    let oldNumber: Int?
    let newNumber: Int?
    /// Which block of the file's diff it belongs to, from 0.
    var hunk = 0

    /// Unified diff text into lines with their numbers on each side.
    static func parse(_ diff: String) -> [DiffLine] {
        var result: [DiffLine] = []
        var old = 0, new = 0
        var inHunk = false
        var hunkCount = 0
        for (index, raw) in diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(raw)
            if line.hasPrefix("@@") {
                inHunk = true
                hunkCount += 1
                // @@ -12,5 +12,7 @@ context
                let numbers = line.split(separator: " ").dropFirst().prefix(2)
                old = numbers.first.flatMap { Int($0.dropFirst().split(separator: ",").first ?? "") } ?? 0
                new = numbers.dropFirst().first.flatMap { Int($0.dropFirst().split(separator: ",").first ?? "") } ?? 0
                result.append(DiffLine(id: index, kind: .hunk, text: line, oldNumber: nil, newNumber: nil, hunk: hunkCount - 1))
            } else if !inHunk {
                continue   // diff --git, index, ---/+++: the header says it better
            } else if line.hasPrefix("+") {
                result.append(DiffLine(id: index, kind: .added, text: String(line.dropFirst()), oldNumber: nil, newNumber: new, hunk: hunkCount - 1))
                new += 1
            } else if line.hasPrefix("-") {
                result.append(DiffLine(id: index, kind: .removed, text: String(line.dropFirst()), oldNumber: old, newNumber: nil, hunk: hunkCount - 1))
                old += 1
            } else if line.hasPrefix("\\") {
                continue   // "\ No newline at end of file"
            } else if !(line.isEmpty && index == diff.split(separator: "\n", omittingEmptySubsequences: false).count - 1) {
                result.append(DiffLine(id: index, kind: .context, text: String(line.dropFirst()), oldNumber: old, newNumber: new, hunk: hunkCount - 1))
                old += 1
                new += 1
            }
        }
        return result
    }
}

struct DiffLineRow: View {
    let line: DiffLine
    /// Ask the active agent to modify or review this hunk.
    var onAsk: (() -> Void)? = nil
    /// Undo this block: on a block's header line, when the file allows it.
    var onDiscard: (() -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            number(line.oldNumber)
            number(line.newNumber)
            Text(marker).foregroundStyle(color).frame(width: 18)
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(line.kind == .hunk ? Palette.mcp : line.kind == .context ? Palette.text : color)
                .fixedSize()
            Spacer(minLength: 12)
            if line.kind == .hunk {
                HStack(spacing: 12) {
                    if let onAsk {
                        Button(action: onAsk) {
                            Label("Ask agent", systemImage: "bubble.left.and.text.bubble.right")
                                .font(.mono(10.5, .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.accent)
                        .opacity(hovering ? 1 : 0.7)
                        .help("Send an inline instruction about this block straight to your active agent")
                    }
                    if let onDiscard {
                        Button(action: onDiscard) {
                            Label("Discard block", systemImage: "arrow.uturn.backward").font(.mono(10.5))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.error)
                        .opacity(hovering ? 1 : 0.45)
                        .help("Undo only this block: the lines go back to the last commit")
                    }
                }
            }
        }
        .onHover { hovering = $0 }
        .font(.code(11.5))
        .padding(.trailing, 16)
        .frame(minHeight: 17)
        .padding(.top, line.kind == .hunk ? 8 : 0)
        .background(background)
    }

    private func number(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "")
            .foregroundStyle(Palette.faint)
            .frame(width: 44, alignment: .trailing)
            .padding(.trailing, 6)
    }

    private var marker: String {
        switch line.kind {
        case .added: "+"
        case .removed: "−"
        default: ""
        }
    }

    private var color: Color {
        switch line.kind {
        case .added: Palette.live
        case .removed: Palette.error
        case .hunk: Palette.mcp
        default: Palette.text
        }
    }

    private var background: Color {
        switch line.kind {
        case .added: Palette.live.opacity(0.10)
        case .removed: Palette.error.opacity(0.10)
        default: .clear
        }
    }
}

/// Compact inline review composer shown beneath a diff hunk.
private struct HunkAskComposer: View {
    let agentName: String
    let hunkHeader: String
    @Binding var text: String
    let onCancel: () -> Void
    let onSend: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let canSend = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 11))
                .foregroundStyle(Palette.accent)
            TextField("Tell \(agentName) what to change in this block…", text: $text)
                .textFieldStyle(.plain)
                .font(.mono(11.5))
                .foregroundStyle(Palette.cream)
                .focused($focused)
                .onSubmit { if canSend { onSend() } }
            Button("Cancel", action: onCancel)
                .buttonStyle(.plain)
                .font(.mono(11))
                .foregroundStyle(Palette.muted)
            Button(action: onSend) {
                Text("Send to \(agentName)")
                    .font(.mono(11, .semibold))
                    .foregroundStyle(canSend ? Palette.background : Palette.muted)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(canSend ? Palette.accent : Palette.hover))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.raised))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.accent.opacity(0.45), lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .onAppear { focused = true }
    }
}

/// "M", "A", "D"… in the file's status color.
struct ChangeBadge: View {
    let kind: FileChange.Kind

    var body: some View {
        Text(letter)
            .font(.mono(11, .bold))
            .foregroundStyle(color)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.14)))
            .help(kind.rawValue.capitalized)
    }

    private var letter: String {
        switch kind {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .untracked: "N"
        case .conflicted: "!"
        }
    }

    var color: Color {
        switch kind {
        case .modified, .renamed: Palette.warning
        case .added, .untracked: Palette.live
        case .deleted, .conflicted: Palette.error
        }
    }
}

/// "+12 −3".
struct LineCounts: View {
    let change: FileChange

    var body: some View {
        HStack(spacing: 5) {
            if let added = change.added, added > 0 { Text("+\(added)").foregroundStyle(Palette.live) }
            if let removed = change.removed, removed > 0 { Text("−\(removed)").foregroundStyle(Palette.error) }
            if change.added == nil { Text("binary").foregroundStyle(Palette.faint) }
        }
        .font(.mono(10.5, .semibold))
    }
}

/// Commit the workspace's changes: your message, or the pane's agent writes
/// one in the repository's style.
struct CommitSheet: View {
    @EnvironmentObject private var model: AppModel
    @Binding var isPresented: Bool
    @State private var message = ""
    @State private var push = UserDefaults.standard.bool(forKey: "commitPushes")
    @State private var working = false
    @State private var problem: String?
    @State private var branch: String?
    @FocusState private var focused: Bool

    var body: some View {
        let folder = model.selectedFolder
        let changes = model.changes[folder]
        let agent = model.panelSession?.provider.isAgent == true ? model.panelSession : nil
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "smallcircle.filled.circle").foregroundStyle(Palette.warning)
                Text("Commit \(changes?.files.count ?? 0) files").font(.mono(15, .bold)).foregroundStyle(Palette.cream)
                if let branch {
                    Text("to \(branch)").font(.mono(12)).foregroundStyle(Palette.muted)
                }
                Spacer()
                if let changes {
                    Text("+\(changes.added)").foregroundStyle(Palette.live).font(.mono(11, .semibold))
                    Text("−\(changes.removed)").foregroundStyle(Palette.error).font(.mono(11, .semibold))
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $message)
                    .font(.mono(12))
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(6)
                if message.isEmpty {
                    Text("What changed and why. First line: a short summary.")
                        .font(.mono(12)).foregroundStyle(Palette.faint).padding(.horizontal, 11).padding(.vertical, 6)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 120)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.background))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? Palette.accent.opacity(0.6) : Palette.border))
            Toggle("Push after committing", isOn: $push)
                .font(.mono(11.5))
                .onChange(of: push) { UserDefaults.standard.set($0, forKey: "commitPushes") }
            if let problem {
                Text(problem).font(.mono(10.5)).foregroundStyle(Palette.error).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if let agent {
                    Button {
                        isPresented = false
                        agent.type("Commit the uncommitted changes: write a clear message in this repository's style (see git log) that says what changed and why, then commit" + (push ? " and push." : "."))
                    } label: {
                        Label("Let \(agent.provider.shortName) write it", systemImage: "wand.and.stars")
                    }
                    .help("Types the request into \(agent.label); press return there to send it")
                }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Cancel") { isPresented = false }.keyboardShortcut(.cancelAction)
                Button(push ? "Commit & Push" : "Commit") { commit(root: changes?.root ?? folder) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(working || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .studioSheet(cornerRadius: 14)
        .onAppear {
            focused = true
            let root = changes?.root ?? folder
            Task.detached { let name = GitChanges.branch(root: root); await MainActor.run { branch = name } }
        }
        .onExitCommand { isPresented = false }
    }

    private func commit(root: String) {
        working = true
        problem = nil
        let text = message
        let pushes = push
        let folder = model.selectedFolder
        Task.detached {
            let failure = GitChanges.commit(root: root, message: text, push: pushes)
            await MainActor.run {
                working = false
                if let failure {
                    problem = failure
                } else {
                    isPresented = false
                }
                model.refreshChanges(folder)
                model.refreshGit()
            }
        }
    }
}
