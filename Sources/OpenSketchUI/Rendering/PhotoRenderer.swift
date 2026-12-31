import AppKit
import Accelerate
import OpenSketchCore

extension CanvasRenderer {
    static func decoded(_ image: EmbeddedImage, cache: FilterRenderer.Cache?, immediately: Bool = false) -> CGImage? {
        guard let edit = image.adjustment else { return originalBitmap(image, cache: cache, immediately: immediately) }
        if let hit = cache?.photo, hit.source == image { return hit.output }
        guard edit.isValid, let original = originalBitmap(image, cache: cache, immediately: immediately) else { return nil }
        let pixels = edit.crop.applying(CGAffineTransform(scaleX: image.pixelSize.width, y: image.pixelSize.height))
        guard let cropped = original.cropping(to: pixels.integral) else { return nil }
        if edit.brightness == 0 && edit.contrast == 1 && edit.saturation == 1 { return cropped }
        // Work on straight sRGB channels, then premultiply again. vImage also
        // works in the headless export worker without a Metal context.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8,
                                      bytesPerRow: cropped.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data else { return nil }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        let weights = [0.2126, 0.7152, 0.0722]
        var matrix = [Int16]()
        for (i, weight) in weights.enumerated() {
            for j in 0..<3 {
                let coefficient = (1 - edit.saturation) * weight + (i == j ? edit.saturation : 0)
                matrix.append(Int16((coefficient * edit.contrast * 4096).rounded()))
            }
            matrix.append(0)
        }
        matrix.append(contentsOf: [0, 0, 0, 4096])
        let bias = Int32(((edit.brightness + 0.5 * (1 - edit.contrast)) * 255 * 4096).rounded())
        var source = vImage_Buffer(data: bytes, height: UInt(cropped.height), width: UInt(cropped.width), rowBytes: context.bytesPerRow)
        var destination = source
        let flags = vImage_Flags(kvImageNoFlags)
        guard vImageUnpremultiplyData_RGBA8888(&source, &destination, flags) == kvImageNoError,
              vImageMatrixMultiply_ARGB8888(&source, &destination, matrix, 4096, nil, [bias, bias, bias, 0], flags) == kvImageNoError,
              vImagePremultiplyData_RGBA8888(&source, &destination, flags) == kvImageNoError,
              let bitmap = context.makeImage() else { return nil }
        if bitmap.bytesPerRow * bitmap.height <= 12 * 1024 * 1024 { cache?.photo = (image, bitmap) }
        return bitmap
    }

    /// Do not leak cropped-out pixels by embedding the source file in SVGs.
    static func visibleBitmap(_ image: EmbeddedImage) -> EmbeddedImage? {
        guard image.adjustment != nil else { return image }
        guard let bitmap = decoded(image, cache: nil),
              let png = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:]) else { return nil }
        var visible = image
        visible.data = png
        visible.mimeType = "image/png"
        visible.pixelSize = CGSize(width: bitmap.width, height: bitmap.height)
        visible.adjustment = nil
        return visible
    }
}
