import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

struct SketchArchiveTests {
    private func withArchive(stored: Bool, _ check: (URL,Data) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bytes = Data(repeating: 42, count: 512 * 1024)
        try bytes.write(to: dir.appendingPathComponent("meta.json"))
        let zip = Process()
        zip.currentDirectoryURL = dir
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.arguments = ["-q", stored ? "-0" : "-6", "test.sketch", "meta.json"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        try check(dir.appendingPathComponent("test.sketch"), bytes)
    }

    @Test(arguments: [false,true])
    func verifiesPayloadAndBounds(stored: Bool) throws {
        try withArchive(stored: stored) { url, bytes in
            func read(_ name: String = "meta.json", _ count: Int = 524288) throws -> Data {
                try SketchFileInspector.read(url, member: name, limit: count)
            }
            #expect(try read() == bytes)
            #expect(throws: DocumentCodecError.limitExceeded("Sketch entry")) { try read("meta.json", bytes.count - 1) }
            for bad in ["../meta.json","meta.json\r","pages/../../meta.json","images/*","images/missing"] {
                #expect(throws: (any Error).self) { try read(bad) }
            }
            let original = try Data(contentsOf: url)
            let directory = try #require(original.range(of: Data([80,75,1,2]), options: .backwards)?.lowerBound)
            // Both the name in the local header and the length in the directory must match.
            for index in [30, directory - 6, directory + 16, directory + 24] {
                var corrupt = original
                corrupt[index] ^= 0x40
                try corrupt.write(to: url)
                #expect(throws: (any Error).self) { try read("meta.json", bytes.count * 2) }
            }
        }
    }
}
