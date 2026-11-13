import Foundation
import Testing
import OpenSketchCore
@testable import OpenSketchUI

@MainActor struct MCPHTTPTests {
    @Test func standardHTTPClientInitializesQueriesAndSubmitsPlan() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = PluginManagerModel(directory: root.appendingPathComponent("Plugins"))
        let session = EditorSession()
        model.currentSession = { session }
        model.mcpEnabled = true
        defer { model.mcpEnabled = false }
        for _ in 0..<100 {
            if model.mcpServer.state == .listening { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let address = try #require(model.mcpServer.address)
        let url = try #require(URL(string: address))
        let client = URLSession(configuration: .ephemeral)
        defer { client.invalidateAndCancel() }
        func send(_ body: [String: Any]? = nil, method: String = "POST", headers: [String: String] = [:], target: URL? = nil) async throws -> (HTTPURLResponse, Data) {
            var request = URLRequest(url: target ?? url)
            request.httpMethod = method
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("2025-11-25", forHTTPHeaderField: "MCP-Protocol-Version")
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (data, response) = try await client.data(for: request)
            return (try #require(response as? HTTPURLResponse), data)
        }
        let initialize: [String: Any] = ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": [
            "protocolVersion": "2025-11-25", "capabilities": [:], "clientInfo": ["name": "HTTP test", "version": "1"]
        ]]
        let (initialized, initData) = try await send(initialize)
        #expect(initialized.statusCode == 200)
        #expect(initialized.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(initialized.value(forHTTPHeaderField: "Mcp-Session-Id") == nil)
        let initObject = try #require(JSONSerialization.jsonObject(with: initData) as? [String: Any])
        #expect((initObject["result"] as? [String: Any])?["protocolVersion"] as? String == "2025-11-25")
        let (notification, empty) = try await send(["jsonrpc": "2.0", "method": "notifications/initialized"])
        #expect(notification.statusCode == 202); #expect(empty.isEmpty)
        let (_, toolData) = try await send(["jsonrpc": "2.0", "id": "tools", "method": "tools/list"])
        let toolObject = try #require(JSONSerialization.jsonObject(with: toolData) as? [String: Any])
        #expect(((toolObject["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.count == 4)
        let (_, query) = try await send(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "query_document"]])
        #expect(String(decoding: query, as: UTF8.self).contains(session.document.id.uuidString))
        if let python = ProcessInfo.processInfo.environment["OPENSKETCH_MCP_SDK_PYTHON"] {
            let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let exitCode = try await Task.detached {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: python)
                process.arguments = [repo.appendingPathComponent("scripts/test-mcp-http.py").path, address]
                try process.run(); process.waitUntilExit()
                return process.terminationStatus
            }.value
            #expect(exitCode == 0)
        }
        let plan = PluginOperationPlan(source: "HTTP", operations: [.init(kind: .createNode, parameters: ["kind": "rectangle", "name": "HTTP Card"])])
        let rawPlan = try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan))
        let (_, proposed) = try await send(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": [
            "name": "propose_operations", "arguments": ["plan": rawPlan]
        ]])
        #expect(String(decoding: proposed, as: UTF8.self).contains("pendingApproval"))
        #expect(session.page.nodes.isEmpty)
        model.settlePlan(plan.id, approved: true)
        let (_, status) = try await send(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": [
            "name": "operation_status", "arguments": ["planID": plan.id.uuidString]
        ]])
        #expect(String(decoding: status, as: UTF8.self).contains("committed"))
        #expect(session.page.nodes.first?.name == "HTTP Card")
        session.undo(); #expect(session.page.nodes.isEmpty)
        #expect(try await send(method: "GET").0.statusCode == 405)
        #expect(try await send(method: "DELETE").0.statusCode == 405)
        #expect(try await send(initialize, headers: ["Origin": "https://example.com"]).0.statusCode == 403)
        #expect(try await send(initialize, headers: ["Origin": "null"]).0.statusCode == 403)
        #expect(try await send(initialize, headers: ["MCP-Protocol-Version": "unsupported"]).0.statusCode == 400)
        #expect(try await send(initialize, headers: ["Content-Type": "text/plain"]).0.statusCode == 415)
        #expect(try await send(initialize, headers: ["Accept": "text/event-stream"]).0.statusCode == 406)
        #expect(try await send(initialize, target: url.appendingPathComponent("missing")).0.statusCode == 404)
        let (_, unknown) = try await send(["jsonrpc": "2.0", "id": 6, "method": "missing"])
        #expect(String(decoding: unknown, as: UTF8.self).contains("-32601"))
        model.setEnabled(false, id: PluginOperationReview.manifest.id)
        let (_, denied) = try await send(["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": "query_document"]])
        #expect(String(decoding: denied, as: UTF8.self).contains("\"isError\":true"))
    }

    @Test func HTTPFramingHandlesFragmentationChunkingAndLimits() throws {
        let body = Data("{\"text\":\"你好🙂\"}".utf8)
        let head = Data("POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:1234\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
        let message = head + body
        for count in 0..<message.count { #expect(try MCPHTTPTransport.parse(Data(message.prefix(count))) == nil) }
        #expect(try MCPHTTPTransport.parse(message)?.body == body)
        let chunked = Data("POST /mcp HTTP/1.1\r\nHost: localhost:1234\r\nTransfer-Encoding: chunked\r\n\r\n\(String(body.count, radix: 16))\r\n".utf8) + body + Data("\r\n0\r\n\r\n".utf8)
        for count in 0..<chunked.count { #expect(try MCPHTTPTransport.parse(Data(chunked.prefix(count))) == nil) }
        #expect(try MCPHTTPTransport.parse(chunked)?.body == body)
        for headers in ["Content-Length: 1\r\nContent-Length: 2", "Content-Length: 1\r\nTransfer-Encoding: chunked", "Content-Length: -1", "Content-Length: 1048577"] {
            #expect(throws: MCPHTTPTransport.Failure.self) {
                try MCPHTTPTransport.parse(Data("POST /mcp HTTP/1.1\r\nHost: localhost\r\n\(headers)\r\n\r\nx".utf8))
            }
        }
        #expect(throws: MCPHTTPTransport.Failure.self) { try MCPHTTPTransport.parse(Data(repeating: 65, count: 17000)) }
    }
}
