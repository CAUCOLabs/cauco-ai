import Foundation
import Testing
import SwiftData
@testable import CAUCO_AI

@MainActor
struct LegacyMigrationFixtureTests {
    @Test func createDeterministicLegacyStore() throws {
        let path = try #require(ProcessInfo.processInfo.environment["CAUCO_MIGRATION_STORE_PATH"])
        let url = URL(fileURLWithPath: path)
        let container = try ModelContainer(for: Conversation.self, ConversationMessage.self,
                                           configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let context = container.mainContext
        let alpha = Conversation(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!, title: "Legacy Alpha", createdAt: Date(timeIntervalSince1970: 1_700_000_000), modifiedAt: Date(timeIntervalSince1970: 1_700_000_100), transcriptData: Data("legacy-transcript-alpha".utf8))
        let beta = Conversation(id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!, title: "Legacy Beta", createdAt: Date(timeIntervalSince1970: 1_700_000_200), modifiedAt: Date(timeIntervalSince1970: 1_700_000_300), transcriptData: Data("legacy-transcript-beta".utf8))
        context.insert(alpha); context.insert(beta)
        context.insert(ConversationMessage(id: UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!, conversation: alpha, role: "user", content: "alpha message", createdAt: Date(timeIntervalSince1970: 1_700_000_010), sortOrder: 0))
        context.insert(ConversationMessage(id: UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!, conversation: beta, role: "assistant", content: "beta message", createdAt: Date(timeIntervalSince1970: 1_700_000_210), sortOrder: 0, attachmentData: Data("artifact-metadata-beta".utf8)))
        try context.save()
    }
}
