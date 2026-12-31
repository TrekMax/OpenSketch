import AppKit
import SwiftUI
import OpenSketchCore

struct CanvasHost: NSViewRepresentable {
    @Environment(\.locale) private var locale
    var session: EditorSession
    func makeNSView(context: Context) -> CanvasView { CanvasView(session: session, mapPreferences: .shared) }
    func updateNSView(_ view: CanvasView, context: Context) {
        _ = session.prototypeMode
        _ = locale; _ = session.document; _ = session.tool; _ = session.selection; _ = session.zoom; _ = session.grid; _ = session.snapping; _ = session.needsInitialFit
        _ = session.showsLayouts
        _ = session.showsRulers
        view.updatePenCursor()
        if let id = session.pathEditingRequest { session.pathEditingRequest = nil; view.beginPathEditing(id) }
        view.refreshLanguage(); view.refreshCanvas(); view.needsLayout = true
    }
}
@MainActor final class CanvasView: NSView, NSTextViewDelegate {
    let session: EditorSession
    var rulerDrag: RulerDrag?
    var start: CGPoint?
    var prototypePointer: PrototypePointer?
    var prototypeCache: (DesignPage, PrototypeScene)?
    var creation: UUID?
    private var creationTool: EditorTool?
    private var textCreationTool: EditorTool?
    var transformBoxCache: (page: DesignPage, selection: Set<UUID>, box: CanvasTransformBox)?
    var resizing: CanvasTransformDrag? {
        didSet {
            if (resizing == nil) != (oldValue == nil) { window?.invalidateCursorRects(for: self) }
        }
    }
    var transformCursor: NSCursor? {
        didSet { if transformCursor !== oldValue { window?.invalidateCursorRects(for: self) } }
    }
    var editor: NSTextView?
    var textID: UUID?
    private var inputStorage: NSTextStorage?
    private var textPreview: DesignPage?
    private var textOverlay: CanvasTextOverlay?
    private var draftBranch = Set<UUID>()
    private(set) var filters = FilterRenderer.Cache()
    var precision: PrecisionInput?
    var spacingHover: SmartLayout.Handle?
    var arrangementHover: CanvasArrangementHandle?
    var zoomTool: CanvasZoomTool?
    let liveZoom = CanvasLiveZoom()
    let zoomPyramid = CanvasZoomPyramid()
    let zoomWorker = CanvasZoomWorker()
    private(set) var lastArtworkKey: CanvasArtwork.Key?
    var guides: [SnapGuide] = []
    var penSnapping = PenSnapping()
    var containerDrag: ContainerDrag?
    var layerMove: CanvasLayerMove?
    var pathHover: CanvasPathHover? {
        didSet {
            guard pathHover?.outlineID != oldValue?.outlineID else { return }
            invalidateHover(penOutline)
            penOutline = pathHover?.outlineID.flatMap { session.node($0) }.map { CanvasHover($0, session: session) }
            invalidateHover(penOutline)
        }
    }
    private(set) var penOutline: CanvasHover?
    private var activePathCursor: CanvasPathCursor?
    var usesPenCursor: Bool {
        session.tool == .pen || session.pathInspector?.scissors == true || (session.pathInspector?.canContinue == true && session.pathInspector?.selectionOnly == false)
    }
    func updatePenCursor() {
        let next = pathCursor
        if next == nil, pathHover != nil { pathHover = nil; needsDisplay = true }
        guard activePathCursor != next else { return }
        activePathCursor = next
        window?.invalidateCursorRects(for: self)
    }
    var pen: CanvasPen?
    var pathEdit: CanvasPathEdit?
    var offsetPreview: PathOffsetPreview?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.contains(where: { ["svg", "png", "jpg", "jpeg"].contains(($0 as? URL)?.pathExtension.lowercased() ?? "") }) == true else { return [] }
        return .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { draggingEntered(sender) != [] }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.compactMap({ $0 as? URL }).first(where: { ["svg", "png", "jpg", "jpeg"].contains($0.pathExtension.lowercased()) }) else { return false }
        if url.pathExtension.lowercased() != "svg" {
            let target = convert(sender.draggingLocation, from: nil).applying(screenTransform.inverted())
            session.loadPhoto(url, at: target)
            return true
        }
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
        session.photoCenter = { [weak self] in
            guard let self else { return .zero }
            return CGPoint(x: self.bounds.midX, y: self.bounds.midY).applying(self.screenTransform.inverted())
        }
        session.focusPhotoCanvas = { [weak self] in self?.window?.makeFirstResponder(self) }
        session.invalidateArrangement = { [weak self] in self?.invalidateArrangement() }
        session.finishInput = { [weak self] in
            self?.rulerDrag = nil
            self?.endLiveZoom()
            self?.cancelZoomTool()
            if self?.penOutline != nil { self?.showPathHover(nil) }
            self?.finishText(commit: true)
            self?.finishPrecision()
            self?.finishPathOffset(apply: false)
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
        session.visiblePageRect = { [weak self] in
            guard let self else { return .zero }
            return self.bounds.applying(self.screenTransform.inverted())
        }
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
        bindPathEditing()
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
        offsetPreview == nil && session.tool == .select && zoomTool == nil && start == nil && precision == nil && pathEdit == nil && textID == nil
    }
    private var lastViewport: Viewport?
    private struct Viewport: Equatable {
        let pan: CGPoint
        let zoom: CGFloat
        let grid: Bool
        let layouts: Bool
        let lines: [RulerGuide]?
        let selection: Set<UUID>
        let tool: EditorTool
        let prototypeMode: PrototypeMode
        let language: String
    }

    func refreshCanvas() {
        if let offsetPreview, !offsetPreview.matches(session) { finishPathOffset(apply: false) }
        overview?.update()
        if session.prototypeMode == .off { prototypeCache = nil }
        if prototypePointer?.mode != session.prototypeMode { prototypePointer = nil }
        let state = Viewport(pan: session.pan, zoom: session.zoom, grid: session.grid,
                             layouts: session.showsLayouts, lines: session.showsRulers ? session.page.rulerGuides ?? [] : nil,
                             selection: session.selection, tool: session.tool, prototypeMode: session.prototypeMode, language: L10n.locale.identifier)
        defer { lastViewport = state }
        let damage = renderCache.update(session.page)
        if let cached = transformBoxCache,
           cached.selection != session.selection || cached.page != session.page { transformBoxCache = nil }
        if penOutline != nil, lastViewport != state || damage?.isNull != true { showPathHover(nil) }
        if !canHover || lastViewport != state || damage?.isNull != true { clearHover() }
        guard lastViewport == state, var damage else { needsDisplay = true; return }
        guard !damage.isNull else { return }
        if session.showsRulers { invalidateRulerBars() }
        // Inner shadow handles can sit outside every painted pixel. Redraw
        // both their old and new positions even for inspector-only changes.
        if session.shadowSelection != nil || session.prototypeMode != .off { needsDisplay = true; return }
        // A changed layer can add or remove handles in otherwise untouched
        // gaps. Include the other selected layers to cover both old and new gaps.
        if canHover, session.selection.count > 1 {
            guard let box = session.multipleSelectionBox else { needsDisplay = true; return }
            damage = damage.union(box.rect.applying(box.world))
        }
        var rect = damage.applying(CGAffineTransform(translationX: state.pan.x, y: state.pan.y)
            .scaledBy(x: state.zoom, y: state.zoom))
        if canHover, !session.selection.isEmpty {
            // Redraw both the old and the new grid control outside the artwork.
            rect.size.width += Self.gridHandleOffset + 2
            rect.size.height += Self.gridHandleOffset
        }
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
        if let crop = session.imageCrop {
            crop.draw(in: c, zoom: session.zoom)
            c.restoreGState()
            return
        }
        if !renderCache.sliceGuides.isEmpty {
            c.saveGState()
            c.setStrokeColor(NSColor.systemOrange.cgColor)
            c.setLineDash(phase: 0, lengths: [4 / session.zoom, 3 / session.zoom])
            for rect in renderCache.sliceGuides.values { c.stroke(rect, width: 1 / session.zoom) }
            c.restoreGState()
        }
        textOverlay?.draw(in: c)
        drawLayoutGrids(in: c, page: key.page, dirty: dirtyRect)
        if showsPixelGrid { drawPixelGrid(in: c) }
        if canHover { hover?.draw(in: c, zoom: session.zoom) }
        let draft = textID.flatMap { CanvasRenderer.selectionGeometry(id: $0, page: textPreview ?? key.page) }
        var draftBounds: CGRect?
        if !session.gridDragActive, let box = selectionBox(geometry: draft) {
            if draft != nil { draftBounds = box.rect.applying(box.world) }
            c.saveGState()
            for clip in box.clips { c.addPath(clip); c.clip() }
            c.setStrokeColor(EditorPalette.accent.cgColor)
            c.setLineWidth(1 / session.zoom)
            var transform = box.world
            c.addPath(CGPath(rect: box.rect, transform: &transform))
            c.strokePath()
            drawTransformHandles(box, in: c)
            c.restoreGState()
        } else if !session.gridDragActive {
            for id in session.selection {
                if offsetPreview != nil || pathEdit?.ids.contains(id) == true || (pen != nil && id == creation) { continue }
                guard let geometry = CanvasRenderer.selectionGeometry(id: id, page: textPreview ?? key.page) else { continue }
                c.saveGState()
                for clip in geometry.clips { c.addPath(clip); c.clip() }
                c.setStrokeColor(EditorPalette.accent.cgColor)
                c.setLineWidth(1.5 / session.zoom)
                var transform = geometry.transform
                c.addPath(CGPath(rect: geometry.localBounds, transform: &transform))
                c.strokePath()
                c.restoreGState()
            }
        }
        drawContainerDrag(in: c)
        drawPrecision(in: c)
        drawPenOverlay(in: c)
        if let offsetPreview { offsetPreview.draw(in: c, zoom: session.zoom) }
        else { drawPathEditingOverlay(in: c) }
        drawPrototype(in: c)
        c.restoreGState()
        drawArrangement(in: c, draftBounds: draftBounds)
        drawGradientAxis(in: c)
        titles.draw(in: self, dirty: dirtyRect)
        drawShadowHandles(in: c)
        if canHover { (measurement ?? hover?.offsets)?.draw(in: self, context: c) }
        moveMeasurement?.draw(in: self, context: c)
        if session.page.nodes.isEmpty { (L10n.text("开始设计\n选择上方工具，然后在画布中拖动") as NSString).draw(in: CGRect(x: 40, y: 35, width: 340, height: 70), withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.secondaryLabelColor]) }
        drawZoomMarquee(in: c)
        drawTransformBadge()
        drawRulers(in: c)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        cancelZoomTool()
        let point = convert(event.locationInWindow, from: nil)
        if let menu = rulerMenu(at: point) { return menu }
        if let editor, editor.frame.contains(point) { return editor.menu(for: event) }
        guard start == nil, pen == nil, precision == nil, pathEdit == nil else { return nil }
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
        if let crop = session.imageCrop {
            window?.makeFirstResponder(self)
            if event.clickCount >= 2 || !crop.begin(world(event), zoom: session.zoom) { session.finishImageCrop(apply: true) }
            return
        }
        if offsetPreview != nil { window?.makeFirstResponder(self); return }
        clearHover()
        if beginRuler(event) { return }
        if zoomTool != nil {
            let origin = convert(event.locationInWindow, from: nil)
            zoomTool = .tracking(origin, origin)
            return
        }
        if prototypeMouseDown(event) { return }
        if canHover, event.clickCount == 1, let axis = CanvasShadow(session: session),
           let handle = axis.hit(world(event), zoom: session.zoom, flags: event.modifierFlags) {
            window?.makeFirstResponder(self)
            beginShadowDrag(axis, handle: handle, at: world(event))
            return
        }
        if session.tool == .select, pathEdit == nil,
           let label = title(at: convert(event.locationInWindow, from: nil)) {
            session.finishInput?()
            window?.makeFirstResponder(self)
            if event.clickCount == 1, event.modifierFlags.contains(.option), session.editable(label.id) {
                layerMove = CanvasLayerMove(session: session, hit: label.id)
                if !session.selection.contains(label.id) { session.selection = [label.id] }
                start = world(event)
                session.beginGesture()
                needsDisplay = true
                return
            }
            session.selectLayer(label.id, extending: event.clickCount == 1 && event.modifierFlags.contains(.shift))
            if event.clickCount == 2 {
                session.startSidebarRename(.layer(pageID: session.pageID, nodeID: label.id))
            }
            needsDisplay = true
            return
        }
        if session.tool == .pen || pen != nil || pathEdit != nil { endLiveZoom() }
        let point = world(event)
        if session.tool == .pen {
            switch penInteraction(at: point, flags: event.modifierFlags) {
            case .current:
                window?.makeFirstResponder(self)
                _ = clickPath(at: point, event: event)
            case .target(let hit):
                beginPenEdit(hit, at: point, flags: event.modifierFlags)
            case .draw:
                placePenPoint(at: point, event: event)
            }
            return
        }
        if pathEdit != nil {
            window?.makeFirstResponder(self)
            if clickPath(at: point, event: event) { return }
            finishPathEditing(commit: true)
        }
        session.finishInput?(); window?.makeFirstResponder(self)
        if session.tool == .text, let (hit, _) = canvasHit(at: point, modifiers: event.modifierFlags),
           session.node(hit)?.kind == .text, session.editable(hit) {
            session.selection = [hit]
            beginText(hit, at: convert(event.locationInWindow, from: nil))
            if textID == hit { textCreationTool = .text }
            return
        }
        let p = point; start = p; creation = nil; creationTool = nil; resizing = nil
        if session.tool == .select {
            if event.clickCount == 1, let axis = CanvasGradient(session: session),
               let handle = axis.hit(p, zoom: session.zoom, modifiers: event.modifierFlags) {
                beginGradientDrag(axis, handle: handle, at: p)
                return
            }
            if event.clickCount == 2, event.modifierFlags.intersection([.command, .control, .shift]).isEmpty,
               let drag = transformHit(at: p, flags: event.modifierFlags),
               !drag.rotating, drag.handle.isEdge, let layer = session.selected {
                let fill = event.modifierFlags.contains(.option)
                let nested = session.ancestors(of: layer.id).first?.stackLayout != nil && layer.constraints?.ignoresStack != true
                if fill ? nested : layer.stackLayout != nil {
                    start = nil
                    session.setStackSizing(fill ? .fill : .fit, width: drag.handle.x != 0, on: layer.id)
                    needsDisplay = true
                    return
                }
            }
            if event.clickCount < 2, var drag = transformHit(at: p, flags: event.modifierFlags) {
                if drag.box.roots.count > 1 {
                    drag.selection = CanvasSelectionTransform(roots: drag.box.roots, session: session)
                }
                resizing = drag
                session.beginGesture()
                needsDisplay = true
                return
            }
            if event.clickCount == 1, let handle = spacingHit(at: p, flags: event.modifierFlags) {
                beginSpacingDrag(at: p, handle: handle)
                return
            }
            if event.clickCount == 1, let handle = arrangementHit(at: p, flags: event.modifierFlags) {
                beginArrangementDrag(at: p, handle: handle)
                return
            }
            if let (hit, target) = canvasHit(at: p, modifiers: event.modifierFlags) {
                let move = CanvasLayerMove(session: session, hit: hit)
                if event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.option) {
                    // Defer removal so Shift can constrain a drag on a selected layer.
                    if session.selection.contains(target) { move.removeOnClick = target }
                    else { session.selection.insert(target) }
                } else if !session.selection.contains(target) {
                    session.selection = [target]
                }
                if event.clickCount == 2, session.node(hit)?.image != nil {
                    start = nil
                    session.beginImageCrop(hit)
                    return
                }
                if event.clickCount == 2, session.node(hit)?.kind == .path {
                    beginPathEditing(hit, at: p, insert: event.modifierFlags.contains(.option))
                    return
                }
                if event.clickCount == 2, session.node(hit)?.kind == .text {
                    session.selection = [hit]
                    start = nil; beginText(hit, at: convert(event.locationInWindow, from: nil)); return
                }
                layerMove = move
            } else {
                beginMarquee(at: p, extending: event.modifierFlags.contains(.shift))
                start = nil; needsDisplay = true; return
            }
            session.beginGesture()
        } else {
            session.beginGesture()
            let kind = NodeKind(rawValue: session.tool.rawValue) ?? .rectangle
            var node = DesignNode(name: session.tool.title, kind: kind,
                                  frame: CGRect(x: p.x, y: p.y, width: 120, height: 100))
            if session.tool == .slice {
                node.isExportSlice = true
                node.style = .init(fill: nil)
                session.exportOptions.scope = .selection
            }
            if kind == .text {
                node.text = L10n.text("输入文字")
                node.textSizing = .autoWidth
                FontWeights.fit(&node)
            }
            if session.create(node) { creation = node.id; creationTool = session.tool } else { session.cancelGesture(); start = nil }
        }
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        if rulerDrag != nil { trackRuler(event); return }
        if let crop = session.imageCrop { crop.move(world(event)); needsDisplay = true; return }
        if zoomTool != nil { adjustZoomMarquee(event); return }
        if prototypePointer?.start != nil, prototypeMoved(event) { return }
        let p = world(event)
        if pen != nil {
            pen?.drag(to: p, zoom: session.zoom, shift: event.modifierFlags.contains(.shift))
            updatePenNode()
            return
        }
        if pathEdit?.marquee != nil {
            updatePathMarquee(to: p, shift: event.modifierFlags.contains(.shift))
            return
        }
        if pathEdit?.drag != nil {
            dragPath(to: p, flags: event.modifierFlags)
            return
        }
        if updateShadowDrag(to: p, flags: event.modifierFlags) { return }
        if updateGradientDrag(to: p, flags: event.modifierFlags) { return }
        if updateSpacingDrag(to: p) || updateArrangementDrag(to: p) || updateMarquee(to: p) { return }
        guard let start else { return }
        if let id = creation {
            let dx = abs(p.x - start.x), dy = abs(p.y - start.y)
            let zoom = session.zoom
            session.updateOnPage(id) { node in
                node.frame = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: max(1, dx), height: max(1, dy))
                guard node.kind == .text else { return }
                if dx * zoom < 3 && dy * zoom < 3 {
                    node.frame.origin = start
                    node.textSizing = .autoWidth
                } else if dy < node.fontSize {
                    node.frame.origin.y = start.y
                    node.textSizing = .autoHeight
                } else {
                    node.textSizing = .fixed
                }
                FontWeights.fit(&node)
            }
        }
        else if resizing != nil {
            updateTransform(to: p, flags: event.modifierFlags)
        } else {
            updateLayerMove(to: p, flags: event.modifierFlags)
        }
        needsDisplay = true
    }
    private func finishCreation(tool: EditorTool?) {
        if let tool, session.tool == tool { session.tool = .select }
    }
    func finishGesture(beginTextEditing: Bool = false, cancelPen: Bool = false) {
        clearPenSnapping(reset: true)
        let id = creation, tool = creationTool
        if creationTool == .pen {
            session.penHistory = nil
            if !cancelPen, pen?.canFinish == true { session.commitGesture() }
            else {
                session.cancelGesture()
                session.selection = pen?.previousSelection ?? []
            }
            pen = nil
            needsDisplay = true
        } else if layerMove != nil {
            finishLayerMove()
        } else if start != nil {
            // Ordinary frames still use their layout constraints on resize.
            let transformed = resizing?.box.node.kind == .group && resizing?.box.node.stackLayout == nil ? resizing?.box.roots : nil
            session.commitGesture(transformedRoots: transformed ?? [])
            if resizing?.selection != nil { session.rememberSelectionFrame() }
        }
        guides = []
        clearContainerDrag()
        start = nil; creation = nil; creationTool = nil; resizing = nil
        if beginTextEditing, let id, session.node(id)?.kind == .text {
            beginText(id, selectingPlaceholder: true)
            if textID == id { textCreationTool = tool; return }
        }
        finishCreation(tool: tool)
    }
    override func mouseUp(with event: NSEvent) {
        if rulerDrag != nil { trackRuler(event, finish: true); return }
        if let crop = session.imageCrop { crop.end(); return }
        if zoomTool != nil { finishZoomTool(event); return }
        if prototypeMouseUp(event) { return }
        if pathEdit != nil {
            if pathEdit?.marquee != nil {
                updatePathMarquee(to: world(event), shift: event.modifierFlags.contains(.shift))
                finishPathMarquee(cancel: false)
            } else { finishPathDrag(commit: true) }
            return
        }
        if pen != nil { pen?.release(); return }
        selectUnderRotationHandle(event)
        finishContainerDrop()
        finishPrecision(); finishGesture(beginTextEditing: true); needsDisplay = true
    }
    override func keyDown(with event: NSEvent) {
        if handleOpacityKey(event) { return }
        if event.keyCode == 53, rulerDrag != nil { rulerDrag = nil; needsDisplay = true; return }
        if event.keyCode == 37, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .control {
            if !event.isARepeat { session.showsLayouts.toggle(); needsDisplay = true }
            return
        }
        if event.keyCode == 15, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .control {
            if !event.isARepeat { session.showsRulers.toggle(); rulerDrag = nil; needsDisplay = true }
            return
        }
        if session.imageCrop != nil {
            if event.keyCode == 53 { session.finishImageCrop(apply: false) }
            if event.keyCode == 36 || event.keyCode == 76 { session.finishImageCrop(apply: true) }
            return
        }
        if offsetPreview != nil {
            if event.keyCode == 53 { finishPathOffset(apply: false) }
            if event.keyCode == 36 || event.keyCode == 76 { finishPathOffset(apply: true) }
            return
        }
        if prototypeKey(event) { return }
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
            if canHover, session.shadowSelection != nil {
                session.shadowSelection = nil
                clearHover()
                return
            }
            if penOutline != nil { showPathHover(nil) }
            clearPenSnapping(reset: true)
            finishText(commit: false)
            finishPrecision(cancel: true)
            if pathEdit?.scissors == true {
                performPathAction(.scissors)
                return
            }
            if pathEdit?.marquee != nil {
                finishPathMarquee(cancel: true)
                return
            }
            if pathEdit?.drag != nil {
                finishPathDrag(commit: false)
                return
            }
            if pathEdit != nil {
                finishPathEditing(commit: false)
                return
            }
            if pen != nil {
                finishGesture(cancelPen: true)
            } else if start != nil {
                if layerMove != nil { finishLayerMove(cancel: true) } else { session.cancelGesture() }
                if let drag = resizing, drag.selection != nil {
                    session.selectionFrames.live = (session.page, session.selection, drag.box)
                }
                start = nil; creation = nil; resizing = nil
                finishCreation(tool: creationTool); creationTool = nil
            }
            clearContainerDrag()
            guides = []; needsDisplay = true; return
        }
        if pen != nil {
            switch event.keyCode {
            case 36, 76:
                finishGesture()
                return
            case 51, 117:
                if pen?.anchors.isEmpty == false { stepPen(forward: false) }
                return
            default: break
            }
        }
        if handlePathKey(event) { return }
        if (event.keyCode == 36 || event.keyCode == 76), pathEdit == nil,
           let selected = session.selected, selected.kind == .text {
            session.finishInput?()
            beginText(selected.id)
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76), pathEdit == nil,
           editSelectedPaths(includingGroups: event.modifierFlags.contains(.command)) { return }
        if nudge(with: event) { return }
        if precision != nil { session.finishInput?() }
        if event.keyCode == 51 || event.keyCode == 117 { session.deleteSelection(); return }
        if event.charactersIgnoringModifiers == "s", event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            session.finishInput?()
            session.tool = .slice
            return
        }
        let tools: [String: EditorTool] = ["v": .select, "f": .frame, "r": .rectangle, "o": .ellipse, "p": .pen, "t": .text]
        if let tool = tools[event.charactersIgnoringModifiers ?? ""] {
            if session.tool == .pen || pen != nil || pathEdit != nil { session.finishInput?() }
            session.tool = tool
        } else { super.keyDown(with: event) }
    }

    private func placePenPoint(at point: CGPoint, event: NSEvent) {
        defer { showPathHover(nil) }
        if let pen {
            let target = penTarget(at: point, flags: event.modifierFlags, doubleClick: event.clickCount > 1)
            clearPenSnapping()
            if target.closes {
                updatePenNode(closingWith: target.anchor)
                finishGesture()
            } else {
                if pen.anchors.isEmpty, !session.create(pen.seed) { return }
                self.pen?.append(target.anchor, at: point)
                updatePenHistory()
                updatePenNode()
            }
            return
        }
        let anchor = snappedPenPoint(point, from: nil, flags: event.modifierFlags)
        session.finishInput?()
        window?.makeFirstResponder(self)
        do {
            let style = NodeStyle(fill: nil, stroke: RGBAColor(red: 0.27, green: 0.48, blue: 0.95), strokeWidth: 2)
            let node = try PathEditing.makeNode(name: session.tool.title, points: [anchor], style: style)
            let previousSelection = session.selection
            session.beginGesture()
            guard session.create(node) else { session.cancelGesture(); return }
            creation = node.id
            creationTool = .pen
            pen = CanvasPen(seed: node, previousSelection: previousSelection)
            pen?.append(.init(point: anchor), at: point)
            updatePenHistory()
            needsDisplay = true
        } catch {
            session.message = "无法创建路径"
        }
    }

    private func updatePenHistory() {
        updatePenCursor()
        guard let pen else { return }
        session.penHistory = .init(canUndo: !pen.anchors.isEmpty, canRedo: !pen.undone.isEmpty) { [weak self] in
            self?.stepPen(forward: $0)
        }
    }

    private func stepPen(forward: Bool) {
        guard let draft = pen else { return }
        if forward, draft.anchors.isEmpty, !session.create(draft.seed) { return }
        clearPenSnapping()
        pen?.step(forward: forward)
        if pen?.anchors.isEmpty == true {
            session.document.removeNode(id: draft.seed.id)
            session.selection = draft.previousSelection
            needsDisplay = true
        } else {
            updatePenNode()
        }
        updatePenHistory()
    }

    private func updatePenNode(closingWith seam: CanvasPen.Anchor? = nil) {
        guard let id = creation, let pen else { return }
        needsDisplay = true
        // The first point's handles live on the overlay until a segment exists.
        if pen.anchors.count == 1, pen.press != nil, pen.anchors[0].point == pen.seed.frame.origin { return }
        guard let geometry = try? pen.geometry(closingWith: seam) else { return }
        session.updateOnPage(id) { $0.frame = geometry.frame; $0.path = geometry.path }
    }

    override func keyUp(with event: NSEvent) {
        if releaseNudge(event.keyCode) { return }
        super.keyUp(with: event)
    }
    override func resignFirstResponder() -> Bool {
        cancelZoomTool()
        if let edit = session.opacityEdit, edit.digit != nil { session.endOpacity(edit.token) }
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
        if dx != 0 || dy != 0 || !event.phase.isEmpty || !event.momentumPhase.isEmpty {
            overview?.deferThumbnailForPan(phase: event.phase, momentum: event.momentumPhase)
        }
        guard dx != 0 || dy != 0 else { return }
        prepareForNavigation()
        session.pan = CGPoint(x: session.pan.x + dx, y: session.pan.y + dy)
    }
    override func magnify(with event: NSEvent) {
        updateMagnification(event.magnification, at: convert(event.locationInWindow, from: nil), phase: event.phase)
    }
    func zoom(to value: CGFloat, anchor: CGPoint) {
        guard value.isFinite, anchor.x.isFinite, anchor.y.isFinite else { return }
        prepareForNavigation()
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
        view.requestFormat = { [weak self, weak view] action in
            guard let self, let view, self.editor === view, self.textID == id, self.session.editable(id),
                  let layer = self.session.node(id) else { return }
            view.format(action, relativeTo: layer)
        }
        session.formatSelection = view.requestFormat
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

    func textViewDidChangeSelection(_ notification: Notification) {
        guard let view = notification.object as? InlineTextView, view === editor else { return }
        session.textSelectionFormat = view.selectionFormat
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
        session.textSelectionFormat = (editor as? InlineTextView)?.selectionFormat
        let runs = TextLayout.runs(in: editor.attributedString(), relativeTo: node, composing: editor.markedRange())
        if node.text == editor.string && runs == node.textRuns { textPreview = nil }
        else {
            preview.text = editor.string
            preview.textRuns = runs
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
        session.formatSelection = nil
        session.textSelectionFormat = nil
        if commit, session.editable(id), let node = session.node(id) {
            let runs = TextLayout.runs(in: editor.attributedString(), relativeTo: node, composing: editor.markedRange())
            if node.text != editor.string || node.textRuns != runs {
                session.updateOnPage(id) {
                    $0.text = editor.string
                    $0.textRuns = runs
                    FontWeights.fit(&$0)
                }
            }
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
