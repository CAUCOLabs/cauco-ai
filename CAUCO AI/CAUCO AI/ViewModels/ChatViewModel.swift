import Foundation
import Observation
import SwiftData

@MainActor
@Observable
final class ChatViewModel {
    var prompt = ""
    var messages: [ChatMessage] = []
    var isGenerating = false
    var errorMessage: String?
    private let repository: ConversationRepository
    private let sessionManager: FoundationModelSessionManager
    private var generationTask: Task<Void, Never>?
    private(set) var conversationID: UUID

    init(modelContext: ModelContext,
         sessionManager: FoundationModelSessionManager) {
        repository = ConversationRepository(modelContext: modelContext)
        self.sessionManager = sessionManager
        do {
            let conversation = try repository.fetchConversations().first ?? repository.createConversation()
            conversationID = conversation.id
            messages = try repository.fetchMessages(conversationID: conversation.id).map {
                ChatMessage(id: $0.id, content: $0.content, isUser: $0.role == "user")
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
            ChatMessage(content: input, isUser: true)
        )

        let responseID = UUID()

        messages.append(
            ChatMessage(
                id: responseID,
                content: "",
                isUser: false
            )
        )

        generationTask = Task { @MainActor in
            defer { isGenerating = false }

            do {
                try await sessionManager.streamResponse(for: conversationID, prompt: input) { partial in
                    if let index = self.messages.firstIndex(
                        where: { $0.id == responseID }
                    ) {
                        self.messages[index].content = partial
                    }
                }
                let transcript = try sessionManager.exportTranscript(for: conversationID)
                try repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                                 transcriptData: transcript)
            } catch {
                errorMessage = error.localizedDescription
                try? repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                                  transcriptData: nil)
            }
        }
    }

    func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
    }

}
