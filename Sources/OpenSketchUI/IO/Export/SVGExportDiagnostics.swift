import AppKit
import OpenSketchCore

@MainActor enum SVGExportDiagnostics {
    static func inspect(_ page: DesignPage) -> [PluginDiagnostic] {
        var diagnostics: [PluginDiagnostic] = []
        func visit(_ nodes: [DesignNode]) {
            for node in nodes where node.isVisible {
                if node.kind == .text {
                    if node.textBaseline == nil || node.text.contains("\n") || node.textAlignment != .left {
                        diagnostics.append(PluginDiagnostic(severity: .warning, message: "text-layout: " + L10n.text("SVG 文字排版可能与原生文本框不同。"), nodeID: node.id))
                    }
                    if NSFont(name: node.fontName, size: node.fontSize) == nil {
                        diagnostics.append(PluginDiagnostic(severity: .warning, message: "font-missing: " + node.fontName, nodeID: node.id))
                    }
                }
                if node.componentDefinitionID != nil || node.sharedStyleID != nil || node.stackLayout != nil {
                    diagnostics.append(PluginDiagnostic(severity: .info, message: "editable-metadata: " + L10n.text("SVG 保留当前外观，不保留组件与自动布局关联。"), nodeID: node.id))
                }
                visit(node.children)
                if let mask = node.mask { visit(mask.nodes) }
            }
        }
        visit(page.nodes)
        return diagnostics
    }
}
