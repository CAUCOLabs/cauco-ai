import Foundation

struct ContextBudget {
    let contextSize: Int
    let reservedGenerationTokens: Int
    let systemTokens: Int

    var availableConversationTokens: Int {
        max(0, contextSize - reservedGenerationTokens - systemTokens)
    }

    func canFit(promptTokens: Int, conversationTokens: Int) -> Bool {
        promptTokens >= 0 && conversationTokens >= 0 &&
            promptTokens + conversationTokens <= availableConversationTokens
    }
}
