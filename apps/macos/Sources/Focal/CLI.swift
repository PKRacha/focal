import Foundation

/// Headless commands:
///   Focal --add <type> <title-or-url> [parent-id]   create an item, print its id
///   Focal --ask <id> [--model m] <request|quick action title>   run Ask AI on an item
///   Focal --list
///   Focal --backup [folder-or-file]   encrypted, compressed backup of the data folder
///   Focal --restore <file>            replace the data folder from a backup (old data kept beside it)
///   Focal --check-update              print the installed and latest release versions
///   Focal --update                    install the latest release over this app (takes effect when the command ends)
/// Backup passwords come from FOCAL_BACKUP_PASSWORD or a prompt.
enum CLI {
    static func password(confirm: Bool) -> String? {
        if let e = ProcessInfo.processInfo.environment["FOCAL_BACKUP_PASSWORD"], !e.isEmpty { return e }
        guard let a = getpass("Backup password: ") else { return nil }
        let p = String(cString: a)
        if confirm {
            guard let b = getpass("Repeat password: "), String(cString: b) == p else { print("Passwords don't match."); return nil }
        }
        return p
    }

    /// Runs an async step to completion from the synchronous CLI.
    static func wait<T: Sendable>(_ f: @escaping @Sendable () async throws -> T) -> Result<T, Error> {
        nonisolated(unsafe) var out: Result<T, Error>?
        let done = DispatchSemaphore(value: 0)
        Task.detached { do { out = .success(try await f()) } catch { out = .failure(error) }; done.signal() }
        done.wait()
        return out!
    }

    static func update(install: Bool) -> Int32 {
        print("Installed: \(Updater.current)")
        switch wait({ try await Updater.latest() }) {
        case .failure(let e): print(e.localizedDescription); return 1
        case .success(let r):
            print("Latest: \(r.version)")
            guard Updater.isNewer(r.version, than: Updater.current) else { print("Up to date."); return 0 }
            guard install else { print("Run Focal --update to install it."); return 0 }
            let target: URL
            switch Updater.installTarget() {
            case .success(let u): target = u
            case .failure(let e): print(e.localizedDescription); return 1
            }
            switch wait({ try await Updater.prepare(r, replacing: target) }) {
            case .failure(let e): print(e.localizedDescription); return 1
            case .success(let staged):
                do { try Updater.scheduleSwap(staged: staged, target: target, relaunch: false) }
                catch { print(error.localizedDescription); return 1 }
                print("Installed \(r.version) at \(target.path). Quit and reopen Focal if it is running.")
                return 0
            }
        }
    }

    static func run(_ args: [String]) -> Int32? {
        guard let cmd = args.first, ["--add", "--ask", "--list", "--backup", "--restore", "--check-update", "--update"].contains(cmd) else { return nil }
        if cmd == "--check-update" || cmd == "--update" { return update(install: cmd == "--update") }
        return MainActor.assumeIsolated { () -> Int32 in
            let store = Store()
            if let e = store.rootError { print(e); return 1 }
            switch cmd {
            case "--backup":
                var dest = URL(fileURLWithPath: args.count > 1 ? args[1] : FileManager.default.currentDirectoryPath)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dest.path, isDirectory: &isDir), isDir.boolValue {
                    dest = dest.appendingPathComponent(Backup.fileName())
                }
                guard let pw = password(confirm: true) else { return 2 }
                do {
                    let n = try Backup.create(from: store.root, to: dest, password: pw)
                    print("Saved \(dest.path) (\(n) bytes)")
                    return 0
                } catch { print(error.localizedDescription); return 1 }
            case "--restore":
                guard args.count > 1 else { print("usage: --restore <backup file>"); return 2 }
                guard let pw = password(confirm: false) else { return 2 }
                do {
                    let aside = try Backup.restore(URL(fileURLWithPath: args[1]), password: pw, into: store.root)
                    print("Restored into \(store.root.path)\nPrevious data: \(aside.path)\nRestart Focal if it is open.")
                    return 0
                } catch { print(error.localizedDescription); return 1 }
            case "--list":
                for it in store.items { let p = it.progress; print("\(it.id)\t\(it.type.rawValue)\t\(it.status.rawValue)\t\(p.done)/\(p.total)\t\(it.title)") }
                return 0
            case "--add":
                guard args.count >= 3, let t = ItemType(rawValue: args[1]) else { print("usage: --add <type> <title-or-url> [parent]"); return 2 }
                let s = args[2]
                let isURL = s.hasPrefix("http")
                var title = s
                if isURL { title = LinkRef.jiraKey(in: s) ?? (s.range(of: #"merge_requests/\d+"#, options: .regularExpression).map { "MR !" + s[$0].split(separator: "/").last! } ?? s) }
                var it = store.create(type: t, title: title, url: isURL ? s : nil, parent: args.count > 3 ? args[3] : nil)
                if isURL, let k = LinkRef.jiraKey(in: s), t == .ticket || t == .epic { it["key"] = k; store.save(it) }
                print(it.id)
                return 0
            default:
                var rest = Array(args.dropFirst())
                var model = "haiku"
                if let i = rest.firstIndex(of: "--model"), i + 1 < rest.count { model = rest[i + 1]; rest.removeSubrange(i...(i + 1)) }
                guard rest.count >= 2, let item = store.item(rest[0]) else { print("usage: --ask <id> [--model m] <request>"); return 2 }
                var req = rest[1...].joined(separator: " ")
                if let qa = item.type.quickActions.first(where: { $0.title.lowercased() == req.lowercased() }) { req = qa.prompt }
                let hub = AIHub()
                hub.start(itemID: item.id, request: req, store: store, model: model, includeSource: true)
                let run = hub.run(for: item.id)!
                let t0 = Date()
                var shown = 0
                while run.isActive || run.phase == .idle {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                    while shown < run.activity.count { print("· \(run.activity[shown])"); shown += 1 }
                    if Date().timeIntervalSince(t0) > 400 { run.cancel() }
                }
                while shown < run.activity.count { print("· \(run.activity[shown])"); shown += 1 }
                print(String(format: "[%@ in %.1fs] changed=%@", "\(run.phase)", Date().timeIntervalSince(t0), "\(run.changed)"))
                print(run.phase == .failed ? (run.error ?? "") : run.reply)
                return run.phase == .done ? 0 : 1
            }
        }
    }
}
