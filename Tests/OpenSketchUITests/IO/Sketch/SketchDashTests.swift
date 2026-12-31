import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchDashTests {
    typealias Layer = SketchSymbolTests.Layer

    private func imported(_ options: Layer, corners: Layer = [:]) throws -> NodeStyle {
        let f = SketchSymbolTests()
        defer { try? FileManager.default.removeItem(at: f.files.dir) }
        var node = f.layer("rectangle", "Border")
        let border: Layer = ["color": ["red": 0, "green": 0, "blue": 1], "thickness": 3]
        node["style"] = ["borders": [border, border], "borderOptions": options, "corners": corners] as Layer
        let doc = try SketchImporter(f.archive([node], [])).load().document
        return try #require(doc.pages.first?.nodes.first?.style)
    }

    @Test func smoothingNeedsTheSmoothStyleAndCornerValuesRepeatClockwise() throws {
        let classic = try imported([:], corners: ["radii": [16], "style": 0, "smoothing": 0.6])
        #expect(classic.cornerSmoothing == nil && classic.cornerRadius == 16)
        let smooth = try imported([:], corners: ["radii": [8, 16], "style": 1, "smoothing": 0.75])
        #expect(smooth.cornerRadii == [8, 16, 8, 16] && smooth.cornerSmoothing == 0.75)
    }

    @Test func repeatedDashesAndStrokeOptionsApplyToEveryImportedBorder() throws {
        let options: Layer = ["dashPattern": [8, 4, 2, 4], "lineCapStyle": 1, "lineJoinStyle": 2, "isEnabled": true]
        let style = try imported(options)
        #expect(style.strokes.count == 2)
        for border in style.strokes {
            #expect(border.dashArray == [8, 4, 2, 4])
            #expect(border.lineCap == .round)
            #expect(border.lineJoin == .bevel)
        }
        let disabled = try imported(["dashPattern": [8, 4], "isEnabled": false])
        #expect(disabled.strokes.allSatisfy { $0.dashArray == nil })
    }
}
