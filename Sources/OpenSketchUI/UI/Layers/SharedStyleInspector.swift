import AppKit
import OpenSketchCore
import SwiftUI

struct SharedStyleInspector: View {
    let session: EditorSession
    @State private var presented = false
    @State private var creating = false

    var body: some View {
        let nodes = session.sharedStyleSelection
        let link = nodes.first?.sharedStyleID
        let mixed = nodes.contains { $0.sharedStyleID != link }
        let style = mixed || link == nil ? nil : session.document.sharedStyles.first { $0.id == link }
        let title = if nodes.isEmpty { L10n.text("管理共享样式") }
            else if mixed { L10n.text("混合图层样式") }
            else { style?.name ?? L10n.text(link == nil ? "无图层样式" : "样式已丢失") }
        VStack(spacing: 5) {
            HStack(spacing: 5) {
                Button {
                    creating = false
                    presented = true
                } label: {
                    HStack(spacing: 6) {
                        if let style {
                            SharedStyleThumbnail(style: style.style).frame(width: 19, height: 19)
                        } else {
                            Image(systemName: mixed ? "square.stack.3d.up" : "paintbrush")
                                .foregroundStyle(.secondary)
                        }
                        Text(title).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .modifier(PaintFieldSurface()).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(title)
                .accessibilityIdentifier("inspector.sharedStyle.picker")
                if session.canDetachSharedStyles {
                    DetachSharedStyleButton(session: session).frame(width: 26, height: 26)
                        .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
                } else if session.canCreateSharedStyle {
                    Button {
                        creating = true
                        presented = true
                    } label: {
                        Image(systemName: "plus").frame(width: 26, height: 26)
                            .background(Color(nsColor: EditorPalette.inspectorControl), in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L10n.text("创建共享样式"))
                    .accessibilityLabel(L10n.text("创建共享样式"))
                    .accessibilityIdentifier("inspector.sharedStyle.create")
                }
            }
            if session.canResetSharedStyles {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Circle().fill(Color(nsColor: EditorPalette.accent)).frame(width: 5, height: 5)
                        Text(L10n.text("已修改")).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button(L10n.text("重置")) { session.resetSharedStyles() }
                        .help(L10n.text("重置样式覆盖"))
                        .accessibilityIdentifier("inspector.sharedStyle.reset")
                    if session.canPublishSharedStyle {
                        Button(L10n.text("更新样式")) { session.publishSharedStyle() }
                            .help(L10n.text("同步到其他未修改的图层"))
                            .accessibilityIdentifier("inspector.sharedStyle.publish")
                    }
                }
                .font(.system(size: 10)).buttonStyle(.link).padding(.horizontal, 3)
            }
        }
        .disabled(session.pathInspector != nil || !session.effectDraftIDs.isEmpty)
        .popover(isPresented: $presented, arrowEdge: .leading) {
            SharedStyleLibrary(session: session, route: creating ? .create : .browse)
        }
        .onChange(of: session.selection) { presented = false }
        .onChange(of: session.pageID) { presented = false }
        .onChange(of: session.clipboardScope) { presented = false }
    }
}

private struct DetachSharedStyleButton: NSViewRepresentable {
    let session: EditorSession

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: "", target: context.coordinator, action: #selector(Coordinator.detach))
        button.image = NSImage(systemSymbolName: "square.stack.3d.up.slash", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.setAccessibilityIdentifier("inspector.sharedStyle.detach")
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = { [weak session, ids = session.selection] in
            guard let session, ids == session.selection else { return }
            session.detachSharedStyles()
        }
        button.isEnabled = context.environment.isEnabled && session.canDetachSharedStyles
        button.toolTip = L10n.text("解除关联并保留外观")
        button.setAccessibilityLabel(button.toolTip)
    }

    @MainActor final class Coordinator: NSObject {
        var action: (() -> Void)?
        @objc func detach() { action?() }
    }
}

/// Use the same painter as the canvas so gradients, multiple borders and
/// shadows can be distinguished even when two styles share a top fill.
struct SharedStyleThumbnail: NSViewRepresentable {
    let style: NodeStyle

    func makeNSView(context: Context) -> Swatch { Swatch() }
    func updateNSView(_ view: Swatch, context: Context) { view.style = style }

    final class Swatch: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        var style = NodeStyle() {
            didSet { if oldValue != style { needsDisplay = true } }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let c = NSGraphicsContext.current?.cgContext, !bounds.isEmpty else { return }
            let scale = min(bounds.width, bounds.height) / 60
            let node = DesignNode(kind: .rectangle, frame: CGRect(x: 6, y: 6, width: 48, height: 48), style: style)
            c.saveGState()
            defer { c.restoreGState() }
            c.scaleBy(x: scale, y: scale)
            CanvasRenderer.draw(node, in: c, shadowViewport: CGRect(x: 0, y: 0, width: 60, height: 60))
        }
    }
}
