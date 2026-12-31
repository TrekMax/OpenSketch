import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SliceExportTests {
    private func artwork() -> DesignNode {
        DesignNode(name: "Red", kind: .rectangle, frame: CGRect(x: 30, y: 30, width: 20, height: 20),
                   style: .init(fill: .init(red: 1, green: 0, blue: 0)))
    }

    @Test func canvasSliceToolCapturesTheArtworkInsideItsBounds() throws {
        let fixture = CanvasNavigationTests()
        let (s, view, w) = fixture.host([artwork()])
        defer { w.close() }
        s.pan = .zero
        view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: w.windowNumber, context: nil, characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1)))
        view.mouseDown(with: try fixture.event(view, .leftMouseDown, .init(x: 20, y: 20)))
        view.mouseDragged(with: try fixture.event(view, .leftMouseDragged, .init(x: 40, y: 40)))
        view.mouseUp(with: try fixture.event(view, .leftMouseUp, .init(x: 40, y: 40)))
        let slice = try #require(s.selected)
        #expect(slice.isExportSlice && !slice.style.hasVisibleFill && !slice.style.hasVisibleStroke)
        #expect(s.tool == .select)
        let export = try s.prepareExport(format: .png)
        let bitmap = try #require(NSBitmapImageRep(data: export.data()))
        #expect(bitmap.pixelsWide == 20 && bitmap.pixelsHigh == 20)
        #expect(bitmap.colorAt(x: 3, y: 3)?.alphaComponent == 0)
        #expect(bitmap.colorAt(x: 14, y: 14)?.usingColorSpace(.sRGB)?.redComponent == 1)
        #expect(try DocumentCodec.decode(DocumentCodec.encode(s.document)) == s.document)
        s.undo()
        #expect(s.page.nodes.count == 1 && !s.canUndo)
    }

    @Test func densityPackageIncludesFractionalSizesAndManifestCoordinates() throws {
        var node = artwork()
        node.isExportSlice = true
        let page = DesignPage(nodes: [node])
        let package = try M3PackageExporter.delivery(document: DesignDocument(pages: [page]), pageID: page.id,
                                                     selection: [node.id], scales: [4, 0.5, 0.5])
        let files = try #require(package.fileWrappers)
        let png = try #require(files["\(node.id)@0.5x.png"]?.regularFileContents)
        let bitmap = try #require(NSBitmapImageRep(data: png))
        #expect(bitmap.pixelsWide == 10 && bitmap.pixelsHigh == 10)
        #expect(files.keys.filter { $0.hasSuffix(".png") }.count == 2)
        let manifest = try #require(files["manifest.json"]?.regularFileContents)
        let data = try #require(JSONSerialization.jsonObject(with: manifest) as? [String: Any])
        let item = try #require((data["assets"] as? [[String: Any]])?.first)
        #expect(item["x"] as? Int == 30 && item["y"] as? Int == 30)
        let variants = try #require(item["variants"] as? [[String: Any]])
        #expect(variants.map { $0["pixelWidth"] as? Int } == [10, 80])
    }

    @Test func preparedAssetsRespectDensitySnapshotAndExcludeOtherTargets() throws {
        let painted = artwork()
        var other = painted.cloned()
        other.frame.origin.x = 80
        other.isExportSlice = true
        let s = EditorSession(document: DesignDocument(pages: [.init(nodes: [painted, other])]))
        s.selection = [painted.id]
        s.makeSliceFromSelection()
        let guide = try #require(s.selected)
        #expect(guide.isSliceGuide && guide.frame == painted.frame)
        s.exportOptions.deliveryScales = [1.5, 2]
        let export = try s.prepareExport(format: .assets)
        s.exportOptions.deliveryScales = [4]
        s.selection = [other.id]
        let zip = try export.data()
        // ZIP central directory names are UTF-8 even for compressed payloads.
        #expect(zip.range(of: Data("\(guide.id)@1.5x.png".utf8)) != nil)
        #expect(zip.range(of: Data("\(guide.id)@2x.png".utf8)) != nil)
        #expect(zip.range(of: Data("\(guide.id)@4x.png".utf8)) == nil)
        #expect(zip.range(of: Data("\(other.id)@2x.png".utf8)) == nil)
        #expect(zip.range(of: Data("layers.css".utf8)) != nil)
        s.undo()
        #expect(s.page.nodes.count == 2 && !s.canUndo)
    }

    @Test func handoffUsesLocalGeometryAndRejectsUnsupportedScalesBeforeRendering() throws {
        var node = artwork()
        node.name = "input}body{display:none}"
        node.rotation = -30
        let css = node.handoffCSS
        #expect(css.contains(".layer-\(node.id.uuidString.lowercased())"))
        #expect(css.contains("left: 30px") && css.contains("rotate(-30deg)"))
        #expect(css.contains("rgba(255, 0, 0, 1)"))
        #expect(!css.contains(node.name))
        let page = DesignPage(nodes: [node])
        let doc = DesignDocument(pages: [page])
        for scales in [[], [Double.nan], [0], [1, 1000]] {
            #expect(throws: (any Error).self) {
                try M3PackageExporter.delivery(document: doc, pageID: page.id, selection: [], scales: scales)
            }
        }
    }

    @Test func handoffPreservesIndependentCornersDashesAndShadowStackInPackage() throws {
        var node = artwork()
        node.isExportSlice = true
        node.style.cornerRadius = 6
        node.style.cornerRadii = [1, 2, 3, 4]
        node.style.stroke = .black
        node.style.strokeWidth = 2
        node.style.strokeOpacity = 0.5
        node.style.dashArray = [6, 3]
        node.style.opacity = 0.75
        node.style.shadows = [
            .init(inner: false, offset: .init(width: 1, height: -3), blur: 4, spread: -2,
                  color: .init(red: 0, green: 0, blue: 0, alpha: 0.5), blend: .normal, opacity: 0.5),
            .init(inner: false, offset: .zero, blur: 2, spread: 1, color: .white, blend: .normal, enabled: false),
            .init(inner: true, offset: .init(width: -1, height: 0), blur: 0, spread: 1, color: .white, blend: .normal),
            .init(inner: false, offset: .zero, blur: 1, spread: 3, color: .black, blend: .normal),
            .init(inner: true, offset: .zero, blur: 5, spread: 1, color: .black, blend: .normal, opacity: 0)
        ]
        let css = node.handoffCSS
        #expect(css.contains("border-radius: 1px 2px 3px 4px;"))
        #expect(css.contains("border: 2px dashed rgba(0, 0, 0, 0.5);"))
        #expect(css.contains("opacity: 0.75;"))
        #expect(css.contains("box-shadow: 0px 0px 1px 3px rgba(0, 0, 0, 1), inset -1px 0px 0px 1px rgba(255, 255, 255, 1), 1px -3px 4px -2px rgba(0, 0, 0, 0.25);"))
        let page = DesignPage(nodes: [node])
        let package = try M3PackageExporter.delivery(document: DesignDocument(pages: [page]),
                                                     pageID: page.id, selection: [node.id], scales: [1])
        let bytes = try #require(package.fileWrappers?["layers.css"]?.regularFileContents)
        #expect(String(decoding: bytes, as: UTF8.self) == css)
    }

    @Test func handoffOnlyFitsCornersSharingACrowdedEdge() {
        var node = artwork()
        node.frame.size = CGSize(width: 100, height: 120)
        node.style.cornerRadii = [80, 80, 10, 10]
        // CSS would otherwise scale the two unrelated bottom corners to 6.25.
        #expect(node.handoffCSS.contains("border-radius: 50px 50px 10px 10px;"))
    }

    @Test func handoffMapsTextAlignmentAndHonorsDisabledPaints() {
        for alignment in ParagraphAlignment.allCases {
            var node = DesignNode(kind: .text, text: "Label")
            node.textAlignment = alignment
            let value = alignment == .justified ? "justify" : alignment.rawValue
            #expect(node.handoffCSS.contains("text-align: \(value);"))
        }
        var node = artwork()
        node.style.cornerRadius = 5
        node.style.cornerRadii = [0, 0, 0, 0]
        node.style.stroke = .black
        node.style.dashArray = [3, 2]
        node.style.strokeEnabled = false
        let css = node.handoffCSS
        #expect(!css.contains("border-radius:") && !css.contains("border:") && !css.contains("box-shadow:"))
        node.style.strokeEnabled = true
        node.style.dashArray = nil
        node.style.cornerRadii = nil
        #expect(node.handoffCSS.contains("border: 1px solid"))
        #expect(node.handoffCSS.contains("border-radius: 5px;"))
    }
}
