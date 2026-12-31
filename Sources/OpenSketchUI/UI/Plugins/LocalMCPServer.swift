import Foundation
import Network
import Observation
import OpenSketchCore

/// Stateless Streamable HTTP MCP, JSON response mode (SSE is optional).
/// All requests execute on the same main-actor session used by the editor.
@MainActor @Observable final class LocalMCPServer {
    enum State: Equatable { case stopped, starting, listening, failed }
    private(set) var state: State = .stopped
    private(set) var port: UInt16?
    private(set) var connectionError: String?
    var address: String? { port.map { "http://127.0.0.1:\($0)/mcp" } }
    static let protocolVersions = ["2025-03-26", "2025-06-18", "2025-11-25"]
    private var listener: NWListener?
    private var connections: [UUID: NWConnection] = [:]
    private var buffers: [UUID: Data] = [:]
    private let ownerID = UUID().uuidString
    private weak var model: PluginManagerModel?
    private let endpointURL: URL

    init(endpointURL: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OpenSketch/mcp-endpoint.json")) {
        self.endpointURL = endpointURL
    }

    func start(model: PluginManagerModel) throws {
        guard listener == nil else { return }
        state = .starting; port = nil; connectionError = nil
        self.model = model
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener: NWListener
        do { listener = try NWListener(using: parameters) }
        catch { state = .failed; connectionError = error.localizedDescription; throw error }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor in
                guard let self, let listener, self.listener === listener else { return }
                if case .ready = state, let port = self.listener?.port {
                    do {
                        try FileManager.default.createDirectory(at: self.endpointURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        let data = try JSONSerialization.data(withJSONObject: ["url": "http://127.0.0.1:\(port.rawValue)/mcp", "owner": self.ownerID])
                        try data.write(to: self.endpointURL, options: .atomic)
                        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: self.endpointURL.path)
                        self.port = port.rawValue; self.state = .listening
                    } catch { self.fail(error, model: model) }
                }
                if case .failed(let error) = state { self.fail(error, model: model) }
            }
        }
        listener.start(queue: .main)
    }

    func stop() {
        state = .stopped; port = nil; connectionError = nil
        listener?.cancel(); listener = nil
        for connection in connections.values { connection.cancel() }
        connections.removeAll(); buffers.removeAll()
        if let data = try? Data(contentsOf: endpointURL),
           let endpoint = try? JSONSerialization.jsonObject(with: data) as? [String: Any], endpoint["owner"] as? String == ownerID {
            try? FileManager.default.removeItem(at: endpointURL)
        }
    }

    private func fail(_ error: Error, model: PluginManagerModel) {
        let message = L10n.errorDescription(error)
        stop()
        state = .failed; connectionError = message
        model.operationReview.error = message
    }

    private func accept(_ connection: NWConnection) {
        guard connections.count < 8 else { connection.cancel(); return }
        let id = UUID(); connections[id] = connection; buffers[id] = Data()
        connection.start(queue: .main)
        receive(id)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            self?.close(id)
        }
    }

    private func receive(_ id: UUID) {
        guard let connection = connections[id] else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self, self.connections[id] != nil else { return }
                if let data { self.buffers[id, default: Data()].append(data) }
                guard let buffer = self.buffers[id] else { return }
                do {
                    if let request = try MCPHTTPTransport.parse(buffer) {
                        self.send(self.handle(request), to: id)
                    } else if complete || error != nil { self.send(.init(status: 400), to: id) }
                    else { self.receive(id) }
                } catch let failure as MCPHTTPTransport.Failure {
                    self.send(.init(status: failure.status), to: id)
                } catch { self.send(.init(status: 400), to: id) }
            }
        }
    }

    private func close(_ id: UUID) { connections.removeValue(forKey: id)?.cancel(); buffers[id] = nil }

    private func send(_ response: MCPHTTPTransport.Response, to id: UUID) {
        connections[id]?.send(content: response.data, completion: .contentProcessed { [weak self] _ in
            Task { @MainActor in self?.close(id) }
        })
    }

    func handle(_ http: MCPHTTPTransport.Request) -> MCPHTTPTransport.Response {
        // Only this loopback origin is allowed; native clients normally omit Origin.
        guard let port, ["127.0.0.1:\(port)", "localhost:\(port)"].contains(http.headers["host"]?.lowercased() ?? "") else {
            return .init(status: 403)
        }
        if let origin = http.headers["origin"],
           !["http://127.0.0.1:\(port)", "http://localhost:\(port)"].contains(origin.lowercased()) {
            return .init(status: 403)
        }
        guard http.target == "/mcp" else { return .init(status: 404) }
        let version = http.headers["mcp-protocol-version"] ?? "2025-03-26"
        guard Self.protocolVersions.contains(version) else { return .init(status: 400) }
        guard let model, model.mcpEnabled else { return .init(status: 503) }
        guard http.method == "POST" else {
            // The standard permits 405 for GET when no server-initiated SSE
            // stream is offered, and for DELETE on a stateless server.
            return .init(status: 405, headers: ["Allow": "POST"])
        }
        guard http.headers["content-type"]?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() == "application/json" else {
            return .init(status: 415)
        }
        let accept = (http.headers["accept"] ?? "").lowercased().split(separator: ",").compactMap { part -> String? in
            let values = part.split(separator: ";", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard !values.dropFirst().contains(where: { $0.hasPrefix("q=") && Double($0.dropFirst(2)) == 0 }) else { return nil }
            return values.first
        }
        guard accept.contains("application/json"), accept.contains("text/event-stream") else { return .init(status: 406) }
        let value: Any
        do { value = try JSONSerialization.jsonObject(with: http.body, options: [.fragmentsAllowed]) }
        catch { return .rpcError(-32700, "Parse error", status: 400) }
        guard let request = value as? [String: Any], request["jsonrpc"] as? String == "2.0" else {
            return .rpcError(-32600, "Invalid Request", status: 400)
        }
        let requestID = request["id"] ?? NSNull()
        if let id = request["id"], !(id is String), !(id is NSNull) {
            guard let number = id as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
                return .rpcError(-32600, "Invalid request ID", status: 400)
            }
        }
        guard let method = request["method"] as? String else {
            if request["id"] != nil, (request["result"] != nil) != (request["error"] != nil) {
                return .init(status: 202)
            }
            return .rpcError(-32600, "Invalid Request", status: 400)
        }
        guard request["params"] == nil || request["params"] is [String: Any] else {
            return .rpcError(-32602, "Invalid params", id: requestID, status: 400)
        }
        if request["id"] == nil { return .init(status: 202) }
        guard ["initialize", "ping", "tools/list", "tools/call"].contains(method) else {
            return .rpcError(-32601, "Method not found", id: requestID)
        }
        let params = request["params"] as? [String: Any] ?? [:]
        if method == "initialize" {
            guard params["protocolVersion"] is String, params["capabilities"] is [String: Any], params["clientInfo"] is [String: Any] else {
                return .rpcError(-32602, "Invalid initialization parameters", id: requestID)
            }
        }
        if method == "tools/call" {
            guard let name = params["name"] as? String,
                  ["query_document", "propose_operations", "operation_status", "export_svg"].contains(name),
                  params["arguments"] == nil || params["arguments"] is [String: Any] else {
                return .rpcError(-32602, "Unknown tool or invalid arguments", id: requestID)
            }
        }
        do {
            let result = try dispatch(method: method, params: params, model: model)
            return .json(["jsonrpc": "2.0", "id": requestID, "result": result])
        } catch {
            if method == "tools/call" {
                return .json(["jsonrpc": "2.0", "id": requestID, "result": ["isError": true,
                    "content": [["type": "text", "text": L10n.errorDescription(error)]]]])
            }
            return .rpcError(-32603, L10n.errorDescription(error), id: requestID)
        }
    }

    func dispatch(method: String, params: [String: Any], model: PluginManagerModel) throws -> [String: Any] {
        if method == "initialize" {
            let requested = params["protocolVersion"] as? String ?? ""
            let negotiated = Self.protocolVersions.contains(requested) ? requested : "2025-11-25"
            return ["protocolVersion": negotiated, "capabilities": ["tools": [:]], "serverInfo": ["name": "OpenSketch", "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.6.0"]]
        }
        if method == "ping" || method.hasPrefix("notifications/") { return [:] }
        if method == "tools/list" {
            func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
                ["name": name, "description": description, "inputSchema": ["type": "object", "properties": properties, "required": required]]
            }
            return ["tools": [
                tool("query_document", "Read the active document and selection."),
                tool("propose_operations", "Preview a plan in the editor. Changes require user approval in Plugin Manager.", ["plan": ["type": "object"]], required: ["plan"]),
                tool("operation_status", "Read approval/commit status.", ["planID": ["type": "string"]], required: ["planID"]),
                tool("export_svg", "Return the current page SVG without writing files.")
            ]]
        }
        guard method == "tools/call", let name = params["name"] as? String else { throw EditorError.invalid("不支持的 MCP 方法。") }
        try model.requireEnabled(PluginOperationReview.manifest.id)
        guard let session = model.currentSession() else { throw EditorError.invalid("没有可预览的文档。") }
        let args = params["arguments"] as? [String: Any] ?? [:]
        var text: String
        switch name {
        case "query_document":
            let data = try DocumentCodec.encode(session.publishedDocument)
            let document = try JSONSerialization.jsonObject(with: data)
            text = String(decoding: try JSONSerialization.data(withJSONObject: ["document": document,
                "pageID": session.pageID.uuidString, "selection": session.publishedSelection.map(\.uuidString)], options: [.sortedKeys]), as: UTF8.self)
        case "propose_operations":
            guard let raw = args["plan"] else { throw EditorError.invalid("操作计划无效或已处理。") }
            let plan = try JSONDecoder().decode(PluginOperationPlan.self, from: JSONSerialization.data(withJSONObject: raw))
            try model.operationReview.propose(plan, session: session)
            model.selectedTab = 5
            text = "\(plan.id.uuidString): pendingApproval"
        case "operation_status":
            guard let raw = args["planID"] as? String, let id = UUID(uuidString: raw) else { throw EditorError.invalid("操作计划无效或已处理。") }
            text = model.operationReview.outcomes[id] ?? "unknown"
        case "export_svg":
            try model.requireEnabled("org.opensketch.export.svg")
            text = String(decoding: try session.prepareExport(format: .svg).data(), as: UTF8.self)
        default: throw EditorError.invalid("不支持的 MCP 方法。")
        }
        return ["content": [["type": "text", "text": text]]]
    }
}
