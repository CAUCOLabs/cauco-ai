import Testing
import Foundation
@testable import CAUCO_AI

@MainActor
struct SourceFileGenerationToolTests {
    private func cleanup(_ ids: [UUID]) { for id in ids { DocumentGenerationService.removeArtifacts(for: id); GeneratedArtifactRegistry.shared.clear(id) } }

    @Test func sourceToolPreservesExactBytesAndRegistersArtifact() async throws {
        let id = UUID(); defer { cleanup([id]) }
        let source = "<!doctype html>\n<html><head><style>body { color: red; }</style></head><body><script>const café = '雪';</script></body></html>\n"
        let tool = SourceFileGenerationTool(conversationID: id, onArtifact: nil)
        _ = try await tool.call(arguments: .init(format: "html", filename: "exact.html", sourceText: source))
        let artifacts = GeneratedArtifactRegistry.shared.artifacts(for: id)
        #expect(artifacts.count == 1)
        #expect(try Data(contentsOf: URL(fileURLWithPath: artifacts[0].localPath)) == Data(source.utf8))
        #expect(artifacts[0].byteCount == Data(source.utf8).count)
    }

    @Test func sourceToolIsConversationScopedAndPreservesOriginalDuringRevision() async throws {
        let first = UUID(); let second = UUID(); defer { cleanup([first, second]) }
        let original = "<html>\n<body>original</body>\n</html>\n"
        let revised = "<html>\n<body>revised</body>\n</html>\n"
        let firstTool = SourceFileGenerationTool(conversationID: first, onArtifact: nil)
        _ = try await firstTool.call(arguments: .init(format: "html", filename: "original.html", sourceText: original))
        let before = try Data(contentsOf: URL(fileURLWithPath: GeneratedArtifactRegistry.shared.artifacts(for: first)[0].localPath))
        _ = try await firstTool.call(arguments: .init(format: "html", filename: "revised.html", sourceText: revised))
        let artifacts = GeneratedArtifactRegistry.shared.artifacts(for: first)
        #expect(artifacts.count == 2)
        #expect(artifacts[0].id != artifacts[1].id)
        #expect(try Data(contentsOf: URL(fileURLWithPath: artifacts[0].localPath)) == before)
        #expect(GeneratedArtifactRegistry.shared.artifacts(for: second).isEmpty)
    }

    @Test func sourceToolValidatesFormatsAndSourceCode() async throws {
        let id = UUID(); defer { cleanup([id]) }
        let tool = SourceFileGenerationTool(conversationID: id, onArtifact: nil)
        do { _ = try await tool.call(arguments: .init(format: "pdf", filename: "bad.pdf", sourceText: "x")); #expect(Bool(false)) }
        catch let error as DocumentGenerationError { if case .unsupportedFormat = error { #expect(Bool(true)) } else { #expect(Bool(false)) } }
        let feedback = try await tool.call(arguments: .init(format: "py", filename: "bad.py", sourceText: "print('one line')"))
        #expect(feedback.contains("Validation failed")); #expect(feedback.contains("No artifact was created"))
        do { _ = try await tool.call(arguments: .init(format: "py", filename: "bad.py", sourceText: "print('one line')")); #expect(Bool(false)) }
        catch let error as DocumentGenerationError { if case .invalidSpec = error { #expect(Bool(true)) } else { #expect(Bool(false)) } }
    }

    @Test func bothProductionDocumentToolsAreRegistered() throws {
        let id = UUID(); defer { cleanup([id]) }
        let manager = FoundationModelSessionManager(); try manager.createSession(for: id); defer { try? manager.releaseSession(for: id) }
        let names = try manager.registeredToolNames(for: id)
        #expect(names == ["calculator", "create_source_file", "create_document"])
    }

    @Test func existingDocumentGenerationRemainsAvailable() async throws {
        let id = UUID(); defer { cleanup([id]) }
        let tool = DocumentGenerationTool(conversationID: id, onArtifact: nil)
        _ = try await tool.call(arguments: .init(format: "txt", filename: "structured.txt", title: "Title", sections: [.init(heading: "Heading", paragraphs: ["Body"], bullets: [])], columns: [], rows: [], jsonText: "", artifactPaths: []))
        #expect(GeneratedArtifactRegistry.shared.artifacts(for: id).count == 1)
    }

    @Test func rawHTMLValidationRejectsMalformedJSONBeforeWriteAndRegistration() async throws {
        let first = UUID(); let second = UUID(); defer { cleanup([first, second]) }
        let malformed = #"{"format":"HTML","filename":"index.html","sourceText":"<h1>truncated"}"#
        let sourceTool = SourceFileGenerationTool(conversationID: first, onArtifact: nil)
        let documentTool = DocumentGenerationTool(conversationID: second, onArtifact: nil)
        do { _ = try await sourceTool.call(arguments: .init(format: "html", filename: "bad.html", sourceText: malformed)); #expect(Bool(false)) }
        catch let error as DocumentGenerationError { if case .invalidSpec = error { #expect(Bool(true)) } else { #expect(Bool(false)) } }
        do { _ = try await documentTool.call(arguments: .init(format: "html", filename: "bad.html", title: "", sections: [], columns: [], rows: [], jsonText: "", sourceText: malformed, artifactPaths: [])); #expect(Bool(false)) }
        catch let error as DocumentGenerationError { if case .invalidSpec = error { #expect(Bool(true)) } else { #expect(Bool(false)) } }
        #expect(GeneratedArtifactRegistry.shared.artifacts(for: first).isEmpty)
        #expect(GeneratedArtifactRegistry.shared.artifacts(for: second).isEmpty)
        #expect(!(try FileManager.default.fileExists(atPath: DocumentGenerationService(conversationID: first).root.appendingPathComponent("bad.html").path)))
        #expect(!(try FileManager.default.fileExists(atPath: DocumentGenerationService(conversationID: second).root.appendingPathComponent("bad.html").path)))
    }

    @Test func rawHTMLValidationPreservesCSSJavaScriptUnicodeAndStructuredHTMLStillWorks() async throws {
        let rawID = UUID(); let structuredID = UUID(); defer { cleanup([rawID, structuredID]) }
        let raw = "<!doctype html>\n<html><head><style>.x{color:red}</style></head><body><script>const café = '雪';</script><p class=\"x\">OK</p></body></html>\n"
        let sourceTool = SourceFileGenerationTool(conversationID: rawID, onArtifact: nil)
        _ = try await sourceTool.call(arguments: .init(format: "html", filename: "raw.html", sourceText: raw))
        let rawArtifact = try #require(GeneratedArtifactRegistry.shared.artifacts(for: rawID).first)
        #expect(try Data(contentsOf: URL(fileURLWithPath: rawArtifact.localPath)) == Data(raw.utf8))
        let documentTool = DocumentGenerationTool(conversationID: structuredID, onArtifact: nil)
        _ = try await documentTool.call(arguments: .init(format: "html", filename: "structured.html", title: "Structured", sections: [.init(heading: "Section", paragraphs: ["Body"], bullets: [])], columns: [], rows: [], jsonText: "", artifactPaths: [], html: .init(sections: [.init(heading: "Section", paragraphs: ["Body"], bullets: [])])))
        #expect(GeneratedArtifactRegistry.shared.artifacts(for: structuredID).count == 1)
    }
}
