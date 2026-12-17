import SwiftUI
import AppKit

/// Lightweight block renderer for the subset of Markdown Focal writes.
enum MDBlock: Identifiable {
    case heading(Int, Int, String)            // id, level, text
    case para(Int, String)
    case bullet(Int, Int, String)             // id, indent, text
    case number(Int, Int, String, String)     // id, indent, marker, text
    case check(Int, Int, Bool, String)        // line index, indent, checked, text
    case code(Int, String, String)            // id, lang, code
    case quote(Int, String)
    case table(Int, [[String]])
    case rule(Int)

    var id: Int {
        switch self {
        case .heading(let i, _, _), .para(let i, _), .bullet(let i, _, _), .number(let i, _, _, _),
             .check(let i, _, _, _), .code(let i, _, _), .quote(let i, _), .table(let i, _), .rule(let i): i
        }
    }

    static func parse(_ lines: [String], range: Range<Int>) -> [MDBlock] {
        var out: [MDBlock] = []
        var i = range.lowerBound
        var para: [String] = []
        var paraStart = 0
        func flush() {
            if !para.isEmpty { out.append(.para(paraStart, para.joined(separator: " "))); para = [] }
        }
        while i < range.upperBound {
            let raw = lines[i]
            let t = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.count
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix(3))
                let lang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                let start = i
                i += 1
                while i < range.upperBound && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i]); i += 1
                }
                out.append(.code(start, lang, code.joined(separator: "\n")))
                i += 1
                continue
            }
            if t.isEmpty { flush(); i += 1; continue }
            if let c = Item.checkbox(raw) { flush(); out.append(.check(i, c.indent, c.checked, c.text)); i += 1; continue }
            if t.hasPrefix("#") {
                flush()
                let level = t.prefix { $0 == "#" }.count
                out.append(.heading(i, level, t.dropFirst(level).trimmingCharacters(in: .whitespaces)))
                i += 1; continue
            }
            if t == "---" || t == "***" || t == "___" { flush(); out.append(.rule(i)); i += 1; continue }
            if t.hasPrefix("|") {
                flush()
                var rows: [[String]] = []
                let start = i
                while i < range.upperBound, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    let r = lines[i].trimmingCharacters(in: .whitespaces)
                    let cells = r.trimmingCharacters(in: CharacterSet(charactersIn: "|")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { rows.append(cells) }
                    i += 1
                }
                out.append(.table(start, rows)); continue
            }
            if t.hasPrefix("> ") { flush(); out.append(.quote(i, String(t.dropFirst(2)))); i += 1; continue }
            if t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix("+ ") {
                flush(); out.append(.bullet(i, indent, String(t.dropFirst(2)))); i += 1; continue
            }
            if let r = t.range(of: #"^\d+[.)]\s"#, options: .regularExpression) {
                flush(); out.append(.number(i, indent, String(t[r]).trimmingCharacters(in: .whitespaces), String(t[r.upperBound...]))); i += 1; continue
            }
            if para.isEmpty { paraStart = i }
            para.append(t)
            i += 1
        }
        flush()
        return out
    }
}

func inlineMD(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

struct MarkdownBlocksView: View {
    let blocks: [MDBlock]
    var onToggle: (Int) -> Void

    var body: some View {
        let ordered = Self.doneLast(blocks)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ordered) { b in
                block(b)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: ordered.map(\.id))   // ticked rows glide to the end
    }

    /// Display order only (the file keeps its order): in each run of checklist rows, open items
    /// first and completed ones last. A top-level row moves together with its indented sub-items.
    static func doneLast(_ blocks: [MDBlock]) -> [MDBlock] {
        var out: [MDBlock] = []
        var run: [[MDBlock]] = []   // groups: top-level check + its indented children
        func flush() {
            let open = run.filter { if case .check(_, _, let c, _) = $0[0] { return !c }; return true }
            let done = run.filter { if case .check(_, _, let c, _) = $0[0] { return c }; return false }
            out += (open + done).flatMap { $0 }
            run = []
        }
        for b in blocks {
            if case .check(_, let indent, _, _) = b {
                if indent > 0, !run.isEmpty { run[run.count - 1].append(b) } else { run.append([b]) }
            } else {
                flush(); out.append(b)
            }
        }
        flush()
        return out
    }

    @ViewBuilder
    private func block(_ b: MDBlock) -> some View {
        switch b {
        case .heading(_, let level, let text):
            Text(inlineMD(text))
                .font(.racha(level <= 3 ? 15 : 13, .bold))
                .foregroundStyle(Theme.text)
                .padding(.top, 6)
        case .para(_, let text):
            Text(inlineMD(text)).lineSpacing(4).foregroundStyle(Theme.text).textSelection(.enabled)
        case .bullet(_, let indent, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(Theme.text).frame(width: 4.5, height: 4.5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 4 }
                Text(inlineMD(text)).lineSpacing(3).textSelection(.enabled)
            }
            .padding(.leading, CGFloat(indent / 2) * 16 + 2)
        case .number(_, let indent, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).foregroundStyle(.secondary).monospacedDigit()
                Text(inlineMD(text)).lineSpacing(3).textSelection(.enabled)
            }
            .padding(.leading, CGFloat(indent / 2) * 16)
        case .check(let line, let indent, let checked, let text):
            CheckRow(checked: checked, text: text) { onToggle(line) }
                .padding(.leading, CGFloat(indent / 2) * 20)
        case .code(_, let lang, let code):
            CodeBlock(lang: lang, code: code)
        case .quote(_, let text):
            HStack(spacing: 10) {
                Rectangle().fill(Theme.text).frame(width: 2.5)
                Text(inlineMD(text)).foregroundStyle(Theme.text)
            }
        case .table(_, let rows):
            TableBlock(rows: rows)
        case .rule:
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.vertical, 6)
        }
    }
}

/// Notion-style square checkbox. Checked rows sit on green and the box pops.
struct CheckRow: View {
    let checked: Bool
    let text: String
    var bordered = true
    var action: () -> Void
    @State private var hover = false
    @State private var sweeping = false
    var filled: Bool { checked || sweeping }

    var body: some View {
        let checked = filled
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Button {
                if self.checked { action(); return }
                guard !sweeping else { return }
                sweeping = true   // check pops and the green fill sweeps, then the change is saved
                DispatchQueue.main.asyncAfter(deadline: .now() + Theme.sweepDelay) { action(); sweeping = false }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 3.5)
                        .fill(checked ? AnyShapeStyle(Status.done.color) : AnyShapeStyle(hover ? Theme.hover : Color.clear))
                    RoundedRectangle(cornerRadius: 3.5)
                        .stroke(checked ? Color.clear : (hover ? Theme.text2 : Theme.text3), lineWidth: 1.3)
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                        .opacity(checked ? 1 : 0)
                        .symbolEffect(.bounce, value: checked)
                }
                .frame(width: 15, height: 15)
                .scaleEffect(checked ? 1 : (hover ? 1.08 : 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
            Text(inlineMD(text))
                .strikethrough(checked, color: Theme.text3)
                .foregroundStyle(checked ? Theme.text2 : Theme.text)
                .lineSpacing(3)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, bordered ? 9 : 6).padding(.vertical, bordered ? 6 : 3)
        .doneSweep(checked)
        .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(hover && !checked ? Theme.hover : Color.clear))
        .lightBorder(Theme.R.m, bordered ? (checked ? Theme.doneEdge : Theme.border) : .clear)
        .padding(.horizontal, bordered ? 0 : -6)
        .onHover { hover = $0 }
        .animation(Theme.pop, value: checked)
        .animation(Theme.hoverAnim, value: hover)
    }
}

struct CodeBlock: View {
    let lang: String
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(lang.isEmpty ? "code" : lang).font(.racha(.caption2, .medium)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").font(.racha(.caption2))
                }
                .buttonStyle(.borderless)
            }
            .padding(.horizontal, 12).padding(.top, 7).padding(.bottom, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(Highlight.attributed(code, lang: lang))
                    .font(.system(size: 12, design: .monospaced))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.bottom, 10).padding(.top, 2)
            }
        }
        .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.callout))
        .lightBorder()
    }
}

struct TableBlock: View {
    let rows: [[String]]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { n, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            Text(inlineMD(cell)).font(n == 0 ? .racha(.callout, .semibold) : .racha(.callout))
                                .frame(maxWidth: 260, alignment: .leading)
                        }
                    }
                    if n == 0 { Rectangle().fill(Theme.border).frame(height: Theme.borderWidth).gridCellColumns(row.count) }
                }
            }
            .padding(10)
        }
        .background(RoundedRectangle(cornerRadius: Theme.R.m).fill(Theme.fill))
        .lightBorder()
    }
}


// MARK: - Lightweight syntax colors (SQL first; generic fallback for other languages)

enum Highlight {
    static let keyword = Theme.dyn(Theme.rgb(0x8E3FB8), Theme.rgb(0xC792EA))
    static let string = Theme.dyn(Theme.rgb(0x2F7D32), Theme.rgb(0x98C379))
    static let number = Theme.dyn(Theme.rgb(0xB35C00), Theme.rgb(0xD19A66))
    static let comment = Theme.dyn(Theme.rgb(0x8A8A85), Theme.rgb(0x7F848E))
    static let function = Theme.dyn(Theme.rgb(0x1F62C9), Theme.rgb(0x61AFEF))
    static let placeholder = Theme.dyn(Theme.rgb(0xA4580B), Theme.rgb(0xE5C07B))

    static let sqlKeywords: Set<String> = Set("""
    select from where and or not in is null as on join inner left right full outer cross group by order having limit offset \
    union all distinct case when then else end with insert into values update set delete create table view replace drop alter \
    between like ilike exists asc desc over partition rows range qualify interval true false cast coalesce nullif \
    date timestamp varchar int integer bigint numeric decimal boolean any some using natural lateral returning
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    static let codeKeywords: Set<String> = Set("""
    def return if elif else for while in import from as class try except finally raise with lambda yield pass break continue \
    let var func struct enum guard switch case default true false nil null none self async await const function new this \
    public private static export package type interface fn mut match use pub impl
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    private static let token = try! NSRegularExpression(pattern:
        #"(/\*[\s\S]*?\*/)|(--[^\n]*)|(#[^\n]*|//[^\n]*)|('(?:[^'\\]|\\.|'')*'|"(?:[^"\\]|\\.)*")|(<[A-Za-z_][\w .\-]*>)|(\b\d+(?:\.\d+)?\b)|([A-Za-z_][A-Za-z0-9_]*)"#)

    static func attributed(_ code: String, lang: String) -> AttributedString {
        var out = AttributedString(code)
        out.foregroundColor = Theme.text
        let l = lang.lowercased()
        let isSQL = l.isEmpty || ["sql", "postgres", "postgresql", "redshift", "mysql", "sqlite", "bigquery", "snowflake"].contains(l)
        let hashComments = ["python", "py", "sh", "bash", "zsh", "yaml", "yml", "ruby", "rb", "toml"].contains(l)
        let keywords = isSQL ? sqlKeywords : codeKeywords
        let ns = code as NSString
        for m in token.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
            var color: Color?
            if m.range(at: 1).location != NSNotFound { color = comment }
            else if m.range(at: 2).location != NSNotFound { color = isSQL || l == "lua" || l == "haskell" ? comment : nil }
            else if m.range(at: 3).location != NSNotFound {
                let t = ns.substring(with: m.range(at: 3))
                color = (t.hasPrefix("#") ? hashComments : !isSQL) ? comment : nil
            }
            else if m.range(at: 4).location != NSNotFound { color = string }
            else if m.range(at: 5).location != NSNotFound { color = placeholder }
            else if m.range(at: 6).location != NSNotFound { color = number }
            else if m.range(at: 7).location != NSNotFound {
                let w = ns.substring(with: m.range(at: 7))
                if keywords.contains(isSQL ? w.lowercased() : w) { color = keyword }
                else {
                    let end = m.range.location + m.range.length
                    var i = end
                    while i < ns.length, ns.character(at: i) == 32 { i += 1 }
                    if i < ns.length, ns.character(at: i) == 40 { color = function }  // "("
                }
            }
            guard let color, let r = Range(m.range, in: code), let ar = Range(r, in: out) else { continue }
            out[ar].foregroundColor = color
        }
        return out
    }
}
