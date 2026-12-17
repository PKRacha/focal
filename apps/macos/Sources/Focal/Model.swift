import Foundation
import SwiftUI
import AppKit

// MARK: - Item types

struct QuickAction: Identifiable {
    var id: String { title }
    let title: String
    let symbol: String
    let prompt: String
}

enum ItemType: String, CaseIterable, Identifiable {
    case project, epic, ticket, mr, topic, checklist, doc
    var id: String { rawValue }

    var label: String {
        switch self {
        case .project: "Project"
        case .epic: "Epic"
        case .ticket: "Ticket"
        case .mr: "Merge request"
        case .topic: "Topic"
        case .checklist: "Checklist"
        case .doc: "Doc"
        }
    }

    var plural: String {
        switch self {
        case .project: "Projects"
        case .epic: "Epics"
        case .ticket: "Tickets"
        case .mr: "Merge requests"
        case .topic: "Learning"
        case .checklist: "Checklists"
        case .doc: "Docs"
        }
    }

    var symbol: String {
        switch self {
        case .project: "square.stack.3d.up"
        case .epic: "flag"
        case .ticket: "ticket"
        case .mr: "arrow.triangle.pull"
        case .topic: "lightbulb"
        case .checklist: "checklist"
        case .doc: "doc.text"
        }
    }

    var tint: Color {
        switch self {
        case .project: Color(red: 0.25, green: 0.48, blue: 0.96)
        case .epic: Color(red: 0.58, green: 0.36, blue: 0.92)
        case .ticket: Color(red: 0.95, green: 0.55, blue: 0.18)
        case .mr: Color(red: 0.12, green: 0.66, blue: 0.62)
        case .topic: Color(red: 0.92, green: 0.70, blue: 0.10)
        case .checklist: Color(red: 0.24, green: 0.70, blue: 0.36)
        case .doc: Color(red: 0.50, green: 0.53, blue: 0.60)
        }
    }

    /// Default sections created for a new item.
    var sections: [String] {
        switch self {
        case .project: ["Goal", "Milestones", "Next actions", "Notes"]
        case .epic: ["Goal", "Scope", "Next actions", "Notes"]
        case .ticket: ["Summary", "Acceptance criteria", "Next actions", "Notes"]
        case .mr: ["Summary", "What changed", "Review checklist", "Risks & questions"]
        case .topic: ["Overview", "Key concepts", "How to", "Check yourself", "Resources"]
        case .checklist: ["Items"]
        case .doc: ["Notes"]
        }
    }

    /// The section whose unchecked boxes drive "Next up".
    var actionSection: String {
        switch self {
        case .project, .epic, .ticket: "Next actions"
        case .mr: "Review checklist"
        case .topic: "Check yourself"
        case .checklist: "Items"
        case .doc: "Next actions"
        }
    }

    var quickActions: [QuickAction] {
        switch self {
        case .ticket: [
            QA("Plan it", "wand.and.stars", "Read the ticket context. Fill Summary in plain language (what and why, 2-4 bullets), Acceptance criteria as checkable outcomes, and Next actions as small concrete steps (each under ~1 hour) in execution order. Set status to doing if work has started."),
            QA("What's next?", "arrow.forward.circle", "Look at the progress so far and tell me the single next step. Make sure it is the first unchecked item in Next actions; split it if it is too big to start in 5 minutes."),
            QA("Status update", "text.bubble", "Write a short Slack-ready status update in a section '## Status update' with Done / Next / Blockers bullets, based on the checked and unchecked actions."),
        ]
        case .mr: [
            QA("Summarize", "text.alignleft", "Fill Summary (what and why in plain language) and What changed (grouped by file or area, one bullet each) from the MR description and diff."),
            QA("Review", "checkmark.seal", "Review the diff like a careful senior engineer. Fill Review checklist with concrete things to verify, each naming the file or function, and Risks & questions with real concerns only. Note unresolved comment threads."),
            QA("Walk me through", "figure.walk", "Explain the change for someone new to this code in a section '## Walkthrough': the flow, the key functions, and why each change was needed."),
        ]
        case .epic: [
            QA("Plan epic", "wand.and.stars", "Fill Goal, Scope (in / out), and Next actions as the ordered tickets or steps needed to finish the epic."),
            QA("Progress", "chart.bar", "Summarize progress of this epic and its child items in a '## Progress' section, and list the next 3 actions."),
        ]
        case .project: [
            QA("Plan it", "wand.and.stars", "Fill Goal (one sentence + success criteria), Milestones, and Next actions as small concrete steps in order."),
            QA("What's next?", "arrow.forward.circle", "Tell me the single most important next step and make it the first unchecked item in Next actions."),
        ]
        case .topic: [
            QA("Teach me", "graduationcap", "Teach this topic. Overview in plain language (3-5 bullets), Key concepts with one-line definitions, How to with numbered steps and examples (SQL in ```sql fenced blocks when relevant), Check yourself as 4-6 '- [ ]' self-quiz questions, and Resources."),
            QA("Quiz me", "questionmark.circle", "Add 5 new self-quiz questions to Check yourself as '- [ ]' items, harder than the existing ones, each followed by a nested bullet '  - Answer: ...'."),
            QA("Go deeper", "arrow.down.right.circle", "Add a '## Deeper' section covering edge cases, common mistakes and gotchas for this topic."),
        ]
        case .checklist: [
            QA("Fill gaps", "plus.circle", "Add any missing items to Items as '- [ ]' lines. Keep existing items and their checked state."),
            QA("Prioritize", "arrow.up.arrow.down", "Reorder Items by priority (most important first). Keep checked state."),
        ]
        case .doc: [
            QA("Tidy up", "sparkles", "Improve clarity and structure. Keep every fact. Use short sections and bullets."),
            QA("TL;DR", "text.badge.star", "Add a '## TL;DR' section at the top with 3 bullets."),
            QA("Extract actions", "checklist", "Extract action items into '## Next actions' as '- [ ]' lines."),
        ]
        }
    }

    static func detect(_ input: String) -> ItemType? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = s.lowercased()
        if l.contains("/merge_requests/") || l.contains("/pull/") { return .mr }
        if LinkRef.jiraKey(in: s) != nil && (l.hasPrefix("http") || s.range(of: #"^[A-Z][A-Z0-9]+-\d+$"#, options: .regularExpression) != nil) { return .ticket }
        if l.hasPrefix("http") { return .doc }
        let q = ["what ", "how ", "why ", "when ", "learn ", "understand ", "explain "]
        if s.hasSuffix("?") || q.contains(where: { l.hasPrefix($0) }) { return .topic }
        return nil
    }
}

private func QA(_ t: String, _ s: String, _ p: String) -> QuickAction { QuickAction(title: t, symbol: s, prompt: p) }

enum Status: String, CaseIterable, Identifiable {
    case todo, doing, blocked, done
    var id: String { rawValue }
    var label: String {
        switch self {
        case .todo: "To do"
        case .doing: "In progress"
        case .blocked: "Blocked"
        case .done: "Done"
        }
    }
    var color: Color {
        switch self {
        case .todo: .secondary
        case .doing: Theme.accent
        case .blocked: Color(red: 0.92, green: 0.30, blue: 0.30)
        case .done: Color(red: 0.24, green: 0.70, blue: 0.36)
        }
    }
    var symbol: String {
        switch self {
        case .todo: "circle"
        case .doing: "circle.lefthalf.filled"
        case .blocked: "exclamationmark.circle"
        case .done: "checkmark.circle.fill"
        }
    }
}

// MARK: - Item (one Markdown file)

struct FMPair: Equatable {
    var key: String
    var value: String
}

struct Item: Identifiable, Equatable {
    var front: [FMPair]
    var body: String

    var id: String { self["id"] ?? "" }
    var type: ItemType { ItemType(rawValue: self["type"] ?? "") ?? .doc }
    var title: String { self["title"].flatMap { $0.isEmpty ? nil : $0 } ?? "Untitled" }
    var status: Status { Status(rawValue: self["status"] ?? "") ?? .todo }
    var url: String? { self["url"].flatMap { $0.isEmpty ? nil : $0 } }
    var parent: String? { self["parent"].flatMap { $0.isEmpty ? nil : $0 } }
    var updated: String { self["updated"] ?? self["created"] ?? "" }

    subscript(key: String) -> String? {
        get { front.first { $0.key == key }?.value }
        set {
            if let i = front.firstIndex(where: { $0.key == key }) {
                if let v = newValue { front[i].value = v } else { front.remove(at: i) }
            } else if let v = newValue {
                front.append(FMPair(key: key, value: v))
            }
        }
    }

    // Frontmatter grammar v1: `---` line, `key: value` lines (single line), `---` line.
    static func parse(_ raw: String) -> Item? {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        lines.removeFirst()
        guard let end = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return nil }
        var front: [FMPair] = []
        for line in lines[..<end] {
            guard let c = line.firstIndex(of: ":") else { continue }
            let k = line[..<c].trimmingCharacters(in: .whitespaces)
            var v = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
            if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") { v = String(v.dropFirst().dropLast()) }
            if !k.isEmpty { front.append(FMPair(key: k, value: v)) }
        }
        var bodyLines = Array(lines[(end + 1)...])
        while bodyLines.first?.trimmingCharacters(in: .whitespaces) == "" { bodyLines.removeFirst() }
        let item = Item(front: front, body: bodyLines.joined(separator: "\n"))
        guard item["id"].map({ !$0.isEmpty }) == true, item["type"] != nil else { return nil }
        return item
    }

    func serialized() -> String {
        var out = "---\n"
        for p in front {
            let v = p.value.replacingOccurrences(of: "\n", with: " ")
            out += "\(p.key): \(v)\n"
        }
        out += "---\n\n"
        var b = body
        while b.hasSuffix("\n\n") { b.removeLast() }
        out += b
        if !out.hasSuffix("\n") { out += "\n" }
        return out
    }

    static func new(type: ItemType, title: String, url: String?, parent: String?, id: String) -> Item {
        let now = ISO8601DateFormatter().string(from: Date())
        var front = [
            FMPair(key: "focal", value: "1"),
            FMPair(key: "id", value: id),
            FMPair(key: "type", value: type.rawValue),
            FMPair(key: "title", value: title),
            FMPair(key: "status", value: "todo"),
        ]
        if let url, !url.isEmpty { front.append(FMPair(key: "url", value: url)) }
        if let parent, !parent.isEmpty { front.append(FMPair(key: "parent", value: parent)) }
        front.append(FMPair(key: "created", value: now))
        front.append(FMPair(key: "updated", value: now))
        let body = type.sections.map { "## \($0)\n" }.joined(separator: "\n")
        return Item(front: front, body: body)
    }

    // MARK: Markdown structure

    var lines: [String] { body.components(separatedBy: "\n") }

    /// Which body lines are inside fenced code blocks (including fence markers).
    static func fenceMask(_ lines: [String]) -> [Bool] {
        var mask = [Bool](repeating: false, count: lines.count)
        var fence: String? = nil
        for (i, l) in lines.enumerated() {
            let t = l.trimmingCharacters(in: .whitespaces)
            if let f = fence {
                mask[i] = true
                if t.hasPrefix(f) { fence = nil }
            } else if t.hasPrefix("```") || t.hasPrefix("~~~") {
                fence = String(t.prefix(3))
                mask[i] = true
            }
        }
        return mask
    }

    struct Section: Identifiable {
        var id: Int { heading }
        let title: String
        let heading: Int // line index of "## " heading, -1 for preamble
        let content: Range<Int>
    }

    var sections: [Section] {
        let ls = lines
        let mask = Item.fenceMask(ls)
        var heads: [(Int, String)] = []
        for (i, l) in ls.enumerated() where !mask[i] && l.hasPrefix("## ") {
            heads.append((i, String(l.dropFirst(3)).trimmingCharacters(in: .whitespaces)))
        }
        var out: [Section] = []
        let firstHead = heads.first?.0 ?? ls.count
        let pre = 0..<firstHead
        if ls[pre].contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            out.append(Section(title: "", heading: -1, content: pre))
        }
        for (n, h) in heads.enumerated() {
            let end = n + 1 < heads.count ? heads[n + 1].0 : ls.count
            out.append(Section(title: h.1, heading: h.0, content: (h.0 + 1)..<end))
        }
        return out
    }

    static let checkRegex = try! NSRegularExpression(pattern: #"^(\s*)(?:[-*+]|\d+[.)])\s+\[( |x|X)\]\s?(.*)$"#)

    static func checkbox(_ line: String) -> (indent: Int, checked: Bool, text: String)? {
        let ns = line as NSString
        guard let m = checkRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let indent = ns.substring(with: m.range(at: 1)).count
        let mark = ns.substring(with: m.range(at: 2))
        let text = ns.substring(with: m.range(at: 3))
        return (indent, mark != " ", text)
    }

    struct Progress { var done: Int; var total: Int
        var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
    }

    var progress: Progress {
        let ls = lines
        let mask = Item.fenceMask(ls)
        var p = Progress(done: 0, total: 0)
        for (i, l) in ls.enumerated() where !mask[i] {
            if let c = Item.checkbox(l) { p.total += 1; if c.checked { p.done += 1 } }
        }
        return p
    }

    /// First unchecked box in the type's action section, else first anywhere.
    var nextUp: (line: Int, text: String)? {
        let ls = lines
        let mask = Item.fenceMask(ls)
        let secs = sections
        let action = type.actionSection.lowercased()
        func firstOpen(in r: Range<Int>) -> (Int, String)? {
            for i in r where !mask[i] {
                if let c = Item.checkbox(ls[i]), !c.checked { return (i, c.text) }
            }
            return nil
        }
        if let s = secs.first(where: { $0.title.lowercased() == action }), let f = firstOpen(in: s.content) { return f }
        return firstOpen(in: 0..<ls.count)
    }

    var openActionCount: Int {
        let ls = lines
        let mask = Item.fenceMask(ls)
        return ls.enumerated().filter { !mask[$0.offset] && (Item.checkbox($0.element).map { !$0.checked } ?? false) }.count
    }

    mutating func toggle(line: Int) {
        var ls = lines
        guard line >= 0, line < ls.count, let c = Item.checkbox(ls[line]) else { return }
        let l = ls[line]
        if let r = l.range(of: c.checked ? #"\[[xX]\]"# : #"\[ \]"#, options: .regularExpression) {
            ls[line] = l.replacingCharacters(in: r, with: c.checked ? "[ ]" : "[x]")
        }
        body = ls.joined(separator: "\n")
    }

    mutating func replaceSection(_ s: Section, with text: String) {
        var ls = lines
        var new = text.components(separatedBy: "\n")
        while new.last?.trimmingCharacters(in: .whitespaces) == "" { new.removeLast() }
        if s.content.upperBound < ls.count { new.append("") }
        ls.replaceSubrange(s.content, with: new)
        body = ls.joined(separator: "\n")
    }

    mutating func appendAction(_ text: String, toSection title: String) {
        var ls = lines
        let line = "- [ ] \(text)"
        if let s = sections.first(where: { $0.title.lowercased() == title.lowercased() }) {
            // insert after last non-empty line of the section
            var at = s.content.lowerBound
            for i in s.content where !ls[i].trimmingCharacters(in: .whitespaces).isEmpty { at = i + 1 }
            ls.insert(line, at: at)
        } else {
            if ls.last?.isEmpty == false { ls.append("") }
            ls.append("## \(title)")
            ls.append(line)
        }
        body = ls.joined(separator: "\n")
    }

    func sectionText(_ s: Section) -> String {
        let ls = lines
        var t = Array(ls[s.content])
        while t.first?.trimmingCharacters(in: .whitespaces) == "" { t.removeFirst() }
        while t.last?.trimmingCharacters(in: .whitespaces) == "" { t.removeLast() }
        return t.joined(separator: "\n")
    }
}

extension View {
    /// Light rounded border used across cards, rows, tags and code.
    func lightBorder(_ radius: CGFloat = Theme.R.m, _ color: Color = Theme.border) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(color, lineWidth: Theme.borderWidth))
    }
}

enum Theme {
    static let accent = Color(red: 0.40, green: 0.36, blue: 0.96)

    /// Light/dark pair. Neutral, Notion-like surfaces; accent only for primary action and focus.
    static func dyn(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
    static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }

    static let page = dyn(rgb(0xFFFFFF), rgb(0x191919))
    static let sidebar = dyn(rgb(0xF7F7F5), rgb(0x202020))
    static let list = dyn(rgb(0xFBFBFA), rgb(0x1D1D1D))
    static let text = dyn(rgb(0x37352F), rgb(0xE6E6E4))
    static let text2 = dyn(rgb(0x787774), rgb(0x9B9B9B))
    static let text3 = dyn(rgb(0xA5A4A0), rgb(0x6B6B6B))
    static let hairline = dyn(rgb(0x37352F, 0.09), rgb(0xFFFFFF, 0.08))
    static let hover = dyn(rgb(0x37352F, 0.05), rgb(0xFFFFFF, 0.055))
    static let fill = dyn(rgb(0x37352F, 0.04), rgb(0xFFFFFF, 0.05))
    static let callout = dyn(rgb(0xF1F1EF), rgb(0x252525))
    /// Completed things sit on green.
    static let doneBG = dyn(rgb(0xE3F4E6), rgb(0x1C3324))
    static let doneEdge = dyn(rgb(0x2E9E4F, 0.25), rgb(0x3DBE63, 0.3))
    static let accentBG = dyn(rgb(0x665CF5, 0.08), rgb(0x8B82FF, 0.12))
    static let border = dyn(rgb(0x37352F, 0.12), rgb(0xFFFFFF, 0.10))
    static let borderWidth: CGFloat = 0.75
    static let hoverAnim = Animation.easeOut(duration: 0.12)
    static let pop = Animation.spring(response: 0.32, dampingFraction: 0.62)
    /// Page fold-open (iPhone Duo hinge) and the done fill sweep.
    static let unfold = Animation.spring(response: 0.55, dampingFraction: 0.84)
    static let sweep = Animation.easeInOut(duration: 0.36)
    static let sweepDelay = 0.38

    enum S { static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 20, xl: CGFloat = 32 }
    enum R { static let s: CGFloat = 4, m: CGFloat = 6, l: CGFloat = 10 }
}

extension String {
    var slug: String {
        let s = lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        var out = String(s)
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(out.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}


// MARK: - Motion

/// iPhone Duo-style fold: the page swings open from its leading edge, coming into focus.
struct FoldEffect: ViewModifier {
    var progress: Double   // 0 = folded, 1 = open
    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees((1 - progress) * -58), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.45)
            .scaleEffect(0.97 + 0.03 * progress, anchor: .leading)
            .blur(radius: (1 - progress) * 5)
            .opacity(0.2 + 0.8 * progress)
    }
}

extension View {
    /// Green "done" fill that sweeps in from the leading edge.
    func doneSweep(_ on: Bool, radius: CGFloat = Theme.R.m) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius).fill(Theme.doneBG)
                .mask(alignment: .leading) { Rectangle().scaleEffect(x: on ? 1 : 0.001, anchor: .leading) }
                .animation(Theme.sweep, value: on)
        )
    }
}
