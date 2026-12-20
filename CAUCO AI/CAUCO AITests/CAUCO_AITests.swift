import Foundation
import Testing
import SwiftData
@testable import CAUCO_AI

struct CAUCO_AITests {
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
}
