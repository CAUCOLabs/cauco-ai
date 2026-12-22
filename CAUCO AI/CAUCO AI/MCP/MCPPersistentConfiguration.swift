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
    enum Error: Swift.Error, LocalizedError {
        case invalidData
        case encodingFailed(Swift.Error)
        case writeFailed
        var errorDescription: String? {
            switch self {
            case .invalidData: "Saved MCP server configuration is unreadable. Existing preferences were left untouched."
            case .encodingFailed(let error): "MCP server configuration could not be encoded: \(error.localizedDescription)"
            case .writeFailed: "MCP server configuration could not be written to UserDefaults."
            }
        }
    }
    func load() -> MCPConfigurationDocument { (try? loadChecked()) ?? MCPConfigurationDocument() }
    func loadChecked() throws -> MCPConfigurationDocument {
        guard let data = defaults.data(forKey: key) else { return MCPConfigurationDocument() }
        do { return try JSONDecoder().decode(MCPConfigurationDocument.self, from: data) }
        catch { throw Error.invalidData }
    }
    func save(_ document: MCPConfigurationDocument) throws {
        let data: Data
        do { data = try JSONEncoder().encode(document) }
        catch { throw Error.encodingFailed(error) }
        defaults.set(data, forKey: key)
        guard defaults.data(forKey: key) == data else { throw Error.writeFailed }
    }
}
