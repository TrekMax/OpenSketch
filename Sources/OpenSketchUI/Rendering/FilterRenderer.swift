import AppKit
import CoreImage
import Synchronization
import OpenSketchCore

@MainActor enum FilterRenderer {
    nonisolated private static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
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
        fileprivate var usedViewportContext = false
        fileprivate var pending: PreparedBlur?

        func finishBlur() {
            pending?.work?.wait()
            pending = nil
        }

        let shadows = MaterialRenderer.ShadowCache()

        // Instances often share the same PNG. Cache by bytes, never the
        // layer ID, so replacing an image invalidates it immediately.
        let decoded = BitmapCache<Data>(byteLimit: 48 * 1024 * 1024, countLimit: 64)

        let photos = BitmapCache<AdjustedPhotoKey>(byteLimit: 12 * 1024 * 1024, countLimit: 64)

        func remember(_ image: CGImage, data: Data) {
            decoded.store(image, for: data, sourceBytes: data.count)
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
            finishBlur()
            guard usedViewportContext || !entries.isEmpty else { return }
            usedViewportContext = false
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

    static func draw(_ node: DesignNode, filter: NodeFilter, in destination: CGContext,
                     cache: Cache? = nil, viewport: CGRect? = nil) -> Bool {
        guard (try? filter.validate()) != nil else { return false }
        let region = filter.region
        let ctm = destination.ctm
        let requested = max(0.25, max(hypot(ctm.a, ctm.b), hypot(ctm.c, ctm.d)))
        let scale = rasterScale(region, requested)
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
        if let pending = cache?.pending, pending.node.id == node.id, pending.node == node,
           pending.scale == scale, ctm.b == 0, ctm.c == 0, min(abs(ctm.a), abs(ctm.d)) >= scale,
           pending.viewport == viewport {
            pending.work?.wait()
            cache?.pending = nil
            if let image = pending.output.pixels.withLock({ $0 }) {
                composite(image)
                return true
            }
        }
        guard let sourceCG = sourceImage(node, region: region, scale: scale) else { return false }
        let width = sourceCG.width, height = sourceCG.height
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        // Cropped viewport results are disposable. Keep interpolation
        // padding and the original image transform. For rotation, shear or
        // horizontal minification, keep the full filter sampling footprint.
        var columns: Range<Int>?
        if let viewport, ctm.b == 0, ctm.c == 0, abs(ctm.a) >= scale, region.intersects(viewport) {
            let visible = viewport.intersection(region)
            columns = samples(visible.minX, visible.maxX, origin: region.minX, span: region.width, count: width)
        }
        if viewport != nil { cache?.usedViewportContext = true }
        guard let output = coreImage(sourceCG, filter: filter, scale: scale, extent: extent)
                ?? BitmapFilter.render(sourceCG, filter: filter, scale: scale, columns: columns) else { return false }
        if viewport == nil { cache?.store(output, for: node, scale: scale) }
        composite(output)
        return true
    }

    private static func rasterScale(_ region: CGRect, _ requested: CGFloat) -> CGFloat {
        min(requested, 24, 4096 / region.width, 4096 / region.height,
            sqrt(16_000_000 / (region.width * region.height)))
    }

    private static func sourceImage(_ node: DesignNode, region: CGRect, scale: CGFloat) -> CGImage? {
        let width = max(1, Int(ceil(region.width * scale))), height = max(1, Int(ceil(region.height * scale)))
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        bitmap.translateBy(x: 0, y: CGFloat(height)); bitmap.scaleBy(x: scale, y: -scale)
        bitmap.translateBy(x: -region.minX, y: -region.minY)
        var sourceNode = node
        sourceNode.frame.origin = .zero
        sourceNode.rotation = 0
        sourceNode.affineTransform = nil
        sourceNode.filter = nil
        sourceNode.clip = nil
        sourceNode.style.opacity = 1
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        CanvasRenderer.draw(sourceNode, in: bitmap)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.makeImage()
    }

    private static func samples(_ start: CGFloat, _ end: CGFloat, origin: CGFloat, span: CGFloat,
                                count: Int) -> Range<Int> {
        let density = CGFloat(count) / span
        let lower = max(0, Int(floor((start - origin) * density)) - 16)
        let upper = min(count, Int(ceil((end - origin) * density)) + 16)
        return lower..<upper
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
    nonisolated private static func bands(_ count: Int, pixels: Int, _ work: @Sendable (Range<Int>) -> Void) {
        guard pixels >= 262_144, count >= 16 else { work(0..<count); return }
        let parts = 8
        DispatchQueue.concurrentPerform(iterations: parts) { index in
            work((index * count / parts)..<((index + 1) * count / parts))
        }
    }

    // Three odd-width boxes approximate a Gaussian. Transparent samples
    // beyond the image edges still count in the divisor.
    nonisolated private static func radii(_ sigma: Double) -> [Int] {
        guard sigma > 0 else { return [] }
        let ideal = sqrt(4 * sigma * sigma + 1)
        var lower = Int(floor(ideal))
        if lower.isMultiple(of: 2) { lower -= 1 }
        lower = max(1, lower)
        let count = Int(((12 * sigma * sigma - 3 * Double(lower * lower) - 12 * Double(lower) - 9)
            / (-4 * Double(lower) - 4)).rounded())
        return (0..<3).map { (lower - 1) / 2 + ($0 < count ? 0 : 1) }.filter { $0 > 0 }
    }

    nonisolated static func anisotropic(_ image: CGImage, sigmaX: Double, sigmaY: Double,
                                        columns: Range<Int>? = nil, rows: Range<Int>? = nil) -> CGImage? {
        let width = image.width, height = image.height
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: image.colorSpace ?? srgb,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = bitmap.data else { return nil }
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        typealias Pixel = SIMD4<Float>
        let xRadii = radii(sigmaX), yRadii = radii(sigmaY)
        let kept = columns ?? 0..<width
        guard kept.lowerBound >= 0, kept.upperBound <= width, !kept.isEmpty else { return nil }
        let outputRows = rows ?? 0..<height
        guard outputRows.lowerBound >= 0, outputRows.upperBound <= height, !outputRows.isEmpty else { return nil }
        // Only the middle slab needs Float storage. Restore the transparent
        // rows in each narrow vertical strip before running any box pass.
        let stride = kept.count
        let empty = [UInt8](repeating: 0, count: width * 4)
        var first = 0, last = height
        while first < last && memcmp(data.advanced(by: 4 * width * first), empty, width * 4) == 0 { first += 1 }
        if first == last { return bitmap.makeImage() }
        while last > first && memcmp(data.advanced(by: 4 * width * (last - 1)), empty, width * 4) == 0 { last -= 1 }
        let active = first..<last
        let size = stride * active.count
        // Every row starts at x=0, including the discarded prefix. Changing
        // that starting point changes floating-point cancellation at the tail.
        // Only the selected columns need survive the horizontal passes.
        nonisolated(unsafe) let bytes = data.assumingMemoryBound(to: SIMD4<UInt8>.self)
        // Release large scratch pages immediately instead of letting the
        // persistent renderer retain previous zoom levels in malloc's cache.
        let byteCount = size * MemoryLayout<Pixel>.stride
        let mapped = byteCount >= 4 * 1024 * 1024
        nonisolated(unsafe) let pixels: UnsafeMutablePointer<Pixel>
        if mapped {
            guard let storage = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
                  storage != MAP_FAILED else { return nil }
            pixels = storage.bindMemory(to: Pixel.self, capacity: size)
        } else {
            pixels = .allocate(capacity: size)
        }
        defer {
            if mapped { munmap(pixels, byteCount) }
            else { pixels.deallocate() }
        }
        // Work backwards from the last required sample. The next box
        // needs its right halo, but never the remaining suffix.
        var end = kept.upperBound
        let passes = xRadii.reversed().map { radius in
            defer { end = min(width, end + radius) }
            return (radius, end)
        }.reversed()
        let inputWidth = end
        bands(active.count, pixels: inputWidth * active.count) { rows in
            var src = UnsafeMutablePointer<Pixel>.allocate(capacity: inputWidth)
            var dst = UnsafeMutablePointer<Pixel>.allocate(capacity: inputWidth)
            defer { src.deallocate(); dst.deallocate() }
            for y in rows {
                let input = bytes.advanced(by: (y + active.lowerBound) * width)
                let row = pixels.advanced(by: y * stride)
                if memcmp(input, empty, inputWidth * 4) == 0 {
                    memset(row, 0, stride * MemoryLayout<Pixel>.stride)
                    continue
                }
                for x in 0..<inputWidth { src[x] = Pixel(input[x]) }
                for (radius, limit) in passes {
                    let divisor = Float(2 * radius + 1)
                    var sum = Pixel.zero
                    for x in 0...min(radius, width - 1) { sum += src[x] }
                    for x in 0..<limit {
                        dst[x] = sum / divisor
                        if x >= radius { sum -= src[x - radius] }
                        if x + radius + 1 < width && x + 1 < limit { sum += src[x + radius + 1] }
                    }
                    swap(&src, &dst)
                }
                row.update(from: src.advanced(by: kept.lowerBound), count: stride)
            }
        }
        // Each band owns disjoint columns. Save the outgoing samples in a
        // ring before overwriting them, instead of allocating a second image.
        bands(stride, pixels: stride * height) { band in
            let chunk = min(32, band.count)
            let depth = yRadii.map { min($0, height - $0) }.max() ?? 0
            let ring = UnsafeMutablePointer<Pixel>.allocate(capacity: max(1, depth * chunk))
            let base = UnsafeMutablePointer<Pixel>.allocate(capacity: height * chunk)
            defer { ring.deallocate(); base.deallocate() }
            var lo = band.lowerBound
            while lo < band.upperBound {
                let count = min(chunk, band.upperBound - lo)
                defer { lo += count }
                let rowBytes = count * MemoryLayout<Pixel>.stride
                memset(base, 0, active.lowerBound * rowBytes)
                memset(base.advanced(by: active.upperBound * count), 0, (height - active.upperBound) * rowBytes)
                for y in 0..<active.count {
                    let src = pixels.advanced(by: y * stride + lo)
                    base.advanced(by: (y + active.lowerBound) * count).update(from: src, count: count)
                }
                for radius in yRadii {
                    // For a kernel wider than the image only the first
                    // height - radius input rows will ever leave the window.
                    let slots = max(1, min(radius, height - radius))
                    let divisor = Float(2 * radius + 1)
                    var sums = [Pixel](repeating: .zero, count: count)
                    for y in 0...min(radius, height - 1) {
                        let row = base.advanced(by: y * count)
                        for x in 0..<count { sums[x] += row[x] }
                    }
                    for y in 0..<height {
                        let row = base.advanced(by: y * count)
                        let past = ring.advanced(by: max(0, y - radius) % slots * count)
                        let save = ring.advanced(by: y % slots * count)
                        for x in 0..<count {
                            let sample = row[x]
                            row[x] = sums[x] / divisor
                            if y >= radius { sums[x] -= past[x] }
                            if y + radius < height { save[x] = sample }
                        }
                        if y + radius + 1 < height {
                            let next = base.advanced(by: (y + radius + 1) * count)
                            for x in 0..<count { sums[x] += next[x] }
                        }
                    }
                }

                base.withMemoryRebound(to: Float.self, capacity: height * count * 4) { channels in
                    for y in outputRows {
                        let src = channels.advanced(by: y * count * 4)
                        let dst = UnsafeMutableRawPointer(bytes.advanced(by: y * width + kept.lowerBound + lo))
                            .assumingMemoryBound(to: UInt8.self)
                        for i in 0..<(count * 4) { dst[i] = UInt8(min(255, max(0, src[i].rounded()))) }
                    }
                }
            }
        }
        return bitmap.makeImage()
    }
}

extension FilterRenderer {
    // Never move AppKit drawing, clipping or cache access off the main actor.
    // A single large isolated blur can run on immutable source pixels while
    // earlier siblings are being painted. Join it at its original paint slot.
    fileprivate struct PreparedBlur {
        let node: DesignNode
        let scale: CGFloat
        let viewport: CGRect
        let work: DispatchWorkItem?
        let output: Output

        final class Output: Sendable {
            let pixels: Mutex<CGImage?>
            init(_ image: CGImage?) { pixels = Mutex(image) }
        }
    }

    @discardableResult static func prepareBlur(_ nodes: [DesignNode], scale: CGFloat, viewport: CGRect,
        visible: (UUID) -> Bool, cache: Cache) -> UUID? {
        guard cache.pending == nil, scale >= 4 else { return nil }
        // Only pure translations preserve the same scale and local crop
        // throughout this short look-ahead. Other branches draw normally.
        var budget = 256
        func visit(_ nodes: [DesignNode], in viewport: CGRect) -> UUID? {
            for node in nodes {
                guard budget > 0 else { break }
                budget -= 1
                guard node.isVisible, visible(node.id), node.rotation == 0, node.affineTransform == nil,
                      node.mask == nil, node.style.backdrops == nil else { continue }
                let local = viewport.applying(SceneGeometry.localTransform(for: node).inverted())
                guard let filter = node.filter else {
                    if !node.children.isEmpty, let id = visit(node.children, in: local) { return id }
                    continue
                }
                let region = filter.region
                // An edited oval is a path. Limit speculative rasterization to
                // short outlines so a complex drawing cannot delay its siblings.
                let simplePath = node.kind == .path && (1...64).contains(node.path.commands.count)
                guard node.children.isEmpty, node.kind == .ellipse || node.kind == .rectangle || simplePath,
                      node.image == nil, node.style.shadows == nil, node.style.fillPattern == nil,
                      node.style.lowerFills == nil, region.intersects(local),
                      let blur = filter.singleSRGBSourceBlur, blur.x == blur.y, blur.x > 0,
                      (try? filter.validate()) != nil else { continue }
                let factor = rasterScale(region, scale)
                let area = ceil(region.width * factor) * ceil(region.height * factor)
                // At most one 6 MP source. Even a named result fits the
                // bitmap fallback's seven-buffer limit.
                guard (1_000_000...6_000_000).contains(area),
                      let image = sourceImage(node, region: region, scale: factor) else { continue }
                let extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                let areaToDraw = local.intersection(region)
                let columns = samples(areaToDraw.minX, areaToDraw.maxX, origin: region.minX,
                                      span: region.width, count: image.width)
                let rows = samples(areaToDraw.minY, areaToDraw.maxY, origin: region.minY,
                                   span: region.height, count: image.height)
                cache.usedViewportContext = true
                let result = coreImage(image, filter: filter, scale: factor, extent: extent)
                let output = PreparedBlur.Output(result)
                var work: DispatchWorkItem?
                if result == nil {
                    let sigma = blur.x * factor
                    let job = DispatchWorkItem { @Sendable in
                        let blurred = anisotropic(image, sigmaX: sigma, sigmaY: sigma, columns: columns, rows: rows)
                        output.pixels.withLock { $0 = blurred }
                    }
                    work = job
                    DispatchQueue.global(qos: .userInitiated).async(execute: job)
                }
                cache.pending = PreparedBlur(node: node, scale: factor, viewport: local, work: work, output: output)
                return node.id
            }
            return nil
        }
        return visit(nodes, in: viewport)
    }
}
