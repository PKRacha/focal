import Foundation

// MARK: - Paths

enum Paths {
    /// FOCAL_DATA, else the folder picked in Settings, else:
    /// - a build next to its source (Package.swift beside Focal.app): <that folder>/data
    /// - an installed app (e.g. /Applications): ~/Library/Application Support/Focal/data
    static func dataRoot() -> URL {
        if let e = ProcessInfo.processInfo.environment["FOCAL_DATA"], !e.isEmpty { return URL(fileURLWithPath: e) }
        if let s = UserDefaults.standard.string(forKey: "dataRoot"), !s.isEmpty { return URL(fileURLWithPath: s) }
        let b = Bundle.main.bundleURL
        if b.pathExtension == "app" {
            if isSourceBuild { return b.deletingLastPathComponent().appendingPathComponent("data") }
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            return support.appendingPathComponent("Focal/data")
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("data")
    }

    /// True when the app was built in place by build.sh (its Package.swift sits next to the bundle).
    static var isSourceBuild: Bool {
        let b = Bundle.main.bundleURL
        return FileManager.default.fileExists(atPath: b.deletingLastPathComponent().appendingPathComponent("Package.swift").path)
    }
}

// MARK: - External tools (resolved once from the login shell; GUI apps don't get Homebrew's PATH)

final class Tools: @unchecked Sendable {
    static let shared = Tools()
    private let lock = NSLock()
    private var done = false
    private(set) var path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
    private(set) var found: [String: String] = [:]

    func resolve() {
        lock.lock(); defer { lock.unlock() }
        if done { return }
        done = true
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "echo \"__PATH=$PATH\"; for t in claude glab acli; do echo \"__$t=$(whence -p $t)\"; done"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        if (try? p.run()) != nil {
            let deadline = Date().addingTimeInterval(8)
            while p.isRunning && Date() < deadline { usleep(20_000) }
            if p.isRunning { p.terminate() }
            let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            for line in s.split(separator: "\n") where line.hasPrefix("__") {
                let kv = line.dropFirst(2).split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                if kv[0] == "PATH" { path = kv[1] } else if kv[1].hasPrefix("/") { found[kv[0]] = kv[1] }
            }
        }
        for t in ["claude", "glab", "acli"] where found[t] == nil {
            for d in ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", NSHomeDirectory() + "/.claude/local"] {
                let c = "\(d)/\(t)"
                if FileManager.default.isExecutableFile(atPath: c) { found[t] = c; break }
            }
        }
        if let o = ProcessInfo.processInfo.environment["FOCAL_CLAUDE"], !o.isEmpty { found["claude"] = o }
    }

    func exe(_ name: String) -> String? { resolve(); lock.lock(); defer { lock.unlock() }; return found[name] }

    /// Test hook (self-test only).
    func override(_ name: String, _ path: String) { resolve(); lock.lock(); found[name] = path; lock.unlock() }

    /// Minimal, explicit environment for every child process (never inherit ours).
    func childEnv() -> [String: String] {
        resolve()
        let pi = ProcessInfo.processInfo.environment
        var e: [String: String] = ["HOME": NSHomeDirectory(), "PATH": path, "LANG": "en_US.UTF-8", "NO_COLOR": "1"]
        e["USER"] = pi["USER"] ?? NSUserName()
        e["LOGNAME"] = pi["LOGNAME"] ?? NSUserName()
        for k in ["TMPDIR", "SSH_AUTH_SOCK"] { if let v = pi[k] { e[k] = v } }
        return e
    }
}

// MARK: - Process runner (concurrent drain, line callback, timeout, byte cap)

final class ProcResult: @unchecked Sendable {
    var status: Int32 = -1
    var out = Data()
    var err = Data()
    var timedOut = false
    var truncated = false
    var launchError: String?
    var outText: String { String(decoding: out, as: UTF8.self) }
    var errText: String { String(decoding: err, as: UTF8.self) }
}

enum Proc {
    static func run(_ exe: String, _ args: [String], stdin: Data? = nil, env: [String: String],
                    cwd: URL? = nil, timeout: TimeInterval, maxBytes: Int,
                    onLine: (@Sendable (String) -> Void)? = nil,
                    register: (@Sendable (Process) -> Void)? = nil) async -> ProcResult {
        await withCheckedContinuation { (cont: CheckedContinuation<ProcResult, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let res = ProcResult()
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                p.environment = env
                if let cwd { p.currentDirectoryURL = cwd }
                let o = Pipe(), e = Pipe(), i = Pipe()
                p.standardOutput = o
                p.standardError = e
                p.standardInput = stdin == nil ? FileHandle.nullDevice : i
                let lock = NSLock()
                var lineBuf = Data()

                func consume(_ d: Data) {
                    lock.lock()
                    if res.out.count + d.count <= maxBytes { res.out.append(d) } else {
                        let room = max(0, maxBytes - res.out.count)
                        res.out.append(d.prefix(room)); res.truncated = true
                    }
                    var lines: [String] = []
                    if onLine != nil {
                        lineBuf.append(d)
                        while let nl = lineBuf.firstIndex(of: 10) {
                            lines.append(String(decoding: lineBuf[lineBuf.startIndex..<nl], as: UTF8.self))
                            lineBuf.removeSubrange(lineBuf.startIndex...nl)
                        }
                    }
                    lock.unlock()
                    if let onLine { lines.forEach(onLine) }
                }

                let eof = DispatchGroup()
                eof.enter(); eof.enter()
                o.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    if d.isEmpty { h.readabilityHandler = nil; eof.leave() } else { consume(d) }
                }
                e.fileHandleForReading.readabilityHandler = { h in
                    let d = h.availableData
                    if d.isEmpty { h.readabilityHandler = nil; eof.leave() } else {
                        lock.lock(); if res.err.count < 65_536 { res.err.append(d) }; lock.unlock()
                    }
                }
                let group = DispatchGroup()
                group.enter()
                p.terminationHandler = { _ in group.leave() }
                do { try p.run() } catch {
                    res.launchError = error.localizedDescription
                    cont.resume(returning: res); return
                }
                register?(p)
                if let stdin {
                    DispatchQueue.global().async {
                        try? i.fileHandleForWriting.write(contentsOf: stdin)
                        try? i.fileHandleForWriting.close()
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    guard p.isRunning else { return }
                    lock.lock(); res.timedOut = true; lock.unlock()
                    p.terminate()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(p.processIdentifier, SIGKILL) } }
                }
                group.wait()
                // Wait for EOF on both pipes (handlers drain everything); bounded in case a grandchild holds them open.
                if eof.wait(timeout: .now() + 1) == .timedOut {
                    o.fileHandleForReading.readabilityHandler = nil
                    e.fileHandleForReading.readabilityHandler = nil
                }
                lock.lock()
                let tail = lineBuf; lineBuf = Data()
                res.status = p.terminationStatus
                lock.unlock()
                if let onLine, !tail.isEmpty { onLine(String(decoding: tail, as: UTF8.self)) }
                cont.resume(returning: res)
            }
        }
    }

    static func stop(_ p: Process) {
        guard p.isRunning else { return }
        p.terminate()
        let pid = p.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(pid, SIGKILL) } }
    }
}

// MARK: - Linked sources (fixed, read-only adapters)

struct LinkRef {
    enum Kind { case gitlabMR(repo: String, iid: String), jira(key: String) }
    let kind: Kind

    var label: String {
        switch kind {
        case .gitlabMR(_, let iid): "MR !\(iid)"
        case .jira(let key): key
        }
    }

    var openLabel: String {
        switch kind {
        case .gitlabMR: "Open in GitLab"
        case .jira: "Open in Jira"
        }
    }

    static func jiraKey(in s: String) -> String? {
        if let r = s.range(of: #"/browse/([A-Z][A-Z0-9]+-\d+)"#, options: .regularExpression) {
            return String(s[r].dropFirst("/browse/".count))
        }
        if let r = s.range(of: #"(?<![A-Za-z0-9])[A-Z][A-Z0-9]+-\d+(?![A-Za-z0-9])"#, options: .regularExpression) {
            return String(s[r])
        }
        return nil
    }

    static func from(_ item: Item) -> LinkRef? {
        if let u = item.url {
            let ns = u as NSString
            let re = try! NSRegularExpression(pattern: #"^(https?://[^/]+/.+?)/-/merge_requests/(\d+)"#)
            if let m = re.firstMatch(in: u, range: NSRange(location: 0, length: ns.length)) {
                return LinkRef(kind: .gitlabMR(repo: ns.substring(with: m.range(at: 1)), iid: ns.substring(with: m.range(at: 2))))
            }
            if u.contains("atlassian.net") || u.contains("/browse/"), let k = jiraKey(in: u) { return LinkRef(kind: .jira(key: k)) }
        }
        if item.type == .ticket || item.type == .epic, let k = item["key"] ?? jiraKey(in: item.title) {
            return LinkRef(kind: .jira(key: k))
        }
        return nil
    }

    struct Fetcher { let label: String; let tool: String; let args: [String]; let cap: Int }

    func fetchers(isEpic: Bool) -> [Fetcher] {
        switch kind {
        case .gitlabMR(let repo, let iid):
            return [
                Fetcher(label: "glab mr view !\(iid)", tool: "glab", args: ["mr", "view", iid, "-R", repo, "--comments"], cap: 80_000),
                Fetcher(label: "glab mr diff !\(iid)", tool: "glab", args: ["mr", "diff", iid, "-R", repo], cap: 150_000),
            ]
        case .jira(let key):
            var f = [Fetcher(label: "acli jira view \(key)", tool: "acli",
                             args: ["jira", "workitem", "view", key, "--fields", "summary,description,status,issuetype,assignee,priority,labels,parent,comment"], cap: 80_000)]
            if isEpic {
                f.append(Fetcher(label: "acli jira children of \(key)", tool: "acli",
                                 args: ["jira", "workitem", "search", "--jql", "parent = \(key)", "--fields", "key,summary,status", "--limit", "100"], cap: 30_000))
            }
            return f
        }
    }
}

// MARK: - Extra context sources listed in an item's `sources:` frontmatter

enum SourceRef: Equatable {
    case file(String)                                  // local path
    case gitlabFile(host: String, project: String, ref: String, path: String)
    case item(String)                                  // another Focal item id

    static func parse(_ s: String) -> SourceRef {
        let t = s.trimmingCharacters(in: .whitespaces)
        let ns = t as NSString
        let re = try! NSRegularExpression(pattern: #"^https?://([^/]+)/(.+?)/-/(?:blob|raw)/([^/]+)/(.+)$"#)
        if let m = re.firstMatch(in: t, range: NSRange(location: 0, length: ns.length)) {
            return .gitlabFile(host: ns.substring(with: m.range(at: 1)), project: ns.substring(with: m.range(at: 2)),
                               ref: ns.substring(with: m.range(at: 3)), path: ns.substring(with: m.range(at: 4)))
        }
        if t.hasPrefix("/") || t.hasPrefix("~") { return .file((t as NSString).expandingTildeInPath) }
        return .item(t)
    }

    static func list(_ item: Item) -> [String] {
        (item["sources"] ?? "").components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var short: String {
        switch self {
        case .file(let p): (p as NSString).lastPathComponent
        case .gitlabFile(_, _, _, let path): (path as NSString).lastPathComponent
        case .item(let id): id
        }
    }

    var symbol: String {
        switch self {
        case .file: "doc"
        case .gitlabFile: "chevron.left.forwardslash.chevron.right"
        case .item: "link"
        }
    }

    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }
}
