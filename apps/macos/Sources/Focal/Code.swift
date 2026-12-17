import Foundation
import AppKit

/// Local code: linked MRs for tickets, and git worktrees under the repos folder.
/// Layout: <reposBase>/<repo>/.git is a bare repo; each worktree is <reposBase>/<repo>/<branch>.
enum Code {
    static let defaultBase = NSHomeDirectory() + "/code"

    static var reposBase: String {
        let s = UserDefaults.standard.string(forKey: "reposBase") ?? ""
        return s.isEmpty ? defaultBase : (s as NSString).expandingTildeInPath
    }
    static var helper: String? {
        let s = UserDefaults.standard.string(forKey: "worktreeHelper") ?? ""
        guard !s.isEmpty else { return nil }
        let p = (s as NSString).expandingTildeInPath
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }
    static var branchPrefix: String { UserDefaults.standard.string(forKey: "branchPrefix") ?? "" }
    static var editor: String {
        let s = UserDefaults.standard.string(forKey: "editorApp") ?? ""
        return s.isEmpty ? "Zed" : s
    }

    // MARK: Repos

    static func repos() -> [String] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: reposBase)) ?? []
        return names.filter { fm.fileExists(atPath: "\(reposBase)/\($0)/.git") }.sorted()
    }

    static func container(_ repo: String) -> String { "\(reposBase)/\(repo)" }

    /// MR URLs linked to an item: its own URL for MRs, `mrs:` for tickets/epics.
    static func mrURLs(_ item: Item) -> [String] {
        if item.type == .mr, let u = item.url { return [u] }
        return (item["mrs"] ?? "").components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains("/merge_requests/") }
    }

    static func mrRef(_ url: String) -> (repo: String, iid: String)? {
        let ns = url as NSString
        let re = try! NSRegularExpression(pattern: #"^(https?://[^/]+/.+?)/-/merge_requests/(\d+)"#)
        guard let m = re.firstMatch(in: url, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)))
    }

    static func repoFor(_ item: Item) -> String? {
        let known = repos()
        if let r = item["repo"], known.contains(r) { return r }
        for u in mrURLs(item) {
            if let ref = mrRef(u), let name = ref.repo.split(separator: "/").last.map(String.init), known.contains(name) { return name }
        }
        return nil
    }

    static func ticketKey(_ item: Item) -> String? {
        item["key"] ?? LinkRef.jiraKey(in: item.url ?? "") ?? LinkRef.jiraKey(in: item.title)
    }

    // MARK: Git

    struct Worktree: Equatable { let path: String; let branch: String }

    static func git(_ args: [String], timeout: TimeInterval = 30) async -> ProcResult {
        await Proc.run("/usr/bin/git", args, env: Tools.shared.childEnv(), timeout: timeout, maxBytes: 2_000_000)
    }

    static func worktrees(_ repo: String) async -> [Worktree] {
        let r = await git(["-C", container(repo), "worktree", "list", "--porcelain"])
        var out: [Worktree] = []
        var path: String?
        for line in r.outText.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("worktree ") { path = String(line.dropFirst(9)) }
            else if line.hasPrefix("branch refs/heads/"), let p = path { out.append(Worktree(path: p, branch: String(line.dropFirst(18)))) }
            else if line.isEmpty { path = nil }
        }
        return out
    }

    /// Existing worktree for this item: the MR's source branch first, else a branch containing the ticket key.
    static func findWorktree(_ item: Item, repo: String) async -> Worktree? {
        let all = await worktrees(repo)
        if let b = item["branch"], let w = all.first(where: { $0.branch == b }) { return w }
        if let k = ticketKey(item)?.lowercased() {
            let hits = all.filter { $0.branch.lowercased().contains(k) }
            if hits.count >= 1 { return hits.first }
        }
        return nil
    }

    static func suggestedBranch(_ item: Item) -> String {
        if let b = item["branch"], !b.isEmpty { return b }
        let key = ticketKey(item) ?? item.id
        var head = [branchPrefix, key].filter { !$0.isEmpty }.joined(separator: "-")
        let stop: Set<String> = ["a", "an", "the", "for", "of", "to", "and", "in", "on", "with", "how", "without"]
        let words = item.title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { !stop.contains($0) && $0 != key.lowercased() && !key.lowercased().contains($0) }
        for w in words {
            if head.count + 1 + w.count > 50 { break }
            head += "-" + w
        }
        return head
    }

    /// Create (or reuse) the worktree. Uses the optional worktree helper script when it supports the repo, else plain git.
    static func create(repo: String, branch: String, remote: Bool) async -> (ok: Bool, log: String, path: String?) {
        var log = ""
        if let helper = helper {
            let r = await Proc.run("/bin/bash", [helper, remote ? "checkout-remote" : "create-local", repo, branch],
                                   env: Tools.shared.childEnv(), timeout: 180, maxBytes: 200_000)
            log = r.outText + r.errText
            if r.status == 0 {
                let path = log.split(separator: "\n").first { $0.hasPrefix("worktree: ") }.map { String($0.dropFirst(10)) }
                return (true, log, path ?? "\(container(repo))/\(branch)")
            }
            if !log.contains("unsupported repository") { return (false, log, nil) }
            log += "\nHelper doesn't support \(repo); using git directly.\n"
        }
        let c = container(repo)
        let path = "\(c)/\(branch)"
        let f = await git(["-C", c, "fetch", "origin", "--prune"], timeout: 120)
        log += f.errText
        let remoteRef = await git(["-C", c, "rev-parse", "--verify", "--quiet", "refs/remotes/origin/\(branch)"])
        let localRef = await git(["-C", c, "rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"])
        var args = ["-C", c, "worktree", "add"]
        if localRef.status == 0 {
            args += [path, branch]
        } else if remoteRef.status == 0 {
            args += ["--track", "-b", branch, path, "origin/\(branch)"]
        } else {
            let head = await git(["-C", c, "symbolic-ref", "--short", "refs/remotes/origin/HEAD"])
            let base = head.status == 0 ? head.outText.trimmingCharacters(in: .whitespacesAndNewlines) : "origin/main"
            args += ["--no-track", "-b", branch, path, base]
        }
        let r = await git(args, timeout: 120)
        log += r.outText + r.errText
        if r.status == 0 { open(path) }
        return (r.status == 0, log, r.status == 0 ? path : nil)
    }

    static func open(_ path: String) {
        let app = editor
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", "-a", app, path]
        try? p.run()
    }

    static func openTerminal(_ path: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", "Terminal", path]
        try? p.run()
    }

    // MARK: MRs

    struct FoundMR { let url: String; let iid: Int; let state: String; let branch: String; let title: String }

    /// GitLab MR search by ticket key (GET only).
    static func findMRs(key: String, repo: String?) async -> [FoundMR] {
        guard let glab = Tools.shared.exe("glab") else { return [] }
        var path = "merge_requests?scope=all&state=all&in=title&per_page=20&search=\(key)"
        if let repo, let project = await projectPath(repo) {
            path = "projects/\(SourceRef.enc(project))/merge_requests?state=all&in=title&per_page=20&search=\(key)"
        }
        let r = await Proc.run(glab, ["api", "--method", "GET", path],
                               env: Tools.shared.childEnv(), timeout: 30, maxBytes: 3_000_000)
        guard r.status == 0, let arr = (try? JSONSerialization.jsonObject(with: r.out)) as? [[String: Any]] else { return [] }
        return arr.compactMap { m in
            guard let url = m["web_url"] as? String, let iid = m["iid"] as? Int else { return nil }
            let title = m["title"] as? String ?? ""
            let branch = m["source_branch"] as? String ?? ""
            // keep only MRs that really reference this key (search is fuzzy)
            guard title.contains(key) || branch.contains(key) || ((m["description"] as? String)?.contains(key) ?? false) else { return nil }
            return FoundMR(url: url, iid: iid, state: m["state"] as? String ?? "", branch: branch, title: title)
        }
        .sorted { ($0.state == "opened" ? 0 : $0.state == "merged" ? 1 : 2, -$0.iid) < ($1.state == "opened" ? 0 : $1.state == "merged" ? 1 : 2, -$1.iid) }
    }

    /// GitLab project path (group/repo) from the local repo's origin remote.
    static func projectPath(_ repo: String) async -> String? {
        let r = await git(["-C", container(repo), "remote", "get-url", "origin"])
        guard r.status == 0 else { return nil }
        var u = r.outText.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.hasSuffix(".git") { u = String(u.dropLast(4)) }
        if let i = u.range(of: "://") { u = String(u[i.upperBound...]); if let s = u.firstIndex(of: "/") { u = String(u[u.index(after: s)...]) } }
        else if let c = u.firstIndex(of: ":") { u = String(u[u.index(after: c)...]) }
        return u.isEmpty ? nil : u
    }

    /// Worktree whose branch contains the ticket key, searched across every local repo.
    static func findWorktreeAnywhere(_ item: Item) async -> (repo: String, wt: Worktree)? {
        guard let k = ticketKey(item)?.lowercased() else { return nil }
        for repo in repos() {
            if let w = await worktrees(repo).first(where: { $0.branch.lowercased().contains(k) }) { return (repo, w) }
        }
        return nil
    }

    static func mrSourceBranch(_ url: String) async -> String? {
        guard let glab = Tools.shared.exe("glab"), let ref = mrRef(url) else { return nil }
        let r = await Proc.run(glab, ["mr", "view", ref.iid, "-R", ref.repo, "-F", "json"], env: Tools.shared.childEnv(), timeout: 30, maxBytes: 3_000_000)
        guard r.status == 0, let j = (try? JSONSerialization.jsonObject(with: r.out)) as? [String: Any] else { return nil }
        return j["source_branch"] as? String
    }
}

// MARK: - Jira epic children -> ticket items

extension Code {
    struct JiraChild: Equatable { let key: String; let summary: String; let status: Status }

    static func isJiraKey(_ s: String) -> Bool { s.range(of: #"^[A-Z][A-Z0-9]+-\d+$"#, options: .regularExpression) != nil }

    /// Parses `acli jira workitem search --json` output.
    static func parseJiraChildren(_ json: Data) -> [JiraChild] {
        guard let arr = try? JSONSerialization.jsonObject(with: json) as? [[String: Any]] else { return [] }
        return arr.compactMap { o in
            guard let key = o["key"] as? String, isJiraKey(key),
                  let f = o["fields"] as? [String: Any] else { return nil }
            let summary = (f["summary"] as? String) ?? key
            let cat = ((f["status"] as? [String: Any])?["statusCategory"] as? [String: Any])?["key"] as? String
            let st: Status = cat == "done" ? .done : cat == "indeterminate" ? .doing : .todo
            return JiraChild(key: key, summary: summary, status: st)
        }
    }

    /// Read-only: `acli jira workitem search --jql "parent = KEY"`.
    static func jiraChildren(epicKey: String) async -> (children: [JiraChild], error: String?) {
        guard isJiraKey(epicKey) else { return ([], "Not a Jira key: \(epicKey)") }
        guard let acli = Tools.shared.exe("acli") else { return ([], "acli not installed") }
        let r = await Proc.run(acli, ["jira", "workitem", "search", "--jql", "parent = \(epicKey)", "--fields", "key,summary,status", "--limit", "200", "--json"],
                               env: Tools.shared.childEnv(), timeout: 30, maxBytes: 5_000_000)
        if r.status != 0 { return ([], String(r.errText.prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines)) }
        return (parseJiraChildren(r.out), nil)
    }
}

extension Store {
    /// Creates a ticket item under `epicID` for each Jira child not already present. Returns how many were added.
    @discardableResult
    func importJiraChildren(_ kids: [Code.JiraChild], into epicID: String, browseBase: String?) -> Int {
        let keys = Set(kids.map(\.key))
        // Already in Focal but not filed under this epic: link it, don't duplicate.
        for it in items where it.id != epicID && it.parent == nil && it.type == .ticket {
            if let k = Code.ticketKey(it), keys.contains(k) { mutate(it.id) { $0["parent"] = epicID } }
        }
        let existing = Set(items.compactMap { Code.ticketKey($0) })
        var added = 0
        for k in kids where !existing.contains(k.key) {
            let it = create(type: .ticket, title: k.summary, url: browseBase.map { "\($0)/browse/\(k.key)" }, parent: epicID)
            mutate(it.id) { $0["key"] = k.key; $0["status"] = k.status.rawValue }
            added += 1
        }
        return added
    }
}
