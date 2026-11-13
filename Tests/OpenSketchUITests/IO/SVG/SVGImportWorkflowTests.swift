import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGImportWorkflowTests {
    @Test func openingSVGKeepsDiagnosticsWithImportedTabAndPreservesSource() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("warnings.svg")
        let source = Data(#"<svg><image href="missing.png"/><rect width="10" height="10"/></svg>"#.utf8)
        try source.write(to: url)
        let controller = AppController()
        let original = controller.session
        let originalDocument = original.document
        #expect(controller.openURL(url))
        let imported = controller.session
        #expect(imported !== original)
        #expect(imported.svgImportDiagnostics.count == 1)
        #expect(imported.svgImportDiagnostics.first?.element == "image")
        #expect(imported.message == L10n.format("SVG 已导入，%@ 项兼容性提示", "1"))
        #expect(original.document == originalDocument)
        #expect(try Data(contentsOf: url) == source)
        imported.replace(DesignDocument())
        #expect(imported.svgImportDiagnostics.isEmpty)
    }
}
