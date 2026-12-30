import AppKit
import SwiftUI
import OpenSketchCore

struct CanvasHost: NSViewRepresentable {
    @Environment(\.locale) private var locale
    var session: EditorSession
    func makeNSView(context: Context) -> CanvasView { CanvasView(session: session, mapPreferences: .shared) }
    func updateNSView(_ view: CanvasView, context: Context) {
        _ = locale; _ = session.document; _ = session.tool; _ = session.selection; _ = session.zoom; _ = session.grid; _ = session.snapping; _ = session.needsInitialFit
        if let id = session.pathEditingRequest { session.pathEditingRequest = nil; view.beginPathEditing(id) }
        view.refreshLanguage(); view.refreshCanvas(); view.needsLayout = true
    }
}
@MainActor final class CanvasView: NSView, NSTextViewDelegate {
    let session: EditorSession
    var start: CGPoint?
    var creation: UUID?
    private var creationTool: EditorTool?
    private var textCreationTool: EditorTool?
    var resizing: UUID?
    var editor: NSTextView?
    var textID: UUID?
    private var inputStorage: NSTextStorage?
    private var textPreview: DesignPage?
    private var textOverlay: CanvasTextOverlay?
    private var draftBranch = Set<UUID>()
    private(set) var filters = FilterRenderer.Cache()
    var precision: PrecisionInput?
    var zoomTool: CanvasZoomTool?
    let liveZoom = CanvasLiveZoom()
    let zoomPyramid = CanvasZoomPyramid()
    let zoomWorker = CanvasZoomWorker()
    private(set) var lastArtworkKey: CanvasArtwork.Key?
    var guides: [SnapGuide] = []
    var containerDrag: ContainerDrag?
    private var penPoints: [CGPoint] = []
    private var penDragStart: CGPoint?
    private var penSegmentIndex: Int?
    private var pathEditingID: UUID?
    private var pathEditingPoint: PathPointReference?
    private var pathSelectedPoints: Set<PathPointReference> = []
    private var pathDragOrigin: CGPoint?
    private var pathDragNode: DesignNode?
    private var pathDragTransform: CGAffineTransform?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.contains(where: { ($0 as? URL)?.pathExtension.lowercased() == "svg" }) == true else { return [] }
        return .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { draggingEntered(sender) != [] }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.compactMap({ $0 as? URL }).first(where: { $0.pathExtension.lowercased() == "svg" }) else { return false }
        do {
            let data = try SVGImporter.readData(from: url)
            return try session.importSVGData(data, name: url.deletingPathExtension().lastPathComponent)
        } catch { session.setMessage(.format("SVG 导入失败：%@", [.error(error)])); return false }
    }
    private(set) var overview: CanvasMap?
    init(session: EditorSession, mapPreferences: CanvasMapPreferences? = nil) {
        self.session = session; super.init(frame: .zero)
        // Keep artwork, selection overlays and the inline editor inside the viewport.
        clipsToBounds = true
        if let mapPreferences {
            let map = CanvasMap(preferences: mapPreferences)
            overview = map
            addSubview(map)
            map.setAccessibilityLabel(L10n.text("全局预览地图"))
        }
        registerForDraggedTypes([.fileURL])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
            .mouseMoved, .mouseEnteredAndExited], owner: self, userInfo: nil))
        setAccessibilityIdentifier("editor.canvas"); setAccessibilityLabel(L10n.text("设计画布"))
        session.finishInput = { [weak self] in
            self?.endLiveZoom()
            self?.cancelZoomTool()
            self?.finishText(commit: true)
            self?.finishPrecision()
            self?.finishPathEditing(commit: true)
            self?.finishGesture()
        }
        session.canUndoPendingNudge = { [weak self] in
            guard let self, case .nudge = self.precision else { return false }
            // Menu validation must stay pure and must not commit mouse or text input.
            var candidate = self.session.history
            candidate.commit(document: self.session.document)
            return candidate.canUndo
        }
        session.panChanged = { [weak self] in
            guard let self else { return }
            self.clearHover()
            self.travel.moved { [weak self] in self?.needsDisplay = true }
            self.needsDisplay = true
            if let map = self.overview, !map.isHidden { map.needsDisplay = true }
        }
        session.previewSidebarLayer = { [weak self] id in self?.previewSidebarLayer(id) }
        session.fitCanvas = { [weak self] in self?.fit() }
        session.activateZoomTool = { [weak self] in self?.activateZoomTool() }
        bindZoomTargets()
        session.trackCanvasZoom = { [weak self] in self?.trackSliderZoom($0) }
        session.endCanvasZoom = { [weak self] in self?.endLiveZoom() }
        session.setCanvasZoom = { [weak self] value in
            guard let self else { return }
            self.zoom(to: value, anchor: CGPoint(x: self.bounds.midX, y: self.bounds.midY))
        }
        session.zoomCanvas = { [weak self] factor in
            guard let self else { return }
            self.finishText(commit: true)
            self.zoom(to: self.session.zoom * factor, anchor: CGPoint(x: self.bounds.midX, y: self.bounds.midY))
        }
        session.togglePathClosed = { [weak self] id in self?.togglePathClosed(id: id) }
        session.reversePath = { [weak self] id in self?.reversePath(id: id) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }
    func refreshLanguage() {
        setAccessibilityLabel(L10n.text("设计画布"))
        overview?.setAccessibilityLabel(L10n.text("全局预览地图"))
        editor?.setAccessibilityLabel(L10n.text("编辑文字，Command Return 完成，Escape 取消"))
    }
    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size, start != nil, creation == nil, resizing == nil, precision == nil {
            finishGesture()
        }
        super.setFrameSize(newSize)
    }
    override func layout() {
        super.layout()
        defer { overview?.update() }
        // A new document's representable is created before it has a viewport.
        guard session.needsInitialFit, bounds.width > 0, bounds.height > 0 else { return }
        session.needsInitialFit = false
        fit()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(windowInputEnded(_:)),
                                                       name: name, object: window)
            }
        }
        if window == nil {
            liveZoom.cancel()
            zoomPyramid.discard()
            zoomWorker.discard()
            lastArtworkKey = nil
            cancelZoomTool()
            clearHover()
            artwork.discard()
            travel.discard()
            filters = FilterRenderer.Cache()
            session.finishInput?()
        }
    }
    @objc private func windowInputEnded(_ notification: Notification) {
        clearHover()
        session.finishInput?()
        if notification.name == NSWindow.willCloseNotification {
            liveZoom.cancel()
            zoomWorker.discard()
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        liveZoom.cancel()
        zoomPyramid.discard()
        travel.discard()
        artwork.discard()
        if let view = editor as? InlineTextView, let id = textID,
           let world = SceneGeometry.worldTransform(id: id, in: textPreview ?? session.page) {
            view.place(size: view.bounds.size, transform: world.concatenating(screenTransform))
        }
        needsDisplay = true
    }

    // Retain fractional scroll input in the session. Hit testing and the
    // insertion point use the same physical pixel grid as the artwork.
    private var alignsPanToPixels: Bool { session.zoom == 1 || renderCache.benefitsFromRaster }
    private var screenPan: CGPoint {
        guard alignsPanToPixels, window != nil else { return session.pan }
        let p = convertToBacking(session.pan)
        return convertFromBacking(CGPoint(x: p.x.rounded(), y: p.y.rounded()))
    }

    var screenTransform: CGAffineTransform {
        let pan = screenPan
        return CGAffineTransform(translationX: pan.x, y: pan.y).scaledBy(x: session.zoom, y: session.zoom)
    }

    func world(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil), pan = screenPan
        return CGPoint(x: (p.x - pan.x) / session.zoom, y: (p.y - pan.y) / session.zoom)
    }
    let renderCache = CanvasRenderCache()
    let titles = BoardTitles()
    var hoveredTitle: UUID?
    var hover: CanvasHover?
    var measurement: CanvasMeasurement?
    var measurementHit: UUID?
    var hoveringFromSidebar = false
    var canHover: Bool {
        session.tool == .select && zoomTool == nil && start == nil && precision == nil && pathEditingID == nil && textID == nil
    }
    private var lastViewport: Viewport?
    private struct Viewport: Equatable {
        let pan: CGPoint
        let zoom: CGFloat
        let grid: Bool
        let selection: Set<UUID>
        let language: String
    }

    func refreshCanvas() {
        overview?.update()
        let state = Viewport(pan: session.pan, zoom: session.zoom, grid: session.grid,
                             selection: session.selection, language: L10n.locale.identifier)
        defer { lastViewport = state }
        let damage = renderCache.update(session.page)
        if !canHover || lastViewport != state || damage?.isNull != true { clearHover() }
        guard lastViewport == state, let damage else { needsDisplay = true; return }
        guard !damage.isNull else { return }
        let rect = damage.applying(CGAffineTransform(translationX: state.pan.x, y: state.pan.y)
            .scaledBy(x: state.zoom, y: state.zoom))
        setNeedsDisplay(rect.insetBy(dx: -10, dy: -24))
    }

    let artwork = CanvasArtwork()
    let travel = CanvasTravelPreview()
    private var showsPixelGrid: Bool { session.grid && session.zoom >= 10 }

    /// The grid is a view overlay, so opaque frames cannot hide it and it
    /// never enters exports, material samples or the cached artwork.
    private func drawPixelGrid(in c: CGContext) {
        let clip = c.boundingBoxOfClipPath
        guard !clip.isEmpty, !clip.isInfinite else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.setShouldAntialias(false)
        c.setFillColor(CGColor(red: 0.41, green: 0.49, blue: 0.61, alpha: 0.25))
        let pixel = c.convertToUserSpace(CGSize(width: 1, height: 1))
        var lines = [CGRect]()
        // Align in device space so fractional panning does not soften a line.
        for x in stride(from: floor(clip.minX), through: ceil(clip.maxX), by: 1) {
            var p = c.convertToDeviceSpace(CGPoint(x: x, y: 0))
            p.x.round()
            lines.append(CGRect(x: c.convertToUserSpace(p).x, y: clip.minY,
                                width: abs(pixel.width), height: clip.height))
        }
        for y in stride(from: floor(clip.minY), through: ceil(clip.maxY), by: 1) {
            var p = c.convertToDeviceSpace(CGPoint(x: 0, y: y))
            p.y.round()
            lines.append(CGRect(x: clip.minX, y: c.convertToUserSpace(p).y,
                                width: clip.width, height: abs(pixel.height)))
        }
        c.fill(lines)
    }

    static func drawBackground(_ key: CanvasArtwork.Key, in c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        c.setFillColor(EditorPalette.canvas.cgColor)
        c.fill(c.boundingBoxOfClipPath)
        guard key.grid, key.zoom < 10, key.zoom >= 0.25 else { return }
        c.translateBy(x: key.pan.x, y: key.pan.y)
        c.scaleBy(x: key.zoom, y: key.zoom)
        let clip = c.boundingBoxOfClipPath
        let step: CGFloat = 20, dot = 1 / key.zoom
        let columns = ceil(key.bounds.width / key.zoom / step) + 2
        let rows = ceil(key.bounds.height / key.zoom / step) + 2
        guard columns * rows <= 50_000, !clip.isEmpty, !clip.isInfinite else { return }
        c.setFillColor(EditorPalette.grid.cgColor)
        let left = floor(clip.minX / step) * step, top = floor(clip.minY / step) * step
        for x in stride(from: left, through: clip.maxX, by: step) {
            for y in stride(from: top, through: clip.maxY, by: step) {
                c.fill(CGRect(x: x, y: y, width: dot, height: dot))
            }
        }
    }

    private func drawArtwork(_ key: CanvasArtwork.Key, in c: CGContext) {
        Self.drawArtwork(key, in: c, renderCache: renderCache, filters: filters, draftBranch: draftBranch)
    }

    static func drawArtwork(_ key: CanvasArtwork.Key, in c: CGContext, renderCache: CanvasRenderCache,
                            filters: FilterRenderer.Cache, draftBranch: Set<UUID> = [], visibleBounds: CGRect? = nil) {
        drawBackground(key, in: c)
        c.saveGState()
        c.translateBy(x: key.pan.x, y: key.pan.y)
        c.scaleBy(x: key.zoom, y: key.zoom)
        let region = visibleBounds?.offsetBy(dx: -key.pan.x, dy: -key.pan.y)
            .applying(CGAffineTransform(scaleX: 1 / key.zoom, y: 1 / key.zoom))
        let viewport = (region ?? c.boundingBoxOfClipPath).insetBy(dx: -2/key.zoom, dy: -2/key.zoom)
        let omitted = key.omittedBranch
        let visible: (UUID) -> Bool = { [renderCache, draftBranch] id in
            id != omitted && (draftBranch.contains(id) || renderCache.includes(id, in: viewport))
        }
        // Only a cropped, one-shot recovery discards the guard. Ordinary
        // artwork, tiles and backdrop samples can need those pixels later.
        let shadowViewport = visibleBounds != nil && !renderCache.hasBackdrops ? viewport : nil
        if let shadowViewport, c.ctm.b == 0, c.ctm.c == 0, abs(c.ctm.a) == abs(c.ctm.d) {
            FilterRenderer.prepareBlur(key.page.nodes, scale: abs(c.ctm.a), viewport: shadowViewport,
                                       visible: visible, cache: filters)
        }
        defer { filters.finishBlur() }
        for node in key.page.nodes {
            CanvasRenderer.draw(node, in: c, visible: visible, filters: filters, shadowViewport: shadowViewport)
        }
        c.restoreGState()
    }

    private func artworkKey(for page: DesignPage, in graphics: NSGraphicsContext) -> CanvasArtwork.Key {
        let c = graphics.cgContext
        // A screen display list may record in points even on a Retina window.
        // Align both origins before rasterizing so the final copy is 1:1.
        let contextScale = hypot(c.ctm.a, c.ctm.b)
        let scale = max(contextScale, graphics.isDrawingToScreen ? window?.backingScaleFactor ?? 0 : 0)
        func aligned(_ point: CGPoint) -> CGPoint {
            guard alignsPanToPixels, c.ctm.b == 0, c.ctm.c == 0, contextScale > 0 else { return point }
            let p = c.convertToDeviceSpace(point)
            let ratio = scale / contextScale
            return c.convertToUserSpace(CGPoint(x: (p.x * ratio).rounded() / ratio,
                                                 y: (p.y * ratio).rounded() / ratio))
        }
        let rect = CGRect(origin: aligned(bounds.origin), size: bounds.size)
        let pan = aligned(session.pan)
        let zoom = renderCache.benefitsFromRaster
            ? CanvasZoomPyramid.samplingZoom(session.zoom, page: page, bounds: rect, pan: pan, scale: scale, grid: session.grid)
            : session.zoom
        return CanvasArtwork.Key(page: page, bounds: rect, pan: pan, zoom: zoom,
                                 grid: session.grid, scale: scale, appearance: effectiveAppearance.name,
                                 omittedBranch: textOverlay?.node.id, samplesBackdrop: renderCache.hasBackdrops)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let graphics = NSGraphicsContext.current else { return }
        let c = graphics.cgContext
        let page = textOverlay == nil ? (textPreview ?? session.page) : session.page
        // Only the input branch may outgrow its indexed bounds during a draft.
        renderCache.update(session.page)
        let key = artworkKey(for: page, in: graphics)
        if let previous = lastArtworkKey {
            if previous.page != key.page { zoomWorker.discard() }
        } else if window != nil {
            zoomWorker.prepare(key, cache: renderCache, executable: travel.executable)
        }
        if !zoomPyramid.matches(key) { zoomPyramid.discard() }
        let settlingZoom = liveZoom.active && !liveZoom.tracking
        if drawZoomPreview(key, in: c, screen: graphics.isDrawingToScreen && window?.isVisible == true) { return }
        lastArtworkKey = key
        travel.prepare(key, content: renderCache.contentBounds,
                       enabled: window != nil && renderCache.benefitsFromRaster && textID == nil,
                       cache: renderCache, afterZoom: settlingZoom)
        if !renderCache.benefitsFromRaster || !artwork.draw(key, into: c,
            contentBounds: textID == nil ? renderCache.contentBounds : nil,
            extendEdges: travel.needsEdges, previewOnMiss: { self.travel.draw(key, into: c) },
            background: { Self.drawBackground(key, in: $0) }, render: { self.drawArtwork(key, in: $0) }) {
            artwork.discard()
            drawArtwork(key, in: c)
        }
        drawIndicators(key, in: c, dirty: dirtyRect)
    }

    func drawIndicators(_ key: CanvasArtwork.Key, in c: CGContext, dirty dirtyRect: NSRect) {
        c.saveGState()
        c.translateBy(x: key.pan.x, y: key.pan.y)
        c.scaleBy(x: session.zoom, y: session.zoom)
        textOverlay?.draw(in: c)
        if showsPixelGrid { drawPixelGrid(in: c) }
        if canHover { hover?.draw(in: c, zoom: session.zoom) }
        for id in session.selection {
            guard let n = session.node(id), let geometry = CanvasRenderer.selectionGeometry(id: id, page: textPreview ?? key.page) else { continue }
            c.saveGState()
            for clip in geometry.clips { c.addPath(clip); c.clip() }
            c.setStrokeColor(EditorPalette.accent.cgColor)
            c.setLineWidth(1.5/session.zoom)
            // Transform the outline, keeping its stroke and handle in viewport units.
            var transform = geometry.transform
            c.addPath(CGPath(rect: geometry.localBounds, transform: &transform))
            c.strokePath()
            if (n.kind != .group || n.isSVGContainer) && n.rotation == 0 && session.editable(id) {
                let handleSize = id == textID ? editor?.bounds.size ?? n.localEditingSize : n.localEditingSize
                let corner = CGPoint(x: handleSize.width, y: handleSize.height).applying(transform)
                let size = 8/session.zoom
                let handle = CGRect(x: corner.x-size/2, y: corner.y-size/2, width: size, height: size)
                c.setFillColor(NSColor.white.cgColor)
                c.fill(handle)
                c.stroke(handle)
            }
            c.restoreGState()
        }
        drawContainerDrag(in: c)
        drawPrecision(in: c)
        drawPathEditingOverlay(in: c)
        c.restoreGState()
        titles.draw(in: self, dirty: dirtyRect)
        if canHover { measurement?.draw(in: self, context: c) }
        if session.page.nodes.isEmpty { (L10n.text("开始设计\n选择上方工具，然后在画布中拖动") as NSString).draw(in: CGRect(x: 40, y: 35, width: 340, height: 70), withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.secondaryLabelColor]) }
        drawZoomMarquee(in: c)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        cancelZoomTool()
        let point = convert(event.locationInWindow, from: nil)
        if let editor, editor.frame.contains(point) { return editor.menu(for: event) }
        guard start == nil, precision == nil, pathEditingID == nil else { return nil }
        clearHover()
        if let label = title(at: point) { return session.layerMenu(target: label.id, owner: self) }
        let pair = canvasHit(at: world(event), modifiers: event.modifierFlags)
        // A selected group remains the target even over a child that normally
        // supports direct selection inside an imported component.
        let target = pair.map { hit, normal in
            if session.selection.contains(hit) { return hit }
            return session.ancestors(of: hit).first(where: { session.selection.contains($0.id) })?.id ?? normal
        }
        return session.layerMenu(target: target, hit: pair?.0, owner: self)
    }
    override func mouseDown(with event: NSEvent) {
        clearHover()
        if zoomTool != nil {
            let origin = convert(event.locationInWindow, from: nil)
            zoomTool = .tracking(origin, origin)
            return
        }
        if session.tool == .select, pathEditingID == nil,
           let label = title(at: convert(event.locationInWindow, from: nil)) {
            session.finishInput?()
            window?.makeFirstResponder(self)
            session.selectLayer(label.id, extending: event.clickCount == 1 && event.modifierFlags.contains(.shift))
            if event.clickCount == 2 {
                session.startSidebarRename(.layer(pageID: session.pageID, nodeID: label.id))
            }
            needsDisplay = true
            return
        }
        let point = world(event)
        if session.tool == .pen {
            if creationTool == .pen {
                appendPenPoint(point, close: event.clickCount > 1)
                if creationTool == .pen {
                    penDragStart = point
                    penSegmentIndex = penPoints.count > 1 ? penPoints.count - 1 : nil
                }
            } else {
                beginPen(at: point)
            }
            return
        }
        if let id = pathEditingID {
            if let node = session.node(id),
               let transform = SceneGeometry.worldTransform(id: id, in: session.page),
               let reference = nearestPathPoint(in: node, to: point, transform: transform) {
                if event.modifierFlags.contains(.shift) {
                    if pathSelectedPoints.contains(reference) { pathSelectedPoints.remove(reference) }
                    else { pathSelectedPoints.insert(reference) }
                    pathEditingPoint = nil
                } else {
                    pathSelectedPoints = [reference]
                    pathEditingPoint = reference
                    pathDragOrigin = point
                    pathDragNode = node
                    pathDragTransform = transform
                    session.beginGesture()
                }
                return
            }
            finishPathEditing(commit: true)
        }
        session.finishInput?(); window?.makeFirstResponder(self)
        let p = point; start = p; creation = nil; creationTool = nil; resizing = nil
        if session.tool == .select {
            if event.clickCount < 2, let id = resizeHandle(at: p) {
                resizing = id; session.beginGesture(); return
            }
            if let (hit, target) = canvasHit(at: p, modifiers: event.modifierFlags) {
                if event.modifierFlags.contains(.shift) { if session.selection.contains(target) { session.selection.remove(target) } else { session.selection.insert(target) } }
                else if !session.selection.contains(target) { session.selection = [target] }
                if event.clickCount == 2, session.node(hit)?.kind == .path {
                    beginPathEditing(hit, at: p, insert: event.modifierFlags.contains(.option))
                    return
                }
                if event.clickCount == 2, session.node(hit)?.kind == .text {
                    session.selection = [hit]
                    start = nil; beginText(hit, at: convert(event.locationInWindow, from: nil)); return
                }
                if let selected = session.selected, selected.rotation != 0 { session.message = "旋转图层请通过检查器修改尺寸" }
            } else {
                beginMarquee(at: p, extending: event.modifierFlags.contains(.shift))
                start = nil; needsDisplay = true; return
            }
            session.beginGesture()
        } else {
            session.beginGesture()
            let kind = NodeKind(rawValue: session.tool.rawValue) ?? .rectangle
            let node = DesignNode(name: session.tool.title, kind: kind, frame: CGRect(x: p.x, y: p.y, width: kind == .text ? 240 : 120, height: kind == .text ? 80 : 100), text: kind == .text ? L10n.text("输入文字") : "")
            if session.create(node) { creation = node.id; creationTool = session.tool } else { session.cancelGesture(); start = nil }
        }
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        if zoomTool != nil { adjustZoomMarquee(event); return }
        let p = world(event)
        if creationTool == .pen, let id = creation, let start = penDragStart,
           let segment = penSegmentIndex, let node = session.node(id),
           let transform = SceneGeometry.worldTransform(id: id, in: session.page),
           let end = pathPoint(PathPointReference(commandIndex: segment), in: node) {
            let inverse = transform.inverted()
            let localStart = start.applying(inverse)
            let localPoint = p.applying(inverse)
            let dx = localPoint.x - end.x
            let dy = localPoint.y - end.y
            let control1 = localStart
            let control2 = CGPoint(x: end.x - dx, y: end.y - dy)
            if let path = try? PathEditing.replaceLineWithCubic(at: segment, control1: control1,
                                                                  control2: control2, in: node.path) {
                session.document.updateNode(id: id) { $0.path = path }
                needsDisplay = true
            }
            return
        }
        if let id = pathEditingID, let reference = pathEditingPoint,
           let transform = pathDragTransform,
           let origin = pathDragOrigin,
           let baseline = pathDragNode {
            let inverse = transform.inverted()
            let localPoint = p.applying(inverse)
            let localOrigin = origin.applying(inverse)
            let delta = CGSize(width: localPoint.x - localOrigin.x, height: localPoint.y - localOrigin.y)
            let references = pathSelectedPoints.isEmpty ? [reference] : Array(pathSelectedPoints)
            var candidate = baseline.path
            do {
                for selected in references {
                    guard let point = pathPoint(selected, in: baseline) else { continue }
                    let destination = CGPoint(x: point.x + delta.width, y: point.y + delta.height)
                    if selected.role == .destination {
                        candidate = try PathEditing.movePoint(selected, to: destination, in: candidate)
                    } else {
                        candidate = try PathEditing.moveHandle(selected, to: destination,
                                                               mode: handleMode(for: event.modifierFlags), in: candidate)
                    }
                }
                applyEditedPath(candidate, to: id, baseFrame: baseline.frame)
            } catch { }
            needsDisplay = true
            return
        }
        if updateMarquee(to: p) { return }
        guard let start else { return }
        if let id = creation { session.document.updateNode(id: id) { $0.frame = CGRect(x: min(start.x,p.x), y: min(start.y,p.y), width: max(1,abs(p.x-start.x)), height: max(1,abs(p.y-start.y))) } }
        else if let id = resizing, let n = session.gestureStart?.node(id: id), let transform = SceneGeometry.worldTransform(id: id, in: session.page) {
            let local = p.applying(transform.inverted())
            session.document.updateNode(id: id) { node in
                let base = node.localEditingSize
                let sx = node.isSVGContainer && base.width > 0 ? node.frame.width / base.width : 1
                let sy = node.isSVGContainer && base.height > 0 ? node.frame.height / base.height : 1
                node.frame.size = CGSize(width: max(1, local.x * sx), height: max(1, local.y * sy))
                node.frame.origin = n.frame.origin
                node.syncSVGScale()
            }
        } else {
            let applied = moveSnapping(to: p, from: start, event: event)
            updateContainerDrag(to: p, from: start, applied: applied)
        }
        needsDisplay = true
    }
    private func finishCreation(tool: EditorTool?) {
        if let tool, session.tool == tool { session.tool = .select }
    }
    func finishGesture(beginTextEditing: Bool = false) {
        let id = creation, tool = creationTool
        if creationTool == .pen {
            if penPoints.count >= 2 { session.commitGesture() }
            else { session.cancelGesture() }
        } else if start != nil {
            session.commitGesture()
        }
        guides = []
        clearContainerDrag()
        start = nil; creation = nil; creationTool = nil; resizing = nil; penPoints = []
        penDragStart = nil; penSegmentIndex = nil
        if beginTextEditing, let id, session.node(id)?.kind == .text {
            beginText(id, selectingPlaceholder: true)
            if textID == id { textCreationTool = tool; return }
        }
        finishCreation(tool: tool)
    }
    override func mouseUp(with event: NSEvent) {
        if zoomTool != nil { finishZoomTool(event); return }
        if pathEditingPoint != nil {
            session.commitGesture()
            pathEditingPoint = nil
            pathDragOrigin = nil
            pathDragNode = nil
            pathDragTransform = nil
            needsDisplay = true
            return
        }
        if creationTool == .pen { return }
        finishContainerDrop()
        finishPrecision(); finishGesture(beginTextEditing: true); needsDisplay = true
    }
    override func keyDown(with event: NSEvent) {
        if textID == nil, event.charactersIgnoringModifiers?.lowercased() == "z",
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            if !event.isARepeat { activateZoomTool() }
            return
        }
        if zoomTool != nil {
            cancelZoomTool()
            if event.keyCode == 53 { return }
        }
        if event.keyCode == 53 {
            finishText(commit: false)
            finishPrecision(cancel: true)
            if pathEditingID != nil {
                if event.keyCode == 51 || event.keyCode == 117 {
                    deleteSelectedPathPoints()
                    return
                }
                finishPathEditing(commit: false)
                needsDisplay = true
                return
            }
            if creationTool == .pen {
                let tool = creationTool
                session.cancelGesture()
                session.selection = []
                finishCreation(tool: tool)
                creation = nil; creationTool = nil; penPoints = []
                penDragStart = nil; penSegmentIndex = nil
                session.message = "路径至少需要两个节点"
            } else if start != nil {
                session.cancelGesture(); start = nil; creation = nil; resizing = nil
                finishCreation(tool: creationTool); creationTool = nil
            }
            clearContainerDrag()
            guides = []; needsDisplay = true; return
        }
        if creationTool == .pen && (event.keyCode == 36 || event.keyCode == 76) {
            finishPen()
            return
        }
        if pathEditingID != nil && (event.keyCode == 51 || event.keyCode == 117) {
            deleteSelectedPathPoints()
            return
        }
        if pathEditingID != nil, let character = event.charactersIgnoringModifiers?.lowercased() {
            if character == "c" {
                togglePathClosed()
                return
            }
            if character == "r" {
                reversePath()
                return
            }
        }
        if (event.keyCode == 36 || event.keyCode == 76), pathEditingID == nil,
           let selected = session.selected, selected.kind == .text {
            session.finishInput?()
            beginText(selected.id)
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76), pathEditingID == nil,
           let selected = session.selected, selected.kind == .path {
            beginPathEditing(selected.id)
            return
        }
        if nudge(with: event) { return }
        if precision != nil { session.finishInput?() }
        if event.keyCode == 51 || event.keyCode == 117 { session.deleteSelection(); return }
        let tools: [String: EditorTool] = ["v": .select, "f": .frame, "r": .rectangle, "o": .ellipse, "p": .pen, "t": .text]
        if let tool = tools[event.charactersIgnoringModifiers ?? ""] {
            if tool == .pen, let selected = session.selected, selected.kind == .path {
                beginPathEditing(selected.id)
            } else {
                session.tool = tool
            }
        } else { super.keyDown(with: event) }
    }

    private func beginPen(at point: CGPoint) {
        session.finishInput?()
        window?.makeFirstResponder(self)
        session.beginGesture()
        penPoints = [point]
        do {
            let style = NodeStyle(fill: nil, stroke: RGBAColor(red: 0.27, green: 0.48, blue: 0.95), strokeWidth: 2)
            let node = try PathEditing.makeNode(name: session.tool.title, points: penPoints, style: style)
            guard session.create(node) else {
                session.cancelGesture(); penPoints = []; penDragStart = nil; penSegmentIndex = nil; return
            }
            creation = node.id
            creationTool = .pen
            session.message = "点击添加路径节点 · Enter 完成 · Escape 取消"
            needsDisplay = true
        } catch {
            session.cancelGesture()
            penPoints = []
            session.message = "无法创建路径"
        }
    }

    func beginPathEditing(_ id: UUID, at point: CGPoint? = nil, insert: Bool = false) {
        session.finishInput?()
        clearHover()
        pathEditingID = id
        pathSelectedPoints = []
        pathDragOrigin = nil
        if insert { session.beginGesture() }
        session.selection = [id]
        if let point,
           let node = session.node(id),
           let transform = SceneGeometry.worldTransform(id: id, in: session.page) {
            pathDragNode = node
            pathDragTransform = transform
            pathEditingPoint = insert ? insertPathPoint(node: node, at: point, transform: transform) : nearestPathPoint(in: node, to: point, transform: transform)
            if let pathEditingPoint {
                pathSelectedPoints = [pathEditingPoint]
                pathDragOrigin = point
            }
            if pathEditingPoint != nil, !insert { session.beginGesture() }
        } else {
            pathEditingPoint = nil
        }
        session.message = "拖动节点编辑路径 · Escape 退出节点编辑"
        needsDisplay = true
    }

    private func finishPathEditing(commit: Bool) {
        guard pathEditingID != nil else { return }
        if pathEditingPoint != nil {
            if commit { session.commitGesture() } else { session.cancelGesture() }
        }
        pathEditingID = nil
        pathEditingPoint = nil
        pathSelectedPoints = []
        pathDragOrigin = nil
        pathDragNode = nil
        pathDragTransform = nil
        needsDisplay = true
    }

    private func applyEditedPath(_ path: VectorPath, to id: UUID, baseFrame: CGRect? = nil) {
        guard let geometry = try? PathEditing.normalized(path) else { return }
        session.document.updateNode(id: id) {
            let oldFrame = baseFrame ?? $0.frame
            $0.frame = CGRect(x: oldFrame.minX + geometry.frame.minX,
                              y: oldFrame.minY + geometry.frame.minY,
                              width: geometry.frame.width,
                              height: geometry.frame.height)
            $0.path = geometry.path
        }
    }

    private func handleMode(for flags: NSEvent.ModifierFlags) -> PathHandleMode {
        if flags.contains(.option) { return .mirrored }
        if flags.contains(.shift) { return .aligned }
        return .free
    }

    private func togglePathClosed(id: UUID? = nil) {
        guard let id = id ?? pathEditingID, let node = session.node(id) else { return }
        do {
            session.beginGesture()
            let path = try PathEditing.togglingClosed(node.path)
            applyEditedPath(path, to: id)
            session.commitGesture()
            needsDisplay = true
        } catch {
            session.message = "无法切换路径闭合状态"
        }
    }

    private func reversePath(id: UUID? = nil) {
        guard let id = id ?? pathEditingID, let node = session.node(id) else { return }
        do {
            session.beginGesture()
            let path = try PathEditing.reversed(node.path)
            applyEditedPath(path, to: id)
            session.commitGesture()
            needsDisplay = true
        } catch {
            session.message = "无法反向路径"
        }
    }

    private func deleteSelectedPathPoints() {
        guard let id = pathEditingID, let node = session.node(id) else { return }
        let indices = Set(pathSelectedPoints.filter { $0.role == .destination }.map(\.commandIndex))
        guard !indices.isEmpty else { return }
        do {
            let path = try PathEditing.removeCommands(at: indices, from: node.path)
            session.document.updateNode(id: id) { $0.path = path }
            session.commitGesture()
            pathSelectedPoints = []
            pathEditingPoint = nil
            pathDragOrigin = nil
            needsDisplay = true
        } catch {
            session.message = "路径至少需要保留一个节点"
        }
    }

    private func pathPoint(_ reference: PathPointReference, in node: DesignNode) -> CGPoint? {
        guard node.path.commands.indices.contains(reference.commandIndex) else { return nil }
        switch (node.path.commands[reference.commandIndex], reference.role) {
        case (.move(let point), .destination), (.line(let point), .destination): return point
        case let (.cubic(control1, _, _), .control1): return control1
        case let (.cubic(_, control2, _), .control2): return control2
        case let (.cubic(_, _, destination), .destination): return destination
        default: return nil
        }
    }

    private func pathPointReferences(in node: DesignNode) -> [PathPointReference] {
        node.path.commands.enumerated().flatMap { index, command in
            switch command {
            case .move, .line: return [PathPointReference(commandIndex: index)]
            case .cubic: return [PathPointReference(commandIndex: index, role: .control1),
                                  PathPointReference(commandIndex: index, role: .control2),
                                  PathPointReference(commandIndex: index)]
            case .close: return []
            }
        }
    }

    private func nearestPathPoint(in node: DesignNode, to worldPoint: CGPoint,
                                  transform: CGAffineTransform) -> PathPointReference? {
        let localPoint = worldPoint.applying(transform.inverted())
        return pathPointReferences(in: node).compactMap { reference -> (PathPointReference, CGFloat)? in
            guard let point = pathPoint(reference, in: node) else { return nil }
            return (reference, hypot(point.x - localPoint.x, point.y - localPoint.y))
        }.filter { $0.1 <= 12 / session.zoom }.min { $0.1 < $1.1 }?.0
    }

    private func insertPathPoint(node: DesignNode, at worldPoint: CGPoint,
                                 transform: CGAffineTransform) -> PathPointReference? {
        let local = worldPoint.applying(transform.inverted())
        let commands = node.path.commands
        guard commands.count >= 2 else { return nil }
        var best: (index: Int, distance: CGFloat)?
        for index in commands.indices.dropFirst() {
            guard case let .line(destination) = commands[index],
                  let previous = pathPoint(PathPointReference(commandIndex: index - 1), in: node) else { continue }
            let dx = destination.x - previous.x, dy = destination.y - previous.y
            let lengthSquared = dx * dx + dy * dy
            guard lengthSquared > 0 else { continue }
            let t = max(0, min(1, ((local.x - previous.x) * dx + (local.y - previous.y) * dy) / lengthSquared))
            let projected = CGPoint(x: previous.x + t * dx, y: previous.y + t * dy)
            let distance = hypot(local.x - projected.x, local.y - projected.y)
            if best == nil || distance < best!.distance { best = (index, distance) }
        }
        guard let best, best.distance <= 16 / session.zoom else { return nil }
        guard let path = try? PathEditing.insertLine(after: best.index - 1, to: local, in: node.path) else { return nil }
        applyEditedPath(path, to: pathEditingID ?? node.id)
        return PathPointReference(commandIndex: best.index)
    }

    private func drawPathEditingOverlay(in context: CGContext) {
        guard let id = pathEditingID, let node = session.node(id),
              let transform = SceneGeometry.worldTransform(id: id, in: session.page) else { return }
        context.saveGState()
        context.concatenate(transform)
        let radius = 5 / session.zoom
        for reference in pathPointReferences(in: node) {
            guard let point = pathPoint(reference, in: node) else { continue }
            if reference.role != .destination,
               let destination = pathPoint(PathPointReference(commandIndex: reference.commandIndex), in: node) {
                context.setStrokeColor(EditorPalette.accent.withAlphaComponent(0.55).cgColor)
                context.setLineWidth(1 / session.zoom)
                context.move(to: destination)
                context.addLine(to: point)
                context.strokePath()
            }
            let isControl = reference.role != .destination
            let selected = pathSelectedPoints.contains(reference)
            context.setFillColor(selected ? NSColor.systemYellow.cgColor : (isControl ? NSColor.white : EditorPalette.accent).cgColor)
            context.setStrokeColor(EditorPalette.accent.cgColor)
            context.setLineWidth(1 / session.zoom)
            let circle = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            context.fillEllipse(in: circle)
            context.strokeEllipse(in: circle)
        }
        context.restoreGState()
    }

    private func appendPenPoint(_ point: CGPoint, close: Bool) {
        guard let id = creation, creationTool == .pen else { return }
        let nearStart = penPoints.count >= 2 && hypot(point.x - penPoints[0].x, point.y - penPoints[0].y) <= 10 / session.zoom
        if (close || nearStart) && penPoints.count >= 2 {
            do {
                let geometry = try PathEditing.geometry(points: penPoints, closed: true)
                session.document.updateNode(id: id) { $0.frame = geometry.frame; $0.path = geometry.path }
                finishPen()
            } catch {
                session.message = "无法闭合路径"
            }
            return
        }
        penPoints.append(point)
        updatePenNode(id: id)
        needsDisplay = true
    }

    private func updatePenNode(id: UUID) {
        guard let geometry = try? PathEditing.geometry(points: penPoints) else { return }
        session.document.updateNode(id: id) { $0.frame = geometry.frame; $0.path = geometry.path }
    }

    private func finishPen() {
        guard creationTool == .pen else { return }
        guard penPoints.count >= 2 else {
            session.cancelGesture()
            session.selection = []
            creation = nil; creationTool = nil; penPoints = []
            session.message = "路径至少需要两个节点"
            return
        }
        finishGesture()
    }
    override func keyUp(with event: NSEvent) {
        if releaseNudge(event.keyCode) { return }
        super.keyUp(with: event)
    }
    override func resignFirstResponder() -> Bool {
        cancelZoomTool()
        // beginText already owns the shared history when AppKit resigns Canvas.
        finishPrecision()
        if textID == nil { finishGesture() }
        return super.resignFirstResponder()
    }
    private static let wheelLineSize: CGSize = {
        let reference = NSScrollView()
        return CGSize(width: reference.horizontalLineScroll, height: reference.verticalLineScroll)
    }()

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            zoom(to: session.zoom * exp(-event.scrollingDeltaY / 100), anchor: convert(event.locationInWindow, from: nil))
            return
        }
        // AppKit has already applied the user's scrolling direction. Pan is
        // the content translation, in screen points, independent of zoom.
        let unit = event.hasPreciseScrollingDeltas ? CGSize(width: 1, height: 1) : Self.wheelLineSize
        let dx = event.scrollingDeltaX * unit.width, dy = event.scrollingDeltaY * unit.height
        guard dx != 0 || dy != 0 else { return }
        overview?.deferThumbnailForPan()
        session.finishInput?()
        session.pan = CGPoint(x: session.pan.x + dx, y: session.pan.y + dy)
    }
    override func magnify(with event: NSEvent) {
        updateMagnification(event.magnification, at: convert(event.locationInWindow, from: nil), phase: event.phase)
    }
    func zoom(to value: CGFloat, anchor: CGPoint) {
        guard value.isFinite, anchor.x.isFinite, anchor.y.isFinite else { return }
        session.finishInput?()
        let z = CanvasZoomRange.clamp(value)
        guard session.zoom != z else { return }
        let ratio = z / session.zoom
        session.pan = CGPoint(x: anchor.x - (anchor.x - session.pan.x) * ratio,
                              y: anchor.y - (anchor.y - session.pan.y) * ratio)
        session.zoom = z
        needsDisplay = true
    }
    func beginText(_ id: UUID, at point: CGPoint? = nil, selectingPlaceholder: Bool = false) {
        guard editor == nil, let node = session.node(id), node.kind == .text, session.editable(id),
              let world = SceneGeometry.worldTransform(id: id, in: session.page) else { return }
        let (view, storage) = InlineTextView.make(for: node, transform: world.concatenating(screenTransform))
        session.beginGesture()
        clearHover()
        textID = id
        draftBranch = Set(session.ancestors(of: id).map(\.id))
        draftBranch.insert(id)
        inputStorage = storage
        view.commitEditing = { [weak self] in self?.finishText(commit: true) }
        view.markedTextChanged = { [weak self] in self?.updateTextPreview() }
        view.delegate = self
        view.setAccessibilityIdentifier("editor.inlineText")
        view.setAccessibilityLabel(L10n.text("编辑文字，Command Return 完成，Escape 取消"))
        addSubview(view)
        editor = view
        window?.makeFirstResponder(view)
        if selectingPlaceholder { view.selectAll(nil) }
        else {
            let end = view.string.utf16.count
            let index = point.map { view.characterIndexForInsertion(at: view.convert($0, from: self)) } ?? end
            view.setSelectedRange(NSRange(location: min(index, end), length: 0))
        }
        session.message = "Command Return 完成文字编辑 · Escape 取消"
        needsDisplay = true
    }

    func textDidChange(_ notification: Notification) {
        guard notification.object as? NSTextView === editor else { return }
        updateTextPreview()
    }

    private func updateTextPreview() {
        guard let editor, let id = textID,
              let node = session.node(id), let index = session.document.pages.firstIndex(where: { $0.id == session.pageID })
        else { return }
        // Keep the draft in its original stacking order. Masking, backdrop
        // sampling, opacity and transforms stay identical to the committed layer.
        textOverlay = nil
        var preview = node
        if node.text == editor.string { textPreview = nil }
        else {
            preview.text = editor.string
            FontWeights.fit(&preview)
            renderCache.update(session.page)
            textOverlay = CanvasTextOverlay(label: preview, session: session, cache: renderCache)
            var draft = session.document
            draft.updateNode(id: id, onPageAt: index) { $0 = preview }
            textPreview = draft.pages[index]
        }
        if editor.bounds.size != preview.frame.size || node.textBaseline != nil,
           let view = editor as? InlineTextView,
           let world = SceneGeometry.worldTransform(id: id, in: textPreview ?? session.page) {
            view.place(size: preview.frame.size, transform: world.concatenating(screenTransform))
        }
        needsDisplay = true
    }

    func finishText(commit: Bool) {
        guard let editor, let id = textID else { return }
        let shouldRestoreCanvasFocus = window?.firstResponder === editor
        if commit, session.editable(id), session.node(id)?.text != editor.string {
            session.updateOnPage(id) { $0.text = editor.string; FontWeights.fit(&$0) }
            session.commitGesture()
        } else { session.cancelGesture() }
        self.editor = nil; textID = nil; textPreview = nil; textOverlay = nil
        editor.delegate = nil
        editor.removeFromSuperview()
        inputStorage = nil
        draftBranch.removeAll()
        finishCreation(tool: textCreationTool); textCreationTool = nil
        // Another control may already own focus when it asks Canvas to commit.
        if shouldRestoreCanvasFocus { window?.makeFirstResponder(self) }
        needsDisplay = true
    }
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) { finishText(commit: false); return true }
        return false
    }
}
