import SwiftUI

struct SVGImportReportButton: View {
    let diagnostics: [SVGImportDiagnostic]
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            Label(L10n.format("SVG 提示 (%d)", diagnostics.count), systemImage: "exclamationmark.triangle")
        }
        .accessibilityIdentifier("svg.importReport")
        .sheet(isPresented: $isPresented) {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.text("SVG 导入报告")).font(.headline)
                Text(L10n.text("以下内容未完整导入，请对照源文件检查。"))
                    .font(.callout).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(diagnostics) { diagnostic in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(description(diagnostic.code)).fontWeight(.medium)
                                Text("<\(diagnostic.element)> · \(diagnostic.feature)")
                                if let id = diagnostic.sourceID { Text("id: \(id)") }
                                Text(L10n.format("第 %d 行", diagnostic.line)).foregroundStyle(.secondary)
                            }.font(.caption).textSelection(.enabled)
                            Divider()
                        }
                    }
                }
                HStack { Spacer(); Button(L10n.text("好")) { isPresented = false }.keyboardShortcut(.defaultAction) }
            }.padding(24).frame(width: 480, height: 400)
        }
    }

    private func description(_ code: SVGImportDiagnostic.Code) -> String {
        let key = switch code {
        case .unsupportedElement: "已跳过不支持的元素及其内容"
        case .unsupportedAttribute: "未应用该属性"
        case .unsupportedPaint: "不支持的填充或描边已使用回退颜色"
        case .flattenedText: "文字内容已合并，子段样式与定位未保留"
        case .invalidPath: "已跳过无效路径"
        }
        return L10n.text(key)
    }
}
