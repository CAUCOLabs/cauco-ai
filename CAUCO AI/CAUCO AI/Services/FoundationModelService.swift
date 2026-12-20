import FoundationModels

@MainActor
final class FoundationModelService {
    private let model = SystemLanguageModel.default
    private let session = LanguageModelSession(
        model: SystemLanguageModel.default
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
