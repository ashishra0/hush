import Foundation
import Testing
@testable import HushCore

private let workflowy = """
<?xml version="1.0"?>
<opml version="2.0"><head><title>x</title></head><body>
  <outline text="Work" _note="Q4 things">
    <outline text="Ship &lt;b&gt;v1.2&lt;/b&gt;" _complete="true"><outline text="Notes"/></outline>
    <outline text=""><outline text="Orphan"/></outline>
    <outline text="Plan"/>
  </outline>
  <outline text="Home"/>
</body></opml>
"""

@Test func opmlParsesTitlesNotesDoneAndLiftsBlankRows() throws {
    let roots = try OPML.parse(Data(workflowy.utf8))
    #expect(roots.map(\.title) == ["Work", "Home"])
    let work = roots[0]
    #expect(work.note == "Q4 things")
    #expect(work.children.map(\.title) == ["Ship <b>v1.2</b>", "Orphan", "Plan"])
    #expect(work.children[0].done && !work.children[2].done)
    #expect(roots.reduce(0) { $0 + $1.count } == 6)
    #expect(roots.reduce(0) { $0 + $1.doneCount() } == 2)   // the done parent carries its child
}

@Test func opmlRejectsNonOPML() {
    #expect(throws: HushError.unreadableOutline) { try OPML.parse(Data("<html><body/></html>".utf8)) }
    #expect(throws: HushError.unreadableOutline) { try OPML.parse(Data("not xml".utf8)) }
}

@Test func importIsOneUndoStepAndCompletesDoneSubtrees() throws {
    let s = try TaskStore.inMemory()
    let existing = try s.create(title: "Existing")
    let ids = try s.importOutline(try OPML.parse(Data(workflowy.utf8)), into: nil)
    #expect(ids.count == 2)
    #expect(try s.outline().map(\.task.title) == ["Inbox", "Existing", "Work", "Home"])
    let work = try s.outline().first { $0.task.title == "Work" }!
    #expect(work.task.note == "Q4 things")
    #expect(work.children.map(\.task.title) == ["Orphan", "Plan"])          // done rows leave the outline
    // Done rows are kept but flagged: they never count toward any day or show in History.
    #expect(try s.history().isEmpty)
    #expect(try s.todaySummary().doneCount == 0)
    #expect(try s.weekCounts(endingOn: Date()).allSatisfy { $0.count == 0 })
    try s.undo()
    #expect(try s.outline().map(\.task.title) == ["Inbox", "Existing"])
    #expect(try s.history().isEmpty)
    _ = existing
}

@Test func importNeverRejectsText() throws {
    let s = try TaskStore.inMemory()
    let long = String(repeating: "a", count: 900)
    try s.importOutline([DraftNode(title: " line\none ", note: String(repeating: "n", count: 20_000)), DraftNode(title: long)], into: nil)
    let nodes = try s.outline().dropFirst()
    #expect(nodes.map(\.task.title.count) == [8, 500])
    #expect(nodes.first?.task.title == "line one")
    #expect(nodes.first?.task.note.count == TaskStore.maxNoteLength)
}

@Test func plainTextParsesIndentsMarkersAndCheckboxes() {
    let md = """
    - Trip
      - [x] Flights
      - Hotel
    \t\t1. Alfama?
    * Groceries
       + milk

    • eggs
    """
    let roots = PlainOutline.parse(md)
    #expect(roots.map(\.title) == ["Trip", "Groceries", "eggs"])
    #expect(roots[0].children.map(\.title) == ["Flights", "Hotel"])
    #expect(roots[0].children[0].done && !roots[0].children[1].done)
    #expect(roots[0].children[1].children.map(\.title) == ["Alfama?"])   // tab-indented under Hotel
    #expect(roots[1].children.map(\.title) == ["milk"])
    #expect(PlainOutline.parse("just one line").map(\.title) == ["just one line"])
}

@Test func pasteLandsRightAfterAnchorAsOneUndo() throws {
    let s = try TaskStore.inMemory()
    let a = try s.create(title: "a"), b = try s.create(title: "b")
    try s.importOutline(PlainOutline.parse("x\n  y\nz"), into: nil, after: a.id)
    #expect(try s.outline().map(\.task.title) == ["Inbox", "a", "x", "z", "b"])
    #expect(try s.outline()[2].children.map(\.task.title) == ["y"])
    try s.undo()
    #expect(try s.outline().map(\.task.title) == ["Inbox", "a", "b"])
    _ = b
}

@Test func exportRoundTrips() throws {
    let s = try TaskStore.inMemory()
    try s.importOutline([DraftNode(title: "Q&A <draft>", note: "line 1\nline \"2\"", children: [DraftNode(title: "child")]),
                         DraftNode(title: "solo")], into: nil)
    let nodes = Array(try s.outline().dropFirst())
    #expect(OutlineExport.text(nodes) == "Q&A <draft>\n  child\nsolo\n")
    #expect(OutlineExport.markdown(nodes) == "- Q&A <draft>\n  line 1\n  line \"2\"\n  - child\n- solo\n")
    let back = try OPML.parse(Data(OutlineExport.opml(nodes, title: "T").utf8))
    #expect(back.map(\.title) == ["Q&A <draft>", "solo"])
    #expect(back[0].note == "line 1\nline \"2\"" && back[0].children.map(\.title) == ["child"])
    #expect(PlainOutline.parse(OutlineExport.markdown(nodes)).map(\.title).count >= 2)
}
