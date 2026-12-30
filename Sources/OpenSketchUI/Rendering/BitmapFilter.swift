import Accelerate
import CoreGraphics
import OpenSketchCore

extension NodeFilter {
    var singleSRGBSourceBlur: FilterPrimitive? {
        guard !linearRGB, primitives.count == 1, let blur = primitives.first,
              blur.kind == .blur, blur.region == nil,
              blur.input == nil || blur.input == "SourceGraphic" else { return nil }
        return blur
    }
}

/// Bounded fallback for hosts where Core Image cannot produce a CGImage.
/// All intermediates are premultiplied RGBA8 in the filter's working space.
@MainActor enum BitmapFilter {
    static func render(_ source: CGImage, filter: NodeFilter, scale: Double, columns: Range<Int>? = nil) -> CGImage? {
        let w = source.width, h = source.height
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let steps = filter.primitives
        let buffers = steps.filter { $0.result != nil }.count + 6
        guard w * h * buffers <= 64_000_000,
              let space = CGColorSpace(name: filter.linearRGB ? CGColorSpace.linearSRGB : CGColorSpace.sRGB) else { return nil }
        // A single sRGB blur already has a premultiplied sRGB source.
        // Keep the original extent for compositing but avoid two extra
        // color-space copies. Named outputs still count against the limit.
        if let columns, let blur = filter.singleSRGBSourceBlur {
            // An imported zero-radius effect still owns a clip and opacity.
            // Keep both at composition time, but skip the identity convolution.
            if blur.x == 0, blur.y == 0 { return source }
            if let output = FilterRenderer.anisotropic(source, sigmaX: blur.x * scale, sigmaY: blur.y * scale,
                                                       columns: columns) { return output }
        }
        func bitmap(_ image: CGImage? = nil) -> CGContext? {
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            if let image { context.draw(image, in: bounds) }
            return context
        }
        guard let original = bitmap(source)?.makeImage() else { return nil }
        var named = ["SourceGraphic": original]
        if steps.contains(where: { $0.input == "SourceAlpha" || $0.input2 == "SourceAlpha" || $0.inputs?.contains("SourceAlpha") == true }) {
            guard let alpha = bitmap(original) else { return nil }
            alpha.setBlendMode(.sourceIn)
            alpha.setFillColor(gray: 0, alpha: 1)
            alpha.fill(bounds)
            named["SourceAlpha"] = alpha.makeImage()
        }
        var previous = original
        for step in steps {
            let input = step.input.flatMap { named[$0] } ?? previous
            let background = step.input2.flatMap { named[$0] } ?? previous
            guard let out = bitmap() else { return nil }
            if let r = step.region {
                out.clip(to: CGRect(x: (r.minX-filter.region.minX)*scale, y: bounds.height-(r.maxY-filter.region.minY)*scale,
                                    width: r.width*scale, height: r.height*scale))
            }
            switch step.kind {
            case .offset:
                out.draw(input, in: bounds.offsetBy(dx: step.x*scale, dy: -step.y*scale))
            case .flood:
                let c = step.color
                guard let color = CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          components: [c.red, c.green, c.blue, c.alpha]) else { return nil }
                out.setFillColor(color)
                out.fill(bounds)
            case .merge:
                for name in step.inputs ?? [] {
                    if let layer = named[name] { out.draw(layer, in: bounds) }
                }
            case .blur:
                guard let image = FilterRenderer.anisotropic(input, sigmaX: step.x*scale, sigmaY: step.y*scale) else { return nil }
                out.draw(image, in: bounds)
            case .morphology:
                guard let src = bitmap(input), let dst = bitmap() else { return nil }
                var a = vImage_Buffer(data: src.data, height: UInt(h), width: UInt(w), rowBytes: w*4)
                var b = vImage_Buffer(data: dst.data, height: UInt(h), width: UInt(w), rowBytes: w*4)
                let operation = step.mode == "dilate" ? vImageMax_ARGB8888 : vImageMin_ARGB8888
                let status = withExtendedLifetime(src) {
                    operation(&a, &b, nil, 0, 0, UInt(step.y*scale)*2+1, UInt(step.x*scale)*2+1, 0)
                }
                guard status == kvImageNoError, let image = dst.makeImage() else { return nil }
                out.draw(image, in: bounds)
            case .composite where step.mode == "arithmetic", .componentTransfer, .colorMatrix:
                guard let a = bitmap(input), let b = bitmap(background),
                      let image = transform(a, b, step) else { return nil }
                out.draw(image, in: bounds)
            case .compositeIn, .composite, .blend:
                let modes: [String: CGBlendMode] = ["out": .sourceOut, "atop": .sourceAtop, "xor": .xor,
                    "multiply": .multiply, "screen": .screen, "lighten": .lighten, "darken": .darken]
                out.draw(background, in: bounds)
                out.setBlendMode(step.kind == .compositeIn ? .sourceIn : modes[step.mode ?? ""] ?? .normal)
                out.draw(input, in: bounds)
            }
            guard let image = out.makeImage() else { return nil }
            previous = image
            if let key = step.result { named[key] = image }
        }
        return previous
    }

    private static func transform(_ input: CGContext, _ background: CGContext, _ step: FilterPrimitive) -> CGImage? {
        guard let p = input.data?.assumingMemoryBound(to: UInt8.self),
              let q = background.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let v = step.values ?? []
        func clamp(_ x: Double) -> Double { x.isFinite ? min(1, max(0, x)) : 0 }
        defer { withExtendedLifetime(background) {} }
        for i in stride(from: 0, to: input.width * input.height * 4, by: 4) {
            let alpha = Double(p[i+3])/255
            var result = SIMD4<Double>()
            for c in 0..<4 {
                func channel(_ j: Int) -> Double {
                    if j == 3 { return alpha }
                    return alpha > 0 ? min(1, Double(p[i+j]) / (255*alpha)) : 0
                }
                if let transfers = step.transfers, step.kind == .componentTransfer {
                    result[c] = clamp(transfer(channel(c), transfers[c]))
                } else if v.count == 20 {
                    var value = v[c*5+4]
                    for j in 0..<4 { value += v[c*5+j]*channel(j) }
                    result[c] = clamp(value)
                } else if v.count == 4 {
                    let a = Double(p[i+c])/255, b = Double(q[i+c])/255
                    result[c] = clamp(v[0]*a*b + v[1]*a + v[2]*b + v[3])
                } else { return nil }
            }
            for c in 0..<3 {
                let value = v.count == 4 ? min(result[c], result[3]) : result[c]*result[3]
                p[i+c] = UInt8((value*255).rounded())
            }
            p[i+3] = UInt8((result[3]*255).rounded())
        }
        return input.makeImage()
    }

    private static func transfer(_ x: Double, _ f: FilterTransfer) -> Double {
        switch f.kind {
        case .identity: return x
        case .linear: return f.slope*x + f.intercept
        case .gamma: return f.amplitude*pow(max(x, 1e-7), f.exponent) + f.offset
        case .table, .discrete:
            let values = f.table
            guard let last = values.last else { return x }
            let t = x * Double(values.count - (f.kind == .table ? 1 : 0))
            let i = Int(t)
            guard i < values.count-1 else { return last }
            return f.kind == .discrete ? values[i] : values[i] + (values[i+1]-values[i])*(t-Double(i))
        }
    }
}
