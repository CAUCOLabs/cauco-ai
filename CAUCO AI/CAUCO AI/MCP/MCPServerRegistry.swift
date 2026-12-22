import Foundation

struct MCPServerRegistry: Sendable {
    private(set) var document: MCPConfigurationDocument
    private let store: MCPConfigurationStore
    init(store: MCPConfigurationStore = MCPConfigurationStore()) { self.store = store; document = store.load() }
    var servers: [MCPServerConfiguration] { document.servers }
    mutating func registerDevelopmentServer() {
        #if DEBUG
        if !document.servers.contains(where: { $0.id == "development-in-memory" }) {
            document.servers.append(MCPServerConfiguration(id: "development-in-memory", displayName: "Development MCP server", enabled: true, autoConnect: false, transport: .inMemory, endpoint: nil, authorizedTools: [:])); store.save(document)
        }
        #endif
    }
    mutating func update(_ server: MCPServerConfiguration) { if let i = document.servers.firstIndex(where: { $0.id == server.id }) { document.servers[i] = server; store.save(document) } }
}
