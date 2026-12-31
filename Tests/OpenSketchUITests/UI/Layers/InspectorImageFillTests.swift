import AppKit
import OpenSketchCore
import SwiftUI
import Testing
@testable import OpenSketchUI

@MainActor struct InspectorImageFillTests {
    private func layer() throws -> DesignNode {
        let frame = CGRect(x: 0, y: 0, width: 20, height: 12)
        var original = DesignNode(kind: .rectangle, frame: frame)
        original.style.fill = .black
        let png = try Exporter.png(page: .init(nodes: [original]), bounds: frame)
        let image = EmbeddedImage(data: png, mimeType: "image/png", pixelSize: frame.size)
        original.style.fill = nil
        original.style.fillPattern = .init(image: image, mode: .tile, scale: 0.75, opacity: 0.4)
        return original
    }

    @Test func imagePopoverEditsOpacityAndScaleSeparately() throws {
        _ = NSApplication.shared
        let node = try layer()
        let s = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        s.selection = [node.id]
        let before = s.document
        let source = InspectorColorSource(session: s, nodeID: node.id, paint: .fill, title: "Fill")
        let root = NSHostingView(rootView: InspectorColorPopover(source: source).frame(width: 280, height: 530))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 280, height: 530),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        func field(_ key: String, in view: NSView) -> NSTextField? {
            if let f = view as? NSTextField, f.accessibilityIdentifier() == "inspector.fill.image." + key { return f }
            for child in view.subviews {
                if let match = field(key, in: child) { return match }
            }
            return nil
        }
        func enter(_ text: String, in input: NSTextField) throws {
            input.selectText(nil)
            let editor = try #require(input.currentEditor() as? NSTextView)
            editor.insertText(text, replacementRange: editor.selectedRange())
            editor.insertNewline(nil)
        }
        let opacity = try #require(field("opacity", in: root))
        let scale = try #require(field("scale", in: root))
        #expect(opacity.stringValue == "40" && scale.stringValue == "75")
        try enter("50% + 5", in: opacity)
        #expect(s.selected?.style.fillPattern?.opacity == 0.55)
        #expect(s.selected?.style.opacity == 1)
        try enter("150", in: scale)
        #expect(s.selected?.style.fillPattern?.scale == 1.5)
        #expect(s.selected?.style.fillPattern?.opacity == 0.55)
        s.undo()
        #expect(s.selected?.style.fillPattern?.scale == 0.75)
        s.undo()
        #expect(s.document == before && !s.canUndo)
    }

    @Test func builtInTilesEmbedDistinctPortablePNGImages() throws {
        let presets = ImageFillPreset.allCases.map(\.pattern)
        #expect(Set(presets.map { $0.image.data }).count == presets.count)
        for pattern in presets {
            let image = try ImageFillImport.decode(pattern.image.data)
            #expect(pattern.mode == .tile && image.mimeType == "image/png")
            #expect(image.pixelSize == CGSize(width: 32, height: 32))
        }
        var node = try layer()
        node.style.lowerFills = presets.map { FillLayer(pattern: $0) }
        let document = DesignDocument(pages: [.init(nodes: [node])])
        let encoded = try DocumentCodec.encode(document)
        #expect(try DocumentCodec.decode(encoded) == document)
    }

    @Test func importUsesActualImageTypeAndRetainsOriginalBytes() throws {
        let png = ImageFillPreset.checker.pattern.image.data
        let rep = try #require(NSBitmapImageRep(data: png))
        let jpeg = try #require(rep.representation(using: .jpeg, properties: [:]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try jpeg.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let image = try ImageFillImport.read(url)
        #expect(image.mimeType == "image/jpeg" && image.data == jpeg)
        #expect(image.pixelSize == CGSize(width: 32, height: 32))
        #expect(throws: DocumentCodecError.self) { try ImageFillImport.decode(jpeg.dropLast(2)) }
    }

    @Test func importRejectsTruncatedAndUnsupportedDataBeforeChangingTheDocument() throws {
        let png = ImageFillPreset.grain.pattern.image.data
        let rep = try #require(NSBitmapImageRep(data: png))
        let gif = try #require(rep.representation(using: .gif, properties: [:]))
        for data in [Data(), Data("not an image".utf8), gif, png.dropLast(12), Data(count: ImageFillImport.byteLimit + 1)] {
            #expect(throws: DocumentCodecError.self) { try ImageFillImport.decode(data) }
        }
        #expect(throws: DocumentCodecError.self) { try ImageFillImport.read(FileManager.default.temporaryDirectory) }
    }

    @Test func changingALowerImagePreservesTheTopFillAndOtherLayers() throws {
        var node = try layer()
        node.style.lowerFills = [.init(color: .white), .init(pattern: ImageFillPreset.graph.pattern, blend: .multiply)]
        let s = EditorSession(document: .init(pages: [.init(nodes: [node])]))
        let before = s.document
        let replacement = ImageFillPreset.diagonal.pattern
        s.selection = []
        s.setImageFill(replacement, nodeID: node.id, paint: .lower(1))
        s.selection = [node.id]
        for paint in [InspectorPaint.lower(0), .lower(2), .stroke, .shadow(0)] {
            s.setImageFill(replacement, nodeID: node.id, paint: paint)
        }
        #expect(s.document == before && !s.canUndo)
        s.setImageFill(replacement, nodeID: node.id, paint: .lower(1))
        #expect(s.selected?.style.fillPattern == node.style.fillPattern)
        #expect(s.selected?.style.lowerFills == [.init(color: .white), .init(pattern: replacement, blend: .multiply)])
        s.undo()
        #expect(s.document == before && !s.canUndo)
    }
}
