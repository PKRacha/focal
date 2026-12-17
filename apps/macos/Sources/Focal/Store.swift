import Foundation
import Observation

/// Owns every item and is the single write path to disk.
/// Every write: read current bytes -> compare with expected -> back up current bytes -> atomic replace.
@Observable @MainActor
final class Store {
    private(set) var items: [Item] = []
    private(set) var root: URL
    var rootError: String?
    /// Exact on-disk text as last read or written, per item id.
    private(set) var diskText: [String: String] = [:]
    /// Malformed files we refuse to touch.
    private(set) var malformed: [String] = []
    /// For undoing the last AI change per item: (text before, text AI wrote).
    private(set) var undoable: [String: (before: String, after: String)] = [:]

    init() {
        root = Paths.dataRoot()
        load()
    }

    var itemsDir: URL { root.appendingPathComponent("items") }
    var historyDir: URL { root.appendingPathComponent("history") }
    var aiDir: URL { root.appendingPathComponent("ai") }
    func fileURL(_ id: String) -> URL { itemsDir.appendingPathComponent("\(id).md") }

    func setRoot(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: "dataRoot")
        root = url
        load()
    }

    func load() {
        rootError = nil
        let fm = FileManager.default
        do {
            for d in [itemsDir, historyDir, aiDir] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
            let ignore = root.appendingPathComponent(".gitignore")
            if !fm.fileExists(atPath: ignore.path) { try "*\n".write(to: ignore, atomically: true, encoding: .utf8) }
            let probe = root.appendingPathComponent(".focal-probe")
            try "ok".write(to: probe, atomically: false, encoding: .utf8)
            try fm.removeItem(at: probe)
        } catch {
            rootError = "Can't use data folder \(root.path): \(error.localizedDescription)"
            items = []
            return
        }
        var loaded: [Item] = []
        var disk: [String: String] = [:]
        var bad: [String] = []
        let files = (try? fm.contentsOfDirectory(at: itemsDir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "md" {
            guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
            if let it = Item.parse(text), it.id == f.deletingPathExtension().lastPathComponent {
                loaded.append(it)
                disk[it.id] = text
            } else {
                bad.append(f.lastPathComponent)
            }
        }
        diskText = disk
        malformed = bad
        items = loaded.sorted { $0.updated > $1.updated }
    }

    /// Pick up edits made outside the app (another editor, git pull).
    func reloadChanged() {
        guard rootError == nil else { return }
        let before = diskText
        load()
        if before != diskText { items = items } // trigger observation
    }

    func item(_ id: String) -> Item? { items.first { $0.id == id } }

    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var reloadPending = false

    /// Watches data/items (atomic writes are renames, so the folder changes) and reloads shortly after.
    func watch() {
        guard watcher == nil else { return }
        let fd = open(itemsDir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.reloadPending else { return }
                self.reloadPending = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    MainActor.assumeIsolated { self.reloadPending = false; self.reloadChanged() }
                }
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
    }

    /// After the data folder was replaced (restore), watch the new items folder.
    func resetWatch() {
        watcher?.cancel()
        watcher = nil
        watch()
    }

    func children(of id: String) -> [Item] { items.filter { $0.parent == id } }

    // MARK: Writes

    enum WriteResult { case ok, conflict(current: String?) }

    @discardableResult
    private func write(_ id: String, _ text: String, expected: String??, backupTag: String?) -> WriteResult {
        let url = fileURL(id)
        let current = try? String(contentsOf: url, encoding: .utf8)
        if let expected, current != expected { return .conflict(current: current) }
        if let current, let tag = backupTag ?? (current != diskText[id] ? "external" : nil) {
            backup(id, current, tag: tag)
        }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            diskText[id] = text
            return .ok
        } catch {
            rootError = "Write failed: \(error.localizedDescription)"
            return .conflict(current: current)
        }
    }

    private func backup(_ id: String, _ text: String, tag: String) {
        let dir = historyDir.appendingPathComponent(id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ts = Self.stamp()
        try? text.write(to: dir.appendingPathComponent("\(ts).\(tag).md"), atomically: true, encoding: .utf8)
        // keep the newest 40
        if let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), files.count > 40 {
            for f in files.prefix(files.count - 40) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
        }
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f.string(from: Date())
    }

    private func touch(_ item: inout Item) {
        item["updated"] = ISO8601DateFormatter().string(from: Date())
    }

    private func replaceInMemory(_ item: Item) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item } else { items.insert(item, at: 0) }
    }

    /// User edit from the UI. In-app intent wins; any external version is preserved in history.
    func save(_ item: Item) {
        var it = item
        touch(&it)
        write(it.id, it.serialized(), expected: nil, backupTag: nil)
        replaceInMemory(it)
    }

    func mutate(_ id: String, _ change: (inout Item) -> Void) {
        // Apply the change to the newest version on disk, so an edit made outside the app
        // (an editor, the MCP server) isn't overwritten by a stale in-memory copy.
        if let cur = try? String(contentsOf: fileURL(id), encoding: .utf8), cur != diskText[id],
           let fresh = Item.parse(cur), fresh.id == id {
            diskText[id] = cur
            replaceInMemory(fresh)
        }
        guard var it = item(id) else { return }
        let before = it.serialized()
        change(&it)
        guard it.serialized() != before else { return }  // no-op: don't touch disk (avoids spurious AI conflicts)
        save(it)
    }

    func create(type: ItemType, title: String, url: String?, parent: String?) -> Item {
        var base = title.slug
        if base.isEmpty { base = type.rawValue }
        var id = base
        var n = 2
        while FileManager.default.fileExists(atPath: fileURL(id).path) || item(id) != nil {
            id = "\(base)-\(n)"; n += 1
        }
        let it = Item.new(type: type, title: title, url: url, parent: parent, id: id)
        write(id, it.serialized(), expected: .some(nil), backupTag: nil)
        replaceInMemory(it)
        return it
    }

    func delete(_ id: String) {
        let trash = root.appendingPathComponent("trash")
        try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let dst = trash.appendingPathComponent("\(id).\(Self.stamp()).md")
        try? FileManager.default.moveItem(at: fileURL(id), to: dst)
        items.removeAll { $0.id == id }
        diskText[id] = nil
    }

    // MARK: AI apply / undo (revision-checked)

    enum ApplyResult { case applied, conflict(savedAt: URL), invalid(String) }

    static let linkKeys = ["url", "sources", "parent", "mrs", "repo", "branch"]

    static func sameIgnoringLinkKeys(_ a: Item, _ b: Item) -> Bool {
        var x = a, y = b
        for k in linkKeys + ["updated"] { x[k] = nil; y[k] = nil }
        return x.serialized() == y.serialized()
    }

    func applyAI(id: String, newText: String, snapshot: String) -> ApplyResult {
        guard var it = Item.parse(newText) else { return .invalid("AI returned an item that doesn't parse.") }
        guard let original = Item.parse(snapshot) else { return .invalid("Original item is malformed.") }
        // Identity keys are app-owned: restore them.
        it["id"] = original.id
        it["type"] = original["type"]
        it["created"] = original["created"]
        it["focal"] = "1"
        // Keys that drive fetches are user-owned: the model can't add or change them.
        it["url"] = original["url"]
        it["sources"] = original["sources"]
        it["parent"] = original["parent"]
        it["mrs"] = original["mrs"]
        it["repo"] = original["repo"]
        it["branch"] = original["branch"]
        if let k = it["key"], k.range(of: #"^[A-Z][A-Z0-9]+-\d+$"#, options: .regularExpression) == nil { it["key"] = original["key"] }
        touch(&it)
        var base = snapshot
        var text = it.serialized()
        var result = write(id, text, expected: .some(base), backupTag: "pre-ai")
        // Rebase when the only change since the snapshot is in app-owned link keys (background MR/repo/branch
        // lookups) or `updated`: carry those over and apply. Any edit to content, title or status stays a conflict.
        if case .conflict(let cur?) = result, let current = Item.parse(cur), Self.sameIgnoringLinkKeys(current, original) {
            for k in Self.linkKeys { it[k] = current[k] }
            text = it.serialized()
            base = cur
            result = write(id, text, expected: .some(base), backupTag: "pre-ai")
        }
        switch result {
        case .ok:
            undoable[id] = (base, text)
            replaceInMemory(it)
            return .applied
        case .conflict:
            let dir = historyDir.appendingPathComponent(id)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("\(Self.stamp()).ai-conflict.md")
            try? text.write(to: url, atomically: true, encoding: .utf8)
            return .conflict(savedAt: url)
        }
    }

    /// Replace the current file with a saved version (undo, or "use AI version"). Current bytes always go to history.
    func restore(id: String, text: String) {
        guard let it = Item.parse(text) else { return }
        write(id, text, expected: nil, backupTag: "pre-restore")
        replaceInMemory(it)
    }

    func undoAI(_ id: String) {
        guard let u = undoable[id] else { return }
        restore(id: id, text: u.before)
        undoable[id] = nil
    }

    // MARK: AI history (prompt + reply only)

    func appendHistory(_ id: String, prompt: String, reply: String, model: String, outcome: String) {
        let url = aiDir.appendingPathComponent("\(id).jsonl")
        let rec: [String: String] = ["ts": ISO8601DateFormatter().string(from: Date()), "prompt": prompt, "reply": reply, "model": model, "outcome": outcome]
        guard let d = try? JSONSerialization.data(withJSONObject: rec), let line = String(data: d, encoding: .utf8) else { return }
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        lines.append(line)
        if lines.count > 50 { lines = Array(lines.suffix(50)) }
        try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    func history(_ id: String) -> [[String: String]] {
        let url = aiDir.appendingPathComponent("\(id).jsonl")
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: String]
        }
    }

    func clearHistory(_ id: String) {
        try? FileManager.default.removeItem(at: aiDir.appendingPathComponent("\(id).jsonl"))
    }
}
