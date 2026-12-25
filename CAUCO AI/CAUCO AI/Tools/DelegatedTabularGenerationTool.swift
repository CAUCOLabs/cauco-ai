import Foundation
import FoundationModels
import os

@Generable struct DelegatedTabularRow: Codable, Sendable { var values: [String] }
@Generable struct DelegatedTabularContent: Codable, Sendable { var columns: [String]; var rows: [DelegatedTabularRow] }

@Generable enum DelegatedTabularFormat: String, Codable, Sendable {
    case csv
    case tsv
}

@Generable struct DelegatedTabularArguments: Codable, Sendable {
    let filename: String
    let format: DelegatedTabularFormat
    let contentRequirements: String
}

struct DelegatedTabularGenerationTool: Tool {
    #if DEBUG
    private static let logger = Logger(subsystem: "com.cauco.ai", category: "DelegatedTabularGeneration")
    #endif
    let conversationID: UUID
    let onArtifact: (@Sendable (GeneratedArtifact) -> Void)?
    var name: String { "create_delegated_table" }
    var description: String { "Create one CSV or TSV file per invocation. Use exclusively for requested .csv or .tsv files, including within multi-document requests. Preserve all requested column names, rows and cell values in contentRequirements. Never use this tool for PDF, TXT, Markdown, HTML, XML, RTF, JSON or ZIP files." }

    static func validateMetadata(filename: String, format: String, requirements: String) throws {
        let normalized = format.lowercased()
        guard normalized == "csv" || normalized == "tsv" else { throw DocumentGenerationError.unsupportedFormat }
        guard !filename.isEmpty, !filename.contains(".."), !filename.contains("/"), !filename.contains("\\"), filename.lowercased().hasSuffix(".\(normalized)") else { throw DocumentGenerationError.unsafeFilename }
        guard !requirements.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DocumentGenerationError.invalidSpec("Table content requirements are empty") }
    }

    func call(arguments: DelegatedTabularArguments) async throws -> String {
#if DEBUG
        do {
            try Self.validateMetadata(filename: arguments.filename, format: arguments.format.rawValue, requirements: arguments.contentRequirements)
        } catch {
            Self.logger.error("METADATA_VALIDATION_FAIL conversation=\(self.conversationID.uuidString, privacy: .public) filename=\(arguments.filename, privacy: .public) format=\(arguments.format.rawValue, privacy: .public) reason=\(String(describing: error), privacy: .public)")
            throw error
        }
#else
        try Self.validateMetadata(filename: arguments.filename, format: arguments.format.rawValue, requirements: arguments.contentRequirements)
#endif
        try Task.checkCancellation()
        let started = Date()
        #if DEBUG
        Self.logger.debug("DELEGATED_BEGIN conversation=\(self.conversationID.uuidString, privacy: .public) format=\(arguments.format.rawValue, privacy: .public) filename=\(arguments.filename, privacy: .public)")
        #endif
        let child = LanguageModelSession(model: .default, instructions: "Generate only one table's content. Return columns and string cell rows. Do not generate filenames, formats, files, tools, or explanations.")
        #if DEBUG
        Self.logger.debug("CHILD_START conversation=\(self.conversationID.uuidString, privacy: .public)")
        #endif
        let response: LanguageModelSession.Response<GeneratedContent>
        do {
            response = try await child.respond(to: arguments.contentRequirements, schema: DelegatedTabularContent.generationSchema)
        } catch {
            #if DEBUG
            Self.logger.error("FAIL stage=childInference conversation=\(self.conversationID.uuidString, privacy: .public) reason=\(String(describing: error), privacy: .public)")
            #endif
            throw error
        }
        try Task.checkCancellation()
        let content = try DelegatedTabularContent(response.content)
        #if DEBUG
        #endif
        guard !content.columns.isEmpty, content.columns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }), content.rows.allSatisfy({ $0.values.count == content.columns.count }) else {
            #if DEBUG
            Self.logger.error("FAIL stage=validation conversation=\(self.conversationID.uuidString, privacy: .public) reason=generated table shape is invalid")
            #endif
            throw DocumentGenerationError.invalidSpec("Generated table shape is invalid")
        }
        #if DEBUG
        Self.logger.debug("CHILD_COMPLETE conversation=\(self.conversationID.uuidString, privacy: .public) durationMS=\(Int(Date().timeIntervalSince(started) * 1000), privacy: .public) columns=\(content.columns.count, privacy: .public) rows=\(content.rows.count, privacy: .public)")
        #endif
        try Task.checkCancellation()
        let service = try DocumentGenerationService(conversationID: conversationID)
        let artifact: GeneratedArtifact
        do {
            artifact = try service.generateTable(TabularDocumentSpec(format: arguments.format.rawValue, columns: content.columns, rows: content.rows.map(\.values), suggestedFilename: arguments.filename))
        } catch {
            #if DEBUG
            Self.logger.error("FAIL stage=writer conversation=\(self.conversationID.uuidString, privacy: .public) reason=\(String(describing: error), privacy: .public)")
            #endif
            throw error
        }
        try Task.checkCancellation()
        let registered = await GeneratedArtifactRegistry.shared.addIfAbsent(artifact, conversationID: conversationID)
        guard registered else {
            #if DEBUG
            Self.logger.error("FAIL stage=registration conversation=\(self.conversationID.uuidString, privacy: .public) reason=duplicate artifact execution")
            #endif
            throw DocumentGenerationError.invalidSpec("Duplicate artifact execution")
        }
        onArtifact?(artifact)
        #if DEBUG
        Self.logger.debug("DELEGATED_COMPLETE conversation=\(self.conversationID.uuidString, privacy: .public) writer=complete registrationCount=1")
        #endif
        return "Verified artifact: \(artifact.displayFilename), format=\(artifact.format), bytes=\(artifact.byteCount)"
    }
}
