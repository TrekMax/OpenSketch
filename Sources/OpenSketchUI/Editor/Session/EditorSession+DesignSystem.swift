import Foundation
import OpenSketchCore

extension EditorSession {
    func designSystemEdit(_ edit: (inout DesignDocument) throws -> Void) {
        finishInput?()
        do {
            var candidate = document
            try edit(&candidate)
            _ = try DocumentCodec.encode(candidate)
            change { $0 = candidate }
            reconcilePage()
        } catch { setMessage(.format("文档数据无效：%@", [.error(error)])) }
    }

    func createComponent() {
        guard let node = selected, editable(node.id) else { return }
        designSystemEdit { _ = try $0.makeComponentDefinition(from: node.id, name: node.name) }
    }

    func insertComponent(_ definitionID: UUID) {
        var inserted: UUID?
        designSystemEdit { inserted = try $0.makeComponentInstance(definitionID: definitionID, in: pageID, at: CGPoint(x: 40, y: 40)).id }
        if let inserted, document.node(id: inserted) != nil { selection = [inserted] }
    }
}
