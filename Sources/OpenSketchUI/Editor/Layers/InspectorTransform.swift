import AppKit
import OpenSketchCore

enum InspectorAnchor: Int, CaseIterable {
    case topLeft, top, topRight, left, center, right, bottomLeft, bottom, bottomRight

    /// Mirrored local axes must not swap the inspector's visible left/right
    /// or top/bottom anchors when a dimension changes.
    func localPoint(in node: DesignNode) -> CGPoint {
        let rect = node.transformBounds
        var p = point(in: rect)
        if let v = node.affineTransform, v.count == 6 {
            if v[0] < 0 { p.x = 2 * rect.midX - p.x }
            if v[3] < 0 { p.y = 2 * rect.midY - p.y }
        }
        return p
    }

    func point(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + CGFloat(rawValue % 3) * rect.width / 2,
                y: rect.minY + CGFloat(rawValue / 3) * rect.height / 2)
    }
}

extension InspectorNumberProperty {
    var isTransform: Bool {
        switch self {
        case .x, .y, .width, .height, .rotation: true
        default: false
        }
    }
}

extension EditorSession {
    func setInspectorAnchor(_ anchor: InspectorAnchor) {
        finishInspectorInput()
        inspectorAnchor = anchor
    }

    func toggleInspectorAspectLock() {
        finishInspectorInput()
        inspectorAspectLocked.toggle()
    }

    // Multiple roots use the page ID as the identity of the native fields.
    // No extra group is inserted into the document.
    var inspectorTransformID: UUID? {
        if selection.count == 1 { return selection.first }
        guard selection.count > 1 else { return nil }
        if multipleSelectionBox != nil { return pageID }
        let ids = roots
        return ids.count == 1 ? ids.first : nil
    }

    func inspectorValue(_ property: InspectorNumberProperty, nodeID: UUID) -> Double? {
        guard let target = nodeID == pageID ? multipleSelectionBox?.node : node(nodeID) else { return nil }
        return property.value(in: target, anchor: inspectorAnchor)
    }

    func canEditInspectorNumber(_ property: InspectorNumberProperty, nodeID: UUID) -> Bool {
        if nodeID == pageID { return property.isTransform && multipleSelectionBox != nil }
        guard let node = node(nodeID) else { return false }
        return editable(nodeID) && property.canEdit(node)
    }
}

extension InspectorNumberProperty {
    func value(in node: DesignNode, anchor: InspectorAnchor) -> Double {
        switch self {
        case .x, .y:
            let point = anchor.localPoint(in: node).applying(SceneGeometry.localTransform(for: node))
            return self == .x ? point.x : point.y
        case .width, .height:
            guard node.kind == .path else { return value(in: node) }
            let rect = node.transformBounds
            return self == .width ? rect.width : rect.height
        default: return value(in: node)
        }
    }
}

@MainActor extension InspectorNumberEdit {
    /// Always start from the mouse-down snapshot. Successive scrubs must not
    /// rescale paths, descendants or gaps using the previous preview.
    func transformed(to value: Double, anchorOverride: InspectorAnchor? = nil) -> DesignNode {
        let anchor = anchorOverride ?? self.anchor
        let original = initialNode
        if value == initialValue { return original }
        var result = original
        switch property {
        case .x: result.frame.origin.x += value - initialValue
        case .y: result.frame.origin.y += value - initialValue
        case .rotation:
            result.rotation = value
            return original.adjusted(to: result, keeping: anchor.localPoint(in: original))
        case .width, .height:
            var size = initialSize
            if property == .width { size.width = value } else { size.height = value }
            return resized(to: size, along: property, anchor: anchor)
        default: property.write(value, to: &result)
        }
        return result
    }

    var initialSize: CGSize {
        CGSize(width: InspectorNumberProperty.width.value(in: initialNode, anchor: anchor),
               height: InspectorNumberProperty.height.value(in: initialNode, anchor: anchor))
    }

    func resized(to size: CGSize, along axis: InspectorNumberProperty, anchor: InspectorAnchor) -> DesignNode {
        let original = initialNode
        let base = initialSize
        guard size != base else { return original }
        var result = original
        if aspectLocked, base.width > 0, base.height > 0 {
            // Clamp the factor once, so neither limit distorts the ratio.
            let lower = min(1, 1 / min(base.width, base.height))
            let upper = 1e7 / max(base.width, base.height)
            let ratio = axis == .width ? size.width / base.width : size.height / base.height
            let factor = min(upper, max(lower, ratio))
            if factor == 1 { return original }
            result.frame.size = CGSize(width: original.frame.width * factor, height: original.frame.height * factor)
            // Keep the edited axis exact. Multiplying back by the ratio can
            // otherwise turn 40.1 into 40.099999999999994 on the next key.
            if ratio == factor, original.kind != .path {
                if axis == .width { result.frame.size.width = size.width }
                else { result.frame.size.height = size.height }
            }
        } else {
            if size.width != base.width {
                result.frame.size.width = original.kind == .path && base.width > 0
                    ? original.frame.width * (size.width / base.width) : size.width
            }
            if size.height != base.height {
                result.frame.size.height = original.kind == .path && base.height > 0
                    ? original.frame.height * (size.height / base.height) : size.height
            }
        }
        FontWeights.reflowAfterResize(&result, from: original)
        return original.adjusted(to: result, keeping: anchor.localPoint(in: original), explicitResize: true)
    }
}
