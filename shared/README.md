# Shared

Things every Focal app uses, whatever language it's written in.

| Path | What |
|---|---|
| [`spec/item-format.md`](spec/item-format.md) | One Markdown file per item: frontmatter, sections, checkboxes, "Next up" |
| [`spec/data-folder.md`](spec/data-folder.md) | The `data/` folder: items, history, trash, `today.json`, `sync.json`, `context.md` |
| [`spec/mcp-tools.md`](spec/mcp-tools.md) | The MCP server's tools and their input schemas |
| `brand/logo.png` | 1024 px logo. `apps/macos/build.sh` redraws it from `apps/macos/Scripts/make_icon.swift` when that script changes. |
| `brand/fonts/` | PKRacha Regular, Bold and Italic, plus `OFL.txt` |

An app that follows these specs can share one `data/` folder with the macOS app.
