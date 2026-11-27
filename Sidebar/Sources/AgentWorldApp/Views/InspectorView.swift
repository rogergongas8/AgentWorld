import AgentWorldArt
import AgentWorldKit
import SwiftUI

/// The right panel: the stage (the CLI and its crew, acting out what they
/// do), then one section at a time — Crew, Skills, Tools, Tips — as a list
/// you can walk with the keyboard (⌘E, arrows, return). Rows have fixed
/// heights and the stage never changes size, so nothing jumps.
struct InspectorView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var panel: PanelNavigator
    let session: TerminalSession?
    let folder: String

    var body: some View {
        let provider = model.panelProvider
        let config = model.config(provider, in: folder)
        // A plain shell can't take "use this": show the kit, no actions.
        let agentSession = session?.provider.isAgent == true ? session : nil
        let items = model.panelItems(panel.section)
        VStack(spacing: 0) {
            PanelStage(panel: panel, session: session, agents: config.agents)
                .padding([.horizontal, .top], 12)
            SectionBar(panel: panel, config: config, tipCount: panel.section == .tips ? items.count : nil,
                       session: agentSession, provider: provider)
                .padding(.horizontal, 12)
                .padding(.top, 12)
            if panel.section == .crew || panel.section == .skills {
                CLIFilter(panel: panel, counts: model.cliCounts(panel.section))
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                OriginFilter(panel: panel, counts: model.originCounts(panel.section))
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                if panel.section == .skills {
                    SkillWeightNote(provider: model.panelProvider, folder: model.selectedFolder)
                        .padding(.horizontal, 14)
                        .padding(.top, 5)
                }
            }
            if panel.section == .changes {
                MiniMap().padding(.horizontal, 12).padding(.top, 8)
                PullRequestCard(folder: model.selectedFolder).padding(.horizontal, 12).padding(.top, 8)
                WorktreeList(folder: model.selectedFolder).padding(.horizontal, 12).padding(.top, 8)
            }
            if panel.searching || !panel.query.isEmpty {
                PanelSearchField(panel: panel)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }
            Rectangle().fill(Palette.border).frame(height: 1).padding(.top, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        rows(items, config: config, session: agentSession, provider: provider)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                }
                .onChange(of: panel.selection) { selection in
                    if items.indices.contains(selection) { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(items[selection].id) } }
                }
            }
            KeyHintBar(panel: panel)
        }
        .overlay(alignment: .leading) {
            // Where the keys go: a bar down the edge while the panel has them.
            if panel.isFocused { Rectangle().fill(Palette.accent.opacity(0.45)).frame(width: 1) }
        }
    }

    @ViewBuilder
    private func rows(_ items: [PanelItem], config: AgentConfiguration, session: TerminalSession?, provider: Provider) -> some View {
        if items.isEmpty {
            if panel.query.isEmpty {
                EmptySection(section: panel.section, provider: provider)
            } else {
                Text("Nothing here matches \"\(panel.query)\".")
                    .font(.mono(11)).foregroundStyle(Palette.faint).padding(12)
            }
        }
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if let key = item.originKey, index == 0 || items[index - 1].originKey != key {
                OriginHeader(key: key, count: items.filter { $0.originKey == key }.count, project: model.workspaceName(model.selectedFolder),
                             showsCLI: model.installedAgentProviders.count > 1)
                    .padding(.top, index == 0 ? 2 : 14)
                    .padding(.bottom, 3)
            }
            PanelRow(panel: panel, item: item, index: index, config: config, session: session, provider: item.provider ?? provider)
                .id(item.id)
        }
    }

}

// MARK: - Section bar

struct SectionBar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var panel: PanelNavigator
    let config: AgentConfiguration
    let tipCount: Int?
    let session: TerminalSession?
    let provider: Provider

    var body: some View {
        HStack(spacing: 4) {
            // The tabs scroll sideways when the panel is narrow, so the search and
            // "+" buttons beside them are never pushed out of view (and "Crew" is
            // never clipped at the edge). The selected tab is kept in view.
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(PanelNavigator.Section.allCases) { section in
                            let selected = panel.section == section
                            Button {
                                panel.section = section
                            } label: {
                                HStack(spacing: 2.5) {
                                    Text(section.title)
                                    // Counts on the tab you're in, or on all of them while
                                    // searching, where they say where the matches are.
                                    if selected || !panel.query.isEmpty, let count = count(section) {
                                        Text("\(count)")
                                            .font(.code(8.5, .medium))
                                            .foregroundStyle(count == 0 && !panel.query.isEmpty ? Palette.faint.opacity(0.5) : Palette.muted)
                                    }
                                }
                                .font(.mono(10.5, selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Palette.cream : Palette.muted)
                                .fixedSize()
                                .padding(.horizontal, 5)
                                .padding(.vertical, 4.5)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? Palette.selected : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(section.rawValue)
                            .help("\(section.title) (\(section.rawValue + 1) while the panel has the keys)")
                        }
                    }
                }
                // The right edge fades, so a tab cut by it reads as "more this way".
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.96),
                                             .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .onChange(of: panel.section) { section in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(section.rawValue) }
                }
            }
            HStack(spacing: 2) {
                ChromeButton(symbol: "magnifyingglass", active: panel.searching, help: "Search agents, skills and tools (\(Keys.find.label); again to close)") {
                    if panel.searching { panel.stopSearching() } else { model.searchPanel() }
                }
                if panel.section == .changes, model.changes[model.selectedFolder]?.files.isEmpty == false {
                    DiscardMenu(folder: model.selectedFolder)
                    ChromeButton(symbol: "smallcircle.filled.circle", help: "Commit these changes (\(Keys.commit.label))") { model.showsCommit = true }
                }
                if panel.section == .changes, let session, model.changes[model.selectedFolder]?.files.isEmpty == false {
                    ChromeButton(symbol: "checkmark.seal", help: "Ask \(session.label) to review these changes") {
                        model.leavePanel()
                        session.type("Review the uncommitted changes in this repository (git diff) and point out bugs or anything to fix before I commit.")
                    }
                }
                if panel.section == .crew || panel.section == .skills, panel.query.isEmpty {
                    NewKitItemButton(kind: panel.section == .crew ? "agent" : "skill", session: session, provider: provider,
                                     config: config, isPresented: $panel.creating)
                }
            }
            .fixedSize()
        }
        .frame(height: 30)
    }

    private func count(_ section: PanelNavigator.Section) -> Int? {
        if !panel.query.isEmpty { return model.panelItems(section).count }
        switch section {
        case .crew: return config.agents.count
        case .skills: return config.skills.count
        case .tools: return config.mcpServers.count + config.plugins.count + config.commands.count
        case .changes: return model.changes[model.selectedFolder]?.files.count
        case .memory: return model.workspaceMemory.count
        case .tips: return nil
        }
    }
}

/// The panel's search, typed through the key router so the arrows and ↩
/// keep moving through the results.
struct PanelSearchField: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var panel: PanelNavigator

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.muted)
            HStack(spacing: 1) {
                if panel.query.isEmpty, panel.searching {
                    Caret()
                    Text("type to filter").foregroundStyle(Palette.faint)
                } else {
                    Text(panel.query).foregroundStyle(Palette.cream)
                    if panel.searching { Caret() }
                }
            }
            .font(.mono(11.5))
            .lineLimit(1)
            Spacer(minLength: 4)
            Button { panel.stopSearching() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.faint)
            }
            .buttonStyle(.plain)
            .help("Clear the search (esc)")
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(Palette.background))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(panel.searching ? Palette.accent.opacity(0.35) : Palette.border))
        .contentShape(Rectangle())
        .onTapGesture { model.searchPanel() }
    }
}

/// A blinking text cursor.
struct Caret: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            Rectangle()
                .fill(Palette.accent)
                .frame(width: 1.5, height: 13)
                .opacity(Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0 ? 1 : 0)
        }
    }
}

// MARK: - Rows

/// One row, the same height whatever it holds; selected by keyboard or click.
struct PanelRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var panel: PanelNavigator
    let item: PanelItem
    let index: Int
    let config: AgentConfiguration
    let session: TerminalSession?
    let provider: Provider
    @State private var hovering = false

    private var isChange: Bool {
        if case .change = item { return true }
        return false
    }

    var body: some View {
        let selected = panel.selection == index
        HStack(alignment: .center, spacing: 10) {
            icon.frame(width: 32, alignment: .center)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.mono(12, .semibold)).foregroundStyle(titleColor).lineLimit(1)
                    Spacer(minLength: 4)
                    if !badge.isEmpty {
                        Text(badge)
                            .font(.code(9, .medium))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.05)))
                    }
                }
                Text(subtitle).font(.mono(10.5)).foregroundStyle(Palette.muted).lineLimit(1)
                    // A file's folder is cut from the front: the last folders say the most.
                    .truncationMode(isChange ? .head : .tail)
                if let extra {
                    Text(extra).font(.mono(10)).foregroundStyle(extraColor).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: extra == nil ? 46 : 58)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(selected && panel.isFocused ? Palette.selected : hovering ? Palette.hover : .clear))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(selected && panel.isFocused ? Palette.borderStrong : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        // Double click uses it, right there in the terminal you're in; one click shows its card.
        .onTapGesture(count: 2) {
            panel.selection = index
            panel.openDetail = nil
            (use ?? { model.activate(item, detail: false) })()
        }
        .onTapGesture {
            panel.selection = index
            model.activate(item, detail: true)
        }
        .popover(isPresented: detailBinding, arrowEdge: .leading) {
            if let kitItem = item.kitItem {
                KitDetailCard(item: kitItem, session: session, provider: provider, use: use, isPresented: detailBinding,
                              startEditing: panel.editing)
                    .environmentObject(model)
            }
        }
        .help(help)
    }

    private var detailBinding: Binding<Bool> {
        Binding(get: { panel.openDetail == item.id },
                set: { if !$0, panel.openDetail == item.id { panel.openDetail = nil } })
    }

    private var use: (() -> Void)? {
        switch item {
        case .agent: { model.activate(item, detail: false) }
        // A skill of another CLI opens that CLI beside you, so it is always usable.
        case .skill: { model.activate(item, detail: false) }
        case .command: session == nil ? nil : { model.activate(item, detail: false) }
        default: nil
        }
    }

    // MARK: Content

    @ViewBuilder private var icon: some View {
        switch item {
        case .agent(let agent):
            let working = session?.store?.runningSubagents.contains { $0.type == agent.name || $0.type.hasSuffix(":" + agent.name) } ?? false
            FaceView(figure: .crew(CharacterLook(name: agent.name)), scale: 2.5, waving: hovering || panel.openDetail == item.id,
                     busy: working, seed: agent.name.count)
                .frame(width: 32, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.background))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.border, lineWidth: 1))
        case .skill(let skill):
            let tint = Color(rgb: Icon.color(for: skill.name))
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Palette.background)
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.border, lineWidth: 1))
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(tint.opacity(0.9))
            }
            .frame(width: 28, height: 28)
        case .server:
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.mcp.opacity(0.12))
                Image(systemName: "powerplug.fill").font(.system(size: 11)).foregroundStyle(Palette.mcp)
            }
            .frame(width: 28, height: 28)
        case .plugin:
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.accent.opacity(0.12))
                Image(systemName: "puzzlepiece.extension.fill").font(.system(size: 11)).foregroundStyle(Palette.accent)
            }
            .frame(width: 28, height: 28)
        case .command:
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.warning.opacity(0.12))
                Text("/").font(.code(13, .bold)).foregroundStyle(Palette.warning)
            }
            .frame(width: 28, height: 28)
        case .change(let change):
            ChangeBadge(kind: change.kind)
        case .note(let note):
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.background)
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.border, lineWidth: 1))
                Image(systemName: note.isGlobal ? "globe" : "note.text").font(.system(size: 11)).foregroundStyle(note.isGlobal ? Palette.accent : Palette.muted)
            }
            .frame(width: 28, height: 28)
        case .tip:
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Palette.warning.opacity(0.12))
                Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Palette.warning)
            }
            .frame(width: 28, height: 28)
        }
    }

    private var title: String {
        switch item {
        case .agent(let agent): agent.name
        case .skill(let skill): skill.name
        case .server(let server): server.name
        case .plugin(let plugin): plugin.name
        case .command(let command): "/" + command.qualifiedName
        case .change(let change): change.name
        case .note(let note): note.name
        case .tip(let tip):
            switch tip.kind {
            case .agent: "Use the \(tip.name) agent"
            case .skill, .command: "/" + tip.name
            }
        }
    }

    private var titleColor: Color {
        switch item {
        case .change(let change): change.kind == .deleted ? Palette.muted : Palette.cream
        default: Palette.cream
        }
    }

    private var badge: String {
        switch item {
        case .agent(let agent): agent.model ?? ""
        case .skill(let skill): skill.category.title
        case .server(let server): server.transport
        case .plugin(let plugin): plugin.version.map { "v" + $0 } ?? ""
        case .command(let command): command.plugin ?? ""
        case .change(let change): [change.added.map { "+\($0)" }, change.removed.flatMap { $0 > 0 ? "−\($0)" : nil }]
            .compactMap { $0 }.joined(separator: " ")
        case .note(let note): note.isGlobal ? "global" : ""
        case .tip: ""
        }
    }

    private var subtitle: String {
        switch item {
        case .agent(let agent):
            if let working = session?.store?.runningSubagents.first(where: { $0.type == agent.name || $0.type.hasSuffix(":" + agent.name) }) {
                return "● " + (working.state.action ?? "working")
            }
            return agent.description.map(SkillCategory.summarize) ?? "no description"
        case .skill(let skill): return skill.summary ?? "no description"
        case .server(let server): return "\(provider.shortName) can use its tools · \(server.scope.rawValue)"
        case .plugin(let plugin): return plugin.description ?? pluginContents(plugin)
        case .command(let command): return command.description ?? "a slash command"
        case .change(let change):
            return change.folder.isEmpty ? change.kind.rawValue : change.folder
        case .note(let note): return note.description
        case .tip(let tip):
            switch tip.kind {
            case .agent: return config.agents.first { $0.qualifiedName == tip.name }?.description.map(SkillCategory.summarize) ?? ""
            case .skill: return config.skills.first { $0.qualifiedName == tip.name }?.summary ?? ""
            case .command: return config.commands.first { $0.qualifiedName == tip.name }?.description ?? ""
            }
        }
    }

    private var extra: String? {
        switch item {
        case .agent(let agent): return agent.skills.isEmpty ? nil : "carries " + agent.skills.joined(separator: ", ")
        case .plugin(let plugin): return plugin.description == nil ? nil : pluginContents(plugin)
        case .tip(let tip): return "fits: " + tip.reasons.joined(separator: " · ")
        case .change(let change):
            let who = model.sessions(touching: change.path, in: model.selectedFolder).map(\.label)
            return [who.isEmpty ? nil : "by " + who.joined(separator: ", "), model.impactNote(for: change)]
                .compactMap { $0 }.joined(separator: " · ").nilIfEmpty
        case .note(let note):
            let who = note.agents.map { Provider.named($0)?.shortName ?? $0 }
            return (who.isEmpty ? "" : "by " + who.joined(separator: ", ") + " · ") + note.updated.formatted(.relative(presentation: .named))
        default: return nil
        }
    }

    private var extraColor: Color {
        if case .change = item { return Palette.accent.opacity(0.9) }
        return Palette.faint
    }

    private func pluginContents(_ plugin: PluginDefinition) -> String {
        var parts: [String] = []
        if !plugin.skills.isEmpty { parts.append("\(plugin.skills.count) skills") }
        if !plugin.agents.isEmpty { parts.append("\(plugin.agents.count) agents") }
        if !plugin.commands.isEmpty { parts.append("\(plugin.commands.count) commands") }
        if !plugin.mcpServers.isEmpty { parts.append("\(plugin.mcpServers.count) MCP") }
        return parts.isEmpty ? "plugin" : parts.joined(separator: " · ")
    }

    private var help: String {
        switch item {
        case .agent, .skill: "Click (or ↩) for its card: what it does, use it, change it."
        case .tip: "Click to type it into the terminal."
        case .command: "Click to type it into the terminal."
        case .change: "Click (or ↩) for its diff; u types its path into the terminal; m shows it on the map."
        case .note: "Click (or ↩) to read it; u mentions it in the terminal."
        case .server: "An MCP server: tools from another service the CLI can call."
        case .plugin: "A plugin: a bundle of skills, agents, commands or servers."
        }
    }
}

struct EmptySection: View {
    let section: PanelNavigator.Section
    let provider: Provider

    var body: some View {
        Text(text)
            .font(.mono(11))
            .foregroundStyle(Palette.faint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
    }

    private var text: String {
        switch section {
        case .crew: "No agents yet. \"+ New\" describes one and \(provider.shortName) writes it."
        case .skills: "No skills yet. \"+ New\" describes one and \(provider.shortName) writes it."
        case .tools: "No MCP servers, plugins or commands for \(provider.shortName) here."
        case .changes: "No uncommitted changes. What your agents edit shows up here, with who did it."
        case .memory: "No notes yet. Agents write what they learn here (agentworld-ctl memory, or its MCP tools); every CLI reads it."
        case .tips: "Tips show up as you work: they follow what you ask."
        }
    }
}

// MARK: - Key hints

/// What the keys do right now, at the foot of the panel.
struct KeyHintBar: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var panel: PanelNavigator

    var body: some View {
        HStack(spacing: 10) {
            if panel.isFocused, panel.searching {
                hint("type", "filter")
                hint("↑↓", "move")
                hint("↩", "open")
                hint("esc", "clear")
            } else if panel.isFocused {
                // The rest (e, n, 1-5) are on the ⌘/ sheet.
                hint("↑↓", "move")
                hint("↩", "open")
                hint("u", "use")
                hint("/", "search")
                hint("esc", "back")
            } else {
                Button {
                    model.enterPanel()
                } label: {
                    HStack(spacing: 10) {
                        hint("⌃Tab", "switch terminal")
                        hint("⌘1-9", "tabs")
                        hint(Keys.shortcuts.label, "all keys")
                    }
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Palette.background.opacity(0.6))
        .overlay(alignment: .top) { Rectangle().fill(Palette.border).frame(height: 1) }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Keycap(text: key)
            Text(label).font(.mono(9.5)).foregroundStyle(Palette.muted).fixedSize()
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
