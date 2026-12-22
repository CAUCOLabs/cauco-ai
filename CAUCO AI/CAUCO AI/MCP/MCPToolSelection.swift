import Foundation
import MCP

struct MCPToolCatalogEntry: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let serverID: String
    init(tool: Client.LanguageModelTool, serverID: String) { id = "\(serverID)::\(tool.name)"; name = tool.name; self.serverID = serverID }
}

struct MCPToolSelection: Sendable {
    let tools: [Client.LanguageModelTool]
    let schemaTokens: Int
    init(tools: [Client.LanguageModelTool], schemaTokens: Int) { self.tools = tools; self.schemaTokens = schemaTokens }
}
