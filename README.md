# Focal

<img src="shared/brand/logo.png" alt="Focal logo" width="96">

Focal keeps your work items (projects, tickets, merge requests, learning topics, checklists and notes) as plain Markdown files and always shows the next small step for each one. An **Ask AI** bar does the task and updates the item, and an MCP server lets other AI apps read and update the same items.

## Repository layout

| Folder | What's in it |
|---|---|
| [`apps/macos`](apps/macos) | The native macOS app (SwiftUI, no dependencies). Build, run and architecture notes are in its README. |
| [`shared/spec`](shared/spec) | Formats every Focal app shares: the item Markdown format, the `data/` folder files and the MCP tools. |
| [`shared/brand`](shared/brand) | Logo and the PKRacha font, with its license. |

`apps/` has room for more clients (for example a CLI or a web viewer). They should read and write the same `data/` folder using the formats in `shared/spec`.

## Install (macOS 14+)

Download `Focal-<version>.dmg` from the [releases](https://github.com/PKRacha/focal/releases), open it and drag Focal to Applications. The first time, macOS blocks it the first time, because it isn't notarized: open System Settings → Privacy & Security, click **Open Anyway** next to Focal, then confirm. After that, **Focal → Check for Updates…** installs new versions.

## Build from source

```bash
cd apps/macos
./build.sh          # needs only the Xcode Command Line Tools
open Focal.app
```

To make the .dmg: `Scripts/make_dmg.sh` in `apps/macos`.

## Licenses

- Code: [MIT](LICENSE).
- PKRacha font (in `shared/brand/fonts`): [SIL Open Font License 1.1](shared/brand/fonts/OFL.txt). It is based on [0xProto](https://github.com/0xType/0xProto), also OFL 1.1.
