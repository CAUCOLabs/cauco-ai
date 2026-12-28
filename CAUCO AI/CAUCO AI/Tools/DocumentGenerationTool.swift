import Foundation
import FoundationModels
import os

struct DocumentGenerationTool: Tool {
    private static let logger = Logger(subsystem: "com.cauco.ai", category: "DocumentGeneration")
    let conversationID: UUID
    let onArtifact: (@Sendable (GeneratedArtifact) -> Void)?
    var name: String { "create_document" }
    var description: String { "Create one local CSV, TSV, PDF, TXT, Markdown (MD), Python (PY), TypeScript (TS), HTML, XML, RTF, JSON or ZIP file per invocation. For Python and TypeScript, generate complete executable source code implementing every requested requirement. Before submitting sourceText, self-check syntax, declared names, types, validation, error handling and dependency constraints. Never replace implementation with comments, a plan, a summary or placeholders. After successful creation, do not repeat, preview or reproduce the file contents in the assistant response; the artifact card provides Open and Save As. When the user requests a specific XML hierarchy, always use the structured xml object with rootName, namespaceDeclarations and ordered nodes; never substitute the legacy narrative XML structure. For ZIP archives, package only existing successfully generated artifacts. Generate all requested source documents before requesting their ZIP archive. Preserve the requested filename, title and content. Never create scripts or access arbitrary paths." }
    static func normalizedPDFAlignments(_ alignments: [String], columnCount: Int) -> [String] {
        guard !alignments.isEmpty,
              alignments.count == columnCount,
              alignments.allSatisfy({ ["left", "center", "right"].contains($0.lowercased()) }) else { return [] }
        return alignments
    }
    private static func normalizedPDFTable(_ table: DocumentGenerationTable, location: String, index: Int) -> DocumentGenerationTable {
        let normalized = normalizedPDFAlignments(table.alignments, columnCount: table.columns.count)
#if DEBUG
        if table.alignments != normalized {
            let reason = table.alignments.isEmpty ? "omitted" : (table.alignments.count == table.columns.count ? "unknown-value" : "count-mismatch")
            Self.logger.debug("PDF_ALIGNMENT_NORMALIZED location=\(location, privacy: .public) index=\(index, privacy: .public) columnCount=\(table.columns.count, privacy: .public) inputCount=\(table.alignments.count, privacy: .public) outputCount=\(normalized.count, privacy: .public) reason=\(reason, privacy: .public)")
        }
#endif
        return DocumentGenerationTable(columns: table.columns, rows: table.rows, alignments: normalized)
    }
    func call(arguments: DocumentGenerationArguments) async throws -> String {
        let invocationID = UUID().uuidString
#if DEBUG
        Self.logger.debug("BEGIN invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public) format=\(arguments.format, privacy: .public) filename=\(arguments.filename, privacy: .public)")
        Self.logger.debug("ARGUMENTS invocation=\(invocationID, privacy: .public) htmlPresent=\(arguments.html != nil, privacy: .public) htmlSections=\(arguments.html?.sections.count ?? 0, privacy: .public) htmlCards=\(arguments.html?.cards.count ?? 0, privacy: .public) htmlTables=\(arguments.html?.tables.count ?? 0, privacy: .public) sourceTextBytes=\(arguments.sourceText.utf8.count, privacy: .public)")
#endif
        do {
            let result = try await performCall(arguments: arguments, invocationID: invocationID)
#if DEBUG
            Self.logger.debug("COMPLETE invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public)")
#endif
            return result
        } catch DocumentGenerationError.invalidSpec(let diagnostic) {
            let format = arguments.format.lowercased()
            if ["py", "python", "ts", "typescript"].contains(format), await GeneratedArtifactRegistry.shared.consumeSourceValidationRetry(conversationID: conversationID, filename: arguments.filename) {
                return "Validation failed for \(arguments.filename). No artifact was created. Compiler diagnostic: \(diagnostic). Correct the source and retry the tool once."
            }
            throw DocumentGenerationError.invalidSpec(diagnostic)
        } catch {
#if DEBUG
            Self.logger.error("FAIL invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public) error=\(String(describing: error), privacy: .public)")
#endif
            throw error
        }
    }

    static func checkedSource(_ raw: String, format: String) throws -> String {
        let original = try Self.unwrapSource(raw, format: format)
        let source = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { throw DocumentGenerationError.invalidSpec("Source code is required in sourceText") }
        guard source.contains(where: \.isNewline) else { throw DocumentGenerationError.invalidSpec("Source code must preserve line breaks; received a single-line implementation") }
        guard !source.lowercased().hasPrefix("here is") && !source.lowercased().hasPrefix("explanation:") else { throw DocumentGenerationError.invalidSpec("Source code must not include explanatory prose") }
        let executableLines = source.split(whereSeparator: \.isNewline).map(String.init).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#") && !trimmed.hasPrefix("//")
        }
        guard !executableLines.isEmpty else { throw DocumentGenerationError.invalidSpec("Source content contains comments only; executable implementation is required") }
        return original
    }

    private static func unwrapSource(_ raw: String, format: String) throws -> String {
        let lines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let markers = lines.indices.filter { lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("~~~") || lines[$0].trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        guard let first = markers.first else { return raw }
        let last = markers.last!
        let opening = lines[first].trimmingCharacters(in: .whitespaces)
        let fence = String(opening.prefix(3))
        let language = opening.dropFirst(3).trimmingCharacters(in: .whitespaces).lowercased()
        let allowed = ["py", "python"].contains(format) ? ["py", "python", "python3"] : ["ts", "typescript"]
        guard markers.count == 2, language.isEmpty || allowed.contains(language),
              lines[last].trimmingCharacters(in: .whitespaces) == fence,
              raw[..<lines[first].startIndex].allSatisfy(\.isWhitespace),
              raw[lines[last].endIndex...].allSatisfy(\.isWhitespace) else {
            throw DocumentGenerationError.invalidSpec("Expected one complete source block matching the requested language, without surrounding prose")
        }
        return String(raw[lines[first + 1].startIndex..<lines[last].startIndex])
    }

    private func performCall(arguments: DocumentGenerationArguments, invocationID: String) async throws -> String {
        let service = try DocumentGenerationService(conversationID: conversationID)
        var sections = arguments.sections.map { GeneratedSection(heading: $0.heading, paragraphs: $0.paragraphs, bullets: $0.bullets, tables: $0.tables.map { GeneratedTable(columns: $0.columns, rows: $0.rows, alignments: $0.alignments) }) }
        let format = arguments.format.lowercased()
        if format == "txt" {
            let sourceTextHasContent = !arguments.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            sections = sections.compactMap { section in
                let paragraphs = section.paragraphs.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                let bullets = section.bullets.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                guard !paragraphs.isEmpty || !bullets.isEmpty else { return nil }
                return GeneratedSection(heading: section.heading, paragraphs: paragraphs, bullets: bullets, tables: section.tables.map { GeneratedTable(columns: $0.columns, rows: $0.rows, alignments: $0.alignments) })
            }
            let titleHasContent = !arguments.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard sourceTextHasContent || titleHasContent || !sections.isEmpty else { throw DocumentGenerationError.invalidSpec("Plain text content is empty") }
        } else if ["markdown", "md", "pdf", "rtf"].contains(format) {
            let emptySections = sections.filter { $0.heading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let contentlessSections = sections.filter { $0.paragraphs.isEmpty && $0.bullets.isEmpty && $0.tables.isEmpty }
            let genericSections = sections.filter { $0.heading.lowercased().hasPrefix("section ") }
            let valid = !sections.isEmpty && emptySections.isEmpty && contentlessSections.isEmpty && genericSections.isEmpty
#if DEBUG
            if !valid { Self.logger.error("VALIDATION_FAIL invocation=\(invocationID, privacy: .public) narrativeEmpty=\(sections.isEmpty, privacy: .public) emptyHeadingCount=\(emptySections.count, privacy: .public) contentlessCount=\(contentlessSections.count, privacy: .public) genericHeadingCount=\(genericSections.count, privacy: .public)") }
#endif
            guard valid else { throw DocumentGenerationError.invalidSpec("Narrative sections are incomplete") }
        }
        if format == "pdf" {
            sections = sections.map { section in
                GeneratedSection(heading: section.heading, paragraphs: section.paragraphs, bullets: section.bullets, tables: section.tables.enumerated().map { tableIndex, table in
                    DocumentGenerationTool.normalizedPDFTable(DocumentGenerationTable(columns: table.columns, rows: table.rows, alignments: table.alignments), location: "section", index: tableIndex)
                }.map { GeneratedTable(columns: $0.columns, rows: $0.rows, alignments: $0.alignments) })
            }
        }
        if format == "html" {
            let html = arguments.html
            let directHTML = !arguments.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if directHTML { try DocumentGenerationService.validateRawHTML(arguments.sourceText) }
            guard directHTML || (!arguments.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  (html?.sections.isEmpty == false || html?.cards.isEmpty == false || html?.tables.isEmpty == false || !sections.isEmpty)) else { throw DocumentGenerationError.invalidSpec("HTML content is empty") }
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
            let tables = try arguments.tables.enumerated().map { tableIndex, table -> GeneratedTable in
                guard !table.columns.isEmpty,
                      table.columns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                      table.rows.allSatisfy({ $0.count == table.columns.count }) else {
                    throw DocumentGenerationError.invalidSpec("table structure")
                }
                let normalized = DocumentGenerationTool.normalizedPDFTable(table, location: "top-level", index: tableIndex)
                return GeneratedTable(columns: normalized.columns, rows: normalized.rows, alignments: normalized.alignments)
            }
            artifact = try service.generatePDF(NarrativeDocumentSpec(title: arguments.title, format: "pdf", sections: sections, tables: tables, suggestedFilename: filename, subtitle: arguments.subtitle))
        case "html":
            if !arguments.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                artifact = try service.generateSource(title: "", sections: [GeneratedSection(heading: "", paragraphs: [arguments.sourceText], bullets: [])], format: "html", filename: filename)
            } else {
                let html = arguments.html ?? DocumentGenerationHTMLContent(sections: arguments.sections, tables: arguments.tables.map { DocumentGenerationTable(columns: $0.columns, rows: $0.rows, alignments: $0.alignments) })
                artifact = try service.generateHTML(title: arguments.title, subtitle: arguments.subtitle, content: html, filename: filename)
            }
        case "txt":
            if !arguments.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                artifact = try service.generateSource(title: "", sections: [GeneratedSection(heading: "", paragraphs: [arguments.sourceText], bullets: [])], format: "txt", filename: filename)
            } else {
                artifact = try service.generateNarrative(NarrativeDocumentSpec(title: arguments.title, format: arguments.format, sections: sections, tables: [], suggestedFilename: filename))
            }
        case "markdown", "md": artifact = try service.generateNarrative(NarrativeDocumentSpec(title: arguments.title, format: arguments.format, sections: sections, tables: [], suggestedFilename: filename))
        case "py", "python", "ts", "typescript":
            let original = try Self.checkedSource(arguments.sourceText, format: format)
            let ext = ["py", "python"].contains(format) ? "py" : "ts"
            let validation = try await LocalSourceCheck.check(original, ext: ext)
            guard validation.diagnostic.isEmpty else { throw DocumentGenerationError.invalidSpec(validation.diagnostic) }
            artifact = try service.generateSource(title: arguments.title, sections: [GeneratedSection(heading: "", paragraphs: [original], bullets: [])], format: ext, filename: filename)
        case "xml":
            if !arguments.xmlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Self.logger.debug("XML_PATH selected=direct-text bytes=\(arguments.xmlText.utf8.count, privacy: .public)")
                artifact = try service.generateXMLText(arguments.xmlText, filename: filename)
            } else {
                guard let xml = arguments.xml else { throw DocumentGenerationError.invalidSpec("XML content is required: provide complete xmlText or structured xml") }
                Self.logger.debug("XML_PATH selected=structured nodes=\(xml.nodes.count, privacy: .public)")
                artifact = try service.generateXML(xml, filename: filename)
            }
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
        let registeredCount = await GeneratedArtifactRegistry.shared.artifacts(for: conversationID).count
        Self.logger.debug("REGISTER invocation=\(invocationID, privacy: .public) conversation=\(conversationID.uuidString, privacy: .public) filename=\(artifact.displayFilename, privacy: .public) id=\(artifact.id.uuidString, privacy: .public) bytes=\(artifact.byteCount, privacy: .public) artifactCount=\(registeredCount, privacy: .public)")
#endif
        onArtifact?(artifact)
        return "Verified artifact: \(artifact.displayFilename), format=\(artifact.format), bytes=\(artifact.byteCount)"
    }
    private static func jsonValue(_ value: Any) -> JSONValue { switch value { case let v as String: .string(v); case let v as Bool: .bool(v); case let v as NSNumber: .number(v.doubleValue); case let v as [String: Any]: .object(v.mapValues(jsonValue)); case let v as [Any]: .array(v.map(jsonValue)); default: .null } }
}
