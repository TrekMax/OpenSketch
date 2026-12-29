import AppKit
import Testing
@testable import OpenSketchUI

@MainActor struct ZoomTrackingTests {
    private func slider(_ workspace: DocumentWorkspace) -> ZoomSlider {
        _ = NSApplication.shared
        let control = ZoomSlider(frame: CGRect(x: 0, y: 0, width: 96, height: 32))
        control.bind(to: workspace, zoom: workspace.current.session.zoom)
        return control
    }

    private func send(_ value: Double, to control: ZoomSlider) {
        control.doubleValue = value
        control.sendAction(control.action, to: control.target)
    }

    @Test func dragTracksImmediatelyWithoutRewindingToTheLastDisplayFrame() {
        let workspace = DocumentWorkspace()
        let session = workspace.current.session
        let control = slider(workspace)
        var requested: [CGFloat] = []
        var ended = 0
        var title = ""
        control.percentageDidChange = { title = $0 }
        session.trackCanvasZoom = { requested.append($0) }
        session.endCanvasZoom = { ended += 1 }
        control.setEditing(true)
        control.setEditing(true)
        send(1, to: control)
        send(8, to: control)
        #expect(requested == [2, 256])
        #expect(session.zoom == 1)
        session.zoom = 2
        control.bind(to: workspace, zoom: session.zoom)
        #expect(control.doubleValue == 8)
        #expect(title == "25600%")
        control.setEditing(false)
        control.setEditing(false)
        #expect(ended == 1)

        // A keyboard or accessibility action is a discrete change.
        send(-1, to: control)
        #expect(session.zoom == 0.5)
        #expect(requested == [2, 256])
        #expect(!session.isDirty && !session.canUndo)
    }

    @Test func changingDocumentsDuringTrackingDoesNotSendAnOldValueToTheNewCanvas() {
        let workspace = DocumentWorkspace()
        let first = workspace.current.session
        var ended = 0
        first.trackCanvasZoom = { _ in }
        first.endCanvasZoom = { ended += 1 }
        let control = slider(workspace)
        control.setEditing(true)
        send(1, to: control)
        let second = workspace.newDocument().session
        // AppKit can deliver an action before SwiftUI rebinds the toolbar.
        send(2, to: control)
        control.bind(to: workspace, zoom: second.zoom)
        control.setEditing(false)
        #expect(second.zoom == 1)
        #expect(ended == 1)
        #expect(!control.isEditing && control.doubleValue == 0)
    }

    @Test func aCanvasWithoutContinuousTrackingStillReceivesSliderActions() {
        let workspace = DocumentWorkspace()
        let control = slider(workspace)
        control.setEditing(true)
        send(3, to: control)
        control.setEditing(false)
        #expect(workspace.current.session.zoom == 8)
    }
}
