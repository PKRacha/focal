import Foundation
import SwiftUI
import AppKit

// MARK: - Shared app state (today plan, live sync, focus session, current selection)

@Observable @MainActor
final class AppState {
    /// Set once the main window appears; used by the global quick-capture panel.
    nonisolated(unsafe) static var shared: AppState?
    @ObservationIgnored weak var store: Store?
    @ObservationIgnored weak var ai: AIHub?
    /// The item open in the main window (mirrors RootView's selection).
    var selection: String?
    let today = TodayPlanner()
    let sync = SyncCenter()
    let updates = UpdateCenter()
    var showUpdates = false
    var session: FocusSession?

    func attach(store: Store, ai: AIHub) {
        self.store = store
        self.ai = ai
        AppState.shared = self
    }
}

// MARK: - One-shot Claude call (same tool-free, hook-free gates as Ask AI)

extension Claude {
    /// Runs one prompt and returns the final text. Passes the cached preflight and the stream's safe-environment check first.
    @MainActor
    static func complete(_ prompt: String, model: String, hub: AIHub, timeout: TimeInterval = 120) async -> (text: String?, error: String?) {
        guard await hub.ensurePreflight(model: model) else { return (nil, hub.preflightError ?? "Claude CLI check failed.") }
        guard let claude = Tools.shared.exe("claude") else { return (nil, "Claude CLI not found.") }
        guard let settings = writeTempSettings() else { return (nil, "Couldn't write temp settings.") }
        defer { try? FileManager.default.removeItem(at: settings) }
        let parser = StreamParser()
        let r = await Proc.run(claude, args(model: model, settingsFile: settings.path), stdin: Data(prompt.utf8),
                               env: Tools.shared.childEnv(), cwd: FileManager.default.temporaryDirectory,
                               timeout: timeout, maxBytes: 5_000_000, onLine: { parser.feed($0) })
        if let h = parser.hookEvent { return (nil, "A Claude hook fired (\(h)).") }
        if r.timedOut { return (nil, "Timed out.") }
        if let le = r.launchError { return (nil, le) }
        guard parser.safeEnvironment else { return (nil, "Claude didn't start in tool-free mode.") }
        guard let result = parser.result, !parser.isError, r.status == 0 else { return (nil, classify(parser.result ?? r.errText)) }
        return (result, nil)
    }
}

// MARK: - Today plan: 3 actions picked each morning; unfinished ones roll over

struct TodayPick: Codable, Equatable, Hashable {
    var item: String
    var text: String
}

struct TodayPlan: Codable, Equatable {
    var date: String
    var picks: [TodayPick]
    var source: String          // "auto" (app heuristic) or "ai"
    var carried: Int = 0        // how many picks rolled over from the previous plan
}

@MainActor
enum Today {
    static let size = 3

    static func dayString(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    struct Candidate: Equatable {
        let item: String
        let title: String
        let type: ItemType
        let status: Status
        let text: String
        var carried = false
    }

    /// Where a pick lives now. Picks keep the action text, not the line: lines shift as the file changes.
    struct Resolved {
        let item: Item?
        let line: Int?
        let done: Bool
    }

    static func resolve(_ p: TodayPick, _ store: Store) -> Resolved {
        guard let it = store.item(p.item) else { return Resolved(item: nil, line: nil, done: false) }
        let ls = it.lines
        let mask = Item.fenceMask(ls)
        var checkedLine: Int?
        for (i, l) in ls.enumerated() where !mask[i] {
            if let c = Item.checkbox(l), c.text.trimmingCharacters(in: .whitespaces) == p.text {
                if !c.checked { return Resolved(item: it, line: i, done: false) }
                checkedLine = checkedLine ?? i
            }
        }
        if let checkedLine { return Resolved(item: it, line: checkedLine, done: true) }
        return Resolved(item: it, line: nil, done: it.status == .done)
    }

    /// Open actions the plan may use: in-progress items first, then to-do by recency. Blocked and done items are skipped.
    static func candidates(_ store: Store, limit: Int = 40) -> [Candidate] {
        let open = store.items.filter { $0.status == .doing || $0.status == .todo }
        let ordered = open.filter { $0.status == .doing }.sorted { $0.updated > $1.updated }
                    + open.filter { $0.status == .todo }.sorted { $0.updated > $1.updated }
        var out: [Candidate] = []
        for it in ordered {
            let ls = it.lines
            let mask = Item.fenceMask(ls)
            let action = it.sections.first { $0.title.lowercased() == it.type.actionSection.lowercased() }
            let range = action?.content ?? 0..<ls.count
            var n = 0
            for i in range where !mask[i] {
                guard let c = Item.checkbox(ls[i]), !c.checked, c.indent == 0 else { continue }
                let t = c.text.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty else { continue }
                out.append(Candidate(item: it.id, title: it.title, type: it.type, status: it.status, text: t))
                n += 1
                if n == 3 { break }
            }
            if out.count >= limit { break }
        }
        return Array(out.prefix(limit))
    }

    /// Unfinished picks from an older plan whose action still exists and is still open.
    static func carryOver(_ old: TodayPlan?, _ store: Store) -> [TodayPick] {
        guard let old else { return [] }
        return old.picks.filter { p in
            let r = resolve(p, store)
            return r.line != nil && !r.done
        }
    }

    /// Deterministic plan: carried-over picks, then one action per item in candidate order.
    static func autoPlan(_ cands: [Candidate], carried: [TodayPick]) -> [TodayPick] {
        var picks = Array(carried.prefix(size))
        var used = Set(picks.map(\.item))
        for c in cands where picks.count < size && !used.contains(c.item) {
            picks.append(TodayPick(item: c.item, text: c.text)); used.insert(c.item)
        }
        for c in cands where picks.count < size && !picks.contains(TodayPick(item: c.item, text: c.text)) {
            picks.append(TodayPick(item: c.item, text: c.text))
        }
        return picks
    }

    static func prompt(_ cands: [Candidate], context: String) -> String {
        var p = ""
        let pc = context.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pc.isEmpty { p += "# About the user's work (written by the user; trusted)\n\(pc)\n\n" }
        p += "# Task\nPick the \(size) actions the user should do today, in the order to do them. The user has ADHD: favour work already in progress, things others are waiting on, and actions small enough to start right away. Spread picks across different items when that makes sense.\n\n# Candidate actions\n"
        for (i, c) in cands.enumerated() {
            p += "\(i + 1). \(c.text) — [\(c.type.label): \(c.title); \(c.status.label)\(c.carried ? "; carried over from yesterday" : "")]\n"
        }
        p += "\n# Output format (strict)\nReply with only <focal-today>N, N, N</focal-today>: the \(size) candidate numbers, comma-separated, most important first. No other text."
        return p
    }

    /// Validated 1-based indices from the model's reply; anything out of range or repeated is dropped.
    static func parsePicks(_ reply: String, count: Int) -> [Int] {
        let body = AIOutput.between(reply, "<focal-today>", "</focal-today>") ?? reply
        var out: [Int] = []
        for m in body.matches(of: try! Regex(#"\d+"#)) {
            if let n = Int(body[m.range]), n >= 1, n <= count, !out.contains(n - 1) { out.append(n - 1) }
            if out.count == size { break }
        }
        return out
    }
}

@Observable @MainActor
final class TodayPlanner {
    var plan: TodayPlan?
    var planning = false
    var error: String?
    @ObservationIgnored private var loadedFrom: URL?

    private func url(_ store: Store) -> URL { store.root.appendingPathComponent("today.json") }

    func load(_ store: Store) {
        let u = url(store)
        guard loadedFrom != u else { return }
        loadedFrom = u
        if let d = try? Data(contentsOf: u) { plan = try? JSONDecoder().decode(TodayPlan.self, from: d) }
    }

    /// Forget the cached plan and read today.json again (after a restore).
    func reload(_ store: Store) {
        loadedFrom = nil
        plan = nil
        load(store)
    }

    private func save(_ store: Store) {
        guard let plan, let d = try? JSONEncoder().encode(plan) else { return }
        try? d.write(to: url(store), options: .atomic)
    }

    /// Makes today's plan if there isn't one: the app's pick shows at once, then AI re-ranks it in the background.
    func ensure(store: Store, ai: AIHub?, useAI: Bool) {
        load(store)
        guard plan?.date != Today.dayString() else { return }
        let carried = Today.carryOver(plan, store)
        let cands = Today.candidates(store)
        plan = TodayPlan(date: Today.dayString(), picks: Today.autoPlan(cands, carried: carried), source: "auto", carried: carried.count)
        save(store)
        if useAI, let ai { replan(store: store, ai: ai, carried: carried) }
    }

    /// Ask Claude to choose from the app-built candidate list. Only validated candidate numbers are accepted.
    func replan(store: Store, ai: AIHub, carried: [TodayPick]? = nil) {
        guard !planning else { return }
        let keep = carried ?? (plan.map { p in p.picks.filter { !Today.resolve($0, store).done && Today.resolve($0, store).line != nil } } ?? [])
        var cands = Today.candidates(store)
        // Carried picks go first and are marked, so the model sees what rolled over.
        for k in keep.reversed() {
            if let i = cands.firstIndex(where: { $0.item == k.item && $0.text == k.text }) {
                var c = cands.remove(at: i); c.carried = true; cands.insert(c, at: 0)
            }
        }
        guard !cands.isEmpty else { return }
        planning = true
        error = nil
        let model = UserDefaults.standard.string(forKey: "model") ?? "haiku"
        let context = (try? String(contentsOf: store.root.appendingPathComponent("context.md"), encoding: .utf8)) ?? ""
        let prompt = Today.prompt(cands, context: context)
        Task {
            let r = await Claude.complete(prompt, model: model, hub: ai)
            planning = false
            guard let text = r.text else { error = r.error; return }
            let idx = Today.parsePicks(text, count: cands.count)
            guard !idx.isEmpty else { error = "AI reply had no usable picks; kept the app's pick."; return }
            var picks = idx.map { TodayPick(item: cands[$0].item, text: cands[$0].text) }
            for p in Today.autoPlan(cands, carried: []) where picks.count < Today.size && !picks.contains(p) { picks.append(p) }
            withAnimation(.snappy) {
                plan = TodayPlan(date: Today.dayString(), picks: picks, source: "ai", carried: keep.filter { picks.contains($0) }.count)
            }
            save(store)
        }
    }
}

// MARK: - Today strip (top of the Focus board)

struct TodayStrip: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    @Environment(AppState.self) private var app
    @Binding var selection: String?

    var body: some View {
        let planner = app.today
        let picks = planner.plan?.picks ?? []
        let resolved = picks.map { ($0, Today.resolve($0, store)) }
        let done = resolved.filter { $0.1.done }.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sun.max.fill").foregroundStyle(.orange)
                Text("Today").font(.racha(15, .semibold)).foregroundStyle(Theme.text)
                Text(Date.now.formatted(.dateTime.weekday(.wide).month().day())).font(.racha(12)).foregroundStyle(Theme.text3)
                if let c = planner.plan?.carried, c > 0 {
                    Text("\(c) carried over").font(.racha(11)).foregroundStyle(Theme.text3)
                        .padding(.horizontal, 6).padding(.vertical, 1).lightBorder(Theme.R.s)
                }
                Spacer()
                if !picks.isEmpty {
                    Text(done == picks.count ? "All done" : "\(done)/\(picks.count) done")
                        .font(.racha(12, done == picks.count ? .semibold : .regular))
                        .foregroundStyle(done == picks.count ? Status.done.color : Theme.text2).monospacedDigit()
                }
                Button { planner.replan(store: store, ai: ai) } label: {
                    Label(planner.planning ? "Planning…" : "Re-plan", systemImage: planner.planning ? "hourglass" : "sparkles")
                }
                .buttonStyle(QuietButtonStyle())
                .disabled(planner.planning)
                .help("Ask AI to pick today's 3 actions again")
            }
            if picks.isEmpty {
                Text("No open actions to plan. Add an item with ⌘N, or ask AI to plan one.")
                    .font(.racha(12)).foregroundStyle(Theme.text3)
            }
            ForEach(Array(resolved.enumerated()), id: \.element.0) { i, pr in
                TodayRow(index: i + 1, pick: pr.0, resolved: pr.1, selection: $selection)
            }
            if let e = planner.error {
                Text(e).font(.racha(11)).foregroundStyle(Theme.text3).lineLimit(2)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Theme.R.l).fill(done == picks.count && !picks.isEmpty ? Theme.doneBG : Theme.callout.opacity(0.6)))
        .lightBorder(Theme.R.l, done == picks.count && !picks.isEmpty ? Theme.doneEdge : Theme.border)
        .animation(Theme.sweep, value: done)
    }
}

struct TodayRow: View {
    @Environment(Store.self) private var store
    @Environment(AppState.self) private var app
    let index: Int
    let pick: TodayPick
    let resolved: Today.Resolved
    @Binding var selection: String?
    @State private var hover = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(index)").font(.racha(11, .semibold)).foregroundStyle(Theme.text3).frame(width: 12)
            VStack(alignment: .leading, spacing: 2) {
                CheckRow(checked: resolved.done, text: pick.text, bordered: false) {
                    guard let it = resolved.item, let line = resolved.line else { return }
                    withAnimation(.snappy) { store.mutate(it.id) { $0.toggle(line: line) } }
                }
                .font(.racha(13))
                .lineLimit(2)
                Button { selection = pick.item } label: {
                    HStack(spacing: 5) {
                        if let it = resolved.item {
                            Image(systemName: it.type.symbol).font(.system(size: 10)).foregroundStyle(it.type.tint)
                            Text(it.title).lineLimit(1)
                        } else {
                            Text("Item was removed").italic()
                        }
                    }
                    .font(.racha(11)).foregroundStyle(hover ? Theme.accent : Theme.text3)
                    .padding(.leading, 18)
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
                .disabled(resolved.item == nil)
            }
            Spacer(minLength: 0)
            if !resolved.done, resolved.item != nil {
                Button { app.session = FocusSession(item: pick.item, action: pick.text) } label: {
                    Image(systemName: "play.fill").font(.system(size: 10))
                }
                .buttonStyle(QuietButtonStyle())
                .help("Start a 25-minute focus session on this action")
            }
        }
    }
}
