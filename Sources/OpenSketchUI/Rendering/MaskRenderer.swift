import AppKit
import CoreImage
import OpenSketchCore

@MainActor enum MaskRenderer {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let context = CIContext(options: [.workingColorSpace: space, .outputColorSpace: space])

    static func draw(_ node: DesignNode, mask: NodeMask, in destination: CGContext) -> Bool {
        let region = mask.region
        guard region.width > 0, region.height > 0, region.width.isFinite, region.height.isFinite else { return false }
        let ctm = destination.ctm
        let scale = min(max(0.25, max(hypot(ctm.a, ctm.b), hypot(ctm.c, ctm.d))), 4,
                        4096 / region.width, 4096 / region.height, sqrt(16_000_000 / (region.width * region.height)))
        let width = max(1, Int(ceil(region.width * scale))), height = max(1, Int(ceil(region.height * scale)))
        func render(_ nodes: [DesignNode]) -> CGImage? {
            guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.translateBy(x: 0, y: CGFloat(height)); bitmap.scaleBy(x: scale, y: -scale)
            bitmap.translateBy(x: -region.minX, y: -region.minY)
            NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
            for node in nodes { CanvasRenderer.draw(node, in: bitmap) }
            return bitmap.makeImage()
        }
        var source = node
        source.frame.origin = .zero; source.rotation = 0; source.affineTransform = nil; source.style.opacity = 1; source.mask = nil; source.clip = nil
        guard let sourceCG = render([source]), let maskCG = render(mask.nodes) else { return false }
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let maskImage = CIImage(cgImage: maskCG)
        let alpha = maskImage.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": mask.alphaOnly ? CIVector(x: 0, y: 0, z: 0, w: 1) : CIVector(x: 0.2126, y: 0.7152, z: 0.0722, w: 0)])
        // Luminance must also be multiplied by the mask's original alpha.
        let opacity = mask.alphaOnly ? alpha : alpha.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: maskImage])
        let output = CIImage(cgImage: sourceCG).applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: opacity]).cropped(to: extent)
        guard let image = context.createCGImage(output, from: extent, format: .RGBA8, colorSpace: space) else { return false }
        destination.saveGState(); defer { destination.restoreGState() }
        destination.clip(to: region); destination.translateBy(x: region.minX, y: region.maxY); destination.scaleBy(x: 1, y: -1)
        destination.draw(image, in: CGRect(origin: .zero, size: region.size))
        return true
    }
}
