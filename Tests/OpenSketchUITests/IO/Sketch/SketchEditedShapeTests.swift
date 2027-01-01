import AppKit
import OpenSketchCore
import Testing
@testable import OpenSketchUI

@MainActor struct SketchEditedShapeTests {
    typealias Layer = SketchSymbolTests.Layer
    private let fixture = SketchSymbolTests()

    @Test func rectangleUsesPhysicalCornersWhenStyleOnlyStoresOneRadius() throws {
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        // Start at the bottom right and walk backwards.
        let vertices: [Layer] = [
            ["point": "{1, 1}", "cornerRadius": 0], ["point": "{1, 0}", "cornerRadius": 0],
            ["point": "{0, 0}", "cornerRadius": 18], ["point": "{0, 1}", "cornerRadius": 12]
        ]
        func rect(_ name: String, _ radii: [Double], _ points: [Layer]) -> Layer {
            var layer = fixture.layer("rectangle", name)
            layer["points"] = points
            layer["style"] = ["corners": ["radii": radii]]
            return layer
        }
        var partial = vertices
        partial[1]["cornerRadius"] = nil
        let layers = [rect("mixed", [18], vertices), rect("empty", [], vertices),
                      rect("explicit", [3, 5, 7, 11], vertices), rect("incomplete", [18], partial)]
        let nodes = try SketchImporter(fixture.archive(layers, [])).load().document.pages[0].nodes
        for node in nodes.prefix(2) {
            #expect(node.kind == .rectangle)
            #expect(node.style.cornerRadius == 18)
            #expect(node.style.cornerRadii == [18, 0, 0, 12])
        }
        #expect(nodes[2].style.cornerRadii == [3, 5, 7, 11])
        #expect(nodes[3].style.cornerRadius == 18)
        #expect(nodes[3].style.cornerRadii == nil)
    }

    @Test func editedOvalKeepsBezierOutlineAndOpenSegments() throws {
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        var points: [Layer] = ["{0,1}", "{0,0.5}", "{0.1,0}", "{0.3,0.5}", "{0.5,0}",
                               "{0.7,0.5}", "{0.9,0}", "{1,0.5}", "{1,1}"].map { ["point": $0] }
        points[0]["hasCurveFrom"] = true
        points[0]["curveFrom"] = "{0.1,0.8}"
        points[1]["hasCurveTo"] = true
        points[1]["curveTo"] = "{0.1,0.6}"
        let layers = [oval("peaks", points), oval("open", Array(points.prefix(2)), closed: false),
                      oval("skewed", Array(points.prefix(4)))]
        let doc = try SketchImporter(fixture.archive(layers, [])).load().document
        let nodes = try DocumentCodec.decode(DocumentCodec.encode(doc)).pages[0].nodes
        #expect(nodes.map(\.kind) == [.path, .path, .path])
        let segment = PathCommand.cubic(control1: CGPoint(x: 10, y: 40), control2: CGPoint(x: 10, y: 30),
                                        to: CGPoint(x: 0, y: 25))
        #expect(nodes[0].path.commands.last == .close)
        #expect(nodes[0].path.commands.dropFirst().first == segment)
        #expect(nodes[1].path.commands == [.move(to: CGPoint(x: 0, y: 50)), segment])
        let outline = SceneGeometry.cgPath(for: nodes[0].path)
        #expect(outline.contains(CGPoint(x: 30, y: 35)))
        #expect(!outline.contains(CGPoint(x: 30, y: 10)))
    }

    @Test func nativeOvalSurvivesMissingOrUnusablePointMetadata() throws {
        defer { try? FileManager.default.removeItem(at: fixture.files.dir) }
        let axes: [Layer] = ["{0.5,1}", "{1,0.5000001}", "{0.5,0}", "{0,0.5}"].map { ["point": $0] }
        let layers = [fixture.layer("oval", "missing"), oval("standard", axes),
                      oval("short", Array(axes.prefix(2))), oval("invalid", axes + [["point": "{nan,0}"]]),
                      oval("broken", axes + [["point": "{0,1}", "hasCurveTo": true]])]
        let nodes = try SketchImporter(fixture.archive(layers, [])).load().document.pages[0].nodes
        #expect(nodes.count == layers.count)
        #expect(nodes.allSatisfy { $0.kind == .ellipse })
    }

    private func oval(_ name: String, _ points: [Layer], closed: Bool = true) -> Layer {
        var layer = fixture.layer("oval", name)
        layer["isClosed"] = closed
        layer["points"] = points
        return layer
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"] != nil))
    func rtosMasterSilhouettesMatchSketchAtOneScale() throws {
        let path = try #require(ProcessInfo.processInfo.environment["OPENSKETCH_RTO_SKETCH"])
        let masters = try SketchImporter(URL(fileURLWithPath: path)).load().document.pages[1].nodes
        func image(_ index: Int) throws -> NSBitmapImageRep {
            try #require(masters.indices.contains(index))
            let node = masters[index]
            let data = try Exporter.png(page: DesignPage(nodes: [node]), bounds: node.frame)
            return try #require(NSBitmapImageRep(data: data))
        }
        // Independently sampled opaque and transparent pixels in the Sketch CLI 1× export.
        for index in [35, 51] {
            let badge = try image(index)
            #expect(badge.colorAt(x: 2, y: 2)?.alphaComponent == 0)
            #expect(badge.colorAt(x: 53, y: 2)?.alphaComponent == 1)
            #expect(badge.colorAt(x: 53, y: 49)?.alphaComponent == 1)
        }
        let flame = try image(48)
        #expect(flame.colorAt(x: 17, y: 5)?.alphaComponent == 0)
        #expect(flame.colorAt(x: 22, y: 16)?.alphaComponent == 1)
    }
}
