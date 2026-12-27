import Foundation
import FoundationModels

@Generable
struct SourceFileGenerationArguments: Codable {
    var format: String
    var filename: String
    @Guide(description: "Complete raw source only. Preserve every character, space and line break; do not add Markdown fences or explanatory prose.")
    var sourceText: String
}

struct SourceFileGenerationTool: Tool {
    let conversationID: UUID
    let onArtifact: (@Sendable (GeneratedArtifact) -> Void)?
    var name: String { "create_source_file" }
    var description: String { "Create one raw HTML, TXT, Python or TypeScript source file. Use sourceText only, preserve it exactly, and do not provide structured document sections or explanations." }

    func call(arguments: SourceFileGenerationArguments) async throws -> String {
        do { return try await generate(arguments: arguments) } catch DocumentGenerationError.invalidSpec(let diagnostic) {
            let format = arguments.format.lowercased()
            guard ["py", "python", "ts", "typescript"].contains(format), await GeneratedArtifactRegistry.shared.consumeSourceValidationRetry(conversationID: conversationID, filename: arguments.filename) else { throw DocumentGenerationError.invalidSpec(diagnostic) }
            return "Validation failed for \(arguments.filename). No artifact was created. Compiler diagnostic: \(diagnostic). Correct the source and retry the tool once."
        }
    }

    private func generate(arguments: SourceFileGenerationArguments) async throws -> String {
        let format = arguments.format.lowercased()
        guard ["html", "txt", "py", "python", "ts", "typescript"].contains(format) else { throw DocumentGenerationError.unsupportedFormat }
        if format == "html" { try DocumentGenerationService.validateRawHTML(arguments.sourceText) }
        let source = ["py", "python", "ts", "typescript"].contains(format) ? try DocumentGenerationTool.checkedSource(arguments.sourceText, format: format) : arguments.sourceText
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DocumentGenerationError.invalidSpec("Source content is empty") }
        let service = try DocumentGenerationService(conversationID: conversationID)
        let artifact = try service.generateSource(title: "", sections: [GeneratedSection(heading: "", paragraphs: [source], bullets: [])], format: format, filename: arguments.filename)
        await GeneratedArtifactRegistry.shared.add(artifact, conversationID: conversationID)
        onArtifact?(artifact)
        return "Verified artifact: \(artifact.displayFilename), format=\(artifact.format), bytes=\(artifact.byteCount)"
    }
}
