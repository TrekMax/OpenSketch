import AppKit
import Observation
import OpenSketchCore

enum VectorPixelSnap: String, CaseIterable {
    case off, full, half, quarter
}

struct PathOffsetState: Equatable {
    var distance: CGFloat = 8
    var duplicate = false
    var invalid = false
    var canApply: Bool { distance != 0 && !invalid }
}

struct HandleMetrics: Equatable {
    let vector: CGVector
    var length: CGFloat { hypot(vector.dx, vector.dy) }
    var angle: CGFloat { atan2(vector.dy, vector.dx) * 180 / .pi }
}

struct PathInspectorState: Equatable {
    var handle: HandleMetrics?
    var canMaximizeRadius = false
    var maximumRadius = false
    let pathCount: Int
    let pointCount: Int
    let type: PathPointType?
    let canContinue: Bool
    var selectionOnly: Bool = false
    var scissors = false
    var canJoin = false
    var canBreak = false
    var canRound = false
    var radius: CGFloat?
    var pointBounds: CGRect?

    /// Layer menu commands must never fall through to layer geometry
    /// while the user is selecting points.
    func canArrange(_ command: LayerCommand) -> Bool? {
        switch command {
        case .align: !scissors && pointBounds != nil && pointCount >= 2
        case .distribute: !scissors && pointBounds != nil && pointCount >= 3
        default: nil
        }
    }
}

@MainActor @Observable final class EditorSession {
    var document: DesignDocument
    @ObservationIgnored var editValidation: DocumentCodec.EditValidation?
    var history: DocumentHistory
    var opacityEdit: LayerOpacityEdit?
    var pageID: UUID {
        willSet {
            if newValue != pageID {
                if imageCrop != nil { imageCrop = nil }
                if let photoGesture { editPhoto(photoGesture, tracking: false) }
                prototypeMode = .off
                finishStyleDrag(cancel: true)
                finishGradientEdit(cancel: true)
                shadowSelection = nil
                gradientSelection = nil
                finishArrangementInput()
                duplicateStep = nil
                finishPathOffset?(false)
                sidebarLayerDrag = nil
                finishInspectorInput()
                discardEffectDrafts()
            }
        }
        didSet { if oldValue != pageID { selectedPageIDs = [pageID] } }
    }
    private(set) var selectedPageIDs: Set<UUID>
    @ObservationIgnored var duplicateStep: DuplicateStep?
    @ObservationIgnored var arrangementCache: (page: DesignPage, selection: Set<UUID>, layout: SmartLayout?)?
    @ObservationIgnored var gridCache: (page: DesignPage, ids: Set<UUID>, grid: LayerGrid?)?
    @ObservationIgnored var gridCopies = Set<UUID>()
    @ObservationIgnored var gridSelectionChanges: [(before: Set<UUID>, after: Set<UUID>)] = []
    var shadowSelection: ShadowSelection? {
        didSet { if shadowSelection != oldValue { invalidateArrangement?() } }
    }
    var gradientSelection: GradientSelection?
    @ObservationIgnored var styleDrag: StyleDrag?
    @ObservationIgnored var gradientEdit: GradientEdit?
    @ObservationIgnored var paintMemory = InspectorPaintMemory()
    @ObservationIgnored var reorderEdit: ReorderEdit?
    var gridEdit: GridEdit?
    @ObservationIgnored var spacingEdit: SpacingEdit?
    @ObservationIgnored var invalidateArrangement: (() -> Void)?
    @ObservationIgnored var tidySnapshot: (page: DesignPage, rects: [CGRect])?
    var selection: Set<UUID> = [] {
        willSet {
            if newValue != selection {
                if imageCrop != nil { imageCrop = nil }
                if let photoGesture { editPhoto(photoGesture, tracking: false) }
                if prototypeMode.isCreating { prototypeMode = .review }
                finishStyleDrag(cancel: true)
                finishGradientEdit(cancel: true)
                shadowSelection = nil
                gradientSelection = nil
                finishArrangementInput(cancel: true)
                gridCache = nil
                arrangementCache = nil
                duplicateStep = nil
                finishPathOffset?(false)
                finishInspectorInput()
                inspectorAspectLocked = false
                inspectorFormulaInvalid = false
                selectionFrames = SelectionFrames()
            }
        }
    }
    var textSelectionFormat: TextSelectionFormat?
    @ObservationIgnored var formatSelection: ((TextFormatAction) -> Void)?
    var imageCrop: CanvasImageCrop? {
        didSet { if oldValue != nil || imageCrop != nil { invalidateArrangement?() } }
    }
    @ObservationIgnored var photoCenter: (() -> CGPoint)?
    @ObservationIgnored var focusPhotoCanvas: (() -> Void)?
    @ObservationIgnored var photoGesture: UUID?
    var exportOptions = ExportOptions()
    var sketchReport = ""
    var svgImportDiagnostics: [SVGImportDiagnostic] = []
    var svgImportPluginDiagnostics: [PluginDiagnostic] = []
    var exportDiagnostics: [PluginDiagnostic] = []
    var prototypeMode = PrototypeMode.off
    var tool: EditorTool = .select {
        didSet {
            if oldValue != tool {
                if imageCrop != nil { imageCrop = nil }
                if let photoGesture { editPhoto(photoGesture, tracking: false) }
                prototypeMode = .off
                if shadowSelection != nil {
                    finishStyleDrag(cancel: true)
                    shadowSelection = nil
                }
                finishArrangementInput()
                finishPathOffset?(false)
                pathHint = tool == .pen ? .drawing : nil
            }
        }
    }
    var zoom: CGFloat = 1
    // Only the AppKit canvas and its map consume the origin. Avoid a
    // representable update and layout pass for every momentum event.
    @ObservationIgnored var pan = CGPoint(x: 60, y: 60) {
        didSet { if oldValue != pan { panChanged?() } }
    }
    @ObservationIgnored var panChanged: (() -> Void)?
    var grid = true
    var showsRulers = false
    var guidesLocked = false
    var showsLayouts = true
    @ObservationIgnored var visiblePageRect: (() -> CGRect)?
    var snapping = true
    private enum PathHint: String {
        case offset = "虚线为原路径 · Return 应用偏移 · Esc 取消"
        case handle = "Shift 锁定方向 · ⌘ 单侧调整 · Option 镜像 · Option + 方向键微调"
        case drawing = "单击线段插点 · Option 另起路径 · 拖出曲线 · ⌘ 落点转折 · Shift 每 45° 吸附 · 点击起点闭合 · Delete 撤回 · Return 完成 · Esc 取消"
        case continuous = "单击任意路径插点 · Shift 点击节点多选 · Option 另起路径 · X 只选点 · V 切换选择工具"
        case editing = "单击线段加点 · X 只选点 · Shift 框选增减 · 1–4 节点类型 · ⌘ 拖动线段或手柄 · Return 完成"
        case scissors = "单击移除线段 · Esc 或 Return 退出剪刀"
        case selection = "只选点 · 拖动框选 · Shift 框选增减 · 1–4 节点类型 · X 退出只选点"
        case continuation = "单击空白处从端点续画 · 拖出曲线 · X 只选点 · Return 完成"
    }
    private var pathHint: PathHint?
    private var activePathHint: PathHint? {
        if pathOffset != nil { return .offset }
        guard pathHint == .editing, let state = pathInspector else { return pathHint }
        if state.scissors { return .scissors }
        if state.handle != nil { return .handle }
        if state.selectionOnly { return .selection }
        if state.canContinue { return .continuation }
        return tool == .pen ? .continuous : .editing
    }
    func showPathEditingHint() { pathHint = .editing }
    func hidePathEditingHint() {
        if pathHint == .editing { pathHint = tool == .pen ? .drawing : nil }
    }
    var compactPathHint: String? {
        switch activePathHint {
        case .offset: L10n.text(PathHint.offset.rawValue)
        case .handle: L10n.text("Shift 锁定方向 · ⌘ 单侧调整")
        case .drawing: L10n.text("单击加点 · 拖出曲线 · 点击起点闭合 · Return 完成")
        case .continuous: L10n.text("单击插点 · Shift 多选节点 · V 选择")
        case .editing: L10n.text("单击线段加点 · X 只选点 · 1–4 节点类型 · Return 完成")
        case .scissors: L10n.text(PathHint.scissors.rawValue)
        case .selection: L10n.text("Shift 框选增减 · X 退出只选点")
        case .continuation: L10n.text("单击空白处续画 · X 只选点")
        case nil: nil
        }
    }
    private var status = LocalizedMessage.key("拖动画布创建图形 · V 选择 / F 画板 / R 矩形 / O 椭圆 / P 钢笔 / T 文字")
    var inspectorFormulaInvalid = false
    var message: String {
        get {
            if inspectorFormulaInvalid { return L10n.text("算式无效，已保留原值") }
            if let focus = shadowSelection, shadowHandlesActive(nodeID: focus.nodeID, paint: .shadow(focus.slot)) {
                return L10n.text("拖动圆点调整偏移，拖动菱形调整模糊，Shift 限定方向，Esc 取消")
            }
            return activePathHint.map { L10n.text($0.rawValue) } ?? status.text()
        }
        set { setMessage(.key(newValue)) }
    }
    func setMessage(_ message: LocalizedMessage) {
        inspectorFormulaInvalid = false
        pathHint = nil
        status = message
    }
    var url: URL?
    // Only used to locate a live import. Never persisted in the document.
    var importedSourceURL: URL?
    var gestureStart: DesignDocument? {
        didSet { drag = nil }
    }
    @ObservationIgnored private var drag: Drag?
    private struct Drag {
        let selection: Set<UUID>
        let index: Int
        let movement: CanvasEditing.Movement
        let page: DesignPage
        var target: ((CGPoint) -> UUID?)?
    }
    @ObservationIgnored private var canvasFinishInput: (() -> Void)?
    @ObservationIgnored var finishInspectorText: (() -> Void)?
    @ObservationIgnored var selectionFrames = SelectionFrames()
    var inspectorEdit: InspectorNumberEdit?
    var nudgePreferences = NudgePreferences.shared
    var inspectorAnchor: InspectorAnchor = .topLeft {
        // Commit the active field with its original coordinate reference.
        willSet { finishInspectorInput() }
    }
    var inspectorAspectLocked = false
    let layerBrowser = LayerBrowser()
    var sidebarRename: SidebarRenameEdit?
    var sidebarLayerDrag: SidebarLayerDrag?
    // Hover is transient. Deliver it directly instead of invalidating the document UI.
    @ObservationIgnored var previewSidebarLayer: ((UUID?) -> Void)?
    @ObservationIgnored var sidebarRenameText: (() -> String?)?
    /// Canvas keeps ownership of its callback; callers finish all input owners.
    var finishInput: (() -> Void)? {
        get {
            { [weak self] in
                if self?.imageCrop != nil { self?.imageCrop = nil }
                if let id = self?.photoGesture { self?.editPhoto(id, tracking: false) }
                self?.sidebarLayerDrag = nil
                self?.finishSidebarRename()
                self?.finishInspectorInput()
                self?.canvasFinishInput?()
                self?.finishStyleDrag()
                self?.finishGradientEdit()
                self?.finishArrangementInput()
            }
        }
        set { canvasFinishInput = newValue }
    }
    var canUndoPendingNudge: (() -> Bool)?
    var needsInitialFit = false
    var fitCanvas: (() -> Void)?
    @ObservationIgnored var zoomToSelection: (() -> Void)?
    @ObservationIgnored var centerSelection: (() -> Void)?
    @ObservationIgnored var zoomToFrame: (() -> Void)?
    enum ZoomTarget { case selection, frame }
    @ObservationIgnored var zoomTargetAvailable: ((ZoomTarget) -> Bool)?
    var canZoomToSelection: Bool { zoomTargetAvailable?(.selection) == true }
    var canZoomToFrame: Bool { zoomTargetAvailable?(.frame) == true }
    var zoomCanvas: ((CGFloat) -> Void)?
    var setCanvasZoom: ((CGFloat) -> Void)?
    @ObservationIgnored var trackCanvasZoom: ((CGFloat) -> Void)?
    @ObservationIgnored var endCanvasZoom: (() -> Void)?
    @ObservationIgnored var activateZoomTool: (() -> Void)?
    var pathEditingRequest: UUID?
    var pathInspector: PathInspectorState?
    var pathOffset: PathOffsetState?
    @ObservationIgnored var updatePathOffset: ((CGFloat) -> Void)?
    @ObservationIgnored var finishPathOffset: ((Bool) -> Void)?
    @ObservationIgnored var toggleMaximumRadius: (() -> Void)?
    @ObservationIgnored var setHandleMetrics: ((CGFloat?, CGFloat?) -> Void)?
    var vectorPixelSnap: VectorPixelSnap = .off
    @ObservationIgnored var focusPathCanvas: (() -> Void)?
    @ObservationIgnored var setPathCoordinate: ((LayerAxis, CGFloat) -> Void)?
    @ObservationIgnored var arrangePathPoints: ((LayerCommand) -> Void)?
    @ObservationIgnored var setPathPointType: ((PathPointType) -> Void)?
    @ObservationIgnored var performPathAction: ((PathToolAction) -> Void)?
    @ObservationIgnored var setPointRadius: ((CGFloat) -> Void)?
    @ObservationIgnored var trackPointRadius: ((Bool) -> Void)?
    @ObservationIgnored var continuePath: (() -> Void)?
    @ObservationIgnored var togglePathSelection: (() -> Void)?
    var canEditSelectedPaths: Bool {
        !selection.isEmpty && selection.allSatisfy { node($0)?.kind == .path && editable($0) }
    }

    func editSelectedPaths() {
        guard canEditSelectedPaths else { return }
        finishInput?()
        guard canEditSelectedPaths else { return }
        // The canvas uses this ID as its entry point and retains the whole selection.
        pathEditingRequest = selection.first
    }
    var clipEditingTarget: UUID?
    var clipEditingPath: UUID?
    var maskEditingTarget: UUID?
    var maskEditingGroup: UUID?
    var effectDraftHistory: DocumentHistory?
    var effectDraftOriginal: DesignDocument?
    var clipEditingOriginal: NodeClip?
    var maskEditingOriginal: NodeMask?
    var togglePathClosed: ((UUID) -> Void)?
    var reversePath: ((UUID) -> Void)?
    var pluginAuditEvents: [PluginAuditEvent] = []
    init(document: DesignDocument? = nil) {
        let document = document ?? DesignDocument(name: L10n.text("未命名"), pages: [DesignPage(name: L10n.format("页面 %d", 1))])
        self.document = document; history = DocumentHistory(document: document); pageID = document.pages[0].id
        selectedPageIDs = [document.pages[0].id]
    }
    var page: DesignPage { document.pages.first { $0.id == pageID } ?? document.pages[0] }
    var isDirty: Bool { history.isDirty(publishedDocument) }
    struct PenHistory {
        let canUndo: Bool
        let canRedo: Bool
        let step: (_ forward: Bool) -> Void
    }
    var penHistory: PenHistory?
    var canUndo: Bool {
        let arranging = spacingDragActive || gridDragActive || reorderDragActive || styleDrag != nil
        return penHistory?.canUndo == true || history.canUndo || ((arranging || opacityEdit != nil) && gestureStart != document)
            || canUndoInspectorEdit || (canUndoPendingNudge?() ?? false)
    }
    var canRedo: Bool { penHistory?.canRedo ?? history.canRedo }
    // Selection, menu validation and inspector fields share one page index.
    // Value snapshots keep this cache valid through undo, drag and page changes.
    @ObservationIgnored private var indexedPage: DesignPage?
    @ObservationIgnored private var entries: [UUID: (node: DesignNode, parent: UUID?)] = [:]
    func node(_ id: UUID) -> DesignNode? {
        let current = page
        if indexedPage != current {
            entries.removeAll(keepingCapacity: true)
            func visit(_ nodes: [DesignNode], parent: UUID?) {
                for node in nodes {
                    entries[node.id] = (node, parent)
                    if !node.children.isEmpty { visit(node.children, parent: node.id) }
                }
            }
            visit(current.nodes, parent: nil)
            indexedPage = current
        }
        return entries[id]?.node
    }
    func ancestors(of id: UUID) -> [DesignNode] {
        guard node(id) != nil else { return [] }
        var result: [DesignNode] = []
        var current = id
        while let parent = entries[current]?.parent, let entry = entries[parent], result.count < DocumentCodec.maximumDepth {
            result.append(entry.node)
            current = parent
        }
        return result
    }
    var selected: DesignNode? { selection.count == 1 ? selection.first.flatMap { node($0) } : nil }
    func editable(_ id: UUID) -> Bool {
        guard let item = node(id), !item.isLocked, item.isVisible else { return false }
        return ancestors(of: id).allSatisfy { !$0.isLocked && $0.isVisible }
    }
    var roots: [UUID] {
        if selection.count == 1, let id = selection.first { return editable(id) ? [id] : [] }
        guard !selection.isEmpty else { return [] }
        return SceneGeometry.traversal(in: page).map(\.id).filter { id in
            selection.contains(id) && editable(id) && !ancestors(of: id).contains { selection.contains($0.id) }
        }
    }
    func change(_ body: (inout DesignDocument) -> Void) {
        finishInput?()
        let before = document
        var candidate = before
        body(&candidate)
        do {
            guard candidate != before else { return }
            candidate = try StackLayoutEngine.reconciling(candidate, from: before, validation: &editValidation)
            history.begin(document: before); document = candidate; history.commit(document: document)
            reconcileEffectDrafts()
        } catch { setMessage(.format("文档数据无效：%@", [.error(error)])) }
    }
    func update(_ id: UUID, _ body: (inout DesignNode) -> Void) {
        guard editable(id), let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
        change { document in
            document.updateNode(id: id, onPageAt: index) { node in
                let size = node.frame.size
                let previous = node
                body(&node)
                if node.text != previous.text || node.textRuns != previous.textRuns || node.fontName != previous.fontName ||
                    node.fontWeight != previous.fontWeight || node.fontSize != previous.fontSize ||
                    node.lineHeight != previous.lineHeight || node.characterSpacing != previous.characterSpacing ||
                    node.paragraphSpacing != previous.paragraphSpacing {
                    FontWeights.fit(&node)
                }
                if node.frame.size != size { node.syncSVGScale() }
            }
        }
    }
    @discardableResult
    func applyPluginPlan(_ plan: PluginOperationPlan, plugin: PluginManifest, approved: Bool) -> Bool {
        finishInput?()
        do {
            let result = try PluginOperationExecutor.execute(plan, on: publishedDocument, plugin: plugin, approved: approved)
            history.begin(document: document)
            document = retainingEffectDrafts(in: result.document)
            _ = history.commit(document: document)
            pluginAuditEvents.append(contentsOf: zip(result.auditEvents, plan.operations).map { event, operation in
                var event = event; event.planID = plan.id; event.parameters = operation.parameters; event.outcome = "committed"; return event
            })
            reconcilePage()
            return true
        } catch {
            pluginAuditEvents.append(contentsOf: plan.operations.map {
                var event = PluginAuditEvent(pluginID: plugin.id, operation: $0.kind, approved: false)
                event.planID = plan.id; event.parameters = $0.parameters; event.outcome = "rejectedOrRolledBack"
                return event
            })
            setMessage(.format("插件操作失败：%@", [.error(error)]))
            return false
        }
    }
    func applyStackLayout(_ id: UUID) {
        guard document.node(id: id)?.stackLayout != nil else { return }
        finishInput?(); history.begin(document: document)
        do {
            document = try StackLayoutEngine.applying(document, pageID: pageID)
            _ = history.commit(document: document)
        } catch { _ = history.cancel(); message = "自动布局失败" }
    }
    func updateOnPage(_ id: UUID, _ change: (inout DesignNode) -> Void) {
        guard let index = document.pages.firstIndex(where: { $0.id == pageID }) else { return }
        document.updateNode(id: id, onPageAt: index, change)
    }
    func beginGesture() { gestureStart = document; history.begin(document: document) }
    func commitGesture(transformedRoots: Set<UUID> = []) {
        if let before = gestureStart, before != document {
            reconcileSVGContainerResizes(from: before)
            do {
                document = try StackLayoutEngine.reconciling(document, from: before, validation: &editValidation,
                                                            transformedRoots: transformedRoots)
            } catch { document = before }
        }
        history.commit(document: document); gestureStart = nil
    }

    private func reconcileSVGContainerResizes(from before: DesignDocument) {
        let ids = document.pages.filter { page in !before.pages.contains(page) }.flatMap { SceneGeometry.traversal(in: $0) }.filter(\.isSVGContainer).map(\.id)
        for id in ids {
            guard before.node(id: id)?.frame.size != document.node(id: id)?.frame.size else { continue }
            document.updateNode(id: id) { $0.syncSVGScale() }
        }
    }
    func cancelGesture() { if let old = history.cancel() { document = old }; gestureStart = nil }
    private func prepareDrag() throws -> Drag {
        guard let start = gestureStart, let index = start.pages.firstIndex(where: { $0.id == pageID }) else {
            throw LayerEditError.invalidSelection
        }
        if let drag, drag.index == index, drag.selection == selection { return drag }
        let movement = try CanvasEditing.Movement(in: start.pages[index], selection: selection)
        let prepared = Drag(selection: selection, index: index, movement: movement, page: start.pages[index])
        drag = prepared
        return prepared
    }

    // The document history and gestureStart keep the true mouse-down
    // document. Only the movement snapshot contains provisional copies.
    func startCopyDrag(of sources: Set<UUID>) -> DuplicateStep? {
        guard let initial = gestureStart, let index = initial.pages.firstIndex(where: { $0.id == pageID }),
              let copies = LayerCopies(in: initial.pages[index], selection: sources, session: self),
              let movement = try? CanvasEditing.Movement(in: copies.page, selection: copies.ids) else { return nil }
        var preview = initial
        preview.pages[index] = copies.page
        document = preview
        selection = copies.ids
        drag = Drag(selection: selection, index: index, movement: movement, page: copies.page)
        return copies.step
    }

    func dragDistances(at delta: CGSize) -> [SnapGuide] {
        (try? prepareDrag().movement.distances(at: delta)) ?? []
    }

    func snapDrag(_ delta: CGSize, tolerance: CGFloat, lockedAxis: LayerAxis? = nil) -> MovementSnap {
        (try? prepareDrag().movement.snap(delta, tolerance: tolerance, lockedAxis: lockedAxis,
                                         includeGuides: showsRulers, includeLayouts: showsLayouts))
            ?? MovementSnap(translation: delta, guides: [])
    }

    func dragTarget(at point: CGPoint) -> UUID? {
        guard let prepared = try? prepareDrag() else { return nil }
        if let target = prepared.target { return target(point) }
        let target = ContainerEditing.dropTargets(in: prepared.page, selection: selection)
        drag?.target = target
        return target(point)
    }

    @discardableResult func moveSelection(by delta: CGSize) -> Bool {
        guard var start = gestureStart else { return false }
        do {
            let prepared = try prepareDrag()
            start.pages[prepared.index] = try prepared.movement.translated(by: delta)
            document = start
            return true
        } catch {
            switch error as? LayerEditError {
            case .invalidGeometry: message = "无法移动图层：位移或图层坐标无效或超出范围"
            case .lockedOrHidden: message = "无法移动图层：所选图层或其祖先已锁定或隐藏"
            default: message = "无法移动图层：选择无效，请重新选择图层"
            }
            return false
        }
    }
    func undo() {
        if let penHistory, penHistory.canUndo { penHistory.step(false); return }
        finishInput?()
        if !effectDraftIDs.isEmpty { discardEffectDrafts(); reconcilePage(); return }
        if let d = history.undo(current: document) {
            let old = page
            duplicateStep = nil
            document = d
            restoreGridSelection(from: old, redo: false)
        }
        reconcilePage()
    }
    func redo() {
        if let penHistory {
            if penHistory.canRedo { penHistory.step(true) }
            return
        }
        finishInput?()
        discardEffectDrafts()
        if let d = history.redo(current: document) {
            let old = page
            duplicateStep = nil
            document = d
            restoreGridSelection(from: old, redo: true)
        }
        reconcilePage()
    }
    func reconcilePage() {
        reconcileEffectDrafts()
        var selected = selectedPageIDs.intersection(document.pages.map(\.id))
        if !document.pages.contains(where: { $0.id == pageID }) {
            pageID = document.pages.first { selected.contains($0.id) }?.id ?? document.pages[0].id
        }
        selected.insert(pageID)
        selectedPageIDs = selected
        let active = Set(SceneGeometry.traversal(in: page).map(\.id))
        selection.formIntersection(active)
    }
    @discardableResult func create(_ node: DesignNode) -> Bool {
        reconcilePage()
        do { try document.insertNode(node, into: pageID); selection = [node.id]; return true }
        catch { setMessage(.format("无法创建图层：%@", [.error(error)])); return false }
    }
    func deleteSelection() { finishInput?(); let ids = roots; change { d in for id in ids { d.removeNode(id: id) } }; selection = [] }
    func detachedSelection() -> [DesignNode] {
        roots.compactMap { id in
            guard var node = document.node(id: id), let world = SceneGeometry.worldTransform(id: id, in: page) else { return nil }
            if node.affineTransform != nil || abs(hypot(world.a, world.b) - 1) > 1e-9 || abs(hypot(world.c, world.d) - 1) > 1e-9 || abs(world.a * world.c + world.b * world.d) > 1e-9 || world.a * world.d - world.b * world.c < 0 {
                return SceneGeometry.settingLocalTransform(world, on: node)
            }
            let center = CGPoint(x: node.frame.width/2, y: node.frame.height/2).applying(world)
            node.frame.origin = CGPoint(x: center.x-node.frame.width/2, y: center.y-node.frame.height/2)
            node.rotation = atan2(world.b, world.a) * 180 / .pi
            return node
        }
    }
    func duplicate() {
        finishInput?()
        guard canChangeEffectStructure(selection) else { return }
        if let root = selection.first.flatMap({ effectDraftRoot(of: $0) }) {
            let copies = roots.compactMap { document.node(id: $0)?.cloned() }
            change { document in
                for var node in copies {
                    node.frame.origin.x += 20; node.frame.origin.y += 20
                    try? document.insertNode(node, into: pageID, parentID: root)
                }
            }
            selection = Set(copies.map(\.id))
        } else {
            let delta = duplicateStep?.displacement(in: self) ?? CGSize(width: 20, height: 20)
            repeatDuplicate(by: delta)
        }
    }
    func insert(_ nodes: [DesignNode], preservingBindings: Bool = true) {
        finishInput?(); reconcilePage(); var candidate = document
        do {
            for var node in document.resolvingColorVariables(in: nodes, preservingBindings: preservingBindings) {
                node.frame.origin.x += 20; node.frame.origin.y += 20
                try candidate.insertNode(node, into: pageID)
            }
            _ = try DocumentCodec.encode(candidate)
            change { $0 = candidate }; selection = Set(nodes.map(\.id))
        } catch { setMessage(.format("无法插入图层：%@", [.error(error)])) }
    }
    // Two windows can contain separate copies of the same native file, down
    // to document, color and style UUIDs. Only this session owns the bindings.
    @ObservationIgnored private(set) var clipboardScope = UUID()
    private struct LinkedLayers: Codable {
        var scope: UUID
        var nodes: [DesignNode]
        // Stored boolean operands can reuse live IDs. Index references in
        // traversal order so each pasted override remains independent.
        var synchronizedLayers: Set<Int>?
        var synchronizedText: Set<Int>?
    }
    static let layerPasteboardType = NSPasteboard.PasteboardType("org.opensketch.nodes")
    private static func writeLayers(_ data: Data) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setData(data, forType: EditorSession.layerPasteboardType)
    }
    @discardableResult func copy(write: @MainActor (Data) -> Bool = EditorSession.writeLayers) -> Bool {
        guard !selection.isEmpty, selection.allSatisfy({ editable($0) && effectDraftRoot(of: $0) == nil }) else { return false }
        let nodes = detachedSelection()
        guard !nodes.isEmpty, nodes.count == roots.count else { return false }
        let data: Data?
        if document.colorVariables.isEmpty && document.numberVariables.isEmpty && document.sharedStyles.isEmpty && document.textStyles.isEmpty {
            data = try? JSONEncoder().encode(nodes)
        } else {
            let clean = synchronizedLayerIndices(in: nodes)
            let payload = LinkedLayers(scope: clipboardScope, nodes: nodes, synchronizedLayers: clean.layers,
                                       synchronizedText: clean.text)
            data = try? JSONEncoder().encode(payload)
        }
        guard let data, data.count <= DocumentCodec.maximumInputBytes else { return false }
        return write(data)
    }

    func cutSelection(write: @MainActor (Data) -> Bool = EditorSession.writeLayers) {
        finishInput?()
        if copy(write: write) { deleteSelection() }
    }
    func paste() {
        guard let data = NSPasteboard.general.data(forType: Self.layerPasteboardType) else { return }
        pasteLayers(data)
    }
    func pasteLayers(_ data: Data) {
        guard (try? DocumentCodec.checkJSONEnvelope(data, maximumBytes: DocumentCodec.maximumInputBytes)) != nil else { return }
        let decoder = JSONDecoder()
        let linked = try? decoder.decode(LinkedLayers.self, from: data)
        guard let nodes = linked?.nodes ?? (try? decoder.decode([DesignNode].self, from: data)),
              !nodes.isEmpty else { return }
        let probe = DesignDocument(pages: [DesignPage(nodes: nodes)])
        guard (try? DocumentCodec.encodeRenderSnapshot(probe)) != nil else { message = "剪贴板内容无效"; return }
        let local = linked?.scope == clipboardScope
        let resolved = resolvingLayerStyles(in: probe, local: local, synchronized: linked?.synchronizedLayers,
                                            synchronizedText: linked?.synchronizedText)
        insert(resolved.map { $0.cloned() }, preservingBindings: local)
    }
    func selectPage(_ id: UUID, extending: Bool = false) {
        guard document.pages.contains(where: { $0.id == id }) else { return }
        finishInput?()
        var selected = extending ? selectedPageIDs.intersection(document.pages.map(\.id)) : [id]
        if extending {
            if selected.contains(id) {
                if selected.count > 1 { selected.remove(id) }
            } else { selected.insert(id) }
        }
        let active = selected.contains(id) ? id
            : (selected.contains(pageID) ? pageID : document.pages.first { selected.contains($0.id) }?.id ?? id)
        if active != pageID { pageID = active; selection = [] }
        selectedPageIDs = selected
    }
    func setZoom(_ value: CGFloat) {
        guard value.isFinite else { return }
        finishInput?()
        let value = CanvasZoomRange.clamp(value)
        if let setCanvasZoom { setCanvasZoom(value) }
        else { zoom = value }
    }
    func addPage() { finishInput?(); let p = DesignPage(name: L10n.format("页面 %d", document.pages.count + 1)); change { $0.pages.append(p) }; pageID = p.id; selection = [] }
    func replace(_ d: DesignDocument, url: URL? = nil) {
        finishInput?()
        discardEffectDrafts()
        gridCopies = []
        gridSelectionChanges = []
        gridCache = nil
        paintMemory = InspectorPaintMemory()
        clipboardScope = UUID()
        shadowSelection = nil
        gradientSelection = nil
        editValidation = nil; sketchReport = ""; svgImportDiagnostics = []; svgImportPluginDiagnostics = []; exportDiagnostics = []; document = d; history = DocumentHistory(document: d); pageID = d.pages[0].id; selectedPageIDs = [pageID]; selection = []; self.url = url; importedSourceURL = nil; pan = CGPoint(x: 60, y: 60); zoom = 1 }
    static func exampleDocument() throws -> DesignDocument {
        guard let url = L10n.resourceBundle.url(forResource: "AppIcon", withExtension: "svg") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let source = try SVGImporter.document(data: Data(contentsOf: url), name: "OpenSketch")
        let artwork = source.pages[0]
        var icon = DesignNode(name: "OpenSketch", kind: .group,
                              frame: CGRect(x: 152, y: 12, width: 256, height: 256), children: artwork.nodes)
        icon.isSVGContainer = true
        icon.svgContainerBaseSize = artwork.size
        icon.syncSVGScale()

        let title = DesignNode(name: L10n.text("问候"), kind: .text,
                               frame: CGRect(x: 32, y: 272, width: 496, height: 52),
                               text: L10n.text("你好，OpenSketch ✨"), fontSize: 36, textAlignment: .center)
        let subtitle = DesignNode(name: L10n.text("说明"), kind: .text,
                                  frame: CGRect(x: 32, y: 334, width: 496, height: 44),
                                  text: L10n.text("选择图层，调整颜色与形状。"), fontSize: 22, textAlignment: .center)
        let frame = DesignNode(name: L10n.text("初次设计"), kind: .frame,
                               frame: CGRect(x: 0, y: 0, width: 560, height: 408),
                               clipsContent: true, children: [icon, title, subtitle])
        return DesignDocument(name: L10n.text("示例设计"), pages: [DesignPage(name: L10n.text("欢迎"), nodes: [frame])])
    }

}

extension DesignNode {
    // SVG children retain import coordinates. The frame is already scaled.
    var localEditingSize: CGSize { isSVGContainer ? svgContainerBaseSize ?? frame.size : frame.size }

    mutating func syncSVGScale() {
        guard isSVGContainer, let base = svgContainerBaseSize, base.width > 0, base.height > 0 else { return }
        let sx = frame.width / base.width, sy = frame.height / base.height
        if let v = affineTransform, v.count == 6, v[1] != 0 || v[2] != 0 || v[0] < 0 || v[3] < 0 {
            // A selection scaled across rotated axes can carry shear or a
            // reflection. Resize each basis vector without losing its direction.
            let x = hypot(v[0], v[1]), y = hypot(v[2], v[3])
            guard x > 0, y > 0 else { return }
            affineTransform = [v[0] / x * sx, v[1] / x * sx, v[2] / y * sy, v[3] / y * sy, v[4], v[5]]
        } else {
            affineTransform = frame.size == base ? nil : [sx, 0, 0, sy, 0, 0]
        }
    }
}
