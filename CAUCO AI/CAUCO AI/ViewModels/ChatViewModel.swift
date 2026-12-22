import Foundation
import Observation
import SwiftData
import FoundationModels

@MainActor
@Observable
final class ChatViewModel {
    struct ConversationSummary: Identifiable, Equatable {
        let id: UUID
        let title: String
        let modifiedAt: Date
    }

    var prompt = ""
    var messages: [ChatMessage] = []
    var isGenerating = false
    var errorMessage: String?
    var pendingAttachments: [ChatAttachment] = []
    private(set) var toolActivityText: String?
    private(set) var contextUsageText: String?
    private(set) var conversations: [ConversationSummary] = []
    private let repository: ConversationRepository
    private let sessionManager: FoundationModelSessionManager
    private var generationTask: Task<Void, Never>?
    private var pendingMCPTools: [any Tool]?
    private(set) var conversationID: UUID

    init(modelContext: ModelContext,
         sessionManager: FoundationModelSessionManager) {
        repository = ConversationRepository(modelContext: modelContext)
        self.sessionManager = sessionManager
        do {
            let stored = try repository.fetchConversations()
            let selectedID = UserDefaults.standard.string(forKey: Self.selectedConversationKey).flatMap(UUID.init)
            let conversation: Conversation
            if let selected = stored.first(where: { $0.id == selectedID }) ?? stored.first {
                conversation = selected
            } else {
                conversation = try repository.createConversation()
            }
            conversationID = conversation.id
            refreshConversationList()
            UserDefaults.standard.set(conversation.id.uuidString, forKey: Self.selectedConversationKey)
            messages = try repository.fetchMessages(conversationID: conversation.id).map {
                Self.message(from: $0)
            }
            if let transcript = try repository.fetchTranscript(conversationID: conversation.id) {
                try sessionManager.restoreSession(for: conversation.id, transcriptData: transcript)
            } else {
                try sessionManager.createSession(for: conversation.id)
            }
        } catch {
            conversationID = UUID()
            errorMessage = error.localizedDescription
        }
        sessionManager.setToolActivityHandler { [weak self] _ in self?.toolActivityText = "Calculator activity" }
    }

    private static let selectedConversationKey = "CAUCO AI.selectedConversationID"

    func refreshConversationList() {
        do {
            conversations = try repository.fetchConversations().map {
                ConversationSummary(id: $0.id, title: $0.title, modifiedAt: $0.modifiedAt)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func applyMCPTools(_ tools: [any Tool]) {
        guard !isGenerating else { pendingMCPTools = tools; return }
        do { try sessionManager.reconfigureMCPTools(tools, for: conversationID) }
        catch { errorMessage = "MCP tools could not be applied to this conversation." }
    }

    func recordMCPExecution(_ execution: ToolExecution) {
        guard let index = messages.lastIndex(where: { !$0.isUser }) else { return }
        messages[index].toolExecutions.append(execution)
    }

    func newConversation() {
        guard !isGenerating else { return }
        do {
            try persistCurrentSession()
            let conversation = try repository.createConversation()
            try sessionManager.createSession(for: conversation.id)
            try sessionManager.releaseSession(for: conversationID)
            conversationID = conversation.id
            messages = []; prompt = ""; errorMessage = nil
            UserDefaults.standard.set(conversation.id.uuidString, forKey: Self.selectedConversationKey)
            refreshConversationList()
        } catch { errorMessage = error.localizedDescription }
    }

    func selectConversation(_ id: UUID) {
        guard id != conversationID, !isGenerating else { return }
        do {
            try persistCurrentSession()
            let conversation = try requireConversation(id: id)
            if let transcript = try repository.fetchTranscript(conversationID: id) {
                try sessionManager.restoreSession(for: id, transcriptData: transcript)
            } else { try sessionManager.createSession(for: id) }
            try sessionManager.releaseSession(for: conversationID)
            conversationID = conversation.id
            messages = try repository.fetchMessages(conversationID: id).map {
                Self.message(from: $0)
            }
            prompt = ""; errorMessage = nil
            UserDefaults.standard.set(id.uuidString, forKey: Self.selectedConversationKey)
            refreshConversationList()
        } catch { errorMessage = error.localizedDescription }
    }

    func renameCurrentConversation(to title: String) {
        guard !isGenerating else { return }
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        do { try repository.renameConversation(id: conversationID, title: value); refreshConversationList() }
        catch { errorMessage = error.localizedDescription }
    }

    func deleteConversation(_ id: UUID) {
        guard !isGenerating else { return }
        do {
            if id == conversationID {
                try persistAndReleaseCurrentSession()
                try repository.deleteConversation(id: id)
                let replacement = try repository.fetchConversations().first ?? repository.createConversation()
                try sessionManager.createSession(for: replacement.id)
                conversationID = replacement.id
                messages = try repository.fetchMessages(conversationID: replacement.id).map {
                    Self.message(from: $0)
                }
                UserDefaults.standard.set(replacement.id.uuidString, forKey: Self.selectedConversationKey)
            } else { try repository.deleteConversation(id: id) }
            refreshConversationList()
        } catch { errorMessage = error.localizedDescription }
    }

    private func requireConversation(id: UUID) throws -> Conversation {
        guard let value = try repository.fetchConversation(id: id) else {
            throw ConversationRepositoryError.conversationNotFound(id)
        }
        return value
    }

    private static func decodeAttachments(_ data: Data?) -> [ChatAttachment] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ChatAttachment].self, from: data)) ?? []
    }

    private static func message(from stored: ConversationMessage) -> ChatMessage {
        struct Metadata: Codable { let attachments: [ChatAttachment]; let toolExecutions: [ToolExecution] }
        if let data = stored.attachmentData, let metadata = try? JSONDecoder().decode(Metadata.self, from: data) {
            return ChatMessage(id: stored.id, content: stored.content, isUser: stored.role == "user", attachments: metadata.attachments, toolExecutions: metadata.toolExecutions)
        }
        return ChatMessage(id: stored.id, content: stored.content, isUser: stored.role == "user", attachments: decodeAttachments(stored.attachmentData))
    }

    func addAttachments(from urls: [URL]) {
        guard !isGenerating else { return }
        Task { @MainActor in
            do {
                let extracted = try await withThrowingTaskGroup(of: ChatAttachment.self) { group -> [ChatAttachment] in
                    for url in urls { group.addTask { try AttachmentExtractionService().extract(url: url) } }
                    var values: [ChatAttachment] = []
                    for try await value in group { values.append(value) }
                    return values
                }
                pendingAttachments.append(contentsOf: extracted)
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func removePendingAttachment(_ id: UUID) { pendingAttachments.removeAll { $0.id == id } }

    private func persistAndReleaseCurrentSession() throws {
        try persistCurrentSession()
        try sessionManager.releaseSession(for: conversationID)
    }

    private func persistCurrentSession() throws {
        let transcript = try sessionManager.exportTranscript(for: conversationID)
        try repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                         transcriptData: transcript)
    }

    var isModelAvailable: Bool {
        sessionManager.isModelAvailable
    }

    func sendMessage() {
        let input = prompt.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !input.isEmpty,
              !isGenerating,
              sessionManager.isModelAvailable else {
            return
        }

        prompt = ""
        errorMessage = nil
        isGenerating = true

        messages.append(
            ChatMessage(content: input, isUser: true, attachments: pendingAttachments)
        )
        let attachments = pendingAttachments
        pendingAttachments = []

        if messages.filter(\.isUser).count == 1 {
            let title = String(input.prefix(48))
            do { try repository.renameConversation(id: conversationID, title: title) }
            catch { errorMessage = error.localizedDescription }
            refreshConversationList()
        }

        let responseID = UUID()

        messages.append(
            ChatMessage(
                id: responseID,
                content: "",
                isUser: false
            )
        )

        toolActivityText = nil
        sessionManager.setToolActivityHandler { [weak self] activity in
            guard let self, let index = self.messages.firstIndex(where: { $0.id == responseID }) else { return }
            self.messages[index].toolExecutions.append(activity)
            self.toolActivityText = "Calculator activity"
        }
        generationTask = Task { @MainActor in
            defer { isGenerating = false; if let pending = pendingMCPTools { pendingMCPTools = nil; applyMCPTools(pending) } }

            do {
                let attachmentPrompt = attachments.map { "\n\n[Document: \($0.filename)]\n\($0.content)\n[End Document]" }.joined()
                try await sessionManager.streamResponse(for: conversationID, prompt: input + attachmentPrompt) { partial in
                    if let index = self.messages.firstIndex(
                        where: { $0.id == responseID }
                    ) {
                        self.messages[index].content = partial
                    }
                }
                let usage = try await sessionManager.contextUsage(for: conversationID)
                contextUsageText = sessionManager.wasContextReduced(for: conversationID)
                    ? "Older context reduced · \(usage.used)/\(usage.limit) tokens"
                    : "Context \(usage.used)/\(usage.limit) tokens"
                let transcript = try sessionManager.exportTranscript(for: conversationID)
                try repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                                 transcriptData: transcript)
                refreshConversationList()
            } catch {
                errorMessage = Self.userFacingError(error)
                try? repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                                  transcriptData: nil)
                refreshConversationList()
            }
        }
    }

    private static func userFacingError(_ error: Error) -> String {
        let text = error.localizedDescription
        return text.contains("ToolCallError") ? "The calculator could not complete that operation." : text
    }

    func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
    }

}
