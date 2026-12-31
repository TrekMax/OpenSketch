import Foundation
import OpenSketchCore

enum PrototypeMode: Equatable {
    case off, review, hotspot, connect(UUID)

    var isCreating: Bool {
        switch self {
        case .hotspot, .connect: true
        default: false
        }
    }
}

/// Walk the visible tree once in paint order, carrying transforms through
/// nested frames and groups. The canvas, player and HTML use the same targets.
struct PrototypeScene {
    struct Layer {
        let node: DesignNode
        let world: CGAffineTransform
        let enclosingFrameID: UUID?

        var rect: CGRect { CGRect(origin: .zero, size: node.frame.size).applying(world) }

        func contains(_ point: CGPoint) -> Bool {
            abs(world.a * world.d - world.b * world.c) > 1e-12 &&
            CGRect(origin: .zero, size: node.frame.size).contains(point.applying(world.inverted()))
        }
    }

    private(set) var frames = [Layer]()
    private(set) var interactions = [Layer]()
    private(set) var layers = [UUID: Layer]()

    init(_ page: DesignPage) {
        func visit(_ nodes: [DesignNode], parent: CGAffineTransform, frameID: UUID?) {
            for node in nodes where node.isVisible {
                let world = SceneGeometry.localTransform(for: node).concatenating(parent)
                let item = Layer(node: node, world: world, enclosingFrameID: frameID)
                layers[node.id] = item
                if node.kind == .frame && !item.rect.isEmpty { frames.append(item) }
                if node.prototypeLink != nil || node.isPrototypeHotspot == true { interactions.append(item) }
                visit(node.children, parent: world, frameID: node.kind == .frame ? node.id : frameID)
            }
        }
        visit(page.nodes, parent: .identity, frameID: nil)
    }

    func startFrame(explicit: UUID?, selection: UUID?) -> Layer? {
        let selected = selection.flatMap { layers[$0] }
        let candidate = selected?.node.kind == .frame ? selected?.node.id : selected?.enclosingFrameID
        return frames.first { $0.node.id == explicit } ?? frames.first { $0.node.id == candidate } ?? frames.first
    }

    func frame(at point: CGPoint) -> Layer? {
        frames.last { $0.contains(point) && isInsideAncestors(point, of: $0) }
    }

    func interaction(at point: CGPoint) -> Layer? {
        interactions.last { $0.node.prototypeLink != nil && $0.contains(point) && isInsideAncestors(point, of: $0) }
    }

    private func isInsideAncestors(_ point: CGPoint, of layer: Layer) -> Bool {
        var id = layer.enclosingFrameID
        while let next = id, let frame = layers[next] {
            if frame.node.clipsContent && !frame.contains(point) { return false }
            id = frame.enclosingFrameID
        }
        return true
    }
}

extension EditorSession {
    func beginPrototype(hotspot: Bool = false) {
        finishInput?()
        tool = .select
        if hotspot || selection.isEmpty {
            selection = []
            prototypeMode = .hotspot
        } else if let source = selected, editable(source.id) {
            prototypeMode = .connect(source.id)
        }
    }

    func drawPrototypeHotspot(from start: CGPoint, to end: CGPoint) {
        defer { if prototypeMode == .hotspot { prototypeMode = .review } }
        let parent = PrototypeScene(page).frame(at: start)
        if let parent, !editable(parent.node.id) || parent.node.stackLayout != nil {
            setMessage(.key("请在未锁定且未启用堆栈的画板内绘制热点"))
            return
        }
        let local = parent?.world.inverted() ?? .identity
        let a = start.applying(local), b = end.applying(local)
        var rect = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
        if let parent { rect = rect.intersection(CGRect(origin: .zero, size: parent.node.frame.size)) }
        guard !rect.isEmpty, rect.width * zoom >= 2, rect.height * zoom >= 2 else { return }
        let clear = RGBAColor(red: 0, green: 0, blue: 0, alpha: 0)
        var node = DesignNode(name: L10n.text("热点"), kind: .rectangle, frame: rect, style: NodeStyle(fill: clear))
        node.isPrototypeHotspot = true
        change { draft in
            try? draft.insertNode(node, into: pageID, parentID: parent?.node.id)
        }
        guard self.node(node.id) != nil else { return }
        selection = [node.id]
        prototypeMode = .connect(node.id)
    }

    func connectPrototype(_ source: UUID, to page: UUID, frame: UUID? = nil, back: Bool = false) {
        guard editable(source), let target = document.pages.first(where: { $0.id == page }) else { return }
        if let frame {
            guard frame != source, PrototypeScene(target).frames.contains(where: { $0.node.id == frame }) else { return }
        }
        update(source) { node in
            var link = node.prototypeLink ?? PrototypeLink(targetPageID: page)
            link.targetPageID = page
            link.targetFrameID = back ? nil : frame
            link.goesBack = back ? true : nil
            if back || frame == nil { link.overlay = nil }
            node.prototypeLink = link
        }
        prototypeMode = .review
    }

    func setPrototypeStart(_ id: UUID?) {
        if let id, node(id)?.kind != .frame || !editable(id) { return }
        change { draft in
            guard let index = draft.pages.firstIndex(where: { $0.id == pageID }) else { return }
            draft.pages[index].prototypeStartFrameID = id
        }
    }
}
