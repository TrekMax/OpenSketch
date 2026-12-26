import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct DiagnosticReportTests {
    @Test func reportIsBoundedAndDoesNotIncludeUserContent() throws {
        let app = AppController()
        let sensitive = "SECRET_PROJECT"
        app.session.document.name = sensitive
        for code in 1...53 {
            let error = NSError(domain: sensitive, code: code, userInfo: [NSLocalizedDescriptionKey: sensitive, NSFilePathErrorKey: "/Users/\(sensitive)/design.sketch"])
            app.diagnostics.record(error, during: .open)
        }
        let data = try app.diagnostics.data()
        let events = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["events"] as? [[String: Any]])
        #expect(events.count == 50)
        #expect(events.first?["code"] as? Int == 4)
        #expect(events.last?["code"] as? Int == 53)
        #expect(!String(decoding: data, as: UTF8.self).contains(sensitive))
        app.diagnostics.clear()
        let empty = try #require((JSONSerialization.jsonObject(with: app.diagnostics.data()) as? [String: Any])?["events"] as? [Any])
        #expect(empty.isEmpty)
    }

    @Test func failedCheckpointReportsStageAndKeepsDirtyState() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let app = AppController()
        app.protection = DocumentProtection(root: url)
        app.session.change { $0.name = "Local draft" }
        await app.autosave()
        let json = String(decoding: try app.diagnostics.data(), as: UTF8.self)
        #expect(json.contains("autosave"))
        #expect(!json.contains(url.lastPathComponent))
        #expect(app.session.isDirty)
    }

    @Test func diagnosticsAreAvailableFromApplicationMenu() {
        _ = NSApplication.shared
        let app = AppController()
        app.makeMenus()
        #expect(app.applicationMenu?.items.first?.submenu?.items.contains { $0.action == NSSelectorFromString("showDiagnostics:") } == true)
    }
}
