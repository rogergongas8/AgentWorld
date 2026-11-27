import AgentWorldArt
import AgentWorldKit
import SwiftUI

/// Where a skill or agent comes from, in words anyone can place: in this project's own
/// `.claude` folder, in yours (`~/.claude`, every project), in a plugin, or built into the CLI.
enum Origin: Int, CaseIterable, Identifiable {
    case project, user, plugin, builtin

    var id: Int { rawValue }

    init(_ scope: ConfigScope) {
        switch scope {
        case .project, .local: self = .project
        case .user: self = .user
        case .plugin: self = .plugin
        case .builtin: self = .builtin
        }
    }

    var title: String {
        switch self {
        case .project: "This project"
        case .user: "Yours"
        case .plugin: "Plugins"
        case .builtin: "Built in"
        }
    }

    var symbol: String {
        switch self {
        case .project: "folder.fill"
        case .user: "person.crop.circle.fill"
        case .plugin: "puzzlepiece.extension.fill"
        case .builtin: "sparkles"
        }
    }

    var color: Color {
        switch self {
        case .project: Palette.agent
        case .user: Color(rgb: Theme.color(for: .read))
        case .plugin: Palette.mcp
        case .builtin: Palette.muted
        }
    }

    /// One line on what it means, for tooltips.
    var meaning: String {
        switch self {
        case .project: "Lives in this project's .claude folder: only here, and shared with whoever gets the repository."
        case .user: "Lives in your own ~/.claude folder: yours in every project."
        case .plugin: "Comes with an installed plugin."
        case .builtin: "Ships with the CLI itself."
        }
    }

    /// Where the files are, next to a group's name.
    func location(project: String, folder: String = ".claude") -> String {
        switch self {
        case .project: "\(project)/\(folder)"
        case .user: "~/\(folder)"
        case .plugin: "plugin"
        case .builtin: ""
        }
    }
}

/// What groups items in the list: the origin, and for plugins, which plugin.
struct OriginKey: Equatable {
    let origin: Origin
    let plugin: String?
    /// The CLI (a provider id): each CLI's skills sit under their own heading.
    var cli: String? = nil

    var title: String { origin == .plugin ? (plugin ?? "Plugin") : origin.title }
}

extension Provider {
    /// The folder in your home (and in a project) where this CLI keeps its skills, agents and settings.
    var configFolder: String {
        switch kind {
        case .claude: ".claude"
        case .codex: ".codex"
        case .gemini: ".gemini"
        case .kimi: ".kimi"
        case .grok: ".grok"
        case .opencode: ".opencode"
        case .cursor: ".cursor"
        case .kiro: ".kiro"
        case .terminal: ""
        }
    }
}

extension PanelItem {
    /// Skills and agents have an origin; the rest of the panel's items don't.
    var originKey: OriginKey? {
        switch self {
        case .agent(let agent): OriginKey(origin: Origin(agent.scope), plugin: agent.plugin, cli: agent.cli)
        case .skill(let skill): OriginKey(origin: Origin(skill.scope), plugin: skill.plugin, cli: skill.cli)
        default: nil
        }
    }
}

/// A group's title in the list.
struct OriginHeader: View {
    let key: OriginKey
    let count: Int
    let project: String
    /// Several CLIs are listed together: say which one this group is.
    var showsCLI = false

    var body: some View {
        let provider = key.cli.flatMap(Provider.named)
        HStack(spacing: 6) {
            Image(systemName: key.origin.symbol).font(.system(size: 10)).foregroundStyle(key.origin.color)
            Text(key.title).font(.mono(11, .semibold)).foregroundStyle(Palette.text)
            if showsCLI, let provider {
                Text("· \(provider.shortName)").font(.mono(11)).foregroundStyle(Palette.muted)
            }
            Text("\(count)").font(.mono(10)).foregroundStyle(Palette.faint)
            Spacer(minLength: 6)
            let location = key.origin.location(project: project, folder: provider?.configFolder ?? ".claude")
            if !location.isEmpty {
                Text(location).font(.mono(10)).foregroundStyle(Palette.faint).lineLimit(1).truncationMode(.head)
            }
        }
        .padding(.horizontal, 8)
        .help(key.origin.meaning)
    }
}

/// "All · This project · Yours · Plugins · Built in", with how many of each.
struct OriginFilter: View {
    @ObservedObject var panel: PanelNavigator
    /// How many items each origin has here; an origin with none isn't offered.
    let counts: [Origin: Int]

    var body: some View {
        let present = Origin.allCases.filter { (counts[$0] ?? 0) > 0 }
        if present.count > 1 {
            HStack(spacing: 4) {
                pill(title: "All", count: counts.values.reduce(0, +), symbol: nil, color: Palette.cream, selected: panel.origin == nil) { panel.origin = nil }
                ForEach(present) { origin in
                    pill(title: origin.title, count: counts[origin] ?? 0, symbol: origin.symbol, color: origin.color, selected: panel.origin == origin) {
                        panel.origin = panel.origin == origin ? nil : origin
                    }
                    .help(origin.meaning)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func pill(title: String, count: Int, symbol: String?, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 9)).foregroundStyle(selected ? Palette.cream : Palette.muted) }
                // Only the one you're on spells its name: five names don't fit the panel.
                if selected || symbol == nil { Text(title).font(.mono(10.5, selected ? .semibold : .medium)) }
                Text("\(count)").font(.code(9, .medium)).foregroundStyle(selected ? Palette.text : Palette.faint)
            }
            .foregroundStyle(selected ? Palette.cream : Palette.muted)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(selected ? Palette.selected : Palette.raised.opacity(0.6)))
            .overlay(Capsule().stroke(selected ? Palette.borderStrong : Palette.border))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

extension AppModel {
    /// Roughly how many tokens the skills' names and descriptions add to the start of every chat:
    /// the CLI lists all of them up front so the model knows what it can use (about 4 characters
    /// per token, plus the list's own punctuation).
    func skillWeight(for provider: Provider, in folder: String) -> Int {
        config(provider, in: folder).skills.reduce(0) { $0 + ($1.name.count + ($1.description?.count ?? 0)) / 4 + 8 }
    }
}

/// "≈ 3.2k tokens at the start of every chat": what the skills cost before you type anything.
struct SkillWeightNote: View {
    @EnvironmentObject private var model: AppModel
    let provider: Provider
    let folder: String

    var body: some View {
        let weight = model.skillWeight(for: provider, in: folder)
        let count = model.config(provider, in: folder).skills.count
        if count > 0 {
            HStack(spacing: 5) {
                Image(systemName: "gauge.low").font(.system(size: 9.5)).foregroundStyle(Palette.faint)
                Text("≈ \(Format.tokens(weight)) tokens loaded per chat · \(count) skills")
                    .font(.mono(10))
                    .monospacedDigit()
                    .foregroundStyle(Palette.faint)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .help("The CLI lists every skill's name and description at the start of each chat, so the model knows what it can use. "
                  + "It's an estimate (about 4 characters per token). Fewer or shorter skills means a lighter start.")
        }
    }
}

/// "All · Claude · Kiro": one chip per installed CLI, with how many each has. Only when there is
/// more than one.
struct CLIFilter: View {
    @ObservedObject var panel: PanelNavigator
    let counts: [(provider: Provider, count: Int)]

    var body: some View {
        let present = counts.filter { $0.count > 0 }
        if present.count > 1 {
            HStack(spacing: 4) {
                chip("All", count: present.map(\.count).reduce(0, +), selected: panel.cli == nil) { panel.cli = nil }
                ForEach(present, id: \.provider.id) { entry in
                    chip(entry.provider.shortName, count: entry.count, selected: panel.cli == entry.provider.id) {
                        panel.cli = panel.cli == entry.provider.id ? nil : entry.provider.id
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func chip(_ title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.mono(10.5, selected ? .semibold : .regular))
                Text("\(count)").font(.mono(9.5)).foregroundStyle(Palette.faint)
            }
            .foregroundStyle(selected ? Palette.cream : Palette.muted)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(selected ? Palette.selected : .clear))
            .overlay(Capsule().stroke(selected ? Palette.accent.opacity(0.5) : Palette.border.opacity(0.6)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
