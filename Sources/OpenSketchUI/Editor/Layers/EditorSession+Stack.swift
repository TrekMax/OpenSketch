import Foundation
import OpenSketchCore

extension EditorSession {
    var canMakeStack: Bool {
        selection.count > 1 && pathInspector == nil && effectDraftIDs.isEmpty &&
            selection.allSatisfy { editable($0) } && canPerform(.group)
    }

    /// Create and lay out the container in a single undo step. Keep painting
    /// order independent of the visual order, including reversed selections.
    func makeStack() {
        let targets = selection, page = pageID
        var groupID: UUID?
        change { doc in
            guard selection == targets, pageID == page, canMakeStack,
                  let result = try? LayerEditing.apply(.group, to: doc, pageID: page, selection: targets),
                  result.selection.count == 1, let id = result.selection.first else { return }
            doc = result.document
            doc.updateNode(id: id) {
                $0.name = L10n.text("自动布局")
                $0.enableStack(fittingContents: true)
            }
            groupID = id
        }
        if let id = groupID, node(id) != nil { selection = [id] }
    }

    func changeStackNode(_ id: UUID, _ body: (inout DesignNode) -> Void) {
        editStack(id) { doc in doc.updateNode(id: id, body) }
    }

    private func editStack(_ id: UUID, _ body: (inout DesignDocument) -> Void) {
        let page = pageID
        guard selection == [id], editable(id) else { return }
        change { doc in
            guard selection == [id], page == pageID, editable(id), pathInspector == nil,
                  effectDraftIDs.isEmpty else { return }
            body(&doc)
        }
    }

    func setStackEnabled(_ enabled: Bool, on id: UUID) {
        changeStackNode(id) { node in
            guard node.kind == .group || node.kind == .frame, (node.stackLayout != nil) != enabled else { return }
            if enabled { node.enableStack(fittingContents: false) }
            else { node.stackLayout = nil }
        }
    }

    func setStackSizing(_ mode: StackSizing, width: Bool, on id: UUID, percentage: Double? = nil) {
        if let percentage, !NodeConstraints.percentageRange.contains(percentage) {
            message = "相对尺寸应为 0.1% 至 100%"
            return
        }
        editStack(id) { doc in
            guard let node = self.node(id) else { return }
            let parent = ancestors(of: id).first
            let nested = parent?.stackLayout != nil && node.constraints?.ignoresStack != true
            if percentage != nil {
                guard mode == .fixed, parent != nil, nested || (parent?.stackLayout == nil && node.stackLayout != nil) else { return }
            }
            guard mode != .fill || nested, mode != .fit || node.stackLayout != nil else { return }
            let flexible = mode == .fill || percentage != nil
            // A percentage or Fill item needs a definite parent extent.
            // Freeze only the affected Fit axis in this same undo step.
            if nested, flexible, let parent, var layout = parent.stackLayout {
                if (layout.axis == .horizontal) == width {
                    if layout.sizing == .fit { layout.sizing = .fixed }
                } else if layout.fitCrossAxis == true && layout.wraps != true {
                    layout.fitCrossAxis = nil
                }
                if layout != parent.stackLayout { doc.updateNode(id: parent.id) { $0.stackLayout = layout } }
            }
            doc.updateNode(id: id) { node in
                if var layout = node.stackLayout {
                    if (layout.axis == .horizontal) == width {
                        layout.sizing = mode
                        if mode == .fit { layout.wraps = nil }
                    } else {
                        layout.fitCrossAxis = mode == .fit
                    }
                    node.stackLayout = layout
                }
                guard nested || percentage != nil || node.constraints?.relativePercent(width: width) != nil else { return }
                var pins = node.constraints ?? NodeConstraints()
                if nested, flexible, pins.wrapBasis == nil { pins.wrapBasis = node.frame.size }
                if width {
                    pins.relativeWidth = percentage
                    pins.fixedWidth = mode != .fill
                    if flexible { pins.fitsTextWidth = nil }
                    if percentage != nil { pins.pinWidth = nil; pins.pinRight = false }
                } else {
                    pins.relativeHeight = percentage
                    pins.fixedHeight = mode != .fill
                    if percentage != nil { pins.pinHeight = nil; pins.pinBottom = false }
                }
                if pins.fixedWidth && pins.fixedHeight && pins.relativeWidth == nil && pins.relativeHeight == nil {
                    pins.wrapBasis = nil
                }
                node.constraints = pins
            }
        }
    }
}

extension DesignNode {
    func stackSizing(width: Bool, nested: Bool) -> StackSizing {
        if let layout = stackLayout {
            if width == (layout.axis == .horizontal) {
                if layout.sizing == .fit { return .fit }
                if layout.sizing == .fill && nested { return .fill }
            } else if layout.fitCrossAxis == true { return .fit }
        }
        return nested && (width ? constraints?.fixedWidth : constraints?.fixedHeight) == false ? .fill : .fixed
    }

    /// Choose the axis with the larger spread of centers. Infer edge insets
    /// and a median gap from visible layers, keeping overlays out of the flow.
    fileprivate mutating func enableStack(fittingContents: Bool) {
        let order = children.indices.filter { children[$0].isVisible && children[$0].constraints?.ignoresStack != true }
        let rects = order.map { children[$0].frame }
        let bounds = rects.reduce(CGRect.null) { $0.union($1) }
        let xs = rects.map(\.midX), ys = rects.map(\.midY)
        let horizontal = (xs.max() ?? 0) - (xs.min() ?? 0) > (ys.max() ?? 0) - (ys.min() ?? 0)
        func leading(_ rect: CGRect) -> CGFloat { horizontal ? rect.minX : rect.minY }
        func trailing(_ rect: CGRect) -> CGFloat { horizontal ? rect.maxX : rect.maxY }
        let ordered = order.sorted { leading(children[$0].frame) < leading(children[$1].frame) }
        let gaps = zip(ordered, ordered.dropFirst()).map { leading(children[$1].frame) - trailing(children[$0].frame) }.sorted()
        var layout = StackLayout(axis: horizontal ? .horizontal : .vertical,
                                 spacing: gaps.isEmpty ? 8 : gaps[gaps.count / 2],
                                 sizing: fittingContents ? .fit : .fixed)
        layout.distribution = .leading
        if fittingContents { layout.fitCrossAxis = true }
        if !bounds.isNull {
            layout.padding = StackPadding(top: max(0, bounds.minY), right: max(0, frame.width - bounds.maxX),
                                          bottom: max(0, frame.height - bounds.maxY), left: max(0, bounds.minX))
            let centers = horizontal ? ys : xs
            if centers.count > 1, (centers.max() ?? 0) - (centers.min() ?? 0) < 0.01 {
                layout.alignment = .center
            }
        }
        stackLayout = layout
        for (rank, i) in ordered.enumerated() {
            var pins = children[i].constraints ?? NodeConstraints()
            pins.layoutOrder = rank
            children[i].constraints = pins
        }
    }
}
