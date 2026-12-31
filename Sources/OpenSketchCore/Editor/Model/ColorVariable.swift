import Foundation

/// A document color is always a concrete value. Only its uses carry the link.
public struct ColorVariable: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var color: RGBAColor

    public init(id: UUID = UUID(), name: String, color: RGBAColor) {
        self.id = id
        self.name = name
        self.color = color.detached
    }

    public var boundColor: RGBAColor {
        var result = color
        result.variableID = id
        return result
    }
}

extension DesignDocument {
    /// A cached paint may outlive its variable or predate a palette edit.
    public func resolvedColor(_ color: RGBAColor) -> RGBAColor {
        guard let id = color.variableID else { return color }
        return colorVariables.first { $0.id == id }?.boundColor ?? color.detached
    }

    /// Resolve a clipboard fragment against its destination. Keep the last
    /// rendered channels when the destination doesn't own the variable.
    package func resolvingColorVariables(in nodes: [DesignNode], preservingBindings: Bool = true) -> [DesignNode] {
        var palette: [UUID: RGBAColor] = [:]
        if preservingBindings {
            for variable in colorVariables { palette[variable.id] = variable.boundColor }
        }
        var result = nodes
        result.updateBindings { id, color in palette[id] ?? color.detached }
        return result
    }

    package static func snapshot(of page: DesignPage) -> DesignDocument {
        var snapshot = DesignDocument(name: page.name, pages: [page])
        snapshot.pages[0].nodes = snapshot.resolvingColorVariables(in: page.nodes)
        return snapshot
    }

    /// Update linked paints as part of the same transaction as the palette.
    /// Renderers can then use channels directly, without per-frame lookups.
    package mutating func replaceReferences(to id: UUID, with replacement: RGBAColor) {
        replaceColorReferences([id: replacement])
    }

    package mutating func replaceColorReferences(_ palette: [UUID: RGBAColor]) {
        func replace(_ reference: UUID, _ color: RGBAColor) -> RGBAColor {
            palette[reference] ?? color
        }
        for i in pages.indices { pages[i].nodes.updateBindings(replace) }
        for i in componentDefinitions.indices { componentDefinitions[i].root.updateBindings(replace) }
        for i in sharedStyles.indices { sharedStyles[i].style.updateBindings(replace) }
    }
}

private typealias ColorResolution = (UUID, RGBAColor) -> RGBAColor

private extension RGBAColor {
    mutating func updateBinding(_ resolve: ColorResolution) {
        if let variableID { self = resolve(variableID, self) }
    }
}

private extension LinearGradient {
    mutating func updateBindings(_ resolve: ColorResolution) {
        for i in stops.indices where stops[i].color.variableID != nil {
            stops[i].color.updateBinding(resolve)
        }
    }
}

private extension NodeStyle {
    mutating func updateBindings(_ resolve: ColorResolution) {
        fill?.updateBinding(resolve)
        stroke?.updateBinding(resolve)
        linearGradient?.updateBindings(resolve)
        strokeGradient?.updateBindings(resolve)
        for i in 0..<(lowerFills?.count ?? 0) {
            lowerFills?[i].color?.updateBinding(resolve)
            lowerFills?[i].gradient?.updateBindings(resolve)
        }
        for i in 0..<(lowerStrokes?.count ?? 0) {
            lowerStrokes?[i].color?.updateBinding(resolve)
            lowerStrokes?[i].gradient?.updateBindings(resolve)
        }
        for i in 0..<(shadows?.count ?? 0) { shadows?[i].color.updateBinding(resolve) }
        for i in 0..<(contentTints?.count ?? 0) { contentTints?[i].updateBinding(resolve) }
    }
}

private extension Array where Element == DesignNode {
    mutating func updateBindings(_ resolve: ColorResolution) {
        for i in indices { self[i].updateBindings(resolve) }
    }
}

private extension DesignNode {
    mutating func updateBindings(_ resolve: ColorResolution) {
        var paint = style
        paint.updateBindings(resolve)
        if paint != style { style = paint }
        if var primitives = filter?.primitives {
            for i in primitives.indices { primitives[i].color.updateBinding(resolve) }
            filter?.primitives = primitives
        }
        if let mask {
            var nodes = mask.nodes
            nodes.updateBindings(resolve)
            self.mask = .content(region: mask.region, nodes: nodes, alphaOnly: mask.alphaOnly)
        }
        booleanSource?.operands.updateBindings(resolve)
        children.updateBindings(resolve)
    }
}
