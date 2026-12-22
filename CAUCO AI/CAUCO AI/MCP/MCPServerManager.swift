import Foundation
import Observation
import FoundationModels

@MainActor @Observable
final class MCPServerManager {
    static let shared = MCPServerManager()
    private(set) var configurations: [MCPServerConfiguration]
    private(set) var connections: [String: MCPConnectionManager] = [:]
    private(set) var selections: [String: Set<String>] = [:]
    var errorMessage: String?
    var status: [String: String] { Dictionary(uniqueKeysWithValues: configurations.map { ($0.id, connections[$0.id]?.status ?? "Disconnected") }) }
    var catalog: [MCPToolCatalogEntry] { connections.values.flatMap(\.catalog) }
    var selectedTools: [any FoundationModels.Tool] { connections.values.flatMap(\.selectedModelTools) }
    var selectedCount: Int { selections.values.reduce(0) { $0 + $1.count } }
    var schemaTokens: Int { connections.values.reduce(0) { $0 + $1.selectedSchemaTokens } }
    var onInvocation: (@MainActor (ToolExecution) -> Void)?
    var onToolsChanged: (@MainActor ([any FoundationModels.Tool]) -> Void)?

    private let store: MCPConfigurationStore
    init(store: MCPConfigurationStore = MCPConfigurationStore()) { self.store = store; do { configurations = try store.loadChecked().servers } catch { configurations = []; errorMessage = error.localizedDescription } }
    func add(displayName: String, endpoint: String) { do { var registry = MCPServerRegistry(store: store); let value = registry.addHTTPServer(displayName: displayName, endpoint: endpoint); try store.save(registry.document); configurations = registry.servers; _ = value; errorMessage = nil } catch { errorMessage = error.localizedDescription } }
    func update(_ configuration: MCPServerConfiguration) { do { var registry = MCPServerRegistry(store: store); try registry.update(configuration); configurations = registry.servers; errorMessage = nil } catch { errorMessage = error.localizedDescription } }
    func remove(id: String) async { await connections[id]?.disconnect(); connections[id] = nil; selections[id] = nil; do { var registry = MCPServerRegistry(store: store); try registry.remove(id: id); configurations = registry.servers; onToolsChanged?(selectedTools) } catch { errorMessage = error.localizedDescription } }
    func connect(id: String) async throws {
        guard let configuration = configurations.first(where: { $0.id == id }) else { return }
        let connection = connections[id] ?? MCPConnectionManager(store: store)
        connection.onServerInvocation = { [weak self] tool, arguments, result, status, duration in
            self?.onInvocation?(ToolExecution(serverName: configuration.displayName, tool: tool, arguments: arguments, result: result, status: status, durationMilliseconds: duration))
        }
        connections[id] = connection
        try await connection.connect(server: configuration)
        selections[id] = connection.selectedToolNames
        onToolsChanged?(selectedTools)
    }
    func disconnect(id: String) async { await connections[id]?.disconnect(); selections[id] = []; onToolsChanged?(selectedTools) }
    func connectAutomatically() async { for configuration in configurations where configuration.enabled && configuration.autoConnect { do { try await connect(id: configuration.id) } catch { errorMessage = "\(configuration.displayName): \(error.localizedDescription)" } } }
    func tools(for serverID: String) -> [MCPToolCatalogEntry] { connections[serverID]?.catalog ?? [] }
    func selectedNames(for serverID: String) -> Set<String> { selections[serverID] ?? [] }
    func select(serverID: String, names: Set<String>) async throws -> [any FoundationModels.Tool] {
        guard let connection = connections[serverID] else { throw MCPConnectionError.serverDisabled }
        let previous = selections[serverID] ?? []
        let selection = try await connection.selectTools(named: names)
        selections[serverID] = names
        let count = selectedCount
        let tokens = schemaTokens
        if count > 5 { _ = try? await connection.selectTools(named: previous); selections[serverID] = previous; throw MCPToolBudgetError.tooManyTools(count, 5) }
        if tokens > MCPToolBudget().schemaTokenBudget { _ = try? await connection.selectTools(named: previous); selections[serverID] = previous; throw MCPToolBudgetError.budgetExceeded(tokens, MCPToolBudget().schemaTokenBudget) }
        errorMessage = nil
        onToolsChanged?(selectedTools)
        return selectedTools
    }
}
