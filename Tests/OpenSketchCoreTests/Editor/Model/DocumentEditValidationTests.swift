import Testing
import Foundation
@testable import OpenSketchCore

struct DocumentEditValidationTests {
    @Test func validationBudgetMatchesSavedBytesWithAndWithoutImagePooling() throws {
        for n in 1...5 {
            var photo = DesignNode(name: "A/B 预览", kind: .rectangle)
            photo.image = EmbeddedImage(data: Data(repeating: 255, count: n), mimeType: "image/png",
                                        pixelSize: CGSize(width: 1, height: 1))
            var doc = DesignDocument(pages: [DesignPage(nodes: [photo])])
            #expect(try DocumentCodec.validatedByteCount(doc) == DocumentCodec.encode(doc).count)
            photo.id = UUID()
            doc.componentDefinitions = [ComponentDefinition(name: "样本", root: photo)]
            doc.pages.append(DesignPage(name: "Another / page"))
            if n == 5 {
                for i in 1...260 {
                    doc.componentDefinitions.append(ComponentDefinition(name: "item \(i)", root: DesignNode(kind: .group)))
                }
            }
            #expect(try DocumentCodec.validatedByteCount(doc) == DocumentCodec.encode(doc).count)
        }
    }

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
        doc.updateNode(id: child.id) { $0.characterSpacing = 1e5 }
        #expect(throws: DocumentCodecError.invalidContent("characterSpacing")) { _ = try next.checking(doc) }
        doc = initial
        doc.updateNode(id: child.id) { $0.paragraphSpacing = -1 }
        #expect(throws: DocumentCodecError.invalidContent("paragraphSpacing")) { _ = try next.checking(doc) }
        doc = initial
        doc.pages.append(DesignPage(nodes: [child]))
        #expect(throws: DocumentCodecError.invalidContent("duplicateID")) { _ = try next.checking(doc) }
        doc = initial
        doc.updateNode(id: child.id) { $0.style.opacity = -1 }
        #expect(throws: DocumentCodecError.invalidContent("opacity")) { _ = try next.checking(doc) }
    }
}
