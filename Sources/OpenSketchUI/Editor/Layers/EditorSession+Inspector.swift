import AppKit
import OpenSketchCore

/// Display units, validation and mutation are identical for typing and scrubbing.
enum InspectorNumberProperty: String, CaseIterable {
    case x, y, width, height, rotation, opacity, strokeWidth, cornerRadius, fontSize
    case lineHeight, characterSpacing, paragraphSpacing
    case cornerTopLeft, cornerTopRight, cornerBottomRight, cornerBottomLeft, cornerSmoothing

    var cornerIndex: Int? {
        switch self {
        case .cornerTopLeft: 0
        case .cornerTopRight: 1
        case .cornerBottomRight: 2
        case .cornerBottomLeft: 3
        default: nil
        }
    }

    @MainActor var title: String {
        switch self {
        case .x: "X"; case .y: "Y"; case .width: L10n.text("宽"); case .height: L10n.text("高")
        case .rotation: L10n.text("旋转"); case .opacity: L10n.text("透明度"); case .strokeWidth: L10n.text("线宽")
        case .cornerRadius: L10n.text("圆角"); case .fontSize: L10n.text("字号")
        case .lineHeight: L10n.text("行高")
        case .characterSpacing: L10n.text("字间距")
        case .paragraphSpacing: L10n.text("段间距")
        case .cornerTopLeft: L10n.text("左上角")
        case .cornerTopRight: L10n.text("右上角")
        case .cornerBottomRight: L10n.text("右下角")
        case .cornerBottomLeft: L10n.text("左下角")
        case .cornerSmoothing: L10n.text("平滑度")
        }
    }
    @MainActor var label: String {
        switch self {
        case .width: "W"
        case .height: "H"
        case .rotation: "↻"
        case .opacity, .cornerSmoothing: "%"
        case .cornerTopLeft: "╭"
        case .cornerTopRight: "╮"
        case .cornerBottomRight: "╯"
        case .cornerBottomLeft: "╰"
        default: title
        }
    }
    var identifier: String { "inspector.\(rawValue)" }
    func canEdit(_ node: DesignNode) -> Bool {
        switch self {
        case .width, .height: node.kind != .group || !node.children.isEmpty || node.isSVGContainer || node.stackLayout != nil
        case .fontSize, .lineHeight, .characterSpacing, .paragraphSpacing: node.kind == .text
        case .strokeWidth: node.kind != .group
        case .cornerTopLeft, .cornerTopRight, .cornerBottomRight, .cornerBottomLeft, .cornerSmoothing:
            node.kind == .rectangle || node.kind == .frame || node.kind == .group
        default: true
        }
    }
    func value(in node: DesignNode) -> Double {
        switch self {
        case .x: node.frame.origin.x; case .y: node.frame.origin.y
        case .width: node.frame.width; case .height: node.frame.height
        case .rotation: node.rotation; case .opacity: node.style.opacity * 100
        case .strokeWidth: node.style.strokeWidth; case .cornerRadius: node.style.cornerRadius
        case .cornerSmoothing: (node.style.cornerSmoothing ?? 0) * 100
        case .cornerTopLeft, .cornerTopRight, .cornerBottomRight, .cornerBottomLeft:
            if let i = cornerIndex, let radii = node.style.cornerRadii, radii.indices.contains(i) { radii[i] }
            else { node.style.cornerRadius }
        case .fontSize: node.fontSize
        case .lineHeight: node.lineHeight ?? 0
        case .characterSpacing: node.characterSpacing ?? 0
        case .paragraphSpacing: node.paragraphSpacing ?? 0
        }
    }
    func normalized(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        switch self {
        case .x, .y: return min(1e9, max(-1e9, value))
        case .width, .height: return min(1e7, max(1, value))
        case .rotation: return value.truncatingRemainder(dividingBy: 360)
        case .opacity, .cornerSmoothing: return min(100, max(0, value))
        case .strokeWidth: return min(10000, max(0, value))
        case .cornerRadius, .cornerTopLeft, .cornerTopRight, .cornerBottomRight, .cornerBottomLeft:
            return min(1e7, max(0, value))
        case .fontSize: return min(1000, max(1, value))
        case .lineHeight: return value <= 0 ? 0 : min(1e5, max(0.1, value))
        case .characterSpacing: return min(1e4, max(-1e4, value))
        case .paragraphSpacing: return min(1e5, max(0, value))
        }
    }
    @MainActor func write(_ value: Double, to node: inout DesignNode) {
        switch self {
        case .x: node.frame.origin.x = value; case .y: node.frame.origin.y = value
        case .width: node.frame.size.width = value; node.syncSVGScale()
        case .height: node.frame.size.height = value; node.syncSVGScale()
        case .rotation: node.rotation = value; case .opacity: node.style.opacity = value / 100
        case .strokeWidth: node.style.strokeWidth = value
        case .cornerRadius: node.style.cornerRadii = nil; node.style.cornerRadius = value
        case .cornerSmoothing: node.style.cornerSmoothing = value / 100
        case .cornerTopLeft, .cornerTopRight, .cornerBottomRight, .cornerBottomLeft:
            guard let i = cornerIndex else { return }
            var radii = node.style.cornerRadii ?? Array(repeating: node.style.cornerRadius, count: 4)
            guard radii.count == 4 else { return }
            radii[i] = value
            node.style.cornerRadii = radii
            node.style.cornerRadius = radii[0]
        case .fontSize: node.fontSize = value; FontWeights.fit(&node)
        case .lineHeight: node.lineHeight = value == 0 ? nil : value; FontWeights.fit(&node)
        case .characterSpacing: node.characterSpacing = value == 0 ? nil : value; FontWeights.fit(&node)
        case .paragraphSpacing: node.paragraphSpacing = value == 0 ? nil : value; FontWeights.fit(&node)
        }
    }
}

struct InspectorNumberEdit {
    let token = UUID()
    let documentID: UUID
    let pageID: UUID
    let nodeID: UUID
    let property: InspectorNumberProperty
    let initialNode: DesignNode
    let initialDocument: DesignDocument
    let selection: Set<UUID>
    let anchor: InspectorAnchor
    let aspectLocked: Bool
    let percentBase: Double
    let multiple: (box: CanvasTransformBox, transform: CanvasSelectionTransform)?
    var initialValue: Double { property.value(in: initialNode, anchor: anchor) }
    var transformedRoots: Set<UUID> {
        guard property.isTransform else { return [] }
        if let multiple { return multiple.box.roots }
        return initialNode.kind == .group && initialNode.stackLayout == nil ? [initialNode.id] : []
    }
}

extension EditorSession {
    func setInspectorNumber(_ property: InspectorNumberProperty, nodeID: UUID, value: Double) {
        guard value.isFinite, let token = beginInspectorEdit(property, nodeID: nodeID) else { return }
        updateInspectorNumber(token, value: value)
        finishInspectorEdit(token)
    }

    @discardableResult func beginInspectorEdit(_ property: InspectorNumberProperty, nodeID: UUID) -> UUID? {
        finishInput?()
        guard let edit = inspectorSnapshot(property, nodeID: nodeID) else { return nil }
        inspectorFormulaInvalid = false
        inspectorEdit = edit
        history.begin(document: document)
        return edit.token
    }

    // Canvas keyboard sizing uses the same geometry without taking ownership
    // of a text field or starting a second history transaction.
    func inspectorSnapshot(_ property: InspectorNumberProperty, nodeID: UUID) -> InspectorNumberEdit? {
        guard inspectorTransformID == nodeID, canEditInspectorNumber(property, nodeID: nodeID) else { return nil }
        let multiple: (CanvasTransformBox, CanvasSelectionTransform)?
        let initial: DesignNode
        if nodeID == pageID {
            guard let box = multipleSelectionBox,
                  let transform = CanvasSelectionTransform(roots: box.roots, session: self) else { return nil }
            multiple = (box, transform)
            initial = box.node
        } else {
            guard let node = self.node(nodeID) else { return nil }
            multiple = nil
            initial = node
        }
        return InspectorNumberEdit(documentID: document.id, pageID: pageID, nodeID: nodeID,
                                       property: property, initialNode: initial, initialDocument: document,
                                       selection: selection, anchor: inspectorAnchor,
                                       aspectLocked: inspectorAspectLocked,
                                       percentBase: inspectorPercentBase(property, initial: initial, roots: multiple?.0.roots),
                                       multiple: multiple)
    }

    func scrubInspectorNumber(_ token: UUID, translation: Double, modifiers: NSEvent.ModifierFlags = []) {
        guard translation.isFinite, let edit = validInspectorEdit(token) else { return }
        if translation == 0 {
            // Restore the exact stored scalar, including unnormalized rotations,
            // valid zero sizes and opacity precision lost in percent conversion.
            previewInspectorEdit(edit, node: edit.initialNode)
            return
        }
        let step = modifiers.contains(.option) ? 0.1 : modifiers.contains(.shift) ? 10.0 : 1.0
        updateInspectorNumber(token, value: edit.initialValue + translation * step)
    }

    func validInspectorEdit(_ token: UUID) -> InspectorNumberEdit? {
        guard let edit = inspectorEdit, edit.token == token else { return nil }
        guard edit.documentID == document.id, edit.pageID == pageID, selection == edit.selection,
              canEditInspectorNumber(edit.property, nodeID: edit.nodeID) else {
            finishInspectorEdit(token)
            return nil
        }
        return edit
    }

    func updateInspectorNumber(_ token: UUID, value: Double) {
        guard let edit = validInspectorEdit(token), let value = edit.property.normalized(value) else { return }
        previewInspectorEdit(edit, node: edit.transformed(to: value))
    }

    func previewInspectorEdit(_ edit: InspectorNumberEdit, node: DesignNode) {
        if let multiple = edit.multiple {
            guard let index = edit.initialDocument.pages.firstIndex(where: { $0.id == pageID }) else { return }
            previewSelectionFrame(node, from: multiple.box, using: multiple.transform,
                                  on: edit.initialDocument.pages[index], at: index)
        } else {
            updateOnPage(edit.nodeID) { $0 = node }
        }
    }

    func finishInspectorEdit(_ token: UUID, cancel: Bool = false) {
        guard let edit = inspectorEdit, edit.token == token else { return }
        inspectorEdit = nil
        finishInspectorText = nil
        if cancel {
            if let original = history.cancel(), original.id == document.id { document = original }
        } else {
            do {
                document = try StackLayoutEngine.reconciling(document, from: edit.initialDocument,
                                                            validation: &editValidation, transformedRoots: edit.transformedRoots)
            } catch { document = edit.initialDocument }
            if history.commit(document: document), edit.multiple != nil { rememberSelectionFrame() }
        }
        if let multiple = edit.multiple, document == edit.initialDocument {
            selectionFrames.live = (page, selection, multiple.box)
        }
    }

    /// Pure menu validation, including a changed value in an unfinished scrub.
    var canUndoInspectorEdit: Bool {
        guard inspectorEdit != nil else { return false }
        var candidate = history
        candidate.commit(document: document)
        return candidate.canUndo
    }

    func finishInspectorInput() {
        // The text callback may write the final field-editor value before commit.
        let finishText = finishInspectorText
        finishInspectorText = nil
        finishText?()
        if let edit = inspectorEdit { finishInspectorEdit(edit.token) }
    }
}
