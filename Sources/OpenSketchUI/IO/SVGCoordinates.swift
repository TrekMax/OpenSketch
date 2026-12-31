import Foundation
import CoreGraphics
import OpenSketchCore

enum SVGCoordinates {
    static func numbers(_ text: String) throws -> [Double] {
        var scanner = SVGNumberScanner(text)
        var values: [Double] = []
        while !scanner.isAtEnd { values.append(try scanner.number()) }
        return values
    }

    static func transform(_ source: String?) throws -> CGAffineTransform {
        guard let source else { return .identity }
        let regex = try NSRegularExpression(pattern: #"([A-Za-z]+)\s*\(([^()]*)\)"#)
        var result = CGAffineTransform.identity
        var cursor = source.startIndex
        for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
            guard let range = Range(match.range, in: source),
                  source[cursor..<range.lowerBound].allSatisfy({ $0.isWhitespace || $0 == "," }),
                  let nameRange = Range(match.range(at: 1), in: source), let argsRange = Range(match.range(at: 2), in: source) else {
                throw SVGParseError.invalidTransform
            }
            cursor = range.upperBound
            let args = try numbers(String(source[argsRange]))
            let next: CGAffineTransform
            switch String(source[nameRange]) {
            case "translate" where (1...2).contains(args.count):
                next = CGAffineTransform(translationX: args[0], y: args.count == 2 ? args[1] : 0)
            case "scale" where (1...2).contains(args.count):
                next = CGAffineTransform(scaleX: args[0], y: args.count == 2 ? args[1] : args[0])
            case "rotate" where args.count == 1 || args.count == 3:
                let rotation = CGAffineTransform(rotationAngle: args[0] * .pi / 180)
                if args.count == 3 {
                    next = CGAffineTransform(translationX: -args[1], y: -args[2]).concatenating(rotation)
                        .concatenating(CGAffineTransform(translationX: args[1], y: args[2]))
                } else { next = rotation }
            case "matrix" where args.count == 6:
                next = CGAffineTransform(a: args[0], b: args[1], c: args[2], d: args[3], tx: args[4], ty: args[5])
            case "skewX" where args.count == 1:
                next = CGAffineTransform(a: 1, b: 0, c: tan(args[0] * .pi / 180), d: 1, tx: 0, ty: 0)
            case "skewY" where args.count == 1:
                next = CGAffineTransform(a: 1, b: tan(args[0] * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
            default: throw SVGParseError.invalidTransform
            }
            // SVG transform lists multiply on the right; CoreGraphics uses
            // row-vector concatenation, so the new operation goes first.
            result = next.concatenating(result)
        }
        guard source[cursor...].allSatisfy(\.isWhitespace),
              [result.a, result.b, result.c, result.d, result.tx, result.ty].allSatisfy(\.isFinite) else {
            throw SVGParseError.invalidTransform
        }
        return result
    }

    static func viewport(_ viewBox: CGRect, size: CGSize, aspect: String?) throws -> CGAffineTransform {
        let parts = (aspect ?? "xMidYMid meet").split(whereSeparator: \.isWhitespace).map(String.init)
        var sx = size.width / viewBox.width, sy = size.height / viewBox.height
        var x = 0.0, y = 0.0
        if parts.first != "none" {
            let align = parts.first ?? "xMidYMid"
            guard ["xMinYMin", "xMidYMin", "xMaxYMin", "xMinYMid", "xMidYMid", "xMaxYMid", "xMinYMax", "xMidYMax", "xMaxYMax"].contains(align),
                  parts.count <= 2, parts.count < 2 || ["meet", "slice"].contains(parts[1]) else { throw SVGParseError.invalidDocument }
            let scale = parts.last == "slice" ? max(sx, sy) : min(sx, sy)
            sx = scale; sy = scale
            let freeX = size.width - viewBox.width * scale, freeY = size.height - viewBox.height * scale
            x = align.hasPrefix("xMid") ? freeX / 2 : align.hasPrefix("xMax") ? freeX : 0
            y = align.hasSuffix("YMid") ? freeY / 2 : align.hasSuffix("YMax") ? freeY : 0
        } else if parts.count != 1 { throw SVGParseError.invalidDocument }
        return CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: x - viewBox.minX * sx, ty: y - viewBox.minY * sy)
    }

    /// Bake affine geometry into editable nodes; retain groups as identity
    /// containers so nested transforms are applied exactly once.
    static func applying(_ transform: CGAffineTransform, to original: DesignNode) throws -> DesignNode {
        if transform.isIdentity { return original }
        let preservesEffects = original.filter != nil || original.mask != nil || original.kind == .frame && original.clipsContent
        let skewOrRotation = abs(transform.b) > 1e-9 || abs(transform.c) > 1e-9
        // Keep a legal local tracking value when baking the scale would
        // put it outside the native document's supported range.
        let textNeedsAffine: Bool
        if original.kind == .text {
            let scale = hypot(transform.a, transform.b)
            textNeedsAffine = abs(scale - hypot(transform.c, transform.d)) > 1e-8 ||
                abs(transform.a * transform.c + transform.b * transform.d) > 1e-8 ||
                transform.a * transform.d - transform.b * transform.c < 0 ||
                !TextRun.characterSpacingRange.contains((original.characterSpacing ?? 0) * scale)
        } else {
            textNeedsAffine = false
        }
        if original.affineTransform != nil || (preservesEffects && skewOrRotation) || textNeedsAffine {
            var wrapper = DesignNode(name: original.name + " Transform", kind: .group,
                                     frame: CGRect(origin: .zero, size: original.frame.size), children: [original])
            wrapper.affineTransform = [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty]
            return wrapper
        }
        var node = original
        if node.kind == .group {
            node.children = try node.children.map { try applying(transform, to: $0) }
            try transformFilter(&node, transform: transform)
            transformClip(&node, transform: transform)
            try transformMask(&node, transform: transform)
            return node
        }
        var world = SceneGeometry.localTransform(for: node).concatenating(transform)
        let sx = hypot(world.a, world.b), sy = hypot(world.c, world.d)
        let orthogonal = abs(world.a * world.c + world.b * world.d) <= 1e-9 * max(1, sx * sy)
        if var image=node.image {
            let size=image.viewportSize ?? original.frame.size
            let values=image.transform ?? [1,0,0,1,0,0]
            let full=CGAffineTransform(a:values[0],b:values[1],c:values[2],d:values[3],tx:values[4],ty:values[5]).concatenating(world)
            let bounds=CGRect(origin:.zero,size:size).applying(full)
            let local=full.concatenating(CGAffineTransform(translationX:-bounds.minX,y:-bounds.minY))
            image.viewportSize=size;image.transform=[local.a,local.b,local.c,local.d,local.tx,local.ty]
            node.image=image;node.frame=bounds;node.rotation=0
            let mapping=world.concatenating(SceneGeometry.localTransform(for:node).inverted())
            transformClip(&node,transform:mapping);try transformMask(&node,transform:mapping);try transformFilter(&node,transform:mapping)
            return node
        }
        if (node.style.stroke != nil || node.style.strokeGradient != nil), node.style.strokeWidth > 0, node.style.nonScalingStroke != true {
            if orthogonal && abs(sx - sy) < 1e-8 {
                node.style.strokeWidth *= sx
                node.style.dashArray = node.style.dashArray?.map { $0 * sx }
                node.style.dashOffset = node.style.dashOffset.map { $0 * sx }
            } else {
                guard node.kind != .text, node.image == nil else { throw SVGParseError.invalidTransform }
                let rect = CGRect(origin: .zero, size: node.frame.size)
                let path: CGPath = switch node.kind {
                case .path: SceneGeometry.cgPath(for: node.path)
                case .ellipse: CGPath(ellipseIn: rect, transform: nil)
                default: SceneGeometry.rectanglePath(rect, style: node.style)
                }
                let outline = SceneGeometry.strokeOutline(path, style: node.style)
                guard let mapped = outline.copy(using: &world) else { throw SVGParseError.invalidTransform }
                let geometry = try PathEditing.normalized(NodeClip.vectorPath(mapped))
                var stroke = DesignNode(name: node.name + " Stroke", kind: .path, frame: geometry.frame,
                                        style: NodeStyle(fill: node.style.stroke), path: geometry.path)
                var originalStroke = original
                originalStroke.style.linearGradient = original.style.strokeGradient; originalStroke.style.strokeGradient = nil
                try transformGradients(&stroke, from: originalStroke, world: world)
                var fill = original
                fill.style.stroke = nil; fill.style.strokeGradient = nil; fill.style.opacity = 1
                fill.clip = nil; fill.mask = nil; fill.filter = nil
                var children: [DesignNode] = []
                if fill.style.fill != nil || fill.style.fillPattern != nil || fill.style.linearGradient != nil || fill.style.lowerFills != nil { children.append(try applying(transform, to: fill)) }
                children.append(stroke)
                var group = DesignNode(id: original.id, name: original.name, kind: .group, style: NodeStyle(opacity: original.style.opacity), children: children)
                if !children.isEmpty, children[0].id == group.id { group.children[0].id = UUID() }
                group.clip = original.clip; group.mask = original.mask; group.filter = original.filter
                transformClip(&group, transform: world); try transformMask(&group, transform: world); try transformFilter(&group, transform: world)
                return group
            }
        }
        if node.kind != .path, orthogonal, world.a * world.d - world.b * world.c > 0 {
            if node.kind == .text {
                guard abs(sx - sy) < 1e-8 else { throw SVGParseError.invalidTransform }
                node.fontSize *= sx
                if let spacing = node.characterSpacing { node.characterSpacing = spacing * sx }
                if let baseline = node.textBaseline { node.textBaseline = baseline * sy }
            }
            let center = CGPoint(x: node.frame.width / 2, y: node.frame.height / 2).applying(world)
            node.frame.size = CGSize(width: node.frame.width * sx, height: node.frame.height * sy)
            node.frame.origin = CGPoint(x: center.x - node.frame.width / 2, y: center.y - node.frame.height / 2)
            node.rotation = atan2(world.b, world.a) * 180 / .pi
            try transformGradients(&node, from: original, world: world)
            try transformFilter(&node, transform: world.concatenating(SceneGeometry.localTransform(for: node).inverted()))
            transformClip(&node, transform: world.concatenating(SceneGeometry.localTransform(for: node).inverted()))
            try transformMask(&node, transform: world.concatenating(SceneGeometry.localTransform(for: node).inverted()))
            return node
        }
        guard node.kind != .text, node.image == nil else { throw SVGParseError.invalidTransform }
        let rect = CGRect(origin: .zero, size: node.frame.size)
        let path: CGPath
        switch node.kind {
        case .path: path = SceneGeometry.cgPath(for: node.path)
        case .ellipse: path = CGPath(ellipseIn: rect, transform: nil)
        default: path = SceneGeometry.rectanglePath(rect, style: node.style)
        }
        guard let transformed = path.copy(using: &world) else { throw SVGParseError.invalidTransform }
        var commands: [PathCommand] = []
        transformed.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: commands.append(.move(to: e.points[0]))
            case .addLineToPoint: commands.append(.line(to: e.points[0]))
            case .addCurveToPoint: commands.append(.cubic(control1: e.points[0], control2: e.points[1], to: e.points[2]))
            case .closeSubpath: commands.append(.close)
            default: break
            }
        }
        let geometry = try PathEditing.normalized(VectorPath(commands: commands))
        node.kind = .path; node.frame = geometry.frame; node.path = geometry.path; node.rotation = 0
        try transformGradients(&node, from: original, world: world)
        try transformFilter(&node, transform: world.concatenating(SceneGeometry.localTransform(for: node).inverted()))
        transformClip(&node, transform: world.concatenating(SceneGeometry.localTransform(for: node).inverted()))
        try transformMask(&node, transform: world.concatenating(SceneGeometry.localTransform(for: node).inverted()))
        return node
    }

    private static func transformMask(_ node: inout DesignNode, transform: CGAffineTransform) throws {
        guard let mask = node.mask else { return }
        guard abs(transform.b) < 1e-9, abs(transform.c) < 1e-9 else { throw SVGParseError.invalidTransform }
        node.mask = .content(region: mask.region.applying(transform), nodes: try mask.nodes.map { try applying(transform, to: $0) }, alphaOnly: mask.alphaOnly)
    }

    private static func transformClip(_ node: inout DesignNode, transform: CGAffineTransform) {
        guard let clip = node.clip else { return }
        var transform = transform
        if let path = SceneGeometry.cgPath(for: clip.path).copy(using: &transform) { node.clip = NodeClip(path: NodeClip.vectorPath(path)) }
    }

    private static func transformFilter(_ node: inout DesignNode, transform: CGAffineTransform) throws {
        guard var filter = node.filter else { return }
        guard abs(transform.b) < 1e-9, abs(transform.c) < 1e-9 else { throw SVGParseError.invalidTransform }
        filter.region = filter.region.applying(transform)
        for i in filter.primitives.indices {
            if let region=filter.primitives[i].region{filter.primitives[i].region=region.applying(transform)}
            if filter.primitives[i].kind == .blur || filter.primitives[i].kind == .morphology {
                filter.primitives[i].x *= abs(transform.a); filter.primitives[i].y *= abs(transform.d)
            } else if filter.primitives[i].kind == .offset {
                filter.primitives[i].x *= transform.a; filter.primitives[i].y *= transform.d
            }
        }
        try filter.validate(); node.filter = filter
    }

    private static func transformGradients(_ node: inout DesignNode, from original: DesignNode, world: CGAffineTransform) throws {
        let local = world.concatenating(SceneGeometry.localTransform(for: node).inverted())
        func mappedGradient(_ source: LinearGradient?) throws -> LinearGradient? {
            guard var gradient = source else { return nil }
            if var radial = gradient.radial {
                let v = radial.transform
                let mapped = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(local)
                radial.transform = [mapped.a, mapped.b, mapped.c, mapped.d, mapped.tx, mapped.ty]
                gradient.radial = radial; return gradient
            }
            let start = gradient.usesUserSpace == true ? gradient.start : CGPoint(x: gradient.start.x * original.frame.width, y: gradient.start.y * original.frame.height)
            let end = gradient.usesUserSpace == true ? gradient.end : CGPoint(x: gradient.end.x * original.frame.width, y: gradient.end.y * original.frame.height)
            (gradient.start, gradient.end) = try SVGResources.transformedAxis(start: start, end: end, transform: local)
            gradient.usesUserSpace = true
            return gradient
        }
        node.style.linearGradient = try mappedGradient(original.style.linearGradient)
        node.style.strokeGradient = try mappedGradient(original.style.strokeGradient)
        if var layers = original.style.lowerFills {
            for i in layers.indices { layers[i].gradient = try mappedGradient(layers[i].gradient) }
            node.style.lowerFills = layers
        }
    }
}
