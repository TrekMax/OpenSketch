import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct ImageEditingTests {
    let fixture = CanvasNavigationTests()

    private func imageLayer() -> DesignNode {
        var n = DesignNode(name: "Photo", kind: .rectangle, frame: .init(x: 10, y: 20, width: 160, height: 120),
                           style: .init(fill: nil))
        n.image = ImageFillPreset.checker.pattern.image
        n.image?.preserveAspectRatio = "none"
        return n
    }

    @Test func doubleClickCropDragsAnEdgeAndEnterCommitsOnce() throws {
        let photo = imageLayer()
        let (s, view, w) = fixture.host([photo])
        defer { w.close() }
        s.pan = .zero
        s.selection = [photo.id]
        let center = CGPoint(x: 90, y: 80)
        view.mouseDown(with: try fixture.event(view, .leftMouseDown, center, clicks: 2))
        view.mouseUp(with: try fixture.event(view, .leftMouseUp, center, clicks: 2))
        view.mouseDown(with: try fixture.event(view, .leftMouseDown, .init(x: 10, y: 80)))
        view.mouseDragged(with: try fixture.event(view, .leftMouseDragged, .init(x: 50, y: 80)))
        view.mouseUp(with: try fixture.event(view, .leftMouseUp, .init(x: 50, y: 80)))
        #expect(s.selected == photo && !s.canUndo)
        view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: w.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        #expect(s.selected?.frame == CGRect(x: 50, y: 20, width: 120, height: 120))
        #expect(s.selected?.image != photo.image)
        #expect(s.selected?.image?.data == photo.image?.data)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(s.document)) == s.document)
        s.undo()
        #expect(s.selected == photo && !s.canUndo)
    }

    @Test func importAdjustmentAndReplacementAreIndependentUndoSteps() throws {
        let s = EditorSession(document: DesignDocument())
        let first = try ImageFillImport.decode(ImageFillPreset.checker.pattern.image.data)
        let second = try ImageFillImport.decode(ImageFillPreset.dots.pattern.image.data)
        s.placePhoto(first, named: "Card", at: .init(x: 42, y: 62))
        let source = try #require(s.selected)
        #expect(source.frame == CGRect(x: 26, y: 46, width: 32, height: 32))
        s.editPhoto(source.id, tracking: true)
        s.adjustPhoto(source.id, channel: .brightness, value: 0.25)
        s.adjustPhoto(source.id, channel: .brightness, value: 1)
        s.editPhoto(source.id, tracking: false)
        let adjusted = try #require(s.selected)
        let bitmap = try #require(adjusted.image)
        #expect(bitmap.data == first.data)
        let cg = try #require(CanvasRenderer.decoded(bitmap, cache: nil))
        let white = NSBitmapImageRep(cgImage: cg).colorAt(x: 10, y: 2)?.usingColorSpace(.sRGB)?.redComponent
        #expect((white ?? 0) > 0.98)
        s.placePhoto(second, named: "New", at: .zero, replacing: source)
        #expect(s.selected == adjusted) // stale asynchronous response
        s.placePhoto(second, named: "New", at: .zero, replacing: adjusted)
        #expect(s.selected?.image == second && s.selected?.frame == source.frame && s.selected?.id == source.id)
        s.undo()
        #expect(s.selected == adjusted)
        s.undo()
        #expect(s.selected == source)
        s.undo()
        #expect(s.page.nodes.isEmpty && !s.canUndo)
    }

    @Test func cropResetPreservesRotationAndRasterExportsExcludeHiddenPixels() throws {
        var photo = imageLayer()
        photo.rotation = 90
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [photo])]))
        s.beginImageCrop(photo.id)
        let crop = try #require(s.imageCrop)
        crop.region = CGRect(x: 40, y: 0, width: 120, height: 60)
        let target = crop.region.origin.applying(crop.transform)
        s.finishImageCrop(apply: true)
        let adjusted = try #require(s.selected)
        let origin = CGPoint.zero.applying(SceneGeometry.localTransform(for: adjusted))
        #expect(abs(target.x - origin.x) < 1e-6 && abs(target.y - origin.y) < 1e-6)
        let image = try #require(adjusted.image)
        let bitmap = try #require(CanvasRenderer.decoded(image, cache: nil))
        #expect(bitmap.width == 24 && bitmap.height == 16)
        let svg = try SVGExporter.data(page: s.page, bounds: photo.frame)
        #expect(!String(decoding: svg, as: UTF8.self).contains(image.data.base64EncodedString()))
        s.beginImageCrop(photo.id)
        s.imageCrop?.region = CGRect(x: 0, y: 0, width: 30, height: 30)
        s.finishImageCrop(apply: false)
        #expect(s.selected == adjusted)
        s.resetPhoto(photo.id)
        #expect(s.selected?.image == photo.image && s.selected?.frame.size == photo.frame.size)
        #expect(abs((s.selected?.frame.minX ?? 0) - photo.frame.minX) < 1e-6)
        s.update(photo.id) { $0.image?.adjustment = PhotoAdjustment(brightness: 6) }
        #expect(s.selected?.image == photo.image)
    }
}

extension ImageEditingTests {
    @Test func svgPatternsOnlyEmbedCroppedAndAdjustedPixels() throws {
        var fill = ImageFillPreset.checker.pattern
        let original = fill.image.data
        fill.image.adjustment = PhotoAdjustment(crop: CGRect(x: 0.5, y: 0, width: 0.5, height: 1),
                                                brightness: 1)
        var layer = DesignNode(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        layer.style.topFill = FillLayer(pattern: fill)
        layer.style.lowerFills = [FillLayer(pattern: fill)]
        let doc = DesignDocument(pages: [.init(nodes: [layer])])
        let saved = try DocumentCodec.decode(DocumentCodec.encode(doc))
        let svg = try SVGExporter.data(page: saved.pages[0], bounds: layer.frame)
        let text = String(decoding: svg, as: UTF8.self)
        #expect(!text.contains(original.base64EncodedString()))
        let payloads = text.components(separatedBy: "data:image/png;base64,").dropFirst()
        #expect(payloads.count == 2)
        for payload in payloads {
            let bytes = try #require(Data(base64Encoded: String(payload.prefix { $0 != "\"" })))
            let bitmap = try #require(NSBitmapImageRep(data: bytes))
            #expect(bitmap.pixelsWide == 16 && bitmap.pixelsHigh == 32)
            let color = try #require(bitmap.colorAt(x: 6, y: 4)?.usingColorSpace(.sRGB))
            #expect(min(color.redComponent, color.greenComponent, color.blueComponent) > 0.98)
        }
        #expect(saved.pages[0].nodes[0].style.fillPattern?.image.data == original)
    }
}
