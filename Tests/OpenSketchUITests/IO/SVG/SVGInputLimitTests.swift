import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SVGInputLimitTests {
    @Test func boundedLoaderRejectsOversizeAndReturnsOriginalBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("input.svg")
        let data = Data(#"<svg><rect width="10" height="10"/></svg>"#.utf8)
        try data.write(to: file)
        #expect(try SVGImporter.readData(from: file) == data)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64(DocumentCodec.maximumDataBytes + 1)); try handle.close()
        #expect(throws: (any Error).self) { try SVGImporter.readData(from: file) }
    }
    @Test func textExpansionBudgetFailsBeforePublishingHugeCharacterArrays() {
        let text = String(repeating: "A", count: DocumentCodec.maximumNodeCount + 1)
        let data = Data("<svg><text rotate=\"10\">\(text)</text></svg>".utf8)
        #expect(throws: (any Error).self) { try SVGImporter.importDocument(data: data, name: "Expansion") }
    }
}
