import AgentIPC
import Foundation

struct MCPServer {
    private let owner = UUID()
    private var initialized = false
    private var ready = false

    mutating func receive(_ line: Data) -> [String: Any]? {
        var id: Any = NSNull()
        func error(_ code: Int, _ message: String) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
        }
        guard let json = try? JSONSerialization.jsonObject(with: line, options: .fragmentsAllowed) else {
            return error(-32700, "Parse error")
        }
        guard let rpc = json as? [String: Any], rpc["jsonrpc"] as? String == "2.0",
            let method = rpc["method"] as? String
        else { return error(-32600, "Invalid Request") }
        guard let requestID = rpc["id"] else {
            if initialized && method == "notifications/initialized" { ready = true }
            return nil
        }
        guard requestID is String || (requestID is Int && CFGetTypeID(requestID as CFTypeRef) != CFBooleanGetTypeID())
        else { return error(-32600, "Invalid id") }
        id = requestID
        let params = rpc["params"] as? [String: Any] ?? [:]
        let result: [String: Any]
        switch method {
        case "initialize":
            guard !initialized, let version = params["protocolVersion"] as? String else {
                return error(-32602, "Invalid initialization")
            }
            let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
            result = [
                "protocolVersion": versions.contains(version) ? version : versions[0],
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "nativevpn-mcp", "version": "1.1.0"],
            ]
            initialized = true
        case "ping": result = [:]
        case _ where !ready: return error(-32002, "Initialize first")
        case "tools/list": result = ["tools": AgentTool.allCases.map(\.descriptor)]
        case "tools/call":
            guard let name = params["name"] as? String, let tool = AgentTool(rawValue: name),
                let args = params["arguments"] as? [String: Any],
                let data = try? JSONSerialization.data(withJSONObject: args)
            else { return error(-32602, "Invalid tool or arguments") }
            let call = AgentCall(tool: tool, owner: owner, arguments: data)
            guard (try? call.validated()) != nil else { return error(-32602, "Invalid arguments") }
            let reply = AgentChannel.send(call)
            guard let object = try? JSONSerialization.jsonObject(with: reply.payload) as? [String: Any] else {
                return error(-32603, "Invalid response")
            }
            result = [
                "isError": reply.failed, "structuredContent": object,
                "content": [["type": "text", "text": String(decoding: reply.payload, as: UTF8.self)]],
            ]
        default: return error(-32601, "Method not found")
        }
        return ["jsonrpc": "2.0", "id": id, "result": result]
    }
}

var server = MCPServer()
var line = Data()
while true {
    let chunk = FileHandle.standardInput.availableData
    if chunk.isEmpty { break }
    for byte in chunk {
        if byte == 10 {
            if let reply = server.receive(line), var output = try? JSONSerialization.data(withJSONObject: reply) {
                output.append(10)
                FileHandle.standardOutput.write(output)
            }
            line.removeAll(keepingCapacity: true)
        } else {
            guard line.count < 65536 else { exit(1) }
            line.append(byte)
        }
    }
}
