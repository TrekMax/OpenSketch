import SwiftUI
import OpenSketchCore

extension EditorSession {
    func setTextSizing(_ mode: TextSizing, nodeID: UUID) {
        guard selection == [nodeID], editable(nodeID), let label = node(nodeID),
              label.kind == .text, mode != label.effectiveTextSizing else { return }
        update(nodeID) { node in
            node.textSizing = mode
            // An SVG baseline run is a single line. Explicit box mode opts it
            // into native multiline shaping, as opposed to clipping a CTLine.
            node.textBaseline = nil
            FontWeights.fit(&node)
        }
    }
}

struct TextSizingControl: View {
    let session: EditorSession
    let node: DesignNode

    var body: some View {
        Picker(L10n.text("文字尺寸"), selection: Binding(
            get: { node.effectiveTextSizing },
            set: { session.setTextSizing($0, nodeID: node.id) }
        )) {
            Text(L10n.text("自动宽度")).tag(TextSizing.autoWidth)
            Text(L10n.text("自动高度")).tag(TextSizing.autoHeight)
            Text(L10n.text("固定尺寸")).tag(TextSizing.fixed)
        }
        .pickerStyle(.segmented).controlSize(.small).labelsHidden()
        .accessibilityLabel(L10n.text("文字尺寸"))
        .accessibilityIdentifier("inspector.textSizing")
    }
}
