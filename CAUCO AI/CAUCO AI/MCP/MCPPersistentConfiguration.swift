import Foundation

enum MCPTransportKind: String, Codable, Sendable { case inMemory, streamableHTTP, stdio }

struct MCPServerConfiguration: Codable, Equatable, Sendable, Identifiable {
    let id: String
    var displayName: String
    var enabled: Bool
    var autoConnect: Bool
    var transport: MCPTransportKind
    var endpoint: String?
    var authorizedTools: [String: String] // tool name -> schema fingerprint
}

struct MCPConfigurationDocument: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = currentVersion
    var servers: [MCPServerConfiguration] = []
}

struct MCPConfigurationStore: Sendable {
    private let defaults: UserDefaults
    private let key = "mcp.configuration.v1"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() -> MCPConfigurationDocument {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(MCPConfigurationDocument.self, from: data) else { return MCPConfigurationDocument() }
        return value
    }
    func save(_ document: MCPConfigurationDocument) {
        if let data = try? JSONEncoder().encode(document) { defaults.set(data, forKey: key) }
    }
}
