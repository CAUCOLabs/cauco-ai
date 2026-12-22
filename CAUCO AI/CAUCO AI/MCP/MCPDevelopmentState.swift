import Foundation
import Observation
import FoundationModels

@MainActor
@Observable
final class MCPDevelopmentState {
    static let shared = MCPDevelopmentState()
    let manager = MCPConnectionManager(approvalPolicy: MCPApprovalPolicy(allowedServers: ["development-in-memory"], allowedTools: ["convert_temperature", "calculate_rectangle_area", "get_server_verification_code"]))
    var isConnecting = false
    var error: String?
    var selectedNames: Set<String> = []
    var selectedTools: [any Tool] = []
    var schemaTokens = 0
    var budgetTokens = MCPToolBudget().schemaTokenBudget
    var status: String { manager.status }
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
        do { try await manager.connectDevelopmentServer(); self.error = nil } catch { self.error = "Unable to connect to the development MCP server." }
    }
    func disconnect() async { await manager.disconnect(); selectedNames = []; selectedTools = []; schemaTokens = 0 }
    func setSelection(_ name: String, isSelected: Bool) async {
        var next = selectedNames
        if isSelected { next.insert(name) } else { next.remove(name) }
        do { let selection = try await manager.selectTools(named: next); selectedNames = next; selectedTools = selection.tools; schemaTokens = selection.schemaTokens; error = nil; onSelectionChanged?(selection.tools) }
        catch let caught { self.error = caught is MCPToolBudgetError ? "Selected MCP tools exceed the native schema budget." : (caught as? LocalizedError)?.errorDescription ?? "MCP tool selection was rejected." }
    }
}
