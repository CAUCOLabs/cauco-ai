import Foundation
import SwiftData

enum ConversationRepositoryError: Error, LocalizedError, Equatable {
    case conversationNotFound(UUID)
    case projectNotFound(UUID)
    case invalidProjectName
    case invalidConversationIDs([UUID])
    var errorDescription: String? {
        switch self { case .conversationNotFound(let id): "Conversation not found: \(id.uuidString)"; case .projectNotFound(let id): "Project not found: \(id.uuidString)"; case .invalidProjectName: "Project name cannot be empty."; case .invalidConversationIDs(let ids): "Conversation not found: \(ids.map(\.uuidString).joined(separator: ", "))" }
    }
}

struct ConversationProjectSummary: Identifiable, Equatable { let id: UUID; let name: String; let modifiedAt: Date }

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

    func fetchProjects() throws -> [ConversationProject] {
        try modelContext.fetch(FetchDescriptor<ConversationProject>(sortBy: [SortDescriptor(\ConversationProject.modifiedAt, order: .reverse)]))
    }

    @discardableResult
    func createProject(name: String, conversationIDs: Set<UUID> = []) throws -> ConversationProject {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !value.isEmpty else { throw ConversationRepositoryError.invalidProjectName }
        let existing = Set(try fetchConversations().map(\.id)); let missing = conversationIDs.subtracting(existing); guard missing.isEmpty else { throw ConversationRepositoryError.invalidConversationIDs(Array(missing)) }
        let project = ConversationProject(name: value); modelContext.insert(project)
        for conversation in try fetchConversations() where conversationIDs.contains(conversation.id) { conversation.projectID = project.id }
        do { try save() } catch { modelContext.rollback(); throw error }; return project
    }

    func renameProject(id: UUID, name: String) throws {
        guard let project = try fetchProjects().first(where: { $0.id == id }) else { throw ConversationRepositoryError.projectNotFound(id) }
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines); guard !value.isEmpty else { throw ConversationRepositoryError.invalidProjectName }
        project.name = value; project.modifiedAt = .now; try save()
    }

    func assign(_ ids: Set<UUID>, to projectID: UUID?, save shouldSave: Bool = true) throws {
        if let projectID, try fetchProjects().first(where: { $0.id == projectID }) == nil { throw ConversationRepositoryError.projectNotFound(projectID) }
        let conversations = try fetchConversations(); let existing = Set(conversations.map(\.id)); let missing = ids.subtracting(existing); guard missing.isEmpty else { throw ConversationRepositoryError.invalidConversationIDs(Array(missing)) }
        for conversation in conversations where ids.contains(conversation.id) { conversation.projectID = projectID }
        if shouldSave { try save() }
    }

    func deleteProject(id: UUID, includingConversations: Bool) throws {
        guard try fetchProjects().contains(where: { $0.id == id }) else { throw ConversationRepositoryError.projectNotFound(id) }
        let ids = Set(try fetchConversations().filter { $0.projectID == id }.map(\.id))
        if includingConversations { for conversation in try fetchConversations() where ids.contains(conversation.id) { modelContext.delete(conversation) } }
        else { try assign(ids, to: nil, save: false) }
        if let project = try fetchProjects().first(where: { $0.id == id }) { modelContext.delete(project) }
        try save()
    }

    func deleteProjectFolder(id: UUID) throws { try deleteProject(id: id, includingConversations: false) }
    func conversationIDs(inProject id: UUID) throws -> Set<UUID> { guard try fetchProjects().contains(where: { $0.id == id }) else { throw ConversationRepositoryError.projectNotFound(id) }; return Set(try fetchConversations().filter { $0.projectID == id }.map(\.id)) }

    func deleteConversations(ids: Set<UUID>) throws { for conversation in try fetchConversations() where ids.contains(conversation.id) { modelContext.delete(conversation) }; try save() }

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
