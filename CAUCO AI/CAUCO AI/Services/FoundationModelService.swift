import FoundationModels

@MainActor
final class FoundationModelService {
    private let model = SystemLanguageModel.default
    private let session = LanguageModelSession(
        model: SystemLanguageModel.default,
        instructions: """
        You are CAUCO AI, a helpful local AI assistant powered by Apple Foundation Models.

        Follow these guidelines:
        - Respond directly to the user's request.
        - Respond in the language used by the user unless asked otherwise.
        - Avoid unnecessary introductions and self-identification.
        - Distinguish clearly between the user and the assistant.
        - Use information from the current conversation when relevant.
        - Be accurate and acknowledge uncertainty.
        - Use standard Markdown for structured responses.
        - Use separate fenced code blocks with language identifiers.
        - Preserve code indentation and line breaks.
        - Never wrap an entire response in a Markdown code block unless explicitly requested.
        """
    )

    var isAvailable: Bool {
        model.isAvailable
    }

    func streamResponse(
        to prompt: String,
        onPartial: (String) -> Void
    ) async throws {
        for try await partial in session.streamResponse(to: prompt) {
            onPartial(partial.content)
        }
    }
}
