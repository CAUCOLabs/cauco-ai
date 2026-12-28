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

struct ContextMeasurement: Equatable {
    let transcriptTokens: Int
    let historyTokens: Int
    let promptTokens: Int
    let reservedGenerationTokens: Int
    let estimatedSdkMargin: Int
    let contextSize: Int

    /// Headroom for tool schemas, delimiters and SDK serialization that are not
    /// represented in the public prompt token count.
    static let sdkToolOverhead = 256

    var measuredInputTokens: Int { transcriptTokens + promptTokens }
    var admittedTokens: Int { measuredInputTokens + reservedGenerationTokens + max(estimatedSdkMargin, Self.sdkToolOverhead) }
    var fits: Bool { admittedTokens <= contextSize }
}
