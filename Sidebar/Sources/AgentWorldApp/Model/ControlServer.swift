import AgentWorldKit
import AppKit
import Foundation

/// Answers `agentworld-ctl` from the app's own terminals: an agent can list
/// the panes, open another CLI beside itself, hand it a task, wait for it,
/// read its answer, and talk to you through its stage. See `help`.
@MainActor
enum ControlServer {
    static let socketPath = ControlSocket.path()

    static func start(model: AppModel) {
        let fd: Int32
        do {
            fd = try ControlSocket.listen(at: socketPath)
        } catch {
            NSLog("AgentWorld: control socket off: \(error)")
            return
        }
        atexit { unlink(ControlSocket.path()) }
        if Preferences.shared.installsSkill { AgentWorldSkill.install() }
        // For agentworld-ctl run by a CLI outside the app (not a test run's scratch vault).
        if ProcessInfo.processInfo.environment["AGENTWORLD_MEMORY"] == nil {
            MemoryVault.saveConfigured(URL(fileURLWithPath: Preferences.shared.memoryFolder, isDirectory: true))
        }
        try? MemoryVault(root: URL(fileURLWithPath: Preferences.shared.memoryFolder, isDirectory: true)).prepare()
        let thread = Thread {
            while true {
                let client = ControlSocket.accept(fd)
                guard client >= 0 else { continue }
                guard let request = ControlSocket.readRequest(client) else {
                    ControlSocket.reply(ControlReply(ok: false, output: "unreadable request"), to: client)
                    continue
                }
                Task { @MainActor [weak model] in
                    let reply = if let model { withMail(await handle(request, model: model), request, model) } else { ControlReply(ok: false, output: "closing") }
                    DispatchQueue.global().async { ControlSocket.reply(reply, to: client) }
                }
            }
        }
        thread.name = "agentworld-control"
        thread.start()
    }

    static let help = """
    agentworld-ctl — drive AgentWorld from one of its terminals

      panes                          list open panes: #n, CLI, status, folder (* = you)
      clis                           the CLIs installed here, for `open`
      open <cli> [--tab] [--prompt TEXT]
                                     open a CLI (claude, codex, gemini, terminal…)
                                     beside you (or in a new --tab); with --prompt
                                     it gets that task as soon as it's up. Prints #n.
      send <#n> <text…>              type text into pane #n and press return
      wait <#n> [seconds]            block until #n stops working (default 900s)
      read <#n> [lines]              the last lines on #n's screen (default 60)
      focus <#n>                     show #n to the user
      close <#n>                     close pane #n
      board [--all]                  the agents in your workspace: status, what each is
                                     doing, the files each edited, waiting messages
      doing <text…>                  tell the others what you're working on ("-" clears)
      message <#n|all> <text…>       a message to another agent (or all of them here),
                                     handed over when its turn is over
      inbox                          messages waiting for you
      say <text…>                    show a line on your character's stage
      notify <text…>                 macOS notification for the user
      map                            the project's structure: clusters of files
                                     that link together, hubs, surprising links
      map file <path>                what a file uses and what uses it (its blast radius)
      map tests <path>               the test files that reach a file (what to run after a change)
      map path <a> <b>               the chain of files linking two files
      map show [path]                open the project map for the user (on that file)
      memory …                       the shared memory: notes every CLI reads and
                                     writes (see `agentworld-ctl memory help`)
      memory-show [name]             open the notes view for the user (on that note)
    """

    /// Every reply mentions messages waiting for the caller, so an agent
    /// that can't be typed into (no transcript) still hears about them.
    private static func withMail(_ reply: ControlReply, _ request: ControlRequest, _ model: AppModel) -> ControlReply {
        guard !["inbox", "memory-changed"].contains(request.command),
              let caller = request.caller.flatMap({ number in model.allSessions.first { $0.number == number } }),
              let waiting = model.inboxes[caller.id], !waiting.isEmpty else { return reply }
        let note = "\n\n📬 \(waiting.count) message\(waiting.count == 1 ? "" : "s") from other agents: run `agentworld-ctl inbox`."
        return ControlReply(ok: reply.ok, output: reply.output + note)
    }

    // MARK: - Commands

    static func handle(_ request: ControlRequest, model: AppModel) async -> ControlReply {
        let args = request.arguments
        let caller = request.caller.flatMap { number in model.allSessions.first { $0.number == number } }
        func fail(_ text: String) -> ControlReply { ControlReply(ok: false, output: text) }
        func ok(_ text: String) -> ControlReply { ControlReply(ok: true, output: text) }
        func pane(_ reference: String?) -> TerminalSession? {
            guard let reference else { return nil }
            if reference == "me" { return caller }
            return Int(reference.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).flatMap { number in
                model.allSessions.first { $0.number == number }
            }
        }

        switch request.command {
        case "help", "--help":
            return ok(help)

        case "panes":
            let lines = model.allSessions.map { session in
                let mark = session === caller ? "*" : " "
                return "\(mark)#\(session.number)  \(session.label)  [\(session.provider.id)]  \(session.status.text)  — \(session.folderName)"
            }
            return ok(lines.isEmpty ? "no panes" : lines.joined(separator: "\n"))

        case "clis":
            let installed = model.profiles.filter { model.executable(for: $0) != nil }
            return ok(installed.map { "\($0.isCustom ? $0.name : $0.provider.id)  — \($0.isCustom ? $0.provider.name : $0.provider.tagline)" }
                .joined(separator: "\n"))

        case "open":
            guard let name = args.first else { return fail("usage: open <cli> [--tab] [--prompt TEXT]") }
            guard let profile = model.profiles.first(where: { $0.name.lowercased() == name.lowercased() })
                ?? model.profiles.first(where: { !$0.isCustom && ($0.provider.id == name.lowercased() || $0.provider.command == name) })
            else { return fail("no CLI called \(name) — see `agentworld-ctl clis`") }
            guard model.executable(for: profile) != nil else {
                return fail("\(profile.provider.name) isn't installed here" + (profile.provider.installHint.map { " (install: \($0))" } ?? ""))
            }
            let prompt = value(after: "--prompt", in: args)
            let folder = caller?.folder ?? model.selectedFolder
            let wantsTab = args.contains("--tab")
            if !wantsTab, let caller, let tab = model.tabs.first(where: { $0.sessions.contains { $0 === caller } }),
               let session = model.addPane(profile, to: tab, focus: false) {
                session.openedBy = caller
                if let prompt { session.sendWhenReady(prompt, submit: true) }
                return ok("#\(session.number)")
            }
            guard let session = model.launch(profile, in: folder, typing: prompt, submitTyping: true) else {
                return fail("couldn't open \(profile.provider.name)")
            }
            session.openedBy = caller
            return ok("#\(session.number)" + (wantsTab || caller == nil ? "" : " (in a new tab: no room beside you)"))

        case "send":
            guard let target = pane(args.first), args.count > 1 else { return fail("usage: send <#n> <text…>") }
            guard target.health == .running else { return fail("#\(target.number) has ended") }
            target.send(args.dropFirst().joined(separator: " "), submit: true)
            return ok("")

        case "wait":
            guard let target = pane(args.first) else { return fail("usage: wait <#n> [seconds]") }
            let timeout = args.dropFirst().first.flatMap(TimeInterval.init) ?? 900
            let finished = await waitUntilQuiet(target, timeout: timeout)
            return finished ? ok("#\(target.number) \(target.label): \(target.status.text)")
                : fail("#\(target.number) still working after \(Int(timeout))s")

        case "read":
            guard let target = pane(args.first) else { return fail("usage: read <#n> [lines]") }
            return ok(target.screenText(lines: args.dropFirst().first.flatMap(Int.init) ?? 60))

        case "focus":
            guard let target = pane(args.first) else { return fail("usage: focus <#n>") }
            model.reveal(target)
            return ok("")

        case "close":
            guard let target = pane(args.first) else { return fail("usage: close <#n>") }
            guard target !== caller else { return fail("won't close the pane you're in") }
            model.close(target)
            return ok("")

        case "say":
            guard let caller else { return fail("say only works from an AgentWorld terminal") }
            caller.saying = .init(text: args.joined(separator: " "), at: Date())
            return ok("")

        case "notify":
            model.notifier?.post(title: caller?.label ?? "AgentWorld", body: args.joined(separator: " "), session: caller)
            return ok("")

        case "board":
            // Who's doing what in your workspace (or every one with --all).
            let folders = args.contains("--all") ? Array(Set(model.allSessions.map(\.folder))).sorted() : [caller?.folder ?? model.selectedFolder]
            return ok(folders.map { folder in
                (folders.count > 1 ? "\(model.workspaceName(folder)):\n" : "") + model.boardText(for: folder, caller: caller)
            }.joined(separator: "\n\n"))

        case "doing":
            guard let caller else { return fail("doing only works from an AgentWorld terminal") }
            let text = args.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            caller.doing = text.isEmpty || text == "-" ? nil : String(text.prefix(140))
            return ok("")

        case "message", "msg":
            guard args.count >= 2 else { return fail("usage: message <#n|all> <text…>") }
            let targets: [TerminalSession]
            if args[0] == "all" {
                targets = model.allSessions.filter { $0.folder == (caller?.folder ?? model.selectedFolder) && $0.provider.isAgent && $0 !== caller }
            } else if let target = pane(args[0]) {
                targets = [target]
            } else {
                return fail("no pane \(args[0]) — see `agentworld-ctl board`")
            }
            guard !targets.isEmpty else { return fail("no other agents here") }
            guard targets.allSatisfy(\.provider.isAgent) else { return fail("\(args[0]) is a plain terminal, not an agent") }
            if let problem = model.sendMessage(args.dropFirst().joined(separator: " "), from: caller, to: targets) { return fail(problem) }
            let waiting = targets.filter { !(model.inboxes[$0.id]?.isEmpty ?? true) }.map { "#\($0.number)" }
            return ok(waiting.isEmpty ? "delivered" : "queued for \(waiting.joined(separator: " ")): handed over when its turn is over")

        case "inbox":
            guard let caller else { return fail("inbox only works from an AgentWorld terminal") }
            let messages = model.takeInbox(caller)
            return ok(messages.isEmpty ? "no messages" : AppModel.format(messages))

        case "memory-changed":
            // From `agentworld-ctl memory` / `mcp`: [saved|deleted, scope/name].
            guard args.count == 2 else { return fail("usage: memory-changed <saved|deleted> <scope/name>") }
            model.memoryChanged(args[0], id: args[1], by: caller)
            return ok("")

        case "memory-show":
            model.openNotes(args.first.flatMap { reference in
                model.memoryVault.note(named: reference, preferring: MemoryVault.scope(for: caller?.folder ?? model.selectedFolder))?.id
            })
            return ok("")

        case "map":
            let folder = caller?.folder ?? model.selectedFolder
            let map = await model.fileMap(for: folder)
            guard !map.graph.nodes.isEmpty else { return fail("no source files found in \(folder)") }
            func node(_ reference: String?) -> Int? { reference.flatMap(map.find) }
            switch args.first ?? "overview" {
            case "overview":
                return ok(map.overviewText)
            case "file":
                guard let index = node(args.dropFirst().first) else { return fail("usage: map file <path> (a path or a unique file name)") }
                return ok(map.fileText(index))
            case "tests":
                guard let index = node(args.dropFirst().first) else { return fail("usage: map tests <path> (a path or a unique file name)") }
                return ok(map.testsText(index))
            case "path":
                guard args.count >= 3, let a = node(args[1]), let b = node(args[2]) else { return fail("usage: map path <file a> <file b>") }
                guard let route = GraphAnalysis.path(from: a, to: b, nodes: map.graph.nodes.count, edges: map.graph.edges.map { ($0.from, $0.to) }) else {
                    return ok("no chain of links between \(map.graph.nodes[a].path) and \(map.graph.nodes[b].path)")
                }
                return ok(route.map { map.graph.nodes[$0].path }.joined(separator: "\n  → "))
            case "show":
                if model.selectedFolder != folder { model.select(folder: folder) }
                model.openProjectMap()
                if let reference = args.dropFirst().first, let index = node(reference) { model.mapFocus = map.graph.nodes[index].path }
                return ok("")
            default:
                return fail("usage: map [overview | file <path> | tests <path> | path <a> <b> | show [path]]")
            }

        default:
            return fail("unknown command \(request.command) — see `agentworld-ctl help`")
        }
    }

    private static func value(after flag: String, in args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    /// Done when the pane isn't working and its screen has stopped changing
    /// for a few seconds (CLIs animate a spinner while they work).
    private static func waitUntilQuiet(_ session: TerminalSession, timeout: TimeInterval) async -> Bool {
        let start = Date()
        var last = session.screenText(lines: 80)
        var quietSince = Date()
        while Date().timeIntervalSince(start) < timeout {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if session.health != .running { return true }
            let screen = session.screenText(lines: 80)
            if screen != last {
                last = screen
                quietSince = Date()
            }
            let quiet = Date().timeIntervalSince(quietSince)
            if Date().timeIntervalSince(start) >= 4, session.status.tone != .busy, quiet >= 4 { return true }
        }
        return false
    }
}
