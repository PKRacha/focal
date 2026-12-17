# The data folder

The installed macOS app uses `~/Library/Application Support/Focal/data`; a build from source uses `data/` next to the app. The `FOCAL_DATA` environment variable overrides both.

```
data/
  .gitignore        # "*", so work data isn't committed with the code
  items/<id>.md     # one file per item, see item-format.md
  history/<id>/     # every earlier version of an item
  trash/            # deleted items, as <id>.<timestamp>.md
  ai/               # Ask AI run logs
  context.md        # personal glossary sent with every Ask AI
  today.json        # today's plan
  sync.json         # live Jira and GitLab status
```

## today.json

```json
{
  "date": "2026-12-17",
  "source": "ai",
  "carried": 1,
  "picks": [
    { "item": "abc-123", "text": "small concrete step" }
  ]
}
```

- `source` is `auto` (picked by the app) or `ai` (re-ranked by a model).
- `carried` is how many picks rolled over from the previous day.
- A pick names an action by its item id and checkbox text. Apps look it up when they show it: an unchecked match is open, a checked match is done, and no match falls back to the item's status.

## sync.json

Read-only status, written by the app every 10 minutes. Item files are never changed by sync.

```json
{
  "last": "2026-12-17T09:00:00Z",
  "info": {
    "abc-123": {
      "jiraStatus": "In Review",
      "jiraCategory": "indeterminate",
      "jiraComments": 4,
      "checked": "2026-12-17T09:00:00Z",
      "mrs": [
        { "url": "https://gitlab.example.com/group/repo/-/merge_requests/42",
          "iid": "42", "state": "opened", "pipeline": "failed",
          "notes": 7, "unresolved": true }
      ]
    }
  },
  "seen": {
    "abc-123": { "counts": { "jira": 4 }, "jiraStatus": "In Review" }
  }
}
```

- `info` holds the latest status per item. If a fetch fails, the previous value is kept.
- `seen` holds the comment counts and Jira status the user last saw, per source (`jira` or the MR URL). New comments are the difference.

## Backup files

A backup is one file, `Focal-backup-<yyyy-MM-dd_HHmmss>.focalbackup`, holding the whole data folder.

| Bytes | Content |
|---|---|
| 0–7 | `FOCALBK1` |
| 8–23 | Random salt |
| 24–27 | PBKDF2 rounds, unsigned 32-bit big-endian (600,000 today) |
| 28– | AES-256-GCM sealed box: 12-byte nonce, ciphertext, 16-byte tag |

- Key: PBKDF2-HMAC-SHA256(password, salt, rounds), 32 bytes.
- Plaintext: a gzip-compressed tar of the data folder, with paths relative to it (`./items/…`).
- A valid backup has an `items/` folder. Restoring moves the current folder aside as `<name>-before-restore-<stamp>` before putting the backup in place.
