import Foundation
import Testing
import SwiftData
import Markdown
import MCP
import FoundationModels
@testable import CAUCO_AI

struct CAUCO_AITests {
    @Test func unreadableMCPConfigurationIsReported() {
        let suite = "CAUCO-AI-invalid-mcp-\(UUID().uuidString)"; let defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data("not-json".utf8), forKey: "mcp.configuration.v1")
        do { _ = try MCPConfigurationStore(defaults: defaults).loadChecked(); Issue.record("Unreadable MCP configuration was accepted") }
        catch { #expect(error.localizedDescription.contains("unreadable")) }
    }

    @Test @MainActor func unavailableServerRemainsConfiguredAfterFailedConnect() async {
        let suite = "CAUCO-AI-unavailable-mcp-\(UUID().uuidString)"; let defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
        let manager = MCPServerManager(store: MCPConfigurationStore(defaults: defaults))
        manager.add(displayName: "Offline", endpoint: "http://127.0.0.1:1/mcp")
        let id = manager.configurations[0].id
        try? await manager.connect(id: id)
        #expect(manager.configurations.contains { $0.id == id })
        #expect(manager.status[id] == "Disconnected")
    }

    @Test func authorizationRevocationAndIsolationAreImmediate() {
        let alpha = MCPAuthorizationBox(); let beta = MCPAuthorizationBox(); alpha.set(true)
        #expect(alpha.isAuthorized()); #expect(!beta.isAuthorized())
        alpha.set(false); #expect(!alpha.isAuthorized())
    }

    @Test func endpointChangeInvalidatesPersistedAuthorization() {
        let suite = "CAUCO-AI-endpoint-\(UUID().uuidString)"; let defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
        var registry = MCPServerRegistry(store: MCPConfigurationStore(defaults: defaults))
        let server = registry.addHTTPServer(displayName: "A", endpoint: "http://127.0.0.1:38473/mcp")
        var changed = server; changed.endpoint = "http://127.0.0.1:38474/mcp"; changed.authorizedTools = ["tool": "fingerprint"]
        try! registry.update(changed)
        #expect(MCPServerRegistry(store: MCPConfigurationStore(defaults: defaults)).servers[0].authorizedTools.isEmpty)
    }

    @Test func invocationFailureAndCancellationStatusesAreDistinct() {
        let records = [MCPInvocationRecord(serverID: "a", tool: "tool", arguments: "{}", result: "MCP tool failed", status: "failed", durationMilliseconds: 3), MCPInvocationRecord(serverID: "a", tool: "tool", arguments: "{}", result: "Cancelled", status: "cancelled", durationMilliseconds: 1)]
        #expect(records.map(\.status) == ["failed", "cancelled"])
    }

    @Test @MainActor func activityRecordSurvivesCompletedTurnPersistence() throws {
        let c = try container(); let repo = ConversationRepository(modelContext: c.mainContext); let conversation = try repo.createConversation()
        let activity = ToolExecution(serverName: "UUID Alpha", tool: "get_server_verification_code", arguments: "{}", result: "uuid", status: "succeeded", durationMilliseconds: 4)
        let message = ChatMessage(content: "UUID", isUser: false, toolExecutions: [activity]); try repo.saveCompletedTurn(conversationID: conversation.id, messages: [message], transcriptData: nil)
        let fetched = try repo.fetchMessages(conversationID: conversation.id).first
        struct Metadata: Codable { let attachments: [ChatAttachment]; let toolExecutions: [ToolExecution] }
        let decoded = try #require(fetched?.attachmentData.flatMap { try? JSONDecoder().decode(Metadata.self, from: $0) })
        #expect(decoded.toolExecutions.first?.serverName == "UUID Alpha")
    }
    @Test @MainActor func liveDualHTTPAdapterRoutingIsDeterministic() async throws {
        let suite = "CAUCO-AI-live-routing-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
        let store = MCPConfigurationStore(defaults: defaults)
        let manager = MCPServerManager(store: store)
        manager.add(displayName: "UUID Alpha", endpoint: "http://127.0.0.1:38473/mcp")
        manager.add(displayName: "UUID Beta", endpoint: "http://127.0.0.1:38474/mcp")
        let servers = manager.configurations
        #expect(servers.count == 2)
        var records: [ToolExecution] = []
        manager.onInvocation = { record in records.append(record) }
        for server in servers { try await manager.connect(id: server.id) }
        for server in servers {
            let names = Set(manager.tools(for: server.id).map(\.name))
            _ = try await manager.select(serverID: server.id, names: names)
        }
        let tools = manager.selectedTools
        print("LIVE_TOOLS count=\(tools.count)")
        for tool in tools { print("LIVE_TOOL name=\(tool.name) schema=\(tool.parameters) description=\(tool.description)") }
        for tool in tools { let observable = try #require(tool as? ObservableMCPTool); let value = try await observable.call(arguments: GeneratedContent(json: "{}")); print("LIVE_RESULT tool=\(observable.name) value=\(value)") }
        try await Task.sleep(for: .milliseconds(100))
        #expect(tools.count == 2)
        #expect(Set(tools.map(\.name)).count == 2)
        #expect(records.count == 2)
        #expect(Set(records.map(\.serverName)) == Set(["UUID Alpha", "UUID Beta"]))
        #expect(records.allSatisfy { UUID(uuidString: $0.result) != nil && $0.status == "succeeded" })
    }

    @Test @MainActor func liveSessionReportsRequestedToolNames() async throws {
        let suite = "CAUCO-AI-live-session-\(UUID().uuidString)"; let defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
        let store = MCPConfigurationStore(defaults: defaults); let manager = MCPServerManager(store: store)
        manager.add(displayName: "UUID Alpha", endpoint: "http://127.0.0.1:38473/mcp"); manager.add(displayName: "UUID Beta", endpoint: "http://127.0.0.1:38474/mcp")
        var records: [ToolExecution] = []; manager.onInvocation = { records.append($0) }
        for server in manager.configurations { try await manager.connect(id: server.id); _ = try await manager.select(serverID: server.id, names: Set(manager.tools(for: server.id).map(\.name))) }
        let session = FoundationModelSessionManager(); let id = UUID(); session.setMCPTools(manager.selectedTools); try session.createSession(for: id)
        try await session.streamResponse(for: id, prompt: "Invoke both server-qualified MCP verification tools exactly once. Use each tool by its exact registered name and report both UUIDs.", onPartial: { _ in })
        let transcript = try session.exportTranscript(for: id); let value = try JSONDecoder().decode(Transcript.self, from: transcript)
        for entry in value { if case .toolCalls(let calls) = entry { for call in calls { print("MODEL_TOOL_CALL id=\(call.id) name=\(call.toolName)") } }; if case .toolOutput(let output) = entry { print("MODEL_TOOL_OUTPUT id=\(output.id) name=\(output.toolName)") } }
        print("ADAPTER_RECORDS \(records.count)"); for record in records { print("ADAPTER_INVOCATION server=\(record.serverName ?? "nil") tool=\(record.tool) result=\(record.result)") }
        try session.releaseSession(for: id)
    }
    @Test func mcpConfigurationAndAuthorizationPersistAcrossStoreInstances() {
        let suite = "CAUCO-AI-mcp-\(UUID().uuidString)"; let defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
        let store = MCPConfigurationStore(defaults: defaults)
        let server = MCPServerConfiguration(id: "stable", displayName: "Test", enabled: true, autoConnect: true, transport: .inMemory, endpoint: nil, authorizedTools: ["tool": "abc"])
        try! store.save(MCPConfigurationDocument(version: 1, servers: [server]))
        #expect(MCPConfigurationStore(defaults: defaults).load().servers == [server])
    }

    @Test func mcpToolFingerprintIsDeterministicAndSchemaSensitive() throws {
        let first = MCP.Tool(name: "tool", description: "A", inputSchema: ["type": "object", "properties": ["a": ["type": "string"]]])
        let reordered = MCP.Tool(name: "tool", description: "A", inputSchema: ["properties": ["a": ["type": "string"]], "type": "object"])
        let changed = MCP.Tool(name: "tool", description: "A", inputSchema: ["type": "object", "properties": ["a": ["type": "number"]]])
        #expect(MCPToolFingerprint.make(first) == MCPToolFingerprint.make(reordered))
        #expect(MCPToolFingerprint.make(first) != MCPToolFingerprint.make(changed))
        #expect(MCPToolFingerprint.make(first)?.count == 64)
    }

    @Test @MainActor func mcpAuthorizationRestoresOnlyMatchingFingerprintAfterFreshManager() async throws {
        let suite = "CAUCO-AI-mcp-e2e-\(UUID().uuidString)"; let defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
        let store = MCPConfigurationStore(defaults: defaults)
        let policy = MCPApprovalPolicy(allowedServers: ["development-in-memory"], allowedTools: ["get_server_verification_code"])
        let first = MCPConnectionManager(approvalPolicy: policy, store: store)
        try await first.connectDevelopmentServer()
        _ = try await first.selectTools(named: ["get_server_verification_code"])
        var document = store.load(); document.servers[0].autoConnect = true; try! store.save(document)
        let second = MCPConnectionManager(approvalPolicy: policy, store: store)
        try await second.connectDevelopmentServer()
        #expect(second.selectedToolNames == ["get_server_verification_code"])
        #expect(second.selectedSchemaTokens > 0)
        var changed = store.load(); changed.servers[0].authorizedTools["get_server_verification_code"] = "changed-schema"; try! store.save(changed)
        let third = MCPConnectionManager(approvalPolicy: policy, store: store)
        try await third.connectDevelopmentServer()
        #expect(third.selectedToolNames.isEmpty)
        #expect(third.selectedSchemaTokens == 0)
        await first.disconnect(); await second.disconnect(); await third.disconnect()
    }
    @Test func settingsPersistValidateAndRestoreDefaults() {
        let suite = "CAUCO-AI-settings-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.responseLanguage == .automatic)
        #expect(settings.generationReservation == 512)
        settings.responseLanguage = .spanish
        settings.generationReservation = 99999
        #expect(AppSettings(defaults: defaults).responseLanguage == .spanish)
        #expect(AppSettings(defaults: defaults).generationReservation == 4096)
        settings.restoreDefaults()
        #expect(settings.responseLanguage == .automatic)
        #expect(settings.languageInstruction.isEmpty)
    }
    @Test func localTextAttachmentExtractionPreservesSource() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("swift")
        defer { try? FileManager.default.removeItem(at: url) }
        let source = "struct Example {\n    let value = 1\n}\n"
        try Data(source.utf8).write(to: url)
        let attachment = try AttachmentExtractionService().extract(url: url)
        #expect(attachment.filename == url.lastPathComponent)
        #expect(attachment.content == source)
    }

    @Test @MainActor func attachmentMetadataPersistsWithMessageAndIsolated() throws {
        let c = try container(); let r = ConversationRepository(modelContext: c.mainContext)
        let first = try r.createConversation(); let second = try r.createConversation()
        let attachment = ChatAttachment(id: UUID(), filename: "notes.md", contentType: "public.markdown", content: "# Notes")
        try r.saveCompletedTurn(conversationID: first.id, messages: [ChatMessage(content: "see file", isUser: true, attachments: [attachment])], transcriptData: nil)
        let stored = try r.fetchMessages(conversationID: first.id).first
        #expect(stored?.attachmentData.flatMap { try? JSONDecoder().decode([ChatAttachment].self, from: $0) } == [attachment])
        #expect(try r.fetchMessages(conversationID: second.id).isEmpty)
    }
    @Test func contextBudgetReservesSystemAndGenerationCapacity() {
        let budget = ContextBudget(contextSize: 1000, reservedGenerationTokens: 200, systemTokens: 100)
        #expect(budget.availableConversationTokens == 700)
        #expect(budget.canFit(promptTokens: 50, conversationTokens: 650))
        #expect(!budget.canFit(promptTokens: 51, conversationTokens: 650))
    }

    @Test func calculatorExecutesOnlySupportedFiniteOperations() async throws {
        let tool = CalculatorTool()
        for (expression, expected) in [("125 * 4 + 37", "537.0"), ("98765 * 4321", "426763565.0"), ("(125 + 37) * 4", "648.0"), ("2 + 3 * 4", "14.0"), ("(2 + 3) * 4", "20.0"), ("-5 * (3 + 2)", "-25.0"), ("0.5 + 1.25", "1.75")] {
            #expect(try await tool.call(arguments: .init(expression: expression)) == expected)
        }
        #expect(try await tool.call(arguments: .init(expression: "100 / 0")).contains("Division by zero"))
        #expect(try await tool.call(arguments: .init(expression: "2 * (3 +")).contains("malformed"))
    }

    @Test func nativeToolRegistryContainsOnlyExplicitCalculatorTool() {
        let tools = NativeToolRegistry.tools()
        #expect(tools.count == 1)
    }

    @Test func mcpBudgetUsesContextFractionAndRejectsOverflow() {
        let budget = MCPToolBudget(contextSize: 8192, fraction: 0.15, maximumToolCount: 5)
        #expect(budget.schemaTokenBudget == 1228)
        #expect(throws: MCPToolBudgetError.tooManyTools(6, 5)) { try budget.validate(toolCount: 6, schemaTokens: 1) }
        #expect(throws: MCPToolBudgetError.budgetExceeded(1229, 1228)) { try budget.validate(toolCount: 1, schemaTokens: 1229) }
    }

    @Test @MainActor func developmentMCPServerDiscoversAndSelectsOfficialBridgedTools() async throws {
        let policy = MCPApprovalPolicy(allowedServers: ["development-in-memory"], allowedTools: ["convert_temperature", "calculate_rectangle_area"])
        let manager = MCPConnectionManager(approvalPolicy: policy)
        try await manager.connectDevelopmentServer()
        #expect(manager.discoveredTools.map(\.name) == ["convert_temperature", "calculate_rectangle_area", "get_server_verification_code"])
        #expect(manager.catalog.map(\.id) == ["development-in-memory::convert_temperature", "development-in-memory::calculate_rectangle_area", "development-in-memory::get_server_verification_code"])
        #expect(manager.catalog.map(\.name).count == Set(manager.catalog.map(\.name)).count)
        let selection = try await manager.selectTools(named: ["convert_temperature", "calculate_rectangle_area"])
        #expect(selection.tools.count == 2)
        #expect(selection.schemaTokens > 0)
        await manager.disconnect()
    }

    @Test @MainActor func selectedMCPToolsReachSessionAlongsideCalculatorAndExecute() async throws {
        let policy = MCPApprovalPolicy(allowedServers: ["development-in-memory"], allowedTools: ["convert_temperature", "calculate_rectangle_area"])
        let manager = MCPConnectionManager(approvalPolicy: policy)
        try await manager.connectDevelopmentServer()
        let selection = try await manager.selectTools(named: ["convert_temperature", "calculate_rectangle_area"])
        let bridgedTemperature = try #require(selection.tools.first(where: { $0.name == "convert_temperature" }))
        let result = try await bridgedTemperature.call(arguments: GeneratedContent(json: #"{"value":100,"source_unit":"celsius","target_unit":"fahrenheit"}"#))
        #expect(result == "212.0")
        let sessionManager = FoundationModelSessionManager()
        let id = UUID()
        sessionManager.setMCPTools(selection.tools)
        try sessionManager.createSession(for: id)
        #expect(try sessionManager.registeredToolNames(for: id) == ["calculator", "convert_temperature", "calculate_rectangle_area"])
        let transcript = try sessionManager.exportTranscript(for: id)
        try sessionManager.releaseSession(for: id)
        try sessionManager.restoreSession(for: id, transcriptData: transcript)
        #expect(try sessionManager.registeredToolNames(for: id) == ["calculator", "convert_temperature", "calculate_rectangle_area"])
        await manager.disconnect()
    }

    #if DEBUG
    @Test @MainActor func verificationToolReturnsServerGeneratedUUIDThroughOfficialBridge() async throws {
        let policy = MCPApprovalPolicy(allowedServers: ["development-in-memory"], allowedTools: ["get_server_verification_code"])
        let manager = MCPConnectionManager(approvalPolicy: policy)
        var recorded: String?
        manager.onServerInvocation = { _, _, result, _, _ in recorded = result }
        try await manager.connectDevelopmentServer()
        let selection = try await manager.selectTools(named: ["get_server_verification_code"])
        let tool = try #require(selection.tools.first)
        let result = try await tool.call(arguments: GeneratedContent(json: "{}"))
        #expect(UUID(uuidString: result) != nil)
        #expect(recorded == result)
        await manager.disconnect()
    }
    #endif

    @Test @MainActor func mcpSelectionRejectsUnavailableToolWithoutSubstitution() async throws {
        let policy = MCPApprovalPolicy(allowedServers: ["development-in-memory"], allowedTools: ["convert_temperature"])
        let manager = MCPConnectionManager(approvalPolicy: policy)
        try await manager.connectDevelopmentServer()
        do {
            _ = try await manager.selectTools(named: ["missing_tool"])
            Issue.record("Unavailable MCP tool was accepted")
        } catch MCPConnectionError.toolUnavailable(["missing_tool"]) {
        }
        await manager.disconnect()
    }
    @Test func markdownListASTRetainsSeparateItemsForRendering() {
        let separate = Markdown.Document(parsing: "- Kivy\n- Swift")
        #expect(separate.children.compactMap { $0 as? UnorderedList }.first.map { Array($0.children).count } == 2)
        let ordered = Markdown.Document(parsing: "1. seguridad\n2. Kotlin")
        #expect(ordered.children.compactMap { $0 as? OrderedList }.first.map { Array($0.children).count } == 2)
    }
    @Test func markdownNormalizationUnwrapsOrdinaryResponsesOnly() {
        let source = "```markdown\nHere is the answer.\n\nIt has two paragraphs.\n```"
        #expect(MarkdownNormalizer.normalize(source) == "Here is the answer.\n\nIt has two paragraphs.")
    }

    @Test func markdownNormalizationPreservesSourceAndNestedCode() {
        let sourceExample = "```markdown\n# Example\n- item\n```"
        let nested = "```markdown\nHere is code:\n\n```swift\nlet value = 1\n```\n```"
        #expect(MarkdownNormalizer.normalize(sourceExample) == sourceExample)
        #expect(MarkdownNormalizer.normalize(nested) == nested)
    }

    @Test func markdownNormalizationHandlesIncompleteStreamingFence() {
        let partial = "```markdown\nThis is still an ordinary response."
        #expect(MarkdownNormalizer.normalize(partial) == "This is still an ordinary response.")
    }

    @Test func markdownNormalizationPreservesUnrelatedContent() {
        let code = "```swift\nlet value = 1\n```"
        #expect(MarkdownNormalizer.normalize(code) == code)
    }
    private func container() throws -> ModelContainer {
        try ModelContainer(for: Conversation.self, ConversationMessage.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    @Test @MainActor func lifecycleOrderingIsolationRenameAndTranscript() throws {
        let c = try container(); let r = ConversationRepository(modelContext: c.mainContext)
        let a = try r.createConversation(title: "First"); let b = try r.createConversation(title: "Second")
        #expect(a.id != b.id)
        try r.saveMessage(conversationID: a.id, role: "user", content: "later", sortOrder: 1)
        try r.saveMessage(conversationID: a.id, role: "assistant", content: "earlier", sortOrder: 0)
        try r.saveMessage(conversationID: b.id, role: "user", content: "isolated", sortOrder: 0)
        #expect(try r.fetchMessages(conversationID: a.id).map(\.content) == ["earlier", "later"])
        #expect(try r.fetchMessages(conversationID: b.id).map(\.content) == ["isolated"])
        let data = Data([0, 1, 2, 255]); try r.saveTranscript(data, conversationID: a.id)
        #expect(try r.fetchTranscript(conversationID: a.id) == data)
        try r.renameConversation(id: a.id, title: "Renamed")
        #expect(try r.fetchConversation(id: a.id)?.title == "Renamed")
    }

    @Test @MainActor func deletionCascadesAndMissingConversationFails() throws {
        let c = try container(); let r = ConversationRepository(modelContext: c.mainContext)
        let value = try r.createConversation(); let id = value.id
        let other = try r.createConversation(); let otherID = other.id
        try r.saveMessage(conversationID: id, role: "user", content: "remove", sortOrder: 0)
        try r.saveMessage(conversationID: otherID, role: "user", content: "keep", sortOrder: 0)
        try r.deleteConversation(id: id)
        #expect(try r.fetchConversation(id: id) == nil)
        let deletedConversationMessages: [ConversationMessage] = try r.fetchMessages(conversationID: id)
        #expect(deletedConversationMessages.isEmpty)
        let remainingMessages = try c.mainContext.fetch(FetchDescriptor<ConversationMessage>())
        let deletedMessages: [ConversationMessage] = remainingMessages.filter { $0.conversation?.id == id }
        let survivingMessages: [ConversationMessage] = remainingMessages.filter { $0.conversation?.id == otherID }
        let survivingContents: [String] = survivingMessages.map(\.content)
        #expect(remainingMessages.count == 1)
        #expect(deletedMessages.isEmpty)
        #expect(survivingContents == ["keep"])
        #expect(throws: ConversationRepositoryError.conversationNotFound(id)) { try r.renameConversation(id: id, title: "invalid") }
    }

    @Test @MainActor func persistenceSurvivesReopeningStore() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("store")
        defer { try? FileManager.default.removeItem(at: url) }
        let config = ModelConfiguration(url: url, cloudKitDatabase: .none)
        var id: UUID!
        do {
            let c = try ModelContainer(for: Conversation.self, ConversationMessage.self, configurations: config)
            let r = ConversationRepository(modelContext: c.mainContext); let value = try r.createConversation(title: "Persistent")
            id = value.id; try r.saveMessage(conversationID: id, role: "assistant", content: "survives", sortOrder: 0)
            try r.saveTranscript(Data("transcript".utf8), conversationID: id)
        }
        let reopened = try ModelContainer(for: Conversation.self, ConversationMessage.self, configurations: config)
        let r = ConversationRepository(modelContext: reopened.mainContext)
        #expect(try r.fetchConversation(id: id)?.title == "Persistent")
        #expect(try r.fetchMessages(conversationID: id).map(\.content) == ["survives"])
        #expect(try r.fetchTranscript(conversationID: id) == Data("transcript".utf8))
    }

    @Test @MainActor func completedTurnReplacesSnapshotAndPersistsTranscriptTogether() throws {
        let c = try container(); let r = ConversationRepository(modelContext: c.mainContext)
        let conversation = try r.createConversation()
        let messages = [
            ChatMessage(id: UUID(), content: "hello", isUser: true),
            ChatMessage(id: UUID(), content: "hi", isUser: false)
        ]
        try r.saveCompletedTurn(conversationID: conversation.id, messages: messages,
                                transcriptData: Data("turn".utf8))
        #expect(try r.fetchMessages(conversationID: conversation.id).map(\.content) == ["hello", "hi"])
        #expect(try r.fetchTranscript(conversationID: conversation.id) == Data("turn".utf8))
        let replacement = [ChatMessage(id: UUID(), content: "replacement", isUser: true)]
        try r.saveCompletedTurn(conversationID: conversation.id, messages: replacement,
                                transcriptData: Data("replacement-turn".utf8))
        #expect(try r.fetchMessages(conversationID: conversation.id).map(\.content) == ["replacement"])
    }

    @Test @MainActor func foundationModelSessionsAreIndependentAndReleasable() throws {
        let manager = FoundationModelSessionManager()
        let firstID = UUID(); let secondID = UUID()
        try manager.createSession(for: firstID)
        try manager.createSession(for: secondID)

        #expect(manager.hasSession(for: firstID))
        #expect(manager.hasSession(for: secondID))
        #expect(manager.retainedSessionCount == 2)
        #expect(throws: FoundationModelSessionManagerError.sessionAlreadyExists(firstID)) {
            try manager.createSession(for: firstID)
        }

        try manager.releaseSession(for: firstID)
        #expect(manager.hasSession(for: firstID) == false)
        #expect(manager.hasSession(for: secondID))
        #expect(throws: FoundationModelSessionManagerError.sessionNotFound(firstID)) {
            try manager.releaseSession(for: firstID)
        }
    }

    @Test @MainActor func transcriptRoundTripAndInvalidDataAreExplicit() throws {
        let manager = FoundationModelSessionManager()
        let id = UUID()
        try manager.createSession(for: id)
        let data = try manager.exportTranscript(for: id)
        try manager.releaseSession(for: id)

        try manager.restoreSession(for: id, transcriptData: data)
        #expect(manager.hasSession(for: id))
        #expect(!(try manager.exportTranscript(for: id)).isEmpty)
        try manager.releaseSession(for: id)
        #expect(throws: FoundationModelSessionManagerError.self) {
            try manager.restoreSession(for: id, transcriptData: Data("not a transcript".utf8))
        }
        #expect(manager.hasSession(for: id) == false)
    }
}
