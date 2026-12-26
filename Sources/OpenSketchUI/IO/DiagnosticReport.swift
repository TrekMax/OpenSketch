import AppKit
import OpenSketchCore
import UniformTypeIdentifiers

/// Session-only, allow-listed fields. Never serialize NSError.userInfo, an
/// arbitrary domain, exception text, document data, paths or plugin input.
@MainActor final class DiagnosticReport {
    enum Operation: String, Encodable { case open, save, autosave, recover, export, importSketch, importSVG, report }
    private struct Event: Encodable {
        let time: Date
        let operation: Operation
        let category: String
        let code: Int
    }
    private struct Report: Encodable {
        let appVersion: String
        let systemVersion: String
        let formatVersion: Int
        let events: [Event]
    }
    private var events: [Event] = []

    func record(_ error: Error, during operation: Operation) {
        let ns = error as NSError
        let category: String
        switch error {
        case DocumentCodecError.invalidContent: category = "invalidContent"
        case DocumentCodecError.limitExceeded: category = "limitExceeded"
        case DocumentCodecError.unsupportedFormat: category = "unsupportedFormat"
        case DocumentCodecError.unsupportedVersion: category = "unsupportedVersion"
        case is DecodingError: category = "decode"
        case is EditorError: category = "editor"
        default:
            category = [NSCocoaErrorDomain, NSPOSIXErrorDomain, NSURLErrorDomain].contains(ns.domain) ? ns.domain : "other"
        }
        events.append(Event(time: Date(), operation: operation, category: category, code: ns.code))
        if events.count > 50 { events.removeFirst() }
    }

    func clear() { events.removeAll() }

    func data() throws -> Data {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let report = Report(appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
                            systemVersion: "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)",
                            formatVersion: DesignDocument.currentVersion, events: events)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(report)
    }
}

extension AppController {
    @objc func showDiagnostics(_ sender: Any?) {
        do {
            let data = try diagnostics.data()
            let alert = NSAlert()
            alert.messageText = L10n.text("诊断报告")
            alert.informativeText = L10n.text("仅保留本次运行最近 50 条错误。可预览并保存到本机，不会自动上传。")
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 240))
            scroll.hasVerticalScroller = true
            let text = NSTextView(frame: scroll.bounds)
            text.isEditable = false
            text.isVerticallyResizable = true
            text.textContainer?.widthTracksTextView = true
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.string = String(decoding: data, as: UTF8.self)
            scroll.documentView = text
            alert.accessoryView = scroll
            alert.addButton(withTitle: L10n.text("保存 JSON…"))
            alert.addButton(withTitle: L10n.text("取消"))
            alert.addButton(withTitle: L10n.text("清空记录"))
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                let panel = NSSavePanel()
                panel.nameFieldStringValue = "OpenSketch-Diagnostics.json"
                panel.allowedContentTypes = [.json]
                if panel.runModal() == .OK, let url = panel.url { try data.write(to: url, options: .atomic) }
            case .alertThirdButtonReturn: diagnostics.clear()
            default: break
            }
        } catch { self.error(error, during: .report) }
    }
}
