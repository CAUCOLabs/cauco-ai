import Foundation
import FoundationModels
import MCP

final class MCPAuthorizationBox: @unchecked Sendable {
    private let lock = NSLock(); private var authorized = false
    func set(_ value: Bool) { lock.lock(); authorized = value; lock.unlock() }
    func isAuthorized() -> Bool { lock.lock(); defer { lock.unlock() }; return authorized }
}

/// Application-level adapter around the official MCP Foundation Models bridge.
struct ObservableMCPTool: FoundationModels.Tool, Sendable {
    let serverID: String
    let originalName: String
    let name: String
    let description: String
    let parameters: GenerationSchema
    let bridge: Client.LanguageModelTool
    let isAuthorized: @Sendable () -> Bool
    let onInvocation: (@Sendable (MCPInvocationRecord) -> Void)?
    var includesSchemaInInstructions: Bool { true }

    init(serverID: String, displayName: String, modelName: String, bridge: Client.LanguageModelTool, authorized: @escaping @Sendable () -> Bool, onInvocation: (@Sendable (MCPInvocationRecord) -> Void)? = nil) throws {
        self.serverID = serverID; originalName = bridge.name
        name = "mcp_\(serverID.replacingOccurrences(of: "-", with: "_"))_\(modelName)"
        description = "\(displayName): \(bridge.description)"
        parameters = try GenerationSchema(jsonSchema: bridge.tool.inputSchema, name: name)
        self.bridge = bridge; isAuthorized = authorized; self.onInvocation = onInvocation
    }

    func call(arguments: GeneratedContent) async throws -> String {
        let started = Date(); let argumentText = (try? String(data: JSONEncoder().encode(MCP.Value(arguments)), encoding: .utf8)) ?? "{}"
        guard isAuthorized() else { throw MCPConnectionError.authorizationRequired }
        do {
            let result = try await bridge.call(arguments: arguments)
            // The pinned SDK converts MCP CallTool.Result.isError into the documented
            // `Error: ` result prefix. Transport failures still throw below.
            let status = result.hasPrefix("Error: ") ? "failed" : "succeeded"
            onInvocation?(MCPInvocationRecord(serverID: serverID, tool: originalName, arguments: argumentText, result: result, status: status, durationMilliseconds: Int(Date().timeIntervalSince(started) * 1000)))
            return result
        } catch is CancellationError {
            onInvocation?(MCPInvocationRecord(serverID: serverID, tool: originalName, arguments: argumentText, result: "Cancelled", status: "cancelled", durationMilliseconds: Int(Date().timeIntervalSince(started) * 1000)))
            throw CancellationError()
        } catch {
            onInvocation?(MCPInvocationRecord(serverID: serverID, tool: originalName, arguments: argumentText, result: "MCP tool failed", status: "failed", durationMilliseconds: Int(Date().timeIntervalSince(started) * 1000)))
            throw error
        }
    }
}

struct MCPInvocationRecord: Sendable, Equatable { let serverID: String; let tool: String; let arguments: String; let result: String; let status: String; let durationMilliseconds: Int }
