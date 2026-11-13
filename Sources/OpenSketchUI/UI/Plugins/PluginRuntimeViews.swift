import SwiftUI
import OpenSketchCore

struct PluginTasksView: View {
    @Bindable var model: PluginManagerModel

    var body: some View {
        ScrollView {
          VStack(alignment: .leading, spacing: PreferencesStyle.itemSpacing) {
            HStack {
                Text(L10n.text("任务记录")).font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { Task { await model.refreshRuntime() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).help(L10n.text("刷新"))
            }
            if model.tasks.isEmpty { PreferencesEmptyState(symbol: "clock.arrow.circlepath", title: "暂无任务记录", detail: "导出与同步任务的进度会显示在这里。") }
            ForEach(model.tasks, id: \.task.id) { progress in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(model.items.first { $0.id == progress.task.pluginID }?.manifest.name ?? progress.task.pluginID)
                        Spacer()
                        Text(progress.task.startedAt, style: .time).foregroundStyle(.secondary)
                        Text(taskState(progress.state))
                        if progress.task.cancellable && [.running, .queued].contains(progress.state) {
                            Button(L10n.text("取消")) { Task { await model.cancelTask(progress.task.id) } }
                        }
                    }
                    ProgressView(value: progress.fraction)
                    if let message = progress.message { Text(L10n.text(message)).foregroundStyle(.secondary) }
                    if let error = progress.error { Text(error).foregroundStyle(.red) }
                }.padding(PreferencesStyle.cardInset).background(PreferencesStyle.secondarySurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            }
          }.padding(PreferencesStyle.pageInset)
        }
    }

    private func taskState(_ state: PluginTaskState) -> String {
        let key = switch state {
        case .queued: "等待中"
        case .running: "运行中"
        case .cancelling: "正在取消"
        case .completed: "已完成"
        case .failed: "失败"
        case .cancelled: "已取消"
        }
        return L10n.text(key)
    }
}

struct PluginAuditView: View {
    @Bindable var model: PluginManagerModel

    var body: some View {
          LazyVStack(alignment: .leading, spacing: PreferencesStyle.itemSpacing) {
            Text(L10n.text("操作记录")).font(.system(size: 14, weight: .semibold))
            Text(L10n.text("操作审计与当前文档记录")).font(.caption).foregroundStyle(.secondary)
            if model.auditEvents.isEmpty { PreferencesEmptyState(symbol: "list.bullet.rectangle", title: "暂无审计记录", detail: "插件操作的批准状态与执行结果会显示在这里。") }
            ForEach(Array(model.auditEvents.enumerated()), id: \.offset) { _, event in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(event.pluginID)
                        Spacer()
                        Text(L10n.text(event.approved ? "已批准" : "未执行"))
                    }
                    HStack {
                        Text(event.operation.rawValue)
                        Spacer()
                        Text(event.timestamp, style: .date)
                        Text(event.timestamp, style: .time)
                    }.foregroundStyle(.secondary)
                    if let outcome = event.outcome { Text(outcome).font(.caption) }
                    if let parameters = event.parameters {
                        Text(parameters.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: " · ")).font(.caption).textSelection(.enabled)
                    }
                }.padding(PreferencesStyle.cardInset).background(PreferencesStyle.secondarySurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
            }
           }.accessibilityIdentifier("mcp.operationHistory")
    }
}

struct PluginDevicesView: View {
    @Bindable var model: PluginManagerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PreferencesStyle.itemSpacing) {
                Text(L10n.text("设备预览")).font(.system(size: 14, weight: .semibold))
                Text(L10n.text("本地只读预览；同步当前页面快照。")).font(.caption).foregroundStyle(.secondary)
                Toggle(L10n.text("自动同步编辑"), isOn: $model.automaticPreview).toggleStyle(.checkbox)
                ForEach(model.devices, id: \.device.id) { status in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(status.device.name, systemImage: "display")
                                Spacer()
                                Text(L10n.text(status.device.isConnected ? "已连接" : "已断开"))
                            }
                            HStack {
                                if status.device.isConnected {
                                    Button(L10n.text("断开")) { Task { await model.disconnectDevice(status.device.id) } }
                                    Button(L10n.text("同步当前页面")) { Task { await model.syncDevice(status.device.id) } }
                                        .disabled(model.deviceTasks[status.device.id] != nil)
                                } else {
                                    Button(L10n.text("连接设备")) { Task { await model.connectDevice(status.device.id) } }
                                }
                                if let taskID = model.deviceTasks[status.device.id] {
                                    Button(L10n.text("取消")) { Task { await model.cancelTask(taskID) } }
                                }
                            }
                            if let revision = status.lastRevision {
                                Text(L10n.text("快照版本") + ": " + revision.uuidString).font(.caption).textSelection(.enabled)
                                Text(String(model.previewChanges[status.device.id] ?? 0) + " " + L10n.text("个图层变更")).font(.caption)
                            }
                            if let image = model.previewImages[status.device.id] {
                                Image(nsImage: image).resizable().scaledToFit()
                                    .frame(width: min(300, status.device.size.width), height: min(400, status.device.size.height))
                                    .background(Color.white).border(Color.secondary)
                                    .accessibilityLabel(L10n.text("当前页面预览"))
                            }
                        }.padding(4)
                    }
                }
            }.padding(PreferencesStyle.pageInset)
        }
    }
}
