import Foundation

struct MCPServerRegistry: Sendable {
    private(set) var document: MCPConfigurationDocument
    private let store: MCPConfigurationStore
    init(store: MCPConfigurationStore = MCPConfigurationStore()) { self.store = store; document = store.load() }
    var servers: [MCPServerConfiguration] { document.servers }
    mutating func registerDevelopmentServer() throws {
        #if DEBUG
        if !document.servers.contains(where: { $0.id == "development-in-memory" }) {
            document.servers.append(MCPServerConfiguration(id: "development-in-memory", displayName: "Development MCP server", enabled: true, autoConnect: false, transport: .inMemory, endpoint: nil, authorizedTools: [:])); try store.save(document)
        }
        #endif
    }
    mutating func update(_ server: MCPServerConfiguration) throws { if let i = document.servers.firstIndex(where: { $0.id == server.id }) { var next = server; if document.servers[i].endpoint != server.endpoint { next.authorizedTools = [:] }; document.servers[i] = next; try store.save(document) } }
    mutating func addHTTPServer(displayName: String, endpoint: String) -> MCPServerConfiguration {
        let value = MCPServerConfiguration(id: UUID().uuidString, displayName: displayName, enabled: true, autoConnect: false, transport: .streamableHTTP, endpoint: endpoint, authorizedTools: [:]); document.servers.append(value); return value
    }
    mutating func remove(id: String) throws { document.servers.removeAll { $0.id == id }; try store.save(document) }
}
