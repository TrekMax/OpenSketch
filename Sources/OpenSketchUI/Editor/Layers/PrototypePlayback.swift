import Foundation
import OpenSketchCore

struct PrototypeDestination: Hashable {
    let page: UUID
    var frame: UUID?
}

struct PrototypeScreen {
    let destination: PrototypeDestination
    let page: DesignPage
    let scene: PrototypeScene
    let bounds: CGRect

    init(page: DesignPage, scene: PrototypeScene, frame: PrototypeScene.Layer?) {
        destination = PrototypeDestination(page: page.id, frame: frame?.node.id)
        if let frame {
            var isolated = page
            isolated.nodes = [SceneGeometry.settingLocalTransform(frame.world, on: frame.node)]
            isolated.name = frame.node.name
            self.page = isolated
            self.scene = PrototypeScene(isolated)
            bounds = frame.rect
        } else {
            self.page = page
            self.scene = scene
            bounds = CGRect(origin: .zero, size: page.size)
        }
    }
}

/// Keep all hit testing in the base screen's world coordinates, including
/// frames whose origins are negative or whose parent applies a transform.
struct PresentedOverlay {
    let source: UUID
    let screen: PrototypeScreen
    let options: PrototypeOverlay
    let bounds: CGRect

    init(source: UUID, screen: PrototypeScreen, options: PrototypeOverlay, in base: CGRect) {
        self.source = source
        self.screen = screen
        self.options = options
        let scale = min(1, base.width / screen.bounds.width, base.height / screen.bounds.height)
        let size = CGSize(width: screen.bounds.width * scale, height: screen.bounds.height * scale)
        let space = CGRect(x: base.minX, y: base.minY, width: base.width - size.width, height: base.height - size.height)
        bounds = CGRect(origin: options.anchor.point(in: space), size: size)
    }

    func interaction(at point: CGPoint) -> PrototypeScene.Layer? {
        guard bounds.contains(point) else { return nil }
        let scale = screen.bounds.width / bounds.width
        return screen.scene.interaction(at: CGPoint(x: screen.bounds.minX + (point.x - bounds.minX) * scale,
                                                    y: screen.bounds.minY + (point.y - bounds.minY) * scale))
    }
}

struct PrototypePlayback {
    let document: DesignDocument
    let start: PrototypeDestination
    private(set) var base: PrototypeScreen
    private(set) var overlay: PresentedOverlay?
    private var hoverSource: UUID?
    private(set) var history: [PrototypeDestination] = []
    private(set) var transition = PrototypeTransition.instant
    private(set) var duration = PrototypeDuration.regular
    var current: PrototypeDestination { base.destination }
    var screen: DesignPage { base.page }
    var screenBounds: CGRect { base.bounds }
    var canGoBack: Bool { overlay != nil || !history.isEmpty }

    init(document: DesignDocument, page: DesignPage, selection: UUID?) {
        self.document = document
        let scene = PrototypeScene(page)
        let frame = scene.startFrame(explicit: page.prototypeStartFrameID, selection: selection)
        base = PrototypeScreen(page: page, scene: scene, frame: frame)
        start = base.destination
    }

    private func resolve(_ destination: PrototypeDestination) -> PrototypeScreen? {
        guard let page = document.pages.first(where: { $0.id == destination.page }) else { return nil }
        let scene = PrototypeScene(page)
        let frame = scene.frames.first { $0.node.id == destination.frame }
        guard destination.frame == nil || frame != nil else { return nil }
        return PrototypeScreen(page: page, scene: scene, frame: frame)
    }

    @discardableResult mutating func back() -> Bool {
        transition = .instant
        if overlay != nil {
            overlay = nil
            return true
        }
        guard let target = history.last, let previous = resolve(target) else { return false }
        history.removeLast()
        hoverSource = nil
        base = previous
        return true
    }

    mutating func restart() {
        history.removeAll()
        hoverSource = nil
        overlay = nil
        transition = .instant
        if let first = resolve(start) { base = first }
    }

    @discardableResult mutating func tap(at point: CGPoint) -> Bool {
        if let overlay {
            guard overlay.options.trigger == .tap else { return false }
            guard overlay.bounds.contains(point) else {
                return overlay.options.closeOutside && back()
            }
            return activate(overlay.interaction(at: point), trigger: .tap)
        }
        guard screenBounds.contains(point) else { return false }
        return activate(base.scene.interaction(at: point), trigger: .tap)
    }

    /// Hover and press are momentary. Hit-test the original trigger even if
    /// the newly presented panel covers it, avoiding a show/hide loop.
    @discardableResult mutating func hover(at point: CGPoint?) -> Bool {
        if let overlay, overlay.options.trigger != .hover { return false }
        let layer = point.flatMap { screenBounds.contains($0) ? base.scene.interaction(at: $0) : nil }
        // A manually dismissed hover stays dismissed until the next entry.
        let next = layer?.node.prototypeLink?.overlay?.trigger == .hover ? layer?.node.id : nil
        if next == hoverSource { return false }
        hoverSource = next
        if overlay != nil { back() }
        if next != nil { _ = activate(layer, trigger: .hover) }
        return true
    }

    @discardableResult mutating func press(at point: CGPoint) -> Bool {
        guard overlay == nil, screenBounds.contains(point) else { return false }
        return activate(base.scene.interaction(at: point), trigger: .press)
    }

    @discardableResult mutating func release() -> Bool {
        overlay?.options.trigger == .press && back()
    }

    private mutating func activate(_ layer: PrototypeScene.Layer?, trigger: PrototypeOverlay.Trigger) -> Bool {
        guard let layer, let link = layer.node.prototypeLink, (link.overlay?.trigger ?? .tap) == trigger else {
            return false
        }
        if link.goesBack == true { return back() }
        let destination = PrototypeDestination(page: link.targetPageID, frame: link.targetFrameID)
        guard let target = resolve(destination) else { return false }
        if let options = link.overlay {
            guard destination.frame != nil, !screenBounds.isEmpty else { return false }
            overlay = PresentedOverlay(source: layer.node.id, screen: target, options: options, in: screenBounds)
        } else {
            overlay = nil
            hoverSource = nil
            if current != destination { history.append(current) }
            base = target
        }
        transition = link.transition
        duration = link.duration ?? .regular
        return true
    }
}
