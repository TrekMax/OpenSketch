import AppKit
import OpenSketchCore

/// Noneditable names let the outline receive mouse-down/drag; only the active editor owns text events.
@MainActor private final class LayerTreeName: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor final class LayerTreeCell: NSTableCellView {
    static let iconCenterX: CGFloat = 9 // 2-point leading inset plus half the 14-point icon.
    private weak var session: EditorSession?
    private var nodeID: UUID?
    private let icon = NSImageView()
    private let name = LayerTreeName(labelWithString: "")
    private let nameHost = NSView()
    private let visibility = NSButton()
    private let lock = NSButton()
    private lazy var nameEnd = nameHost.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5)
    private lazy var eyeEnd = visibility.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5)
    private var visible = true
    private var locked = false
    private var component = false
    private var hovered = false
    private var renameField: NativeSidebarRenameField?
    private var renameID: UUID?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        imageView = icon
        for view in [icon, nameHost, visibility, lock] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            icon.widthAnchor.constraint(equalToConstant: 14),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameHost.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
            nameEnd,
            nameHost.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameHost.heightAnchor.constraint(equalToConstant: 22),
            visibility.widthAnchor.constraint(equalToConstant: 18),
            eyeEnd,
            visibility.centerYAnchor.constraint(equalTo: centerYAnchor),
            lock.widthAnchor.constraint(equalToConstant: 18),
            lock.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            lock.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.cell)
        name.alignment = .left
        name.usesSingleLineMode = true
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for button in [visibility, lock] {
            button.isBordered = false; button.imagePosition = .imageOnly
            button.target = self; button.setButtonType(.momentaryChange)
        }
        visibility.action = #selector(toggleVisibility)
        lock.action = #selector(toggleLock)
        installName(name)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }
    private func installName(_ view: NSView) {
        textField = view as? NSTextField
        nameHost.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        nameHost.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: nameHost.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: nameHost.trailingAnchor),
            view.centerYAnchor.constraint(equalTo: nameHost.centerYAnchor)
        ])
    }
    func configure(item: LayerTreeItem, session: EditorSession, hovered: Bool = false) {
        guard let node = item.node else { return }
        self.session = session; nodeID = node.id
        visible = node.isVisible
        locked = node.isLocked
        component = node.componentDefinitionID != nil
        self.hovered = hovered
        name.font = .systemFont(ofSize: 13, weight: node.kind == .frame && node.stackLayout == nil ? .semibold : .regular)
        name.stringValue = node.name.isEmpty ? node.kind.layerTitle : node.name
        name.setAccessibilityIdentifier("layer.\(node.id)")
        icon.image = NSImage(systemSymbolName: node.layerSymbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: node.kind.layerSymbol, accessibilityDescription: nil)
        name.toolTip = name.stringValue
        visibility.image = NSImage(systemSymbolName: node.isVisible ? "eye" : "eye.slash", accessibilityDescription: nil)
        visibility.setAccessibilityLabel(node.isVisible ? L10n.text("隐藏图层") : L10n.text("显示图层"))
        visibility.setAccessibilityIdentifier("layer.visibility.\(node.id)")
        lock.image = NSImage(systemSymbolName: node.isLocked ? "lock.fill" : "lock.open", accessibilityDescription: nil)
        lock.setAccessibilityLabel(node.isLocked ? L10n.text("解锁图层") : L10n.text("锁定图层"))
        lock.setAccessibilityIdentifier("layer.lock.\(node.id)")
        let edit = session.sidebarRename.flatMap { $0.request.target == .layer(pageID: session.pageID, nodeID: node.id) ? $0 : nil }
        if edit?.request.id != renameID {
            renameField?.finish()
            renameID = edit?.request.id
            renameField = edit.map { NativeSidebarRenameField(session: session, request: $0.request) }
            installName(renameField ?? name)
        }
        setAccessibilityChildren([renameField ?? name, visibility, lock])
        renameField?.refreshLanguage()
        updateControls()
        updateColors()
    }
    func setHovered(_ value: Bool) {
        guard hovered != value else { return }
        hovered = value
        updateControls()
        updateColors()
    }
    private func updateControls() {
        let reveal = (hovered || NSWorkspace.shared.isVoiceOverEnabled) && renameField == nil
        visibility.isHidden = visible && !reveal
        lock.isHidden = !locked && !reveal
        eyeEnd.constant = lock.isHidden ? -5 : -27
        let count = (visibility.isHidden ? 0 : 1) + (lock.isHidden ? 0 : 1)
        nameEnd.constant = -5 - 22 * CGFloat(count)
    }

    override var backgroundStyle: NSView.BackgroundStyle { didSet { updateColors() } }
    private func updateColors() {
        let selected = nodeID.map { session?.selection.contains($0) == true } ?? false
        let tint: NSColor = selected ? .white : .secondaryLabelColor
        name.textColor = selected ? .white : visible ? .labelColor : .secondaryLabelColor
        icon.contentTintColor = selected ? .white : !visible ? .tertiaryLabelColor : component ? .systemPurple : .secondaryLabelColor
        visibility.contentTintColor = tint
        lock.contentTintColor = tint
    }
    @objc private func toggleVisibility() {
        guard let session, let nodeID else { return }
        session.change { $0.updateNode(id: nodeID) { $0.isVisible.toggle() } }
    }
    @objc private func toggleLock() {
        guard let session, let nodeID else { return }
        session.change { $0.updateNode(id: nodeID) { $0.isLocked.toggle() } }
    }
}
