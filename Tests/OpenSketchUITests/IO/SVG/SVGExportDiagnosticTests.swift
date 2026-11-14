import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGExportDiagnosticTests {
    @Test func exporterReportsTextLayoutAndMissingFontsWithoutChangingDocument() throws {
        let node = DesignNode(kind: .text, text: "First\nSecond", fontName: "Missing Font 987", textAlignment: .center)
        let document = DesignDocument(pages: [DesignPage(nodes: [node])])
        let request = PluginExportRequest(snapshot: PluginDocumentSnapshot(document: document, pageID: document.pages[0].id), outputExtension: "svg")
        let result = try BuiltInPluginExecutor.export(request, format: .svg, bounds: CGRect(x: 0, y: 0, width: 200, height: 100), scale: 1)
        #expect(result.data != nil)
        #expect(result.diagnostics.contains { $0.nodeID == node.id && $0.message.contains("text-layout") })
        #expect(result.diagnostics.contains { $0.nodeID == node.id && $0.message.contains("font-missing") })
        #expect(request.snapshot.document == document)
    }
    @Test func supportedVectorGeometryHasNoFalseExportWarnings() throws {
        let document = DesignDocument(pages: [DesignPage(nodes: [DesignNode(kind: .rectangle)])])
        let request = PluginExportRequest(snapshot: PluginDocumentSnapshot(document: document, pageID: document.pages[0].id), outputExtension: "svg")
        let result = try BuiltInPluginExecutor.export(request, format: .svg, bounds: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 1)
        #expect(result.diagnostics.isEmpty)
    }
}
