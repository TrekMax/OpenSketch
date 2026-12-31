import SwiftUI
import OpenSketchCore

struct FrameGridInspector: View {
    let session: EditorSession
    let frame: DesignNode?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(FramePreset.all) { preset in
                        Button {
                            session.applyFramePreset(preset, to: frame?.id)
                        } label: {
                            Text(verbatim: "\(preset.id)    \(Int(preset.size.width)) × \(Int(preset.size.height))")
                        }
                    }
                } label: {
                    Label(L10n.text(frame == nil ? "新建预设画框" : "画框预设"), systemImage: "rectangle.split.3x1")
                }
                .accessibilityIdentifier("frame.presets")
                if let frame {
                    Button {
                        session.applyFramePreset(FramePreset(frame.name, size: CGSize(width: frame.frame.height, height: frame.frame.width)), to: frame.id)
                    } label: { Image(systemName: "rotate.right") }
                        .help(L10n.text("交换宽高")).accessibilityIdentifier("frame.swap")
                }
            }
            if let frame {
                HStack {
                    Text(L10n.text("布局网格")).fontWeight(.semibold)
                    Spacer()
                    if frame.layoutGrid != nil {
                        Button { session.showsLayouts.toggle() } label: {
                            Image(systemName: session.showsLayouts ? "eye" : "eye.slash")
                        }.buttonStyle(.plain).help(L10n.text("显示布局网格"))
                    }
                }
                tracks(frame, columns: true)
                tracks(frame, columns: false)
                if let grid = frame.layoutGrid {
                    HStack {
                        ForEach(FrameLayoutGrid.Tint.allCases, id: \.self) { tint in
                            let color: Color = tint == .rose ? .pink : (tint == .green ? .green : .blue)
                            Button { session.editLayoutGrid(frame.id) { $0.tint = tint } } label: {
                                Circle().fill(color).frame(width: 13, height: 13)
                                    .padding(2).overlay(Circle().stroke((grid.tint ?? .rose) == tint ? Color.primary : .clear))
                            }.buttonStyle(.plain)
                                .accessibilityLabel(L10n.text(tint == .rose ? "粉色" : tint == .green ? "绿色" : "蓝色"))
                        }
                        Spacer()
                        Text(L10n.text("不透明度")).foregroundStyle(.secondary)
                        InspectorExpressionField("%", session: session, value: (grid.opacity ?? 0.12) * 100) { value in
                            session.editLayoutGrid(frame.id) { $0.opacity = min(1, max(0, value / 100)) }
                        }.frame(width: 44)
                        Text("%")
                    }
                }
            }
        }.font(.system(size: 11)).controlSize(.small)
    }

    private func tracks(_ frame: DesignNode, columns: Bool) -> some View {
        let key: WritableKeyPath<FrameLayoutGrid, FrameLayoutGrid.Tracks?> = columns ? \.columns : \.rows
        let length = columns ? frame.frame.width : frame.frame.height
        let current = frame.layoutGrid?[keyPath: key]
        return VStack(alignment: .leading, spacing: 4) {
            Toggle(L10n.text(columns ? "列网格" : "行网格"), isOn: Binding(get: { current != nil }, set: { enabled in
                session.editLayoutGrid(frame.id) { $0[keyPath: key] = enabled ? .standard(for: length) : nil }
            })).toggleStyle(InspectorPaintSwitch()).accessibilityIdentifier(columns ? "frame.columns" : "frame.rows")
            if let current {
                HStack(spacing: 6) {
                    field(columns ? "列数" : "行数", Double(current.count), id: frame.id, key: key) { $0.count = Int(min(128, max(1, $1.rounded()))) }
                    field("边距", current.margin, id: frame.id, key: key) { $0.margin = $1 }
                    field("槽宽", current.gutter, id: frame.id, key: key) { $0.gutter = $1 }
                }
                if current.spans(in: length).isEmpty {
                    Text(L10n.text("请减小边距或槽宽")).foregroundStyle(.orange)
                }
            }
        }
    }

    private func field(_ label: String, _ value: Double, id: UUID,
                       key: WritableKeyPath<FrameLayoutGrid, FrameLayoutGrid.Tracks?>,
                       change: @escaping (inout FrameLayoutGrid.Tracks, Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.text(label)).foregroundStyle(.secondary).lineLimit(1)
            InspectorExpressionField(L10n.text(label), session: session, value: value) { next in
                guard next.isFinite else { return }
                session.editLayoutGrid(id) { grid in
                    guard var tracks = grid[keyPath: key] else { return }
                    change(&tracks, min(1e7, max(0, next)))
                    grid[keyPath: key] = tracks
                }
            }.frame(minWidth: 0, maxWidth: .infinity)
        }
    }
}
