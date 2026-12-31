import Foundation
import OpenSketchCore

struct PrototypeDestination: Hashable {
    let page: UUID
    var frame: UUID?
}

struct PrototypePlayback {
    let document: DesignDocument
    let start: PrototypeDestination
    private(set) var current: PrototypeDestination
    private(set) var history: [PrototypeDestination] = []
    private(set) var transition = PrototypeTransition.instant
    private(set) var screen: DesignPage
    private(set) var scene: PrototypeScene
    private(set) var screenBounds: CGRect

    init(document: DesignDocument, page: DesignPage, selection: UUID?) {
        self.document = document
        let scene = PrototypeScene(page)
        let selected = selection.flatMap { scene.layers[$0] }
        let selectedFrame = selected?.node.kind == .frame ? selected?.node.id : selected?.enclosingFrameID
        let startFrame = scene.frames.first { $0.node.id == page.prototypeStartFrameID }?.node.id
        let frame = startFrame ?? selectedFrame ?? scene.frames.first?.node.id
        start = PrototypeDestination(page: page.id, frame: frame)
        current = start
        self.screen = page
        self.scene = scene
        screenBounds = CGRect(origin: .zero, size: page.size)
        _ = show(start, remember: false)
    }

    @discardableResult
    mutating func show(_ destination: PrototypeDestination, transition: PrototypeTransition = .instant, remember: Bool = true) -> Bool {
        guard var page = document.pages.first(where: { $0.id == destination.page }) else { return false }
        var bounds = CGRect(origin: .zero, size: page.size)
        if let frame = destination.frame {
            guard let layer = PrototypeScene(page).frames.first(where: { $0.node.id == frame }) else { return false }
            page.nodes = [SceneGeometry.settingLocalTransform(layer.world, on: layer.node)]
            page.name = layer.node.name
            bounds = layer.rect
        }
        if remember && current != destination { history.append(current) }
        self.transition = transition
        current = destination
        screen = page
        scene = PrototypeScene(page)
        screenBounds = bounds
        return true
    }

    @discardableResult mutating func back() -> Bool {
        guard let target = history.popLast() else { return false }
        return show(target, remember: false)
    }

    mutating func restart() {
        history.removeAll()
        show(start, remember: false)
    }

    @discardableResult mutating func tap(at point: CGPoint) -> Bool {
        guard screenBounds.contains(point), let link = scene.link(at: point) else { return false }
        if link.goesBack == true { return back() }
        return show(PrototypeDestination(page: link.targetPageID, frame: link.targetFrameID), transition: link.transition)
    }
}
