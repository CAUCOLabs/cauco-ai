import Foundation
import Testing
import SwiftData
@testable import CAUCO_AI

@MainActor
struct ConversationProjectRepositoryTests {
    private func withStore(_ body: (ModelContainer) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cauco-project-tests-\(UUID().uuidString).store")
        let configuration = ModelConfiguration(url: url, cloudKitDatabase: .none)
        do {
            let container = try ModelContainer(for: Conversation.self, ConversationMessage.self, ConversationProject.self, configurations: configuration)
            try body(container)
        }
        try FileManager.default.removeItem(at: url)
    }

    @Test func persistentStorePreservesConversationDataAcrossReopen() throws {
        try withStore { container in
        let id = UUID(); let created = Date(timeIntervalSince1970: 100); let modified = Date(timeIntervalSince1970: 200)
        do {
            let repository = ConversationRepository(modelContext: container.mainContext)
            let conversation = Conversation(id: id, title: "Legacy", createdAt: created, modifiedAt: modified, transcriptData: Data("transcript".utf8))
            container.mainContext.insert(conversation)
            try repository.saveMessage(conversationID: id, role: "user", content: "hello", sortOrder: 0)
            conversation.modifiedAt = modified
            try repository.save()
        }
        let url = container.configurations.first!.url
        let reopened = try ModelContainer(for: Conversation.self, ConversationMessage.self, ConversationProject.self, configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let repository = ConversationRepository(modelContext: reopened.mainContext)
        let value = try #require(try repository.fetchConversation(id: id))
        #expect(value.id == id); #expect(value.createdAt == created); #expect(value.modifiedAt == modified)
        #expect(value.transcriptData == Data("transcript".utf8)); #expect(try repository.fetchMessages(conversationID: id).map(\.content) == ["hello"])
        }
    }

    @Test func projectCreationRenamingAndMovePreserveContentsAndTimestamp() throws {
        try withStore { container in
        let repository = ConversationRepository(modelContext: container.mainContext)
        let first = try repository.createConversation(title: "One"); let second = try repository.createConversation(title: "Two")
        let timestamp = first.modifiedAt; let project = try repository.createProject(name: "  Work  ", conversationIDs: [first.id, second.id])
        try repository.renameProject(id: project.id, name: "Renamed"); try repository.assign([first.id, second.id], to: project.id)
        #expect(try repository.fetchProjects().first?.name == "Renamed")
        #expect(try repository.fetchConversation(id: first.id)?.modifiedAt == timestamp)
        #expect(try repository.fetchConversation(id: first.id)?.messages.isEmpty == true)
        }
    }

    @Test func invalidProjectNamesIDsAndRemovalAreRejectedSafely() throws {
        try withStore { container in
        let repository = ConversationRepository(modelContext: container.mainContext); let conversation = try repository.createConversation()
        #expect(throws: ConversationRepositoryError.self) { try repository.createProject(name: "   ") }
        #expect(throws: ConversationRepositoryError.self) { try repository.assign([conversation.id], to: UUID()) }
        #expect(throws: ConversationRepositoryError.self) { try repository.assign([UUID()], to: nil) }
        let project = try repository.createProject(name: "P", conversationIDs: [conversation.id]); try repository.assign([conversation.id], to: nil)
        #expect(try repository.fetchConversation(id: conversation.id)?.projectID == nil)
        #expect(try repository.fetchProjects().contains { $0.id == project.id })
        }
    }

    @Test func deletingProjectPreservesOrDeletesConversationsAsRequested() throws {
        try withStore { container in
        let repository = ConversationRepository(modelContext: container.mainContext)
        let preserved = try repository.createConversation(); let project = try repository.createProject(name: "Keep", conversationIDs: [preserved.id])
        try repository.deleteProject(id: project.id, includingConversations: false)
        #expect(try repository.fetchConversation(id: preserved.id) != nil); #expect(try repository.fetchConversation(id: preserved.id)?.projectID == nil)
        let deleted = try repository.createConversation(); let doomed = try repository.createProject(name: "Delete", conversationIDs: [deleted.id])
        try repository.deleteProject(id: doomed.id, includingConversations: true)
        #expect(try repository.fetchConversation(id: deleted.id) == nil)
        }
    }

    @Test func groupedConversationIsAvailableToHistoricalRetrieval() throws {
        try withStore { container in
        let repository = ConversationRepository(modelContext: container.mainContext); let conversation = try repository.createConversation(title: "Grouped History")
        try repository.saveMessage(conversationID: conversation.id, role: "user", content: "grouped evidence", sortOrder: 0)
        _ = try repository.createProject(name: "History", conversationIDs: [conversation.id])
        let result = try repository.resolveHistorical(input: "what happened in chat grouped history") { _ in [] }
        guard case .found(let match) = result else { Issue.record("Expected grouped conversation history"); return }
        #expect(match.conversation.id == conversation.id); #expect(match.messages.first?.content == "grouped evidence")
        }
    }

    @Test func renamePreservesIdentityContentAndHistoricalTitleLookup() throws {
        try withStore { container in
        let repository = ConversationRepository(modelContext: container.mainContext)
        let value = try repository.createConversation(title: "Before")
        try repository.saveMessage(conversationID: value.id, role: "user", content: "kept", sortOrder: 0)
        let transcript = Data("kept transcript".utf8); try repository.saveTranscript(transcript, conversationID: value.id)
        let project = try repository.createProject(name: "Membership", conversationIDs: [value.id])
        try repository.renameConversation(id: value.id, title: "After")
        let renamed = try #require(try repository.fetchConversation(id: value.id))
        #expect(renamed.id == value.id); #expect(renamed.title == "After"); #expect(renamed.projectID == project.id)
        #expect(try repository.fetchMessages(conversationID: value.id).map(\.content) == ["kept"])
        #expect(try repository.fetchTranscript(conversationID: value.id) == transcript)
        let result = try repository.resolveHistorical(input: "what happened in chat after") { _ in [] }
        guard case .found(let match) = result else { Issue.record("Renamed title was not historically retrievable"); return }
        #expect(match.conversation.id == value.id)
        }
    }

    @Test func selectionAndContextTargetRulesUseProductionHelpers() {
        let a = UUID(); let b = UUID(); let unrelated = UUID(); let multi: Set<UUID> = [a, b]
        #expect(activeConversationForSelection(multi, current: unrelated) == unrelated)
        #expect(activeConversationForSelection([a], current: unrelated) == a)
        #expect(activeConversationForSelection([unrelated], conversationIDs: [a, b], current: a) == a)
        #expect(activeConversationForSelection([a], conversationIDs: [a, b], current: unrelated) == a)
        #expect(contextMenuConversationIDs(selected: multi, target: unrelated) == [unrelated])
        #expect(contextMenuConversationIDs(selected: multi, target: a) == multi)
    }
}
