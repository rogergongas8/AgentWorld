import AgentWorldArt
import AgentWorldKit
import AppKit
import SwiftUI

/// "Start coding in <folder>": one card per CLI, the ones you don't have
/// dozing, and a way to open several side by side.
struct LauncherView: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    @State private var picking = false
    /// Profile id → how many copies to open (several Claudes side by side is fine).
    @State private var picked: [String: Int] = [:]
    @State private var installHelp: LaunchProfile?
    @State private var showsLocalSheet = false

    var body: some View {
        // Left-aligned, editorial workspace control surface: generous margins, clear typographic hierarchy,
        // no centered SaaS hero or radial glow wash.
        GeometryReader { geometry in
            ScrollView {
                content(wide: geometry.size.width >= 560)
                    .frame(maxWidth: min(860, geometry.size.width), alignment: .leading)
                    .frame(maxWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .top)
            }
            .clipped()
        }
        .sheet(item: $installHelp) { profile in InstallSheet(profile: profile) }
        .sheet(isPresented: $showsLocalSheet) { QuickLocalCLISheet(folder: folder) }
    }

    @ViewBuilder private func content(wide: Bool) -> some View {
            if model.folders.isEmpty {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        if Palette.showsPixelAvatars { FaceRow() }
                        Text("AgentWorld")
                            .font(.mono(23, .semibold))
                            .tracking(-0.4)
                            .foregroundStyle(Palette.cream)
                        Text("Run cloud and local coding agents side by side, isolated in git worktrees with shared MCP memory.")
                            .font(.mono(12.5))
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(.top, 36)
                    WelcomeWorkspaces()
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 32)
            } else {
                launcher(wide: wide)
            }
    }

    private func launcher(wide: Bool) -> some View {
            VStack(alignment: .leading, spacing: 28) {
                workspaceHeader
                    .padding(.top, 30)

                let resumable = model.resumablePanes(in: folder)
                if !resumable.isEmpty, !picking {
                    ResumeCard(folder: folder, panes: resumable)
                }

                // The CLIs you have as primary surfaces; the ones you don't sit quietly below workflows.
                let indexed = Array(sortedProfiles.enumerated())
                let installed = indexed.filter { model.executable(for: $0.element) != nil }
                let missing = indexed.filter { model.executable(for: $0.element) == nil }

                VStack(alignment: .leading, spacing: 12) {
                    launchSectionHeader
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 10)], spacing: 10) {
                        ForEach(installed, id: \.element.id) { index, profile in
                            card(profile, index: index)
                        }
                    }
                }

                if !picking, model.profiles.contains(where: { !$0.isCustom && $0.provider.isAgent && model.executable(for: $0) != nil }) {
                    WorkflowRow(folder: folder, wide: wide)
                }

                if !missing.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Available CLIs")
                            .font(.mono(11.5, .semibold))
                            .foregroundStyle(Palette.muted)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 210), spacing: 6)], spacing: 4) {
                            ForEach(missing, id: \.element.id) { index, profile in
                                card(profile, index: index)
                            }
                        }
                    }
                }

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Architectural left-aligned workspace header: title + inline actions on row 1,
    /// quiet workspace metadata directly beneath (zero kicker above heading, zero pill clutter).
    private var workspaceHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            if Palette.showsPixelAvatars { FaceRow() }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    workspaceTitleBlock
                    Spacer(minLength: 16)
                    headerActions
                }
                VStack(alignment: .leading, spacing: 12) {
                    workspaceTitleBlock
                    headerActions
                }
            }
            Rectangle().fill(Palette.border).frame(height: 1)
        }
    }

    private var workspaceTitleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.workspaceName(folder))
                .font(.mono(22, .semibold))
                .tracking(-0.45)
                .foregroundStyle(Palette.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            WorkspaceTelemetryRow(folder: folder)
        }
    }

    private var headerActions: some View {
        HStack(spacing: 8) {
            if !picking {
                GridLaunchButton(folder: folder)
                LocalCLIButton { showsLocalSheet = true }
            }
        }
    }

    private var launchSectionHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(picking ? "Select up to \(AppModel.maxPanes) sessions to tile" : "Launch session")
                    .font(.mono(11.5, .semibold))
                    .foregroundStyle(Palette.muted)
                    .fixedSize()
                Spacer(minLength: 8)
                launchControls
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(picking ? "Select up to \(AppModel.maxPanes) sessions to tile" : "Launch session")
                    .font(.mono(11.5, .semibold))
                    .foregroundStyle(Palette.muted)
                launchControls
            }
        }
    }

    @ViewBuilder private var launchControls: some View {
        if picking {
            HStack(spacing: 8) {
                Button("Cancel") {
                    picking = false
                    picked = [:]
                }
                .controlSize(.small)
                Button {
                    model.launchTogether(sortedProfiles.flatMap { Array(repeating: $0, count: picked[$0.id] ?? 0) }, in: folder)
                    picking = false
                    picked = [:]
                } label: {
                    Label("Launch \(pickedCount)", systemImage: "square.grid.2x2")
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
                .disabled(pickedCount == 0)
            }
        } else {
            HStack(spacing: 4) {
                if model.git[folder] != nil {
                    IsolateToggle()
                    WorktreeSetupButton(folder: folder)
                }
                MultiLaunchButton(maxPanes: AppModel.maxPanes) { picking = true }
            }
        }
    }

    private func card(_ profile: LaunchProfile, index: Int) -> some View {
        CLICard(profile: profile, keyboardFocus: !picking && index == model.launcherIndex, folder: folder, picking: picking, count: picked[profile.id] ?? 0,
                canAdd: pickedCount < AppModel.maxPanes, onCount: { picked[profile.id] = $0 == 0 ? nil : $0 }) {
            activate(profile)
        }
    }

    private var pickedCount: Int { picked.values.reduce(0, +) }

    /// Installed first; the rest after, in the usual order.
    private var sortedProfiles: [LaunchProfile] {
        model.launcherProfiles
    }

    private func activate(_ profile: LaunchProfile) {
        guard model.executable(for: profile) != nil else {
            installHelp = profile
            return
        }
        if picking {
            if picked[profile.id] != nil { picked[profile.id] = nil } else if pickedCount < AppModel.maxPanes { picked[profile.id] = 1 }
        } else {
            model.launch(profile, in: folder)
        }
    }
}

/// Ways to work with several agents at once. Each opens Claude with the plan
/// typed; you add the task.
struct WorkflowRow: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    var wide = true
    @AppStorage("workflowLead") private var leadID = "claude"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let leads = model.profiles.filter { !$0.isCustom && $0.provider.isAgent && model.executable(for: $0) != nil }
            let lead = leads.first { $0.provider.id == leadID } ?? leads.first
            HStack(spacing: 8) {
                Text("Workflows")
                    .font(.mono(11.5, .semibold))
                    .foregroundStyle(Palette.muted)
                    .fixedSize()
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    Text("Lead").font(.mono(11)).foregroundStyle(Palette.faint).fixedSize()
                    Menu {
                        ForEach(leads, id: \.provider.id) { item in
                            Button(item.provider.name) { leadID = item.provider.id }
                        }
                    } label: {
                        Text("\(lead?.provider.name ?? "")  ▾")
                            .font(.mono(11, .medium))
                            .foregroundStyle(Palette.cream)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.raised))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Palette.border))
                }
                .help("The CLI that runs the workflow and opens the others")
            }

            // One unified architectural strip with 1px internal hairlines instead of 3 isolated SaaS cards.
            Group {
                if wide {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(Workflow.all.enumerated()), id: \.element.id) { index, workflow in
                            if index > 0 { Rectangle().fill(Palette.border).frame(width: 1) }
                            WorkflowCell(workflow: workflow, fillHeight: true) {
                                guard let lead else { return }
                                model.launch(lead, in: folder, typing: workflow.prompt)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(Workflow.all.enumerated()), id: \.element.id) { index, workflow in
                            if index > 0 { Rectangle().fill(Palette.border).frame(height: 1) }
                            WorkflowCell(workflow: workflow, fillHeight: false) {
                                guard let lead else { return }
                                model.launch(lead, in: folder, typing: workflow.prompt)
                            }
                        }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.panel.opacity(0.65)))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.border, lineWidth: 1))
        }
    }
}

struct WorkflowCell: View {
    let workflow: Workflow
    var fillHeight = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: workflow.symbol)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(hovering ? Palette.accent : Palette.muted)
                    Text(workflow.title)
                        .font(.mono(12.5, .semibold))
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .opacity(hovering ? 0.9 : 0)
                }
                Text(workflow.summary)
                    .font(.mono(11))
                    .foregroundStyle(Palette.muted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
            .background(hovering ? Palette.hover.opacity(0.75) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressStyle(scale: 0.99))
        .onHover { hovering = $0 }
        .animation(StudioMotion.fast, value: hovering)
        .help("Opens the lead CLI with this plan typed. Add your task at the end and press return.")
    }
}

/// Quiet inline workspace telemetry directly beneath the workspace title (no floating pill chrome).
struct WorkspaceTelemetryRow: View {
    @EnvironmentObject private var model: AppModel
    let folder: String

    var body: some View {
        let git = model.git[folder]
        let changesCount = model.changes[folder]?.files.count ?? 0
        let notesCount = model.memoryNotes.count

        HStack(spacing: 14) {
            if let branch = git?.branch, !branch.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.faint)
                    Text(branch)
                        .font(.code(11, .medium))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if changesCount > 0 {
                HStack(spacing: 5) {
                    Circle().fill(Palette.warning).frame(width: 5, height: 5)
                    Text("\(changesCount) modified")
                        .font(.mono(11))
                        .monospacedDigit()
                        .fixedSize()
                        .foregroundStyle(Palette.muted)
                }
            }
            if notesCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "brain")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.faint)
                    Text("\(notesCount) memory notes")
                        .font(.mono(11))
                        .monospacedDigit()
                        .fixedSize()
                        .foregroundStyle(Palette.faint)
                }
            }
        }
    }
}

/// Quick-add button for local models (Ollama, Aider, custom CLIs) in the workspace header.
struct LocalCLIButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: 10.5, weight: .semibold))
                Text("Local / Custom").font(.mono(11.5, .medium)).lineLimit(1)
            }
            .foregroundStyle(hovering ? Palette.cream : Palette.text)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovering ? Palette.hover : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(hovering ? Palette.borderStrong : Palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressStyle(scale: 0.97))
        .onHover { hovering = $0 }
        .animation(StudioMotion.fast, value: hovering)
        .help("Add a local model CLI (Ollama, Aider, OpenCode) or custom launch profile")
    }
}

/// Fast 1-click preset sheet for adding local model CLIs or custom profiles.
struct QuickLocalCLISheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let folder: String

    @State private var name = "Ollama · Qwen 2.5 Coder"
    @State private var command = "ollama"
    @State private var args = "run qwen2.5-coder:14b"
    @State private var env = ""
    @State private var providerID = Provider.terminal.id

    private struct Preset: Identifiable {
        let id: String
        let title: String
        let detail: String
        let symbol: String
        let name: String
        let providerID: String
        let command: String
        let args: String
        let env: String
    }

    private static let presets: [Preset] = [
        Preset(id: "ollama", title: "Ollama", detail: "Local LLM via ollama run", symbol: "cpu",
               name: "Ollama · Qwen 2.5 Coder", providerID: "terminal", command: "ollama", args: "run qwen2.5-coder:14b", env: ""),
        Preset(id: "aider", title: "Aider", detail: "Git-native local/cloud pair CLI", symbol: "terminal",
               name: "Aider · Local", providerID: "terminal", command: "aider", args: "--model ollama_chat/qwen2.5-coder:14b", env: "OLLAMA_API_BASE=http://127.0.0.1:11434"),
        Preset(id: "claude-opus", title: "Claude Opus", detail: "Flagged profile for deep work", symbol: "asterisk",
               name: "Claude · Opus", providerID: "claude", command: "", args: "--model opus", env: ""),
        Preset(id: "custom", title: "Custom CLI", detail: "Any local binary or script", symbol: "chevron.left.forwardslash.chevron.right",
               name: "Custom Agent", providerID: "terminal", command: "", args: "", env: ""),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "cpu")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.accent.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Local or Custom CLI").font(.mono(14, .bold)).foregroundStyle(Palette.cream)
                    Text("Saved to ~/.config/agentworld/profiles.json — appears right in your Launcher.")
                        .font(.mono(11)).foregroundStyle(Palette.muted)
                }
                Spacer()
            }

            HStack(spacing: 8) {
                ForEach(Self.presets) { preset in
                    let selected = name == preset.name && command == preset.command
                    Button {
                        name = preset.name
                        providerID = preset.providerID
                        command = preset.command
                        args = preset.args
                        env = preset.env
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Image(systemName: preset.symbol).font(.system(size: 10.5, weight: .semibold))
                                Text(preset.title).font(.mono(11, .semibold)).lineLimit(1)
                            }
                            .foregroundStyle(selected ? Palette.accent : Palette.cream)
                            Text(preset.detail).font(.mono(9.5)).foregroundStyle(Palette.faint).lineLimit(1)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected ? Palette.selected : Palette.raised))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(selected ? Palette.accent.opacity(0.6) : Palette.border))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                field("Profile name", text: $name, placeholder: "Ollama · Qwen 2.5 Coder", mono: false)
                HStack(spacing: 10) {
                    field("Command", text: $command, placeholder: "ollama (or blank for provider default)", mono: true)
                    field("Arguments", text: $args, placeholder: "run qwen2.5-coder:14b", mono: true)
                }
                field("Environment (optional, KEY=value per line)", text: $env, placeholder: "OLLAMA_API_BASE=http://127.0.0.1:11434", mono: true)
            }

            HStack {
                if let resolved = resolvedProfile {
                    let available = model.executable(for: resolved) != nil
                    HStack(spacing: 5) {
                        Circle().fill(available ? Palette.live : Palette.warning).frame(width: 6, height: 6)
                        Text(available ? "Executable found on PATH" : "Not found on PATH yet — will appear under Available CLIs")
                            .font(.mono(10.5))
                            .foregroundStyle(available ? Palette.muted : Palette.warning)
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Profile") {
                    if let profile = resolvedProfile { save(profile, andLaunch: false) }
                }
                .disabled(resolvedProfile == nil)
                Button("Save & Launch") {
                    if let profile = resolvedProfile { save(profile, andLaunch: true) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accent)
                .keyboardShortcut(.defaultAction)
                .disabled(resolvedProfile.map { model.executable(for: $0) == nil } ?? true)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(Palette.panel)
        .preferredColorScheme(.dark)
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String, mono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.mono(10.5, .medium)).foregroundStyle(Palette.muted)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(mono ? .code(12) : .mono(12))
                .foregroundStyle(Palette.cream)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.background))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.borderStrong))
        }
    }

    private var resolvedProfile: LaunchProfile? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let provider = Provider.named(providerID) else { return nil }
        let cmd = command.trimmingCharacters(in: .whitespaces)
        var parsedEnv: [String: String] = [:]
        for line in env.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, !parts[0].isEmpty { parsedEnv[parts[0]] = parts[1] }
        }
        return LaunchProfile(name: trimmed, provider: provider, command: cmd.isEmpty ? nil : cmd,
                             args: LaunchProfile.splitArguments(args), env: parsedEnv, isCustom: true)
    }

    private func save(_ profile: LaunchProfile, andLaunch: Bool) {
        var custom = model.profiles.filter(\.isCustom)
        custom.removeAll { $0.id == profile.id }
        custom.append(profile)
        model.saveCustomProfiles(custom)
        if andLaunch {
            model.launch(profile, in: folder)
        }
        dismiss()
    }
}

/// A subtle framed crowd of the CLIs' faces above the title (when pixel characters are enabled).
struct FaceRow: View {
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(Provider.all.filter(\.isAgent).prefix(5).enumerated()), id: \.offset) { index, provider in
                FaceView(figure: provider.figure, scale: 2.6, seed: index)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(Palette.raised))
        .overlay(Capsule().stroke(Palette.cardRim, lineWidth: 1))
        .padding(.bottom, 6)
    }
}

struct MultiLaunchButton: View {
    let maxPanes: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "square.grid.2x2").font(.system(size: 10.5))
                Text("Multi-launch").font(.mono(11, .medium)).lineLimit(1)
            }
            .foregroundStyle(hovering ? Palette.cream : Palette.muted)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? Palette.hover : .clear))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(hovering ? Palette.border : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressStyle(scale: 0.97))
        .onHover { hovering = $0 }
        .animation(StudioMotion.fast, value: hovering)
        .help("Pick several CLIs (up to \(maxPanes)) to launch tiled in one tab")
    }
}

struct CLICard: View {
    @EnvironmentObject private var model: AppModel
    let profile: LaunchProfile
    /// The arrow keys are on this card: ↩ opens it.
    var keyboardFocus = false
    let folder: String
    let picking: Bool
    let count: Int
    let canAdd: Bool
    let onCount: (Int) -> Void
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let provider = profile.provider
        let ready = model.executable(for: profile) != nil
        let config = ready && provider.isAgent ? model.config(provider, in: folder) : nil
        let picked = count > 0 || keyboardFocus
        Button(action: action) {
            if ready {
                full(provider: provider, config: config, picked: picked)
            } else {
                // Not installed: borderless quiet catalog item (hover reveals surface & install affordance).
                HStack(spacing: 8) {
                    ProviderMark(provider: provider, size: 13, sleeping: true, seed: provider.id.count)
                        .opacity(hovering ? 0.95 : 0.55)
                    Text(profile.isCustom ? profile.name : provider.name)
                        .font(.mono(11.5, .medium))
                        .foregroundStyle(hovering ? Palette.cream : Palette.muted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .opacity(hovering ? 1 : 0.35)
                }
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(picked || hovering ? Palette.raised : .clear))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(picked || hovering ? Palette.border : .clear))
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(StudioPressStyle(scale: ready ? 0.988 : 0.975))
        .onHover { hovering = $0 }
        .animation(StudioMotion.fast, value: hovering)
        .help(ready ? "\(provider.tagline). Opens in a new tab in \(URL(fileURLWithPath: folder).lastPathComponent)." : "\(provider.name) isn't installed. Click to see how.")
    }

    private func full(provider: Provider, config: AgentConfiguration?, picked: Bool) -> some View {
        let activePick = count > 0
        return HStack(spacing: 13) {
                ProviderMark(provider: provider, size: 38, waving: hovering, framed: !Palette.showsPixelAvatars, seed: provider.id.count)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.showsPixelAvatars ? Palette.background : .clear))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.showsPixelAvatars ? Palette.border : .clear, lineWidth: 1))
                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 7) {
                        Text(profile.isCustom ? profile.name : provider.name)
                            .font(.mono(13.5, .semibold))
                            .foregroundStyle(Palette.cream)
                            .lineLimit(1)
                        if let modelName = config?.model.map(Format.model) {
                            Text(modelName)
                                .font(.code(9.5, .medium))
                                .foregroundStyle(Palette.muted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.white.opacity(0.05)))
                        }
                    }
                    Text(config?.model != nil ? provider.tagline : subtitle(ready: true, config: config))
                        .font(.mono(11))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                    if let config {
                        Text("\(config.skills.count) skills, \(config.mcpServers.count) MCP" + (config.customAgents.isEmpty ? "" : ", \(config.customAgents.count) agents"))
                            .font(.mono(10.5))
                            .monospacedDigit()
                            .foregroundStyle(Palette.faint)
                    }
                }
                Spacer(minLength: 0)
                if picking {
                    if count > 0 {
                        HStack(spacing: 6) {
                            CountButton(symbol: "minus") { onCount(count - 1) }
                            Text("×\(count)").font(.mono(12, .bold)).foregroundStyle(Palette.live).frame(minWidth: 22)
                            CountButton(symbol: "plus") { onCount(count + 1) }.disabled(!canAdd).opacity(canAdd ? 1 : 0.3)
                        }
                    } else {
                        Image(systemName: "circle").foregroundStyle(Palette.faint).font(.system(size: 16))
                    }
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(hovering ? Palette.cream : Palette.faint)
                        .opacity(hovering || keyboardFocus ? 0.9 : 0.3)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 80, maxHeight: 80, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(activePick ? Palette.selected : hovering ? Palette.hover : Palette.raised))
            .overlay {
                if activePick {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.accent.opacity(0.75), lineWidth: 1.5)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.borderStrong, lineWidth: 1)
                } else if keyboardFocus {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.accent.opacity(0.55), lineWidth: 1)
                } else {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.border, lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
    }

    private func subtitle(ready: Bool, config: AgentConfiguration?) -> String {
        if profile.isCustom { return ([profile.executable] + profile.args).joined(separator: " ") }
        guard ready else { return "not installed" }
        return config?.model.map(Format.model) ?? profile.provider.tagline
    }
}


struct CountButton: View {
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Palette.cream)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Palette.hover))
        }
        .buttonStyle(.plain)
    }
}

struct InstallSheet: View {
    @Environment(\.dismiss) private var dismiss
    let profile: LaunchProfile

    var body: some View {
        let provider = profile.provider
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ProviderMark(provider: provider, size: 44, sleeping: true, framed: !Palette.showsPixelAvatars)
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(provider.name) isn't installed").font(.mono(15, .bold)).foregroundStyle(Palette.cream)
                    Text(provider.tagline).font(.mono(11.5)).foregroundStyle(Palette.muted)
                }
            }
            if let hint = provider.installHint {
                Text("Install it from a terminal:").font(.mono(11.5)).foregroundStyle(Palette.muted)
                HStack {
                    Text(hint).font(.mono(12)).foregroundStyle(Palette.cream).textSelection(.enabled)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(hint, forType: .string)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.terminalBackground))
            } else {
                Text("Install it following its official docs; AgentWorld looks for the `\(profile.executable)` command.")
                    .font(.mono(11.5)).foregroundStyle(Palette.muted)
            }
            Text("Once installed, it shows up ready here (reopen the app if it doesn't).")
                .font(.mono(10.5)).foregroundStyle(Palette.faint)
            HStack {
                Spacer()
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480)
        .background(Palette.panel)
    }
}

/// The quick way to open several: hover the boxes to pick how many (and in
/// what shape), click, and they open tiled like that.
struct GridLaunchButton: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    @State private var showing = false
    @State private var hovering = false

    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.grid.3x3.fill").font(.system(size: 10.5))
                Text("Grid").font(.mono(11.5, .semibold))
            }
            .foregroundStyle(hovering || showing ? Palette.cream : Palette.accent)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hovering || showing ? Palette.accent.opacity(0.2) : Palette.accent.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.accent.opacity(hovering || showing ? 0.55 : 0.3)))
            .contentShape(Rectangle())
        }
        .buttonStyle(StudioPressStyle(scale: 0.97))
        .onHover { hovering = $0 }
        .animation(StudioMotion.fast, value: hovering)
        .help("Open several terminals at once, tiled (up to 3×3)")
        .popover(isPresented: $showing, arrowEdge: .bottom) {
            GridPicker(folder: folder) { showing = false }.environmentObject(model)
        }
    }
}

struct GridPicker: View {
    @EnvironmentObject private var model: AppModel
    let folder: String
    let done: () -> Void
    @AppStorage("gridProfile") private var profileID = ""
    /// Rows × columns under the mouse.
    @State private var shape: (rows: Int, columns: Int)?

    private static let side = 3
    private static let cell: CGFloat = 26

    var body: some View {
        let installed = model.launcherProfiles.filter { model.executable(for: $0) != nil }
        let profile = installed.first { $0.id == profileID } ?? installed.first { $0.provider.isAgent } ?? installed.first
        VStack(alignment: .leading, spacing: 12) {
            Picker("Open", selection: Binding(get: { profile?.id ?? "" }, set: { profileID = $0 })) {
                ForEach(installed) { item in
                    Text(item.isCustom ? item.name : item.provider.name).tag(item.id)
                }
            }
            .font(.mono(11.5))
            .fixedSize()
            VStack(spacing: 4) {
                ForEach(0..<Self.side, id: \.self) { row in
                    HStack(spacing: 4) {
                        ForEach(0..<Self.side, id: \.self) { column in
                            let lit = shape.map { row < $0.rows && column < $0.columns } ?? false
                            RoundedRectangle(cornerRadius: 4)
                                .fill(lit ? Palette.accent.opacity(0.85) : Palette.raised)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(lit ? Color.clear : Palette.border))
                                .frame(width: Self.cell, height: Self.cell)
                                .contentShape(Rectangle())
                                .onHover { inside in if inside { shape = (row + 1, column + 1) } }
                                .onTapGesture {
                                    guard let profile else { return }
                                    model.launchGrid(profile, rows: row + 1, columns: column + 1, in: folder)
                                    done()
                                }
                        }
                    }
                }
            }
            Text(caption(profile))
                .font(.mono(10.5))
                .foregroundStyle(shape == nil ? Palette.faint : Palette.text)
                .frame(width: Self.cell * 3 + 8 + 80, alignment: .leading)
        }
        .padding(14)
        .background(Palette.panel)
    }

    private func caption(_ profile: LaunchProfile?) -> String {
        guard let shape else { return "Hover to choose, click to open" }
        let count = shape.rows * shape.columns
        let name = profile.map { $0.isCustom ? $0.name : $0.provider.shortName } ?? "terminals"
        return "\(count) × \(name) · \(shape.columns) wide, \(shape.rows) tall"
    }
}
