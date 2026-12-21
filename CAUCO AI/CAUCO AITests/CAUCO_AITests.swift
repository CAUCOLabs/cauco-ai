import Foundation
import Testing
import SwiftData
import Markdown
@testable import CAUCO_AI

struct CAUCO_AITests {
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
