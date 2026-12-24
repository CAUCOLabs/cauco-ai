import Testing
import Foundation
import FoundationModels
import ZIPFoundation
import AppKit
@testable import CAUCO_AI

private extension Array where Element == ChatAttachment { var single: ChatAttachment? { count == 1 ? first : nil } }

struct CAUCO_AITests {
    private func fixture(_ name: String, _ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-\(UUID().uuidString)-\(name)")
        try contents.data(using: .utf8)!.write(to: url)
        return url
    }

    private func imageFixture(_ name: String, _ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-\(UUID().uuidString)-\(name)")
        let image = NSImage(size: NSSize(width: 1200, height: 300)); image.lockFocus(); NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1200, height: 300).fill(); (text as NSString).draw(at: NSPoint(x: 40, y: 120), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black]); image.unlockFocus()
        try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: url); return url
    }

    @Test func stage427VisualEvidenceSeparatesCategoriesAndMetadata() throws {
        let url = try imageFixture("evidence.png", "CAUCO VISION TEST")
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try VisualAnalysisService().analyzeImage(url: url)
        #expect(result.evidence.contains("Format: public.png"))
        #expect(result.evidence.contains("Dimensions: width="))
        #expect(result.evidence.contains("OCR observations"))
        #expect(result.evidence.contains("Classification observations (not OCR)"))
        #expect(result.evidence.contains("Animal observations (not human/document detection)"))
        #expect(result.evidence.contains("Human detections:"))
        #expect(result.evidence.contains("Barcode observations:"))
        #expect(!result.evidence.contains("Format: Not specified"))
    }

    @Test func stage427MalformedImageIsRejected() throws {
        let url = try fixture("broken.png", "not an image")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: AttachmentExtractionError.self) { try AttachmentExtractionService().extract(url: url) }
    }

    @Test func stage426IndexRetrievesBeginningMiddleEndAndPreservesSource() throws {
        let started = Date()
        let db = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: db) }
        let index = try DocumentIndexService(url: db); let conversation = UUID()
        let attachment = ChatAttachment(id: UUID(), filename: "long-document.txt", contentType: "public.plain-text", content: "BEGIN_REFERENCE AURORA-BEGIN-6F3C-91D2\n" + String(repeating: "body ", count: 2_000) + "MIDDLE_REFERENCE AURORA-MIDDLE-2B7E-44A1\n" + String(repeating: "body ", count: 2_000) + "END_REFERENCE AURORA-END-8C5D-73F0", archivePath: "docs/long-document.txt")
        try index.index(attachment, conversationID: conversation)
        for (query, value) in [("AURORA-BEGIN-6F3C-91D2", "AURORA-BEGIN-6F3C-91D2"), ("AURORA-MIDDLE-2B7E-44A1", "AURORA-MIDDLE-2B7E-44A1"), ("AURORA-END-8C5D-73F0", "AURORA-END-8C5D-73F0")] { let hits = try index.search(query, conversationID: conversation); #expect(hits.contains { $0.content.contains(value) && $0.sourcePath == "docs/long-document.txt" }) }
        let elapsed = Date().timeIntervalSince(started); let size = (try? FileManager.default.attributesOfItem(atPath: db.path)[.size] as? NSNumber)?.intValue ?? 0
        print("STAGE42.6 retrieval metrics: bytes=\(attachment.content.utf8.count), fragments=\(DocumentIndexService.chunk(attachment.content, size: 3_000).count), indexBytes=\(size), indexingAndQuerySeconds=\(elapsed)")
    }

    @Test func stage426IndexPersistsAndIsConversationScoped() throws {
        let db = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-index-\(UUID().uuidString).sqlite"); defer { try? FileManager.default.removeItem(at: db) }
        let first = UUID(); let second = UUID(); let document = ChatAttachment(id: UUID(), filename: "same.txt", contentType: "text/plain", content: "FINNISH_UNIQUE_REFERENCE")
        try DocumentIndexService(url: db).index(document, conversationID: first)
        let reopened = try DocumentIndexService(url: db)
        #expect(try reopened.search("FINNISH_UNIQUE_REFERENCE", conversationID: first).count == 1)
        #expect(try reopened.search("FINNISH_UNIQUE_REFERENCE", conversationID: second).isEmpty)
        try reopened.removeConversation(first)
        #expect(try reopened.search("FINNISH_UNIQUE_REFERENCE", conversationID: first).isEmpty)
    }

    @Test func stage426NaturalLanguageQueriesUseTokenRetrievalAndKeepSource() throws {
        let db = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: db) }
        let conversation = UUID()
        let document = ChatAttachment(id: UUID(), filename: "long-document.txt", contentType: "text/plain",
            content: "BEGIN_REFERENCE AURORA-BEGIN-6F3C-91D2\n" + String(repeating: "body ", count: 800) +
                "MIDDLE_REFERENCE AURORA-MIDDLE-2B7E-44A1\n" + String(repeating: "body ", count: 800) +
                "END_REFERENCE AURORA-END-8C5D-73F0", archivePath: "long-document.txt")
        let index = try DocumentIndexService(url: db)
        try index.index(document, conversationID: conversation)
        let questions = [
            ("¿Cuál es el valor exacto de BEGIN_REFERENCE en el documento adjunto? Indica también la fuente.", "AURORA-BEGIN-6F3C-91D2"),
            ("¿Cuál es el valor exacto de MIDDLE_REFERENCE en el documento adjunto? Indica también la fuente.", "AURORA-MIDDLE-2B7E-44A1"),
            ("¿Cuál es el valor exacto de END_REFERENCE en el documento adjunto? Indica también la fuente.", "AURORA-END-8C5D-73F0")
        ]
        for (question, value) in questions {
            let effective = DocumentIndexService.effectiveFTSQuery(question)
            #expect(!effective.contains("¿"))
            #expect(!effective.contains("Indica también la fuente"))
            let hits = try index.search(question, conversationID: conversation)
            #expect(hits.contains { $0.content.contains(value) && $0.sourcePath == "long-document.txt" })
            #expect(DocumentAnalysisCoordinator.admitted(hits, availableTokens: 6_000).contains { $0.content.contains(value) })
        }
    }

    @Test @MainActor func stage426LongPasteUsesExactPromptBudget() async throws {
        var text = (1...2000).map { String(format: "Sección %04d: Documento de prueba para la indexación local de CAUCO AI.", $0) }.joined(separator: "\n")
        text += "\nFINAL_REFERENCE: CAUCO-PASTE-7429"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-paste-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pasted-text.txt")
        try Data(text.utf8).write(to: url)
        let attachment = try AttachmentExtractionService().extract(url: url)
        #expect(attachment.content == text)
        let db = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: db) }
        let conversation = UUID(); let index = try DocumentIndexService(url: db)
        try index.index(attachment, conversationID: conversation)
        let question = "¿Cuál es el valor exacto de FINAL_REFERENCE en el documento adjunto?"
        let hits = try index.search(question, conversationID: conversation, limit: 64)
        #expect(hits.contains { $0.content.contains("CAUCO-PASTE-7429") && $0.filename == "pasted-text.txt" })
        let source = hits.first(where: { $0.content.contains("CAUCO-PASTE-7429") })!
        #expect(source.fragmentIndex == 48)
        let prompt = question + DocumentAnalysisCoordinator.sourceText(source)
        let manager = FoundationModelSessionManager()
        try manager.createSession(for: conversation)
        #expect(try await manager.promptFitsContext(for: conversation, prompt: prompt, reservedGenerationTokens: 512))
        try manager.releaseSession(for: conversation)
    }

    @Test func stage426ChunkAdmissionRespectsBudget() {
        let fragments = (0..<20).map { IndexedFragment(id: Int64($0), conversationID: UUID(), documentID: UUID(), filename: "x", sourcePath: nil, fragmentIndex: $0, content: String(repeating: "x", count: 3_000)) }
        #expect(DocumentAnalysisCoordinator.admitted(fragments, availableTokens: 1_000).count < fragments.count)
    }

    @Test func stage426LargeTextEndToEndIngestionPreservesAndIndexesFixture() throws {
        let url = URL(fileURLWithPath: "/Users/cauco/Desktop/cauco-ai-test-files/stage-42-6/long-document.txt")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let extracted = try AttachmentExtractionService().extract(url: url)
        #expect(extracted.content.utf8.count == (try Data(contentsOf: url)).count)
        let db = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-index-\(UUID().uuidString).sqlite"); defer { try? FileManager.default.removeItem(at: db) }
        let index = try DocumentIndexService(url: db); let conversation = UUID(); try index.index(extracted, conversationID: conversation)
        for value in ["AURORA-BEGIN-6F3C-91D2", "AURORA-MIDDLE-2B7E-44A1", "AURORA-END-8C5D-73F0"] { #expect(try index.search(value, conversationID: conversation).contains { $0.filename == "long-document.txt" }) }
        #expect(DocumentAnalysisCoordinator.admitted([IndexedFragment(id: 1, conversationID: conversation, documentID: extracted.id, filename: extracted.filename, sourcePath: nil, fragmentIndex: 0, content: extracted.content)], availableTokens: 6_000).isEmpty)
    }

    @Test func nestedArchiveSharesCumulativeBudget() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let inner = root.appendingPathComponent("note.txt"); try "nested".data(using: .utf8)!.write(to: inner)
        let nested = root.appendingPathComponent("nested.zip")
        try FileManager.default.zipItem(at: inner, to: nested)
        let outer = root.appendingPathComponent("outer.zip")
        try FileManager.default.zipItem(at: nested, to: outer)
        let docs = try LocalArchiveService().extractDocuments(from: outer)
        #expect(docs.count == 1)
        #expect(docs.first?.content.contains("nested") == true)
    }

    @Test func oversizedRecursiveArchiveIsRejectedBySharedLimit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("large.txt")
        try Data(repeating: 65, count: Int(LocalArchiveService.maxEntryBytes + 1)).write(to: source)
        let url = root.appendingPathComponent("large.zip")
        try FileManager.default.zipItem(at: source, to: url)
        #expect(throws: LocalArchiveError.self) { _ = try LocalArchiveService().extractDocuments(from: url) }
    }

    @Test func attachmentExtractionCoversLocalStructuredAndSourceFormats() throws {
        let service = AttachmentExtractionService()
        let cases = [
            ("notes.md", "# Heading\nbody"),
            ("data.json", "{\"name\":\"Ada\",\"count\":2}"),
            ("rows.csv", "name,score\nAda,10"),
            ("rows.tsv", "name\tscore\nAda\t10"),
            ("data.xml", "<root><name>Ada</name><score>10</score></root>"),
            ("config.yaml", "name: Ada\nactive: true"),
            ("page.html", "<h1>Title</h1><p>Hello</p>"),
            ("main.swift", "let answer = 42")
        ]
        for (name, source) in cases {
            let attachment = try service.extract(url: try fixture(name, source))
            let expected = name.hasSuffix("json") || name.hasSuffix("csv") || name.hasSuffix("tsv") || name.hasSuffix("xml")
                ? "Ada" : name.hasSuffix("html") ? "Title" : source.components(separatedBy: CharacterSet.whitespacesAndNewlines).first ?? ""
            #expect(attachment.content.contains(expected))
        }
    }

    @Test func attachmentExtractionReadsRTFText() throws {
        let url = try fixture("note.rtf", #"{\rtf1\ansi RTF content}"#)
        #expect(try AttachmentExtractionService().extract(url: url).content.contains("RTF content"))
    }

    @Test func htmlAttachmentTypeAndInlineBreakNormalizationAreLocal() throws {
        let attachment = try AttachmentExtractionService().extract(url: try fixture("offline.html", "<p>ORION-742</p>"))
        #expect(attachment.content == "ORION-742")
        #expect(MarkdownNormalizer.normalizeInlineHTML("one<br>two<br/>three<br />four") == "one\ntwo\nthree\nfour")
    }

    @Test func markdownNestedEmphasisAndFencedHTMLRemainDistinct() throws {
        let emphasis = try AttributedString(markdown: "**outer _inner_**", options: .init(interpretedSyntax: .full))
        #expect(String(emphasis.characters) == "outer inner")
        let fenced = "```html\n<br>literal\n```"
        #expect(MarkdownNormalizer.normalizeInlineHTML(fenced) == fenced)
    }

    @Test func attachmentExtractionRejectsUnsupportedMalformedAndOversizedFiles() throws {
        let service = AttachmentExtractionService()
        #expect(throws: AttachmentExtractionError.self) { try service.extract(url: try fixture("archive.docx", "not a docx")) }
        #expect(throws: AttachmentExtractionError.self) { try service.extract(url: try fixture("bad.json", "{bad")) }
        let large = String(repeating: "x", count: AttachmentExtractionService.maxBytes + 1)
        #expect(throws: AttachmentExtractionError.self) { try service.extract(url: try fixture("large.txt", large)) }
    }

    @Test func archivePreservesOriginalFilenameAndRelativePath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try Data("ORION-742".utf8).write(to: root.appendingPathComponent("nested/report.md"))
        let zip = root.deletingLastPathComponent().appendingPathComponent("report-bundle.zip")
        try FileManager.default.zipItem(at: root, to: zip, shouldKeepParent: false)
        let attachments = try LocalArchiveService().extractDocuments(from: zip)
        #expect(attachments.contains { $0.filename == "nested/report.md" && $0.archiveFilename == "report-bundle.zip" && $0.archivePath == "nested/report.md" && $0.content.contains("ORION-742") })
        try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: zip)
    }

    @Test func independentlyGeneratedOfficeDocumentsExtractKnownValues() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-office-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try makeOfficeFixture(at: root.appendingPathComponent("office.docx"), parts: ["word/document.xml": "<document><body><p>ORION DOCX Heading</p><p>ORION DOCX paragraph</p><p>DOCX A DOCX D</p></body></document>"])
        try makeOfficeFixture(at: root.appendingPathComponent("office.xlsx"), parts: ["xl/workbook.xml": "<workbook><sheets><sheet name=\"Alpha\"/><sheet name=\"Beta\"/></sheets></workbook>", "xl/worksheets/sheet1.xml": "<worksheet><row><c r=\"A1\" t=\"inlineStr\"><is><t>ORION SHARED</t></is></c><c r=\"B1\"><v>42</v></c><c r=\"C1\"><v>TRUE</v></c><c r=\"D1\"><f>B1*2</f><v>84</v></c></row></worksheet>", "xl/worksheets/sheet2.xml": "<worksheet><row><c r=\"A1\" t=\"inlineStr\"><is><t>INLINE VALUE</t></is></c></row><row><c r=\"B2\"><v>7</v></c></row></worksheet>"])
        try makeOfficeFixture(at: root.appendingPathComponent("office.pptx"), parts: ["ppt/slides/slide1.xml": "<p:sld><p:cSld><a:t>ORION SLIDE ONE</a:t><a:t>ORION SLIDE TWO</a:t><a:t>ORION SLIDE THREE</a:t></p:cSld></p:sld>"])
        for (name, values) in [("office.docx", ["ORION DOCX Heading", "ORION DOCX paragraph", "DOCX A", "DOCX D"]), ("office.xlsx", ["Alpha", "ORION SHARED", "42", "84", "Beta", "INLINE VALUE", "7"]), ("office.pptx", ["ORION SLIDE ONE", "ORION SLIDE TWO", "ORION SLIDE THREE"])] {
            let attachments = try LocalArchiveService().extractDocuments(from: root.appendingPathComponent(name))
            let content = attachments.map(\.content).joined(separator: "\n")
            for value in values { #expect(content.contains(value), "Missing \(value) in \(name)") }
        }
        let xlsx = try LocalArchiveService().extractDocuments(from: root.appendingPathComponent("office.xlsx")).single!.content
        #expect(xlsx == "[Worksheet: Alpha]\nA1=ORION SHARED | B1=42 | C1=TRUE | D1=84 (formula: B1*2)\n\n[Worksheet: Beta]\nA1=INLINE VALUE\nB2=7")
        #expect(xlsx.components(separatedBy: "[Worksheet:").count - 1 == 2)
        #expect(!xlsx.contains("[Worksheet 1]")); #expect(!xlsx.contains("[Worksheet 2]"))
    }

    private func makeOfficeFixture(at url: URL, parts: [String: String]) throws {
        let archive = try Archive(url: url, accessMode: .create)
        for (path, value) in parts { try archive.addEntry(with: path, type: .file, uncompressedSize: UInt32(value.utf8.count), compressionMethod: .none) { position, size in value.data(using: .utf8)!.subdata(in: Int(position)..<Int(position) + size) } }
    }

    @Test func calculatorExecutesOnlySupportedFiniteOperations() async throws {
        let tool = CalculatorTool()
        #expect(try await tool.call(arguments: CalculatorArguments(expression: "(2 + 3) * 4")) == "20.0")
        #expect(try await tool.call(arguments: CalculatorArguments(expression: "1 / 0")) == "Division by zero is not allowed.")
    }

    @Test func nativeToolRegistryContainsOnlyExplicitCalculatorTool() {
        #expect(NativeToolRegistry.tools().map(\.name) == ["calculator"])
    }

    @Test @MainActor func foundationModelSessionsAreIndependentAndReleasable() throws {
        let manager = FoundationModelSessionManager()
        let first = UUID(); let second = UUID()
        try manager.createSession(for: first)
        try manager.createSession(for: second)
        #expect(manager.retainedSessionCount == 2)
        try manager.releaseSession(for: first)
        #expect(!manager.hasSession(for: first))
        #expect(manager.hasSession(for: second))
    }
}
