import Foundation
import SwiftData

enum ConversationRepositoryError: Error, LocalizedError, Equatable {
    case conversationNotFound(UUID)
    var errorDescription: String? {
        switch self { case .conversationNotFound(let id): "Conversation not found: \(id.uuidString)" }
    }
}

@MainActor
final class ConversationRepository {
    private let modelContext: ModelContext
    /// The repository owns the supplied context's save policy and performs explicit saves.
    /// Callers must not use this context concurrently or rely on autosave while using the repository.
    init(modelContext: ModelContext) {
        self.modelContext = modelContext
        modelContext.autosaveEnabled = false
    }

    @discardableResult
    func createConversation(title: String = "New conversation") throws -> Conversation {
        let value = Conversation(title: title); modelContext.insert(value); try save(); return value
    }

    func fetchConversations() throws -> [Conversation] {
        try modelContext.fetch(FetchDescriptor<Conversation>(sortBy: [SortDescriptor(\Conversation.modifiedAt, order: .reverse)]))
    }

    func fetchConversation(id: UUID) throws -> Conversation? {
        var descriptor = FetchDescriptor<Conversation>(predicate: #Predicate { $0.id == id }); descriptor.fetchLimit = 1
        return try modelContext.fetch(descriptor).first
    }

    func renameConversation(id: UUID, title: String) throws {
        let value = try requireConversation(id: id); value.title = title; value.modifiedAt = .now; try save()
    }

    func deleteConversation(id: UUID) throws { modelContext.delete(try requireConversation(id: id)); try save() }

    @discardableResult
    func saveMessage(conversationID: UUID, role: String, content: String, createdAt: Date = .now,
                     sortOrder: Int) throws -> ConversationMessage {
        let conversation = try requireConversation(id: conversationID)
        let value = ConversationMessage(conversation: conversation, role: role, content: content,
                                        createdAt: createdAt, sortOrder: sortOrder)
        modelContext.insert(value); conversation.modifiedAt = .now; try save(); return value
    }

    func fetchMessages(conversationID: UUID) throws -> [ConversationMessage] {
        try modelContext.fetch(FetchDescriptor<ConversationMessage>(
            predicate: #Predicate { $0.conversation?.id == conversationID },
            sortBy: [SortDescriptor(\ConversationMessage.sortOrder), SortDescriptor(\ConversationMessage.createdAt), SortDescriptor(\ConversationMessage.id)]))
    }

    func saveTranscript(_ data: Data?, conversationID: UUID) throws {
        let value = try requireConversation(id: conversationID); value.transcriptData = data; value.modifiedAt = .now; try save()
    }

    func saveCompletedTurn(conversationID: UUID, messages: [ChatMessage], transcriptData: Data?) throws {
        let conversation = try requireConversation(id: conversationID)
        try fetchMessages(conversationID: conversationID).forEach(modelContext.delete)
        for (index, message) in messages.enumerated() {
            let attachmentData: Data?
            if message.toolExecutions.isEmpty {
                attachmentData = try? JSONEncoder().encode(MessageMetadata(attachments: message.attachments, toolExecutions: [], artifacts: message.artifacts))
            } else {
                attachmentData = try? JSONEncoder().encode(MessageMetadata(attachments: message.attachments, toolExecutions: message.toolExecutions, artifacts: message.artifacts))
            }
            modelContext.insert(ConversationMessage(id: message.id, conversation: conversation,
                role: message.isUser ? "user" : "assistant", content: message.content, sortOrder: index, attachmentData: attachmentData))
        }
        // nil means that the caller has no new valid transcript. Preserve the
        // last successfully persisted model state while still saving messages.
        if let transcriptData { conversation.transcriptData = transcriptData }
        conversation.modifiedAt = .now
        try save()
    }

    private struct MessageMetadata: Codable {
        let attachments: [ChatAttachment]
        let toolExecutions: [ToolExecution]
        let artifacts: [GeneratedArtifact]
    }

    func fetchTranscript(conversationID: UUID) throws -> Data? { try requireConversation(id: conversationID).transcriptData }
    func resolveHistorical(input: String, artifactsFor: (UUID) -> [GeneratedArtifact]) throws -> HistoricalConversationResolution {
        try HistoricalConversationRetrieval.resolve(input: input, conversations: fetchConversations(), messagesFor: { try fetchMessages(conversationID: $0) }, artifactsFor: artifactsFor)
    }
    func save() throws {
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
    }

    private func requireConversation(id: UUID) throws -> Conversation {
        guard let value = try fetchConversation(id: id) else { throw ConversationRepositoryError.conversationNotFound(id) }
        return value
    }
}
