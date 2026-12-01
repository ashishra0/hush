import Foundation

/// A tree to bring in (OPML import, later pasted text). Titles are cleaned by `TaskStore.importOutline`, not here.
public struct DraftNode: Equatable, Sendable {
    public init(title: String, note: String = "", done: Bool = false, children: [DraftNode] = []) {
        self.title = title; self.note = note; self.done = done; self.children = children
    }
    public var title: String
    public var note: String
    public var done: Bool
    public var children: [DraftNode]

    /// This node and all descendants.
    public var count: Int { 1 + children.reduce(0) { $0 + $1.count } }
    /// Nodes that arrive completed (a done parent completes its subtree).
    public func doneCount(inherited: Bool = false) -> Int {
        let d = inherited || done
        return (d ? 1 : 0) + children.reduce(0) { $0 + $1.doneCount(inherited: d) }
    }
}

/// OPML 2.0 outlines, including WorkFlowy's `_note` and `_complete` attributes.
public enum OPML {
    public static func parse(_ data: Data) throws -> [DraftNode] {
        let reader = Reader()
        let p = XMLParser(data: data)
        p.delegate = reader
        guard p.parse(), reader.sawOPML else { throw HushError.unreadableOutline }
        return reader.roots
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var roots: [DraftNode] = []
        var stack: [DraftNode] = []
        var sawOPML = false

        func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes a: [String: String] = [:]) {
            if name == "opml" { sawOPML = true }
            guard name == "outline" else { return }
            stack.append(DraftNode(title: a["text"] ?? a["title"] ?? "", note: a["_note"] ?? "",
                                   done: a["_complete"]?.lowercased() == "true"))
        }

        func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard name == "outline", var n = stack.popLast() else { return }
            // A blank row keeps its note as "Untitled"; a blank, note-less row just hands its children up.
            let kept: [DraftNode]
            if n.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if n.note.isEmpty { kept = n.children } else { n.title = "Untitled"; kept = [n] }
            } else { kept = [n] }
            if stack.isEmpty { roots += kept } else { stack[stack.count - 1].children += kept }
        }
    }
}

/// Pasted text → structure: indentation (tabs = 4 spaces) sets depth; `- * + •` and `1.` / `1)` markers are dropped;
/// `[ ]` / `[x]` checkboxes become open / done. Covers indented text, Markdown lists and WorkFlowy's plain-text copy.
public enum PlainOutline {
    public static func parse(_ text: String) -> [DraftNode] {
        var levels: [Int] = []   // indent widths of the open ancestors
        var flat: [(depth: Int, node: DraftNode)] = []
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if let r = line.range(of: #"^([-*+•]|\d+[.)])\s+"#, options: .regularExpression) { line.removeSubrange(r) }
            var done = false
            if let r = line.range(of: #"^\[[ xX]\]\s*"#, options: .regularExpression) {
                done = line[r].lowercased().contains("x")
                line.removeSubrange(r)
            }
            guard !line.isEmpty else { continue }
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            while let last = levels.last, last >= indent { levels.removeLast() }
            flat.append((levels.count, DraftNode(title: line, done: done)))
            levels.append(indent)
        }
        return tree(flat[...])
    }

    private static func tree(_ flat: ArraySlice<(depth: Int, node: DraftNode)>) -> [DraftNode] {
        var out: [DraftNode] = []
        var i = flat.startIndex
        while i < flat.endIndex {
            var j = i + 1
            while j < flat.endIndex, flat[j].depth > flat[i].depth { j += 1 }
            var n = flat[i].node
            n.children = tree(flat[(i + 1)..<j])
            out.append(n)
            i = j
        }
        return out
    }
}

/// Open outline → text, Markdown or OPML (copy and export).
public enum OutlineExport {
    /// Two spaces per level, no markers; notes are left out (they would paste back as rows).
    public static func text(_ nodes: [OutlineNode]) -> String { lines(nodes, 0) { d, n in [indent(d) + n.task.title] } }

    /// `- ` items, two spaces per level; a note follows as an indented paragraph of its item.
    public static func markdown(_ nodes: [OutlineNode]) -> String {
        lines(nodes, 0) { d, n in
            [indent(d) + "- " + n.task.title]
                + (n.task.note.isEmpty ? [] : n.task.note.components(separatedBy: .newlines).map { indent(d + 1) + $0 })
        }
    }

    public static func opml(_ nodes: [OutlineNode], title: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "\n", with: "&#10;")
        }
        func outline(_ n: OutlineNode, _ d: Int) -> String {
            let note = n.task.note.isEmpty ? "" : " _note=\"\(esc(n.task.note))\""
            let head = indent(d + 2) + "<outline text=\"\(esc(n.task.title))\"\(note)"
            if n.children.isEmpty { return head + "/>" }
            return ([head + ">"] + n.children.map { outline($0, d + 1) } + [indent(d + 2) + "</outline>"]).joined(separator: "\n")
        }
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <opml version="2.0">
              <head><title>\(esc(title))</title></head>
              <body>
            \(nodes.map { outline($0, 0) }.joined(separator: "\n"))
              </body>
            </opml>

            """
    }

    private static func indent(_ d: Int) -> String { String(repeating: "  ", count: d) }
    private static func lines(_ nodes: [OutlineNode], _ d: Int, _ f: (Int, OutlineNode) -> [String]) -> String {
        func walk(_ ns: [OutlineNode], _ d: Int) -> [String] { ns.flatMap { f(d, $0) + walk($0.children, d + 1) } }
        return walk(nodes, d).joined(separator: "\n") + "\n"
    }
}
