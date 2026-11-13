import Foundation

/// Bounded HTTP/1.1 framing for the loopback MCP listener. Each connection
/// carries one request; responses explicitly close it. Both content-length
/// and chunked uploads are accepted (including fragmented network reads).
enum MCPHTTPTransport {
    static let maximumBodyBytes = 1024 * 1024
    static let maximumHeaderBytes = 16 * 1024
    static let maximumWireBytes = 2 * 1024 * 1024

    struct Request {
        var method: String
        var target: String
        var headers: [String: String]
        var body: Data
    }
    struct Failure: Error { let status: Int }
    struct Response {
        var status: Int
        var headers: [String: String] = [:]
        var body = Data()

        var data: Data {
            let reason = switch status {
            case 200: "OK"
            case 202: "Accepted"
            case 400: "Bad Request"
            case 403: "Forbidden"
            case 404: "Not Found"
            case 405: "Method Not Allowed"
            case 406: "Not Acceptable"
            case 413: "Content Too Large"
            case 415: "Unsupported Media Type"
            case 431: "Request Header Fields Too Large"
            case 503: "Service Unavailable"
            default: "Error"
            }
            var head = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-store\r\n"
            for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
            return Data((head + "\r\n").utf8) + body
        }

        static func json(_ value: [String: Any], status: Int = 200) -> Self {
            Self(status: status, headers: ["Content-Type": "application/json"],
                 body: (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])) ?? Data())
        }

        static func rpcError(_ code: Int, _ message: String, id: Any = NSNull(), status: Int = 200) -> Self {
            json(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]], status: status)
        }
    }

    static func parse(_ data: Data) throws -> Request? {
        guard data.count <= maximumWireBytes else { throw Failure(status: 413) }
        guard let boundary = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > maximumHeaderBytes { throw Failure(status: 431) }
            return nil
        }
        guard boundary.upperBound <= maximumHeaderBytes else { throw Failure(status: 431) }
        guard let head = String(data: data[..<boundary.lowerBound], encoding: .utf8) else { throw Failure(status: 400) }
        let lines = head.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard start.count == 3, start[2] == "HTTP/1.1", !start[0].isEmpty else { throw Failure(status: 400) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { throw Failure(status: 400) }
            let name = String(line[..<colon]).lowercased()
            guard !name.isEmpty, name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { throw Failure(status: 400) }
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !value.unicodeScalars.contains(where: { $0.value < 32 && $0.value != 9 }) else { throw Failure(status: 400) }
            if let previous = headers[name] {
                guard ["accept", "accept-encoding"].contains(name) else { throw Failure(status: 400) }
                headers[name] = previous + "," + value
            } else { headers[name] = value }
        }
        let payload = Data(data[boundary.upperBound...])
        let body: Data
        if let transfer = headers["transfer-encoding"] {
            guard transfer.lowercased() == "chunked", headers["content-length"] == nil else { throw Failure(status: 400) }
            guard let decoded = try decodeChunks(payload) else { return nil }
            body = decoded
        } else {
            let raw = headers["content-length"] ?? "0"
            guard !raw.isEmpty, raw.utf8.allSatisfy({ (48...57).contains($0) }), let size = Int(raw) else { throw Failure(status: 400) }
            guard size <= maximumBodyBytes else { throw Failure(status: 413) }
            guard payload.count >= size else { return nil }
            body = Data(payload.prefix(size))
        }
        return Request(method: String(start[0]), target: String(start[1]), headers: headers, body: body)
    }

    private static func decodeChunks(_ data: Data) throws -> Data? {
        var offset = 0
        var output = Data()
        let crlf = Data("\r\n".utf8)
        while true {
            guard let line = data.range(of: crlf, in: offset..<data.count) else { return nil }
            guard line.lowerBound - offset <= 1024,
                  let raw = String(data: data[offset..<line.lowerBound], encoding: .utf8)?.split(separator: ";", omittingEmptySubsequences: false).first,
                  !raw.isEmpty, raw.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
                  let size = Int(raw, radix: 16) else { throw Failure(status: 400) }
            offset = line.upperBound
            guard size <= maximumBodyBytes - output.count else { throw Failure(status: 413) }
            if size == 0 {
                // Trailers are not used by MCP, but consume their framing.
                while true {
                    guard let trailer = data.range(of: crlf, in: offset..<data.count) else { return nil }
                    if trailer.lowerBound == offset { return output }
                    guard trailer.lowerBound - offset <= maximumHeaderBytes,
                          data[offset..<trailer.lowerBound].contains(58) else { throw Failure(status: 400) }
                    offset = trailer.upperBound
                }
            }
            guard data.count - offset >= size + 2 else { return nil }
            guard data[offset + size] == 13, data[offset + size + 1] == 10 else { throw Failure(status: 400) }
            output.append(data[offset..<offset + size]); offset += size + 2
        }
    }
}
