import Foundation
import MCP
import FoundationModels
import CryptoKit

enum MCPToolFingerprint {
    static func make(_ tool: MCP.Tool) -> String? {
        let payload: [String: Any] = ["name": tool.name, "description": tool.description ?? "", "inputSchema": (try? jsonObject(tool.inputSchema)) as Any]
        guard JSONSerialization.isValidJSONObject(payload), let data = try? JSONSerialization.data(withJSONObject: canonical(payload), options: [.sortedKeys]) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private static func jsonObject(_ value: MCP.Value) throws -> Any {
        let data = try JSONEncoder().encode(value)
        return try JSONSerialization.jsonObject(with: data)
    }
    private static func canonical(_ value: Any) -> Any {
        if let dict = value as? [String: Any] { return dict.keys.sorted().reduce(into: [String: Any]()) { $0[$1] = canonical(dict[$1]!) } }
        if let array = value as? [Any] { return array.map(canonical) }
        return value
    }
}

struct MCPToolCatalogEntry: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let serverID: String
    let schemaFingerprint: String
    init(tool: Client.LanguageModelTool, serverID: String) { id = "\(serverID)::\(tool.name)"; name = tool.name; self.serverID = serverID; schemaFingerprint = MCPToolFingerprint.make(tool.tool) ?? "" }
}

struct MCPToolSelection: Sendable {
    let tools: [Client.LanguageModelTool]
    let modelTools: [any FoundationModels.Tool]
    let schemaTokens: Int
    init(tools: [Client.LanguageModelTool], modelTools: [any FoundationModels.Tool]? = nil, schemaTokens: Int) { self.tools = tools; self.modelTools = modelTools ?? tools; self.schemaTokens = schemaTokens }
}
