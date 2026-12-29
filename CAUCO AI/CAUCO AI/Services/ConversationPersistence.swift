import SwiftData

enum ConversationPersistence {
    static func makeContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(cloudKitDatabase: .none)
        return try ModelContainer(
            for: Conversation.self, ConversationMessage.self, ConversationProject.self,
            configurations: configuration
        )
    }
}
