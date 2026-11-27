import AgentWorldArt
import AgentWorldKit
import AppKit
import SwiftUI

/// Workspaces with their terminals, and the live crew below.
struct LeftColumn: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var preferences = Preferences.shared

    var body: some View {
        VStack(spacing: 0) {
            // The traffic lights sit here; the rest of the strip moves the window.
            HStack(spacing: 0) {
                WindowDragArea().frame(maxWidth: .infinity, maxHeight: .infinity)
                ChromeButton(symbol: "gearshape", help: "Settings (⌘,)") { model.openSettings() }
                SidebarToggle()
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .background(alignment: .bottom) {
                Rectangle().fill(Palette.border).frame(height: 1)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    WorkspaceList()
                }
                .padding(12)
            }
            let sessions = model.allSessions
            // One terminal already has its character, big, on the right.
            if sessions.count > 1, preferences.showsLiveCrew {
                VStack(alignment: .leading, spacing: 6) {
                    SectionTitle(title: "Crew · live", color: Palette.live)
                        .padding(.horizontal, 12)
                    CrewStage(sessions: sessions)
                }
                .padding(.top, 10)
                .background(Palette.background.opacity(0.6))
                .overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
            }
        }
    }
}

// MARK: - Workspaces

struct WorkspaceList: View {
    @EnvironmentObject private var model: AppModel
    @State private var dropTargeted = false

    var body: some View {
        SectionTitle(title: "Workspaces", trailing: AnyView(
            Menu {
                Button("Add a Folder…  \(Keys.addWorkspace.label)") { model.chooseFolder() }
                Button("New Project or Clone…  \(Keys.newProject.label)") { model.showsNewProject = true }
            } label: {
                Image(systemName: "plus")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(Palette.muted)
            .help("Add a workspace: a folder, a new project or a clone")
        ))
        VStack(alignment: .leading, spacing: 4) {
            ForEach(model.folders, id: \.self) { folder in
                FolderRow(folder: folder)
                ForEach(model.tabs(in: folder)) { tab in
                    ForEach(tab.sessions) { session in
                        SessionRow(session: session, tab: tab)
                    }
                }
            }
        }
        if model.folders.isEmpty {
            Text("No workspaces yet. Add a project folder — or drop one here.")
                .font(.mono(10.5))
                .foregroundStyle(Palette.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
        AddFolderButton(highlighted: dropTargeted) { model.chooseFolder() }
    }
}

private struct AddFolderButton: View {
    let highlighted: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "folder.badge.plus").font(.system(size: 11.5))
                Text("Add a folder…").font(.mono(11.5))
                Spacer(minLength: 0)
            }
            .foregroundStyle(highlighted ? Palette.live : hovering ? Palette.cream : Palette.muted)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovering ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .padding(.top, 2)
        .help("Or drag project folders from Finder onto this column")
    }
}

/// Folders dropped on the left column become workspaces.
struct FolderDrop: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 8).stroke(Palette.live, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).padding(6)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                for provider in providers {
                    _ = provider.loadObject(ofClass: URL.self) { url, _ in
                        guard let url else { return }
                        var isDirectory: ObjCBool = false
                        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return }
                        Task { @MainActor in model.addFolder(url.path) }
                    }
                }
                return true
            }
    }
}

struct FolderRow: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    @State private var hovering = false
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        let selected = model.selectedFolder == folder
        let count = model.tabs(in: folder).reduce(0) { $0 + $1.sessions.count }
        let git = model.git[folder]
        let pinned = model.workspaceInfo[folder]?.pinned == true
        Button {
            model.select(folder: folder)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "folder.fill" : "folder")
                    .foregroundStyle(selected ? Palette.accent : Palette.muted)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(model.workspaceName(folder))
                            .font(.mono(12.5, selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Palette.cream : Palette.text)
                            .lineLimit(1)
                        if pinned { Image(systemName: "pin.fill").font(.system(size: 8)).foregroundStyle(Palette.faint) }
                    }
                    if let branch = git?.branch {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch").font(.system(size: 8.5))
                            Text(branch).lineLimit(1)
                            if let changes = model.changes[folder], !changes.files.isEmpty {
                                // What's uncommitted, once the Changes reader has looked.
                                Text("· \(changes.files.count)").foregroundStyle(Palette.warning)
                            } else if git?.dirty == true {
                                Circle().fill(Palette.warning).frame(width: 5, height: 5)
                            }
                        }
                        .font(.code(9.5))
                        .foregroundStyle(Palette.faint)
                    }
                }
                Spacer()
                if hovering {
                    Button {
                        model.removeFolder(folder)
                    } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.muted)
                    .help("Remove from the list (closes its terminals; the folder stays on disk)")
                } else if count > 0 {
                    Text("\(count)")
                        .font(.code(10, .medium))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.white.opacity(0.06)))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Palette.selected : hovering ? Palette.hover : .clear))
            .overlay(alignment: .leading) {
                if selected {
                    RoundedRectangle(cornerRadius: 1.5).fill(Palette.accent).frame(width: 2, height: 16).padding(.leading, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressStyle(scale: 0.985))
        .onHover { hovering = $0 }
        .animation(StudioMotion.fast, value: hovering)
        .help(folder + (git?.dirty == true ? "\nHas uncommitted changes" : ""))
        .contextMenu {
            Button("Rename…") {
                newName = model.workspaceName(folder)
                renaming = true
            }
            Button(pinned ? "Unpin" : "Pin to Top") { model.togglePin(folder) }
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) }
            if let editor = Editor.installed {
                Button("Open in \(editor.name)") { editor.open(folder) }
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(folder, forType: .string)
            }
            Divider()
            Button("Remove from AgentWorld") { model.removeFolder(folder) }
        }
        .alert("Rename workspace", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Rename") { model.rename(workspace: folder, to: newName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only in AgentWorld; the folder keeps its name. Leave it empty to use the folder's name.")
        }
    }
}

/// A code editor to open a workspace in, if one is installed.
struct Editor {
    let name: String
    let bundleID: String

    static let known = [
        Editor(name: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92"),
        Editor(name: "VS Code", bundleID: "com.microsoft.VSCode"),
        Editor(name: "Zed", bundleID: "dev.zed.Zed"),
        Editor(name: "Xcode", bundleID: "com.apple.dt.Xcode"),
    ]

    static var installedAll: [Editor] {
        known.filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.bundleID) != nil }
    }

    static var installed: Editor? { installedAll.first }

    func openFile(_ path: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func open(_ folder: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.open([URL(fileURLWithPath: folder)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

struct SessionRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: TerminalSession
    let tab: TerminalTab
    @State private var hovering = false

    var body: some View {
        let selected = model.selectedTabID == tab.id && !model.showsLauncher
        let needsInput = session.status.tone == .needsYou
        Button {
            model.selectedFolder = tab.folder
            model.selectedTabID = tab.id
            model.showsLauncher = false
            DispatchQueue.main.async { session.focus() }
        } label: {
            HStack(spacing: 8) {
                ProviderMark(provider: session.provider, size: 22, busy: session.status.tone == .busy, framed: !Palette.showsPixelAvatars)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.label)
                        .font(.mono(11.5, .medium))
                        .foregroundStyle(needsInput ? Palette.warning : selected ? Palette.cream : Palette.text)
                    HStack(spacing: 5) {
                        StatusDot(tone: session.status.tone)
                        Text(session.status.text)
                            .font(.mono(10))
                            .foregroundStyle(session.status.tone == .idle ? Palette.faint : session.status.tone.color)
                            .lineLimit(1)
                    }
                    // What it told the other agents it's on (agentworld-ctl doing).
                    if let doing = session.doing {
                        Text("↳ " + doing).font(.mono(10)).foregroundStyle(Palette.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if needsInput {
                    Text("Input")
                        .font(.mono(9, .semibold))
                        .foregroundStyle(Palette.warning)
                        .padding(.horizontal, 6)
                        .frame(height: 17)
                        .background(Capsule().fill(Palette.warning.opacity(0.16)))
                        .overlay(Capsule().stroke(Palette.warning.opacity(0.45), lineWidth: 1))
                } else if let worktree = session.worktree {
                    WorktreeChip(worktree: worktree)
                }
                if let waiting = model.inboxes[session.id], !waiting.isEmpty {
                    Label("\(waiting.count)", systemImage: "envelope.fill")
                        .font(.mono(9.5))
                        .foregroundStyle(Palette.warning)
                        .help("Messages from other agents, handed over when its turn is over")
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(needsInput ? Palette.warning.opacity(0.09)
                          : selected && session.hasFocus ? Palette.selected
                          : selected ? Palette.raised.opacity(0.65)
                          : hovering ? Palette.hover.opacity(0.7) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(needsInput ? Palette.warning.opacity(0.5)
                            : selected && session.hasFocus ? Palette.border : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressStyle(scale: 0.985))
        .onHover { hovering = $0 }
        .animation(StudioMotion.fast, value: hovering)
        .help("\(session.label) in \(session.folderName): \(session.status.text)" + (session.doing.map { " — doing: \($0)" } ?? ""))
    }
}
