# AgentWorld

**A native macOS control room for your coding agents.** Run up to nine real agent CLIs in tiled terminals, send one prompt to all of them, isolate each one in its own git worktree, and let different CLIs share memory and messages.

`macOS 13+` · `SwiftUI + SwiftTerm` · `Zero Telemetry` · `MIT License`

Run **Claude Code, Codex, Gemini CLI, Kimi, Grok, OpenCode, Cursor Agent or Kiro** side by side. AgentWorld reads what each CLI already writes to disk to show what every agent is doing, what it carries (skills, MCP servers, plugins, token overhead) and which files it touched — and lets different CLIs in the same repository share notes and coordinate.

![AgentWorld launcher](docs/screenshots/launcher.png)

## Why

If you use more than one agent CLI, you probably already keep your own
`HANDOFF.md` or `NOTES.md` so the next session (or the next tool) knows what
happened. AgentWorld makes that a built-in feature instead of a habit:

- **Shared memory across CLIs.** Plain Markdown notes, per project and global,
  stored in `~/AgentWorld/Memory`. Any CLI can search, read and write them
  through `agentworld-ctl memory` or as MCP tools. A built-in view shows the
  notes with `[[links]]` and backlinks.
- **Agents in touch.** A board of who is doing what and which files each one
  edited, messages between agents in the same workspace, and a warning when two
  of them edit the same file.
- **Agents working apart.** Switch on "Isolate agents" and each one gets its
  own git worktree and branch, so two never edit the same file. Their work
  comes back as ordinary changes to review, commit or discard. Per project you
  can say what a new worktree needs (files to copy, folders to link, a setup
  command), since git doesn't carry `.env` or `node_modules`.
- **Review block by block.** Undo one agent's changes, one file, or a single
  block of a diff. The branch's pull request and its checks show in the same
  panel, and one click pushes and opens GitHub's page for a new one.
- **Pick up where you left off.** ⌘K finds past Claude Code and Codex
  conversations of the project, by what was said and not only how it began,
  and reopens them; saved prompts live there too.
- **See what happened.** Uncommitted files, which agent touched each one, and
  the diff, whichever CLI it was.

## What else it does

- **Real terminals** (via [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm))
  through your login shell, with tabs, a tiled grid of up to 9 panes and
  resume tab by tab.
- **A panel per CLI** listing its agents, skills, commands, plugins and MCP
  servers, read from that CLI's own config folders.
- **Agents as people.** Each agent has a small pixel character that acts out
  what it is doing, so you can tell at a glance who is working, who is waiting
  for you and who is idle. The scene at the top of the panel is off by default and one switch brings it back (Settings › Appearance)
  if you prefer a plain list.
- **Make it yours.** Settings › Appearance: a glass window (the blurred
  desktop shows through) and a clean or a monospaced interface. Skills and
  agents are grouped by where they come from: this project, your own
  `~/.claude`, a plugin or built in; double click to use one.
- **One panel for all your CLIs.** Skills and agents of every installed CLI together,
  grouped by where they come from (this project, yours, a plugin) and by CLI; using one
  of another CLI opens that CLI beside you.
- **One prompt to all.** A bar under the tiled terminals sends the same prompt
  to every agent in the tab, to compare how each one does it, and a few
  built-in workflows (second opinion, build and review, divide and conquer) let
  one agent drive the others.
- **Token usage** by CLI, day and session (Claude Code, Codex, Gemini CLI).
- **Interactive 2D/3D project map**: your codebase as a live dependency spiderweb.
  Files cluster by how they connect, hubs stand out, rings mark uncommitted changes
  and a pulse shows what an agent is editing. Hover or drag any file to pull its
  connected web elastically, click to inspect what it uses and what uses it, and
  ⇧-click a second file to trace the shortest dependency path between them.
  `agentworld-ctl map` (and the bundled MCP `map` tool) lets agents query impact
  and test reachability themselves.
- **Agents drive the app.** With `agentworld-ctl` (and the bundled `agentworld`
  skill) an agent can open helper panes beside it, hand off work and read the
  answers.
- **⌘K palette**, a commit sheet (⌘⇧C), and keyboard-first navigation.

![The right panel: crew, changes and the project map](docs/screenshots/panel-changes.png)

![Interactive 2D project dependency map](docs/screenshots/map.png)

## How it works, and what it touches

AgentWorld hosts each CLI in a terminal and **never talks to the CLIs
directly**: it reads what they already write (for example Claude Code's session
transcripts under `~/.claude/projects`, Codex's rollouts, Gemini's chats) and
each CLI's config folders. It talks to the agents running inside it over a
local socket.

On privacy: the app's own source contains no networking code and no telemetry,
so it makes no network requests of its own. The CLIs you run inside it, and
`git` when you clone or push from it, talk to their own services as usual.
Shared notes are plain Markdown files on your disk. The one thing the app asks
of the network itself is the branch's pull request status, through the `gh`
command you already use (and only on GitHub repositories; switch it off in
Settings).

## Install

AgentWorld is built from source for now (it is not notarized, so a downloaded
build would trigger Gatekeeper warnings; building locally avoids that).

Requirements: macOS 13+, Xcode 16+ with a Swift 6 toolchain.

```sh
git clone https://github.com/rogergongas8/AgentWorld.git
cd AgentWorld/Sidebar
make app        # builds, ad-hoc signs and installs to /Applications
```

Then open **AgentWorld** from Spotlight, or run `agentworld` in a terminal to
open it on that folder.

If the build stops at SwiftTerm's Metal shaders, your Xcode is missing its Metal
Toolchain component. Install it from Xcode's Settings › Components, or with
`xcodebuild -downloadComponent MetalToolchain`.

## Status

Early and moving fast. It is a macOS-only app developed mainly by one person,
tested mostly with Claude Code, Codex and plain shells; other CLIs are
supported by reading their config and logs and may have rough edges. See the
[roadmap](Sidebar/ROADMAP.md) and the [app docs](Sidebar/README.md). Bug
reports with the CLI and version you use are very welcome.

## Contributing

Issues and pull requests are welcome. `make test` (from `Sidebar/`) runs the
suites. The repository includes skills for coding agents under `.claude/` and
`.agents/` that explain how to add a provider, drive the app for screenshots
and run a release check.

## Credits and trademarks

Built with [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) (MIT) and
[swift-argument-parser](https://github.com/apple/swift-argument-parser)
(Apache-2.0). Claude Code, Codex, Gemini, Kimi, Grok, OpenCode, Cursor and Kiro
are names and trademarks of their respective owners. AgentWorld is an
independent project and is not affiliated with or endorsed by any of them.

## License

[MIT](LICENSE)
