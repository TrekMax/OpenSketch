import SwiftUI
import OpenSketchCore

struct ExportReportButton: View {
    let diagnostics: [PluginDiagnostic]
    @State private var presented = false
    var body: some View {
        Button { presented = true } label: {
            Label(L10n.format("导出提示 (%d)", diagnostics.count), systemImage: "exclamationmark.triangle")
        }.sheet(isPresented: $presented) {
            VStack(alignment: .leading, spacing: 14) {
                Text(L10n.text("导出报告")).font(.headline)
                ScrollView {
                    ForEach(Array(diagnostics.enumerated()), id: \.offset) { _, diagnostic in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(diagnostic.message)
                            if let id = diagnostic.nodeID { Text(id.uuidString).font(.caption).foregroundStyle(.secondary) }
                            Divider()
                        }.textSelection(.enabled)
                    }
                }
                HStack { Spacer(); Button(L10n.text("好")) { presented = false }.keyboardShortcut(.defaultAction) }
            }.padding(24).frame(width: 480, height: 360)
        }
    }
}
