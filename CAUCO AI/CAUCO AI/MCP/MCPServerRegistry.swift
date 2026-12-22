import Foundation

struct MCPServerRegistry: Sendable {
    struct Server: Sendable, Equatable { let id: String; let displayName: String }
    private(set) var servers: [Server] = []
    mutating func registerDevelopmentServer() { if !servers.contains(where: { $0.id == "development-in-memory" }) { servers.append(Server(id: "development-in-memory", displayName: "Development MCP server")) } }
}
