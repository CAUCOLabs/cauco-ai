import Foundation
import FoundationModels

enum NativeToolRegistry {
    static func tools(conversationID: UUID? = nil, onCalculatorExecution: (@Sendable (String, String) -> Void)? = nil, onArtifact: (@Sendable (GeneratedArtifact) -> Void)? = nil) -> [any Tool] {
        var result: [any Tool] = [CalculatorTool(onExecution: onCalculatorExecution)]
        if let conversationID {
            result.append(SourceFileGenerationTool(conversationID: conversationID, onArtifact: onArtifact))
            result.append(DocumentGenerationTool(conversationID: conversationID, onArtifact: onArtifact))
        }
        return result
    }
}
