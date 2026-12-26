import Testing
import Foundation
@testable import OpenSketchCore

struct DocumentEditValidationTests {
    @Test func snapshotChecksFieldsAndFallsBackForStructuralChanges() throws {
        let child = DesignNode(kind: .text, text: "Title")
        let root = DesignNode(kind: .group, children: [child])
        let initial = DesignDocument(pages: [DesignPage(nodes: [root])])
        let snapshot = try DocumentCodec.EditValidation(validating: initial)
        var doc = initial
        doc.updateNode(id: child.id) { $0.text = "New" }
        let next = try snapshot.checking(doc)
        doc.updateNode(id: child.id) { $0.text = String(repeating: "!", count: DocumentCodec.maximumStringBytes + 1) }
        #expect(throws: DocumentCodecError.limitExceeded("stringBytes")) { _ = try next.checking(doc) }
        doc = initial
        doc.updateNode(id: child.id) { $0.frame.origin.x = 1e10 }
        #expect(throws: DocumentCodecError.invalidContent("point")) { _ = try next.checking(doc) }
        doc = initial
        doc.pages.append(DesignPage(nodes: [child]))
        #expect(throws: DocumentCodecError.invalidContent("duplicateID")) { _ = try next.checking(doc) }
        doc = initial
        doc.updateNode(id: child.id) { $0.style.opacity = -1 }
        #expect(throws: DocumentCodecError.invalidContent("opacity")) { _ = try next.checking(doc) }
    }
}
