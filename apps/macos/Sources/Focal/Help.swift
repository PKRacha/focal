import SwiftUI
import AppKit

// MARK: - Help / About page: sections of collapsible entries

struct HelpEntry: Identifiable {
    var id: String { title }
    let title: String
    /// Lines: "- " bullet, "> " shortcut row ("keys | what"), "$ " command, anything else a paragraph. Inline `code` and **bold** work.
    let body: [String]
}

struct HelpSection: Identifiable {
    var id: String { title }
    let title: String
    let symbol: String
    let tint: Color
    let intro: String
    let entries: [HelpEntry]
}

enum HelpContent {
    static var sections: [HelpSection] { [start, daily, items, ai, keys, mcp, cli] }

    static let start = HelpSection(title: "Getting started", symbol: "sparkles", tint: Theme.accent,
        intro: "Focal keeps your work, learning and notes as Markdown files and helps you finish them.", entries: [
        HelpEntry(title: "What an item is", body: [
            "Each item is one Markdown file in `data/items/<id>.md`. It has a header with fields such as id, type, title, status and url, then `## Sections`.",
            "- **Actions** are `- [ ] text` lines. Ticking one saves the file and fills the row green.",
            "- **Next up** is the first open action in the type's action section.",
            "- The files are plain text. Edit them in any editor and Focal picks up the change right away.",
        ]),
        HelpEntry(title: "Item types", body: [
            "- **Project** and **Epic**: a goal, scope or milestones, and next actions. Epics hold child tickets.",
            "- **Ticket**: a summary, acceptance criteria and next actions. A Jira key or link fills it in.",
            "- **Merge request**: a summary, what changed, a review checklist, and risks.",
            "- **Topic** (Learning): an overview, key concepts, how-to, and self-check questions.",
            "- **Checklist** and **Doc**: a plain list, or free notes.",
        ]),
        HelpEntry(title: "Adding items", body: [
            "Press ⌘N and paste a GitLab MR link, a Jira link or key, a title, or a question. Focal guesses the type, and you can change it.",
            "- Turn on **Let AI fill it in** to have AI read the linked source and write the first sections.",
            "- Use **Part of** to file a ticket under an epic or project.",
        ]),
        HelpEntry(title: "Statuses and the board", body: [
            "- An item is **To do**, **In progress**, **Blocked** or **Done**. Click the circle to mark it done; finished things turn green and move to the end.",
            "- With nothing selected, Focus shows every open item as a box. Click a box to open it.",
            "- Esc goes back: from a maximized page to the panes, then to the board.",
        ]),
        HelpEntry(title: "Where data lives", body: [
            "- Items are in `data/items/`. Every earlier version is in `data/history/<id>/`, and deleted items go to `data/trash/`.",
            "- Today's plan is in `data/today.json`, live status in `data/sync.json`, and your personal context in `data/context.md`.",
            "- `data/` has its own `.gitignore`, so your work isn't committed with the code.",
        ]),
        HelpEntry(title: "Install and updates", body: [
            "- Open `Focal-<version>.dmg` and drag Focal to Applications. The first time, macOS blocks it because it isn't notarized: open System Settings → Privacy & Security, click **Open Anyway** next to Focal, then confirm.",
            "- **Focal → Check for Updates…** (or Settings → Updates) looks at the latest GitHub release. If there's a newer one, **Install and Relaunch** downloads it, checks it against the release's SHA-256 file, replaces the app and reopens it. Your data isn't touched.",
            "- A copy built from source doesn't update itself. Use `git pull` and `./build.sh`.",
        ]),
        HelpEntry(title: "Backup and restore", body: [
            "- Settings → Data → **Back Up…** saves the whole data folder as one compressed, encrypted file named with the date and time, like `Focal-backup-2026-12-17_143005.focalbackup`.",
            "- Pick a password of at least 8 characters. It isn't stored anywhere, and the backup can't be opened without it.",
            "- Move the file wherever you keep backups: cloud storage, a NAS or a USB drive.",
            "- **Restore…** asks for the file and its password, then replaces the data folder. Your current data is kept next to it as `data-before-restore-<date>`, so a restore can be undone.",
            "- Encryption is AES-256-GCM with a key made from your password (PBKDF2-SHA256, 600,000 rounds). A wrong password or a damaged file is refused and nothing changes.",
        ]),
    ])

    static let daily = HelpSection(title: "Daily flow", symbol: "sun.max.fill", tint: .orange,
        intro: "Four helpers for starting work, catching ideas, and finishing what you start.", entries: [
        HelpEntry(title: "Today plan", body: [
            "The first time the board shows each day, Focal picks 3 open actions, and AI re-ranks them using the model set in Settings.",
            "- The AI only gets a numbered list that Focal built, and only valid numbers are accepted, so it can't make up actions.",
            "- Tick actions right in the strip. Anything unfinished rolls over to tomorrow.",
            "- **Re-plan** asks again. Turn off the daily AI pick in Settings → Daily flow.",
        ]),
        HelpEntry(title: "Quick capture", body: [
            "Press ⌥Space in any app to open a small floating box. You can change the shortcut in Settings.",
            "- Plain text is added as an action to the item you have open, or to the item you pick.",
            "- A Jira or MR link makes a new item, and AI fills it in.",
            "- ↩ adds the text and Esc closes the box. If ⌥Space does nothing, another app may own it; pick another shortcut.",
        ]),
        HelpEntry(title: "Live Jira and GitLab status", body: [
            "Every 10 minutes, or on ⌘R, Focal checks open items with read-only calls.",
            "- Badges: **CI failed**, **CI running**, **Merged**, **Open threads**, **N new comments**, and the Jira status.",
            "- New-comment counts clear when you open the item.",
            "- Results are kept in `data/sync.json`. Item files aren't changed.",
        ]),
        HelpEntry(title: "Focus session", body: [
            "Press ▶ on a Today pick, or ⇧⌘↩ on an open item, to start a 25-minute timer on its next action. Everything else is hidden.",
            "- Space pauses or resumes. **+5 min** adds time, and **Done early** ends the timer now.",
            "- When the timer ends, Focal plays a sound, comes to the front and asks what got done.",
            "- Focal adds a line to the item's `## Log` itself. If you wrote a note, AI also ticks actions and adds next steps.",
        ]),
    ])

    static let items = HelpSection(title: "Working with items", symbol: "doc.text", tint: ItemType.ticket.tint,
        intro: "The page view: sections, actions, code links and epics.", entries: [
        HelpEntry(title: "Editing sections", body: [
            "- Hover a section and click edit to change its Markdown, then press ⌘↩ to save.",
            "- ⇧⌘E opens the whole file. ⌘S saves it.",
            "- Ticked actions move to the end of their list on screen; the file keeps its order.",
        ]),
        HelpEntry(title: "Maximize and layout", body: [
            "- ⇧⌘F fills the window with the item, like Zed's maximize pane. Esc restores the panes.",
            "- On a wide window, the properties move beside the title and the content uses the full width.",
            "- The breadcrumb at the top goes back to the board, or to the item's type list.",
        ]),
        HelpEntry(title: "Epics and child tickets", body: [
            "- **Import from Jira** on an epic's Tickets section adds a ticket item for each Jira child.",
            "- Child tickets show on the epic's page, not in the Tickets list. Search still finds them.",
        ]),
        HelpEntry(title: "Merge requests and worktrees", body: [
            "- Tickets can list linked MRs in an `mrs:` field. Focal finds them by the ticket key.",
            "- Open an existing local worktree, or create one, then open it in your editor (Zed by default).",
            "- Settings → Code sets the repos folder, branch prefix, editor, and an optional worktree helper script.",
        ]),
    ])

    static let ai = HelpSection(title: "Ask AI", symbol: "wand.and.stars", tint: ItemType.epic.tint,
        intro: "Each item has an Ask AI bar. Claude does the task and updates the item.", entries: [
        HelpEntry(title: "How it works", body: [
            "1. Focal fetches the linked MR (with `glab`) or Jira ticket (with `acli`), read-only, plus any extra `sources:` listed on the item.",
            "2. Claude runs with no tools, no MCP servers and no hooks. It only sees what Focal sends.",
            "3. The reply is checked and written through the same backed-up save path as your own edits. **Undo** is one click.",
        ]),
        HelpEntry(title: "Quick actions", body: [
            "Each type has one-click prompts: Plan it, What's next?, Status update for tickets; Summarize, Review, Walk me through for MRs; Teach me, Quiz me for topics.",
            "- The model is Haiku by default. Change it in Settings → Ask AI.",
        ]),
        HelpEntry(title: "Personal context", body: [
            "Settings → Personal context is sent with every Ask AI and with the Today plan: your team, systems and acronyms.",
            "- It's stored in `data/context.md`.",
        ]),
        HelpEntry(title: "Safety checks", body: [
            "- A preflight run must show zero tools, zero MCP servers and zero hook events before any real data is sent.",
            "- If the item changed while Claude was working, your version is kept and Claude's is saved separately in history.",
        ]),
    ])

    static let keys = HelpSection(title: "Keyboard shortcuts", symbol: "command", tint: Theme.text2,
        intro: "Menus show these too.", entries: [
        HelpEntry(title: "Go", body: [
            "> ⌘1 | Focus board", "> ⌘2 | Everything", "> ⌘3 – ⌘9 | Projects, Epics, Tickets, MRs, Learning, Checklists, Docs",
            "> ⌘0 | Done", "> ⌥⌘↓ / ⌥⌘↑ | Next / previous item", "> Esc | Restore panes, then back to the board",
        ]),
        HelpEntry(title: "Item", body: [
            "> ⌘N | New item", "> ⌘K | Ask AI", "> ⌘D | Mark done / reopen", "> ⇧⌘E | Edit Markdown source",
            "> ⇧⌘F | Maximize / restore", "> ⇧⌘↩ | Start a focus session", "> ⌘↩ | Send to AI, save a section",
        ]),
        HelpEntry(title: "Anywhere", body: [
            "> ⌥Space | Quick capture (change it in Settings)", "> ⌘R | Refresh Jira and GitLab status", "> ⌘? | This help page",
        ]),
    ])

    static let mcp = HelpSection(title: "MCP server", symbol: "point.3.connected.trianglepath.dotted", tint: ItemType.mr.tint,
        intro: "Other AI apps (Claude Code, Claude Desktop, Cursor, Zed…) can read and update your items through the Model Context Protocol.", entries: [
        HelpEntry(title: "What it is", body: [
            "`Focal --mcp` runs a local MCP server over stdio. It's the same Focal program, started by the AI app when it needs it.",
            "- Changes go through the same backed-up write path the app uses, and show up in the app right away.",
            "- It can't delete items or run Ask AI. Nothing leaves your Mac except what the AI app you connect does with the results.",
        ]),
        HelpEntry(title: "Connect Claude Code", body: [
            "Run this once. Use **Copy Claude Code command** below to get it with your real path.",
            "$ claude mcp add --scope user focal -- \"<Focal.app>/Contents/MacOS/Focal\" --mcp",
            "- Check it with `claude mcp get focal`, and remove it with `claude mcp remove focal -s user`.",
            "- New Claude Code sessions get the tools. Sessions that are already open need a restart.",
        ]),
        HelpEntry(title: "Connect other apps", body: [
            "Add a stdio server to the app's MCP config. Use **Copy JSON config** below.",
            "$ {\"mcpServers\": {\"focal\": {\"command\": \"<Focal.app>/Contents/MacOS/Focal\", \"args\": [\"--mcp\"]}}}",
            "- If you move or rebuild Focal.app somewhere else, update the path.",
        ]),
        HelpEntry(title: "Things to ask", body: [
            "- \"What's on my Focal plan today?\"",
            "- \"Add 'write the migration' to the ticket I'm working on.\"",
            "- \"Summarize my blocked items and what each is waiting on.\"",
            "- \"Mark the review checklist item about tests as done on MR !42.\"",
        ]),
    ])

    static let cli = HelpSection(title: "Command line", symbol: "terminal", tint: Theme.text2,
        intro: "The Focal program inside Focal.app also works from Terminal.", entries: [
        HelpEntry(title: "Commands", body: [
            "$ Focal --list", "Lists items: id, type, status, progress, title.",
            "$ Focal --add <type> <title-or-link> [parent-id]", "Creates an item and prints its id.",
            "$ Focal --ask <id> [--model haiku|sonnet|opus] <request or quick action>", "Runs Ask AI on an item and prints the reply.",
            "$ Focal --backup [folder-or-file]", "Saves an encrypted backup of the data folder (default: the current folder). The password comes from `FOCAL_BACKUP_PASSWORD` or a prompt.",
            "$ Focal --restore <file>", "Replaces the data folder from a backup and keeps the old one beside it. Quit the app first.",
            "$ Focal --check-update", "Shows the installed version and the latest release.",
            "$ Focal --update", "Downloads and installs the latest release over this app.",
            "$ Focal --mcp", "Starts the MCP server on stdin/stdout.",
            "$ Focal --selftest", "Runs the built-in tests on a temporary data folder.",
        ]),
        HelpEntry(title: "Data folder", body: [
            "- The installed app keeps data in `~/Library/Application Support/Focal/data`. A copy built from source keeps it next to `Focal.app`. Change it in Settings → Data, or set `FOCAL_DATA` for one command.",
        ]),
    ])
}

struct HelpView: View {
    @Environment(Store.self) private var store
    @State private var open: Set<String> = []
    @State private var query = ""

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                ForEach(HelpContent.sections) { s in
                    Group {
                        if s.id == HelpContent.mcp.id { section(s, extra: AnyView(mcpExtras)) } else { section(s, extra: nil) }
                    }
                    .id(s.id)
                }
                about
            }
            .padding(.horizontal, 48).padding(.vertical, 32)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.page)
        .navigationTitle("Help")
        // Launch arg for scripted UI checks: -helpExpand all|<section title> (opens it and scrolls there)
        .onAppear {
            guard let want = UserDefaults.standard.string(forKey: "helpExpand") else { return }
            if want == "all" || want == "1" { open = Set(allIDs); return }
            if want == "tools" {
                open = Set(allIDs.filter { $0.hasPrefix("tool/") || $0 == "\(HelpContent.mcp.id)/tools" })
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(HelpContent.mcp.id, anchor: .top) }
                return
            }
            open = Set(allIDs.filter { $0.hasPrefix(want + "/") || (want == HelpContent.mcp.id && $0.hasPrefix("tool/")) })
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(want, anchor: .top) }
        }
        }
    }

    var allIDs: [String] {
        HelpContent.sections.flatMap { s in s.entries.map { "\(s.id)/\($0.id)" } } + ["\(HelpContent.mcp.id)/tools"] + MCPServer.tools.compactMap { ($0["name"] as? String).map { "tool/\($0)" } }
    }

    var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("Focal Help").font(.racha(26, .bold)).foregroundStyle(Theme.text)
                Text("How Focal works, its shortcuts, and its MCP server.").font(.racha(13)).foregroundStyle(Theme.text2)
            }
            Spacer()
            Button {
                withAnimation(.snappy) { open = open.isEmpty ? Set(allIDs) : [] }
            } label: {
                // Both labels are laid out, one hidden, so the button keeps the width of the longer one
                // and the header text beside it never re-wraps.
                ZStack {
                    Text("Expand all").opacity(open.isEmpty ? 1 : 0)
                    Text("Collapse all").opacity(open.isEmpty ? 0 : 1)
                }
            }
            .buttonStyle(QuietButtonStyle())
            .fixedSize()
        }
    }

    func section(_ s: HelpSection, extra: AnyView?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: s.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(s.tint)
                    .frame(width: 26, height: 26).background(RoundedRectangle(cornerRadius: 7).fill(s.tint.opacity(0.12)))
                Text(s.title).font(.racha(18, .semibold)).foregroundStyle(Theme.text)
            }
            Text(s.intro).font(.racha(13)).foregroundStyle(Theme.text2).padding(.bottom, 4)
            VStack(spacing: 0) {
                ForEach(Array(s.entries.enumerated()), id: \.element.id) { i, e in
                    if i > 0 { Divider().overlay(Theme.hairline) }
                    Collapsible(title: e.title, open: binding("\(s.id)/\(e.id)")) { HelpBody(lines: e.body) }
                }
                if s.id == HelpContent.mcp.id {
                    Divider().overlay(Theme.hairline)
                    Collapsible(title: "Tools (\(MCPServer.tools.count))", open: binding("\(s.id)/tools")) { toolList }
                }
            }
            .background(RoundedRectangle(cornerRadius: Theme.R.l).fill(Theme.page))
            .lightBorder(Theme.R.l)
            if let extra { extra }
        }
    }

    var toolList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(MCPServer.tools.indices, id: \.self) { i in
                let t = MCPServer.tools[i]
                let name = t["name"] as? String ?? ""
                Collapsible(title: name, mono: true, badge: (t["annotations"] as? [String: Any])?["readOnlyHint"] as? Bool == true ? "read-only" : "writes",
                            open: binding("tool/\(name)")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(t["description"] as? String ?? "").font(.racha(13)).foregroundStyle(Theme.text)
                        let props = ((t["inputSchema"] as? [String: Any])?["properties"] as? [String: [String: Any]]) ?? [:]
                        let req = Set(((t["inputSchema"] as? [String: Any])?["required"] as? [String]) ?? [])
                        if props.isEmpty {
                            Text("No arguments.").font(.racha(12)).foregroundStyle(Theme.text3)
                        } else {
                            ForEach(props.keys.sorted { (req.contains($0) ? 0 : 1, $0) < (req.contains($1) ? 0 : 1, $1) }, id: \.self) { k in
                                let p = props[k] ?? [:]
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(k).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text)
                                    Text(argType(p) + (req.contains(k) ? " · required" : "")).font(.racha(11)).foregroundStyle(Theme.text3)
                                    if let d = p["description"] as? String { Text(d).font(.racha(12)).foregroundStyle(Theme.text2) }
                                }
                            }
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.callout.opacity(0.5)))
                .lightBorder(Theme.R.m)
            }
        }
    }

    func argType(_ p: [String: Any]) -> String {
        if let e = p["enum"] as? [String] { return e.joined(separator: " | ") }
        return p["type"] as? String ?? "any"
    }

    var mcpExtras: some View {
        let exe = Bundle.main.executablePath ?? "/Applications/Focal.app/Contents/MacOS/Focal"
        return HStack(spacing: 8) {
            Button { copy("claude mcp add --scope user focal -- \"\(exe)\" --mcp") } label: { Label("Copy Claude Code command", systemImage: "doc.on.doc") }
            Button { copy("{\"mcpServers\": {\"focal\": {\"command\": \"\(exe)\", \"args\": [\"--mcp\"]}}}") } label: { Label("Copy JSON config", systemImage: "curlybraces") }
        }
        .buttonStyle(QuietButtonStyle())
        .padding(.top, 2)
    }

    var about: some View {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return VStack(alignment: .leading, spacing: 8) {
            Text("About").font(.racha(18, .semibold)).foregroundStyle(Theme.text)
            Text("Focal \(v) · a local, file-based work tracker with Claude built in. No account, no server: your items are Markdown files on this Mac.")
                .font(.racha(13)).foregroundStyle(Theme.text2)
            HStack(spacing: 8) {
                Text(store.root.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text3).lineLimit(1).truncationMode(.middle)
                Button("Reveal data folder") { NSWorkspace.shared.activateFileViewerSelecting([store.root]) }.buttonStyle(QuietButtonStyle())
            }
        }
        .padding(.top, 8)
    }

    func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { open.contains(id) }, set: { v in if v { open.insert(id) } else { open.remove(id) } })
    }

    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

/// A row that opens to show its content; the chevron turns and the content slides in.
struct Collapsible<Content: View>: View {
    let title: String
    var mono = false
    var badge: String? = nil
    @Binding var open: Bool
    @ViewBuilder var content: () -> Content
    @State private var hover = false

    init(title: String, mono: Bool = false, badge: String? = nil, open: Binding<Bool>, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.mono = mono; self.badge = badge; self._open = open; self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.28)) { open.toggle() } } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text3)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    Text(title).font(mono ? .system(size: 13, weight: .medium, design: .monospaced) : .racha(14, .semibold))
                        .foregroundStyle(Theme.text)
                    if let badge {
                        Text(badge).font(.racha(10.5)).foregroundStyle(badge == "read-only" ? Status.done.color : Theme.accent)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill((badge == "read-only" ? Status.done.color : Theme.accent).opacity(0.1)))
                    }
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(hover ? Theme.hover : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            if open {
                content()
                    .padding(.leading, 34).padding(.trailing, 16).padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .clipped()
    }
}

/// Renders help lines: bullets, numbered steps, shortcut rows, commands and paragraphs.
struct HelpBody: View {
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                if l.hasPrefix("- ") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(Theme.text3).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                        Text(inlineMD(String(l.dropFirst(2)))).foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if l.hasPrefix("> ") {
                    let parts = l.dropFirst(2).components(separatedBy: " | ")
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(parts.first ?? "").font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.text).padding(.horizontal, 7).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: Theme.R.s).fill(Theme.callout)).lightBorder(Theme.R.s)
                            .frame(minWidth: 96, alignment: .leading)
                        Text(parts.dropFirst().joined(separator: " | ")).foregroundStyle(Theme.text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if l.hasPrefix("$ ") {
                    Text(String(l.dropFirst(2))).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.callout)).lightBorder(Theme.R.m)
                } else {
                    Text(inlineMD(l)).foregroundStyle(Theme.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.racha(13))
        .lineSpacing(2)
        .textSelection(.enabled)
    }
}
