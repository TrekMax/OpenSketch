import AppKit
import SwiftUI
import Observation

/// Keep the workspace here: a toolbar outlives each document's canvas/session.
struct ZoomControlView: View {
    @Bindable var workspace: DocumentWorkspace

    var body: some View {
        let session = workspace.current.session
        ZoomControlsHost(workspace: workspace, zoom: session.zoom)
            .environment(\.locale, LanguageSettings.shared.locale)
            .frame(width: 192, height: 32)
    }
}

private struct ZoomControlsHost: NSViewRepresentable {
    @Environment(\.locale) private var locale
    let workspace: DocumentWorkspace
    let zoom: CGFloat

    func makeNSView(context: Context) -> ZoomControls {
        let controls = ZoomControls(frame: .zero)
        controls.bind(to: workspace, zoom: zoom)
        return controls
    }

    func updateNSView(_ controls: ZoomControls, context: Context) {
        _ = locale
        controls.bind(to: workspace, zoom: zoom)
    }

    static func dismantleNSView(_ controls: ZoomControls, coordinator: ()) {
        controls.slider.setEditing(false)
    }
}

/// Native controls share the slider's observation so the persistent percentage
/// and drag feedback always show the same value, including same-runloop changes.
@MainActor private final class ZoomControls: NSView {
    let slider = ZoomSlider(frame: .zero)
    private let zoomMenu = ZoomMenuButton(frame: .zero, pullsDown: true)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(slider)
        addSubview(zoomMenu)
        slider.translatesAutoresizingMaskIntoConstraints = false
        zoomMenu.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            slider.leadingAnchor.constraint(equalTo: leadingAnchor),
            slider.widthAnchor.constraint(equalToConstant: 96),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),
            zoomMenu.leadingAnchor.constraint(equalTo: slider.trailingAnchor, constant: 8),
            zoomMenu.trailingAnchor.constraint(equalTo: trailingAnchor),
            zoomMenu.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        slider.percentageDidChange = { [weak zoomMenu] percentage in
            zoomMenu?.title = percentage
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    func bind(to workspace: DocumentWorkspace, zoom: CGFloat) {
        zoomMenu.workspace = workspace
        zoomMenu.refreshLanguage()
        slider.setAccessibilityLabel(L10n.text("缩放"))
        slider.toolTip = L10n.text("画布缩放")
        slider.bind(to: workspace, zoom: zoom)
    }
}

@MainActor private final class ZoomMenuButton: NSPopUpButton, NSMenuItemValidation {
    weak var workspace: DocumentWorkspace?
    private var language: String?

    override init(frame buttonFrame: NSRect, pullsDown flag: Bool) {
        super.init(frame: buttonFrame, pullsDown: flag)
        isBordered = false
        font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        setAccessibilityIdentifier("view.zoomMenu")
        refreshLanguage()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    func refreshLanguage() {
        let identifier = L10n.locale.identifier
        guard language != identifier else { return }
        language = identifier
        setAccessibilityLabel(L10n.text("缩放比例"))
        toolTip = L10n.text("缩放比例与画布适合")
        let menu = NSMenu()
        // The first item supplies the persistent percentage, not a command.
        menu.addItem(withTitle: title.isEmpty ? "100%" : title, action: nil, keyEquivalent: "")
        ZoomCommand.populate(menu, target: self, action: #selector(performZoom(_:)), main: false)
        self.menu = menu
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let command = item.representedObject as? ZoomCommand,
              let session = workspace?.current.session else { return true }
        return command.validate(item, session: session, responder: window?.firstResponder)
    }

    @objc private func performZoom(_ item: NSMenuItem) {
        guard let session = workspace?.current.session else { return }
        (item.representedObject as? ZoomCommand)?.perform(in: session)
    }
}

/// NSSlider supplies native continuous tracking; a nonactivating child panel lets
/// feedback escape the compact toolbar without taking focus or intercepting drag.
@MainActor final class ZoomSlider: NSSlider {
    private var onChange: ((CGFloat) -> Void)?
    var percentageDidChange: ((String) -> Void)?
    private var documentID: UUID?
    private weak var workspace: DocumentWorkspace?
    private weak var trackingSession: EditorSession?
    private var mouseDownDocumentID: UUID?
    private(set) var isEditing = false
    private(set) var percentagePanel: NSPanel?
    private let percentageLabel = NSTextField(labelWithString: "100%")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        cell = ZoomSliderCell()
        minValue = log2(Double(CanvasZoomRange.minimum))
        maxValue = log2(Double(CanvasZoomRange.maximum))
        isContinuous = true
        target = self
        action = #selector(valueChanged(_:))
        setAccessibilityIdentifier("view.zoomSlider")
        setAccessibilityLabel(L10n.text("缩放"))
        toolTip = L10n.text("画布缩放")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    func bind(to workspace: DocumentWorkspace, zoom: CGFloat) {
        if self.workspace !== workspace {
            self.workspace = workspace
            observeZoom(in: workspace)
        } else {
            configure(zoom: zoom, documentID: workspace.currentID) { [weak workspace] value in
                workspace?.current.session.setZoom(value)
            }
        }
    }

    private func observeZoom(in workspace: DocumentWorkspace) {
        // Native tracking mutates the slider before SwiftUI renders. Observe the
        // model too, so a zoom that returns to its last rendered value still syncs.
        withObservationTracking {
            configure(zoom: workspace.current.session.zoom, documentID: workspace.currentID) { [weak workspace] value in
                workspace?.current.session.setZoom(value)
            }
        } onChange: { [weak self, weak workspace] in
            Task { @MainActor in
                guard let self, let workspace, self.workspace === workspace else { return }
                self.observeZoom(in: workspace)
            }
        }
    }

    func configure(zoom: CGFloat, documentID: UUID, onChange: @escaping (CGFloat) -> Void) {
        if self.documentID != documentID { setEditing(false) }
        self.documentID = documentID
        self.onChange = onChange
        // During tracking the thumb can be ahead of the last display-link tick.
        guard trackingSession == nil else { return }
        doubleValue = log2(Double(CanvasZoomRange.clamp(zoom)))
        updatePercentage()
    }

    override func accessibilityValue() -> Any? { percentage }

    private var percentage: String { "\(Int((exp2(doubleValue) * 100).rounded()))%" }

    @objc private func valueChanged(_ sender: NSSlider) {
        // A tab switch can rebind the toolbar while AppKit is still delivering
        // actions from the previous document's mouse tracking loop.
        if let workspace, (isEditing && documentID != workspace.currentID)
            || (mouseDownDocumentID != nil && mouseDownDocumentID != workspace.currentID) {
            setEditing(false)
            bind(to: workspace, zoom: workspace.current.session.zoom)
            return
        }
        let zoom = CGFloat(exp2(doubleValue))
        if isEditing, let session = workspace?.current.session, let track = session.trackCanvasZoom {
            trackingSession = session
            track(zoom)
        } else {
            onChange?(zoom)
        }
        updatePercentage()
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownDocumentID = workspace?.currentID
        setEditing(true)
        defer {
            mouseDownDocumentID = nil
            setEditing(false)
        }
        super.mouseDown(with: event)
    }

    func setEditing(_ editing: Bool) {
        guard editing != isEditing else { return }
        isEditing = editing
        if editing { showPercentage(); return }
        let session = trackingSession
        trackingSession = nil
        session?.endCanvasZoom?()
        if let panel = percentagePanel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }

    private func updatePercentage() {
        percentageLabel.stringValue = percentage
        percentageDidChange?(percentage)
        if isEditing { positionPercentage() }
    }

    private func showPercentage() {
        guard let window else { return }
        let panel: NSPanel
        if let existing = percentagePanel { panel = existing }
        else {
            panel = ZoomPercentagePanel(contentRect: CGRect(x: 0, y: 0, width: 84, height: 30),
                                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = true
            let background = NSVisualEffectView(frame: CGRect(origin: .zero, size: panel.frame.size))
            background.material = .popover
            background.state = .active
            background.wantsLayer = true
            background.layer?.cornerRadius = 7
            background.layer?.masksToBounds = true
            percentageLabel.frame = background.bounds.insetBy(dx: 4, dy: 6)
            percentageLabel.alignment = .center
            percentageLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            background.addSubview(percentageLabel)
            panel.contentView = background
            percentagePanel = panel
        }
        panel.appearance = effectiveAppearance
        updatePercentage()
        if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    private func positionPercentage() {
        guard let window, let panel = percentagePanel else { return }
        let rect = window.convertToScreen(convert(bounds, to: nil))
        panel.setFrameOrigin(CGPoint(x: rect.midX - panel.frame.width / 2, y: rect.minY - panel.frame.height - 4))
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if window !== newWindow { setEditing(false) }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(endZoomTracking(_:)), name: name, object: window)
            }
        }
    }

    @objc private func endZoomTracking(_ notification: Notification) { setEditing(false) }
}

@MainActor private final class ZoomSliderCell: NSSliderCell {
    override func startTracking(at startPoint: NSPoint, in controlView: NSView) -> Bool {
        let started = super.startTracking(at: startPoint, in: controlView)
        if started { (controlView as? ZoomSlider)?.setEditing(true) }
        return started
    }

    override func stopTracking(last lastPoint: NSPoint, current stopPoint: NSPoint,
                               in controlView: NSView, mouseIsUp flag: Bool) {
        super.stopTracking(last: lastPoint, current: stopPoint, in: controlView, mouseIsUp: flag)
        (controlView as? ZoomSlider)?.setEditing(false)
    }
}

@MainActor private final class ZoomPercentagePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
