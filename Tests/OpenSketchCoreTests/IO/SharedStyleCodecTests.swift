import Foundation
import Testing
@testable import OpenSketchCore

struct SharedStyleCodecTests {
    @Test func legacyStylesIncludeCornersAndNewStylesCanOptOut() throws {
        let style = SharedStyle(name: "Accent", style: .init(cornerRadius: 14), includesCorners: false)
        var doc = DesignDocument()
        doc.sharedStyles = [style]
        let data = try DocumentCodec.encode(doc)
        #expect(try DocumentCodec.decode(data) == doc)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var entries = try #require(json["sharedStyles"] as? [[String: Any]])
        entries[0]["includesCorners"] = nil
        json["sharedStyles"] = entries
        let read = try DocumentCodec.decode(JSONSerialization.data(withJSONObject: json))
        #expect(read.sharedStyles.first?.includesCorners == true)
        #expect(read.sharedStyles.first?.style.cornerRadius == 14)
    }

    @Test func repeatedSharedFillsUseOneImageResourceWithoutComponents() throws {
        var tile = DesignNode(kind: .rectangle)
        tile.style.fill = nil
        let image = EmbeddedImage(data: Data(repeating: 1, count: 4096), mimeType: "image/png",
                                  pixelSize: CGSize(width: 16, height: 16))
        tile.style.fillPattern = ImagePattern(image: image, mode: .fill)
        let style = SharedStyle(name: "Tiles", style: tile.style)
        tile.sharedStyleID = style.id
        var doc = DesignDocument(pages: [.init(nodes: [tile, tile.cloned()])])
        doc.sharedStyles = [style]
        let data = try DocumentCodec.encode(doc)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect((json["imageResources"] as? [String])?.count == 1)
        #expect(try DocumentCodec.decode(data) == doc)
    }
}
