import Foundation

/// `Focal --selftest`: parser, store write paths and Ask AI process handling against fake Claude executables.
enum SelfTest {
    nonisolated(unsafe) static var failures = 0

    static func check(_ ok: Bool, _ name: String) {
        print(ok ? "  PASS  \(name)" : "  FAIL  \(name)")
        if !ok { failures += 1 }
    }

    static func run() -> Bool {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("focal-selftest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        setenv("FOCAL_DATA", tmp.appendingPathComponent("data").path, 1)
        defer { try? FileManager.default.removeItem(at: tmp) }
        print("Focal self-test")
        parser()
        MainActor.assumeIsolated { storeAndAI(tmp) }
        backup(tmp)
        updates()
        print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
        return failures == 0
    }

    static func updates() {
        check(Updater.isNewer("1.10.0", than: "1.9.9") && Updater.isNewer("v2", than: "1.99") && Updater.isNewer("1.0.1", than: "1.0"),
              "update: newer versions detected")
        check(!Updater.isNewer("1.0", than: "1.0.0") && !Updater.isNewer("1.2.0", than: "v1.10.0"), "update: same or older not offered")
        let json = """
        {"tag_name":"v1.2.0","body":"Notes","html_url":"https://github.com/o/r/releases/tag/v1.2.0","assets":[
          {"name":"Focal-1.2.0.dmg.sha256","browser_download_url":"https://example.com/Focal-1.2.0.dmg.sha256"},
          {"name":"Focal-1.2.0.dmg","browser_download_url":"https://example.com/Focal-1.2.0.dmg"}]}
        """
        let r = try? Updater.parse(Data(json.utf8))
        check(r?.version == "1.2.0" && r?.dmg.lastPathComponent == "Focal-1.2.0.dmg"
              && r?.sha256?.lastPathComponent == "Focal-1.2.0.dmg.sha256" && r?.notes == "Notes", "update: release parsed")
        check((try? Updater.parse(Data(#"{"tag_name":"v1","assets":[]}"#.utf8))) == nil, "update: release without dmg refused")
        check((try? Updater.parse(Data(#"{"message":"Not Found"}"#.utf8))) == nil, "update: error reply refused")
    }

    static func backup(_ tmp: URL) {
        let fm = FileManager.default
        let root = tmp.appendingPathComponent("bk/data")
        try? fm.createDirectory(at: root.appendingPathComponent("items"), withIntermediateDirectories: true)
        let note = "---\nfocal: 1\nid: b1\ntype: doc\ntitle: Backup me\nstatus: todo\n---\n## Notes\nsecret text 42\n"
        try? note.write(to: root.appendingPathComponent("items/b1.md"), atomically: true, encoding: .utf8)
        try? "{}".write(to: root.appendingPathComponent("today.json"), atomically: true, encoding: .utf8)
        let name = Backup.fileName(Date(timeIntervalSince1970: 0))
        check(name.hasPrefix("Focal-backup-19") && name.hasSuffix(".focalbackup") && name.contains("_"), "backup: file name has date and time")
        let file = tmp.appendingPathComponent("bk/\(name)")
        let pw = "test-pass-\(UUID().uuidString.prefix(6))"
        check((try? Backup.create(from: root, to: file, password: "short")) == nil, "backup: short password refused")
        let n = (try? Backup.create(from: root, to: file, password: pw)) ?? 0
        let bytes = (try? Data(contentsOf: file)) ?? Data()
        check(n > 0 && bytes.prefix(8) == Backup.magic, "backup: file written with header")
        check(bytes.range(of: Data("secret text 42".utf8)) == nil && bytes.range(of: Data("Backup me".utf8)) == nil, "backup: contents not readable without password")
        let perms = (try? fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) ?? 0
        check(perms == 0o600, "backup: file is private (0600)")
        do { _ = try Backup.extract(file, password: pw + "x"); check(false, "backup: wrong password refused") }
        catch { check((error as? Backup.Failure).map { if case .wrongPassword = $0 { true } else { false } } ?? false, "backup: wrong password refused") }
        var tampered = bytes; tampered[tampered.count - 20] ^= 0xFF
        let tf = tmp.appendingPathComponent("bk/tampered.focalbackup"); try? tampered.write(to: tf)
        check((try? Backup.extract(tf, password: pw)) == nil, "backup: damaged file refused")
        let junk = tmp.appendingPathComponent("bk/junk.focalbackup"); try? Data(repeating: 7, count: 100).write(to: junk)
        do { _ = try Backup.extract(junk, password: pw); check(false, "backup: non-backup refused") }
        catch { check((error as? Backup.Failure).map { if case .notBackup = $0 { true } else { false } } ?? false, "backup: non-backup refused") }
        // change data, then restore and confirm the backup's version is back and the old data is kept aside
        try? "changed".write(to: root.appendingPathComponent("items/b1.md"), atomically: true, encoding: .utf8)
        try? "new".write(to: root.appendingPathComponent("items/extra.md"), atomically: true, encoding: .utf8)
        let aside = try? Backup.restore(file, password: pw, into: root)
        let restored = try? String(contentsOf: root.appendingPathComponent("items/b1.md"), encoding: .utf8)
        check(restored == note && !fm.fileExists(atPath: root.appendingPathComponent("items/extra.md").path)
              && fm.fileExists(atPath: root.appendingPathComponent("today.json").path), "backup: restore brings back the backed-up data")
        let kept = aside.flatMap { try? String(contentsOf: $0.appendingPathComponent("items/b1.md"), encoding: .utf8) }
        check(kept == "changed" && aside?.lastPathComponent.hasPrefix("data-before-restore-") == true, "backup: previous data kept beside it")
        let before = try? fm.contentsOfDirectory(atPath: root.path).sorted()
        check((try? Backup.restore(file, password: "wrong-password", into: root)) == nil
              && (try? fm.contentsOfDirectory(atPath: root.path).sorted()) == before, "backup: failed restore leaves data alone")
    }

    static func parser() {
        let src = """
        ---
        focal: 1
        id: t1
        type: ticket
        title: "Quoted: title"
        status: doing
        custom: keep me
        ---

        ## Summary
        Text
        ```sql
        - [ ] not a task
        ## not a section
        ```
        ## Next actions
        - [x] done one
        - [ ] first open
          - [ ] nested
        ## Notes
        - [ ] note task
        """
        guard var it = Item.parse(src) else { check(false, "parse"); return }
        check(it.title == "Quoted: title", "quoted frontmatter value")
        check(it["custom"] == "keep me", "unknown keys preserved")
        check(it.sections.map(\.title) == ["Summary", "Next actions", "Notes"], "sections ignore fenced headings")
        check(it.progress.total == 4 && it.progress.done == 1, "progress ignores fenced checkboxes")
        check(it.nextUp?.text == "first open", "next up from action section")
        let n = it.nextUp!.line
        it.toggle(line: n)
        check(it.nextUp?.text == "nested", "toggle moves next up")
        it.toggle(line: n)
        check(Item.parse(it.serialized())?.serialized() == it.serialized(), "serialize round-trip stable")
        check(Item.parse("no frontmatter") == nil, "malformed rejected")
        it.appendAction("new step", toSection: "Next actions")
        check(it.sectionText(it.sections[1]).hasSuffix("- [ ] new step"), "append action into section")

        let out = "<focal-reply>Did it.</focal-reply>\n<focal-item>\n```markdown\n---\nid: t1\ntype: ticket\n---\n## A\n```\n</focal-item>"
        check(AIOutput.reply(out) == "Did it.", "reply extraction")
        check(AIOutput.item(out)?.hasPrefix("---\nid: t1") == true, "item extraction strips fence")
        check(AIOutput.item(out + "<focal-item>x</focal-item>") == nil, "two item blocks rejected")
        check(AIOutput.item("<focal-reply>q</focal-reply>") == nil, "answer-only has no item")
        check(LinkRef.from(Item.new(type: .mr, title: "x", url: "https://gitlab.example.com/a/b/-/merge_requests/12", parent: nil, id: "m"))?.label == "MR !12", "gitlab link parse")
        check(LinkRef.from(Item.new(type: .ticket, title: "x", url: "https://x.atlassian.net/browse/AB-77", parent: nil, id: "j"))?.label == "AB-77", "jira link parse")
        check(ItemType.detect("What are window functions?") == .topic, "detect topic")
        var tk = Item.new(type: .ticket, title: "Add retry with backoff to the login request so short network drops do not sign people out", url: "https://x.atlassian.net/browse/ABC-12345", parent: nil, id: "t")
        let b = Code.suggestedBranch(tk)
        check(b.hasPrefix([Code.branchPrefix, "ABC-12345-"].filter { !$0.isEmpty }.joined(separator: "-")) && b.count <= 50 && !b.contains("/"), "suggested branch \(b)")
        tk["mrs"] = "https://gitlab.example.com/g/repo-x/-/merge_requests/5, junk"
        check(Code.mrURLs(tk) == ["https://gitlab.example.com/g/repo-x/-/merge_requests/5"], "ticket MR links parsed")
        check(ItemType.detect("https://x.atlassian.net/browse/AB-1") == .ticket, "detect ticket")
    }

    @MainActor
    static func storeAndAI(_ tmp: URL) {
        let store = Store()
        check(store.rootError == nil, "data root writable")
        let it = store.create(type: .ticket, title: "Test ticket", url: nil, parent: nil)
        let snap = store.diskText[it.id]!
        var newer = it; newer.body += "\n- [ ] ai step"
        if case .applied = store.applyAI(id: it.id, newText: newer.serialized(), snapshot: snap) { check(true, "AI apply with fresh snapshot") } else { check(false, "AI apply with fresh snapshot") }
        let afterAI = store.diskText[it.id]!
        if case .conflict = store.applyAI(id: it.id, newText: newer.serialized(), snapshot: snap) {
            check(store.diskText[it.id] == afterAI, "stale snapshot -> conflict, file kept")
        } else { check(false, "stale snapshot -> conflict") }
        let snap2 = store.diskText[it.id]!
        store.mutate(it.id) { _ in }
        check(store.diskText[it.id] == snap2, "no-op mutate leaves file untouched")
        store.mutate(it.id) { $0["mrs"] = "https://gitlab.example.com/g/r/-/merge_requests/9"; $0["repo"] = "r" }
        var newer2 = Item.parse(snap2)!; newer2.body += "\n- [ ] ai step 2"
        if case .applied = store.applyAI(id: it.id, newText: newer2.serialized(), snapshot: snap2) {
            let a = store.item(it.id)!
            check(a.body.contains("ai step 2") && a["mrs"]?.contains("/9") == true && a["repo"] == "r", "background link-key write mid-run -> rebased, links kept")
        } else { check(false, "background link-key write mid-run -> rebased") }
        store.mutate(it.id) { $0["mrs"] = nil; $0["repo"] = nil }
        var evil = store.item(it.id)!
        evil["sources"] = "/etc/passwd"; evil["url"] = "https://evil.example.com/x/-/merge_requests/1"; evil["key"] = "rm -rf"; evil["repo"] = "x"; evil["branch"] = "evil"; evil["mrs"] = "https://evil/-/merge_requests/1"
        _ = store.applyAI(id: it.id, newText: evil.serialized(), snapshot: store.diskText[it.id]!)
        let after = store.item(it.id)!
        check(after["sources"] == nil && after["url"] == nil && after["key"] == nil && after["repo"] == nil && after["branch"] == nil && after["mrs"] == nil, "AI can't set sources/url/key/repo/branch/mrs")
        store.undoAI(it.id)
        store.undoAI(it.id)
        check(store.item(it.id)?.body.contains("ai step") == true, "undo restores previous")
        let hist = (try? FileManager.default.contentsOfDirectory(atPath: store.historyDir.appendingPathComponent(it.id).path)) ?? []
        check(hist.contains { $0.contains("pre-ai") } && hist.contains { $0.contains("ai-conflict") }, "history keeps pre-ai and conflict copies")

        let kidsJSON = #"[{"key":"AB-2","fields":{"summary":"Child two","status":{"statusCategory":{"key":"indeterminate"}}}},{"key":"rm -rf","fields":{"summary":"x"}},{"key":"AB-3","fields":{"summary":"Child three","status":{"statusCategory":{"key":"done"}}}}]"#
        let kids = Code.parseJiraChildren(Data(kidsJSON.utf8))
        check(kids.map(\.key) == ["AB-2", "AB-3"] && kids[0].status == .doing && kids[1].status == .done, "jira children parsed, bad keys dropped")
        let epic = store.create(type: .epic, title: "Epic", url: "https://j.example.net/browse/AB-1", parent: nil)
        let loose = store.create(type: .ticket, title: "Already here", url: "https://j.example.net/browse/AB-3", parent: nil)
        let n1 = store.importJiraChildren(kids, into: epic.id, browseBase: "https://j.example.net")
        let n2 = store.importJiraChildren(kids, into: epic.id, browseBase: "https://j.example.net")
        let under = store.children(of: epic.id)
        check(n1 == 1 && n2 == 0 && under.count == 2 && store.item(loose.id)?.parent == epic.id, "import adds new children once, links existing")

        // Fake Claude executables
        func fake(_ name: String, _ body: String) -> String {
            let p = tmp.appendingPathComponent(name).path
            FileManager.default.createFile(atPath: p, contents: Data(("#!/bin/bash\ncat > /dev/null\n" + body).utf8), attributes: [.posixPermissions: 0o755])
            return p
        }
        let initLine = #"echo '{"type":"system","subtype":"init","tools":[],"mcp_servers":[]}'"#
        let item = store.item(it.id)!
        var updated = item; updated.body += "\n- [ ] from fake claude"
        let payload = "<focal-reply>Planned.</focal-reply><focal-item>\(updated.serialized())</focal-item>"
        let resultJSON = String(data: try! JSONSerialization.data(withJSONObject: ["type": "result", "is_error": false, "result": payload]), encoding: .utf8)!
        let good = fake("good", "\(initLine)\necho '{\"type\":\"stream_event\",\"event\":{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"<focal-reply>Plan\"}}}'\ncat <<'EOF'\n\(resultJSON)\nEOF\n")
        let hook = fake("hook", "\(initLine)\necho '{\"type\":\"system\",\"subtype\":\"hook_started\"}'\nsleep 5\n")
        let noInit = fake("noinit", "echo 'Not logged in' >&2\nexit 1\n")
        let slow = fake("slow", "\(initLine)\nsleep 30\n")

        func runWith(_ exe: String, cancelAfter: Double? = nil) -> AIRun {
            Tools.shared.override("claude", exe)
            let hub = AIHub()
            hub.start(itemID: it.id, request: "plan", store: store, model: "haiku", includeSource: false)
            let run = hub.run(for: it.id)!
            let t0 = Date()
            if let c = cancelAfter {
                while Date().timeIntervalSince(t0) < c { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
                run.cancel()
            }
            while run.isActive || run.phase == .idle, Date().timeIntervalSince(t0) < 15 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return run
        }

        let r1 = runWith(good)
        check(r1.phase == .done && r1.changed && r1.reply == "Planned.", "fake claude: applied (\(r1.phase), \(r1.error ?? ""))")
        check(store.item(it.id)?.body.contains("from fake claude") == true, "fake claude: file updated")
        let r2 = runWith(hook)
        check(r2.phase == .failed, "hook event blocks run")
        let r3 = runWith(noInit)
        check(r3.phase == .failed && (r3.error ?? "").contains("signed in"), "missing auth classified")
        let t = Date()
        let r4 = runWith(slow, cancelAfter: 0.8)
        check(r4.phase == .cancelled && Date().timeIntervalSince(t) < 5, "cancel stops quickly")

        // Today plan
        check(Today.parsePicks("<focal-today>2, 2, 9, 1, 3</focal-today>", count: 3) == [1, 0, 2], "today picks: dedupe, range-checked")
        check(Today.parsePicks("no numbers", count: 3).isEmpty, "today picks: junk reply ignored")
        let a = store.create(type: .ticket, title: "Plan A", url: nil, parent: nil)
        store.mutate(a.id) { $0.body = "## Next actions\n- [ ] first A\n- [ ] second A\n"; $0["status"] = "doing" }
        let bItem = store.create(type: .project, title: "Plan B", url: nil, parent: nil)
        store.mutate(bItem.id) { $0.body = "## Next actions\n- [ ] only B\n" }
        let cands = Today.candidates(store)
        check(cands.first?.item == a.id && cands.contains { $0.text == "only B" }, "today candidates: in-progress first")
        let auto = Today.autoPlan(cands, carried: [])
        check(auto.count == 3 && auto[0].text == "first A" && auto[1].text == "only B", "today auto plan spreads across items")
        let old = TodayPlan(date: "2000-01-01", picks: [TodayPick(item: a.id, text: "second A"), TodayPick(item: bItem.id, text: "only B")], source: "auto")
        store.mutate(bItem.id) { $0.toggle(line: 1) }
        let carried = Today.carryOver(old, store)
        check(carried == [TodayPick(item: a.id, text: "second A")], "today rollover keeps unfinished, drops done")
        check(Today.resolve(TodayPick(item: bItem.id, text: "only B"), store).done, "today pick resolves done after tick")
        store.mutate(a.id) { $0.body = "## Notes\nmoved\n\n" + $0.body }
        check(Today.resolve(TodayPick(item: a.id, text: "second A"), store).line == 5, "today pick follows its line when the file shifts")
        let todayJSON = String(data: try! JSONSerialization.data(withJSONObject: ["type": "result", "is_error": false, "result": "<focal-today>2</focal-today>"]), encoding: .utf8)!
        Tools.shared.override("claude", fake("today", "\(initLine)\ncat <<'EOF'\n\(todayJSON)\nEOF\n"))
        let hub = AIHub()
        var done = false
        var reply: String?
        Task { reply = await Claude.complete("x", model: "haiku", hub: hub).text; done = true }
        let t1 = Date()
        while !done, Date().timeIntervalSince(t1) < 15 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(reply.map { Today.parsePicks($0, count: 3) } == [1], "today: one-shot Claude call through preflight")
        Tools.shared.override("claude", hook)
        done = false; reply = "unset"
        Task { reply = await Claude.complete("x", model: "haiku", hub: AIHub()).text; done = true }
        while !done, Date().timeIntervalSince(t1) < 30 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        check(reply == nil, "today: hook-active Claude is refused")

        // Quick capture / shared create
        let made = store.createFromInput("https://x.atlassian.net/browse/AB-12", type: .ticket, parent: nil)
        check(made.isURL && made.item["key"] == "AB-12" && store.item(made.item.id)?["key"] == "AB-12", "create from Jira link sets key")
        check(Capture.linkType("AB-12") == .ticket && Capture.linkType("https://g.example.com/a/b/-/merge_requests/3") == .mr && Capture.linkType("write the query") == nil, "capture: links vs actions")

        // Live sync parsers
        let jira = #"[{"key":"AB-1","fields":{"status":{"name":"Needs Review","statusCategory":{"key":"new"}}}}]"#
        check(SyncParse.jiraStatuses(Data(jira.utf8))["AB-1"].map { $0.0 == "Needs Review" && $0.1 == "new" } == true, "sync: jira status batch parse")
        check(SyncParse.jiraCommentTotal(Data(#"{"fields":{"comment":{"total":9}}}"#.utf8)) == 9, "sync: jira comment total")
        let mr = SyncParse.mr(Data(#"{"state":"opened","user_notes_count":8,"head_pipeline":{"status":"failed"},"detailed_merge_status":"discussions_not_resolved"}"#.utf8), url: "u", iid: "5")
        check(mr == MRStatus(url: "u", iid: "5", state: "opened", pipeline: "failed", notes: 8, unresolved: true), "sync: MR parse")
        let api = SyncParse.mrAPI("https://gitlab.example.com/team-a/data-service/-/merge_requests/42")
        check(api?.host == "gitlab.example.com" && api?.path == "projects/team-a%2Fdata-service/merge_requests/42", "sync: MR API path")

        // New-comment counts are per source: a source showing up later starts at its own count.
        var si = SyncInfo(checked: Date())
        si.mrs = [MRStatus(url: "m1", iid: "1", state: "opened", pipeline: nil, notes: 4, unresolved: false)]
        var seen = SyncSeen.baseline(nil, si)
        check(seen.newComments(si) == 0, "sync: first sight is not new")
        si.jiraComments = 9   // ticket moved to in progress: Jira comments fetched for the first time
        seen = SyncSeen.baseline(seen, si)
        check(seen.newComments(si) == 0, "sync: newly fetched source baselines, no false badge")
        si.mrs[0].notes = 6; si.jiraComments = 10
        check(seen.newComments(si) == 3, "sync: real new comments counted per source")
        check(SyncSeen.baseline(seen, si).newComments(si) == 3, "sync: baseline keeps unseen counts")

        // Session log line
        var lg = Item.new(type: .ticket, title: "L", url: nil, parent: nil, id: "l")
        lg.appendBullet("one", toSection: "Log"); lg.appendBullet("two", toSection: "Log")
        check(lg.body.hasSuffix("## Log\n- one\n- two"), "session: log section created once, bullets appended")

        // MCP server
        let mcp = MCPServer(store: store)
        func rpc(_ method: String, _ params: [String: Any] = [:], id: Int = 1) -> [String: Any] {
            let req = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "method": method, "params": params])
            let out = mcp.handle(String(decoding: req, as: UTF8.self)) ?? "{}"
            return (try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any]) ?? [:]
        }
        func tool(_ name: String, _ args: [String: Any]) -> (text: String, error: Bool) {
            let r = rpc("tools/call", ["name": name, "arguments": args])["result"] as? [String: Any] ?? [:]
            let text = ((r["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
            return (text, r["isError"] as? Bool ?? true)
        }
        let ini = rpc("initialize", ["protocolVersion": "2025-03-26", "capabilities": [:], "clientInfo": ["name": "t", "version": "1"]])["result"] as? [String: Any]
        check(ini?["protocolVersion"] as? String == "2025-03-26" && (ini?["capabilities"] as? [String: Any])?["tools"] != nil, "mcp: initialize negotiates version")
        check(mcp.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil, "mcp: notifications get no reply")
        let names = ((rpc("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        check(names.count == 8 && names.contains("focal_check_action"), "mcp: 8 tools listed")
        check((rpc("nope")["error"] as? [String: Any])?["code"] as? Int == -32601, "mcp: unknown method error")
        let made2 = tool("focal_create_item", ["type": "checklist", "title_or_link": "MCP list"])
        let mid = store.items.first { $0.title == "MCP list" }?.id ?? ""
        check(!made2.error && !mid.isEmpty, "mcp: create item")
        _ = tool("focal_add_action", ["id": mid, "text": "pack the charger"])
        _ = tool("focal_add_action", ["id": mid, "text": "pack the laptop"])
        check(store.item(mid)?.body.contains("## Items\n- [ ] pack the charger\n- [ ] pack the laptop") == true, "mcp: add actions to the type's section")
        check(tool("focal_check_action", ["id": mid, "text": "pack"]).error, "mcp: ambiguous match refused")
        check(!tool("focal_check_action", ["id": mid, "text": "CHARGER"]).error && store.item(mid)?.body.contains("- [x] pack the charger") == true, "mcp: check by unique substring")
        _ = tool("focal_check_action", ["id": mid, "text": "pack the charger"])
        check(store.item(mid)?.body.contains("- [x] pack the charger") == true, "mcp: check is idempotent")
        _ = tool("focal_set_status", ["id": mid, "status": "doing"])
        _ = tool("focal_update_section", ["id": mid, "section": "Notes", "content": "- from another model"])
        check(store.item(mid)?.status == .doing && store.item(mid)?.body.contains("\n\n## Notes\n- from another model") == true, "mcp: status and new section")
        _ = tool("focal_update_section", ["id": mid, "section": "Notes", "content": "- replaced"])
        check(store.item(mid)?.body.contains("from another model") == false && store.item(mid)?.body.contains("- [x] pack the charger") == true, "mcp: section replaced, rest kept")
        check(tool("focal_list_items", ["query": "MCP list"]).text.contains("\(mid) | checklist | doing | 1/2"), "mcp: list shows progress")
        check(tool("focal_get_item", ["id": mid]).text.contains("Next action: pack the laptop"), "mcp: get item")
        check(tool("focal_get_item", ["id": "nope"]).error, "mcp: missing item is an error")
        // An edit made outside the app is not lost when the app changes the same item next.
        let ext = store.item(mid)!.serialized().replacingOccurrences(of: "- replaced", with: "- edited elsewhere")
        try? ext.write(to: store.fileURL(mid), atomically: true, encoding: .utf8)
        store.mutate(mid) { $0["status"] = "blocked" }
        check(store.item(mid)?.body.contains("edited elsewhere") == true && store.item(mid)?.status == .blocked, "outside edit kept when the app writes next")

        // Focus session timing
        let fs = FocusSession(item: a.id, action: "first A", minutes: 25)
        check(abs(fs.remaining() - 1500) < 2, "session: 25 minutes")
        fs.pause(); let left = fs.remaining(); fs.add(minutes: 5)
        check(abs(fs.remaining() - left - 300) < 0.01 && fs.phase == .paused, "session: pause holds, +5 adds")
        fs.resume(); fs.finish(alert: false)
        check(fs.phase == .review && fs.remaining() == 0, "session: finish goes to review")
        check(FocusSession.clock(61) == "1:01" && FocusSession.clock(0.2) == "0:01", "session: clock format")
    }
}
