import Foundation

/// `Focal --mcp`: a Model Context Protocol server over stdio (newline-delimited JSON-RPC 2.0).
/// Lets other AI clients read and update Focal items through the same Store write path the app uses
/// (backups in data/history, atomic writes). Nothing here deletes items or calls an AI.
@MainActor
final class MCPServer {
    let store: Store
    static let versions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    init(store: Store) { self.store = store }

    /// Reads requests from stdin until EOF. Only JSON-RPC goes to stdout.
    static func runStdio() -> Int32 {
        MainActor.assumeIsolated {
            let server = MCPServer(store: Store())
            while let line = readLine(strippingNewline: true) {
                guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                if let out = server.handle(line) {
                    FileHandle.standardOutput.write(Data((out + "\n").utf8))
                }
            }
            return 0
        }
    }

    // MARK: JSON-RPC

    /// One request line in, one response line out (nil for notifications).
    func handle(_ line: String) -> String? {
        guard let d = line.data(using: .utf8), let msg = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            return encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        let id = msg["id"]
        let method = msg["method"] as? String ?? ""
        let params = msg["params"] as? [String: Any] ?? [:]
        guard let id else { return nil }   // notification (e.g. notifications/initialized)
        func ok(_ result: Any) -> String { encode(["jsonrpc": "2.0", "id": id, "result": result]) }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return ok([
                "protocolVersion": Self.versions.contains(asked) ? asked : Self.versions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "focal", "version": "1.0"],
                "instructions": "Focal is the user's personal work tracker. Items are Markdown files (projects, epics, tickets, merge requests, learning topics, checklists, docs) with `## Sections` and `- [ ]` actions. Use focal_today and focal_list_items to see what matters now, focal_get_item before changing an item, and the small edit tools (add/check actions, set status, update a section) rather than rewriting whole items.",
            ])
        case "ping":
            return ok([String: Any]())
        case "tools/list":
            return ok(["tools": Self.tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            store.reloadChanged()   // pick up edits made in the app or an editor since the last call
            let r = call(name, args)
            return ok(["content": [["type": "text", "text": r.text]], "isError": r.error])
        default:
            return encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
    }

    private func encode(_ o: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: Tools

    static func schema(_ props: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": props, "required": required, "additionalProperties": false]
    }
    static let idProp: [String: Any] = ["type": "string", "description": "Item id (the file name without .md), from focal_list_items."]

    static let tools: [[String: Any]] = [
        ["name": "focal_today",
         "description": "Today's plan: the 3 actions picked for today, with whether each is done and which item it belongs to.",
         "inputSchema": schema([:]),
         "annotations": ["readOnlyHint": true]],
        ["name": "focal_list_items",
         "description": "List items with id, type, status, progress and next action. Child items (an epic's tickets) are included only when include_children is true or a query is given.",
         "inputSchema": schema([
            "status": ["type": "string", "enum": ["open", "done", "all"], "description": "Default: open (to do, in progress, blocked)."],
            "type": ["type": "string", "enum": ItemType.allCases.map(\.rawValue)],
            "query": ["type": "string", "description": "Case-insensitive text to find in title, body or link."],
            "include_children": ["type": "boolean"],
         ]),
         "annotations": ["readOnlyHint": true]],
        ["name": "focal_get_item",
         "description": "The full Markdown file of one item, plus its next action, progress, child items and live Jira/GitLab status badges.",
         "inputSchema": schema(["id": idProp], required: ["id"]),
         "annotations": ["readOnlyHint": true]],
        ["name": "focal_create_item",
         "description": "Create an item. Pass a title, a Jira key, or a Jira/GitLab MR link. Returns the new id.",
         "inputSchema": schema([
            "type": ["type": "string", "enum": ItemType.allCases.map(\.rawValue)],
            "title_or_link": ["type": "string"],
            "parent": ["type": "string", "description": "Optional parent item id (a project or epic)."],
         ], required: ["type", "title_or_link"])],
        ["name": "focal_add_action",
         "description": "Add an unchecked action (`- [ ] text`) to an item. Goes to the item's action section (e.g. Next actions) unless section is given.",
         "inputSchema": schema([
            "id": idProp,
            "text": ["type": "string", "description": "One small concrete step, starting with a verb."],
            "section": ["type": "string"],
         ], required: ["id", "text"])],
        ["name": "focal_check_action",
         "description": "Check or uncheck an action. Matches the action's exact text first, then a unique case-insensitive substring.",
         "inputSchema": schema([
            "id": idProp,
            "text": ["type": "string"],
            "done": ["type": "boolean", "description": "Default true."],
         ], required: ["id", "text"]),
         "annotations": ["idempotentHint": true]],
        ["name": "focal_set_status",
         "description": "Set an item's status.",
         "inputSchema": schema([
            "id": idProp,
            "status": ["type": "string", "enum": Status.allCases.map(\.rawValue)],
         ], required: ["id", "status"]),
         "annotations": ["idempotentHint": true]],
        ["name": "focal_update_section",
         "description": "Replace the body of one `## Section` (created at the end if missing). Other sections are untouched. Read the item first and keep the user's own notes.",
         "inputSchema": schema([
            "id": idProp,
            "section": ["type": "string", "description": "Heading text without ##, e.g. Summary."],
            "content": ["type": "string", "description": "Markdown for the section body."],
         ], required: ["id", "section", "content"])],
    ]

    struct Result { var text: String; var error = false }

    func call(_ name: String, _ a: [String: Any]) -> Result {
        func str(_ k: String) -> String? { (a[k] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }
        func item() -> Item? { str("id").flatMap { store.item($0) } }
        func missing() -> Result { Result(text: "No item with id \"\(str("id") ?? "")\". Use focal_list_items to find ids.", error: true) }

        switch name {
        case "focal_today":
            return Result(text: today())

        case "focal_list_items":
            let status = str("status") ?? "open"
            let type = str("type").flatMap(ItemType.init(rawValue:))
            let q = str("query") ?? ""
            let kids = (a["include_children"] as? Bool) ?? false
            let list = store.items.filter { it in
                (status == "all" || (status == "done") == (it.status == .done))
                    && (type == nil || it.type == type)
                    && (kids || !q.isEmpty || it.parent == nil)
                    && matches(it, q)
            }
            if list.isEmpty { return Result(text: "No items match.") }
            return Result(text: list.map(line).joined(separator: "\n"))

        case "focal_get_item":
            guard let it = item() else { return missing() }
            return Result(text: detail(it))

        case "focal_create_item":
            guard let t = str("type").flatMap(ItemType.init(rawValue:)), let input = str("title_or_link") else {
                return Result(text: "type and title_or_link are required.", error: true)
            }
            if let p = str("parent"), store.item(p) == nil { return Result(text: "No parent item \"\(p)\".", error: true) }
            let r = store.createFromInput(input, type: t, parent: str("parent"))
            return Result(text: "Created \(r.item.id) (\(t.label): \(r.item.title)). Sections: \(t.sections.joined(separator: ", ")).")

        case "focal_add_action":
            guard let it = item() else { return missing() }
            guard let text = str("text") else { return Result(text: "text is required.", error: true) }
            let section = str("section") ?? it.type.actionSection
            store.mutate(it.id) { $0.appendAction(text.replacingOccurrences(of: "\n", with: " "), toSection: section) }
            return Result(text: "Added to \(it.title) › \(section): - [ ] \(text)")

        case "focal_check_action":
            guard let it = item() else { return missing() }
            guard let text = str("text") else { return Result(text: "text is required.", error: true) }
            let done = (a["done"] as? Bool) ?? true
            switch Self.findAction(it, text) {
            case .found(let line, let checked, let label):
                if checked != done { store.mutate(it.id) { $0.toggle(line: line) } }
                return Result(text: "\(done ? "Checked" : "Unchecked"): \(label)")
            case .none:
                return Result(text: "No action matching \"\(text)\" in \(it.id). Actions:\n" + Self.actions(it).map { "- [\($0.checked ? "x" : " ")] \($0.text)" }.joined(separator: "\n"), error: true)
            case .ambiguous(let options):
                return Result(text: "\"\(text)\" matches more than one action; use the exact text:\n" + options.map { "- \($0)" }.joined(separator: "\n"), error: true)
            }

        case "focal_set_status":
            guard let it = item() else { return missing() }
            guard let s = str("status").flatMap(Status.init(rawValue:)) else { return Result(text: "status must be one of todo, doing, blocked, done.", error: true) }
            store.mutate(it.id) { $0["status"] = s.rawValue }
            return Result(text: "\(it.title): \(s.label)")

        case "focal_update_section":
            guard let it = item() else { return missing() }
            guard let title = str("section")?.replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces), !title.isEmpty,
                  let content = a["content"] as? String else { return Result(text: "section and content are required.", error: true) }
            store.mutate(it.id) { Self.setSection(&$0, title, content) }
            return Result(text: "Updated \(it.title) › \(title).")

        default:
            return Result(text: "Unknown tool \(name).", error: true)
        }
    }

    // MARK: Helpers

    func line(_ it: Item) -> String {
        let p = it.progress
        var s = "\(it.id) | \(it.type.rawValue) | \(it.status.rawValue)"
        if p.total > 0 { s += " | \(p.done)/\(p.total)" }
        s += " | \(it.title)"
        if let k = it["key"] { s += " [\(k)]" }
        if it.status != .done, let n = it.nextUp { s += "\n    next: \(n.text)" }
        return s
    }

    func detail(_ it: Item) -> String {
        var out = "# \(it.title)\n"
        if let n = it.nextUp, it.status != .done { out += "Next action: \(n.text)\n" }
        let kids = store.children(of: it.id)
        if !kids.isEmpty { out += "Child items:\n" + kids.map { "  " + line($0).replacingOccurrences(of: "\n", with: "\n  ") }.joined(separator: "\n") + "\n" }
        let badges = syncText(it)
        if !badges.isEmpty { out += "Live status: \(badges)\n" }
        out += "\n--- file: data/items/\(it.id).md ---\n" + (store.diskText[it.id] ?? it.serialized())
        return out
    }

    func today() -> String {
        let u = store.root.appendingPathComponent("today.json")
        guard let d = try? Data(contentsOf: u), let plan = try? JSONDecoder().decode(TodayPlan.self, from: d) else {
            return "No plan yet. Open Focal to make today's plan."
        }
        var s = plan.date == Today.dayString() ? "Today (\(plan.date)):\n" : "Last plan (\(plan.date), not today):\n"
        for (i, p) in plan.picks.enumerated() {
            let r = Today.resolve(p, store)
            s += "\(i + 1). [\(r.done ? "x" : " ")] \(p.text) — item \(p.item)\(r.item.map { " (\($0.title))" } ?? " (removed)")\n"
        }
        return s
    }

    func syncText(_ it: Item) -> String {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        guard let d = try? Data(contentsOf: store.root.appendingPathComponent("sync.json")),
              let f = try? dec.decode(SyncFile.self, from: d), let i = f.info[it.id] else { return "" }
        var parts: [String] = []
        if let j = i.jiraStatus { parts.append("Jira \(j)") }
        for m in i.mrs {
            var p = "MR !\(m.iid) \(m.state)"
            if let pl = m.pipeline { p += ", CI \(pl)" }
            if m.unresolved { p += ", open threads" }
            parts.append(p)
        }
        return parts.joined(separator: "; ")
    }

    static func actions(_ it: Item) -> [(line: Int, checked: Bool, text: String)] {
        let ls = it.lines
        let mask = Item.fenceMask(ls)
        return ls.enumerated().compactMap { i, l in
            guard !mask[i], let c = Item.checkbox(l) else { return nil }
            return (i, c.checked, c.text.trimmingCharacters(in: .whitespaces))
        }
    }

    enum Match { case found(line: Int, checked: Bool, text: String), none, ambiguous([String]) }

    static func findAction(_ it: Item, _ text: String) -> Match {
        let t = text.trimmingCharacters(in: .whitespaces)
        let all = actions(it)
        if let e = all.first(where: { $0.text == t }) { return .found(line: e.line, checked: e.checked, text: e.text) }
        let hits = all.filter { $0.text.lowercased().contains(t.lowercased()) }
        if hits.count == 1 { return .found(line: hits[0].line, checked: hits[0].checked, text: hits[0].text) }
        return hits.isEmpty ? .none : .ambiguous(hits.map(\.text))
    }

    static func setSection(_ it: inout Item, _ title: String, _ content: String) {
        if let s = it.sections.first(where: { $0.title.lowercased() == title.lowercased() }) {
            it.replaceSection(s, with: content)
        } else {
            var b = it.body
            while b.hasSuffix("\n") { b.removeLast() }
            it.body = b + "\n\n## \(title)\n" + content.trimmingCharacters(in: .newlines) + "\n"
        }
    }
}
