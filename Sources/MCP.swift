import Foundation

/// An error returned to the model as a tool result (`isError: true`).
struct ToolError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

private struct RPCError: Error {
    let code: Int
    let message: String
}

struct Tool {
    let name: String
    let title: String
    let description: String
    let inputSchema: [String: Any]
    let readOnly: Bool
    let destructive: Bool
    let run: ([String: Any]) throws -> Any

    var definition: [String: Any] {
        [
            "name": name, "title": title, "description": description, "inputSchema": inputSchema,
            "annotations": [
                "title": title, "readOnlyHint": readOnly, "destructiveHint": destructive,
                "idempotentHint": readOnly, "openWorldHint": false,
            ],
        ]
    }
}

/// Minimal MCP server over stdio (JSON-RPC 2.0, one message per line).
final class MCPServer {
    static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    private let tools: [Tool]
    private let instructions: String
    private let version: String
    private let queue = DispatchQueue(label: "calendar-mcp")

    init(tools: [Tool], instructions: String, version: String) {
        self.tools = tools
        self.instructions = instructions
        self.version = version
    }

    /// Reads stdin on its own thread and handles messages in order on a serial queue,
    /// leaving the main thread free to run the run loop (EventKit notifications).
    func start() {
        signal(SIGPIPE, SIG_IGN)
        Thread {
            while let line = readLine(strippingNewline: true) {
                self.queue.async { self.process(line) }
            }
            self.queue.async { exit(0) }
        }.start()
    }

    private func process(_ line: String) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let data = text.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else {
            send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
            return
        }
        if let batch = json as? [Any] {
            batch.compactMap { $0 as? [String: Any] }.forEach(handle)
        } else if let message = json as? [String: Any] {
            handle(message)
        }
    }

    private func handle(_ m: [String: Any]) {
        // No `method`: a response from the client. No `id`: a notification. Neither gets a reply.
        guard let method = m["method"] as? String, let id = m["id"] else { return }
        let params = m["params"] as? [String: Any] ?? [:]
        do {
            send(["jsonrpc": "2.0", "id": id, "result": try resolve(method, params)], id: id)
        } catch let e as RPCError {
            send(["jsonrpc": "2.0", "id": id, "error": ["code": e.code, "message": e.message]])
        } catch {
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32603, "message": "\(error)"]])
        }
    }

    private func resolve(_ method: String, _ params: [String: Any]) throws -> Any {
        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String ?? ""
            return [
                "protocolVersion": Self.protocolVersions.contains(requested) ? requested : Self.protocolVersions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "macos-calendar", "title": "macOS Calendar", "version": version],
                "instructions": instructions,
            ]
        case "ping":
            return [String: Any]()
        case "tools/list":
            return ["tools": tools.map(\.definition)]
        case "tools/call":
            guard let name = params["name"] as? String, let tool = tools.first(where: { $0.name == name }) else {
                throw RPCError(code: -32602, message: "Unknown tool: \(params["name"] ?? "")")
            }
            do {
                let result = try tool.run(params["arguments"] as? [String: Any] ?? [:])
                return ["content": [["type": "text", "text": Self.json(result)]], "isError": false]
            } catch let e as ToolError {
                return ["content": [["type": "text", "text": e.description]], "isError": true]
            } catch {
                return ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
            }
        case "resources/list":
            return ["resources": [Any]()]
        case "prompts/list":
            return ["prompts": [Any]()]
        default:
            throw RPCError(code: -32601, message: "Method not found: \(method)")
        }
    }

    static func json(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let d = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8)
        else { return "\(value)" }
        return s
    }

    private func send(_ message: [String: Any], id: Any? = nil) {
        var body = message
        if !JSONSerialization.isValidJSONObject(body) {
            body = ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": -32603, "message": "Response is not serializable"]]
        }
        guard var d = try? JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes]) else { return }
        d.append(0x0A)
        do { try FileHandle.standardOutput.write(contentsOf: d) } catch { exit(0) }
    }
}
