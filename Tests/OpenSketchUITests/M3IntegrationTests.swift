import AppKit
import WebKit
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct M3IntegrationTests {
    @Test func offlinePrototypeRendersUnicodeAndNavigatesHotspot() async throws {
        _ = NSApplication.shared
        let destination = DesignPage(name: "目标页面")
        var button = DesignNode(kind: .text, text: "你好 🙂")
        button.prototypeLink = PrototypeLink(targetPageID: destination.id, transition: .fade)
        let start = DesignPage(name: "开始", nodes: [button])
        let document = DesignDocument(pages: [start, destination])
        let html = try M3PackageExporter.html(document: document, startPageID: start.id)
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        web.loadHTMLString(String(decoding: html, as: UTF8.self), baseURL: nil)
        var ready = false
        for _ in 0..<100 {
            if (try? await web.evaluateJavaScript("Boolean(document.querySelector('#preview svg'))")) as? Bool == true { ready = true; break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(ready)
        let text = try await web.evaluateJavaScript("document.querySelector('#preview').textContent") as? String
        #expect(text?.contains("你好 🙂") == true)
        _ = try await web.evaluateJavaScript("document.querySelector('[role=link]').dispatchEvent(new MouseEvent('click',{bubbles:true}))")
        #expect(try await web.evaluateJavaScript("document.getElementById('pages').value") as? String == destination.id.uuidString)
        _ = try await web.evaluateJavaScript("document.getElementById('back').click()")
        #expect(try await web.evaluateJavaScript("document.getElementById('pages').value") as? String == start.id.uuidString)
    }

    @Test func stdioBridgeReachesLiveLoopbackServer() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let endpoint = root.appendingPathComponent("endpoint.json")
        let model = PluginManagerModel(directory: root.appendingPathComponent("Plugins"))
        let session = EditorSession()
        model.currentSession = { session }
        // The custom listener uses an isolated endpoint, avoiding the installed app.
        let server = LocalMCPServer(endpointURL: endpoint)
        #expect(server.state == .stopped)
        #expect(server.address == nil)
        model.mcpEnabled = true
        model.mcpServer.stop()
        try server.start(model: model)
        defer { server.stop(); model.mcpEnabled = false }
        for _ in 0..<100 {
            if FileManager.default.fileExists(atPath: endpoint.path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(server.state == .listening)
        let endpointData = try Data(contentsOf: endpoint)
        let endpointInfo = try #require(JSONSerialization.jsonObject(with: endpointData) as? [String: Any])
        let port = try #require(server.port)
        #expect(server.address == "http://127.0.0.1:\(port)/mcp")
        #expect(endpointInfo["url"] as? String == server.address)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let result = try await Task.detached {
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["python3", repo.appendingPathComponent("scripts/opensketch-mcp.py").path]
            var environment = ProcessInfo.processInfo.environment
            environment["OPENSKETCH_MCP_ENDPOINT"] = endpoint.path
            process.environment = environment
            process.standardInput = input; process.standardOutput = output
            try process.run()
            input.fileHandleForWriting.write(Data("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"query_document\"}}\n".utf8))
            try input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return data
        }.value
        let response = try #require(JSONSerialization.jsonObject(with: result) as? [String: Any])
        #expect(response["error"] == nil)
        let payload = try #require(response["result"] as? [String: Any])
        let content = try #require(payload["content"] as? [[String: String]])
        #expect(content.first?["text"]?.contains(session.document.id.uuidString) == true)
        server.stop()
        #expect(server.state == .stopped)
        #expect(server.port == nil)
        #expect(server.address == nil)
    }
}
