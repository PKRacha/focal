import SwiftUI
import AppKit

@main
enum Main {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        if CommandLine.arguments.contains("--mcp") { exit(MCPServer.runStdio()) }
        if CommandLine.arguments.contains("--selftest") {
            exit(SelfTest.run() ? 0 : 1)
        }
        if let code = CLI.run(Array(CommandLine.arguments.dropFirst())) { exit(code) }
        FocalApp.main()
    }
}

extension Notification.Name {
    static let focalNew = Notification.Name("focal.new")
    static let focalAsk = Notification.Name("focal.ask")
    static let focalSource = Notification.Name("focal.source")
    static let focalFullItem = Notification.Name("focal.fullItem")
    static let focalNav = Notification.Name("focal.nav")          // object: "focus" | "all" | "done" | ItemType rawValue
    static let focalMove = Notification.Name("focal.move")        // object: Int (+1 next, -1 previous)
    static let focalToggleDone = Notification.Name("focal.toggleDone")
    static let focalSession = Notification.Name("focal.session")      // start a focus session on the open item's next action
    static let focalRefresh = Notification.Name("focal.refresh")      // live status sync now
    static let focalReplan = Notification.Name("focal.replan")        // AI re-picks today's 3 actions
}

private func post(_ n: Notification.Name, _ o: Any? = nil) { NotificationCenter.default.post(name: n, object: o) }

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.global(qos: .utility).async { Tools.shared.resolve() }
        HotKey.install { CapturePanel.toggle() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct FocalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()
    @State private var ai = AIHub()
    @State private var app = AppState()
    @AppStorage("appearance") private var appearance = "system"

    var scheme: ColorScheme? { appearance == "light" ? .light : appearance == "dark" ? .dark : nil }

    var body: some Scene {
        WindowGroup("Focal") {
            RootView()
                .font(.racha(13))
                .environment(store)
                .environment(ai)
                .environment(app)
                .tint(Theme.accent)
                .preferredColorScheme(scheme)
                .frame(minWidth: 940, minHeight: 600)
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { app.showUpdates = true; app.updates.check() }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Item…") { NotificationCenter.default.post(name: .focalNew, object: nil) }
                    .keyboardShortcut("n")
            }
            CommandMenu("Go") {
                Button("Focus") { post(.focalNav, "focus") }.keyboardShortcut("1")
                Button("Everything") { post(.focalNav, "all") }.keyboardShortcut("2")
                Divider()
                ForEach(Array([ItemType.project, .epic, .ticket, .mr, .topic, .checklist, .doc].enumerated()), id: \.element) { i, t in
                    Button(t.plural) { post(.focalNav, t.rawValue) }.keyboardShortcut(KeyEquivalent(Character(String(i + 3))))
                }
                Divider()
                Button("Done") { post(.focalNav, "done") }.keyboardShortcut("0")
                Divider()
                Button("Next Item") { post(.focalMove, 1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
                Button("Previous Item") { post(.focalMove, -1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            }
            CommandGroup(replacing: .help) {
                Button("Focal Help") { post(.focalNav, "help") }.keyboardShortcut("?")
            }
            CommandMenu("Item") {
                Button("Ask AI") { post(.focalAsk) }
                    .keyboardShortcut("k")
                Button("Mark Done / Reopen") { post(.focalToggleDone) }
                    .keyboardShortcut("d")
                Button("Edit Markdown Source") { post(.focalSource) }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button("Maximize / Restore Item") { post(.focalFullItem) }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Start Focus Session") { post(.focalSession) }
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                Divider()
                Button("Quick Capture") { CapturePanel.toggle() }
                Button("Re-plan Today with AI") { post(.focalReplan) }
                Button("Refresh Jira & GitLab Status") { post(.focalRefresh) }
                    .keyboardShortcut("r")
            }
        }
        Settings {
            SettingsView()
                .font(.racha(13))
                .environment(store)
                .environment(ai)
                .environment(app)
                .tint(Theme.accent)
                .preferredColorScheme(scheme)
        }
    }
}

// MARK: - Root

enum Nav: Hashable {
    case focus, all, type(ItemType), done, help
    var title: String {
        switch self {
        case .help: "Help"
        case .focus: "Focus"
        case .all: "Everything"
        case .type(let t): t.plural
        case .done: "Done"
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    @Environment(AppState.self) private var app
    @State private var nav: Nav? = .focus
    @State private var selection: String?
    @State private var showAdd = false
    @State private var addParent: String?
    @State private var search = ""
    @State private var fullItem = false

    var body: some View {
        Group {
            if let session = app.session {
                // Focus session: one action and a timer, everything else hidden.
                FocusSessionView(session: session, selection: $selection)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else
            // Maximized item (like Zed's maximize pane): the page fills the window,
            // sidebar and list are hidden. Rendered alone because column visibility
            // doesn't reliably hide a three-column split view.
            if fullItem, let id = selection, store.item(id) != nil {
                DetailView(id: id, selection: $selection, nav: $nav, onAddChild: { addParent = id; showAdd = true })
                    .id(id)
                    .transition(.opacity)
            } else if selection != nil {
                split
            } else {
                boardSplit   // nothing selected: sidebar + board, no middle list
            }
        }
        .environment(\.itemMaximized, fullItem)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { addParent = nil; showAdd = true } label: { Label("New", systemImage: "plus") }
                    .help("New item (⌘N)")
            }
        }
        .onExitCommand { if app.session != nil { withAnimation(Theme.unfold) { app.session = nil } } else if fullItem { setFullItem(false) } else if selection != nil { selection = nil } }   // Esc: restore panes, then back to the board
        .onReceive(NotificationCenter.default.publisher(for: .focalFullItem)) { _ in setFullItem(!fullItem) }
        .onChange(of: nav) { _, n in if n == .help { selection = nil } }   // help replaces the board, not an item
        .onChange(of: selection) { _, s in
            if s == nil && fullItem { setFullItem(false) }
            app.selection = s
            if let s { app.sync.markSeen(s) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focalSession)) { _ in
            guard let id = selection, let n = store.item(id)?.nextUp else { return }
            withAnimation(Theme.unfold) { app.session = FocusSession(item: id, action: n.text.trimmingCharacters(in: .whitespaces)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focalRefresh)) { _ in Task { await app.sync.refresh(store) } }
        .onReceive(NotificationCenter.default.publisher(for: .focalReplan)) { _ in app.today.replan(store: store, ai: ai) }
        .onReceive(NotificationCenter.default.publisher(for: .focalNav)) { n in
            switch n.object as? String {
            case "focus": nav = .focus
            case "all": nav = .all
            case "done": nav = .done
            case "help": nav = .help
            case let t?: if let it = ItemType(rawValue: t) { nav = .type(it) }
            default: break
            }
            if fullItem { setFullItem(false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .focalMove)) { n in
            guard let step = n.object as? Int else { return }
            let ids = (nav == .focus || nav == nil) ? FocusView.ordered(store, search).map(\.id) : ItemList.ordered(store, nav ?? .all, search).map(\.id)
            guard !ids.isEmpty else { return }
            if let cur = selection, let i = ids.firstIndex(of: cur) {
                selection = ids[max(0, min(ids.count - 1, i + step))]
            } else {
                selection = step > 0 ? ids.first : ids.last
            }
        }
        .sheet(isPresented: $showAdd) {
            AddSheet(parent: addParent) { id in selection = id }
        }
        .sheet(isPresented: Binding(get: { app.showUpdates }, set: { app.showUpdates = $0 })) {
            UpdateView(inSheet: true).padding(24).frame(width: 460)
        }
        .onReceive(NotificationCenter.default.publisher(for: .focalNew)) { _ in addParent = nil; showAdd = true }
        .onAppear {
            app.attach(store: store, ai: ai)
            store.watch()   // show edits from the MCP server or an editor without waiting for focus
            app.today.ensure(store: store, ai: ai, useAI: UserDefaults.standard.object(forKey: "todayAI") as? Bool ?? true)
            app.sync.start(store: store)
            // Launch args for scripted UI checks: -session 1 (focus on today's first pick), -capture 1 (open the capture panel)
            if UserDefaults.standard.bool(forKey: "session"), let p = app.today.plan?.picks.first {
                let m = UserDefaults.standard.double(forKey: "sessionMinutes")
                app.session = FocusSession(item: p.item, action: p.text, minutes: m > 0 ? m : 25)
            }
            if app.updates.launchArgs() { app.showUpdates = true }
            if UserDefaults.standard.bool(forKey: "capture") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { CapturePanel.toggle() }
            }
            if let s = UserDefaults.standard.string(forKey: "select"), store.item(s) != nil { selection = s }
            // Launch arg for scripted UI checks: -nav all|done|<type>
            switch UserDefaults.standard.string(forKey: "nav") {
            case "all": nav = .all
            case "done": nav = .done
            case "help": nav = .help
            case let t?: if let it = ItemType(rawValue: t) { nav = .type(it) }
            default: break
            }
            // Launch arg for scripted UI checks: -full 1
            if UserDefaults.standard.bool(forKey: "full") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { setFullItem(true) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.reloadChanged()
            // Focal left open overnight: plan the new day when you come back to it.
            app.today.ensure(store: store, ai: ai, useAI: UserDefaults.standard.object(forKey: "todayAI") as? Bool ?? true)
        }
        .overlay(alignment: .top) {
            if let err = store.rootError {
                RootErrorBanner(message: err)
            }
        }
    }
}

extension RootView {
    var split: some View {
        NavigationSplitView {
            Sidebar(nav: $nav)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } content: {
            Group {
                if nav == .focus || nav == nil {
                    FocusView(selection: $selection, search: search)
                } else {
                    ItemList(nav: nav ?? .all, selection: $selection, search: search)
                }
            }
            .navigationSplitViewColumnWidth(min: 320, ideal: 390, max: 480)
            .searchable(text: $search, placement: .toolbar, prompt: "Search")
        } detail: {
            Group {
                if let id = selection, store.item(id) != nil {
                    DetailView(id: id, selection: $selection, nav: $nav, onAddChild: { addParent = id; showAdd = true })
                        .id(id)
                } else {
                    EmptyDetail(onAdd: { addParent = nil; showAdd = true })
                }
            }
            .clipped()
        }
    }

    var boardSplit: some View {
        NavigationSplitView {
            Sidebar(nav: $nav)
                .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
        } detail: {
            if nav == .help {
                HelpView()
            } else {
                BoardView(nav: nav ?? .focus, search: search, selection: $selection, onAdd: { addParent = nil; showAdd = true })
                    .searchable(text: $search, placement: .toolbar, prompt: "Search")
            }
        }
    }

    /// Maximize the item page to fill the window (sidebar and list hidden), or restore.
    func setFullItem(_ on: Bool) {
        guard on != fullItem, !(on && selection == nil) else { return }
        withAnimation(Theme.unfold) { fullItem = on }
    }
}

private struct ItemMaximizedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var itemMaximized: Bool {
        get { self[ItemMaximizedKey.self] }
        set { self[ItemMaximizedKey.self] = newValue }
    }
}

struct RootErrorBanner: View {
    @Environment(Store.self) private var store
    let message: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.racha(.callout)).lineLimit(2)
            Spacer()
            Button("Locate…") {
                let p = NSOpenPanel()
                p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                p.prompt = "Use Folder"
                if p.runModal() == .OK, let u = p.url { store.setRoot(u) }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .padding()
    }
}

struct EmptyDetail: View {
    var onAdd: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44).opacity(0.85)
            Text("Pick something to work on").font(.racha(15, .semibold)).foregroundStyle(Theme.text)
            Text("or paste a GitLab MR, a Jira link, or a question you want to learn.")
                .foregroundStyle(Theme.text2).font(.racha(12))
            Button { onAdd() } label: { Label("New item", systemImage: "plus") }
                .buttonStyle(QuietButtonStyle(prominent: true))
                .keyboardShortcut("n")
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
    }
}

// MARK: - Board (nothing selected: every item as a box; click one to fold it open)

struct BoardView: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    @Environment(AppState.self) private var app
    let nav: Nav
    let search: String
    @Binding var selection: String?
    var onAdd: () -> Void
    @State private var shown = false

    var items: [Item] {
        switch nav {
        case .focus: store.items.filter { $0.parent == nil && $0.status != .done && matches($0, search) }
        default: ItemList.filtered(store, nav, search)
        }
    }

    var body: some View {
        let list = items
        let groups: [(Status, [Item])] = [Status.doing, .blocked, .todo, .done]
            .map { s in (s, list.filter { $0.status == s }.sorted { $0.updated > $1.updated }) }
            .filter { !$0.1.isEmpty }
        if list.isEmpty && nav != .focus {
            EmptyDetail(onAdd: onAdd)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if nav == .focus && search.isEmpty { TodayStrip(selection: $selection) }
                    ListTitle(title: nav == .focus ? "All open work" : nav.title, subtitle: "\(list.count) items · pick one to open it")
                    ForEach(Array(groups.enumerated()), id: \.element.0) { gi, g in
                        VStack(alignment: .leading, spacing: 10) {
                            GroupHeader(title: g.0 == .todo ? "To do" : g.0.label, count: g.1.count, color: g.0 == .todo ? Theme.text3 : g.0.color)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 340), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                                ForEach(Array(g.1.enumerated()), id: \.element.id) { i, it in
                                    BoardBox(item: it) { selection = it.id }
                                        // Boxes rise in one after another.
                                        .opacity(shown ? 1 : 0)
                                        .offset(y: shown ? 0 : 14)
                                        .animation(.spring(response: 0.5, dampingFraction: 0.8).delay(Double(min(gi * 4 + i, 16)) * 0.035), value: shown)
                                }
                                if gi == groups.count - 1 && nav != .done { NewBox(onAdd: onAdd).opacity(shown ? 1 : 0).animation(.easeOut(duration: 0.4).delay(0.3), value: shown) }
                            }
                        }
                    }
                }
                .padding(.horizontal, 40).padding(.vertical, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.snappy, value: list.map { $0.id + $0.status.rawValue })
            }
            .background(Theme.page)
            .onAppear {
                shown = true
                // A new day while Focal stayed open: plan it when the board shows.
                app.today.ensure(store: store, ai: ai, useAI: UserDefaults.standard.object(forKey: "todayAI") as? Bool ?? true)
            }
        }
    }
}

struct BoardBox: View {
    @Environment(AppState.self) private var app
    let item: Item
    var open: () -> Void
    @State private var hover = false
    @State private var sweeping = false
    var body: some View {
        let p = item.progress
        let done = item.status == .done || sweeping
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: item.type.symbol).font(.system(size: 12)).foregroundStyle(item.type.tint)
                Text(item["key"] ?? item.type.label).font(.racha(11)).foregroundStyle(Theme.text3).lineLimit(1)
                Spacer()
                StatusCheck(item: item, size: 16, sweeping: $sweeping)
            }
            Text(item.title).font(.racha(14, .semibold)).foregroundStyle(done ? Theme.text2 : Theme.text)
                .strikethrough(done, color: Theme.text3)
                .lineLimit(2).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            BadgeRow(badges: app.sync.badges(item))
            if let n = item.nextUp, !done {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.right.circle").font(.system(size: 10)).foregroundStyle(Theme.accent)
                    Text(n.text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: ""))
                        .font(.racha(12)).foregroundStyle(Theme.text2).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
            if p.total > 0 {
                HStack(spacing: 8) {
                    ProgressView(value: p.fraction).tint(p.fraction >= 1 ? Status.done.color : Theme.accent)
                    Text("\(p.done)/\(p.total)").font(.racha(11)).foregroundStyle(Theme.text3).monospacedDigit()
                }
            }
        }
        .padding(14)
        .frame(minHeight: 150, alignment: .topLeading)
        .doneSweep(done, radius: Theme.R.l)
        .background(RoundedRectangle(cornerRadius: Theme.R.l).fill(Theme.page))
        .overlay(alignment: .top) {
            // Status color strip along the top edge.
            UnevenRoundedRectangle(topLeadingRadius: Theme.R.l, topTrailingRadius: Theme.R.l)
                .fill(item.status == .todo ? Color.clear : item.status.color.opacity(0.8)).frame(height: 3)
        }
        .lightBorder(Theme.R.l, hover ? Theme.accent.opacity(0.45) : (done ? Theme.doneEdge : Theme.border))
        .shadow(color: .black.opacity(hover ? 0.10 : 0.0), radius: 12, y: 6)
        .scaleEffect(hover ? 1.015 : 1)
        .offset(y: hover ? -2 : 0)
        .contentShape(RoundedRectangle(cornerRadius: Theme.R.l))
        .onTapGesture(perform: open)
        .onHover { hover = $0 }
        .animation(Theme.hoverAnim, value: hover)
        .help("Open \(item.title)")
    }
}

struct NewBox: View {
    var onAdd: () -> Void
    @State private var hover = false
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "plus").font(.system(size: 16))
            Text("New item").font(.racha(12))
        }
        .foregroundStyle(hover ? Theme.accent : Theme.text3)
        .frame(maxWidth: .infinity, minHeight: 150)
        .overlay(RoundedRectangle(cornerRadius: Theme.R.l).strokeBorder(hover ? Theme.accent.opacity(0.5) : Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
        .contentShape(Rectangle())
        .onTapGesture(perform: onAdd)
        .onHover { hover = $0 }
        .animation(Theme.hoverAnim, value: hover)
    }
}

// MARK: - Sidebar (Notion-style: neutral surface, monochrome icons)

struct Sidebar: View {
    @Environment(Store.self) private var store
    @Binding var nav: Nav?

    func count(_ n: Nav) -> Int {
        switch n {
        case .focus: store.items.filter { $0.status == .doing }.count
        // Items filed under a parent (e.g. an epic's tickets) live on the parent's page, not in lists.
        case .all: store.items.filter { $0.parent == nil && $0.status != .done }.count
        case .type(let t): store.items.filter { $0.parent == nil && $0.type == t && $0.status != .done }.count
        case .done: store.items.filter { $0.parent == nil && $0.status == .done }.count
        case .help: 0
        }
    }

    var body: some View {
        List(selection: $nav) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 18, height: 18)
                Text("Focal").font(.racha(13, .semibold)).foregroundStyle(Theme.text)
                Spacer()
            }
            .padding(.vertical, 4)
            .selectionDisabled()
            .listRowSeparator(.hidden)

            Section {
                row(.focus, "sun.max.fill", .orange)
                row(.all, "tray.fill", Theme.accent)
            }
            Section("Work") {
                ForEach([ItemType.project, .epic, .ticket, .mr], id: \.self) { t in row(.type(t), t.symbol, t.tint) }
            }
            Section("Learn & write") {
                ForEach([ItemType.topic, .checklist, .doc], id: \.self) { t in row(.type(t), t.symbol, t.tint) }
            }
            Section {
                row(.done, "checkmark.circle.fill", Status.done.color)
                row(.help, "questionmark.circle", Theme.text2)
                Button { NotificationCenter.default.post(name: .focalNew, object: nil) } label: {
                    Label { Text("New item").font(.racha(13)) } icon: { Image(systemName: "plus") }
                        .foregroundStyle(Theme.text2)
                }
                .buttonStyle(.plain)
                .selectionDisabled()
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Theme.sidebar)
        .font(.racha(13))
    }

    func row(_ n: Nav, _ symbol: String, _ tint: Color) -> some View {
        let c = count(n)
        return Label {
            HStack {
                Text(n.title).font(.racha(13)).foregroundStyle(Theme.text)
                Spacer()
                if c > 0 { Text("\(c)").font(.racha(11)).foregroundStyle(Theme.text3).monospacedDigit() }
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .tag(n)
    }
}

// MARK: - Shared pieces

struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.racha(12, prominent ? .semibold : .regular))
            .foregroundStyle(prominent ? Color.white : Theme.text)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: Theme.R.m)
                    .fill(prominent ? AnyShapeStyle(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1))
                                    : AnyShapeStyle(configuration.isPressed || hover ? Theme.hover : Color.clear))
            )
            .overlay(RoundedRectangle(cornerRadius: Theme.R.m).stroke(prominent ? Color.clear : Theme.hairline))
            .contentShape(RoundedRectangle(cornerRadius: Theme.R.m))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .onHover { hover = $0 }
            .animation(Theme.hoverAnim, value: hover)
            .animation(Theme.hoverAnim, value: configuration.isPressed)
    }
}

struct ListTitle: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let subtitle {
                Text(subtitle).font(.racha(11)).foregroundStyle(Theme.text3)
            }
            Text(title).font(.racha(22, .bold)).foregroundStyle(Theme.text)
        }
        .padding(.top, 14).padding(.bottom, 6)
        .selectionDisabled()
        .listRowSeparator(.hidden)
    }
}

struct GroupHeader: View {
    let title: String
    let count: Int
    var color: Color? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let color { Circle().fill(color).frame(width: 7, height: 7) }
            Text(title).font(.racha(12, .semibold)).foregroundStyle(Theme.text2)
            Text("\(count)").font(.racha(11)).foregroundStyle(Theme.text3).monospacedDigit()
            Spacer()
        }
        .padding(.top, 8).padding(.bottom, 2)
    }
}

struct NewItemRow: View {
    var body: some View {
        Button { NotificationCenter.default.post(name: .focalNew, object: nil) } label: {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 12)).frame(width: 16)
                Text("New").font(.racha(13))
                Spacer()
            }
            .foregroundStyle(Theme.text3)
            .padding(.vertical, 6).padding(.horizontal, 9)
            .overlay(RoundedRectangle(cornerRadius: Theme.R.m).strokeBorder(Theme.border, style: StrokeStyle(lineWidth: Theme.borderWidth, dash: [3, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
        .selectionDisabled()
        .listRowSeparator(.hidden)
    }
}

// MARK: - Lists (Things-style rows)

func matches(_ item: Item, _ q: String) -> Bool {
    if q.isEmpty { return true }
    let l = q.lowercased()
    return item.title.lowercased().contains(l) || item.body.lowercased().contains(l) || (item.url?.lowercased().contains(l) ?? false)
}

struct ItemList: View {
    @Environment(Store.self) private var store
    let nav: Nav
    @Binding var selection: String?
    let search: String

    /// Items in on-screen order (status groups, newest first), for next/previous navigation.
    static func ordered(_ store: Store, _ nav: Nav, _ search: String) -> [Item] {
        let l = filtered(store, nav, search)
        return [Status.doing, .blocked, .todo, .done].flatMap { s in l.filter { $0.status == s } }
    }

    var filtered: [Item] { Self.filtered(store, nav, search) }

    static func filtered(_ store: Store, _ nav: Nav, _ search: String) -> [Item] {
        let base: [Item]
        switch nav {
        case .type(let t): base = store.items.filter { $0.type == t }
        case .done: base = store.items.filter { $0.status == .done }
        default: base = store.items.filter { $0.status != .done }
        }
        // Children show on their parent's page; searching still finds them.
        return base.filter { (search.isEmpty ? $0.parent == nil : true) && matches($0, search) }.sorted { $0.updated > $1.updated }
    }

    var body: some View {
        let list = filtered
        let groups = [Status.doing, .blocked, .todo, .done].map { s in (s, list.filter { $0.status == s }) }.filter { !$0.1.isEmpty }
        List(selection: $selection) {
            ListTitle(title: nav.title, subtitle: list.isEmpty ? nil : "\(list.filter { $0.status != .done }.count) open")
            if list.isEmpty {
                Text(search.isEmpty ? "Nothing here yet." : "No matches.")
                    .font(.racha(12)).foregroundStyle(Theme.text3)
                    .selectionDisabled().listRowSeparator(.hidden)
            }
            ForEach(groups, id: \.0) { g in
                Section {
                    ForEach(g.1) { it in ItemRow(item: it).tag(it.id).listRowSeparator(.hidden) }
                } header: {
                    if groups.count > 1 || g.0 != .todo { GroupHeader(title: g.0.label, count: g.1.count, color: g.0 == .todo ? Theme.text3 : g.0.color) }
                }
            }
            if nav != .done { NewItemRow() }
        }
        .animation(.snappy, value: list.map { $0.id + $0.status.rawValue })
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .background(Theme.list)
        .navigationTitle(nav.title)
    }
}

/// Leading completion control. Click: open -> done, done -> to do.
struct StatusCheck: View {
    @Environment(Store.self) private var store
    let item: Item
    var size: CGFloat = 15
    /// Row's fill-to-done state: set while the green sweep plays, before the item moves to Done.
    var sweeping: Binding<Bool>? = nil
    @State private var hover = false
    var body: some View {
        let s: Status = (sweeping?.wrappedValue ?? false) ? .done : item.status
        Button {
            if item.status == .done {
                withAnimation(.snappy) { store.mutate(item.id) { $0["status"] = Status.todo.rawValue } }
            } else if let sweeping {
                guard !sweeping.wrappedValue else { return }
                sweeping.wrappedValue = true   // check pops and the fill sweeps first…
                DispatchQueue.main.asyncAfter(deadline: .now() + Theme.sweepDelay) {
                    withAnimation(.snappy) { store.mutate(item.id) { $0["status"] = Status.done.rawValue } }   // …then the row glides to Done
                    sweeping.wrappedValue = false
                }
            } else {
                withAnimation(.snappy) { store.mutate(item.id) { $0["status"] = Status.done.rawValue } }
            }
        } label: {
            ZStack {
                switch s {
                case .done:
                    Circle().fill(Status.done.color)
                    Image(systemName: "checkmark").font(.system(size: size * 0.55, weight: .bold)).foregroundStyle(.white)
                        .transition(.scale.combined(with: .opacity))
                case .doing:
                    Circle().stroke(Theme.accent, lineWidth: 1.4)
                    Circle().trim(from: 0, to: 0.5).fill(Theme.accent).rotationEffect(.degrees(90)).padding(2.5)
                case .blocked:
                    Circle().stroke(Status.blocked.color, lineWidth: 1.4)
                    Capsule().fill(Status.blocked.color).frame(width: size * 0.45, height: 1.6)
                case .todo:
                    Circle().stroke(hover ? Theme.text2 : Theme.text3, lineWidth: 1.4)
                }
            }
            .frame(width: size, height: size)
            .scaleEffect(hover && s != .done ? 1.12 : 1)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Theme.pop, value: s)
        .animation(Theme.hoverAnim, value: hover)
        .help(s == .done ? "Mark as to do" : "Mark done")
    }
}

struct ProgressRing: View {
    let fraction: Double
    var size: CGFloat = 14
    var body: some View {
        ZStack {
            Circle().stroke(Theme.hairline, lineWidth: 2)
            Circle().trim(from: 0, to: fraction)
                .stroke(fraction >= 1 ? Status.done.color : Theme.text2, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
}

struct ItemRow: View {
    @Environment(AppState.self) private var app
    let item: Item
    @State private var sweeping = false
    var body: some View {
        let p = item.progress
        let done = item.status == .done || sweeping
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusCheck(item: item, sweeping: $sweeping).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.racha(13))
                    .lineLimit(2)
                    .strikethrough(done, color: Theme.text3)
                    .foregroundStyle(done ? Theme.text2 : Theme.text)
                if let sub = subtitle {
                    Text(sub).font(.racha(11)).foregroundStyle(Theme.text3).lineLimit(1)
                }
                BadgeRow(badges: app.sync.badges(item))
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                if p.total > 0 && item.status != .done {
                    Text("\(p.done)/\(p.total)").monospacedDigit()
                }
                Image(systemName: item.type.symbol).foregroundStyle(item.type.tint.opacity(0.85)).help(item.type.label)
            }
            .font(.racha(11))
            .foregroundStyle(Theme.text3)
        }
        .padding(.vertical, 7).padding(.horizontal, 9)
        .doneSweep(done)
        .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.page.opacity(0.6)))
        .lightBorder(Theme.R.m, done ? Theme.doneEdge : Theme.border)
        .padding(.vertical, 2)
        .animation(Theme.pop, value: item.status)
    }

    var subtitle: String? {
        guard item.status != .done, let n = item.nextUp else { return nil }
        return n.text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
    }
}

// MARK: - Focus (Things "Today")

struct FocusView: View {
    @Environment(Store.self) private var store
    @Binding var selection: String?
    let search: String

    var body: some View {
        let open = Self.open(store, search)
        let doing = open.filter { $0.status == .doing }
        let blocked = open.filter { $0.status == .blocked }
        let next = open.filter { $0.status == .todo && $0.nextUp != nil }
        let actions = open.reduce(0) { $0 + $1.openActionCount }
        List(selection: $selection) {
            ListTitle(title: "Focus", subtitle: Date.now.formatted(.dateTime.weekday(.wide).month().day()) + (actions > 0 ? " · \(actions) open actions" : ""))
            if !doing.isEmpty { Section { rows(doing) } header: { GroupHeader(title: "In progress", count: doing.count, color: Status.doing.color) } }
            if !blocked.isEmpty { Section { rows(blocked) } header: { GroupHeader(title: "Blocked", count: blocked.count, color: Status.blocked.color) } }
            if !next.isEmpty { Section { rows(next) } header: { GroupHeader(title: "Up next", count: next.count, color: .orange) } }
            if doing.isEmpty && next.isEmpty && blocked.isEmpty {
                Text("Nothing open. Add an item with ⌘N, or ask AI to plan one.")
                    .foregroundStyle(Theme.text3).font(.racha(12)).selectionDisabled().listRowSeparator(.hidden)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .background(Theme.list)
        .animation(.snappy, value: open.map { $0.id + ($0.nextUp?.text ?? "") })
        .navigationTitle("Focus")
    }

    static func open(_ store: Store, _ search: String) -> [Item] {
        store.items.filter { $0.status != .done && matches($0, search) }
    }

    /// Items in on-screen order: in progress, blocked, up next.
    static func ordered(_ store: Store, _ search: String) -> [Item] {
        let o = open(store, search)
        return o.filter { $0.status == .doing } + o.filter { $0.status == .blocked } + o.filter { $0.status == .todo && $0.nextUp != nil }
    }

    func rows(_ l: [Item]) -> some View {
        ForEach(l) { FocusRow(item: $0).tag($0.id).listRowSeparator(.hidden) }
    }
}

struct FocusRow: View {
    @Environment(Store.self) private var store
    let item: Item
    var body: some View {
        let p = item.progress
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: item.type.symbol).font(.racha(11)).foregroundStyle(item.type.tint).frame(width: 15)
                Text(item.title).font(.racha(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer()
                if p.total > 0 { ProgressRing(fraction: p.fraction, size: 12) }
            }
            if let n = item.nextUp {
                CheckRow(checked: false, text: n.text, bordered: false) {
                    withAnimation(.snappy) { store.mutate(item.id) { $0.toggle(line: n.line) } }
                }
                .font(.racha(12))
                .lineLimit(2)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: Theme.R.l).fill(Theme.page.opacity(0.6)))
        .lightBorder(Theme.R.l)
        .padding(.vertical, 3)
    }
}
