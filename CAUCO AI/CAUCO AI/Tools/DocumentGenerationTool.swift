import Foundation
import FoundationModels
import os

struct DocumentGenerationTool: Tool {
#if DEBUG
    private static let logger = Logger(subsystem: "com.cauco.ai", category: "DocumentGeneration")
#endif
    let conversationID: UUID
    let onArtifact: (@Sendable (GeneratedArtifact) -> Void)?
    var name: String { "create_document" }
    var description: String { "Create one local CSV, TSV, PDF, TXT, Markdown (MD), HTML, XML, RTF, JSON or ZIP file per invocation. For ZIP archives, package only existing successfully generated artifacts. Generate all requested source documents before requesting their ZIP archive. Preserve the requested filename, title and content. Never create scripts or access arbitrary paths." }
    func call(arguments: DocumentGenerationArguments) async throws -> String {
        let invocationID = UUID().uuidString
#if DEBUG
        Self.logger.debug("BEGIN invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public) format=\(arguments.format, privacy: .public) filename=\(arguments.filename, privacy: .public)")
#endif
        do {
            let result = try await performCall(arguments: arguments, invocationID: invocationID)
#if DEBUG
            Self.logger.debug("COMPLETE invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public)")
#endif
            return result
        } catch {
#if DEBUG
            Self.logger.error("FAIL invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public) error=\(String(describing: error), privacy: .public)")
#endif
            throw error
        }
    }

    private func performCall(arguments: DocumentGenerationArguments, invocationID: String) async throws -> String {
        let service = try DocumentGenerationService(conversationID: conversationID)
        var sections = arguments.sections.map { GeneratedSection(heading: $0.heading, paragraphs: $0.paragraphs, bullets: $0.bullets, tables: $0.tables.map { GeneratedTable(columns: $0.columns, rows: $0.rows, alignments: $0.alignments) }) }
        let format = arguments.format.lowercased()
        if format == "txt" {
            sections = sections.compactMap { section in
                let paragraphs = section.paragraphs.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let bullets = section.bullets.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                guard !paragraphs.isEmpty || !bullets.isEmpty else { return nil }
                return GeneratedSection(heading: section.heading, paragraphs: paragraphs, bullets: bullets, tables: section.tables.map { GeneratedTable(columns: $0.columns, rows: $0.rows, alignments: $0.alignments) })
            }
            let titleHasContent = !arguments.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard titleHasContent || !sections.isEmpty else { throw DocumentGenerationError.invalidSpec("Plain text content is empty") }
        } else if ["markdown", "md", "html", "pdf", "xml", "rtf"].contains(format) {
            let emptySections = sections.filter { $0.heading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let contentlessSections = sections.filter { $0.paragraphs.isEmpty && $0.bullets.isEmpty }
            let genericSections = sections.filter { $0.heading.lowercased().hasPrefix("section ") }
            let valid = !sections.isEmpty && emptySections.isEmpty && contentlessSections.isEmpty && genericSections.isEmpty
#if DEBUG
            if !valid { Self.logger.error("VALIDATION_FAIL invocation=\(invocationID, privacy: .public) narrativeEmpty=\(sections.isEmpty, privacy: .public) emptyHeadingCount=\(emptySections.count, privacy: .public) contentlessCount=\(contentlessSections.count, privacy: .public) genericHeadingCount=\(genericSections.count, privacy: .public)") }
#endif
            guard valid else { throw DocumentGenerationError.invalidSpec("Narrative sections are incomplete") }
        }
        let filename = arguments.filename
        let artifact: GeneratedArtifact
        switch format {
        case "csv", "tsv":
            guard !filename.isEmpty, !filename.contains(".."), !filename.contains("/"), !filename.contains("\\"), filename.lowercased().hasSuffix(".\(format)"), !arguments.columns.isEmpty, arguments.columns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }), arguments.rows.allSatisfy({ $0.count == arguments.columns.count }) else {
                throw DocumentGenerationError.invalidSpec("table structure")
            }
            artifact = try service.generateTable(TabularDocumentSpec(format: format, columns: arguments.columns, rows: arguments.rows, suggestedFilename: filename))
        case "pdf":
            for table in sections.flatMap({ $0.tables }) {
                guard !table.columns.isEmpty,
                      table.columns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                      table.rows.allSatisfy({ $0.count == table.columns.count }) else { throw DocumentGenerationError.invalidSpec("table structure") }
            }
            let tables = try arguments.tables.map { table -> GeneratedTable in
                guard !table.columns.isEmpty,
                      table.columns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                      table.rows.allSatisfy({ $0.count == table.columns.count }) else {
                    throw DocumentGenerationError.invalidSpec("table structure")
                }
                guard table.alignments.isEmpty || table.alignments.count == table.columns.count,
                      table.alignments.allSatisfy({ ["left", "center", "right"].contains($0.lowercased()) }) else { throw DocumentGenerationError.invalidSpec("table alignment") }
                return GeneratedTable(columns: table.columns, rows: table.rows, alignments: table.alignments)
            }
            artifact = try service.generatePDF(NarrativeDocumentSpec(title: arguments.title, format: "pdf", sections: sections, tables: tables, suggestedFilename: filename, subtitle: arguments.subtitle))
        case "txt", "markdown", "md", "html": artifact = try service.generateNarrative(NarrativeDocumentSpec(title: arguments.title, format: arguments.format, sections: sections, tables: [], suggestedFilename: filename))
        case "xml": artifact = try service.generateXML(title: arguments.title, sections: sections, filename: filename)
        case "rtf": artifact = try service.generateRTF(title: arguments.title, sections: sections, filename: filename)
        case "json":
            guard let data = arguments.jsonText.data(using: .utf8), let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw DocumentGenerationError.invalidSpec("JSON content") }
            artifact = try service.generateJSON(StructuredDocumentSpec(format: "json", value: object.mapValues { DocumentGenerationTool.jsonValue($0) }, suggestedFilename: filename))
        case "zip":
            let requested = arguments.artifactPaths
            let active = requested.isEmpty
                ? await GeneratedArtifactRegistry.shared.currentArtifacts(for: conversationID)
                : await GeneratedArtifactRegistry.shared.artifacts(for: conversationID)
            #if DEBUG
            Self.logger.debug("ZIP invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public) requested=\(requested.joined(separator: ","), privacy: .public) active=\(active.map(\.displayFilename).joined(separator: ","), privacy: .public)")
            #endif
            guard active.allSatisfy({ FileManager.default.fileExists(atPath: $0.localPath) }) else {
                throw DocumentGenerationError.invalidSpec("A source artifact is missing")
            }
            let source: [GeneratedArtifact]
            if requested.isEmpty {
                source = active
            } else {
                let resolved = requested.map { value in
                    let matches = active.filter { artifact in
                        artifact.localPath == value || artifact.displayFilename == value || artifact.id.uuidString == value
                    }
                    return matches.count == 1 ? matches[0] : nil
                }
                guard resolved.allSatisfy({ $0 != nil }) else {
                    #if DEBUG
                    Self.logger.error("ZIP unresolved invocation=\(invocationID, privacy: .public) sources=\(requested.joined(separator: ","), privacy: .public)")
                    #endif
                    throw DocumentGenerationError.invalidSpec("A requested source artifact is missing")
                }
                source = resolved.compactMap { $0 }
            }
            let artifacts = Dictionary(grouping: source, by: \.localPath).compactMap { $0.value.first }
#if DEBUG
            Self.logger.debug("ZIP resolved invocation=\(invocationID, privacy: .public) sources=\(artifacts.map(\.displayFilename).joined(separator: ","), privacy: .public)")
#endif
            guard !artifacts.isEmpty else { throw DocumentGenerationError.invalidSpec("No existing artifacts to package") }
            artifact = try service.zip(artifacts, filename: filename)
        default: throw DocumentGenerationError.unsupportedFormat
        }
        await GeneratedArtifactRegistry.shared.add(artifact, conversationID: conversationID)
#if DEBUG
        Self.logger.debug("REGISTER invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public) filename=\(artifact.displayFilename, privacy: .public) id=\(artifact.id.uuidString, privacy: .public) bytes=\(artifact.byteCount, privacy: .public)")
#endif
        onArtifact?(artifact)
        return "Verified artifact: \(artifact.displayFilename), format=\(artifact.format), bytes=\(artifact.byteCount)"
    }
    private static func jsonValue(_ value: Any) -> JSONValue { switch value { case let v as String: .string(v); case let v as Bool: .bool(v); case let v as NSNumber: .number(v.doubleValue); case let v as [String: Any]: .object(v.mapValues(jsonValue)); case let v as [Any]: .array(v.map(jsonValue)); default: .null } }
}
