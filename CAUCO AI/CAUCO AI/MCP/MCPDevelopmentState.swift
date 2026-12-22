import Foundation
import Observation
import FoundationModels

#if DEBUG

@MainActor
@Observable
final class MCPDevelopmentState {
    static let shared = MCPDevelopmentState()
    let manager = MCPConnectionManager(approvalPolicy: MCPApprovalPolicy(allowedServers: ["development-in-memory"], allowedTools: ["convert_temperature", "calculate_rectangle_area", "get_server_verification_code"]))
    var isConnecting = false
    var error: String?
    var httpEndpoint = "http://127.0.0.1:38473/mcp"
    var selectedNames: Set<String> = []
    var selectedTools: [any Tool] = []
    var schemaTokens = 0
    var budgetTokens = MCPToolBudget().schemaTokenBudget
    var status: String { manager.status }
    var serverConfiguration: MCPServerConfiguration? { manager.registry.servers.first(where: { $0.id == "development-in-memory" }) }
    var catalog: [MCPToolCatalogEntry] { manager.catalog }
    var discoveredNames: [String] { catalog.map(\.name) }
    var onSelectionChanged: (@MainActor ([any Tool]) -> Void)?
    var lastServerInvocation: (tool: String, arguments: String, result: String, status: String, duration: Int)?
    var onExecution: (@MainActor (ToolExecution) -> Void)?

    func connect() async {
        guard !isConnecting else { return }; isConnecting = true; defer { isConnecting = false }
        manager.onServerInvocation = { [weak self] tool, arguments, result, status, duration in
            self?.lastServerInvocation = (tool, arguments, result, status, duration)
            self?.onExecution?(ToolExecution(serverName: "cauco-development-mcp", tool: tool, arguments: arguments, result: result, status: status, durationMilliseconds: duration))
        }
        do { try await manager.connectDevelopmentServer(); selectedNames = manager.selectedToolNames; selectedTools = manager.restoredTools; schemaTokens = manager.selectedSchemaTokens; onSelectionChanged?(selectedTools); self.error = nil } catch { self.error = "Unable to connect to the development MCP server." }
    }
    func connectHTTP() async {
        guard !isConnecting else { return }; isConnecting = true; defer { isConnecting = false }
        // The manager owns one active transport. Switch away from the DEBUG
        // in-memory connection before attempting the requested HTTP endpoint.
        await manager.disconnect()
        selectedNames = []; selectedTools = []; schemaTokens = 0
        manager.onServerInvocation = { [weak self] tool, arguments, result, status, duration in
            self?.onExecution?(ToolExecution(serverName: "HTTP MCP server", tool: tool, arguments: arguments, result: result, status: status, durationMilliseconds: duration))
        }
        do { try await manager.connectHTTP(endpoint: httpEndpoint); selectedNames = manager.selectedToolNames; selectedTools = manager.restoredTools; schemaTokens = manager.selectedSchemaTokens; onSelectionChanged?(selectedTools); error = nil }
        catch let caught {
            selectedNames = []; selectedTools = []; schemaTokens = 0
            self.error = (caught as? LocalizedError)?.errorDescription ?? "Unable to connect to the HTTP MCP server."
        }
    }
    func startup() async {
        guard serverConfiguration?.enabled != false, serverConfiguration?.autoConnect == true else { return }
        for attempt in 0..<3 {
            if manager.status == "Connected" { return }
            await connect()
            if manager.status == "Connected" { return }
            try? await Task.sleep(for: .milliseconds(250 * (1 << attempt)))
        }
    }
    func disconnect() async { await manager.disconnect(); selectedNames = []; selectedTools = []; schemaTokens = 0 }
    func setSelection(_ name: String, isSelected: Bool) async {
        var next = selectedNames
        if isSelected { next.insert(name) } else { next.remove(name) }
        do { let selection = try await manager.selectTools(named: next); selectedNames = next; selectedTools = selection.modelTools; schemaTokens = selection.schemaTokens; error = nil; onSelectionChanged?(selection.modelTools) }
        catch let caught { self.error = caught is MCPToolBudgetError ? "Selected MCP tools exceed the native schema budget." : (caught as? LocalizedError)?.errorDescription ?? "MCP tool selection was rejected." }
    }
}
#else
@MainActor @Observable final class MCPDevelopmentState {
    static let shared = MCPDevelopmentState()
    let manager = MCPConnectionManager()
    var isConnecting = false; var error: String?; var selectedNames: Set<String> = []; var selectedTools: [any Tool] = []; var schemaTokens = 0; var budgetTokens = 0
    var status: String { "Unavailable" }; var catalog: [MCPToolCatalogEntry] { [] }; var discoveredNames: [String] { [] }; var serverConfiguration: MCPServerConfiguration? { nil }
    var onSelectionChanged: (@MainActor ([any Tool]) -> Void)?; var onExecution: (@MainActor (ToolExecution) -> Void)?
    func startup() async {} ; func connect() async {}; func disconnect() async {}; func setSelection(_ name: String, isSelected: Bool) async {}
}
#endif
