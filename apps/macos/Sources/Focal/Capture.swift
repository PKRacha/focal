import Foundation
import SwiftUI
import AppKit
import Carbon.HIToolbox

// MARK: - Creating an item from pasted text (shared by the New sheet, quick capture and tests)

extension Store {
    /// A Jira/MR link or key becomes a keyed item; anything else is a title.
    func createFromInput(_ raw: String, type: ItemType, parent: String?) -> (item: Item, isURL: Bool) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let isURL = s.lowercased().hasPrefix("http")
        var title = s
        var key: String? = nil
        if isURL {
            if let k = LinkRef.jiraKey(in: s), type == .ticket || type == .epic { title = k; key = k }
            else if let r = s.range(of: #"merge_requests/(\d+)"#, options: .regularExpression) {
                title = "MR !" + s[r].split(separator: "/").last.map(String.init)!
            } else { title = URL(string: s)?.host ?? "Link" }
        } else if type == .ticket || type == .epic, Code.isJiraKey(s) {
            key = s
        }
        var it = create(type: type, title: title, url: isURL ? s : nil, parent: parent)
        if let key { it["key"] = key; save(it); it = item(it.id) ?? it }
        return (it, isURL)
    }
}

enum Capture {
    /// Links and bare Jira keys make a new item; plain text is an action.
    static func linkType(_ s: String) -> ItemType? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let ty = ItemType.detect(t), ty == .mr || ty == .ticket else { return nil }
        return ty
    }
}

// MARK: - Global hotkey (Carbon RegisterEventHotKey: no Accessibility permission, swallows the key)

final class HotKey {
    static let choices: [(label: String, mods: UInt32)] = [
        ("⌥ Space", UInt32(optionKey)),
        ("⌃⌥ Space", UInt32(controlKey | optionKey)),
        ("⌥⌘ Space", UInt32(optionKey | cmdKey)),
    ]
    nonisolated(unsafe) static var current: HotKey?
    nonisolated(unsafe) static var status = "Off"

    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    private init(action: @escaping () -> Void) { self.action = action }

    /// Registers the chosen shortcut (UserDefaults "captureHotkey": a label from `choices`, or "Off").
    /// Falls back to the next choice when another app already owns it.
    static func install(action: @escaping () -> Void) {
        current?.unregister()
        current = nil
        let want = UserDefaults.standard.string(forKey: "captureHotkey") ?? choices[0].label
        guard want != "Off" else { status = "Off"; return }
        let start = choices.firstIndex { $0.label == want } ?? 0
        for i in 0..<choices.count {
            let c = choices[(start + i) % choices.count]
            let hk = HotKey(action: action)
            if hk.register(keyCode: UInt32(kVK_Space), mods: c.mods) {
                current = hk
                status = c.label == want ? c.label : "\(c.label) (\(want) is taken by another app)"
                return
            }
        }
        status = "Unavailable: every choice is taken by another app"
    }

    private func register(keyCode: UInt32, mods: UInt32) -> Bool {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        let ok = InstallEventHandler(GetApplicationEventTarget(), { _, _, ud in
            guard let ud else { return OSStatus(eventNotHandledErr) }
            let hk = Unmanaged<HotKey>.fromOpaque(ud).takeUnretainedValue()
            DispatchQueue.main.async { hk.action() }
            return noErr
        }, 1, &spec, me, &handler)
        guard ok == noErr else { return false }
        let id = EventHotKeyID(signature: OSType(0x46_4F_43_4C), id: 1)   // 'FOCL'
        if RegisterEventHotKey(keyCode, mods, id, GetApplicationEventTarget(), 0, &ref) != noErr {
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            return false
        }
        return true
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
        ref = nil; handler = nil
    }
}

// MARK: - Floating capture panel (doesn't pull you out of the app you're in)

final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    nonisolated(unsafe) static var shared: CapturePanel?

    @MainActor
    static func toggle() {
        if let p = shared, p.isVisible { p.orderOut(nil); return }
        guard let app = AppState.shared, let store = app.store, let ai = app.ai else { return }
        let p = shared ?? CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 150),
                                       styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        shared = p
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        let appearance = UserDefaults.standard.string(forKey: "appearance")
        p.appearance = appearance == "dark" ? NSAppearance(named: .darkAqua) : appearance == "light" ? NSAppearance(named: .aqua) : nil
        let view = CaptureView(close: { p.orderOut(nil) })
            .font(.racha(13))
            .environment(store).environment(ai).environment(app)
            .tint(Theme.accent)
        p.contentView = NSHostingView(rootView: view)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: f.midX - 300, y: f.minY + f.height * 0.68))
        }
        p.makeKeyAndOrderFront(nil)
    }
}

struct CaptureView: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    @Environment(AppState.self) private var app
    var close: () -> Void
    @AppStorage("model") private var model = "haiku"
    @State private var input = ""
    @State private var target = ""          // item id, or "" for a new item
    @State private var added: String?
    @FocusState private var focused: Bool

    var targets: [Item] {
        let open = store.items.filter { $0.status != .done }
        var first: [String] = []
        if let s = app.selection { first.append(s) }
        first += (app.today.plan?.picks.map(\.item) ?? [])
        var seen = Set<String>()
        let head = first.compactMap { id in open.first { $0.id == id } }.filter { seen.insert($0.id).inserted }
        let rest = open.filter { !seen.contains($0.id) && $0.parent == nil }.sorted { $0.updated > $1.updated }
        return head + rest
    }

    var body: some View {
        let link = Capture.linkType(input)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: added == nil ? "plus.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 20)).foregroundStyle(added == nil ? Theme.accent : Status.done.color)
                    .contentTransition(.symbolEffect(.replace))
                TextField("Add an action, or paste a Jira / MR link", text: $input)
                    .textFieldStyle(.plain)
                    .font(.racha(18))
                    .focused($focused)
                    .onSubmit(submit)
            }
            HStack(spacing: 8) {
                if let added {
                    Text(added).font(.racha(12)).foregroundStyle(Status.done.color)
                } else if let link {
                    Image(systemName: link.symbol).foregroundStyle(link.tint)
                    Text("New \(link.label.lowercased()) · AI fills in title, status and links").font(.racha(12)).foregroundStyle(Theme.text2)
                } else {
                    Text("Add to").font(.racha(12)).foregroundStyle(Theme.text3)
                    Picker("", selection: $target) {
                        ForEach(targets) { t in Text(t.title).tag(t.id) }
                        Divider()
                        Text("New item").tag("")
                    }
                    .labelsHidden()
                    .frame(maxWidth: 360)
                }
                Spacer()
                Text("↩ add · esc close").font(.racha(11)).foregroundStyle(Theme.text3)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(width: 600)
        .background(Theme.page)
        .onAppear(perform: reset)
        .onExitCommand(perform: close)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { n in
            if (n.object as? NSWindow) === CapturePanel.shared { reset() }
        }
    }

    func reset() {
        input = ""
        added = nil
        let t = targets
        target = app.selection.flatMap { s in t.first { $0.id == s }?.id } ?? t.first?.id ?? ""
        focused = true
    }

    func submit() {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        if let ty = Capture.linkType(s) {
            let r = store.createFromInput(s, type: ty, parent: nil)
            if let qa = ty.quickActions.first {
                ai.start(itemID: r.item.id, request: qa.prompt + " Also set a short descriptive title from the source.", store: store, model: model, includeSource: true)
            }
            added = "Created \(r.item.title) · AI is filling it in"
        } else if !target.isEmpty, let it = store.item(target) {
            store.mutate(it.id) { $0.appendAction(s, toSection: $0.type.actionSection) }
            added = "Added to \(it.title)"
        } else {
            let r = store.createFromInput(s, type: ItemType.detect(s) ?? .ticket, parent: nil)
            added = "Created \(r.item.title)"
        }
        input = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { close() }
    }
}
