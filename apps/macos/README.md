# Focal for macOS

A small native macOS app for getting work done: projects, Jira epics and tickets, GitLab MRs, learning topics, checklists and Markdown docs. Every item has a **Next up** action and an **Ask AI** bar that runs the Claude CLI (Haiku by default) and updates the item for you.

<img src="../../shared/brand/logo.png" alt="Focal logo" width="96">

## Run it

```bash
./build.sh            # needs only Xcode Command Line Tools; makes Focal.app here
open Focal.app
```

An app you built yourself opens normally. A downloaded copy isn't notarized, so macOS blocks it the first time: open System Settings → Privacy & Security, click **Open Anyway**, then confirm.

This folder holds the code (`Sources/`), the built app (`Focal.app`) and, by default, your data (`data/`). Fonts and the logo come from [`../../shared/brand`](../../shared/brand).

| Shortcut | Action |
|---|---|
| ⌘N | New item (paste an MR/Jira link or type a title/question) |
| ⌘K | Focus the Ask AI bar |
| ⌘↩ | Send to AI / save a section |
| ⇧⌘E | Edit the item's raw Markdown |
| ⌘? | Help page: every feature, shortcut and MCP tool, in collapsible sections |

## How it works

**Data = Markdown files.** One file per item in `data/items/<id>.md`. The format and the other `data/` files are described in [`shared/spec`](../../shared/spec).

- `## ` headings become sections; `- [ ]` lines become clickable checkboxes; progress = checked / total.
- Each type gets its own sections and quick actions (ticket: Plan it / What's next? / Status update; MR: Summarize / Review / Walk me through; topic: Teach me / Quiz me / Go deeper; …).
- Files are plain text: edit them in any editor; Focal reloads when they change.

**Ask AI** (`Sources/Focal/AI.swift`):

1. Focal fetches context itself with fixed, read-only commands:
   - MR link → `glab mr view <iid> -R <repo> --comments` and `glab mr diff`
   - Jira link/key → `acli jira workitem view <KEY>` (plus child items for epics)
   - `sources:` → local files, GitLab files via `glab api --method GET`, or other Focal items
   - `data/context.md` → your personal glossary (edit in Settings), sent with every ask
2. Claude runs with **no tools, no MCP servers, no hooks**:
   `claude -p --model haiku --tools "" --strict-mcp-config --setting-sources "" --settings <temp 0600 file: apiKeyHelper/env + disableAllHooks>` in a minimal environment.
3. Claude returns `<focal-reply>…</focal-reply><focal-item>…</focal-item>`. Focal validates it, keeps `id/type/created`, and writes it through one revision-checked save path. **Undo** is one click; every previous version is in `data/history/<id>/`.
4. A preflight (synthetic prompt, once per launch) must show zero tools, zero MCP servers and zero hook events before any real data is sent.

**Daily flow:**

- **Today.** The first time the board shows each day, Focal picks 3 open actions and Haiku re-ranks them. Haiku only gets a numbered list that Focal built, and only valid numbers are accepted. Unfinished picks roll over to the next day, and **Re-plan** asks again. The plan is saved in `data/today.json`.
- **Quick capture.** Press ⌥Space anywhere (you can change it in Settings). Plain text is added as an action to the open item, or to any item you pick. A Jira or MR link creates a new item and AI fills it in.
- **Live status.** Every 10 minutes (or ⌘R), Focal makes read-only calls: one batched `acli` search for Jira statuses, `acli view` for comments on in-progress tickets, and `glab api GET` for each linked MR. The results show as badges: CI failed, Merged, Open threads, N new comments, and the Jira status. They are stored in `data/sync.json`; item files aren't changed.
- **Focus session.** Use ⇧⌘↩ on an open item, or ▶ on a Today pick, to start a 25-minute timer with everything else hidden. When it ends, Focal plays a sound, comes to the front and asks what got done. Your note goes to Ask AI, which ticks actions, adds next steps and writes a `## Log` line.

## Install from a .dmg

```bash
Scripts/make_dmg.sh     # builds, then writes dist/Focal-<VERSION>.dmg and dist/Focal-<VERSION>.dmg.sha256
```

Open the .dmg and drag Focal to Applications. The installed app keeps its data in `~/Library/Application Support/Focal/data`. A copy built here keeps it in `data/` next to `Focal.app`.

## Updates

**Focal → Check for Updates…** (also in Settings → Updates) reads the latest release of the GitHub repo set at build time (`FOCAL_UPDATE_REPO`, default `PKRacha/focal`). If it's newer than the installed version, **Install and Relaunch**:

1. downloads `Focal-<version>.dmg` and checks it against `Focal-<version>.dmg.sha256` (a release without that file isn't installed)
2. mounts it and checks the app's id, version and code signature
3. replaces the app after Focal quits and reopens it. If the swap fails, the old app is put back and reopens with a message.

From the command line: `Focal --check-update` and `Focal --update`.

To publish a release:

1. Set the new version in `VERSION`.
2. Run `Scripts/make_dmg.sh` (add `FOCAL_BUILD_PATH=/tmp/focal-build` if the build hits the `build.db` error).
3. Create a GitHub release tagged `v<VERSION>` and attach both files from `dist/`.

Copies built from source don't update themselves (`git pull` and `./build.sh` instead). The app is ad-hoc signed, not notarized, so the checksum only shows that the download matches what the release lists, not who built it.

## Backup and restore

Settings → Data → **Back Up…** saves the whole data folder as one compressed, encrypted file named with the date and time (`Focal-backup-2026-12-17_143005.focalbackup`). Move it to cloud storage or a NAS. **Restore…** replaces the data folder from a backup and keeps the current one beside it as `data-before-restore-<date>`.

- The password (8+ characters) isn't stored. Without it the backup can't be opened.
- Encryption: AES-256-GCM, key from PBKDF2-HMAC-SHA256 with 600,000 rounds and a random salt. The file format is in [`shared/spec/data-folder.md`](../../shared/spec/data-folder.md#backup-files).
- From the command line: `Focal --backup ~/Backups` and `Focal --restore <file>` (password from `FOCAL_BACKUP_PASSWORD` or a prompt).

## MCP server (for other AI apps)

`Focal --mcp` is a Model Context Protocol server over stdio. Other AI clients can use it to work with your items through the same backed-up write path the app uses. The app picks up changes right away.

```bash
claude mcp add --scope user focal -- "/path/to/Focal.app/Contents/MacOS/Focal" --mcp
```

For Claude Desktop, Cursor, Zed and other clients, use `{"mcpServers": {"focal": {"command": "/path/to/Focal.app/Contents/MacOS/Focal", "args": ["--mcp"]}}}`. Settings → MCP server copies both with the real path filled in.

The tools and their input schemas are in [`shared/spec/mcp-tools.md`](../../shared/spec/mcp-tools.md).

| Tool | Does |
|---|---|
| `focal_today` | Today's 3 picks and whether each is done |
| `focal_list_items` | Items with id, type, status, progress and next action (filter by status, type or text) |
| `focal_get_item` | The full Markdown file, plus next action, child items and live Jira/GitLab status |
| `focal_create_item` | A new item from a title, a Jira key or a Jira/MR link |
| `focal_add_action` | Adds `- [ ] text` to the item's action section, or to a named section |
| `focal_check_action` | Checks or unchecks an action by its exact text or a unique part of it |
| `focal_set_status` | Sets the status to todo, doing, blocked or done |
| `focal_update_section` | Replaces one `## Section` (creates it if missing) and leaves the rest as it is |

It can't delete items or run Ask AI. If an item changed outside the app, the app's next edit applies to the newer version from disk.

## Self-test and CLI

```bash
Focal.app/Contents/MacOS/Focal --selftest                 # parser, writes, conflicts, fake-Claude runs, Today, sync, MCP
Focal.app/Contents/MacOS/Focal --list
Focal.app/Contents/MacOS/Focal --check-update
Focal.app/Contents/MacOS/Focal --backup ~/Backups          # encrypted backup of data/
Focal.app/Contents/MacOS/Focal --restore ~/Backups/Focal-backup-….focalbackup
Focal.app/Contents/MacOS/Focal --add mr https://gitlab…/-/merge_requests/42
Focal.app/Contents/MacOS/Focal --ask mr-42 Review        # quick-action name or free text; --model sonnet
```

## Architecture

| File | Role |
|---|---|
| `Model.swift` | Item types, templates, quick actions, Markdown frontmatter/sections/checkbox parsing |
| `Store.swift` | Loads `data/`, the single write path (check → back up → atomic replace), undo, history |
| `System.swift` | Data folder, tool path resolution, process runner (drain, timeout, byte caps), link/source adapters |
| `AI.swift` | Claude argv, preflight, stream-json parser, prompt + output contract, run lifecycle |
| `App.swift` / `Detail.swift` / `MarkdownView.swift` | SwiftUI: sidebar, Focus, lists, detail, Ask bar, add sheet, settings, Markdown rendering |
| `Today.swift` / `Capture.swift` / `Sync.swift` / `Session.swift` | Today plan, global quick capture, live status badges, focus session |
| `MCP.swift` | `--mcp` stdio server: JSON-RPC, tool schemas, tool handlers |
| `Backup.swift` | Encrypted backup and restore of the data folder, and its Settings sheet |
| `Updater.swift` | Check for Updates: GitHub release lookup, download, checks, swap and relaunch |
| `SelfTest.swift` / `CLI.swift` | `--selftest`, `--add`, `--ask`, `--list` |
| `Scripts/make_icon.swift` | Draws the logo (focus ring + check + AI spark) → `Resources/AppIcon.icns` and `shared/brand/logo.png` |

No third-party dependencies. SwiftPM, Swift 5 mode, macOS 14+.

## Decisions and trade-offs

- **Claude has no tools.** Focal fetches MR/Jira/file context itself with fixed read-only commands. Cost: the AI can't browse or run SQL on its own; add `sources:` or `data/context.md` when it needs more.
- **Auto-apply, no diff preview.** The AI's update is applied right away (you asked for "do it and update it"); Undo + full history cover mistakes.
- **Admin-managed Claude hooks are inside the trust boundary.** User/project/plugin hooks are disabled; MDM/server-managed hooks (if your org ever adds them) are detected by the preflight and block Ask AI.
- **Residual write race.** Between the revision check and the atomic rename (sub-millisecond), an external editor could write; the bytes seen at check time are always backed up to history.
- **Build SDK fallback.** Some Command Line Tools ship an SDK whose SwiftUI needs a macro plugin the CLT lacks; `build.sh` retries with an older installed SDK. If SwiftPM can't write its build cache in this folder ("disk I/O error" on `build.db`), run `FOCAL_BUILD_PATH=/tmp/focal-build ./build.sh` to keep the cache elsewhere.
- **Where data lives.** A source build keeps `data/` beside `Focal.app`; the installed app uses `~/Library/Application Support/Focal/data` (override in Settings or with `FOCAL_DATA`). `data/` has its own `.gitignore` so work data isn't committed by accident.
