import Foundation
import Observation

@MainActor
@Observable
final class ChatViewModel {
    var prompt = ""
    var messages: [ChatMessage] = []
    var isGenerating = false
    var errorMessage: String?
    private let modelService = FoundationModelService()

    var isModelAvailable: Bool {
        modelService.isAvailable
    }

    func sendMessage() {
        let input = prompt.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !input.isEmpty,
              !isGenerating,
              modelService.isAvailable else {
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

        Task { @MainActor in
            defer { isGenerating = false }

            do {
                try await modelService.streamResponse(to: input) { partial in
                    if let index = messages.firstIndex(
                        where: { $0.id == responseID }
                    ) {
                        messages[index].content = partial
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
