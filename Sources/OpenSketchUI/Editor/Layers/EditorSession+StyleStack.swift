import Foundation
import OpenSketchCore

enum StyleValue: String, CaseIterable {
    case opacity, width, x, y, blur, spread, dash, gap, phase

    var range: ClosedRange<Double> {
        switch self {
        case .opacity: 0...1
        case .width: 0...100_000
        case .dash, .gap: 0...10_000_000
        case .phase: -1_000_000_000...1_000_000_000
        case .x, .y: -16_384...16_384
        case .blur: 0...1_024
        case .spread: -1_024...1_024
        }
    }

    func clamped(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        return min(range.upperBound, max(range.lowerBound, value))
    }
}

private protocol StyleEntry {
    var opacity: Double { get set }
    var blend: FillBlend { get set }
    var enabled: Bool { get set }
}

extension FillLayer: StyleEntry {}
extension StrokeLayer: StyleEntry {}
extension LayerShadow: StyleEntry {}

/// Inspector indices run top to bottom. The document stores paints in
/// drawing order, with inner and outer shadows sharing one array.
enum StyleSection: String, CaseIterable {
    case fill, stroke, shadow, innerShadow

    func count(in style: NodeStyle) -> Int {
        switch self {
        case .fill: (style.topFill == nil ? 0 : 1) + (style.lowerFills?.count ?? 0)
        case .stroke: (style.topStroke == nil ? 0 : 1) + (style.lowerStrokes?.count ?? 0)
        case .shadow, .innerShadow: shadowIndices(in: style).count
        }
    }

    func canAdd(in style: NodeStyle) -> Bool {
        switch self {
        case .fill, .stroke: count(in: style) < 64
        case .shadow, .innerShadow: (style.shadows?.count ?? 0) < 32
        }
    }

    func shadowIndices(in style: NodeStyle) -> [Int] {
        guard let shadows = style.shadows else { return [] }
        return shadows.indices.reversed().filter { shadows[$0].inner == (self == .innerShadow) }
    }

    func paint(at index: Int, in style: NodeStyle) -> InspectorPaint? {
        guard index >= 0 else { return nil }
        switch self {
        case .fill, .stroke:
            let slot = count(in: style) - 1 - index
            guard slot >= 0 else { return nil }
            if self == .fill { return slot == (style.lowerFills?.count ?? 0) ? .fill : .lower(slot) }
            return slot == (style.lowerStrokes?.count ?? 0) ? .stroke : .lowerStroke(slot)
        case .shadow, .innerShadow:
            let slots = shadowIndices(in: style)
            return slots.indices.contains(index) ? .shadow(slots[index]) : nil
        }
    }

    private func entry(at index: Int, in style: NodeStyle) -> (any StyleEntry)? {
        switch paint(at: index, in: style) {
        case .fill: style.topFill
        case .lower(let i): style.lowerFills?[i]
        case .stroke: style.topStroke
        case .lowerStroke(let i): style.lowerStrokes?[i]
        case .shadow(let i): style.shadows?[i]
        default: nil
        }
    }

    func enabled(at index: Int, in style: NodeStyle) -> Bool { entry(at: index, in: style)?.enabled ?? false }
    func blend(at index: Int, in style: NodeStyle) -> FillBlend { entry(at: index, in: style)?.blend ?? .normal }

    func value(_ field: StyleValue, at index: Int, in style: NodeStyle) -> Double? {
        let item = entry(at: index, in: style)
        switch field {
        case .opacity: return item?.opacity
        case .width: return (item as? StrokeLayer)?.width
        case .dash: return (item as? StrokeLayer)?.dashArray?.first
        case .gap:
            guard let list = (item as? StrokeLayer)?.dashArray else { return nil }
            return list.count > 1 ? list[1] : list.first
        case .phase: return (item as? StrokeLayer).map { $0.dashOffset ?? 0 }
        case .x: return (item as? LayerShadow).map { Double($0.offset.width) }
        case .y: return (item as? LayerShadow).map { Double($0.offset.height) }
        case .blur: return (item as? LayerShadow)?.blur
        case .spread: return (item as? LayerShadow)?.spread
        }
    }

    fileprivate func edit(_ index: Int, in style: inout NodeStyle, _ body: (inout any StyleEntry) -> Void) {
        guard var item = entry(at: index, in: style) else { return }
        body(&item)
        switch (paint(at: index, in: style), item) {
        case (.fill, let fill as FillLayer): style.topFill = fill
        case (.lower(let i), let fill as FillLayer): style.lowerFills?[i] = fill
        case (.stroke, let border as StrokeLayer): style.topStroke = border
        case (.lowerStroke(let i), let border as StrokeLayer): style.lowerStrokes?[i] = border
        case (.shadow(let i), let shadow as LayerShadow): style.shadows?[i] = shadow
        default: break
        }
    }

    fileprivate func write(_ number: Double, field: StyleValue, at index: Int, in style: inout NodeStyle) {
        guard let value = field.clamped(number) else { return }
        edit(index, in: &style) { item in
            if field == .opacity { item.opacity = value }
            else if var border = item as? StrokeLayer {
                switch field {
                case .width: border.width = value
                case .dash, .gap, .phase: border.setDashMetric(field, value: value)
                default: return
                }
                item = border
            } else if var shadow = item as? LayerShadow {
                switch field {
                case .x: shadow.offset.width = value
                case .y: shadow.offset.height = value
                case .blur: shadow.blur = value
                case .spread: shadow.spread = value
                default: return
                }
                item = shadow
            }
        }
    }

    fileprivate func add(to style: inout NodeStyle) {
        guard canAdd(in: style) else { return }
        switch self {
        case .fill:
            let light = RGBAColor(red: 0.85, green: 0.85, blue: 0.85)
            style.fills.append(FillLayer(color: light))
        case .stroke:
            style.strokes.append(StrokeLayer(color: .black))
        case .shadow, .innerShadow:
            let tint = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0.25)
            let shadow = LayerShadow(inner: self == .innerShadow, offset: CGSize(width: 0, height: 2),
                                     blur: 4, spread: 0, color: tint, blend: .normal)
            style.shadows = (style.shadows ?? []) + [shadow]
        }
    }

    fileprivate func remove(_ index: Int, from style: inout NodeStyle) {
        let count = count(in: style)
        guard (0..<count).contains(index) else { return }
        switch self {
        case .fill: style.fills.remove(at: count - index - 1)
        case .stroke: style.strokes.remove(at: count - index - 1)
        case .shadow, .innerShadow:
            let slot = shadowIndices(in: style)[index]
            style.shadows?.remove(at: slot)
            if style.shadows?.isEmpty == true { style.shadows = nil }
        }
    }

    fileprivate func move(from: Int, to: Int, in style: inout NodeStyle) {
        guard from != to else { return }
        func reorder<T>(_ values: inout [T], slots: [Int]) {
            guard slots.indices.contains(from), slots.indices.contains(to) else { return }
            // Shift only the slots belonging to this section. An interleaved
            // inner shadow keeps its exact storage index during outer reorders.
            let step = from < to ? 1 : -1
            for i in stride(from: from, to: to, by: step) {
                values.swapAt(slots[i], slots[i + step])
            }
        }
        let slots = Array((0..<count(in: style)).reversed())
        guard slots.indices.contains(from), slots.indices.contains(to) else { return }
        switch self {
        case .fill: reorder(&style.fills, slots: slots)
        case .stroke: reorder(&style.strokes, slots: slots)
        case .shadow, .innerShadow:
            let indices = shadowIndices(in: style)
            if var shadows = style.shadows {
                reorder(&shadows, slots: indices)
                style.shadows = shadows
            }
        }
    }
}

struct StyleDrag {
    let token = UUID()
    let nodeID: UUID
    let section: StyleSection
    let index: Int
    let initial: NodeStyle
    let focus: GradientSelection?
    var reordering = false
}

extension EditorSession {
    private func editStyle(_ id: UUID, structure: Bool = false, _ edit: (inout NodeStyle) -> Void) {
        guard selection == [id], editable(id) else { return }
        finishInput?()
        guard let node = selected, node.id == id, editable(id) else { return }
        var result = node.style
        edit(&result)
        guard result != node.style else { return }
        update(id) { $0.style = result }
        if structure, selected?.style != node.style { resetPaintOrder(id) }
    }

    func addBackdrop(to id: UUID, glass: Bool) {
        editStyle(id) { style in
            var effects = style.backdrops ?? []
            guard effects.count < 8 else { return }
            effects.append(.init(radius: 8, saturation: 1, brightness: 1, glass: glass,
                                 distortion: 0.6, depth: 0.5, lighting: true, extraSamplingRegion: 16))
            style.backdrops = effects
        }
    }

    func removeBackdrop(at index: Int, from id: UUID) {
        editStyle(id) { style in
            guard var effects = style.backdrops, effects.indices.contains(index) else { return }
            effects.remove(at: index)
            style.backdrops = effects.isEmpty ? nil : effects
        }
    }

    func addStyle(_ section: StyleSection, nodeID: UUID) {
        editStyle(nodeID, structure: true) { section.add(to: &$0) }
    }

    func removeStyle(_ section: StyleSection, index: Int, nodeID: UUID) {
        editStyle(nodeID, structure: true) { section.remove(index, from: &$0) }
    }

    func moveStyle(_ section: StyleSection, from: Int, to: Int, nodeID: UUID) {
        editStyle(nodeID, structure: true) { section.move(from: from, to: to, in: &$0) }
    }

    func setStyleEnabled(_ value: Bool, section: StyleSection, index: Int, nodeID: UUID) {
        editStyle(nodeID) { style in section.edit(index, in: &style) { $0.enabled = value } }
        if !value, let focus = shadowSelection, focus.nodeID == nodeID,
           focus.section == section, focus.row == index { shadowSelection = nil }
    }

    func setStyleBlend(_ value: FillBlend, section: StyleSection, index: Int, nodeID: UUID) {
        editStyle(nodeID) { style in section.edit(index, in: &style) { $0.blend = value } }
    }

    func setStyleValue(_ value: Double, field: StyleValue, section: StyleSection, index: Int, nodeID: UUID) {
        editStyle(nodeID) { section.write(value, field: field, at: index, in: &$0) }
    }

    func updateStroke(_ index: Int, nodeID: UUID, _ body: (inout StrokeLayer) -> Void) {
        editStyle(nodeID) { style in
            StyleSection.stroke.edit(index, in: &style) { item in
                guard var border = item as? StrokeLayer else { return }
                body(&border)
                item = border
            }
        }
    }

    func beginStyleDrag(_ section: StyleSection, index: Int, nodeID: UUID) -> UUID? {
        finishInput?()
        guard let node = selected, node.id == nodeID, editable(nodeID), gestureStart == nil,
              section.paint(at: index, in: node.style) != nil else { return nil }
        let drag = StyleDrag(nodeID: nodeID, section: section, index: index, initial: node.style, focus: gradientSelection)
        styleDrag = drag
        beginGesture()
        finishInspectorText = { [weak self] in self?.finishStyleDrag(drag.token) }
        return drag.token
    }

    /// Reproject from the mouse-down snapshot to avoid accumulating moves
    /// while the pointer crosses several rows and returns to its start.
    private func previewStyle(_ token: UUID, _ edit: (StyleDrag, inout NodeStyle) -> Void) {
        guard let drag = styleDrag, drag.token == token, gestureStart != nil,
              let node = selected, node.id == drag.nodeID, editable(node.id) else { return }
        var result = drag.initial
        edit(drag, &result)
        guard result != node.style else { return }
        updateOnPage(node.id) { $0.style = result }
    }

    func previewStyleMove(to: Int, token: UUID) {
        guard let drag = styleDrag, drag.token == token, (0..<drag.section.count(in: drag.initial)).contains(to) else { return }
        styleDrag?.reordering = true
        gradientSelection = to == drag.index ? drag.focus : nil
        previewStyle(token) { drag, style in drag.section.move(from: drag.index, to: to, in: &style) }
    }

    // Publish both axes as a single document change so a diagonal drag
    // never displays an intermediate horizontal or vertical frame.
    func previewShadowOffset(_ offset: CGSize, token: UUID) {
        guard let focus = shadowSelection, let drag = styleDrag,
              focus.nodeID == drag.nodeID, focus.section == drag.section, focus.row == drag.index,
              let x = StyleValue.x.clamped(offset.width), let y = StyleValue.y.clamped(offset.height) else { return }
        previewStyle(token) { _, style in
            style.shadows?[focus.slot].offset = CGSize(width: x, height: y)
        }
    }

    func previewAutomaticGap(token: UUID) {
        previewStyle(token) { drag, style in
            guard drag.section == .stroke else { return }
            StyleSection.stroke.edit(drag.index, in: &style) { item in
                guard var border = item as? StrokeLayer, let dash = border.dashArray?.first, dash > 0 else { return }
                border.dashArray = [dash]
                item = border
            }
        }
    }

    func previewStyleValue(_ value: Double, field: StyleValue, token: UUID) {
        guard value.isFinite else { return }
        previewStyle(token) { drag, style in drag.section.write(value, field: field, at: drag.index, in: &style) }
    }

    func finishStyleDrag(_ token: UUID, cancel: Bool = false) {
        guard styleDrag?.token == token else { return }
        finishStyleDrag(cancel: cancel)
    }

    func finishStyleDrag(cancel: Bool = false) {
        guard let drag = styleDrag else { return }
        styleDrag = nil
        finishInspectorText = nil
        if cancel { cancelGesture() } else { commitGesture() }
        if drag.reordering {
            if selected?.style == drag.initial { gradientSelection = drag.focus }
            else { resetPaintOrder(drag.nodeID) }
        }
    }
}
