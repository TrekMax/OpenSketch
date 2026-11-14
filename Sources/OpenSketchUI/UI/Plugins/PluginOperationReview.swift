import AppKit
import SwiftUI
import OpenSketchCore
import UniformTypeIdentifiers

@MainActor @Observable final class PluginOperationReview {
    struct Pending: Identifiable {
        var id: UUID { plan.id }
        let plan: PluginOperationPlan
        let original: DesignDocument
        let candidate: DesignDocument
        let session: EditorSession
        var changedNodes: Int {
            let before = original.pages.flatMap { SceneGeometry.traversal(in: $0) }
            let after = candidate.pages.flatMap { SceneGeometry.traversal(in: $0) }
            let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
            let new = Dictionary(uniqueKeysWithValues: after.map { ($0.id, $0) })
            return Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }.count
        }
        var differences: [String] {
            let before = Dictionary(uniqueKeysWithValues: original.pages.flatMap { SceneGeometry.traversal(in: $0) }.map { ($0.id, $0) })
            let after = Dictionary(uniqueKeysWithValues: candidate.pages.flatMap { SceneGeometry.traversal(in: $0) }.map { ($0.id, $0) })
            return Set(before.keys).union(after.keys).sorted { $0.uuidString < $1.uuidString }.compactMap { id in
                let old = before[id], new = after[id]
                guard old != new else { return nil }
                func summary(_ node: DesignNode?) -> String {
                    guard let node else { return "∅" }
                    return "\(node.name) [\(node.kind.rawValue)] (\(node.frame.minX), \(node.frame.minY), \(node.frame.width) × \(node.frame.height)) \(node.text)"
                }
                return "\(id.uuidString)\n\(summary(old)) → \(summary(new))"
            }
        }
    }
    var pending: [Pending] = []
    var outcomes: [UUID: String] = [:]
    var error: String?
    var audit: [PluginAuditEvent] = []
    let auditURL: URL
    static var manifest: PluginManifest { BuiltInPluginRegistry.manifest(id: "org.opensketch.operation.local")! }

    init(auditURL: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("OpenSketch/operation-audit.json")) {
        self.auditURL = auditURL
        if let data = try? Data(contentsOf: auditURL), let events = try? JSONDecoder().decode([PluginAuditEvent].self, from: data) { audit = events }
    }

    func propose(_ plan: PluginOperationPlan, session: EditorSession) throws {
        guard plan.operations.count <= 256, !plan.operations.isEmpty, pending.count < 32,
              outcomes[plan.id] == nil, !pending.contains(where: { $0.id == plan.id }) else {
            throw EditorError.invalid("操作计划无效或已处理。")
        }
        session.finishInput?()
        let original = session.publishedDocument
        let result = try PluginOperationExecutor.execute(plan, on: original, plugin: Self.manifest, approved: true)
        pending.append(Pending(plan: plan, original: original, candidate: result.document, session: session))
        outcomes[plan.id] = "pendingApproval"
    }

    func settle(_ id: UUID, approved: Bool, enabled: Bool) {
        guard let item = pending.first(where: { $0.id == id }) else { return }
        item.session.finishInput?()
        let stale = item.original != item.session.publishedDocument
        let accepted = approved && enabled && !stale
        let start = item.session.pluginAuditEvents.count
        let committed = item.session.applyPluginPlan(item.plan, plugin: Self.manifest, approved: accepted)
        let outcome = committed ? "committed" : stale ? "stale" : "rejected"
        outcomes[id] = outcome
        audit.append(contentsOf: item.session.pluginAuditEvents.dropFirst(start))
        if audit.count > 10_000 { audit.removeFirst(audit.count - 10_000) }
        do {
            try FileManager.default.createDirectory(at: auditURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(audit).write(to: auditURL, options: .atomic)
        } catch { self.error = L10n.errorDescription(error) }
        pending.removeAll { $0.id == id }
        if stale { error = L10n.text("文档已改变，请重新生成操作计划。") }
    }

    func importPlan(session: EditorSession?) {
        guard let session else { return }
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 1024 * 1024 else { throw EditorError.invalid("操作计划超过大小限制。") }
            try propose(JSONDecoder().decode(PluginOperationPlan.self, from: Data(contentsOf: url)), session: session)
            error = nil
        } catch { self.error = L10n.errorDescription(error) }
    }
}

struct PluginOperationReviewView: View {
    @Bindable var model: PluginManagerModel
    var body: some View {
          VStack(alignment: .leading, spacing: PreferencesStyle.itemSpacing) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L10n.text("操作计划")).font(.system(size: 14, weight: .semibold))
                    Text(L10n.text("MCP 修改请求必须在此预览并批准。")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.text("导入操作计划…")) { model.operationReview.importPlan(session: model.currentSession()) }
            }
            if let error = model.operationReview.error { Text(error).foregroundStyle(.red) }
            if model.operationReview.pending.isEmpty {
                PreferencesEmptyState(symbol: "sparkles", title: "暂无待批准的计划", detail: "连接 AI 客户端或导入计划后，在此查看变更。")
            }
            ForEach(model.operationReview.pending) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.plan.source).font(.headline)
                    Text(item.original.name + " · " + String(item.changedNodes) + " " + L10n.text("个图层变更"))
                    ForEach(item.differences, id: \.self) { difference in
                        Text(difference).font(.caption).textSelection(.enabled)
                    }
                    ForEach(Array(item.plan.operations.enumerated()), id: \.offset) { _, operation in
                        Text(operation.kind.rawValue + " " + operation.nodeIDs.map(\.uuidString).joined(separator: ", ")).font(.caption)
                        Text(operation.parameters.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: " · ")).textSelection(.enabled)
                    }
                    HStack {
                        Button(L10n.text("批准并执行")) { model.settlePlan(item.id, approved: true) }
                        Button(L10n.text("拒绝")) { model.settlePlan(item.id, approved: false) }
                    }
                }.padding(PreferencesStyle.cardInset).frame(maxWidth: .infinity, alignment: .leading)
                    .background(PreferencesStyle.secondarySurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            }
            if !model.operationReview.outcomes.isEmpty {
              DisclosureGroup(L10n.text("处理记录")) {
            ForEach(model.operationReview.outcomes.keys.sorted { $0.uuidString < $1.uuidString }, id: \.self) { id in
                Text(id.uuidString + " · " + (model.operationReview.outcomes[id] ?? "")).font(.caption).foregroundStyle(.secondary)
            }
              }
            }
          }.accessibilityIdentifier("mcp.operationPlans")
    }
}
