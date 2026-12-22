import Foundation
import MCP

struct MCPApprovalPolicy: Sendable {
    private let allowedServers: Set<String>
    private let allowedTools: Set<String>
    init(allowedServers: Set<String> = [], allowedTools: Set<String> = []) { self.allowedServers = allowedServers; self.allowedTools = allowedTools }
    func allows(server: String, tool: String) -> Bool { allowedServers.contains(server) && allowedTools.contains(tool) }
}
