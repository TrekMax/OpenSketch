import AppKit
import CoreImage
import OpenSketchCore

@MainActor enum FilterRenderer {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let linear = CGColorSpace(name: CGColorSpace.linearSRGB)!
    private static let contexts = [false: CIContext(options: [.workingColorSpace: srgb, .outputColorSpace: srgb]),
                                   true: CIContext(options: [.workingColorSpace: linear, .outputColorSpace: srgb])]

    static func draw(_ node: DesignNode, filter: NodeFilter, in destination: CGContext) -> Bool {
        guard (try? filter.validate()) != nil else { return false }
        let region = filter.region
        // Match the output scale up to a bounded 16M-pixel intermediate.
        let ctm = destination.ctm
        let requested = max(0.25, max(hypot(ctm.a, ctm.b), hypot(ctm.c, ctm.d)))
        let scale = min(requested, 4, 4096 / region.width, 4096 / region.height,
                        sqrt(16_000_000 / (region.width * region.height)))
        let width = max(1, Int(ceil(region.width * scale))), height = max(1, Int(ceil(region.height * scale)))
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        bitmap.translateBy(x: 0, y: CGFloat(height)); bitmap.scaleBy(x: scale, y: -scale)
        bitmap.translateBy(x: -region.minX, y: -region.minY)
        var sourceNode = node
        sourceNode.frame.origin = .zero; sourceNode.rotation = 0; sourceNode.filter = nil; sourceNode.clip = nil; sourceNode.style.opacity = 1
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        CanvasRenderer.draw(sourceNode, in: bitmap)
        NSGraphicsContext.restoreGraphicsState()
        guard let sourceCG = bitmap.makeImage() else { return false }
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let source = CIImage(cgImage: sourceCG)
        let alpha = source.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
        var named = ["SourceGraphic": source, "SourceAlpha": alpha]
        var previous = source
        for primitive in filter.primitives {
            let input = primitive.input.flatMap { named[$0] } ?? previous
            let image: CIImage
            switch primitive.kind {
            case .blur:
                if primitive.x == 0 && primitive.y == 0 { image = input }
                else if primitive.x == primitive.y {
                    image = input.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: primitive.x * scale])
                } else { return false }
            case .offset:
                image = input.transformed(by: CGAffineTransform(translationX: primitive.x * scale, y: -primitive.y * scale))
            case .flood:
                image = CIImage(color: CIColor(red: primitive.color.red, green: primitive.color.green,
                                               blue: primitive.color.blue, alpha: primitive.color.alpha)).cropped(to: extent)
            case .compositeIn:
                let background = primitive.input2.flatMap { named[$0] } ?? previous
                image = input.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: background])
            }
            previous = image.cropped(to: extent)
            if let name = primitive.result { named[name] = previous }
        }
        guard let output = contexts[filter.linearRGB]?.createCGImage(previous, from: extent, format: .RGBA8, colorSpace: srgb) else { return false }
        destination.saveGState(); defer { destination.restoreGState() }
        destination.clip(to: region)
        destination.translateBy(x: region.minX, y: region.maxY)
        destination.scaleBy(x: 1, y: -1)
        destination.draw(output, in: CGRect(origin: .zero, size: region.size))
        return true
    }

}
