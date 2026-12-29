import AppKit
import OpenSketchCore

/// A page-anchored grid in backing pixels. Negative page coordinates use
/// floor division, so the two tiles on either side of zero never overlap.
struct CanvasTilePlan {
    struct Tile: Hashable {
        let x, y: Int
        var rect: CGRect { CGRect(x: x, y: y, width: side, height: side) }
    }

    static let side = 512
    static let capacity = 64 // 1 MiB each, RGBA8
    let viewport: CGRect
    let visible: [Tile]
    let priority: [Tile]

    static func supports(_ key: CanvasArtwork.Key, content: CGRect) -> Bool {
        let density = key.scale * key.zoom
        // Include the extra row/column on a partially aligned viewport.
        let columns = ceil(key.bounds.width * key.scale / CGFloat(side)) + 1
        let rows = ceil(key.bounds.height * key.scale / CGFloat(side)) + 1
        return !key.samplesBackdrop && (1...CanvasZoomRange.maximum).contains(key.zoom)
            && (1...4).contains(key.scale)
            && key.scale.rounded() == key.scale && columns * rows <= CGFloat(capacity)
            && content.width * content.height * density * density > 6_000_000
    }

    init?(viewport: CGRect, previous: CGRect?) {
        let size = CGFloat(Self.side)
        guard !viewport.isEmpty, !viewport.isInfinite,
              [viewport.minX, viewport.minY, viewport.maxX, viewport.maxY].allSatisfy({ abs($0) < 9e11 }),
              viewport.width <= 16 * size, viewport.height <= 16 * size else { return nil }
        self.viewport = viewport
        func tiles(in area: CGRect) -> [Tile] {
            let left = Int(floor(area.minX / size)), right = Int(ceil(area.maxX / size))
            let top = Int(floor(area.minY / size)), bottom = Int(ceil(area.maxY / size))
            return (top..<bottom).flatMap { row in
                (left..<right).map { Tile(x: $0 * Self.side, y: row * Self.side) }
            }
        }
        let current = tiles(in: viewport)
        guard current.count <= Self.capacity else { return nil }
        visible = current

        // Look ahead about 200 ms at 120 Hz. A reversal changes priorities
        // immediately. Bound jumps so a fling cannot queue a whole document.
        func lead(_ delta: CGFloat) -> CGFloat { max(-3 * size, min(3 * size, 24 * delta)) }
        let last = previous ?? viewport
        let target = viewport.offsetBy(dx: lead(viewport.minX - last.minX), dy: lead(viewport.minY - last.minY))
        let sweep = viewport.union(target).insetBy(dx: -size, dy: -size)
        let onScreen = Set(current)
        let ahead = tiles(in: sweep).filter { !onScreen.contains($0) }.sorted { a, b in
            func distance(_ t: Tile) -> CGFloat {
                let dx = t.rect.midX - target.midX, dy = t.rect.midY - target.midY
                return dx * dx + dy * dy
            }
            return distance(a) < distance(b)
        }
        priority = current + ahead.prefix(Self.capacity - current.count)
    }
}

/// Owned by one immutable travel snapshot. At most one request is in flight.
/// A late reply from a previous pan cannot evict a currently requested tile.
@MainActor final class CanvasTiles {
    private typealias Tile = CanvasTilePlan.Tile
    private var plan: CanvasTilePlan?
    private var images: [Tile: CGImage] = [:]
    private var recency: [Tile] = []
    private var worker: CanvasTileWorker?
    private var pending: Task<Void, Never>?
    private var failed = false
    var onFirstCoverage: (() -> Void)?
    private(set) var draws = 0
    var retainedBytes: Int { images.count * CanvasTilePlan.side * CanvasTilePlan.side * 4 }
    var isPending: Bool { pending != nil }
    var isReady: Bool { plan?.visible.allSatisfy { images[$0] != nil } == true }

    deinit { pending?.cancel() }

    func discard() {
        pending?.cancel()
        pending = nil
        worker?.cancel()
        worker = nil
        plan = nil
        onFirstCoverage = nil
        images.removeAll()
        recency.removeAll()
    }

    func update(_ key: CanvasArtwork.Key, executable: URL, dark: Bool) {
        guard !failed else { return }
        let region = CGRect(x: (key.bounds.minX - key.pan.x) * key.scale,
                            y: (key.bounds.minY - key.pan.y) * key.scale,
                            width: key.bounds.width * key.scale, height: key.bounds.height * key.scale)
        guard plan?.viewport != region else { return }
        plan = CanvasTilePlan(viewport: region, previous: plan?.viewport)
        guard let plan else { discard(); return }
        let current = Set(plan.visible)
        recency.removeAll { current.contains($0) }
        recency.append(contentsOf: plan.visible.filter { images[$0] != nil })
        guard pending == nil, next != nil else { return }
        pending = Task { [weak self] in
            if self?.worker == nil {
                try? await Task.sleep(for: .milliseconds(32))
                guard !Task.isCancelled, self != nil else { return }
                self?.worker = CanvasTileWorker(page: key.page, executable: executable)
            }
            defer { if !Task.isCancelled { self?.pending = nil } }
            while let tile = self?.next {
                let request = CanvasTileRequest(x: tile.x, y: tile.y, side: CanvasTilePlan.side,
                                                zoom: key.zoom, scale: key.scale, grid: key.grid, dark: dark)
                let result = await self?.worker?.render(request)
                guard !Task.isCancelled, let self else { return }
                guard let result else {
                    self.failed = true
                    self.worker = nil
                    self.images.removeAll()
                    return
                }
                guard let wanted = self.plan?.priority, wanted.contains(tile) else { continue }
                if self.images.count >= CanvasTilePlan.capacity {
                    let keep = Set(wanted)
                    guard let i = self.recency.firstIndex(where: { !keep.contains($0) }) else { return }
                    self.images.removeValue(forKey: self.recency.remove(at: i))
                }
                self.images[tile] = result
                self.recency.append(tile)
                if let ready = self.onFirstCoverage, self.isReady {
                    self.onFirstCoverage = nil
                    ready()
                }
            }
        }
    }

    /// Share immutable textures before the single-scale pan worker closes.
    func seed(_ pyramid: CanvasZoomPyramid, zoom: CGFloat) {
        guard let plan, zoom > 0, zoom.isFinite else { return }
        let level = Int(log2(zoom).rounded())
        guard exp2(CGFloat(level)) == zoom else { return }
        // Do not let a single pan's speculative border displace every
        // other level. Only import a few visible tiles near the focus.
        func distance(_ t: Tile) -> CGFloat {
            hypot(t.rect.midX - plan.viewport.midX, t.rect.midY - plan.viewport.midY)
        }
        let near = plan.visible.sorted { distance($0) < distance($1) }
        for tile in near.prefix(8).reversed() {
            guard let image = images[tile] else { continue }
            let id = CanvasZoomTile(level: level, column: tile.x / CanvasTilePlan.side,
                                    row: tile.y / CanvasTilePlan.side)
            pyramid.insert(image, at: id)
        }
    }

    private var next: Tile? { plan?.priority.first { images[$0] == nil } }

    /// Never mix a partially ready grid with a lower-resolution snapshot.
    /// A complete grid is exact even after the gesture ends.
    func draw(_ key: CanvasArtwork.Key, into c: CGContext) -> Bool {
        guard let plan, isReady else { return false }
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: key.bounds)
        c.translateBy(x: key.pan.x, y: key.pan.y)
        c.scaleBy(x: 1 / key.scale, y: -1 / key.scale)
        c.interpolationQuality = .none
        c.setBlendMode(.copy)
        for tile in plan.visible {
            let r = tile.rect
            c.draw(images[tile]!, in: CGRect(x: r.minX, y: -r.maxY, width: r.width, height: r.height))
        }
        draws += 1
        return true
    }
}
