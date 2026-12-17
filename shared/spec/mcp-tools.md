# MCP tools

`Focal --mcp` speaks JSON-RPC 2.0 over stdio, one JSON message per line.
It answers `initialize` (protocol versions 2025-06-18, 2025-03-26 and 2024-11-05), `tools/list` and `tools/call`. Server name: `focal`.

Writes go through the same path as the app: back up to `data/history`, then write atomically. No tool deletes items or runs Ask AI.

## `focal_today`

Today's plan: the 3 actions picked for today, with whether each is done and which item it belongs to.

No arguments.

Read-only.

## `focal_list_items`

List items with id, type, status, progress and next action. Child items (an epic's tickets) are included only when include_children is true or a query is given.

| Argument | Type | Required | Meaning |
|---|---|---|---|
| `status` | string: open, done, all | no | Default: open (to do, in progress, blocked). |
| `query` | string | no | Case-insensitive text to find in title, body or link. |
| `include_children` | boolean | no |  |
| `type` | string: project, epic, ticket, mr, topic, checklist, doc | no |  |

Read-only.

## `focal_get_item`

The full Markdown file of one item, plus its next action, progress, child items and live Jira/GitLab status badges.

| Argument | Type | Required | Meaning |
|---|---|---|---|
| `id` | string | yes | Item id (the file name without .md), from focal_list_items. |

Read-only.

## `focal_create_item`

Create an item. Pass a title, a Jira key, or a Jira/GitLab MR link. Returns the new id.

| Argument | Type | Required | Meaning |
|---|---|---|---|
| `type` | string: project, epic, ticket, mr, topic, checklist, doc | yes |  |
| `title_or_link` | string | yes |  |
| `parent` | string | no | Optional parent item id (a project or epic). |

## `focal_add_action`

Add an unchecked action (`- [ ] text`) to an item. Goes to the item's action section (e.g. Next actions) unless section is given.

| Argument | Type | Required | Meaning |
|---|---|---|---|
| `section` | string | no |  |
| `id` | string | yes | Item id (the file name without .md), from focal_list_items. |
| `text` | string | yes | One small concrete step, starting with a verb. |

## `focal_check_action`

Check or uncheck an action. Matches the action's exact text first, then a unique case-insensitive substring.

| Argument | Type | Required | Meaning |
|---|---|---|---|
| `id` | string | yes | Item id (the file name without .md), from focal_list_items. |
| `text` | string | yes |  |
| `done` | boolean | no | Default true. |

Changes data.

## `focal_set_status`

Set an item's status.

| Argument | Type | Required | Meaning |
|---|---|---|---|
| `status` | string: todo, doing, blocked, done | yes |  |
| `id` | string | yes | Item id (the file name without .md), from focal_list_items. |

Changes data.

## `focal_update_section`

Replace the body of one `## Section` (created at the end if missing). Other sections are untouched. Read the item first and keep the user's own notes.

| Argument | Type | Required | Meaning |
|---|---|---|---|
| `id` | string | yes | Item id (the file name without .md), from focal_list_items. |
| `section` | string | yes | Heading text without ##, e.g. Summary. |
| `content` | string | yes | Markdown for the section body. |
