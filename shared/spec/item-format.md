# Item format

Each item is one UTF-8 Markdown file: `data/items/<id>.md`.

```markdown
---
focal: 1
id: abc-123
type: ticket
title: Add retry to the login request
status: doing
url: https://your-site.atlassian.net/browse/ABC-123
parent: epic-abc-100
sources: mr-42, https://gitlab.example.com/group/repo/-/blob/main/path/file.sql, /local/file.md
created: 2026-12-01T09:30:00Z
updated: 2026-12-02T14:05:00Z
---
## Summary
- what and why

## Next actions
- [x] done step
- [ ] small concrete step
```

## Frontmatter

| Key | Required | Meaning |
|---|---|---|
| `focal` | yes | Format version. Currently `1`. |
| `id` | yes | Unique id; also the file name. |
| `type` | yes | `project`, `epic`, `ticket`, `mr`, `topic`, `checklist` or `doc` |
| `title` | yes | Display title |
| `status` | yes | `todo`, `doing`, `blocked` or `done` |
| `url` | no | Jira or merge request link |
| `parent` | no | Parent item id (for example a ticket under an epic) |
| `sources` | no | Comma-separated extra context for Ask AI: item ids, GitLab file links or local paths |
| `created`, `updated` | yes | ISO 8601 times |

Keys are `key: value` lines. Unknown keys are kept as they are.

## Sections and actions

- Each `## Heading` starts a section.
- `- [ ]` and `- [x]` lines are checkboxes. Progress is checked ÷ total.
- **Next up** is the first unchecked top-level box in the type's action section.

| Type | Default sections | Action section |
|---|---|---|
| project | Goal, Milestones, Next actions, Notes | Next actions |
| epic | Goal, Scope, Next actions, Notes | Next actions |
| ticket | Summary, Acceptance criteria, Next actions, Notes | Next actions |
| mr | Summary, What changed, Review checklist, Risks & questions | Review checklist |
| topic | Overview, Key concepts, How to, Check yourself, Resources | Check yourself |
| checklist | Items | Items |
| doc | Notes | Next actions |

## Writing rules

Apps that write items should:

1. Copy the current file to `data/history/<id>/` before changing it.
2. Re-read the file first if it changed on disk, so edits made elsewhere aren't lost.
3. Write atomically (temp file, then rename).
4. Keep `id`, `type` and `created` as they are, and set `updated`.
