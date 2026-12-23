import Testing
import Foundation
import FoundationModels
import ZIPFoundation
@testable import CAUCO_AI

private extension Array where Element == ChatAttachment { var single: ChatAttachment? { count == 1 ? first : nil } }

struct CAUCO_AITests {
    private func fixture(_ name: String, _ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-\(UUID().uuidString)-\(name)")
        try contents.data(using: .utf8)!.write(to: url)
        return url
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
        let root = URL(fileURLWithPath: "/Users/cauco/Desktop/cauco-ai-test-files/stage-42-4")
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
