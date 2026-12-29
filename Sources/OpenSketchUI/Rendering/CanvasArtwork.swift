import AppKit
import OpenSketchCore

/// Bounded, native-resolution viewport history per canvas. Selection handles,
/// guides, text input and marquee stay live on top of the cached artwork.
@MainActor final class CanvasArtwork {
    struct Key: Equatable {
        let page: DesignPage
        var bounds: CGRect
        let pan: CGPoint
        let zoom: CGFloat
        let grid: Bool
        let scale: CGFloat
        let appearance: NSAppearance.Name
        var omittedBranch: UUID? = nil
        var samplesBackdrop = false

        /// Map the old sampling region into the current viewport. Callers
        /// check the page contents and inline-edit branch before reusing pixels.
        func translation(from old: Key) -> CGPoint? {
            guard zoom == old.zoom, scale == old.scale, appearance == old.appearance,
                  grid == old.grid,
                  samplesBackdrop == old.samplesBackdrop, page.id == old.page.id else { return nil }
            let dx = (pan.x - old.pan.x) * scale, dy = (pan.y - old.pan.y) * scale
            // Fit-to-window origins can accumulate a few ulps during scrolling.
            guard abs(dx - dx.rounded()) < 1e-6, abs(dy - dy.rounded()) < 1e-6 else { return nil }
            return CGPoint(x: dx.rounded() / scale, y: dy.rounded() / scale)
        }

        /// Reuse only whole physical pixels. Material samples may depend on
        /// siblings outside an exposed strip, so those misses need a fresh image.
        @MainActor func reuse(from old: Key) -> (source: CGRect, dirty: [CGRect])? {
            guard !samplesBackdrop, omittedBranch == old.omittedBranch,
                  let offset = translation(from: old) else { return nil }
            let source = old.bounds.offsetBy(dx: offset.x, dy: offset.y)
            let overlap = source.intersection(bounds)
            guard !overlap.isEmpty,
                  [source.minX - bounds.minX, source.minY - bounds.minY, source.width, source.height,
                   bounds.width, bounds.height].allSatisfy({ ($0 * scale).rounded() == $0 * scale })
            else { return nil }
            if page != old.page {
                guard source.contains(bounds), omittedBranch == nil, scale.rounded() == scale,
                      let damage = CanvasRenderCache.damage(from: old.page, to: page) else { return nil }
                if damage.isNull { return (source, []) }
                let view = damage.applying(CGAffineTransform(translationX: pan.x, y: pan.y)
                    .scaledBy(x: zoom, y: zoom)).insetBy(dx: -2, dy: -2).integral
                return (source, [view.intersection(bounds)])
            }

            return (source, Self.exposed(in: bounds, coveredBy: overlap))
        }

        /// Non-overlapping strips also give the dot grid tight iteration bounds.
        static func exposed(in bounds: CGRect, coveredBy overlap: CGRect) -> [CGRect] {
            guard !overlap.isEmpty else { return [bounds] }
            let (left, rightPart) = bounds.divided(atDistance: overlap.minX - bounds.minX, from: .minXEdge)
            let (right, middle) = rightPart.divided(atDistance: bounds.maxX - overlap.maxX, from: .maxXEdge)
            let (top, _) = middle.divided(atDistance: overlap.minY - bounds.minY, from: .minYEdge)
            let (bottom, _) = middle.divided(atDistance: bounds.maxY - overlap.maxY, from: .maxYEdge)
            return [left, right, top, bottom]
        }
    }

    private struct Preview {
        let key: Key
        let viewport: CGRect
        let image: CGImage
        let coversPage: Bool
        var bytes: Int { image.bytesPerRow * image.height }
    }
    private var cached: Preview?
    private var history: [Preview] = []
    // Small, disjoint edge tiles extend the original surface while the
    // background process is starting. All rects are relative to cached.key.
    private var edges: [Preview] = []
    private var lastPan: CGPoint?
    private static let historyBudget = 64 * 1024 * 1024
    var retainedBytes: Int {
        history.reduce(cached?.bytes ?? 0) { $0 + $1.bytes } + edges.reduce(0) { $0 + $1.bytes }
    }

    private func promote(_ preview: Preview, retaining previous: Preview?) {
        edges.removeAll()
        cached = preview
        if let previous { history.append(previous) }
        while !history.isEmpty && (history.count > 11 || retainedBytes > Self.historyBudget) {
            history.removeFirst()
        }
    }
    private static let pixelLimit: CGFloat = 16_000_000

    func discard() { cached = nil; lastPan = nil; history.removeAll(); edges.removeAll() }

    func hasExactSurface(_ key: Key) -> Bool {
        guard let old = cached, old.key.page == key.page, old.key.omittedBranch == nil,
              let offset = key.translation(from: old.key) else { return false }
        return old.key.bounds.offsetBy(dx: offset.x, dy: offset.y).contains(key.bounds)
    }

    func nativeSurface(for key: Key) -> (image: CGImage, source: Key)? {
        guard hasExactSurface(key), let cached else { return nil }
        return (cached.image, cached.key)
    }

    /// Pan tiles may be newer than the viewport history. Flatten only when
    /// the last displayed viewport was not contained in the cached surface.
    func capturePan(_ key: Key, travel: CanvasTravelPreview) -> CanvasZoomImage? {
        guard !hasExactSurface(key), key.omittedBranch == nil, travel.isReady || !edges.isEmpty else { return nil }
        var copied = false
        let image = raster(key.bounds, scale: key.scale) { c in
            copied = travel.draw(key, into: c)
            if !copied, let base = cached, !edges.isEmpty, let offset = key.translation(from: base.key) {
                copied = extend(base, by: offset, in: key, into: c, allowGrowth: false, render: { _ in })
            }
        }
        guard copied, let image else { return nil }
        return CanvasZoomImage(image: image, source: key)
    }

    /// Always sample the original pixels, never an enlarged intermediate.
    func zoomSource(for key: Key) -> CanvasZoomImage? {
        guard let old = cached, old.key.page == key.page, old.key.appearance == key.appearance,
              old.key.grid == key.grid, old.key.omittedBranch == nil, key.omittedBranch == nil else { return nil }
        return CanvasZoomImage(image: old.image, source: old.key)
    }

    func install(_ image: CGImage, for key: Key, surface: CGRect) {
        var source = key
        source.bounds = surface
        discard()
        promote(Preview(key: source, viewport: key.bounds, image: image, coversPage: false), retaining: nil)
    }

    // Leave the same guard band on an asynchronous zoom result as on a cold pan.
    func surface(for key: Key, content: CGRect?) -> CGRect {
        let view = key.bounds
        if let content, view.contains(content) { return view }
        guard key.omittedBranch == nil, key.scale.rounded() == key.scale else { return view }
        // Spend at most ~10 MiB on surrounding pixels, also on large displays.
        let budget = min(Self.pixelLimit, ceil(view.width * key.scale) * ceil(view.height * key.scale) + 2_500_000)
        var margin = min(128, floor(min(view.width, view.height) / 4))
        while margin >= 64 {
            let area = view.insetBy(dx: -margin, dy: -margin)
            let pixels = ceil(area.width * key.scale) * ceil(area.height * key.scale)
            if pixels <= budget { return area }
            margin /= 2
        }
        return view
    }

    func draw(_ key: Key, into output: CGContext, contentBounds: CGRect? = nil,
              extendEdges: Bool = false, previewOnMiss: (() -> Bool)? = nil,
              background: ((CGContext) -> Void)? = nil, render: (CGContext) -> Void) -> Bool {
        defer { lastPan = key.pan }
        let viewport = key.bounds
        guard !viewport.isEmpty, key.scale > 0, key.scale.isFinite else { return false }
        // A cache hit doesn't allocate a new surface or move its pixels.
        // Always translate from the original image, never from a prior blit.
        let previous = cached.flatMap { $0.viewport == viewport ? $0 : nil }
        let changed = previous.map { $0.key.page != key.page } ?? false
        let moved = previous.flatMap { preview in
            key.translation(from: preview.key).map { preview.key.bounds.offsetBy(dx: $0.x, dy: $0.y) }
        }
        if let previous, let moved, !changed, previous.key.omittedBranch == key.omittedBranch,
           moved.contains(viewport) || (previous.coversPage && background != nil) {
            composite(previous, at: moved, viewport: viewport, into: output, background: background)
            return true
        }

        // Never retain pages across edits, appearance changes or inline drafts.
        let keep = !changed && moved != nil && key.omittedBranch == nil && previous?.key.omittedBranch == nil
        if keep {
            for index in history.indices.reversed() {
                let old = history[index]
                guard let shift = key.translation(from: old.key) else { continue }
                let area = old.key.bounds.offsetBy(dx: shift.x, dy: shift.y)
                guard area.contains(viewport) || (old.coversPage && background != nil) else { continue }
                promote(history.remove(at: index), retaining: previous)
                composite(old, at: area, viewport: viewport, into: output, background: background)
                return true
            }
        } else {
            history.removeAll()
        }

        if keep, let previous, !key.samplesBackdrop, key.scale.rounded() == key.scale,
           let shift = key.translation(from: previous.key), extendEdges || !edges.isEmpty,
           extend(previous, by: shift, in: key, into: output, allowGrowth: extendEdges, render: render) {
            return true
        }
        if previewOnMiss?() == true { return true }
        let content = contentBounds.map {
            $0.applying(CGAffineTransform(translationX: key.pan.x, y: key.pan.y)
                .scaledBy(x: key.zoom, y: key.zoom)).insetBy(dx: -2, dy: -2)
        }
        // During edits keep the hot surface small. The first edit can copy
        // the visible portion of an already shifted preview and patch damage.
        let editing = changed && previous?.key.page.id == key.page.id
        let rect: CGRect
        if key.samplesBackdrop, let moved, moved.contains(viewport) {
            // Cropping the blur input to the viewport would change its edge
            // pixels while typing or cancelling. Rerender the same world area.
            rect = moved
        } else if editing && !key.samplesBackdrop {
            rect = viewport
        } else {
            var next = surface(for: key, content: content)
            // If only one edge needs more pixels, leave the other axis
            // anchored in document space. Avoid drawing two long strips.
            if keep, !key.samplesBackdrop, let moved, moved.size == next.size {
                if moved.minX <= viewport.minX && moved.maxX >= viewport.maxX { next.origin.x = moved.minX }
                if moved.minY <= viewport.minY && moved.maxY >= viewport.maxY { next.origin.y = moved.minY }
            }
            rect = next
        }
        var source = key
        source.bounds = rect
        let image = raster(rect, scale: key.scale) { bitmap in
            if let previous, let (moved, dirty) = source.reuse(from: previous.key) {
                blit(previous, at: moved, into: bitmap)
                for strip in dirty where !strip.isEmpty {
                    bitmap.clear(strip)
                    bitmap.saveGState()
                    bitmap.clip(to: strip)
                    render(bitmap)
                    bitmap.restoreGState()
                }
            } else {
                render(bitmap)
            }
        }
        guard let image else { return false }
        let preview = Preview(key: source, viewport: viewport, image: image, coversPage: content.map(rect.contains) ?? false)
        promote(preview, retaining: keep ? previous : nil)
        composite(preview, at: rect, viewport: viewport, into: output, background: background)
        return true
    }

    private func raster(_ rect: CGRect, scale: CGFloat, draw: (CGContext) -> Void) -> CGImage? {
        let width = ceil(rect.width * scale), height = ceil(rect.height * scale)
        guard width > 0, height > 0, width * height <= Self.pixelLimit else { return nil }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let bitmap = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8,
                                     bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        bitmap.translateBy(x: 0, y: height)
        bitmap.scaleBy(x: scale, y: -scale)
        bitmap.translateBy(x: -rect.minX, y: -rect.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        draw(bitmap)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.makeImage()
    }

    // During a cold pan, avoid a viewport-sized allocation and copy on
    // every miss. Extend only the leading edge, keeping reverse pans sharp.
    private func extend(_ base: Preview, by shift: CGPoint, in key: Key, into c: CGContext,
                        allowGrowth: Bool, render: (CGContext) -> Void) -> Bool {
        let view = key.bounds.offsetBy(dx: -shift.x, dy: -shift.y)
        let area = edges.reduce(base.key.bounds) { $0.union($1.key.bounds) }
        guard area.intersects(view) else { return false }
        if !area.contains(view) {
            guard allowGrowth else { return false }
            // Predict eight samples along each exposed axis. Cap the
            // synchronous work until asynchronous tiles become available.
            func lead(_ delta: CGFloat) -> CGFloat {
                min(256, max(64, ceil(8 * abs(delta) * key.scale))) / key.scale
            }
            let last = lastPan ?? base.key.pan
            let dx = lead(key.pan.x - last.x), dy = lead(key.pan.y - last.y)
            let left = view.minX < area.minX ? view.minX - dx : area.minX
            let right = view.maxX > area.maxX ? view.maxX + dx : area.maxX
            let top = view.minY < area.minY ? view.minY - dy : area.minY
            let bottom = view.maxY > area.maxY ? view.maxY + dy : area.maxY
            let target = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            let missing = Key.exposed(in: target, coveredBy: area).filter { !$0.isEmpty }
            let pixels = missing.reduce(CGFloat(0)) { $0 + $1.width * $1.height } * key.scale * key.scale
            guard edges.count + missing.count <= 12, pixels <= 2_500_000,
                  CGFloat(retainedBytes) + pixels * 4 <= CGFloat(Self.historyBudget) else { return false }
            var additions: [Preview] = []
            for part in missing {
                let rect = part.offsetBy(dx: shift.x, dy: shift.y)
                guard [rect.minX, rect.minY, rect.width, rect.height].allSatisfy({
                    ($0 * key.scale).rounded() == $0 * key.scale
                }), let image = raster(rect, scale: key.scale, draw: render) else { return false }
                var source = base.key
                source.bounds = part
                additions.append(Preview(key: source, viewport: key.bounds, image: image, coversPage: false))
            }
            edges.append(contentsOf: additions)
        }
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: key.bounds)
        c.setBlendMode(.copy)
        for piece in [base] + edges where piece.key.bounds.intersects(view) {
            blit(piece, at: piece.key.bounds.offsetBy(dx: shift.x, dy: shift.y), into: c)
        }
        return true
    }

    private func composite(_ source: Preview, at rect: CGRect, viewport: CGRect, into output: CGContext,
                           background: ((CGContext) -> Void)?) {
        output.saveGState()
        defer { output.restoreGState() }
        output.clip(to: viewport)
        if !rect.contains(viewport), let background {
            // The entire page is cached. Only the canvas and its grid can
            // appear outside this image, even after a very long pan.
            let overlap = viewport.intersection(rect)
            for strip in Key.exposed(in: viewport, coveredBy: overlap) where !strip.isEmpty {
                output.saveGState()
                output.clip(to: strip)
                background(output)
                output.restoreGState()
            }
        }
        if rect.intersects(viewport) { blit(source, at: rect, into: output) }
    }

    private func blit(_ source: Preview, at rect: CGRect, into c: CGContext) {
        let scale = source.key.scale
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: rect.minX, y: rect.minY + CGFloat(source.image.height) / scale)
        c.scaleBy(x: 1 / scale, y: -1 / scale)
        c.interpolationQuality = .none
        c.draw(source.image, in: CGRect(x: 0, y: 0, width: source.image.width, height: source.image.height))
    }
}
