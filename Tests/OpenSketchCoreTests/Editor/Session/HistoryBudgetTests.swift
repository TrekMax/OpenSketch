import Testing
import OpenSketchCore

@Test func boundedHistoryKeepsNewestEditsAndIndependentSavedBaseline() {
    var doc = DesignDocument()
    var history = DocumentHistory(document: doc)
    for i in 1...125 {
        history.begin(document: doc)
        doc.name = String(i)
        history.commit(document: doc)
    }
    var count = 0
    while let old = history.undo(current: doc) { doc = old; count += 1 }
    #expect(count == 100)
    #expect(doc.name == "25")
    #expect(history.isDirty(doc))
    while let new = history.redo(current: doc) { doc = new }
    #expect(doc.name == "125")
}

@Test func tenThousandLayerHistoryRetainsTenRecentSnapshots() {
    let nodes = (0..<10_000).map { _ in DesignNode(kind: .ellipse) }
    var doc = DesignDocument(pages: [DesignPage(nodes: nodes)])
    var history = DocumentHistory(document: doc)
    for i in 1...14 {
        history.begin(document: doc)
        doc.name = String(i)
        history.commit(document: doc)
    }
    while let previous = history.undo(current: doc) { doc = previous }
    #expect(doc.name == "4")
}
