import SwiftUI
import AppKit

struct DetailView: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    let id: String
    @Binding var selection: String?
    @Binding var nav: Nav?
    var onAddChild: () -> Void

    @State private var titleDraft = ""
    @State private var editing: Int? = nil
    @State private var draft = ""
    @State private var source = false
    @State private var sourceDraft = ""
    @State private var newAction = ""
    @State private var confirmDelete = false
    @State private var importing = false
    @State private var importNote: String?
    @Environment(\.itemMaximized) private var maximized
    @State private var pageWidth: CGFloat = 0
    @State private var unfolded = false
    /// Wide layout (content + right rail, tickets in columns) whenever the page has room:
    /// maximized, sidebar collapsed, or just a big window.
    var wide: Bool { pageWidth >= 1080 }

    var item: Item { store.item(id) ?? Item(front: [], body: "") }

    var body: some View {
        VStack(spacing: 0) {
            if source {
                sourceEditor
            } else {
                ScrollView {
                    Group {
                        if wide {
                            // Wide layout: properties sit beside the title and Next up;
                            // the sections below use the full width.
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(alignment: .top, spacing: 40) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        titleBlock
                                        nextUpCard
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true) // let long lines wrap, not truncate
                                    .layoutPriority(1)
                                    properties.frame(width: 380).padding(.top, 40)
                                }
                                mainContent.padding(.top, 30)
                            }
                            .frame(maxWidth: 1320, alignment: .leading)
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                titleBlock
                                properties
                                nextUpCard.padding(.top, 22)
                                mainContent.padding(.top, 30)
                            }
                            .frame(maxWidth: 780 - 112, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 56).padding(.top, 18).padding(.bottom, 150)
                    .frame(maxWidth: .infinity)
                    .animation(.snappy, value: wide)
                }
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { pageWidth = g.size.width }
                        .onChange(of: g.size.width) { _, w in pageWidth = w }
                })
                .scrollContentBackground(.hidden)
                .safeAreaInset(edge: .bottom, spacing: 0) { AskBar(id: id) }
            }
        }
        .background(Theme.page)
        .modifier(FoldEffect(progress: unfolded ? 1 : 0))   // iPhone Duo-style fold open, every time a page opens
        .onAppear { withAnimation(Theme.unfold) { unfolded = true } }
        .toolbar { toolbar }
        .onAppear { titleDraft = item.title }
        .onChange(of: item.title) { _, t in titleDraft = t }
        .onReceive(NotificationCenter.default.publisher(for: .focalSource)) { _ in toggleSource() }
        .onReceive(NotificationCenter.default.publisher(for: .focalToggleDone)) { _ in
            withAnimation(Theme.pop) { store.mutate(id) { $0["status"] = ($0.status == .done ? Status.todo : Status.done).rawValue } }
        }
        .onChange(of: ai.run(for: id)?.changed) { _, c in if c == true { editing = nil } }
        .onAppear {
            // Launch arg for scripted UI checks: -autoask "<quick action title>"
            if let t = UserDefaults.standard.string(forKey: "autoask"), let qa = item.type.quickActions.first(where: { $0.title == t }) {
                UserDefaults.standard.removeObject(forKey: "autoask")
                ai.start(itemID: id, request: qa.prompt, store: store, model: UserDefaults.standard.string(forKey: "model") ?? "haiku", includeSource: true)
            }
        }
        .confirmationDialog("Move “\(item.title)” to trash?", isPresented: $confirmDelete) {
            Button("Move to Trash", role: .destructive) { store.delete(id); selection = nil }
        } message: { Text("The file moves to data/trash; you can restore it from there.") }
    }

    // MARK: Header

    var mainContent: some View {
        VStack(alignment: .leading, spacing: 30) {
            ForEach(item.sections) { s in sectionView(s) }
            if item.type == .project || item.type == .epic { children }
        }
    }

    var titleBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Breadcrumb: Focal / Type / ancestors… / this item. Every segment but the last navigates.
            HStack(spacing: 2) {
                Crumb(title: "Focal", icon: "sun.max.fill", tint: .orange) { nav = .focus; selection = nil }   // back to the board
                sep
                Crumb(title: item.type.plural, icon: item.type.symbol, tint: item.type.tint) { nav = .type(item.type); selection = nil }
                ForEach(ancestors) { a in
                    sep
                    Crumb(title: a.title, icon: a.type.symbol, tint: a.type.tint) { selection = a.id }
                }
                sep
                Text(item.title).lineLimit(1).truncationMode(.tail).foregroundStyle(Theme.text).padding(.horizontal, 4)
            }
            .font(.racha(12)).foregroundStyle(Theme.text2)

            Image(systemName: item.type.symbol)
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(item.type.tint.opacity(0.85))
                .padding(.top, 30).padding(.bottom, 12)

            TextField("Untitled", text: $titleDraft, axis: .vertical)
                .font(.racha(30, .bold))
                .foregroundStyle(Theme.text)
                .textFieldStyle(.plain)
                .onSubmit(commitTitle)
                .onChange(of: titleDraft) { _, t in if t.contains("\n") { titleDraft = t.replacingOccurrences(of: "\n", with: ""); commitTitle() } }
                .padding(.bottom, 14)
        }
    }

    var properties: some View {
        let p = item.progress
        let link = LinkRef.from(item)
        return VStack(alignment: .leading, spacing: 1) {
                PropertyRow(icon: "circle.dashed", label: "Status") {
                    StatusMenu(status: item.status) { s in withAnimation(Theme.pop) { store.mutate(id) { $0["status"] = s.rawValue } } }
                }
                if let k = item["key"] ?? link.map({ $0.label }) {
                    PropertyRow(icon: "number", label: "Key") {
                        Text(k).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.text).textSelection(.enabled)
                    }
                }
                if let u = item.url, let url = URL(string: u) {
                    PropertyRow(icon: "link", label: "Link") {
                        Button { NSWorkspace.shared.open(url) } label: {
                            Text(link?.openLabel ?? u).underline(color: Theme.text3).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                        }
                        .buttonStyle(.plain).help(u)
                    }
                }
                if p.total > 0 {
                    PropertyRow(icon: "chart.bar", label: "Progress") {
                        HStack(spacing: 8) {
                            ProgressView(value: p.fraction).frame(width: 120).tint(p.fraction >= 1 ? Status.done.color : Theme.accent)
                            Text("\(p.done) of \(p.total)").foregroundStyle(Theme.text2).monospacedDigit()
                                .contentTransition(.numericText())
                        }
                        .animation(.snappy, value: p.done)
                    }
                }
                if [.ticket, .epic, .mr].contains(item.type) { CodeRow(id: id) }
                SourcesRow(id: id)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: Theme.R.l).fill(Theme.page))
            .lightBorder(Theme.R.l)
    }

    var sep: some View { Text("/").foregroundStyle(Theme.text3) }

    /// Parent chain, root first (cycle-safe).
    var ancestors: [Item] {
        var out: [Item] = []
        var seen: Set<String> = [id]
        var cur = item.parent
        while let p = cur, !seen.contains(p), let it = store.item(p) {
            out.insert(it, at: 0); seen.insert(p); cur = it.parent
        }
        return out
    }

    func commitTitle() {
        let t = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t != item.title else { return }
        store.mutate(id) { $0["title"] = t }
    }

    // MARK: Next up

    @ViewBuilder
    var nextUpCard: some View {
        Group {
            if item.status == .done {
                doneBanner.transition(.scale(scale: 0.96).combined(with: .opacity))
            } else {
                nextUpBody.transition(.opacity)
            }
        }
        .animation(Theme.pop, value: item.status == .done)
    }

    var doneBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 20)).foregroundStyle(Status.done.color)
                .symbolEffect(.bounce, value: item.status)
            VStack(alignment: .leading, spacing: 2) {
                Text("Completed").font(.racha(14, .bold)).foregroundStyle(Theme.text)
                let p = item.progress
                Text(p.total > 0 ? "\(p.done) of \(p.total) actions done" : "Nice work.").font(.racha(12)).foregroundStyle(Theme.text2)
            }
            Spacer()
            Button { withAnimation(Theme.pop) { store.mutate(id) { $0["status"] = Status.todo.rawValue } } } label: { Label("Reopen", systemImage: "arrow.uturn.backward") }
                .buttonStyle(QuietButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.doneBG))
        .overlay(RoundedRectangle(cornerRadius: Theme.R.m).stroke(Theme.doneEdge))
    }

    var nextUpBody: some View {
            let n = item.nextUp
            return HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "arrow.right.circle.fill").foregroundStyle(Theme.accent).font(.system(size: 15))
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Next up").font(.racha(11, .semibold)).foregroundStyle(Theme.accent)
                    Group {
                        if let n {
                            Text(inlineMD(n.text)).font(.racha(14)).foregroundStyle(Theme.text).lineSpacing(3)
                        } else {
                            Text(item.progress.total > 0 ? "All actions done. Mark it done, or plan what's next." : "No next action yet.")
                                .font(.racha(14)).foregroundStyle(Theme.text2)
                        }
                    }
                    .id(n?.line ?? -1)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                }
                .animation(.snappy, value: n?.line)
                Spacer(minLength: 10)
                Group {
                    if let n {
                        Button {
                            withAnimation(Theme.pop) {
                                store.mutate(id) { it in
                                    it.toggle(line: n.line)
                                    if it.status == .todo { it["status"] = Status.doing.rawValue }
                                }
                            }
                        } label: { Label("Done", systemImage: "checkmark") }
                    } else if item.progress.total > 0 {
                        Button { withAnimation(Theme.pop) { store.mutate(id) { $0["status"] = Status.done.rawValue } } } label: { Label("Mark done", systemImage: "checkmark") }
                    } else if let qa = item.type.quickActions.first {
                        Button { ai.start(itemID: id, request: qa.prompt, store: store, model: UserDefaults.standard.string(forKey: "model") ?? "haiku", includeSource: true) } label: {
                            Label(qa.title, systemImage: "sparkles")
                        }
                        .disabled(ai.run(for: id)?.isActive == true)
                    }
                }
                .buttonStyle(QuietButtonStyle(prominent: true))
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.accentBG))
            .lightBorder(Theme.R.m, Theme.accent.opacity(0.25))
            .clipped()
    }

    // MARK: Sections

    @ViewBuilder
    func sectionView(_ s: Item.Section) -> some View {
        let isAction = s.title.lowercased() == item.type.actionSection.lowercased()
        VStack(alignment: .leading, spacing: 10) {
            if !s.title.isEmpty {
                SectionHeader(title: s.title, editing: editing == s.id) {
                    draft = item.sectionText(s); editing = s.id
                }
            }
            if editing == s.id {
                VStack(alignment: .trailing, spacing: 8) {
                    TextEditor(text: $draft)
                        .font(.system(size: 13, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(minHeight: 140)
                        .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.callout))
                        .lightBorder(Theme.R.m, Theme.accent.opacity(0.35))
                    HStack {
                        Button("Cancel") { editing = nil }.keyboardShortcut(.cancelAction).buttonStyle(QuietButtonStyle())
                        Button("Save") {
                            store.mutate(id) { it in
                                if let cur = it.sections.first(where: { $0.title == s.title }) { it.replaceSection(cur, with: draft) }
                            }
                            editing = nil
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(QuietButtonStyle(prominent: true))
                    }
                }
            } else {
                let blocks = MDBlock.parse(item.lines, range: s.content)
                if blocks.isEmpty && !isAction {
                    Button { draft = ""; editing = s.id } label: {
                        Text("Empty. Click to write, or ask AI below.").foregroundStyle(Theme.text3).font(.racha(13))
                    }
                    .buttonStyle(.plain)
                } else {
                    MarkdownBlocksView(blocks: blocks) { line in
                        withAnimation(.snappy) { store.mutate(id) { $0.toggle(line: line) } }
                    }
                }
                if isAction {
                    HStack(spacing: 9) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text3).frame(width: 15)
                        TextField("Add an action", text: $newAction)
                            .textFieldStyle(.plain)
                            .onSubmit {
                                let t = newAction.trimmingCharacters(in: .whitespaces)
                                guard !t.isEmpty else { return }
                                store.mutate(id) { $0.appendAction(t, toSection: s.title) }
                                newAction = ""
                            }
                    }
                    .font(.racha(13))
                }
            }
        }
    }

    // MARK: Children

    var children: some View {
        let kids = store.children(of: id).enumerated()
            .sorted { ($0.element.status == .done ? 1 : 0, $0.offset) < ($1.element.status == .done ? 1 : 0, $1.offset) }   // completed last, otherwise stable
            .map(\.element)
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: item.type == .epic ? "Tickets" : "Inside this project", editing: false, onEdit: nil)
            VStack(spacing: 2) {
                // Wide: tickets flow into as many columns as fit.
                LazyVGrid(columns: wide ? [GridItem(.adaptive(minimum: 300), spacing: 10, alignment: .top)] : [GridItem(.flexible())], spacing: wide ? 6 : 0) {
                    ForEach(kids) { k in
                        ItemRow(item: k)
                            .contentShape(Rectangle())
                            .onTapGesture { selection = k.id }
                    }
                }
                HStack(spacing: 4) {
                    HoverRow {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").font(.system(size: 11)).frame(width: 15)
                            Text("New").font(.racha(13))
                        }
                        .foregroundStyle(Theme.text3).padding(.vertical, 4)
                    }
                    .onTapGesture { onAddChild() }
                    if item.type == .epic, Code.ticketKey(item) != nil {
                        HoverRow {
                            HStack(spacing: 8) {
                                if importing { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.down.circle").font(.system(size: 11)) }
                                Text(importing ? "Importing…" : "Import from Jira").font(.racha(13))
                            }
                            .foregroundStyle(Theme.text3).padding(.vertical, 4)
                        }
                        .onTapGesture { if !importing { Task { await importChildren() } } }
                        .help("Add this epic's Jira child tickets as ticket items (read-only acli search)")
                    }
                    Spacer()
                }
                if let importNote {
                    Text(importNote).font(.racha(12)).foregroundStyle(Theme.text3).padding(.horizontal, 6).padding(.top, 4)
                }
            }
        }
    }

    func importChildren() async {
        guard let key = Code.ticketKey(item) else { return }
        importing = true; importNote = nil
        let r = await Code.jiraChildren(epicKey: key)
        importing = false
        if let e = r.error { importNote = "Couldn't read Jira: \(e)"; return }
        let base = item.url.flatMap { u in u.range(of: "/browse/").map { String(u[..<$0.lowerBound]) } }
        let n = store.importJiraChildren(r.children, into: id, browseBase: base)
        importNote = r.children.isEmpty ? "No child tickets in Jira." : n == 0 ? "All \(r.children.count) child tickets already here." : "Added \(n) of \(r.children.count) child tickets."
    }

    // MARK: Source

    var sourceEditor: some View {
        VStack(spacing: 0) {
            HStack {
                Text(store.fileURL(id).lastPathComponent).font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { source = false }
                Button("Save") {
                    if let it = Item.parse(sourceDraft), it.id == id { store.save(it); source = false } else { NSSound.beep() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            TextEditor(text: $sourceDraft)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(12)
        }
    }

    func toggleSource() {
        if !source { sourceDraft = store.diskText[id] ?? item.serialized() }
        source.toggle()
    }

    @ToolbarContentBuilder
    var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button { NotificationCenter.default.post(name: .focalFullItem, object: nil) } label: {
                Label(maximized ? "Restore panes" : "Maximize", systemImage: maximized ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .help(maximized ? "Restore sidebar and list (⇧⌘F or Esc)" : "Maximize this page (⇧⌘F)")
            Button { toggleSource() } label: { Label("Markdown source", systemImage: source ? "doc.richtext" : "chevron.left.forwardslash.chevron.right") }
                .help("Edit Markdown source (⇧⌘E)")
            Menu {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.fileURL(id)]) }
                Button("Copy file path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(store.fileURL(id).path, forType: .string)
                }
                Divider()
                Button("Move to Trash…", role: .destructive) { confirmDelete = true }
            } label: { Label("More", systemImage: "ellipsis.circle") }
        }
    }
}

struct SectionHeader: View {
    let title: String
    let editing: Bool
    var onEdit: (() -> Void)?
    @State private var hover = false
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.racha(17, .bold)).foregroundStyle(Theme.text)
            if let onEdit, !editing {
                Button(action: onEdit) {
                    Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(Theme.text3)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: Theme.R.s).fill(hover ? Theme.hover : Color.clear))
                }
                .buttonStyle(.plain).opacity(hover ? 1 : 0)
                .help("Edit section")
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(Theme.hoverAnim, value: hover)
    }
}

/// Notion-style property row: muted label column, value column, hover fill.
struct Crumb: View {
    let title: String
    let icon: String
    var tint: Color = Theme.text2
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Label { Text(title).lineLimit(1) } icon: { Image(systemName: icon).font(.system(size: 10)).foregroundStyle(tint) }
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: Theme.R.s).fill(hover ? Theme.hover : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(Theme.hoverAnim, value: hover)
    }
}

struct PropertyRow<Content: View>: View {
    let icon: String
    let label: String
    @ViewBuilder var content: Content
    @State private var hover = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Label {
                Text(label)
            } icon: {
                Image(systemName: icon).font(.system(size: 11)).frame(width: 14)
            }
            .font(.racha(12))
            .foregroundStyle(Theme.text2)
            .frame(width: 140, alignment: .leading)
            content
                .font(.racha(12))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .frame(minHeight: 30)
        .background(RoundedRectangle(cornerRadius: Theme.R.s).fill(hover ? Theme.hover : Color.clear))
        .onHover { hover = $0 }
        .animation(Theme.hoverAnim, value: hover)
    }
}

struct HoverRow<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var hover = false
    var body: some View {
        content
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: Theme.R.s).fill(hover ? Theme.hover : Color.clear))
            .onHover { hover = $0 }
            .animation(Theme.hoverAnim, value: hover)
    }
}

/// Small Notion tag.
struct Tag: ViewModifier {
    var tint: Color? = nil
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Theme.R.s).fill(tint.map { $0.opacity(0.14) } ?? Theme.fill))
            .lightBorder(Theme.R.s, tint.map { $0.opacity(0.35) } ?? Theme.border)
    }
}
extension View { func notionTag(tint: Color? = nil) -> some View { modifier(Tag(tint: tint)) } }

struct StatusMenu: View {
    let status: Status
    var onPick: (Status) -> Void
    var body: some View {
        Menu {
            ForEach(Status.allCases) { s in
                Button { onPick(s) } label: { Label(s.label, systemImage: s.symbol) }
            }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(status == .todo ? Theme.text3 : status.color).frame(width: 7, height: 7)
                Text(status.label).foregroundStyle(Theme.text)
            }
            .font(.racha(12))
            .notionTag(tint: status == .todo ? nil : status.color)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

// MARK: - Ask AI bar

struct AskBar: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    let id: String
    @State private var text = ""
    @State private var includeSource = true
    @AppStorage("model") private var model = "haiku"
    @FocusState private var focused: Bool

    var body: some View {
        let item = store.item(id)
        let run = ai.run(for: id)
        let link = item.flatMap(LinkRef.from)
        VStack(alignment: .leading, spacing: 10) {
            if let run {
                RunCard(run: run, onDismiss: { withAnimation(.snappy) { ai.dismiss(id) } })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let item, run?.isActive != true {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(item.type.quickActions) { qa in
                            Button { send(qa.prompt) } label: {
                                Label { Text(qa.title) } icon: { Image(systemName: qa.symbol).foregroundStyle(Theme.accent) }.font(.racha(12))
                            }
                            .buttonStyle(ChipStyle())
                        }
                    }
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(Theme.accent)
                TextField("Ask AI to do anything with this", text: $text, axis: .vertical)
                    .font(.racha(13))
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .focused($focused)
                    .onSubmit { send(text) }
                    .disabled(run?.isActive == true)
                if let link {
                    Toggle(isOn: $includeSource) {
                        Label(link.label, systemImage: includeSource ? "link" : "link.badge.plus")
                            .font(.racha(.caption))
                    }
                    .toggleStyle(.button)
                    .buttonStyle(.borderless)
                    .help(includeSource ? "Linked source will be fetched (glab/acli) and sent to Claude" : "Linked source won't be fetched")
                }
                Menu(model.capitalized) {
                    Picker("Model", selection: $model) {
                        ForEach(Claude.models, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(.racha(.caption))
                .foregroundStyle(.secondary)
                if run?.isActive == true {
                    Button { run?.cancel() } label: { Image(systemName: "stop.circle.fill").font(.racha(.title2)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Cancel")
                } else {
                    Button { send(text) } label: { Image(systemName: "arrow.up.circle.fill").font(.racha(.title2)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(text.trimmingCharacters(in: .whitespaces).isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Theme.accent))
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: Theme.R.l).fill(Theme.page))
            .overlay(RoundedRectangle(cornerRadius: Theme.R.l).stroke(focused ? Theme.accent.opacity(0.55) : Theme.hairline))
            .shadow(color: .black.opacity(0.08), radius: 14, y: 4)
        }
        .animation(.snappy, value: ai.run(for: id) == nil)
        .padding(.horizontal, 40).padding(.top, 18).padding(.bottom, 16)
        .frame(maxWidth: 780)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(stops: [.init(color: Theme.page.opacity(0), location: 0), .init(color: Theme.page, location: 0.16)], startPoint: .top, endPoint: .bottom))
        .onReceive(NotificationCenter.default.publisher(for: .focalAsk)) { _ in focused = true }
    }

    func send(_ request: String) {
        let r = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty else { return }
        ai.start(itemID: id, request: r, store: store, model: model, includeSource: includeSource)
        text = ""
    }
}

struct ChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Chip(configuration: configuration) }
    struct Chip: View {
        let configuration: Configuration
        @State private var hover = false
        var body: some View {
            configuration.label
                .foregroundStyle(Theme.text2)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(configuration.isPressed || hover ? Theme.hover : Theme.page))
                .overlay(RoundedRectangle(cornerRadius: Theme.R.m).stroke(Theme.hairline))
                .contentShape(RoundedRectangle(cornerRadius: Theme.R.m))
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .onHover { hover = $0 }
                .animation(Theme.hoverAnim, value: hover)
                .animation(Theme.hoverAnim, value: configuration.isPressed)
        }
    }
}

struct RunCard: View {
    @Environment(Store.self) private var store
    let run: AIRun
    var onDismiss: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                icon.frame(width: 18)
                VStack(alignment: .leading, spacing: 4) {
                    if run.isActive {
                        Text(run.statusLine).font(.racha(.callout, .medium))
                        if !run.streamReply.isEmpty {
                            Text(inlineMD(run.streamReply)).font(.racha(.callout)).foregroundStyle(.secondary).lineLimit(3)
                        }
                    } else if run.phase == .failed {
                        Text(run.error ?? "Failed").font(.racha(.callout)).textSelection(.enabled)
                    } else if run.phase == .cancelled {
                        Text("Cancelled. Nothing was changed.").font(.racha(.callout)).foregroundStyle(.secondary)
                    } else {
                        Text(inlineMD(run.reply)).font(.racha(.callout)).textSelection(.enabled).lineLimit(expanded ? nil : 4)
                    }
                    if !run.activity.isEmpty && (expanded || run.isActive) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(run.activity.enumerated()), id: \.offset) { _, a in
                                Text(a).font(.racha(.caption)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Spacer(minLength: 6)
                if !run.isActive {
                    if run.changed && store.undoable[run.itemID] != nil {
                        Button("Undo") { store.undoAI(run.itemID); onDismiss() }.controlSize(.small)
                    }
                    if let u = run.conflictURL {
                        Button("Use AI version") {
                            if let t = try? String(contentsOf: u, encoding: .utf8) { store.restore(id: run.itemID, text: t) }
                            onDismiss()
                        }
                        .controlSize(.small)
                    }
                    Button { expanded.toggle() } label: { Image(systemName: expanded ? "chevron.down" : "chevron.up") }
                        .buttonStyle(.borderless).help("Details")
                    Button { onDismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).help("Dismiss")
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Theme.R.l).fill(Theme.page))
        .overlay(RoundedRectangle(cornerRadius: Theme.R.l).stroke(Theme.hairline))
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(tint).frame(width: 3).padding(.vertical, 10) }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
    }

    var tint: Color {
        switch run.phase {
        case .failed: Status.blocked.color
        case .done: run.changed ? Status.done.color : Theme.accent
        default: Theme.accent
        }
    }

    @ViewBuilder var icon: some View {
        switch run.phase {
        case .checking, .fetching, .thinking: ProgressView().controlSize(.small)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Status.blocked.color)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(.secondary)
        default: Image(systemName: run.changed ? "checkmark.circle.fill" : "sparkles").foregroundStyle(tint)
        }
    }
}

// MARK: - Add

struct AddSheet: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    @Environment(\.dismiss) private var dismiss
    var parent: String?
    var onCreate: (String) -> Void

    @State private var input = ""
    @State private var type: ItemType = .ticket
    @State private var typeTouched = false
    @State private var parentID: String = ""
    @State private var fill = true
    @AppStorage("model") private var model = "haiku"

    var parents: [Item] { store.items.filter { ($0.type == .project || $0.type == .epic) && $0.status != .done } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New").font(.racha(.title2, .semibold))
            TextField("Paste a GitLab MR or Jira link, or type a title / question", text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.racha(.title3))
                .lineLimit(1...3)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                .onChange(of: input) { _, v in
                    if !typeTouched, let t = ItemType.detect(v) { type = t }
                }
            HStack(spacing: 6) {
                ForEach(ItemType.allCases) { t in
                    Button { type = t; typeTouched = true } label: {
                        VStack(spacing: 4) {
                            Image(systemName: t.symbol).font(.racha(15))
                            Text(t == .mr ? "MR" : t.label).font(.racha(.caption2))
                        }
                        .frame(width: 62, height: 46)
                        .foregroundStyle(type == t ? t.tint : .secondary)
                        .background(RoundedRectangle(cornerRadius: 8).fill(type == t ? t.tint.opacity(0.14) : Color.primary.opacity(0.03)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !parents.isEmpty {
                Picker("Part of", selection: $parentID) {
                    Text("Nothing").tag("")
                    ForEach(parents) { p in Text(p.title).tag(p.id) }
                }
                .frame(maxWidth: 360)
            }
            Toggle("Let AI fill it in (\(model.capitalized))", isOn: $fill)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear { parentID = parent ?? "" }
    }

    func create() {
        let (it, isURL) = store.createFromInput(input, type: type, parent: parentID.isEmpty ? nil : parentID)
        onCreate(it.id)
        if fill, let qa = type.quickActions.first {
            var req = qa.prompt
            if isURL { req += " Also set a short descriptive title from the source." }
            ai.start(itemID: it.id, request: req, store: store, model: model, includeSource: true)
        }
        dismiss()
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(AIHub.self) private var ai
    @AppStorage("model") private var model = "haiku"
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("reposBase") private var reposBase = ""
    @AppStorage("branchPrefix") private var branchPrefix = ""
    @AppStorage("editorApp") private var editorApp = ""
    @AppStorage("worktreeHelper") private var worktreeHelper = ""
    @AppStorage("captureHotkey") private var captureHotkey = HotKey.choices[0].label
    @AppStorage("todayAI") private var todayAI = true
    @Environment(AppState.self) private var app
    @State private var checking = false
    @State private var hotkeyStatus = HotKey.status
    @State private var backupMode: BackupMode?
    @State private var backupNote: String?

    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    var body: some View {
        Form {
            Section("Data") {
                LabeledContent("Folder") {
                    Text(store.root.path).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2)
                }
                HStack {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.root]) }
                    Button("Change…") {
                        let p = NSOpenPanel()
                        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
                        p.prompt = "Use Folder"
                        if p.runModal() == .OK, let u = p.url { store.setRoot(u) }
                    }
                }
                HStack {
                    Button("Back Up…") { backupMode = .backup }
                    Button("Restore…") {
                        let p = NSOpenPanel()
                        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowsMultipleSelection = false
                        p.prompt = "Restore"
                        if p.runModal() == .OK, let u = p.url { backupMode = .restore(u) }
                    }
                }
                Text(backupNote ?? "Back Up saves one encrypted, compressed file named with the date and time, e.g. \(Backup.fileName()).")
                    .font(.racha(.caption)).foregroundStyle(.secondary)
            }
            Section("Updates") {
                UpdateView()
            }
            Section("Ask AI") {
                Picker("Default model", selection: $model) {
                    ForEach(Claude.models, id: \.self) { Text($0.capitalized).tag($0) }
                }
                LabeledContent("Claude CLI") { toolStatus("claude") }
                LabeledContent("GitLab (glab)") { toolStatus("glab") }
                LabeledContent("Jira (acli)") { toolStatus("acli") }
                HStack {
                    Button(checking ? "Checking…" : "Check Claude") {
                        checking = true
                        Task { await ai.recheck(model: model); checking = false }
                    }
                    .disabled(checking)
                    if let ok = ai.preflightOK {
                        Label(ok ? "Ready: tool-free, no hooks, no MCP" : (ai.preflightError ?? "Failed"),
                              systemImage: ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(ok ? Status.done.color : Status.blocked.color)
                            .font(.racha(.caption))
                    }
                }
                Text("Claude runs with no tools. Focal fetches linked MRs (glab) and Jira tickets (acli) itself, read-only, and applies Claude's update to the item file. Undo is always available.")
                    .font(.racha(.caption)).foregroundStyle(.secondary)
            }
            Section {
                PersonalContextEditor()
            } header: {
                Text("Personal context")
            } footer: {
                Text("Sent with every Ask AI: your team, systems, acronyms. Stored in data/context.md.").font(.racha(.caption)).foregroundStyle(.secondary)
            }
            Section("Daily flow") {
                Toggle("AI picks today's 3 actions each morning", isOn: $todayAI)
                Picker("Quick capture shortcut", selection: $captureHotkey) {
                    ForEach(HotKey.choices, id: \.label) { Text($0.label).tag($0.label) }
                    Text("Off").tag("Off")
                }
                .onChange(of: captureHotkey) { _, _ in
                    HotKey.install { CapturePanel.toggle() }
                    hotkeyStatus = HotKey.status
                }
                LabeledContent("Shortcut in use") { Text(hotkeyStatus).font(.racha(.caption)) }
                HStack {
                    Button(app.sync.running ? "Refreshing…" : "Refresh Jira & GitLab status") { if let s = app.store { Task { await app.sync.refresh(s) } } }
                        .disabled(app.sync.running)
                    if let last = app.sync.file.last {
                        Text("Last: \(last.formatted(date: .omitted, time: .shortened))").font(.racha(.caption)).foregroundStyle(.secondary)
                    }
                }
                if let e = app.sync.lastError { Text(e).font(.racha(.caption)).foregroundStyle(Status.blocked.color) }
                Text("Status sync runs every 10 minutes, read-only: Jira status for open tickets, and pipeline, threads and comments for linked MRs. Results stay in data/sync.json; item files aren't touched.")
                    .font(.racha(.caption)).foregroundStyle(.secondary)
            }
            Section("MCP server") {
                let exe = Bundle.main.executablePath ?? "/Applications/Focal.app/Contents/MacOS/Focal"
                let cli = "claude mcp add --scope user focal -- \"\(exe)\" --mcp"
                let json = "{\"mcpServers\": {\"focal\": {\"command\": \"\(exe)\", \"args\": [\"--mcp\"]}}}"
                Text(cli).font(.caption.monospaced()).textSelection(.enabled).lineLimit(3)
                HStack {
                    Button("Copy Claude Code command") { copy(cli) }
                    Button("Copy JSON config") { copy(json) }
                }
                Text("Lets other AI apps (Claude Code, Claude Desktop, Cursor, Zed…) list, read and update your items: today's plan, add or check actions, set status, edit a section, create items. It can't delete items or run Ask AI. Changes go through the same backed-up write path and show up here right away.")
                    .font(.racha(.caption)).foregroundStyle(.secondary)
            }
            Section("Code") {
                TextField("Repos folder", text: $reposBase, prompt: Text(Code.defaultBase))
                TextField("Branch prefix (initials)", text: $branchPrefix)
                TextField("Editor app", text: $editorApp, prompt: Text("Zed"))
                TextField("Worktree helper (optional)", text: $worktreeHelper, prompt: Text("Script run as: <script> checkout-remote|create-local <repo> <branch>"))
                Text("Worktrees live at <repos folder>/<repo>/<branch>. Creating one runs the helper (checkout-remote for an MR branch, create-local otherwise), or plain git if the helper doesn't know the repo.")
                    .font(.racha(.caption)).foregroundStyle(.secondary)
            }
            Section("Appearance") {
                Picker("Theme", selection: $appearance) {
                    Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 820)
        .sheet(item: $backupMode) { m in BackupSheet(mode: m) { backupNote = $0 } }
    }

    @ViewBuilder func toolStatus(_ name: String) -> some View {
        if let p = Tools.shared.exe(name) {
            Text(p).font(.caption.monospaced()).foregroundStyle(.secondary)
        } else {
            Text("Not found").font(.racha(.caption)).foregroundStyle(Status.blocked.color)
        }
    }
}

// MARK: - Context sources row

struct SourcesRow: View {
    @Environment(Store.self) private var store
    let id: String
    @State private var askURL = false
    @State private var urlText = ""

    var body: some View {
        let item = store.item(id)
        let list = item.map(SourceRef.list) ?? []
        PropertyRow(icon: "books.vertical", label: "Context") {
          FlowLayout(spacing: 6) {
            ForEach(list, id: \.self) { raw in
                let s = SourceRef.parse(raw)
                HStack(spacing: 4) {
                    Image(systemName: s.symbol).font(.system(size: 10))
                    Text(label(s)).lineLimit(1)
                    Button { set(list.filter { $0 != raw }) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                        .buttonStyle(.plain).foregroundStyle(Theme.text3)
                }
                .foregroundStyle(Theme.text)
                .notionTag()
                .help(raw)
            }
            Menu {
                Button("Local file…") {
                    let p = NSOpenPanel()
                    p.allowsMultipleSelection = true
                    if p.runModal() == .OK { set(list + p.urls.map(\.path)) }
                }
                Button("GitLab file URL…") { urlText = ""; askURL = true }
                Menu("Another item") {
                    ForEach(store.items.filter { $0.id != id }) { o in
                        Button(o.title) { set(list + [o.id]) }
                    }
                }
            } label: {
                Text(list.isEmpty ? "Add context" : "Add").font(.racha(12)).foregroundStyle(Theme.text3)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
          }
        }
        .help("Context sent to AI with every ask on this item")
        .alert("GitLab file URL", isPresented: $askURL) {
            TextField("https://gitlab…/group/repo/-/blob/master/path/file.sql", text: $urlText)
            Button("Add") {
                let u = urlText.trimmingCharacters(in: .whitespaces)
                if case .gitlabFile = SourceRef.parse(u) { set(list + [u]) } else { NSSound.beep() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Focal reads it with `glab api` (GET only) when you ask AI.") }
    }

    func label(_ s: SourceRef) -> String {
        if case .item(let i) = s { return store.item(i)?.title ?? i }
        return s.short
    }

    func set(_ l: [String]) {
        var seen = Set<String>()
        let uniq = l.filter { seen.insert($0).inserted }
        store.mutate(id) { $0["sources"] = uniq.isEmpty ? nil : uniq.joined(separator: ", ") }
    }
}

struct PersonalContextEditor: View {
    @Environment(Store.self) private var store
    @State private var text = ""
    @State private var saved = true
    var url: URL { store.root.appendingPathComponent("context.md") }
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextEditor(text: $text)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 110)
                .onChange(of: text) { _, _ in saved = false }
            Button(saved ? "Saved" : "Save") {
                try? text.write(to: url, atomically: true, encoding: .utf8); saved = true
            }
            .disabled(saved)
        }
        .onAppear { text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""; saved = true }
    }
}

// MARK: - Code row: linked MRs + worktree

struct CodeRow: View {
    @Environment(Store.self) private var store
    let id: String
    @State private var finding = false
    @State private var askMR = false
    @State private var mrText = ""
    @State private var worktree: Code.Worktree?
    @State private var checked = false
    @State private var showCreate = false

    var item: Item? { store.item(id) }

    var body: some View {
        let mrs = item.map(Code.mrURLs) ?? []
        VStack(alignment: .leading, spacing: 1) {
            if item?.type != .mr {
                PropertyRow(icon: "arrow.triangle.pull", label: "Merge requests") {
                  FlowLayout(spacing: 6) {
                    ForEach(mrs, id: \.self) { u in
                        let ref = Code.mrRef(u)
                        Menu {
                            Button("Open in GitLab") { if let url = URL(string: u) { NSWorkspace.shared.open(url) } }
                            Button("Add as MR item") {
                                _ = store.create(type: .mr, title: "MR !\(ref?.iid ?? "")", url: u, parent: item?.parent)
                            }
                            Divider()
                            Button("Unlink", role: .destructive) { setMRs(mrs.filter { $0 != u }) }
                        } label: {
                            Text("!\(ref?.iid ?? "?")").font(.racha(12)).foregroundStyle(Theme.text)
                        } primaryAction: {
                            if let url = URL(string: u) { NSWorkspace.shared.open(url) }
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .notionTag(tint: ItemType.mr.tint)
                        .help(u)
                    }
                    if finding {
                        ProgressView().controlSize(.mini)
                    } else {
                        Menu {
                            Button("Find MRs for \(item.flatMap(Code.ticketKey) ?? "ticket")") { Task { await findMRs(force: true) } }
                            Button("Link MR URL…") { mrText = ""; askMR = true }
                        } label: { Text(mrs.isEmpty ? "Link MR" : "More").font(.racha(12)).foregroundStyle(Theme.text3) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    }
                  }
                }
            }
            PropertyRow(icon: "folder", label: "Worktree") {
                FlowLayout(spacing: 8) { worktreeControl }   // button drops to the next line when narrow
            }
        }
        .task(id: id) { await refresh() }
        .alert("Merge request URL", isPresented: $askMR) {
            TextField("https://gitlab…/-/merge_requests/123", text: $mrText)
            Button("Link") {
                let u = mrText.trimmingCharacters(in: .whitespaces)
                if Code.mrRef(u) != nil { setMRs(mrs + [u]); Task { await refreshBranch(); await detect() } } else { NSSound.beep() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showCreate) {
            if let item { WorktreeSheet(item: item) { wt in worktree = wt } }
        }
    }

    @ViewBuilder var worktreeControl: some View {
        if let wt = worktree {
            Menu {
                Button("Open in \(Code.editor)") { Code.open(wt.path) }
                Button("Open in Terminal") { Code.openTerminal(wt.path) }
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: wt.path)]) }
                Button("Copy path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(wt.path, forType: .string) }
            } label: {
                Text(wt.branch).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: 180)   // FlowLayout sizes children at their ideal width; cap long branch names
            } primaryAction: { Code.open(wt.path) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .notionTag()
            .help("\(wt.path)")
            Button { Code.open(wt.path) } label: {
                Label("Open in \(Code.editor)", systemImage: "arrow.up.forward.app").lineLimit(1).fixedSize()
            }
            .buttonStyle(QuietButtonStyle())
            .help("Open this worktree in \(Code.editor)")
        } else if checked {
            Button { showCreate = true } label: { Text("Create worktree").font(.racha(12)).foregroundStyle(Theme.text3) }
                .buttonStyle(.plain)
        } else {
            ProgressView().controlSize(.mini)
        }
    }

    func setMRs(_ l: [String]) {
        var seen = Set<String>()
        let u = l.filter { seen.insert($0).inserted }
        store.mutate(id) { $0["mrs"] = u.isEmpty ? nil : u.joined(separator: ", ") }
    }

    func refresh() async {
        guard let item else { return }
        await detect()
        if item.type != .mr && item["mrs"] == nil { await findMRs(force: false) }
        if store.item(id)?["branch"] == nil { await refreshBranch() }
        if worktree == nil { await detect() }
    }

    func findMRs(force: Bool) async {
        guard let item, let key = Code.ticketKey(item) else { if force { NSSound.beep() }; return }
        finding = true
        let found = await Code.findMRs(key: key, repo: Code.repoFor(item))
        finding = false
        let existing = Code.mrURLs(item)
        setMRs(existing + found.map(\.url))
        if store.item(id)?["branch"] == nil, let b = found.first?.branch, !b.isEmpty {
            store.mutate(id) { $0["branch"] = b }
        }
    }

    func refreshBranch() async {
        guard let item, let u = Code.mrURLs(item).first, let b = await Code.mrSourceBranch(u) else { return }
        store.mutate(id) { $0["branch"] = b }
    }

    func detect() async {
        guard let item else { checked = true; return }
        if let repo = Code.repoFor(item) {
            if item["repo"] == nil { store.mutate(id) { $0["repo"] = repo } }
            worktree = await Code.findWorktree(store.item(id) ?? item, repo: repo)
        } else if let hit = await Code.findWorktreeAnywhere(item) {
            store.mutate(id) { $0["repo"] = hit.repo }
            worktree = hit.wt
        } else { worktree = nil }
        checked = true
    }
}

struct WorktreeSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let item: Item
    var onDone: (Code.Worktree) -> Void
    @State private var repo = ""
    @State private var branch = ""
    @State private var running = false
    @State private var log = ""
    @State private var failed = false

    var fromMR: Bool { item["branch"] != nil && !Code.mrURLs(item).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create worktree").font(.racha(.title2, .semibold))
            Picker("Repository", selection: $repo) {
                ForEach(Code.repos(), id: \.self) { Text($0).tag($0) }
            }
            .frame(maxWidth: 380)
            VStack(alignment: .leading, spacing: 4) {
                TextField("Branch", text: $branch).font(.system(size: 13, design: .monospaced)).textFieldStyle(.roundedBorder)
                Text(fromMR ? "Checks out the MR's existing branch." : "New branch from the repo's default branch (reuses it if it already exists). \(branch.count)/50 chars.")
                    .font(.racha(.caption)).foregroundStyle(branch.count > 50 ? Status.blocked.color : .secondary)
                Text("\(Code.container(repo))/\(branch)").font(.caption.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
            if !log.isEmpty {
                ScrollView { Text(log).font(.system(size: 11, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }
                    .frame(height: 130).padding(8)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
            HStack {
                if running { ProgressView().controlSize(.small); Text("Working…").font(.racha(.callout)).foregroundStyle(.secondary) }
                Spacer()
                Button(failed ? "Close" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
                Button("Create & open in \(Code.editor)") { Task { await create() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(running || repo.isEmpty || branch.isEmpty || branch.contains("/") || branch.contains(" "))
            }
        }
        .padding(24).frame(width: 560)
        .onAppear {
            repo = Code.repoFor(item) ?? Code.repos().first ?? ""
            branch = Code.suggestedBranch(item)
        }
    }

    func create() async {
        running = true; failed = false; log = ""
        let r = await Code.create(repo: repo, branch: branch, remote: fromMR)
        running = false
        log = r.log
        if r.ok, let p = r.path {
            store.mutate(item.id) { $0["repo"] = repo; $0["branch"] = branch }
            onDone(Code.Worktree(path: p, branch: branch))
            dismiss()
        } else { failed = true }
    }
}


/// Wrapping row for tags.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > w { x = 0; y += row + spacing; row = 0 }
            x += sz.width + spacing; row = max(row, sz.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxX, w), height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; row = max(row, sz.height)
        }
    }
}

