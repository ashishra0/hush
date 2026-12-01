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
