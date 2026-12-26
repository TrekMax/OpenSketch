import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchPatternTests {
    typealias Layer = SketchSymbolTests.Layer
    let fixture = SketchSymbolTests()

    func document(_ mode: Int, opacity: Double = 1, lower: Bool = false, background: Bool = false) throws -> DesignDocument {
        let files = fixture.files
        defer { try? FileManager.default.removeItem(at: files.dir) }
        var tile = fixture.layer("rectangle","tile",width:60)
        tile["frame"] = ["x":0,"y":0,"width":60,"height":60]
        let pattern: Layer = ["fillType":4,"image":["_ref":"images/one.png"],"patternFillType":mode,
                              "patternTileScale":10,"contextSettings":["opacity":opacity]]
        let green: Layer = ["color":["red":0,"green":1,"blue":0],"contextSettings":["opacity":0.5]]
        tile["style"] = ["fills":lower ? [pattern,green] : [pattern]]
        if background {
            let white: Layer = ["color":["red":1,"green":1,"blue":1],"layeringType":2]
            tile["style"] = ["fills":[pattern,white]]
        }
        let url = try fixture.archive([tile],[])
        let one = try #require(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:4,pixelsHigh:2,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
            bytesPerRow:16,bitsPerPixel:32))
        let bytes = try #require(one.bitmapData)
        for i in 0..<8 {
            bytes[4*i] = i < 2 || i >= 4 ? 255 : 0
            bytes[4*i+1] = i >= 4 ? 255 : 0
            bytes[4*i+2] = i >= 2 ? 255 : 0
            bytes[4*i+3] = 255
        }
        let png = try #require(one.representation(using:.png,properties:[:]))
        try FileManager.default.createDirectory(at: files.dir.appendingPathComponent("images"), withIntermediateDirectories:true)
        try png.write(to: files.dir.appendingPathComponent("images/one.png"))
        let zip = Process()
        zip.currentDirectoryURL = files.dir
        zip.executableURL = URL(fileURLWithPath:"/usr/bin/zip")
        zip.arguments = ["-q",url.lastPathComponent,"images/one.png"]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        let doc = try SketchImporter(url).load().document
        return try DocumentCodec.decode(DocumentCodec.encode(doc))
    }

    func pixel(_ doc: DesignDocument, _ x: Int, _ y: Int) throws -> [UInt] {
        let png = try Exporter.png(page:doc.pages[0],bounds:CGRect(x:0,y:0,width:60,height:60))
        let image = try #require(NSBitmapImageRep(data:png))
        var values = [UInt](repeating:0,count:4)
        image.getPixel(&values,atX:x,y:y)
        return values
    }

    @Test func wallpaperAboveBackgroundPaint() throws {
        let doc = try document(0,background:true)
        let first = try pixel(doc,6,4)
        #expect(first[0] > 245 && first[1] < 10 && first[2] < 10)
    }

    @Test func tileRepeatsFromTopLeftUnderSecondPaint() throws {
        let doc = try document(0,lower:true)
        let first = try pixel(doc, 6, 4)
        #expect(first[0] > 119 && first[1] > 119 && first[2] < 5 && first[3] == 255)
        #expect(try pixel(doc,46,24) == first)
        #expect(try pixel(doc,34,4)[2] > 119)
        #expect(try pixel(doc,6,15)[2] > 119)
    }

    @Test func centeredFitLeavesLetterboxWhileFillAndStretchCoverIt() throws {
        let fit = try document(3,opacity:0.5)
        #expect(try pixel(fit,10,4)[3] == 0)
        #expect(try (126...129).contains(pixel(fit,10,22)[3]))
        #expect(try pixel(document(1),10,4)[3] == 255)
        #expect(try pixel(document(2),10,4)[3] == 255)
    }
}
