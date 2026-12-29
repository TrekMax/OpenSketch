import AppKit
import CoreImage
import OpenSketchCore

@MainActor enum FilterRenderer {
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let linear = CGColorSpace(name: CGColorSpace.linearSRGB)!
    private static let contexts = [false: CIContext(options: [.workingColorSpace: srgb, .outputColorSpace: srgb]),
                                   true: CIContext(options: [.workingColorSpace: linear, .outputColorSpace: srgb])]
    static func prepareContexts() { _ = contexts }

    private static let arithmetic = CIColorKernel(source: """
    kernel vec4 arithmetic(__sample a, __sample b, vec4 k) {
        vec4 result = clamp(k.x*a*b + k.y*a + k.z*b + vec4(k.w), 0.0, 1.0);
        result.rgb = min(result.rgb, vec3(result.a)); return result;
    }
    """)

    /// Only the isolated filter source is reusable. A backdrop may sample
    /// the new glyphs and must be composited again in the original order.
    final class Cache {
        struct Entry {
            let source: DesignNode
            let scale: CGFloat
            let image: CGImage
        }
        // A Retina blur can exceed four million pixels at 1000%. Evict
        // individual cold results so adjacent tiles reuse the large ones.
        private static let filterBudget = 42 * 1024 * 1024
        private var entries: [UUID: Entry] = [:]
        private var recency: [UUID] = []
        private var filterBytes = 0
        let shadows = MaterialRenderer.ShadowCache()

        // Instances often share the same PNG. Cache by bytes, never the
        // layer ID, so replacing an image invalidates it immediately.
        private(set) var decoded: [Data: CGImage] = [:]
        private var byteCount = 0

        func remember(_ image: CGImage, data: Data) {
            let cost = image.bytesPerRow * image.height + data.count
            let limit = 48 * 1024 * 1024
            guard cost <= limit else { return }
            if decoded.count >= 64 || byteCount + cost > limit {
                decoded.removeAll()
                byteCount = 0
            }
            decoded[data] = image
            byteCount += cost
        }

        func image(for source: DesignNode, scale: CGFloat) -> CGImage? {
            guard let hit = entries[source.id], hit.scale == scale, hit.source == source else { return nil }
            if recency.last != source.id {
                recency.removeAll { $0 == source.id }
                recency.append(source.id)
            }
            return hit.image
        }

        func store(_ image: CGImage, for source: DesignNode, scale: CGFloat) {
            let cost = image.bytesPerRow * image.height
            guard cost <= Self.filterBudget else { return }
            evict(source.id)
            while entries.count >= 32 || filterBytes + cost > Self.filterBudget {
                evict(recency[0])
            }
            entries[source.id] = Entry(source: source, scale: scale, image: image)
            recency.append(source.id)
            filterBytes += cost
        }

        // A persistent viewport changes resolution frequently. Keep decoded
        // document images, but release scale-specific surfaces and CI scratch
        // once the response has been copied to the pipe. Pan tiles keep their LRU.
        @MainActor func finishViewport() {
            guard !entries.isEmpty else { return }
            entries.removeAll()
            recency.removeAll()
            filterBytes = 0
            for context in FilterRenderer.contexts.values { context.clearCaches() }
        }

        private func evict(_ id: UUID) {
            guard let entry = entries.removeValue(forKey: id) else { return }
            recency.removeAll { $0 == id }
            filterBytes -= entry.image.bytesPerRow * entry.image.height
        }
    }

    static func draw(_ node: DesignNode, filter: NodeFilter, in destination: CGContext, cache: Cache? = nil) -> Bool {
        guard (try? filter.validate()) != nil else { return false }
        let region = filter.region
        // Match the output scale up to a bounded 16M-pixel intermediate.
        let ctm = destination.ctm
        let requested = max(0.25, max(hypot(ctm.a, ctm.b), hypot(ctm.c, ctm.d)))
        // Retain full device resolution at 1000% on Retina while bounding
        // the whole source region needed by offset and blur primitives.
        let scale = min(requested, 24, 4096 / region.width, 4096 / region.height,
                        sqrt(16_000_000 / (region.width * region.height)))
        let width = max(1, Int(ceil(region.width * scale))), height = max(1, Int(ceil(region.height * scale)))
        func composite(_ image: CGImage) {
            destination.saveGState()
            defer { destination.restoreGState() }
            destination.clip(to: region)
            destination.translateBy(x: region.minX, y: region.maxY)
            destination.scaleBy(x: 1, y: -1)
            destination.draw(image, in: CGRect(origin: .zero, size: region.size))
        }
        if let cached = cache?.image(for: node, scale: scale) {
            composite(cached)
            return true
        }
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        bitmap.translateBy(x: 0, y: CGFloat(height)); bitmap.scaleBy(x: scale, y: -scale)
        bitmap.translateBy(x: -region.minX, y: -region.minY)
        var sourceNode = node
        sourceNode.frame.origin = .zero; sourceNode.rotation = 0; sourceNode.affineTransform = nil; sourceNode.filter = nil; sourceNode.clip = nil; sourceNode.style.opacity = 1
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        CanvasRenderer.draw(sourceNode, in: bitmap)
        NSGraphicsContext.restoreGraphicsState()
        guard let sourceCG = bitmap.makeImage() else { return false }
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        guard let output = coreImage(sourceCG, filter: filter, scale: scale, extent: extent)
                ?? BitmapFilter.render(sourceCG, filter: filter, scale: scale) else { return false }
        cache?.store(output, for: node, scale: scale)
        composite(output)
        return true
    }

    private static func coreImage(_ sourceCG: CGImage, filter: NodeFilter, scale: Double, extent: CGRect) -> CGImage? {
        let region = filter.region, height = sourceCG.height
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
            case .componentTransfer:
                guard let functions = primitive.transfers, let output = componentTransfer(input, functions: functions, extent: extent) else { return nil }
                image = output
            case .morphology:
                let radiusX = floor(primitive.x * scale), radiusY = floor(primitive.y * scale)
                if radiusX == 0 && radiusY == 0 { image = input }
                else {
                    image = input.applyingFilter(primitive.mode == "dilate" ? "CIMorphologyRectangleMaximum" : "CIMorphologyRectangleMinimum",
                        parameters: ["inputWidth": radiusX * 2 + 1, "inputHeight": radiusY * 2 + 1])
                }
            case .composite:
                let background=primitive.input2.flatMap{named[$0]} ?? previous
                if primitive.mode == "arithmetic" {
                    guard let v=primitive.values,v.count==4,let output=arithmetic?.apply(extent:extent,arguments:[input,background,CIVector(x:v[0],y:v[1],z:v[2],w:v[3])]) else{return nil}
                    image=output
                } else {
                    let name=["out":"CISourceOutCompositing","atop":"CISourceAtopCompositing","xor":"CIXorCompositing"][primitive.mode ?? ""] ?? "CISourceOverCompositing"
                    image=input.applyingFilter(name,parameters:[kCIInputBackgroundImageKey:background])
                }
            case .merge:
                var merged = CIImage(color: .clear).cropped(to: extent)
                for name in primitive.inputs ?? [] { if let layer = named[name] { merged = layer.composited(over: merged) } }
                image = merged
            case .colorMatrix:
                guard let v = primitive.values, v.count == 20 else { return nil }
                image = input.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x:v[0],y:v[1],z:v[2],w:v[3]), "inputGVector": CIVector(x:v[5],y:v[6],z:v[7],w:v[8]),
                    "inputBVector": CIVector(x:v[10],y:v[11],z:v[12],w:v[13]), "inputAVector": CIVector(x:v[15],y:v[16],z:v[17],w:v[18]),
                    "inputBiasVector": CIVector(x:v[4],y:v[9],z:v[14],w:v[19])])
            case .blend:
                let background = primitive.input2.flatMap { named[$0] } ?? previous
                let filter = ["multiply":"CIMultiplyBlendMode","screen":"CIScreenBlendMode","darken":"CIDarkenBlendMode","lighten":"CILightenBlendMode"][primitive.mode ?? ""] ?? "CISourceOverCompositing"
                image = input.applyingFilter(filter, parameters: [kCIInputBackgroundImageKey: background])
            case .blur:
                if primitive.x == 0 && primitive.y == 0 { image = input }
                else if primitive.x == primitive.y {
                    image = input.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: primitive.x * scale])
                } else {
                    guard let inputCG=contexts[filter.linearRGB]?.createCGImage(input,from:extent,format:.RGBA8,colorSpace:srgb),
                          let blurred=anisotropic(inputCG,sigmaX:primitive.x*scale,sigmaY:primitive.y*scale) else{return nil}
                    image=CIImage(cgImage:blurred)
                }
            case .offset:
                image = input.transformed(by: CGAffineTransform(translationX: primitive.x * scale, y: -primitive.y * scale))
            case .flood:
                image = CIImage(color: CIColor(red: primitive.color.red, green: primitive.color.green,
                                               blue: primitive.color.blue, alpha: primitive.color.alpha)).cropped(to: extent)
            case .compositeIn:
                let background = primitive.input2.flatMap { named[$0] } ?? previous
                image = input.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: background])
            }
            let subregion=primitive.region.map{CGRect(x:($0.minX-region.minX)*scale,y:CGFloat(height)-($0.maxY-region.minY)*scale,width:$0.width*scale,height:$0.height*scale).intersection(extent)} ?? extent
            previous = image.cropped(to: subregion)
            if let name = primitive.result { named[name] = previous }
        }
        return contexts[filter.linearRGB]?.createCGImage(previous, from: extent, format: .RGBA8, colorSpace: srgb)
    }

    private static func componentTransfer(_ input: CIImage, functions: [FilterTransfer], extent: CGRect) -> CIImage? {
        guard functions.count == 4 else { return nil }
        func number(_ value: Double) -> String { String(format: "%.12f", locale: Locale(identifier: "en_US_POSIX"), value) }
        func expression(_ function: FilterTransfer, channel: String) -> String {
            switch function.kind {
            case .identity: return channel
            case .linear: return "(\(number(function.slope))*\(channel)+\(number(function.intercept)))"
            case .gamma: return "(\(number(function.amplitude))*pow(max(\(channel),0.0000001),\(number(function.exponent)))+\(number(function.offset)))"
            case .table, .discrete:
                let table = function.table
                guard let last = table.last else { return channel }
                var result = number(last)
                if table.count > 1 {
                    let steps = function.kind == .table ? table.count - 1 : table.count
                    for i in (0..<(table.count - 1)).reversed() {
                        let value = function.kind == .table
                            ? "mix(\(number(table[i])),\(number(table[i + 1])),clamp(\(channel)*\(number(Double(steps)))-\(number(Double(i))),0.0,1.0))"
                            : number(table[i])
                        result = "(\(channel)<\(number(Double(i + 1) / Double(steps)))?\(value):\(result))"
                    }
                }
                return result
            }
        }
        let channels = zip(functions, ["v.r", "v.g", "v.b", "v.a"]).map { expression($0.0, channel: $0.1) }
        let source = "kernel vec4 transfer(__sample s) { vec4 v=unpremultiply(s); vec4 o=clamp(vec4(\(channels.joined(separator: ","))),0.0,1.0); return premultiply(o); }"
        return CIColorKernel(source: source)?.apply(extent: extent, arguments: [input])
    }

    /// Perform each pass on disjoint bands. A horizontal band owns complete rows,
    /// a vertical band owns complete columns, preserving the Float summation order.
    private static func bands(_ count: Int, pixels: Int, _ work: @Sendable (Range<Int>) -> Void) {
        guard pixels >= 262_144, count >= 16 else { work(0..<count); return }
        let parts = 8
        DispatchQueue.concurrentPerform(iterations: parts) { index in
            work((index * count / parts)..<((index + 1) * count / parts))
        }
    }

    static func anisotropic(_ image: CGImage, sigmaX: Double, sigmaY: Double) -> CGImage? {
        let width = image.width, height = image.height
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: image.colorSpace ?? srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = bitmap.data else { return nil }
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        typealias Pixel = SIMD4<Float>
        // concurrentPerform joins before swapping or freeing the buffers.
        // Every band writes distinct pixels and reads only the previous pass.
        let size = width * height
        var pixels = UnsafeMutablePointer<Pixel>.allocate(capacity: size)
        var scratch = UnsafeMutablePointer<Pixel>.allocate(capacity: size)
        defer { pixels.deallocate(); scratch.deallocate() }
        nonisolated(unsafe) let bytes = data.assumingMemoryBound(to: SIMD4<UInt8>.self)
        nonisolated(unsafe) let input = pixels
        bands(size, pixels: size) { range in
            for i in range { input[i] = Pixel(bytes[i]) }
        }
        for (sigma, horizontal) in [(sigmaX, true), (sigmaY, false)] where sigma > 0 {
            // Three odd-width boxes approximate the Gaussian. Transparent samples
            // beyond either edge contribute zero, but still count in the divisor.
            let ideal = sqrt(4 * sigma * sigma + 1)
            var lower = Int(floor(ideal))
            if lower.isMultiple(of: 2) { lower -= 1 }
            lower = max(1, lower)
            let count = Int(((12 * sigma * sigma - 3 * Double(lower * lower) - 12 * Double(lower) - 9)
                / (-4 * Double(lower) - 4)).rounded())
            for pass in 0..<3 {
                let radius = (lower - 1) / 2 + (pass < count ? 0 : 1)
                if radius == 0 { continue }
                let divisor = Float(2 * radius + 1)
                nonisolated(unsafe) let src = pixels, dst = scratch
                if horizontal {
                    bands(height, pixels: size) { rows in
                        for y in rows {
                            let row = y * width
                            var sum = Pixel.zero
                            for x in 0...min(radius, width - 1) { sum += src[row + x] }
                            for x in 0..<width {
                                dst[row + x] = sum / divisor
                                if x >= radius { sum -= src[row + x - radius] }
                                if x + radius + 1 < width { sum += src[row + x + radius + 1] }
                            }
                        }
                    }
                } else {
                    bands(width, pixels: size) { columns in
                        let left = columns.lowerBound
                        let range = 0..<columns.count
                        var sums = [Pixel](repeating: .zero, count: columns.count)
                        for y in 0...min(radius, height - 1) {
                            let row = y * width + left
                            for x in range { sums[x] += src[row + x] }
                        }
                        for y in 0..<height {
                            let row = y * width + left
                            for x in range { dst[row + x] = sums[x] / divisor }
                            if y >= radius {
                                let out = (y - radius) * width + left
                                for x in range { sums[x] -= src[out + x] }
                            }
                            if y + radius + 1 < height {
                                let next = (y + radius + 1) * width + left
                                for x in range { sums[x] += src[next + x] }
                            }
                        }
                    }
                }
                swap(&pixels, &scratch)
            }
        }
        // Round only once, after both axes.
        nonisolated(unsafe) let output = data.assumingMemoryBound(to: UInt8.self)
        pixels.withMemoryRebound(to: Float.self, capacity: size * 4) { components in
            nonisolated(unsafe) let channels = components
            bands(size * 4, pixels: size) { range in
                for i in range { output[i] = UInt8(min(255, max(0, channels[i].rounded()))) }
            }
        }
        return bitmap.makeImage()
    }
}
