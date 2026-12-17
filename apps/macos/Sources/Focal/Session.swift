import Foundation
import SwiftUI
import AppKit

// MARK: - Focus session: one action, a 25-minute timer, everything else hidden

@Observable @MainActor
final class FocusSession: Identifiable {
    enum Phase { case running, paused, review }
    let id = UUID()
    let item: String
    let action: String
    var phase: Phase = .running
    /// Timed against an end date, not tick counts, so sleep or a busy main thread can't drift it.
    var endsAt: Date
    var pausedLeft: TimeInterval = 0
    var note = ""
    var markDone = true
    let started = Date()
    private var stopped: Date?

    init(item: String, action: String, minutes: Double = 25) {
        self.item = item
        self.action = action
        endsAt = Date().addingTimeInterval(minutes * 60)
    }

    func remaining(_ now: Date = Date()) -> TimeInterval {
        switch phase {
        case .running: max(0, endsAt.timeIntervalSince(now))
        case .paused: pausedLeft
        case .review: 0
        }
    }

    func pause() { guard phase == .running else { return }; pausedLeft = remaining(); phase = .paused }
    func resume() { guard phase == .paused else { return }; endsAt = Date().addingTimeInterval(pausedLeft); phase = .running }
    func add(minutes: Double) {
        if phase == .paused { pausedLeft += minutes * 60 } else { endsAt = endsAt.addingTimeInterval(minutes * 60) }
    }

    /// Time's up (or finished early): ask what got done, and pull the user back from wherever they are.
    func finish(alert: Bool) {
        guard phase != .review else { return }
        phase = .review
        stopped = Date()
        if alert {
            NSSound(named: "Glass")?.play()
            NSApp.activate(ignoringOtherApps: true)
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    /// Frozen when the timer ends, so time spent on the review screen doesn't count.
    var minutesWorked: Int { max(1, Int(((stopped ?? Date()).timeIntervalSince(started) / 60).rounded())) }

    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct FocusSessionView: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    @Environment(AppState.self) private var app
    @Bindable var session: FocusSession
    @Binding var selection: String?
    @AppStorage("model") private var model = "haiku"
    @State private var now = Date()
    @FocusState private var noteFocused: Bool
    private let tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var item: Item? { store.item(session.item) }

    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            if let it = item {
                HStack(spacing: 6) {
                    Image(systemName: it.type.symbol).foregroundStyle(it.type.tint)
                    Text(it.title).lineLimit(1)
                }
                .font(.racha(13)).foregroundStyle(Theme.text3)
            }
            Text(inlineMD(session.action))
                .font(.racha(26, .semibold)).foregroundStyle(Theme.text)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 680)
            if session.phase == .review { review } else { timer }
            Spacer()
            Text(session.phase == .review ? "Esc skips without saving" : "Esc ends the session")
                .font(.racha(11)).foregroundStyle(Theme.text3)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
        .onReceive(tick) { t in
            now = t
            if session.phase == .running && session.remaining(t) <= 0 { withAnimation(Theme.unfold) { session.finish(alert: true) } }
        }
        .onChange(of: session.phase) { _, p in if p == .review { noteFocused = true } }
    }

    var timer: some View {
        let total = max(1, session.endsAt.timeIntervalSince(session.started))
        let left = session.remaining(now)
        return VStack(spacing: 22) {
            ZStack {
                Circle().stroke(Theme.hairline, lineWidth: 8)
                Circle().trim(from: 0, to: max(0.001, left / total))
                    .stroke(session.phase == .paused ? Theme.text3 : Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: left)
                VStack(spacing: 2) {
                    Text(FocusSession.clock(left)).font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(Theme.text)
                    Text(session.phase == .paused ? "Paused" : "Focus").font(.racha(12)).foregroundStyle(Theme.text3)
                }
            }
            .frame(width: 210, height: 210)
            HStack(spacing: 10) {
                if session.phase == .paused {
                    Button { session.resume() } label: { Label("Resume", systemImage: "play.fill") }
                        .buttonStyle(QuietButtonStyle(prominent: true)).keyboardShortcut(.space, modifiers: [])
                } else {
                    Button { session.pause() } label: { Label("Pause", systemImage: "pause.fill") }
                        .buttonStyle(QuietButtonStyle()).keyboardShortcut(.space, modifiers: [])
                }
                Button { session.add(minutes: 5) } label: { Label("+5 min", systemImage: "plus") }.buttonStyle(QuietButtonStyle())
                Button { withAnimation(Theme.unfold) { session.finish(alert: false) } } label: { Label("Done early", systemImage: "checkmark") }
                    .buttonStyle(QuietButtonStyle())
            }
        }
    }

    var review: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Time's up · \(session.minutesWorked) min. What got done?")
                .font(.racha(15, .semibold)).foregroundStyle(Theme.text)
            TextField("e.g. wrote the query, found an edge case, next: test it", text: $session.note, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.racha(14))
                .lineLimit(3...6)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.callout))
                .lightBorder(Theme.R.m, Theme.accent.opacity(0.35))
                .focused($noteFocused)
            Toggle("Mark this action done", isOn: $session.markDone)
                .toggleStyle(.checkbox).font(.racha(12))
            HStack {
                Button("Skip") { end() }.buttonStyle(QuietButtonStyle())
                Spacer()
                Button { save() } label: {
                    Label(session.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Save" : "Save & update with AI", systemImage: "sparkles")
                }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .frame(maxWidth: 560)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Theme.R.l).fill(Theme.page))
        .lightBorder(Theme.R.l)
        .transition(.scale(scale: 0.96).combined(with: .opacity))
    }

    /// Ticks the action, then lets AI turn the note into checked actions, new next steps and a log line.
    func save() {
        let id = session.item
        let action = session.action
        if session.markDone, let line = Today.resolve(TodayPick(item: id, text: action), store).line {
            store.mutate(id) { it in
                if let c = Item.checkbox(it.lines[line]), !c.checked { it.toggle(line: line) }
            }
        }
        let note = session.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let stamp = Date.now.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        // The log line is written here, not by the AI, so the note survives a busy or failed AI run.
        let log = "\(stamp) · focus \(session.minutesWorked) min on \"\(action)\"" + (note.isEmpty ? "" : ": \(note)")
        store.mutate(id) { $0.appendBullet(log, toSection: "Log") }
        if !note.isEmpty {
            let req = """
            I just finished a \(session.minutesWorked)-minute focus session on the action "\(action)".\(session.markDone ? " I marked it done." : " It is not finished yet.")
            What got done, in my words: \(note)
            Update the item from this: check off any other actions my note says are done, and add new next actions it implies (small, concrete, in order). The session is already logged under `## Log`; leave that section as it is. Keep everything else as it is.
            """
            ai.start(itemID: id, request: req, store: store, model: model, includeSource: false)
            selection = id
        }
        end()
    }

    func end() { withAnimation(Theme.unfold) { app.session = nil } }
}

extension Item {
    /// Adds a plain `- ` bullet at the end of a section, creating the section at the end if missing.
    mutating func appendBullet(_ text: String, toSection title: String) {
        var ls = lines
        let line = "- \(text)"
        if let s = sections.first(where: { $0.title.lowercased() == title.lowercased() }) {
            var at = s.content.lowerBound
            for i in s.content where !ls[i].trimmingCharacters(in: .whitespaces).isEmpty { at = i + 1 }
            ls.insert(line, at: at)
        } else {
            while ls.last?.trimmingCharacters(in: .whitespaces) == "" { ls.removeLast() }
            ls += ["", "## \(title)", line]
        }
        body = ls.joined(separator: "\n")
    }
}
