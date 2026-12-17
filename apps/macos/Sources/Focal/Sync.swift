import Foundation
import SwiftUI

// MARK: - Live status sync (read-only). Results live in data/sync.json, never in item files:
// writing items every 10 minutes would reorder the board and collide with Ask AI runs.

struct MRStatus: Codable, Equatable {
    var url: String
    var iid: String
    var state: String            // opened | merged | closed
    var pipeline: String?        // success | failed | running | pending | canceled …
    var notes: Int
    var unresolved: Bool
}

struct SyncInfo: Codable, Equatable {
    var jiraStatus: String?
    var jiraCategory: String?    // new | indeterminate | done
    var jiraComments: Int?
    var mrs: [MRStatus] = []
    var checked: Date

    /// Comment count per source ("jira", or an MR URL). A source missing here wasn't fetched.
    var counts: [String: Int] {
        var c: [String: Int] = [:]
        if let j = jiraComments { c["jira"] = j }
        for m in mrs { c[m.url] = m.notes }
        return c
    }
}

/// What the user has already seen, per source, so a source that appears later (a ticket moving to
/// in progress, an MR linked later, a fetch that failed before) starts at its current count, not zero.
struct SyncSeen: Codable, Equatable {
    var counts: [String: Int] = [:]
    var jiraStatus: String?

    static func of(_ i: SyncInfo) -> SyncSeen { SyncSeen(counts: i.counts, jiraStatus: i.jiraStatus) }

    /// Baselines sources seen for the first time; keeps what was already seen.
    static func baseline(_ seen: SyncSeen?, _ i: SyncInfo) -> SyncSeen {
        var s = seen ?? SyncSeen(jiraStatus: i.jiraStatus)
        for (k, v) in i.counts where s.counts[k] == nil { s.counts[k] = v }
        if s.jiraStatus == nil { s.jiraStatus = i.jiraStatus }
        return s
    }

    func newComments(_ i: SyncInfo) -> Int {
        i.counts.reduce(0) { $0 + max(0, $1.value - (counts[$1.key] ?? $1.value)) }
    }
}

struct SyncFile: Codable {
    var info: [String: SyncInfo] = [:]
    var seen: [String: SyncSeen] = [:]
    var last: Date?
}

struct Badge: Identifiable, Equatable {
    var id: String { text }
    let text: String
    let symbol: String
    let color: Color
    var strong = false
}

enum SyncParse {
    /// `acli jira workitem search --fields key,status --json` -> key: (name, category)
    static func jiraStatuses(_ data: Data) -> [String: (String, String)] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var out: [String: (String, String)] = [:]
        for o in arr {
            guard let k = o["key"] as? String, let st = (o["fields"] as? [String: Any])?["status"] as? [String: Any],
                  let name = st["name"] as? String else { continue }
            out[k] = (name, (st["statusCategory"] as? [String: Any])?["key"] as? String ?? "")
        }
        return out
    }

    /// `acli jira workitem view KEY --fields comment --json` -> comment total
    static func jiraCommentTotal(_ data: Data) -> Int? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let c = (o["fields"] as? [String: Any])?["comment"] as? [String: Any] else { return nil }
        return c["total"] as? Int
    }

    /// GitLab `GET projects/:id/merge_requests/:iid`
    static func mr(_ data: Data, url: String, iid: String) -> MRStatus? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let state = o["state"] as? String else { return nil }
        let pipe = (o["head_pipeline"] as? [String: Any])?["status"] as? String
        let unresolved = (o["detailed_merge_status"] as? String) == "discussions_not_resolved"
            || (o["blocking_discussions_resolved"] as? Bool) == false
        return MRStatus(url: url, iid: iid, state: state, pipeline: pipe, notes: o["user_notes_count"] as? Int ?? 0, unresolved: unresolved)
    }

    /// host + "group/project" from an MR web URL.
    static func mrAPI(_ url: String) -> (host: String, path: String, iid: String)? {
        guard let ref = Code.mrRef(url), let u = URL(string: ref.repo), let host = u.host else { return nil }
        let path = u.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !path.isEmpty else { return nil }
        return (host, "projects/\(path.replacingOccurrences(of: "/", with: "%2F"))/merge_requests/\(ref.iid)", ref.iid)
    }
}

@Observable @MainActor
final class SyncCenter {
    private(set) var file = SyncFile()
    var running = false
    var lastError: String?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var root: URL?
    static let interval: TimeInterval = 600

    private func url(_ store: Store) -> URL { store.root.appendingPathComponent("sync.json") }

    func start(store: Store) {
        if root != store.root {
            root = store.root
            let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
            file = (try? Data(contentsOf: url(store))).flatMap { try? dec.decode(SyncFile.self, from: $0) } ?? SyncFile()
        }
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self, weak store] _ in
            Task { @MainActor in if let self, let store { await self.refresh(store) } }
        }
        if (file.last.map { Date().timeIntervalSince($0) } ?? .infinity) > 120 {
            Task { await refresh(store) }
        }
    }

    /// Read sync.json again (after a restore).
    func reload(_ store: Store) {
        root = nil
        start(store: store)
    }

    private func save(_ store: Store) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = [.sortedKeys]
        if let d = try? enc.encode(file) { try? d.write(to: url(store), options: .atomic) }
    }

    /// Opening an item clears its "new" badges.
    func markSeen(_ id: String) {
        guard let i = file.info[id] else { return }
        let s = SyncSeen.of(i)
        guard file.seen[id] != s else { return }
        file.seen[id] = s
        if let store = AppState.shared?.store { save(store) }
    }

    static func jiraKey(_ it: Item) -> String? {
        guard it.type == .ticket || it.type == .epic, let k = Code.ticketKey(it), Code.isJiraKey(k) else { return nil }
        return k
    }

    func refresh(_ store: Store) async {
        guard !running else { return }
        running = true
        defer { running = false }
        lastError = nil
        let open = store.items.filter { $0.status != .done }
        var info: [String: SyncInfo] = [:]
        let now = Date()
        let prev = file.info

        // Jira status: one batched search per 50 keys.
        var byKey: [String: [String]] = [:]
        for it in open { if let k = Self.jiraKey(it) { byKey[k, default: []].append(it.id) } }
        if !byKey.isEmpty, let acli = Tools.shared.exe("acli") {
            let keys = byKey.keys.sorted()
            for chunk in stride(from: 0, to: keys.count, by: 50).map({ Array(keys[$0..<min($0 + 50, keys.count)]) }) {
                let r = await Proc.run(acli, ["jira", "workitem", "search", "--jql", "key in (\(chunk.joined(separator: ",")))",
                                              "--fields", "key,status", "--limit", "100", "--json"],
                                       env: Tools.shared.childEnv(), timeout: 45, maxBytes: 5_000_000)
                if r.status != 0 {
                    lastError = "Jira: " + String(r.errText.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines)
                    // Keep the last known status rather than dropping every badge on a network or auth failure.
                    for k in chunk { for id in byKey[k] ?? [] where prev[id]?.jiraStatus != nil {
                        info[id, default: SyncInfo(checked: now)].jiraStatus = prev[id]?.jiraStatus
                        info[id]?.jiraCategory = prev[id]?.jiraCategory
                    } }
                    continue
                }
                for (k, st) in SyncParse.jiraStatuses(r.out) {
                    for id in byKey[k] ?? [] { info[id, default: SyncInfo(checked: now)].jiraStatus = st.0; info[id]?.jiraCategory = st.1 }
                }
            }
            // Comment counts only for work in progress (one call each; search can't return comments).
            for it in open where it.status == .doing || it.status == .blocked {
                guard let k = Self.jiraKey(it) else { continue }
                let r = await Proc.run(acli, ["jira", "workitem", "view", k, "--fields", "comment", "--json"],
                                       env: Tools.shared.childEnv(), timeout: 30, maxBytes: 5_000_000)
                if r.status == 0, let n = SyncParse.jiraCommentTotal(r.out) { info[it.id, default: SyncInfo(checked: now)].jiraComments = n }
                else if let old = prev[it.id]?.jiraComments { info[it.id, default: SyncInfo(checked: now)].jiraComments = old }
            }
        }

        // MRs: the item's own MR, or the `mrs:` linked from a ticket.
        if let glab = Tools.shared.exe("glab") {
            var cache: [String: MRStatus] = [:]
            for it in open {
                for u in Code.mrURLs(it).prefix(3) {
                    if cache[u] == nil, let api = SyncParse.mrAPI(u) {
                        let r = await Proc.run(glab, ["api", "--method", "GET", "--hostname", api.host, api.path],
                                               env: Tools.shared.childEnv(), timeout: 30, maxBytes: 3_000_000)
                        if r.status == 0, let m = SyncParse.mr(r.out, url: u, iid: api.iid) { cache[u] = m }
                        else if r.status != 0 { lastError = "GitLab: " + String(r.errText.prefix(120)).trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    if let m = cache[u] ?? prev[it.id]?.mrs.first(where: { $0.url == u }) { info[it.id, default: SyncInfo(checked: now)].mrs.append(m) }
                }
            }
        }

        // First sight of an item: what exists now counts as seen, so nothing old shows as "new".
        for (id, i) in info { file.seen[id] = SyncSeen.baseline(file.seen[id], i) }
        // The item open right now is being looked at.
        if let sel = AppState.shared?.selection, let i = info[sel] { file.seen[sel] = SyncSeen.of(i) }
        withAnimation(.snappy) { file.info = info; file.last = now }
        save(store)
    }

    func badges(_ it: Item) -> [Badge] {
        guard it.status != .done, let i = file.info[it.id] else { return [] }
        let seen = file.seen[it.id]
        var out: [Badge] = []
        let red = Status.blocked.color, green = Status.done.color
        for m in i.mrs {
            let tag = Code.mrURLs(it).count > 1 || it.type != .mr ? " !\(m.iid)" : ""
            switch m.pipeline {
            case "failed": out.append(Badge(text: "CI failed" + tag, symbol: "xmark.octagon.fill", color: red, strong: true))
            case "running", "pending": out.append(Badge(text: "CI running" + tag, symbol: "hourglass", color: Theme.accent))
            default: break
            }
            if m.state == "merged" { out.append(Badge(text: "Merged" + tag, symbol: "arrow.triangle.merge", color: green, strong: true)) }
            if m.state == "closed" { out.append(Badge(text: "MR closed" + tag, symbol: "xmark.circle", color: Theme.text2)) }
            if m.state == "opened" && m.unresolved { out.append(Badge(text: "Open threads" + tag, symbol: "text.bubble", color: .orange)) }
        }
        let new = seen?.newComments(i) ?? 0
        if new > 0 { out.append(Badge(text: "\(new) new comment\(new == 1 ? "" : "s")", symbol: "bubble.left.fill", color: Theme.accent, strong: true)) }
        if let s = i.jiraStatus {
            let changed = seen?.jiraStatus != nil && seen?.jiraStatus != s
            let done = i.jiraCategory == "done"
            out.append(Badge(text: done ? "Done in Jira" : "Jira: \(s)", symbol: done ? "checkmark.circle" : "ticket",
                             color: done ? green : (changed ? Theme.accent : Theme.text3), strong: done || changed))
        }
        return out
    }
}

struct BadgeRow: View {
    let badges: [Badge]
    var body: some View {
        if !badges.isEmpty {
            FlowLayout(spacing: 5) {
                ForEach(badges) { b in
                    HStack(spacing: 4) {
                        Image(systemName: b.symbol).font(.system(size: 9))
                        Text(b.text).lineLimit(1)
                    }
                    .font(.racha(10.5, b.strong ? .semibold : .regular))
                    .foregroundStyle(b.color)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(b.color.opacity(b.strong ? 0.12 : 0.06)))
                    .transition(.scale.combined(with: .opacity))
                }
            }
        }
    }
}
