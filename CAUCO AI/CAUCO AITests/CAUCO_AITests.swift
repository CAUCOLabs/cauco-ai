import Testing
import Foundation
import FoundationModels
@testable import CAUCO_AI

struct CAUCO_AITests {
    private func fixture(_ name: String, _ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-\(UUID().uuidString)-\(name)")
        try contents.data(using: .utf8)!.write(to: url)
        return url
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
