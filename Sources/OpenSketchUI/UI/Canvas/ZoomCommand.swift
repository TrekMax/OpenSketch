import AppKit

/// Both the toolbar pull-down and View menu resolve the active session
/// when the command runs, even during a document switch.
@MainActor enum ZoomCommand {
    case tool, stepIn, stepOut, actual, fit, selection, frame, center
    case preset(Int)

    private var presentation: (title: String, symbol: String, key: String) {
        switch self {
        case .tool: (L10n.text("缩放"), "magnifyingglass", "z")
        case .stepIn: (L10n.text("放大"), "plus.magnifyingglass", "+")
        case .stepOut: (L10n.text("缩小"), "minus.magnifyingglass", "-")
        case .actual: (L10n.text("实际尺寸"), "1.magnifyingglass", "0")
        case .fit: (L10n.text("适合画布"), "arrow.down.right.and.arrow.up.left", "1")
        case .selection: (L10n.text("选中项"), "rectangle.dashed", "2")
        case .frame: (L10n.text("画框"), "viewfinder", "4")
        case .center: (L10n.text("居中选中项"), "rectangle.inset.filled", "3")
        case .preset(let percent): ("\(percent)%", "", "")
        }
    }

    static func populate(_ menu: NSMenu, target: AnyObject, action: Selector, main: Bool) {
        func add(_ command: ZoomCommand, to parent: NSMenu) {
            let (title, symbol, key) = command.presentation
            let item = parent.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.representedObject = command
            item.target = target
            item.keyEquivalentModifierMask = key == "z" || key.isEmpty ? [] : .command
            if case .actual = command {
                item.image = actualSizeIcon
            } else if !symbol.isEmpty {
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            }
        }
        add(.tool, to: menu)
        menu.addItem(.separator())
        if main { add(.stepIn, to: menu) }
        add(.stepOut, to: menu)
        menu.addItem(.separator())
        for command in [Self.actual, .fit, .selection, .frame] { add(command, to: menu) }
        menu.addItem(.separator())
        add(.center, to: menu)
        menu.addItem(.separator())
        let presets = NSMenu(title: L10n.text("缩放比例"))
        let parent = menu.addItem(withTitle: presets.title, action: nil, keyEquivalent: "")
        parent.image = NSImage(systemSymbolName: "percent", accessibilityDescription: nil)
        parent.submenu = presets
        for percent in [1, 5, 10, 25, 50, 100, 200, 400, 800, 1000, 1600, 3200, 6400, 12800, 25600] {
            add(.preset(percent), to: presets)
        }
    }

    private static let actualSizeIcon: NSImage = {
        let size = NSSize(width: 18, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let label = "1:1" as NSString
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .medium),
                                                        .foregroundColor: NSColor.black]
            let text = label.size(withAttributes: style)
            label.draw(at: CGPoint(x: (rect.width - text.width) / 2, y: (rect.height - text.height) / 2),
                       withAttributes: style)
            return true
        }
        image.isTemplate = true
        return image
    }()

    func validate(_ item: NSMenuItem, session: EditorSession, responder: NSResponder?) -> Bool {
        switch self {
        case .tool:
            // A bare Z must remain available to the field editor and IME.
            return session.activateZoomTool != nil && !(responder is NSText)
        case .stepIn: return session.zoom < CanvasZoomRange.maximum
        case .stepOut: return session.zoom > CanvasZoomRange.minimum
        case .actual: return true
        case .fit: return session.fitCanvas != nil
        case .selection, .center: return session.canZoomToSelection
        case .frame: return session.canZoomToFrame
        case .preset(let percent):
            item.state = abs(session.zoom * 100 - CGFloat(percent)) < 0.0001 ? .on : .off
            return true
        }
    }

    func perform(in session: EditorSession) {
        switch self {
        case .tool: session.activateZoomTool?()
        case .stepIn: session.setZoom(session.zoom * 1.25)
        case .stepOut: session.setZoom(session.zoom * 0.8)
        case .actual: session.setZoom(1)
        case .fit: session.fitCanvas?()
        case .selection: session.zoomToSelection?()
        case .frame: session.zoomToFrame?()
        case .center: session.centerSelection?()
        case .preset(let percent): session.setZoom(CGFloat(percent) / 100)
        }
    }
}
