import AppKit
import OpenSketchCore

enum SketchLayout {
    typealias Object = SketchLayer.Object

    /// Preserve fixed-size edge controls and auto-width captions when
    /// older freeform symbols are resized (the legacy mask is inverted).
    static func pinnedChild(_ node: DesignNode, source: SketchLayer, from old: CGSize, to size: CGSize) -> DesignNode? {
        let item = source.item
        guard item["hasExplicitConstraints"] as? Bool == true else { return nil }
        if source.type == "group", old.height == size.height {
            // A nested freeform group can be a wrapper around fixed,
            // left-pinned artwork. Scaling the wrapper squashes every child.
            let leftPinned = !source.children.isEmpty && source.children.allSatisfy {
                $0.item["horizontalPins"] as? Int == 1 &&
                    ($0.item["resizingConstraint"] as? Int ?? 63) & 2 == 0
            }
            if leftPinned { return node }
            if node.stackLayout?.sizing == .fit, node.stackLayout?.axis == .horizontal,
               item["horizontalPins"] as? Int == 1, size.width < old.width,
               node.children.count == 2, node.children[0].kind == .text,
               node.children[1].kind != .text, node.children[0].frame.maxX <= node.children[1].frame.minX {
                // Keep the left inset, trailing icon and gap. Only the
                // label's slot can absorb the change in remaining width.
                let available = size.width - node.frame.minX
                guard available > 0 else { return nil }
                let width = min(available, node.frame.width * available / (old.width - node.frame.minX))
                let label = node.children[0]
                let string = NSAttributedString(string: label.text, attributes: [.font: FontWeights.font(label)])
                let line = CTLineCreateWithAttributedString(string)
                let ink = ceil(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
                let delta = min(node.frame.width - width, max(0, label.frame.width - ink))
                guard node.frame.width - delta <= available else { return nil }
                var row = node
                row.frame.size.width -= delta
                row.children[0].frame.size.width -= delta
                row.children[1].frame.origin.x -= delta
                return row
            }
        }
        guard let mask = item["resizingConstraint"] as? Int, mask & 16 == 0,
              mask & 2 == 0 || item["horizontalSizing"] as? Int == 1,
              let h = item["horizontalPins"] as? Int, h == 1 || h == 4,
              let v = item["verticalPins"] as? Int, [0, 1, 4].contains(v) else { return nil }
        var part = node
        if h == 4 { part.frame.origin.x += size.width - old.width }
        if v != 1 { part.frame.origin.y += (size.height - old.height) * (v == 4 ? 1 : 0.5) }
        part.constraints = NodeConstraints(pinLeft: h == 1, pinRight: h == 4, pinTop: v == 1, pinBottom: v == 4)
        return part
    }

    /// A four-edge pinned freeform group can carry an inset background and
    /// a fixed-size pointer. Scale neither the insets nor the corner paths.
    /// Leave nested layouts and unsupported pins to the affine fallback.
    static func resizedPlate(_ node: DesignNode, source: SketchLayer,
                             from old: CGSize, to size: CGSize) -> DesignNode? {
        guard source.type == "group", node.rotation == 0, node.affineTransform == nil,
              source.item["horizontalPins"] as? Int == 5, source.item["verticalPins"] as? Int == 5,
              let layout = source.item["groupLayout"] as? Object,
              (layout["_class"] as? String)?.hasSuffix("FreeformGroupLayout") == true,
              !node.children.isEmpty, node.children.count == source.children.count else { return nil }
        let dx = size.width - old.width, dy = size.height - old.height
        var result = node
        result.frame.size.width += dx
        result.frame.size.height += dy
        guard result.frame.width > 0, result.frame.height > 0 else { return nil }
        result.constraints = NodeConstraints(pinLeft: true, pinRight: true, pinTop: true,
                                             pinBottom: true, fixedWidth: false, fixedHeight: false)
        var stretches = false
        for i in node.children.indices {
            var part = node.children[i]
            let item = source.children[i].item
            guard part.children.isEmpty, [.rectangle, .ellipse, .path].contains(part.kind),
                  let h = item["horizontalPins"] as? Int, let v = item["verticalPins"] as? Int,
                  [0,1,4,5].contains(h), [0,1,4,5].contains(v) else { return nil }
            if h == 5 || v == 5 {
                guard part.kind != .path, part.rotation == 0, part.affineTransform == nil else { return nil }
                stretches = true
            }
            if h == 5 { part.frame.size.width += dx }
            else if h != 1 { part.frame.origin.x += h == 4 ? dx : dx / 2 }
            if v == 5 { part.frame.size.height += dy }
            else if v != 1 { part.frame.origin.y += v == 4 ? dy : dy / 2 }
            guard part.frame.width > 0, part.frame.height > 0 else { return nil }
            part.constraints = NodeConstraints(pinLeft: h & 1 != 0, pinRight: h & 4 != 0,
                                               pinTop: v & 1 != 0, pinBottom: v & 4 != 0,
                                               fixedWidth: h != 5, fixedHeight: v != 5)
            result.children[i] = part
        }
        return stretches ? result : nil
    }

    /// Inferred layouts have no explicit padding or gap. Recover these from
    /// the master geometry, before applying text and visibility overrides.
    static func apply(to node: inout DesignNode, source: SketchLayer, instance: Bool, reflow: Bool) -> Bool {
        guard let raw = source.item["groupLayout"] as? Object,
              let kind = raw["_class"] as? String, !node.children.isEmpty,
              node.children.count == source.children.count else { return false }
        let inferred = kind.hasSuffix("InferredGroupLayout")
        guard inferred || kind.hasSuffix("FlexGroupLayout") else { return false }
        let horizontal = (raw[inferred ? "axis" : "flexDirection"] as? Int ?? 0) == 0
        let main = horizontal ? "horizontalSizing" : "verticalSizing"
        let cross = horizontal ? "verticalSizing" : "horizontalSizing"
        let sizes = source.children.map { $0.base?.frame ?? .zero }
        func start(_ r: CGRect) -> Double { horizontal ? r.minX : r.minY }
        func end(_ r: CGRect) -> Double { horizontal ? r.maxX : r.maxY }
        let wraps = !inferred && raw["wrappingEnabled"] as? Bool == true
        var order = sizes.indices.sorted { start(sizes[$0]) < start(sizes[$1]) }
        if wraps {
            // Sort within each visual band. Paint order can be reversed and
            // center-aligned siblings can start at different cross positions.
            func near(_ i: Int) -> Double { horizontal ? sizes[i].minY : sizes[i].minX }
            func far(_ i: Int) -> Double { horizontal ? sizes[i].maxY : sizes[i].maxX }
            let byBand = sizes.indices.sorted { near($0) < near($1) }
            var band: [Int] = []
            var limit = -Double.infinity
            order.removeAll(keepingCapacity: true)
            for i in byBand {
                if (source.children[i].item["flexItem"] as? Object)?["ignoreLayout"] as? Bool == true {
                    order.append(i)
                    continue
                }
                if near(i) >= limit {
                    order += band.sorted { start(sizes[$0]) < start(sizes[$1]) }
                    band.removeAll(keepingCapacity: true)
                    limit = far(i)
                } else { limit = min(limit, far(i)) }
                band.append(i)
            }
            order += band.sorted { start(sizes[$0]) < start(sizes[$1]) }
        }
        let alignments: [StackAlignment] = [.leading, .center, .trailing]
        let distributions: [StackDistribution] = [.leading, .center, .trailing, .spaceBetween, .spaceAround, .spaceEvenly]
        func alignment(_ key: String) -> StackAlignment {
            let n = raw[key] as? Int ?? 0
            return alignments.indices.contains(n) ? alignments[n] : .leading
        }
        var layout = StackLayout(axis: horizontal ? .horizontal : .vertical,
            spacing: raw["allGuttersGap"] as? Double ?? 0,
            padding: StackPadding(top: source.item["topPadding"] as? Double ?? 0,
                                  right: source.item["rightPadding"] as? Double ?? 0,
                                  bottom: source.item["bottomPadding"] as? Double ?? 0,
                                  left: source.item["leftPadding"] as? Double ?? 0),
            alignment: alignment("alignItems"))
        let distribution = raw["justifyContent"] as? Int ?? 0
        layout.distribution = distributions.indices.contains(distribution) ? distributions[distribution] : .leading
        if wraps {
            layout.wraps = true
            layout.lineSpacing = raw["crossAxisGutterGap"] as? Double
            let lines = raw["alignContent"] as? Int ?? 0
            layout.lineDistribution = distributions.indices.contains(lines) ? distributions[lines] : .leading
        }
        let original = source.base?.frame.size ?? node.frame.size
        if inferred {
            // A containing background isn't a sibling to advance past.
            let length = horizontal ? original.width : original.height
            let foreground = order.filter { i in
                !(order.count > 1 && start(sizes[i]) <= 0 && end(sizes[i]) >= length)
            }
            guard let first = foreground.first, let last = foreground.last else { return false }
            let gaps = zip(foreground, foreground.dropFirst()).map { start(sizes[$1]) - end(sizes[$0]) }
            guard gaps.allSatisfy({ $0 >= 0 }) else { return false }
            layout.spacing = gaps.first ?? 0
            layout.sizing = .fit
            layout.fitAnchor = alignment("layoutAnchor")
            if instance && (horizontal ? node.frame.width : node.frame.height) != length {
                // An explicitly resized instance is a fixed slot. Distribute
                // its free space according to the master's original anchor.
                layout.sizing = .fixed
                if layout.fitAnchor == .center { layout.distribution = .center }
                if layout.fitAnchor == .trailing { layout.distribution = .trailing }
            }
            layout.preserveCrossPosition = true
            if horizontal { layout.padding = StackPadding(right: length - end(sizes[last]), left: start(sizes[first])) }
            else { layout.padding = StackPadding(top: start(sizes[first]), bottom: length - end(sizes[last])) }
            let included = Set(foreground)
            for i in order where !included.contains(i) {
                var pins = NodeConstraints()
                pins.ignoresStack = true
                node.children[i].constraints = pins
            }
        } else {
            let explicitWidth = instance && node.frame.width != original.width
            let explicitHeight = instance && node.frame.height != original.height
            if source.item[main] as? Int == 1 && !(horizontal ? explicitWidth : explicitHeight) { layout.sizing = .fit }
            layout.fitCrossAxis = source.item[cross] as? Int == 1 && !(horizontal ? explicitHeight : explicitWidth)
        }
        for (position, i) in order.enumerated() {
            let child = source.children[i].item
            let flex = child["flexItem"] as? Object
            var pins = node.children[i].constraints ?? NodeConstraints()
            pins.fixedWidth = child["horizontalSizing"] as? Int != 2
            pins.fixedHeight = child["verticalSizing"] as? Int != 2
            pins.layoutOrder = position
            if wraps && (!pins.fixedWidth || !pins.fixedHeight) { pins.wrapBasis = sizes[i].size }
            if node.children[i].kind == .text && (inferred || child["horizontalSizing"] as? Int == 1) {
                pins.fitsTextWidth = true
            }
            if flex?["ignoreLayout"] as? Bool == true {
                pins.ignoresStack = true
                // An edge-pinned background occupies the whole slot but
                // contributes nothing to the stack's intrinsic size.
                if child["resizingConstraint"] as? Int == 18,
                   sizes[i] == CGRect(origin: .zero, size: original) {
                    pins.pinLeft = true
                    pins.pinRight = true
                    pins.pinTop = true
                    pins.pinBottom = true
                    pins.fixedWidth = false
                    pins.fixedHeight = false
                }
            }
            pins.reservesHiddenSpace = flex?["preserveSpaceWhenHidden"] as? Bool
            node.children[i].constraints = pins
        }
        node.stackLayout = layout
        // The archive already contains solved frames, including subpixel
        // adjustments and hidden spacers. Do not reinterpret them on open.
        guard wraps || reflow || node.frame.size != original else { return true }
        StackLayoutEngine.arrange(&node)
        return true
    }
}
