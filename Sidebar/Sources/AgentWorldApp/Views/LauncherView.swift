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

    var body: some View {
        // Centered in the window when it fits, scrolling when it doesn't.
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                RadialGradient(colors: [Palette.accent.opacity(0.06), .clear], center: UnitPoint(x: 0.5, y: 0.08), startRadius: 10, endRadius: 420)
                    .allowsHitTesting(false)
                ScrollView {
                    content.frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
            }
        }
        .sheet(item: $installHelp) { profile in InstallSheet(profile: profile) }
    }

    @ViewBuilder private var content: some View {
            if model.folders.isEmpty {
                VStack(spacing: 22) {
                    VStack(spacing: 6) {
                        FaceRow()
                        (Text("Welcome to ").foregroundColor(Palette.cream) + Text("AgentWorld").foregroundColor(Palette.accent))
                            .font(.mono(22, .bold))
                        Text("Your agent CLIs, side by side, in the projects you work on.")
                            .font(.mono(12))
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(.top, 34)
                    WelcomeWorkspaces()
                        .frame(maxWidth: 1000)
                        .padding(.horizontal, 28)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 30)
            } else {
                launcher
            }
    }

    private var launcher: some View {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    FaceRow()
                    (Text("Start coding in ").foregroundColor(Palette.cream) + Text(model.workspaceName(folder)).foregroundColor(Palette.accent))
                        .font(.mono(24, .bold))
                        .tracking(-0.4)
                    Text(picking ? "Pick up to \(AppModel.maxPanes) agents (repeats are fine) to launch tiled in one tab."
                                 : "Pick an agent to open a real terminal session in this workspace.")
                        .font(.mono(12))
                        .foregroundStyle(Palette.muted)
                }
                .padding(.top, 36)

                let resumable = model.resumablePanes(in: folder)
                if !resumable.isEmpty, !picking {
                    ResumeCard(folder: folder, panes: resumable)
                        .frame(maxWidth: 820)
                        .padding(.horizontal, 28)
                }

                // The CLIs you have as full cards; the ones you don't sit calmly below workflows.
                let indexed = Array(sortedProfiles.enumerated())
                let installed = indexed.filter { model.executable(for: $0.element) != nil }
                let missing = indexed.filter { model.executable(for: $0.element) == nil }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280, maximum: 420), spacing: 12)], spacing: 12) {
                    ForEach(installed, id: \.element.id) { index, profile in
                        card(profile, index: index)
                    }
                }
                .frame(maxWidth: 820)
                .padding(.horizontal, 28)

                HStack(spacing: 8) {
                    if picking {
                        Button("Cancel") {
                            picking = false
                            picked = [:]
                        }
                        .controlSize(.regular)
                        Button {
                            model.launchTogether(sortedProfiles.flatMap { Array(repeating: $0, count: picked[$0.id] ?? 0) }, in: folder)
                            picking = false
                            picked = [:]
                        } label: {
                            Label("Launch \(pickedCount) together", systemImage: "square.grid.2x2")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Palette.accent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(pickedCount == 0)
                    } else {
                        GridLaunchButton(folder: folder)
                        if model.git[folder] != nil {
                            IsolateToggle()
                            WorktreeSetupButton(folder: folder)
                        }
                        MultiLaunchButton(maxPanes: AppModel.maxPanes) { picking = true }
                    }
                }

                if !picking, model.profiles.contains(where: { !$0.isCustom && $0.provider.isAgent && model.executable(for: $0) != nil }) {
                    WorkflowRow(folder: folder)
                        .frame(maxWidth: 820)
                        .padding(.horizontal, 28)
                        .padding(.top, 4)
                }

                if !missing.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionTitle(title: "Available CLIs · click to install", color: Palette.faint)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155, maximum: 220), spacing: 8)], spacing: 8) {
                            ForEach(missing, id: \.element.id) { index, profile in
                                card(profile, index: index)
                            }
                        }
                    }
                    .frame(maxWidth: 820)
                    .padding(.horizontal, 28)
                    .padding(.top, 4)
                }

                Spacer().frame(height: 32)
            }
            .frame(maxWidth: .infinity)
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
    @AppStorage("workflowLead") private var leadID = "claude"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let leads = model.profiles.filter { !$0.isCustom && $0.provider.isAgent && model.executable(for: $0) != nil }
            let lead = leads.first { $0.provider.id == leadID } ?? leads.first
            SectionTitle(title: "Workflows · agents working together", color: Palette.muted, trailing: AnyView(
                HStack(spacing: 6) {
                    Text("Led by").font(.mono(11)).foregroundStyle(Palette.faint)
                    Menu {
                        ForEach(leads, id: \.provider.id) { item in
                            Button(item.provider.name) { leadID = item.provider.id }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(lead?.provider.name ?? "").font(.mono(11, .medium)).foregroundStyle(Palette.cream)
                            Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Palette.faint)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.raised))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Palette.border))
                }
                .help("The CLI that runs the workflow and opens the others")
            ))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 12)], spacing: 12) {
                ForEach(Workflow.all) { workflow in
                    WorkflowCard(workflow: workflow) {
                        guard let lead else { return }
                        model.launch(lead, in: folder, typing: workflow.prompt)
                    }
                }
            }
        }
    }
}

struct WorkflowCard: View {
    let workflow: Workflow
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: workflow.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.accent.opacity(0.12)))
                    Text(workflow.title)
                        .font(.mono(13, .semibold))
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .opacity(hovering ? 1 : 0)
                }
                Text(workflow.summary)
                    .font(.mono(11))
                    .foregroundStyle(Palette.muted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(hovering ? Palette.hover : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(hovering ? Palette.borderStrong : Palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .help("Opens the lead CLI with this plan typed. Add your task at the end and press return.")
    }
}

/// A subtle framed crowd of the CLIs' faces above the title.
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
            HStack(spacing: 6) {
                Image(systemName: "square.grid.2x2").font(.system(size: 11.5))
                Text("Multi-launch").font(.mono(11.5, .medium)).lineLimit(1)
            }
            .foregroundStyle(hovering ? Palette.cream : Palette.muted)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Palette.hover : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(hovering ? Palette.borderStrong : Palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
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
                // Not installed: a quiet chip below workflows, never competing with installed CLIs.
                HStack(spacing: 9) {
                    FaceView(figure: provider.figure, scale: 2.0, sleeping: true, seed: provider.id.count)
                        .opacity(hovering ? 0.95 : 0.6)
                    Text(profile.isCustom ? profile.name : provider.name)
                        .font(.mono(11.5, .medium))
                        .foregroundStyle(hovering ? Palette.cream : Palette.muted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 11.5))
                        .foregroundStyle(hovering ? Palette.cream : Palette.faint)
                }
                .padding(.horizontal, 11)
                .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(picked || hovering ? Palette.raised : Palette.panel.opacity(0.7)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(picked || hovering ? Palette.borderStrong : Palette.border))
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .help(ready ? "\(provider.tagline). Opens in a new tab in \(URL(fileURLWithPath: folder).lastPathComponent)." : "\(provider.name) isn't installed. Click to see how.")
    }

    private func full(provider: Provider, config: AgentConfiguration?, picked: Bool) -> some View {
        let activePick = count > 0
        return HStack(spacing: 14) {
                FaceView(figure: provider.figure, scale: 3.2, waving: hovering, seed: provider.id.count)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.background))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.border, lineWidth: 1))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(profile.isCustom ? profile.name : provider.name)
                            .font(.mono(14, .semibold))
                            .foregroundStyle(Palette.cream)
                            .lineLimit(1)
                        if let modelName = config?.model.map(Format.model) {
                            Text(modelName)
                                .font(.code(9.5, .medium))
                                .foregroundStyle(Palette.muted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.white.opacity(0.05)))
                        }
                    }
                    Text(config?.model != nil ? provider.tagline : subtitle(ready: true, config: config))
                        .font(.mono(11))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                    if let config {
                        Text("\(config.skills.count) skills · \(config.mcpServers.count) MCP" + (config.customAgents.isEmpty ? "" : " · \(config.customAgents.count) agents"))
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
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hovering ? Palette.cream : Palette.faint)
                        .opacity(hovering || keyboardFocus ? 0.9 : 0.35)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 88, maxHeight: 88, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(activePick ? Palette.selected : hovering ? Palette.hover : Palette.raised))
            .overlay {
                if activePick {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.accent.opacity(0.75), lineWidth: 1.5)
                } else if hovering {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.accent.opacity(0.5), lineWidth: 1)
                } else if keyboardFocus {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.borderStrong, lineWidth: 1)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.cardRim, lineWidth: 1)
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
                FaceView(figure: provider.figure, scale: 4, sleeping: true)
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
            HStack(spacing: 6) {
                Image(systemName: "square.grid.3x3.fill").font(.system(size: 11.5))
                Text("Grid").font(.mono(11.5, .semibold))
            }
            .foregroundStyle(hovering || showing ? Palette.cream : Palette.accent)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering || showing ? Palette.hover : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(hovering || showing ? Palette.borderStrong : Palette.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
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
