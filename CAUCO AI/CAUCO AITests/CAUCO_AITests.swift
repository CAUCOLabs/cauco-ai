import Testing
import Foundation
import FoundationModels
import ZIPFoundation
import AppKit
import PDFKit
@testable import CAUCO_AI

private extension Array where Element == ChatAttachment { var single: ChatAttachment? { count == 1 ? first : nil } }

struct CAUCO_AITests {
    actor ArtifactCallbackCounter {
        private(set) var count = 0
        func record() { count += 1 }
    }
    actor WriteSignal {
        private var marked = false
        private var waiter: CheckedContinuation<Void, Never>?
        func mark() { marked = true; waiter?.resume(); waiter = nil }
        func wait() async { if marked { return }; await withCheckedContinuation { waiter = $0 } }
    }
    private func singleRequest(_ format: SingleDocumentFormat = .csv, filename: String = "table.csv", input: String = "exact original request") -> SingleDocumentRequest {
        SingleDocumentRequest(conversationID: UUID(), turnID: UUID(), originalInput: input, format: format, filename: filename)
    }

    private func generated(_ columns: [String], _ rows: [[String]], capture: ((String) -> Void)? = nil) -> SingleDocumentGenerationService {
        SingleDocumentGenerationService(contentGenerator: { input in
            capture?(input)
            return DelegatedTabularContent(columns: columns, rows: rows.map(DelegatedTabularRow.init(values:)))
        }, modelAvailable: { true })
    }

    private func fails(_ operation: () async throws -> Void) async -> Bool {
        do { try await operation(); return false } catch { return true }
    }

    @Test func singleDocumentServicePreservesInputAndApplicationMetadata() async throws {
        let conversation = UUID()
        var received = ""
        let service = generated(["A", "B"], [["1", "2"]], capture: { received = $0 })
        let request = SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "columns A and B; row 1, 2", format: .csv, filename: "owned.csv")
        let artifact = try await service.generate(request)
        #expect(received == request.originalInput); #expect(artifact.displayFilename == "owned.csv"); #expect(artifact.format == "csv")
    }

    @Test func singleDocumentServiceWritesExactCSVAndTSVBytes() async throws {
        for (format, filename, expected, columns, rows) in [(SingleDocumentFormat.csv, "two.csv", "A,B\n1,2\n", ["A", "B"], [["1", "2"]]), (.csv, "three.csv", "A,B,C\n1,2,3\n", ["A", "B", "C"], [["1", "2", "3"]]), (.csv, "four.csv", "A,B,C,D\n1,2,3,4\n", ["A", "B", "C", "D"], [["1", "2", "3", "4"]]), (.tsv, "two.tsv", "A\tB\n1\t2\n", ["A", "B"], [["1", "2"]])] {
            let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
            let artifact = try await generated(columns, rows).generate(SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "table", format: format, filename: filename))
            #expect(String(data: try Data(contentsOf: URL(fileURLWithPath: artifact.localPath)), encoding: .utf8) == expected)
        }
    }

    @Test func singleDocumentServiceRejectsInvalidMetadataAndShape() async throws {
        let bad = singleRequest(filename: "../table.csv")
        #expect(throws: SingleDocumentGenerationError.self) { try SingleDocumentGenerationService.validate(bad) }
        #expect(throws: SingleDocumentGenerationError.self) { try SingleDocumentGenerationService.validate(singleRequest(.tsv, filename: "table.csv")) }
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        #expect(await fails { _ = try await generated(["A", "B"], [["one"]]).generate(singleRequest()) })
        #expect(await fails { _ = try await generated(["", "B"], [["one", "two"]]).generate(singleRequest()) })
    }

    @Test func singleDocumentServiceRejectsDuplicateBeforeWritingAndIsolatesConversations() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let service = generated(["A"], [["one"]]); let request = singleRequest(filename: "same.csv", input: "one")
        _ = try await service.generate(SingleDocumentRequest(conversationID: conversation, turnID: request.turnID, originalInput: request.originalInput, format: .csv, filename: request.filename))
        #expect(await fails { _ = try await service.generate(SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "two", format: .csv, filename: request.filename)) })
        let other = UUID(); defer { DocumentGenerationService.removeArtifacts(for: other); Task { await GeneratedArtifactRegistry.shared.clear(other) } }
        let artifact = try await service.generate(SingleDocumentRequest(conversationID: other, turnID: UUID(), originalInput: "other", format: .csv, filename: request.filename))
        let owned = await GeneratedArtifactRegistry.shared.artifacts(for: other)
        #expect(owned.contains(artifact))
    }

    @Test func singleDocumentServiceCancellationLeavesNoArtifact() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let service = SingleDocumentGenerationService(contentGenerator: { _ in throw CancellationError() }, modelAvailable: { true })
        let request = SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "cancel", format: .csv, filename: "cancel.csv")
        do { _ = try await service.generate(request); #expect(Bool(false)) } catch let error as SingleDocumentGenerationError { #expect(error == .cancelled) }
        #expect((try? FileManager.default.contentsOfDirectory(atPath: DocumentGenerationService(conversationID: conversation).root.path))?.isEmpty == true)
        #expect(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).isEmpty)
    }

    @Test func singleDocumentServiceUsesTurnOwnershipAndReleasesAfterFailure() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let failing = SingleDocumentGenerationService(contentGenerator: { _ in throw NSError(domain: "test", code: 1) }, modelAvailable: { true })
        let turn = UUID()
        #expect(await fails { _ = try await failing.generate(SingleDocumentRequest(conversationID: conversation, turnID: turn, originalInput: "fail", format: .csv, filename: "one.csv")) })
        let succeeding = generated(["A"], [["ok"]])
        let first = try await succeeding.generate(SingleDocumentRequest(conversationID: conversation, turnID: turn, originalInput: "retry", format: .csv, filename: "two.csv"))
        #expect(first.displayFilename == "two.csv")
        #expect(await fails { _ = try await succeeding.generate(SingleDocumentRequest(conversationID: conversation, turnID: turn, originalInput: "duplicate", format: .csv, filename: "three.csv")) })
    }

    @Test func singleDocumentServicePreservesExistingPhysicalFileOnWriterFailure() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let writer = try DocumentGenerationService(conversationID: conversation)
        let url = writer.root.appendingPathComponent("existing.csv")
        let original = Data("existing\n".utf8); try original.write(to: url)
        let service = generated(["A"], [["new"]])
        #expect(await fails { _ = try await service.generate(SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "new", format: .csv, filename: "existing.csv")) })
        #expect(try Data(contentsOf: url) == original)
        #expect(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).isEmpty)
    }

    @Test func singleDocumentServiceReportsModelUnavailableBeforeInference() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let service = SingleDocumentGenerationService(contentGenerator: { _ in fatalError("must not run") }, modelAvailable: { false })
        do {
            _ = try await service.generate(singleRequest())
            #expect(Bool(false))
        } catch let error as SingleDocumentGenerationError {
            #expect(error == .modelUnavailable)
        }
    }

    @Test func singleDocumentServiceCleansUpAfterPostWriteCancellationAndCanRetry() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let signal = WriteSignal()
        let service = SingleDocumentGenerationService(contentGenerator: { _ in DelegatedTabularContent(columns: ["A"], rows: [DelegatedTabularRow(values: ["1"])]) }, modelAvailable: { true }, beforeRegistration: { _ in await signal.mark(); try Task.checkCancellation() })
        let request = SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "post-write", format: .csv, filename: "post-write.csv")
        let task = Task { try await service.generate(request) }
        await signal.wait(); task.cancel()
        do { _ = try await task.value; #expect(Bool(false)) } catch let error as SingleDocumentGenerationError { #expect(error == .cancelled) }
        let root = try DocumentGenerationService(conversationID: conversation).root
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(request.filename).path))
        let retry = try await generated(["A"], [["retry"]]).generate(SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "retry", format: .csv, filename: request.filename))
        #expect(FileManager.default.fileExists(atPath: retry.localPath))
    }

    @Test func singleDocumentServiceCleansUpAfterPostWriteRegistrationRejection() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let signal = WriteSignal()
        let service = SingleDocumentGenerationService(contentGenerator: { _ in DelegatedTabularContent(columns: ["A"], rows: [DelegatedTabularRow(values: ["1"])]) }, modelAvailable: { true }, registration: { artifact, _ in await signal.mark(); return false }, beforeRegistration: { _ in await signal.mark() })
        let request = SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "reject", format: .csv, filename: "reject.csv")
        do { _ = try await service.generate(request); #expect(Bool(false)) } catch let error as SingleDocumentGenerationError { #expect(error == .duplicateExecution) }
        let root = try DocumentGenerationService(conversationID: conversation).root
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(request.filename).path))
        #expect(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).isEmpty)
    }

    @Test func singleDocumentServiceSurfacesCleanupFailure() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let service = SingleDocumentGenerationService(contentGenerator: { _ in DelegatedTabularContent(columns: ["A"], rows: [DelegatedTabularRow(values: ["1"])]) }, modelAvailable: { true }, registration: { artifact, _ in try? FileManager.default.removeItem(atPath: artifact.localPath); return false })
        do { _ = try await service.generate(SingleDocumentRequest(conversationID: conversation, turnID: UUID(), originalInput: "cleanup", format: .csv, filename: "cleanup.csv")); #expect(Bool(false)) } catch let error as SingleDocumentGenerationError { #expect(error == .cleanupFailed) }
    }

    @Test func stage428ScalarContentSchemasValidateTablesAndJSON() throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation)
        for (format, columns, rows) in [("csv", ["A", "B"], [["1", "2"]]), ("tsv", ["X", "Y", "Z"], [["a", "b", "c"], ["d", "e", "f"]]), ("csv", ["W", "X", "Y", "Z"], [["1", "2", "3", "4"]])] {
            let artifact = try service.generateTable(TabularDocumentSpec(format: format, columns: columns, rows: rows, suggestedFilename: "table-\(format)-\(columns.count).\(format)")); #expect(artifact.format == format); #expect((try Data(contentsOf: URL(fileURLWithPath: artifact.localPath))).count > 0)
        }
        #expect(throws: DocumentGenerationError.self) { try service.generateTable(TabularDocumentSpec(format: "csv", columns: ["A", "B"], rows: [["only-one"]], suggestedFilename: "invalid.csv")) }
        let scalar = ScalarJSONDocument(strings: [ScalarJSONString(key: "name", value: "Orion")], integers: [ScalarJSONInt(key: "count", value: 7)], booleans: [ScalarJSONBool(key: "enabled", value: true)])
        #expect(try DocumentGenerationService.scalarObject(from: scalar) == ["name": .string("Orion"), "count": .number(7), "enabled": .bool(true)])
        let duplicate = ScalarJSONDocument(strings: [ScalarJSONString(key: "same", value: "text")], integers: [ScalarJSONInt(key: "same", value: 1)], booleans: [])
        #expect(throws: DocumentGenerationError.self) { try DocumentGenerationService.scalarObject(from: duplicate) }
        let json = try service.generateJSON(StructuredDocumentSpec(format: "json", value: ["name": .string("Orion"), "count": .number(7), "enabled": .bool(true)], suggestedFilename: "config.json")); let object = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: json.localPath))) as! [String: Any]; #expect(object["name"] as? String == "Orion"); #expect(object["count"] as? Double == 7); #expect(object["enabled"] as? Bool == true)
        let rich = try service.generateJSON(StructuredDocumentSpec(format: "json", value: ["nested": .object(["x": .number(1)]), "items": .array([.string("a"), .number(2)]), "missing": .null, "ratio": .number(1.25)], suggestedFilename: "rich.json")); let richObject = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: rich.localPath))) as! [String: Any]; #expect((richObject["nested"] as? [String: Any])?["x"] as? Double == 1); #expect((richObject["items"] as? [Any])?.count == 2); #expect(richObject["missing"] is NSNull); #expect(richObject["ratio"] as? Double == 1.25)
    }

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

    @Test @MainActor func stage428ArtifactRegistryZipUsesActiveConversationArtifacts() async throws {
        let conversation = UUID(); let other = UUID(); let service = try DocumentGenerationService(conversationID: conversation); defer { DocumentGenerationService.removeArtifacts(for: conversation); DocumentGenerationService.removeArtifacts(for: other); Task { await GeneratedArtifactRegistry.shared.clear(conversation); await GeneratedArtifactRegistry.shared.clear(other) } }
        let csv = try service.generateTable(TabularDocumentSpec(format: "csv", columns: ["A", "B"], rows: [["1", "2"]], suggestedFilename: "one.csv"))
        let md = try service.generateNarrative(NarrativeDocumentSpec(title: "Two", format: "md", sections: [GeneratedSection(heading: "Heading", paragraphs: ["Español: acción", "Suomi: ääni"], bullets: [])], tables: [], suggestedFilename: "two.md"))
        let json = try service.generateJSON(StructuredDocumentSpec(format: "json", value: ["offline": .bool(true)], suggestedFilename: "three.json"))
        await GeneratedArtifactRegistry.shared.add(csv, conversationID: conversation); await GeneratedArtifactRegistry.shared.add(md, conversationID: conversation); await GeneratedArtifactRegistry.shared.add(json, conversationID: conversation)
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        let zipResult = try await tool.call(arguments: DocumentGenerationArguments(format: "zip", filename: "bundle.zip", title: "", sections: [], columns: [], rows: [], jsonText: "", artifactPaths: []))
        #expect(zipResult.contains("bundle.zip")); let archive = try Archive(url: URL(fileURLWithPath: service.root.path + "/bundle.zip"), accessMode: .read); let paths = Set(archive.map(\.path)); #expect(paths == Set(["one.csv", "two.md", "three.json"]))
        for artifact in [csv, md, json] { var extracted = Data(); let entry = try #require(archive[artifact.displayFilename]); _ = try archive.extract(entry) { extracted.append($0) }; let original = try Data(contentsOf: URL(fileURLWithPath: artifact.localPath)); #expect(extracted == original) }
        let otherService = try DocumentGenerationService(conversationID: other); let foreign = try otherService.generateTable(TabularDocumentSpec(format: "csv", columns: ["X"], rows: [["foreign"]], suggestedFilename: "foreign.csv")); await GeneratedArtifactRegistry.shared.add(foreign, conversationID: other); #expect(!paths.contains("foreign.csv"))
    }

    @Test @MainActor func stage428ArtifactRegistryRejectsMissingSourcesAndDeduplicates() async throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let artifact = try service.generateNarrative(NarrativeDocumentSpec(title: "A", format: "txt", sections: [GeneratedSection(heading: "H", paragraphs: ["P"], bullets: [])], tables: [], suggestedFilename: "a.txt")); await GeneratedArtifactRegistry.shared.add(artifact, conversationID: conversation); await GeneratedArtifactRegistry.shared.add(artifact, conversationID: conversation)
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil); let result = try await tool.call(arguments: DocumentGenerationArguments(format: "zip", filename: "dedup.zip", title: "", sections: [], columns: [], rows: [], jsonText: "", artifactPaths: [])); #expect(result.contains("dedup.zip")); let archive = try Archive(url: URL(fileURLWithPath: service.root.path + "/dedup.zip"), accessMode: .read); #expect(archive.filter { $0.path == "a.txt" }.count == 1)
        try FileManager.default.removeItem(atPath: artifact.localPath)
        var rejected = false
        do { _ = try await tool.call(arguments: DocumentGenerationArguments(format: "zip", filename: "missing.zip", title: "", sections: [], columns: [], rows: [], jsonText: "", artifactPaths: [artifact.localPath])) } catch { rejected = true }
        #expect(rejected)
    }

    @Test @MainActor func stage428ProductionZipResolvesRequestedArtifactFilenames() async throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation)
        defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let names = ["productos.csv", "notas.md", "informe.pdf", "config.json"]
        let artifacts = [
            try service.generateTable(TabularDocumentSpec(format: "csv", columns: ["Producto"], rows: [["Teclado"]], suggestedFilename: names[0])),
            try service.generateNarrative(NarrativeDocumentSpec(title: "Notas", format: "md", sections: [GeneratedSection(heading: "Resumen", paragraphs: ["Español y Suomi"], bullets: [])], tables: [], suggestedFilename: names[1])),
            try service.generatePDF(NarrativeDocumentSpec(title: "Informe", format: "pdf", sections: [GeneratedSection(heading: "Informe", paragraphs: ["1250 EUR"], bullets: [])], tables: [], suggestedFilename: names[2])),
            try service.generateJSON(StructuredDocumentSpec(format: "json", value: ["offline": .bool(true)], suggestedFilename: names[3]))
        ]
        for artifact in artifacts { await GeneratedArtifactRegistry.shared.add(artifact, conversationID: conversation) }
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        _ = try await tool.call(arguments: DocumentGenerationArguments(format: "zip", filename: "documentos.zip", title: "", sections: [], columns: [], rows: [], jsonText: "", artifactPaths: names))
        let archive = try Archive(url: service.root.appendingPathComponent("documentos.zip"), accessMode: .read)
        #expect(Set(archive.map(\.path)) == Set(names))
        for artifact in artifacts { var extracted = Data(); let entry = try #require(archive[artifact.displayFilename]); _ = try archive.extract(entry) { extracted.append($0) }; #expect(extracted == (try Data(contentsOf: URL(fileURLWithPath: artifact.localPath)))) }
    }

    @Test func registryPreservesExplicitSourcesButImplicitZIPUsesCurrentTurnOnly() async throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let old = try service.generateTable(TabularDocumentSpec(format: "csv", columns: ["Old"], rows: [["1"]], suggestedFilename: "old.csv"))
        await GeneratedArtifactRegistry.shared.add(old, conversationID: conversation)
        await GeneratedArtifactRegistry.shared.beginTurn(conversation)
        let current = try service.generateTable(TabularDocumentSpec(format: "csv", columns: ["Current"], rows: [["2"]], suggestedFilename: "current.csv"))
        await GeneratedArtifactRegistry.shared.add(current, conversationID: conversation)
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        _ = try await tool.call(arguments: DocumentGenerationArguments(format: "zip", filename: "implicit.zip", title: "", sections: [], columns: [], rows: [], jsonText: "", artifactPaths: []))
        let implicit = try Archive(url: service.root.appendingPathComponent("implicit.zip"), accessMode: .read)
        #expect(Set(implicit.map(\.path)) == ["current.csv"])
        _ = try await tool.call(arguments: DocumentGenerationArguments(format: "zip", filename: "explicit.zip", title: "", sections: [], columns: [], rows: [], jsonText: "", artifactPaths: ["old.csv"]))
        let explicit = try Archive(url: service.root.appendingPathComponent("explicit.zip"), accessMode: .read)
        #expect(Set(explicit.map(\.path)) == ["old.csv"])
    }

    @Test func registryRejectsAmbiguousExplicitZIPFilename() async throws {
        let conversation = UUID(); let other = UUID(); let service = try DocumentGenerationService(conversationID: conversation); defer { DocumentGenerationService.removeArtifacts(for: conversation); DocumentGenerationService.removeArtifacts(for: other); Task { await GeneratedArtifactRegistry.shared.clear(conversation); await GeneratedArtifactRegistry.shared.clear(other) } }
        let first = try service.generateTable(TabularDocumentSpec(format: "csv", columns: ["A"], rows: [["1"]], suggestedFilename: "same.csv"))
        let secondService = try DocumentGenerationService(conversationID: other)
        let second = try secondService.generateTable(TabularDocumentSpec(format: "csv", columns: ["B"], rows: [["2"]], suggestedFilename: "same.csv"))
        await GeneratedArtifactRegistry.shared.add(first, conversationID: conversation)
        await GeneratedArtifactRegistry.shared.add(second, conversationID: conversation)
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        do { _ = try await tool.call(arguments: DocumentGenerationArguments(format: "zip", filename: "ambiguous.zip", title: "", sections: [], columns: [], rows: [], jsonText: "", artifactPaths: ["same.csv"])); #expect(Bool(false)) } catch { #expect(error is DocumentGenerationError) }
    }

    @Test @MainActor func persistedArtifactsRestoreIdempotentlyAndRemainHistoricalOnly() async throws {
        let conversation = UUID(); let other = UUID(); let service = try DocumentGenerationService(conversationID: conversation); defer { DocumentGenerationService.removeArtifacts(for: conversation); DocumentGenerationService.removeArtifacts(for: other); GeneratedArtifactRegistry.shared.clear(conversation); GeneratedArtifactRegistry.shared.clear(other) }
        let valid = try service.generateTable(TabularDocumentSpec(format: "csv", columns: ["A"], rows: [["1"]], suggestedFilename: "restored.csv"))
        let missing = GeneratedArtifact(id: UUID(), displayFilename: "missing.csv", format: "csv", byteCount: 1, createdAt: .now, localPath: service.root.appendingPathComponent("missing.csv").path, status: "verified")
        let outside = GeneratedArtifact(id: UUID(), displayFilename: "outside.csv", format: "csv", byteCount: 1, createdAt: .now, localPath: "/tmp/outside.csv", status: "verified")
        GeneratedArtifactRegistry.shared.restoreHistorical([valid, valid, missing, outside], conversationID: conversation)
        GeneratedArtifactRegistry.shared.restoreHistorical([valid], conversationID: conversation)
        #expect(GeneratedArtifactRegistry.shared.artifacts(for: conversation).count == 1)
        #expect(GeneratedArtifactRegistry.shared.currentArtifacts(for: conversation).isEmpty)
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        _ = try await tool.call(arguments: DocumentGenerationArguments(format: "zip", filename: "restored.zip", title: "", sections: [], columns: [], rows: [], jsonText: "", artifactPaths: ["restored.csv"]))
        let archive = try Archive(url: service.root.appendingPathComponent("restored.zip"), accessMode: .read)
        var extracted = Data(); _ = try archive.extract(try #require(archive["restored.csv"])) { extracted.append($0) }
        #expect(extracted == (try Data(contentsOf: URL(fileURLWithPath: valid.localPath))))
        GeneratedArtifactRegistry.shared.beginTurn(conversation)
        #expect(GeneratedArtifactRegistry.shared.currentArtifacts(for: conversation).isEmpty)
        #expect(GeneratedArtifactRegistry.shared.artifacts(for: other).isEmpty)
    }

    @Test func stage428NarrativeToolPreservesStructuredContent() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation) }
        let captured = try DocumentGenerationService(conversationID: conversation)
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        _ = try await tool.call(arguments: DocumentGenerationArguments(format: "md", filename: "narrative.md", title: "CAUCO AI", sections: [DocumentGenerationSection(heading: "Arquitectura", paragraphs: ["Presupuesto: 1250 EUR", "Suomi: ääni"], bullets: ["Introducción"])], columns: [], rows: [], jsonText: "", artifactPaths: []))
        let text = try String(contentsOf: captured.root.appendingPathComponent("narrative.md"), encoding: .utf8); #expect(text.contains("Arquitectura")); #expect(text.contains("1250 EUR")); #expect(text.contains("Suomi: ääni")); #expect(text.contains("Introducción"))
    }

    @Test func conversationalDocumentToolGeneratesCSVAndTSVExactlyOnce() async throws {
        for (format, filename, expected) in [("csv", "products.csv", "Name,Count\nKeyboard,2\n"), ("tsv", "products.tsv", "Name\tCount\nKeyboard\t2\n")] {
            let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
            let counter = ArtifactCallbackCounter()
            let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: { _ in Task { await counter.record() } })
            let result = try await tool.call(arguments: DocumentGenerationArguments(format: format, filename: filename, title: "", sections: [], columns: ["Name", "Count"], rows: [["Keyboard", "2"]], jsonText: "", artifactPaths: []))
            #expect(result.contains(filename))
            let service = try DocumentGenerationService(conversationID: conversation)
            #expect(String(data: try Data(contentsOf: service.root.appendingPathComponent(filename)), encoding: .utf8) == expected)
            #expect(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).count == 1)
            await Task.yield()
            #expect(await counter.count == 1)
        }
    }

    @Test func conversationalDocumentToolRejectsInvalidTableStructure() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        do {
            _ = try await tool.call(arguments: DocumentGenerationArguments(format: "csv", filename: "bad.csv", title: "", sections: [], columns: ["A", "B"], rows: [["only-one"]], jsonText: "", artifactPaths: []))
            #expect(Bool(false))
        } catch { #expect(error is DocumentGenerationError) }
        #expect(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).isEmpty)
    }

    @Test func plainTextToolAllowsHeadinglessSectionsAndIgnoresEmptySections() async throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation); defer { DocumentGenerationService.removeArtifacts(for: conversation) }
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        _ = try await tool.call(arguments: DocumentGenerationArguments(format: "txt", filename: "headingless.txt", title: "", sections: [DocumentGenerationSection(heading: "", paragraphs: ["First paragraph", "  "], bullets: ["Bullet"]), DocumentGenerationSection(heading: "", paragraphs: [], bullets: [])], columns: [], rows: [], jsonText: "", artifactPaths: []))
        let text = try String(contentsOf: service.root.appendingPathComponent("headingless.txt"), encoding: .utf8)
        #expect(text == "First paragraph\n\n• Bullet")
    }

    @Test func plainTextToolRejectsEntirelyEmptyContent() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation) }
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        do {
            _ = try await tool.call(arguments: DocumentGenerationArguments(format: "txt", filename: "empty.txt", title: "  ", sections: [DocumentGenerationSection(heading: "", paragraphs: ["  "], bullets: [])], columns: [], rows: [], jsonText: "", artifactPaths: []))
            #expect(Bool(false))
        } catch { #expect(error is DocumentGenerationError) }
    }

    @Test func stage428ProductionPDFWriterFinalizesAndValidatesPages() throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation)
        defer { DocumentGenerationService.removeArtifacts(for: conversation) }
        let sections = ["Introducción", "Arquitectura", "Presupuesto"].map { GeneratedSection(heading: $0, paragraphs: [$0 == "Presupuesto" ? "Budget: 1250 EUR" : "CAUCO AI"], bullets: []) }
        let artifact = try service.generatePDF(NarrativeDocumentSpec(title: "CAUCO AI", format: "pdf", sections: sections, tables: [], suggestedFilename: "stage428-acceptance.pdf"))
        let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: artifact.localPath)))
        #expect(pdf.pageCount > 0)
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        #expect(text.contains("CAUCO AI")); #expect(text.contains("Introducción")); #expect(text.contains("Arquitectura")); #expect(text.contains("Presupuesto")); #expect(text.contains("1250 EUR")); #expect(artifact.status == "verified")
    }

    @Test func stage428ProductionPDFWriterPaginatesLongUnicodeContent() throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation); defer { DocumentGenerationService.removeArtifacts(for: conversation) }
        let sections = [GeneratedSection(heading: "Arquitectura", paragraphs: [String(repeating: "Unicode ääni español documento ", count: 300)], bullets: [])]
        let artifact = try service.generatePDF(NarrativeDocumentSpec(title: "CAUCO AI", format: "pdf", sections: sections, tables: [], suggestedFilename: "stage428-long.pdf"))
        let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: artifact.localPath)))
        #expect(pdf.pageCount > 1); #expect((0..<pdf.pageCount).allSatisfy { pdf.page(at: $0)?.string != nil })
    }

    @Test func stage4286ProfessionalPDFFixturesContainExpectedContentAndPagination() throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation)
        let business = try service.generatePDF(NarrativeDocumentSpec(title: "Business Report", format: "pdf", sections: [GeneratedSection(heading: "Summary", paragraphs: ["A concise business overview."], bullets: ["First priority", "Second priority"])], tables: [], suggestedFilename: "stage4286-business.pdf"))
        let financial = try service.generatePDF(NarrativeDocumentSpec(title: "Financial Report", format: "pdf", sections: [GeneratedSection(heading: "Revenue", paragraphs: ["Quarterly results"], bullets: [])], tables: [GeneratedTable(columns: ["Quarter", "Revenue", "Cost"], rows: [["Q1", "1250 EUR", "600 EUR"], ["Q2", "1400 EUR", "650 EUR"]])], suggestedFilename: "stage4286-financial.pdf"))
        let unicode = try service.generatePDF(NarrativeDocumentSpec(title: "Unicode Report", format: "pdf", sections: [GeneratedSection(heading: "Multilingual", paragraphs: [String(repeating: "Helsinki ääni — Tämä asiakirja toimii ilman verkkoyhteyttä. ", count: 160)], bullets: [])], tables: [], suggestedFilename: "stage4286-unicode.pdf"))
        for artifact in [business, financial, unicode] { let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: artifact.localPath))); #expect(pdf.pageCount > 0); #expect((0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined().isEmpty == false); print("STAGE42.8.6 PDF fixture: \(artifact.localPath)") }
        let unicodePDF = try #require(PDFDocument(url: URL(fileURLWithPath: unicode.localPath))); #expect(unicodePDF.pageCount > 1)
    }

    @Test func conversationalPDFToolPassesNarrativeAndTablesToProfessionalRenderer() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        _ = try await tool.call(arguments: DocumentGenerationArguments(format: "pdf", filename: "conversational-financial.pdf", title: "Financial Report", sections: [DocumentGenerationSection(heading: "Summary", paragraphs: ["Quarterly performance"], bullets: ["Revenue increased"])], columns: [], rows: [], jsonText: "", artifactPaths: [], tables: [DocumentGenerationTable(columns: ["Quarter", "Revenue"], rows: [["Q1", "1250 EUR"], ["Q2", "1400 EUR"]])]))
        let artifact = try #require(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).first(where: { $0.displayFilename == "conversational-financial.pdf" }))
        let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: artifact.localPath)))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        #expect(text.contains("Financial Report")); #expect(text.contains("Summary")); #expect(text.contains("Quarterly performance")); #expect(text.contains("Revenue increased")); #expect(text.contains("Quarter")); #expect(text.contains("1250 EUR")); #expect(text.contains("Q2"))
    }

    @Test func conversationalPDFComposesSubtitleAndSectionTableInOrder() async throws {
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let tool = DocumentGenerationTool(conversationID: conversation, onArtifact: nil)
        _ = try await tool.call(arguments: DocumentGenerationArguments(format: "pdf", filename: "composition.pdf", title: "Annual Report", subtitle: "FY 2026", sections: [
            DocumentGenerationSection(heading: "Executive Summary", paragraphs: ["Overview"], bullets: []),
            DocumentGenerationSection(heading: "Financial Results", paragraphs: ["Results below"], bullets: [], tables: [DocumentGenerationTable(columns: ["Metric", "Value"], rows: [["Revenue", "1250 EUR"], ["Cost", "600 EUR"], ["Profit", "650 EUR"], ["Margin", "52%"], ["Forecast", "1400 EUR"], ["Status", "On track"]])]),
            DocumentGenerationSection(heading: "Strategic Objectives", paragraphs: [], bullets: ["Focus", "Grow", "Improve", "Deliver"]),
            DocumentGenerationSection(heading: "Conclusion", paragraphs: ["A strong year."], bullets: [])
        ], columns: [], rows: [], jsonText: "", artifactPaths: []))
        let artifact = try #require(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).first)
        let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: artifact.localPath)))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        #expect(text.contains("FY 2026")); #expect(text.contains("Financial Results")); #expect(text.contains("Strategic Objectives")); #expect(text.contains("Revenue")); #expect(text.contains("On track")); #expect(text.range(of: "Financial Results")!.lowerBound < text.range(of: "Revenue")!.lowerBound); #expect(text.range(of: "Revenue")!.lowerBound < text.range(of: "Strategic Objectives")!.lowerBound)
        print("STAGE42.8.6.2 PDF fixture: \(artifact.localPath)")
    }

    @Test func professionalPDFMultipageTableRepeatsHeaders() throws {
        let conversation = UUID(); let service = try DocumentGenerationService(conversationID: conversation)
        let rows = (1...80).map { ["Item \($0)", "\($0 * 1250) EUR"] }
        let artifact = try service.generatePDF(NarrativeDocumentSpec(title: "Multipage Financial Table", format: "pdf", sections: [GeneratedSection(heading: "Results", paragraphs: [], bullets: [], tables: [GeneratedTable(columns: ["Item", "Amount"], rows: rows)])], tables: [], suggestedFilename: "stage4286-multipage-table.pdf"))
        let pdf = try #require(PDFDocument(url: URL(fileURLWithPath: artifact.localPath)))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        #expect(pdf.pageCount > 1); #expect(text.contains("Item 80")); #expect(text.components(separatedBy: "Item").count > 2)
        print("STAGE42.8.6.3 PDF fixture: \(artifact.localPath)")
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

    @Test @MainActor func delegatedTabularMetadataAndCancellationAreSafe() async throws {
        #expect(throws: Never.self) { try DelegatedTabularGenerationTool.validateMetadata(filename: "table.csv", format: "csv", requirements: "columns A; rows 1") }
        #expect(throws: DocumentGenerationError.self) { try DelegatedTabularGenerationTool.validateMetadata(filename: "table.json", format: "csv", requirements: "columns A; rows 1") }
        #expect(throws: DocumentGenerationError.self) { try DelegatedTabularGenerationTool.validateMetadata(filename: "../table.csv", format: "csv", requirements: "columns A; rows 1") }
        #expect(throws: DocumentGenerationError.self) { try DelegatedTabularGenerationTool.validateMetadata(filename: "table.csv", format: "csv", requirements: "   ") }
        let conversation = UUID(); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation) } }
        let task = Task { @MainActor in
            try Task.checkCancellation()
            let tool = DelegatedTabularGenerationTool(conversationID: conversation, onArtifact: nil)
            return try await tool.call(arguments: DelegatedTabularArguments(filename: "cancelled.csv", format: .csv, contentRequirements: "columns A; row 1"))
        }
        task.cancel(); var cancelled = false
        do { _ = try await task.value } catch is CancellationError { cancelled = true } catch { }
        #expect(cancelled)
        #expect(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).isEmpty)
    }

    @Test @MainActor func delegatedRegistryPreventsDuplicateAndPreservesConversationOwnership() async throws {
        let conversation = UUID(); let other = UUID(); let service = try DocumentGenerationService(conversationID: conversation); defer { DocumentGenerationService.removeArtifacts(for: conversation); Task { await GeneratedArtifactRegistry.shared.clear(conversation); await GeneratedArtifactRegistry.shared.clear(other) } }
        let artifact = try service.generateTable(TabularDocumentSpec(format: "csv", columns: ["A"], rows: [["1"]], suggestedFilename: "owned.csv"))
        #expect(await GeneratedArtifactRegistry.shared.addIfAbsent(artifact, conversationID: conversation))
        #expect(!(await GeneratedArtifactRegistry.shared.addIfAbsent(artifact, conversationID: conversation)))
        #expect(!(await GeneratedArtifactRegistry.shared.artifacts(for: other).contains(where: { $0.displayFilename == "owned.csv" })))
        #expect(await GeneratedArtifactRegistry.shared.artifacts(for: conversation).count == 1)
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
