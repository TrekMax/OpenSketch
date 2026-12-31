import AppKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct SketchMaterialTests {
    typealias Layer = SketchSymbolTests.Layer
    let f = SketchSymbolTests()
    let red: Layer = ["red":1,"green":0,"blue":0]
    let blue: Layer = ["red":0,"green":0,"blue":1]

    func box(_ id: String, _ x: Int, _ y: Int, _ size: Int, _ style: Layer) -> Layer {
        var n = f.layer("rectangle",id)
        n["frame"] = ["x":x,"y":y,"width":size,"height":size]
        n["style"] = style
        return n
    }

    func render(_ nodes: [Layer]) throws -> NSBitmapImageRep {
        defer { try? FileManager.default.removeItem(at:f.files.dir) }
        let url = try f.archive(nodes,[])
        let doc = try SketchImporter(url).load().document
        let reopened = try DocumentCodec.decode(DocumentCodec.encode(doc))
        #expect(doc == reopened)
        return try #require(NSBitmapImageRep(data:Exporter.png(page:reopened.pages[0],bounds:CGRect(x:0,y:0,width:80,height:80))))
    }

    func rgba(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> [UInt] {
        var pixel = [UInt](repeating:0,count:4)
        image.getPixel(&pixel,atX:x,y:y)
        return pixel
    }

    @Test func shadowDirectionsInnerSpreadAndDisabledPaint() throws {
        let shadows: [Layer] = [["color":blue,"offsetY":6,"spread":2],
                                ["color":red,"offsetX":6,"isInnerShadow":true],
                                ["color":red,"offsetX":-12,"isEnabled":false]]
        let image = try render([box("card",20,20,40,["fills":[["color":["red":1,"green":1,"blue":1]]],"shadows":shadows])])
        #expect(rgba(image,40,67) == [0,0,255,255])
        #expect(rgba(image,22,40) == [255,0,0,255])
        #expect(rgba(image,40,40) == [255,255,255,255])
        #expect(rgba(image,15,40)[3] == 0 && rgba(image,40,16)[3] == 0)
    }

    @Test func gaussianLayerExtendsOutsideShape() throws {
        let pic = try render([box("soft",20,20,40,["fills":[["color":red]],"blurs":[["type":0,"radius":8,"isEnabled":true]]])])
        #expect((5...155).contains(rgba(pic,18,40)[3]))
        #expect(rgba(pic,40,40)[3] >= 250)
    }

    @Test func extraSamplingControlsWhetherOutsideColorEntersLens() throws {
        for margin in [0, 16] {
            let blur: Layer = ["type":3,"radius":8,"extraSamplingRegion":margin,"isEnabled":true]
            let pic = try render([box("red",0,0,80,["fills":[["color":red]]]),
                                  box("blue",40,0,80,["fills":[["color":blue]]]),
                                  box("lens",20,20,20,["blurs":[blur]])])
            let blueValue = rgba(pic,39,30)[2]
            #expect(margin == 0 ? blueValue == 0 : blueValue > 50)
        }
    }

    @Test func offCenterBackdropKeepsOrientationAndDesaturates() throws {
        let effect: Layer = ["type":3,"radius":2,"saturation":0,"brightness":1,"isEnabled":true]
        let image = try render([box("red",0,0,80,["fills":[["color":red]]]),
                                box("blue",0,40,80,["fills":[["color":blue]]]),
                                box("lens",4,4,20,["blurs":[effect]])])
        let pixel = rgba(image,10,10)
        #expect((50...58).contains(pixel[0]) && pixel[0] == pixel[1] && pixel[1] == pixel[2])
        #expect(rgba(image,10,70) == [0,0,255,255])
    }

    @Test func backdropSamplesEarlierSiblingsOnlyInsideMaterial() throws {
        for kind in [3,4] {
            let effect: Layer = ["type":kind,"radius":12,"saturation":1,"brightness":1,"isEnabled":true,"depth":0.5,"distortion":0.4]
            let image = try render([box("red",0,0,80,["fills":[["color":red]]]),
                                    box("blue",40,0,80,["fills":[["color":blue]]]),
                                    box("lens",20,20,40,["blurs":[effect]])])
            let center = rgba(image,39,40)
            #expect(center[0] > 60 && center[2] > 60 && center[3] == 255)
            #expect(rgba(image,39,10) == [255,0,0,255])
        }
    }
}

extension SketchMaterialTests {
    @Test func invertedGlassCoversTheWholeShapeRightUpToTheCrop() throws {
        let effect: Layer = ["type": 4, "isEnabled": true, "radius": 0, "depth": 1,
                             "distortion": -1, "saturation": 0, "skipLightingEffects": true]
        let image = try render([box("red", 0, 0, 80, ["fills": [["color": red]]]),
                                box("glass", 0, 0, 60, ["blurs": [effect]])])
        // A constant red background, desaturated everywhere inside the lens.
        for (x, y) in [(0, 30), (59, 30), (30, 0), (30, 59), (30, 30)] {
            let pixel = rgba(image, x, y)
            #expect((50...58).contains(pixel[0]) && pixel[0] == pixel[1] && pixel[1] == pixel[2])
        }
        #expect(rgba(image, 60, 30) == [255, 0, 0, 255])
    }
}
