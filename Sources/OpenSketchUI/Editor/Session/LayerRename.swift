import Foundation
import OpenSketchCore
import SwiftUI

struct LayerRenameRequest: Identifiable {
    let id = UUID()
    let documentID: UUID
    let pageID: UUID
    let targets: [Target]

    struct Target: Equatable, Identifiable {
        let id: UUID
        let name: String
        let size: CGSize
    }

    @MainActor init(session: EditorSession) {
        documentID = session.document.id
        pageID = session.pageID
        var result: [Target] = []
        func visit(_ nodes: [DesignNode]) {
            for node in nodes.reversed() {
                if session.selection.contains(node.id) {
                    result.append(Target(id: node.id, name: node.name, size: node.frame.size))
                }
                visit(node.children)
            }
        }
        visit(session.page.nodes)
        targets = result
    }
}

struct LayerRenamePattern {
    var template = "{name} {nn}"
    var find = ""
    var replacement = ""
    var start = 1
    var step = 1
    var descending = false

    // Check the entire range even when only the first six names are on screen.
    func numberingError(count: Int) -> String? {
        guard (0...999999).contains(start) else { return "起始编号须为 0 至 999999 的整数。" }
        guard step > 0 else { return "步进须为正整数。" }
        guard count <= 1 || step <= (Int.max - start) / (count - 1) else { return "编号过大，请减小步进。" }
        return nil
    }

    private func dimension(_ value: CGFloat) -> String {
        // Names must stay stable across language or region changes.
        Double(value).formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(0...4)))
    }

    func name(for item: LayerRenameRequest.Target, index: Int, count: Int) throws -> String {
        if let problem = numberingError(count: count) { throw EditorError.invalid(problem) }
        guard index >= 0, index < count,
              template.utf8.count <= 1024, find.utf8.count <= 1024, replacement.utf8.count <= 1024 else {
            throw EditorError.invalid("名称过长，请缩短后重试。")
        }
        let number = start + (descending ? count - index - 1 : index) * step
        var numbered = template.replacingOccurrences(of: "{n}", with: String(number))
            .replacingOccurrences(of: "{nn}", with: String(format: "%02lld", Int64(number)))
            .replacingOccurrences(of: "{nnn}", with: String(format: "%03lld", Int64(number)))
        if numbered.contains("{w}") {
            numbered = numbered.replacingOccurrences(of: "{w}", with: dimension(item.size.width))
        }
        if numbered.contains("{h}") {
            numbered = numbered.replacingOccurrences(of: "{h}", with: dimension(item.size.height))
        }
        // Bound substitutions before allocating the expanded name.
        let slots = numbered.components(separatedBy: "{name}").count - 1
        let multiplier = find.isEmpty ? 1 : max(1, (replacement.utf8.count + find.utf8.count - 1) / find.utf8.count)
        guard slots * item.name.utf8.count * multiplier <= DocumentCodec.maximumStringBytes else {
            throw EditorError.invalid("名称过长，请缩短后重试。")
        }
        let source = find.isEmpty || slots == 0 ? item.name : item.name.replacingOccurrences(of: find, with: replacement, options: .literal)
        let result = numbered.replacingOccurrences(of: "{name}", with: source)
        return try EditorSession.validatedLayerName(result)
    }
}

extension EditorSession {
    func startLayerBatchRename() {
        finishInput?()
        let request = LayerRenameRequest(session: self)
        guard request.targets.count > 1 else { return }
        layerBrowser.batch = request
    }

    func commitLayerRename(_ request: LayerRenameRequest, pattern: LayerRenamePattern) throws {
        finishInput?()
        guard request.documentID == document.id, request.pageID == pageID,
              request.targets == LayerRenameRequest(session: self).targets,
              let index = document.pages.firstIndex(where: { $0.id == pageID }) else {
            throw EditorError.invalid("所选图层已更改，请重新打开批量重命名。")
        }
        var changes = [UUID: String]()
        var bytes = 0
        for (i, item) in request.targets.enumerated() {
            let name = try pattern.name(for: item, index: i, count: request.targets.count)
            bytes += name.utf8.count
            guard bytes <= DocumentCodec.maximumDataBytes else { throw EditorError.invalid("名称过长，请缩短后重试。") }
            if name != item.name { changes[item.id] = name }
        }
        guard !changes.isEmpty else { return }
        var candidate = document
        func rename(_ nodes: inout [DesignNode]) {
            for i in nodes.indices {
                if let name = changes[nodes[i].id] { nodes[i].name = name }
                if !nodes[i].children.isEmpty { rename(&nodes[i].children) }
            }
        }
        rename(&candidate.pages[index].nodes)
        editValidation = try editValidation?.checking(candidate) ?? DocumentCodec.EditValidation(validating: candidate)
        history.begin(document: document)
        document = candidate
        history.commit(document: candidate)
    }
}
