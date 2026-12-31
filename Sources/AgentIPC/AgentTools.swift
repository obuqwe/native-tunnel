import Foundation

public struct AgentError: Error, Sendable {
    public let code: String
    public init(_ code: String) { self.code = code }
}

public enum AgentTool: String, CaseIterable, Codable, Sendable {
    case routeInspect = "route_inspect"
    case bypassPlan = "bypass_plan"
    case bypassApply = "bypass_apply"
    case routeVerify = "route_verify"
    case bypassRevert = "bypass_revert"

    public var descriptor: [String: Any] {
        let path: [String: Any] = ["type": "string", "pattern": "^/", "maxLength": 4096]
        let pid: [String: Any] = ["type": "integer", "minimum": 1, "maximum": Int32.max]
        let domain: [String: Any] = [
            "type": "string", "maxLength": 253, "description": "ASCII DNS name, no wildcard or URL",
        ]
        let uuid = ["type": "string", "format": "uuid"]
        let properties: [String: Any]
        let hint: String
        var required: [String] = []
        var choices: [[String]] = []
        switch self {
        case .routeInspect:
            hint =
                "Inspect one executable or PID. Supply domain to see current evidence. Expected route is only a prediction."
            properties = ["executable": path, "pid": pid, "domain": domain]
            choices = [["executable"], ["pid"]]
        case .bypassPlan:
            hint =
                "Preview direct for this executable AND these suffixes. Include pid when known. Skip if already direct. Shared emulator processes affect multiple apps."
            properties = [
                "executable": path, "pid": pid,
                "domainSuffixes": [
                    "type": "array", "items": domain, "minItems": 1, "maxItems": 16, "uniqueItems": true,
                ],
                "ttlSeconds": ["type": "integer", "minimum": 15, "maximum": 3600, "default": 900],
            ]
            required = ["executable", "domainSuffixes"]
        case .bypassApply:
            hint = "Apply your fresh plan after Native approval. Reload interrupts connections. Verify separately."
            properties = ["planId": uuid]
            required = ["planId"]
        case .routeVerify:
            hint =
                "Observe only NEW connections during the window. Repeat the action then. Lease defaults to all its suffixes. Report HTTPS results separately."
            properties = [
                "executable": path, "domain": domain, "leaseId": uuid,
                "windowSeconds": ["type": "integer", "minimum": 1, "maximum": 30, "default": 5],
            ]
            choices = [["executable", "domain"], ["leaseId"]]
        case .bypassRevert:
            hint = "Remove only your lease. Safe to repeat."
            properties = ["leaseId": uuid]
            required = ["leaseId"]
        }
        var schema: [String: Any] = [
            "type": "object", "additionalProperties": false, "properties": properties, "required": required,
        ]
        if !choices.isEmpty {
            schema["oneOf"] = choices.map { ["required": $0] }
            if self == .routeVerify { schema["not"] = ["required": ["leaseId", "executable"]] }
        }
        return ["name": rawValue, "description": hint, "inputSchema": schema]
    }
}

public struct AgentCall: Codable, Sendable {
    public let tool: AgentTool
    public let owner: UUID
    public let arguments: Data

    public init(tool: AgentTool, owner: UUID, arguments: Data) {
        self.tool = tool
        self.owner = owner
        self.arguments = arguments
    }

    public func validated() throws -> [String: Any] {
        let invalid = AgentError("invalid_arguments")
        guard let args = try? JSONSerialization.jsonObject(with: arguments) as? [String: Any],
            let schema = tool.descriptor["inputSchema"] as? [String: Any],
            let fields = schema["properties"] as? [String: [String: Any]],
            let required = schema["required"] as? [String],
            required.allSatisfy({ args[$0] != nil })
        else { throw invalid }
        if let options = schema["oneOf"] as? [[String: [String]]] {
            guard
                options.filter({ option in
                    (option["required"] ?? []).allSatisfy { args[$0] != nil }
                }).count == 1, args["leaseId"] == nil || args["executable"] == nil
            else { throw invalid }
        }
        for (key, value) in args {
            guard let field = fields[key] else { throw invalid }
            switch field["type"] as? String {
            case "integer":
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                    let i = value as? Int, let min = field["minimum"] as? Int,
                    let max = (field["maximum"] as? NSNumber)?.intValue, (min...max).contains(i)
                else { throw invalid }
            case "array":
                guard let domains = value as? [String], (1...16).contains(domains.count),
                    Set(domains.map { $0.lowercased() }).count == domains.count
                else { throw invalid }
            case "string":
                guard let s = value as? String, s.utf8.count <= 4096 else { throw invalid }
                if field["format"] != nil, UUID(uuidString: s) == nil { throw invalid }
            default: throw invalid
            }
        }
        return args
    }
}

public struct AgentReply: Codable, Sendable {
    public let payload: Data
    public let failed: Bool

    public init(_ result: [String: Any], failed: Bool = false) {
        payload = (try? JSONSerialization.data(withJSONObject: result)) ?? Data("{}".utf8)
        self.failed = failed
    }

    public static func error(_ code: String) -> Self {
        Self(["status": "error", "code": code], failed: true)
    }
}
