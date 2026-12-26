import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Decode only a single embedded page, without opening a PDF viewer.
/// The native image table stores a bounded, reusable sRGB PNG.
enum SketchPDFPaint {
    static func png(_ data: Data) -> Data? {
        guard data.starts(with: "%PDF-".utf8), let provider = CGDataProvider(data: data as CFData),
              let pdf = CGPDFDocument(provider), !pdf.isEncrypted, pdf.numberOfPages == 1,
              let page = pdf.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width.isFinite, box.height.isFinite, box.width >= 1, box.height >= 1,
              box.width <= 16384, box.height <= 16384 else { return nil }
        let rotated = page.rotationAngle % 180 != 0
        let scale = min(2, 1024 / max(box.width, box.height))
        let width = Int(ceil((rotated ? box.height : box.width) * scale))
        let height = Int(ceil((rotated ? box.width : box.height) * scale))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let target = CGRect(x: 0, y: 0, width: width, height: height)
        context.clear(target)
        // getDrawingTransform may center a small page at 1x. Set the sampling
        // scale explicitly so transparent margins are not introduced.
        let natural = CGRect(x: 0, y: 0, width: rotated ? box.height : box.width,
                             height: rotated ? box.width : box.height)
        context.scaleBy(x: target.width / natural.width, y: target.height / natural.height)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: natural, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        let output = NSMutableData()
        guard let image = context.makeImage(),
              let writer = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer), output.length <= 8 * 1024 * 1024 else { return nil }
        return output as Data
    }
}
