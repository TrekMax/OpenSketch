import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchImportLatencyTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"] != nil))
    func importCompleteEditableKit() async throws {
        let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["OPENSKETCH_IOS26_KIT"]))
        let start = ContinuousClock.now
        let imported = try await SketchImporter.loadInBackground(url)
        let time = start.duration(to: .now)
        print("UI Kit: import =",time)
        #expect(imported.document.pages.count == 33)
        #expect(imported.expandedInstances == 10_266)
        if ProcessInfo.processInfo.environment["OPENSKETCH_IMPORT_TIMING"] == "1" {
            #expect(time < .seconds(4))
        }
    }
}
