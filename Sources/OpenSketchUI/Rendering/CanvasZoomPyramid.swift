import AppKit
import OpenSketchCore

/// Each step doubles the pixel density. The origin stays on the page, even
/// for boards to the left of or above (0, 0).
struct CanvasZoomTile: Hashable {
    let level, column, row: Int
    var zoom: CGFloat { exp2(CGFloat(level)) }
    var children: [Self] {
        [0, 1].flatMap { dy in
            [0, 1].map { dx in Self(level: level + 1, column: column * 2 + dx, row: row * 2 + dy) }
        }
    }

    func world(scale: CGFloat) -> CGRect {
        let width = CGFloat(CanvasTilePlan.side) / (zoom * scale)
        return CGRect(x: CGFloat(column) * width, y: CGFloat(row) * width, width: width, height: width)
    }
}

/// A native viewport retains its exact sampling transform. The smaller
/// page-aligned tiles may only be used during motion, never for a final blit.
@MainActor final class CanvasZoomPyramid {
    private struct Surface {
        let image: CGImage
        let key: CanvasArtwork.Key
        var bytes: Int { image.bytesPerRow * image.height }
    }

    private let tileLimit: Int
    private let surfaceBudget: Int
    private var scope: CanvasArtwork.Key?
    private var surfaces: [Surface] = []
    private var tiles: [CanvasZoomTile: CGImage] = [:]
    private var recency: [CanvasZoomTile] = []
    var tileCount: Int { tiles.count }
    var surfaceBytes: Int { surfaces.reduce(0) { $0 + $1.bytes } }

    init(tileLimit: Int = 24, surfaceBudget: Int = 96 * 1024 * 1024) {
        self.tileLimit = tileLimit
        self.surfaceBudget = surfaceBudget
    }

    func discard() {
        scope = nil
        surfaces.removeAll()
        tiles.removeAll()
        recency.removeAll()
    }

    func matches(_ key: CanvasArtwork.Key) -> Bool {
        guard let scope, key.omittedBranch == nil, !key.samplesBackdrop else { return false }
        return scope.scale == key.scale && scope.appearance == key.appearance
            && scope.grid == key.grid && scope.page == key.page
    }

    func prepare(_ key: CanvasArtwork.Key) {
        guard !matches(key) else { return }
        discard()
        if key.omittedBranch == nil, !key.samplesBackdrop { scope = key }
    }

    func remember(_ image: CGImage, source: CanvasArtwork.Key) {
        let item = Surface(image: image, key: source)
        guard matches(source), item.bytes <= surfaceBudget else { return }
        // Evict an older viewport only when every one of its native samples
        // is covered on the same pixel grid. Fractional pans must stay distinct.
        surfaces.removeAll { old in
            if old.image === image { return true }
            guard let shift = source.translation(from: old.key) else { return false }
            return source.bounds.contains(old.key.bounds.offsetBy(dx: shift.x, dy: shift.y))
        }
        surfaces.append(item)
        while surfaceBytes > surfaceBudget || surfaces.count > 12 { surfaces.removeFirst() }
    }

    func restore(_ key: CanvasArtwork.Key, into artwork: CanvasArtwork) -> Bool {
        guard matches(key) else { return false }
        for i in surfaces.indices.reversed() {
            let source = surfaces[i]
            guard let offset = key.translation(from: source.key) else { continue }
            let rect = source.key.bounds.offsetBy(dx: offset.x, dy: offset.y)
            guard rect.contains(key.bounds) else { continue }
            surfaces.append(surfaces.remove(at: i))
            artwork.install(source.image, for: key, surface: rect)
            return true
        }
        return false
    }

    /// Prefer a single native texture covering the viewport. One sharper
    /// partial surface can fill in the focus as we approach the next stop.
    func originals(in viewport: CGRect, density: CGFloat, source: CanvasZoomImage) -> [CanvasZoomImage] {
        var candidates = [source]
        for item in surfaces where item.image !== source.image {
            let sample = CanvasZoomImage(image: item.image, source: item.key)
            if sample.world.intersects(viewport) { candidates.append(sample) }
        }
        let sorted = candidates.sorted { $0.density < $1.density }
        let full = sorted.filter { $0.world.contains(viewport) }
        guard let base = full.first(where: { $0.density >= density }) ?? full.last else {
            // Even a very high resolution source can be the only image
            // covering the pointer when zooming out across distant boards.
            return sorted.filter { $0.image === source.image || $0.image === sorted[0].image }
        }
        if base.density >= density { return [base] }
        let detail = sorted.last { $0.density > base.density && $0.density <= density * 2
            && $0.world.intersects(viewport) }
        if let detail { return [base, detail] }
        return [base]
    }

    func insert(_ image: CGImage, at tile: CanvasZoomTile) {
        guard scope != nil, tileLimit > 0, image.width == CanvasTilePlan.side,
              image.height == CanvasTilePlan.side, image.bytesPerRow == CanvasTilePlan.side * 4 else { return }
        if tiles[tile] != nil { recency.removeAll { $0 == tile } }
        else if tiles.count >= tileLimit { tiles.removeValue(forKey: recency.removeFirst()) }
        tiles[tile] = image
        recency.append(tile)
    }

    func contains(_ tile: CanvasZoomTile) -> Bool { tiles[tile] != nil }

    /// A missing child inherits the corresponding quadrant of its nearest
    /// ancestor. Draw opaque children over that image until they cover it.
    func samples(viewport: CGRect, zoom: CGFloat, above: CGFloat) -> [CanvasZoomImage] {
        guard let scope, !tiles.isEmpty else { return [] }
        let scale = scope.scale
        let visible = recency.filter {
            $0.zoom * scale > above && $0.zoom <= 2 * zoom && $0.world(scale: scale).intersects(viewport)
        }
        let available = Set(visible)
        var result: [CanvasZoomImage] = []
        for tile in visible.sorted(by: { $0.level > $1.level }) {
            let world = tile.world(scale: scale)
            let needed = world.intersection(viewport)
            if result.contains(where: { $0.world.contains(needed) }) { continue }
            if tile.children.allSatisfy({ available.contains($0) }) { continue }
            guard let image = tiles[tile] else { continue }
            result.append(CanvasZoomImage(image: image, world: world))
            recency.removeAll { $0 == tile }
            recency.append(tile)
        }
        return result.reversed()
    }
}

extension CanvasZoomPyramid {
    /// Accumulating pinch deltas can miss a whole percentage by a few ulps.
    /// Stabilize only the raster transform. Hit testing and the live pixel grid
    /// continue to use the original gesture. Bound the worst on-screen shift.
    static func samplingZoom(_ zoom: CGFloat, page: DesignPage, bounds: CGRect, pan: CGPoint,
                             scale: CGFloat, grid: Bool) -> CGFloat {
        let stop = (zoom * 100).rounded() / 100
        guard stop != zoom, abs(stop - zoom) <= 128 * zoom.ulp else { return zoom }
        let extent = max(abs(pan.x) + bounds.width, abs(pan.y) + bounds.height) + 130
        guard extent * scale * abs(stop - zoom) / zoom < 1e-7 else { return zoom }
        // Dots below the pixel grid threshold are baked into the background.
        // Crossing that threshold is only safe inside a fully opaque board,
        // including the maximum 128-point guard and antialiasing margin.
        let dots: Range<CGFloat> = 0.25..<10
        if grid && dots.contains(zoom) != dots.contains(stop) {
            let region = bounds.insetBy(dx: -130, dy: -130).offsetBy(dx: -pan.x, dy: -pan.y)
                .applying(CGAffineTransform(scaleX: 1 / stop, y: 1 / stop))
            guard page.nodes.contains(where: { node in
                let style = node.style
                return node.kind == .frame && node.isVisible && node.frame.contains(region)
                    && node.rotation == 0 && node.affineTransform == nil && node.image == nil
                    && node.mask == nil && node.filter == nil && node.clip == nil
                    && style.fill?.alpha == 1 && style.fillEnabled != false && (style.fillOpacity ?? 1) == 1
                    && style.opacity == 1 && style.cornerRadius == 0
                    && style.cornerRadii == nil && style.linearGradient == nil && style.fillPattern == nil
                    && style.backdrops == nil && (style.fillBlend ?? .normal) == .normal
                    && (style.compositeBlend ?? .normal) == .normal
            }) else { return zoom }
        }
        return stop
    }
}
