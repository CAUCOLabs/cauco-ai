import Foundation
import Testing
import SwiftData
@testable import CAUCO_AI

@MainActor
struct ConversationLegacyMigrationVerificationTests {
    @Test func openLegacyStoreVerifyMigrationAndProjectPersistence() throws {
        let path = try #require(ProcessInfo.processInfo.environment["CAUCO_MIGRATION_STORE_PATH"])
        let url = URL(fileURLWithPath: path)
        let container = try ModelContainer(for: Conversation.self, ConversationMessage.self, ConversationProject.self,
                                           configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let repository = ConversationRepository(modelContext: container.mainContext)
        let firstID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let secondID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let first = try #require(try repository.fetchConversation(id: firstID))
        let second = try #require(try repository.fetchConversation(id: secondID))
        #expect(first.projectID == nil); #expect(second.projectID == nil)
        #expect(first.title == "Legacy Alpha"); #expect(second.title == "Legacy Beta")
        #expect(first.createdAt == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(first.modifiedAt == Date(timeIntervalSince1970: 1_700_000_100))
        #expect(second.createdAt == Date(timeIntervalSince1970: 1_700_000_200))
        #expect(second.modifiedAt == Date(timeIntervalSince1970: 1_700_000_300))
        #expect(first.transcriptData == Data("legacy-transcript-alpha".utf8))
        #expect(second.transcriptData == Data("legacy-transcript-beta".utf8))
        let firstMessages = try repository.fetchMessages(conversationID: firstID)
        let secondMessages = try repository.fetchMessages(conversationID: secondID)
        #expect(firstMessages.map(\.id) == [UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!])
        #expect(firstMessages.map(\.content) == ["alpha message"])
        #expect(secondMessages.map(\.id) == [UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!])
        #expect(secondMessages.first?.attachmentData == Data("artifact-metadata-beta".utf8))

        let project = try repository.createProject(name: "Migrated Project", conversationIDs: [firstID, secondID])
        try repository.save()
        let reopened = try ModelContainer(for: Conversation.self, ConversationMessage.self, ConversationProject.self,
                                          configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let reopenedRepository = ConversationRepository(modelContext: reopened.mainContext)
        #expect(try reopenedRepository.fetchProjects().first?.id == project.id)
        #expect(try reopenedRepository.fetchConversation(id: firstID)?.projectID == project.id)
        #expect(try reopenedRepository.fetchConversation(id: secondID)?.projectID == project.id)
    }
}
