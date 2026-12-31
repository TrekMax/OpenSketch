import AppKit
import OpenSketchCore

/// All pointer operations are in the bitmap layer's axes, even in nested,
/// rotated groups. The document remains untouched until Return or Done.
@MainActor final class CanvasImageCrop {
    let original: DesignNode
    let transform: CGAffineTransform
    let bounds: CGRect
    var region: CGRect
    private var drag: (start: CGPoint, rect: CGRect, x: Int, y: Int)?

    init?(node: DesignNode, page: DesignPage) {
        guard let image = node.image, image.transform == nil, image.viewportSize == nil,
              image.preserveAspectRatio == "none" || node.frame.width * image.pixelSize.height == node.frame.height * image.pixelSize.width,
              let world = SceneGeometry.worldTransform(id: node.id, in: page),
              abs(world.a * world.d - world.b * world.c) > 1e-9 else { return nil }
        original = node
        transform = world
        bounds = CGRect(origin: .zero, size: node.frame.size)
        region = bounds
    }

    func begin(_ point: CGPoint, zoom: CGFloat) -> Bool {
        let local = point.applying(transform.inverted())
        let dx = 7 / (zoom * hypot(transform.a, transform.b))
        let dy = 7 / (zoom * hypot(transform.c, transform.d))
        guard bounds.insetBy(dx: -dx, dy: -dy).contains(local) else { return false }
        func edge(_ p: CGFloat, _ a: CGFloat, _ b: CGFloat, tolerance: CGFloat) -> Int {
            guard min(abs(p-a), abs(p-b)) <= tolerance else { return 0 }
            return abs(p-a) < abs(p-b) ? -1 : 1
        }
        if region.insetBy(dx: -dx, dy: -dy).contains(local) {
            drag = (local, region, edge(local.x, region.minX, region.maxX, tolerance: dx),
                    edge(local.y, region.minY, region.maxY, tolerance: dy))
        } else {
            drag = (local, region, 2, 2)
        }
        return true
    }

    func move(_ point: CGPoint) {
        guard let drag else { return }
        let local = point.applying(transform.inverted())
        func interval(_ e: Int, _ start: CGFloat, _ p: CGFloat, _ a: CGFloat, _ b: CGFloat, _ n: CGFloat) -> (CGFloat, CGFloat) {
            let delta = p-start, minimum = min(1, b-a)
            switch e {
            case -1: return (min(b-minimum, max(0, a+delta)), b)
            case 1: return (a, max(a+minimum, min(n, b+delta)))
            case 2:
                let lower = min(n-minimum, max(0, min(start, p)))
                return (lower, min(n, max(lower+minimum, max(start, p))))
            default:
                let offset = drag.x == 0 && drag.y == 0 ? min(n-b, max(-a, delta)) : 0
                return (a+offset, b+offset)
            }
        }
        let r = drag.rect
        let (x, right) = interval(drag.x, drag.start.x, local.x, r.minX, r.maxX, bounds.width)
        let (y, bottom) = interval(drag.y, drag.start.y, local.y, r.minY, r.maxY, bounds.height)
        region = CGRect(x: x, y: y, width: right-x, height: bottom-y)
    }

    func end() { drag = nil }

    func draw(in c: CGContext, zoom: CGFloat) {
        c.concatenate(transform)
        c.addRect(bounds)
        c.addRect(region)
        c.setFillColor(NSColor.black.withAlphaComponent(0.56).cgColor)
        c.fillPath(using: .evenOdd)
        let scale = zoom * max(0.001, min(hypot(transform.a, transform.b), hypot(transform.c, transform.d)))
        c.setStrokeColor(NSColor.white.withAlphaComponent(0.75).cgColor)
        c.setLineWidth(1 / scale)
        for i in 1...2 {
            let x = region.minX + region.width * CGFloat(i) / 3, y = region.minY + region.height * CGFloat(i) / 3
            c.strokeLineSegments(between: [.init(x: x, y: region.minY), .init(x: x, y: region.maxY),
                                          .init(x: region.minX, y: y), .init(x: region.maxX, y: y)])
        }
        c.setStrokeColor(EditorPalette.accent.cgColor)
        c.stroke(region, width: 2 / scale)
        c.setFillColor(NSColor.white.cgColor)
        for x in [region.minX, region.midX, region.maxX] {
            for y in [region.minY, region.midY, region.maxY] where x != region.midX || y != region.midY {
                let rect = CGRect(x: x-4/scale, y: y-4/scale, width: 8/scale, height: 8/scale)
                c.fill(rect)
                c.stroke(rect)
            }
        }
    }
}

extension EditorSession {
    func beginImageCrop(_ id: UUID) {
        finishInput?()
        guard editable(id), let node = node(id), let crop = CanvasImageCrop(node: node, page: page) else { return }
        tool = .select
        selection = [id]
        imageCrop = crop
        focusPhotoCanvas?()
    }

    func finishImageCrop(apply: Bool) {
        guard let crop = imageCrop else { return }
        imageCrop = nil
        let original = crop.original
        guard apply, crop.region != crop.bounds, selected == original else { return }
        update(original.id) { node in
            let old = original.image?.adjustment ?? PhotoAdjustment()
            let region = crop.region
            let source = CGRect(x: old.crop.minX + old.crop.width * region.minX / crop.bounds.width,
                                y: old.crop.minY + old.crop.height * region.minY / crop.bounds.height,
                                width: old.crop.width * region.width / crop.bounds.width,
                                height: old.crop.height * region.height / crop.bounds.height)
            node.image?.adjustment = PhotoAdjustment(crop: source.intersection(PhotoAdjustment.full),
                brightness: old.brightness, contrast: old.contrast, saturation: old.saturation)
            node.image?.preserveAspectRatio = "none"
            Self.reframeBitmap(&node, region: region)
        }
    }

    func resetPhoto(_ id: UUID) {
        update(id) { node in
            guard let crop = node.image?.adjustment?.crop else { return }
            let w = node.frame.width / crop.width, h = node.frame.height / crop.height
            Self.reframeBitmap(&node, region: CGRect(x: -crop.minX * w, y: -crop.minY * h, width: w, height: h))
            node.image?.adjustment = nil
        }
    }

    private static func reframeBitmap(_ node: inout DesignNode, region: CGRect) {
        let anchor = region.origin.applying(SceneGeometry.localTransform(for: node))
        node.frame.size = region.size
        let newOrigin = CGPoint.zero.applying(SceneGeometry.localTransform(for: node))
        node.frame.origin.x += anchor.x - newOrigin.x
        node.frame.origin.y += anchor.y - newOrigin.y
    }
}
