import Testing
import Foundation
import FoundationModels
import CryptoKit
@testable import CAUCO_AI

private struct Phase2C2Fixture {
    let name: String
    let bytes: Data
    let sha256: String
}

private struct Phase2C2Measurement {
    let configuration: String
    let fixture: String
    let run: Int
    let promptTokens: Int?
    let argumentBytes: Int
    let sourceBytes: Int
    let irrelevantFields: Bool
    let toolInvocations: Int
    let toolLatencyMS: Double
    let totalLatencyMS: Double
    let exact: Bool
}

@Generable private struct Phase2C2SourceArguments: Codable {
    var format: String
    var filename: String
    @Guide(description: "Complete raw source text, preserving every byte-relevant line break and character.")
    var sourceText: String
}

private struct Phase2C2SourceTool: Tool {
    let conversationID: UUID
    var name: String { "create_source_file_benchmark" }
    var description: String { "Create one raw source file. Use the requested format, filename, and complete sourceText. Do not add structured document fields or explanations." }

    func call(arguments: Phase2C2SourceArguments) async throws -> String {
        let service = try DocumentGenerationService(conversationID: conversationID)
        let artifact = try service.generateSource(title: "", sections: [GeneratedSection(heading: "", paragraphs: [arguments.sourceText], bullets: [])], format: arguments.format, filename: arguments.filename)
        await GeneratedArtifactRegistry.shared.add(artifact, conversationID: conversationID)
        return "Created \(artifact.displayFilename)"
    }
}

private struct Phase2C2UniversalTool: Tool {
    let conversationID: UUID
    var name: String { "create_document_benchmark" }
    var description: String { "Create the requested file. For raw HTML, use sourceText only and leave structured HTML fields empty. Preserve the requested filename and exact source." }

    func call(arguments: DocumentGenerationArguments) async throws -> String {
        let serviceTool = DocumentGenerationTool(conversationID: conversationID, onArtifact: nil)
        return try await serviceTool.call(arguments: arguments)
    }
}

@MainActor
struct Phase2C2SchemaBenchmark {
    private let expected: [(String, Int, String)] = [
        ("original.html", 294, "d7b352c9a3d2a1545e4391de1babbdeecd01ffa802a0c73714f1cc107403f6cc"),
        ("revised_v3.html", 489, "9e213941758298b82369cbc52140bea79feadd46d5b534d7e20c5095d03e3885")
    ]

    private func fixtures() throws -> [Phase2C2Fixture] {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Phase2C2")
        return try expected.map { name, count, hash in
            let data = try Data(contentsOf: directory.appendingPathComponent(name))
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            #expect(data.count == count)
            #expect(actual == hash)
            return Phase2C2Fixture(name: name, bytes: data, sha256: actual)
        }
    }

    private func tokenCount(_ prompt: String) async -> Int? {
        try? await SystemLanguageModel.default.tokenCount(for: Prompt(prompt))
    }

    private func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1_000_000_000_000_000
    }

    private func execute(configuration: String, fixture: Phase2C2Fixture, iteration: Int) async throws -> Phase2C2Measurement {
        let conversationID = UUID()
        defer { DocumentGenerationService.removeArtifacts(for: conversationID); GeneratedArtifactRegistry.shared.clear(conversationID) }
        let source = try #require(String(data: fixture.bytes, encoding: .utf8))
        let filename = "benchmark-\(configuration)-\(iteration)-\(fixture.name)"
        let instructions = "Create exactly one HTML file from the request. Call the designated document tool once, using the complete source exactly as supplied. Do not echo the source."
        let session: LanguageModelSession
        switch configuration {
        case "A": session = LanguageModelSession(model: .default, tools: [CalculatorTool(), DocumentGenerationTool(conversationID: conversationID, onArtifact: nil)], instructions: instructions)
        case "B": session = LanguageModelSession(model: .default, tools: [CalculatorTool(), Phase2C2UniversalTool(conversationID: conversationID)], instructions: instructions)
        default: session = LanguageModelSession(model: .default, tools: [CalculatorTool(), Phase2C2SourceTool(conversationID: conversationID)], instructions: instructions)
        }
        let prompt = "Create \(filename) as raw HTML by copying the source between BEGIN and END exactly, byte for byte. Call the designated tool exactly once. The universal schema requires title: set title to Raw HTML and subtitle to an empty string; set sections, columns, rows, artifactPaths, and tables to empty arrays; set jsonText and xmlText to empty strings; leave html and xml absent. Put the complete unchanged HTML only in sourceText. Do not echo or summarize it.\nBEGIN\n\(source)\nEND"
        let promptTokens = await tokenCount(prompt)
        let started = ContinuousClock.now
        var toolStarted: ContinuousClock.Instant?
        var toolFinished: ContinuousClock.Instant?
        for try await _ in session.streamResponse(to: prompt, options: GenerationOptions(maximumResponseTokens: nil)) {
            if toolStarted == nil, !GeneratedArtifactRegistry.shared.currentArtifacts(for: conversationID).isEmpty { toolStarted = started; toolFinished = .now }
        }
        if toolStarted == nil, !GeneratedArtifactRegistry.shared.artifacts(for: conversationID).isEmpty { toolStarted = started; toolFinished = .now }
        let calls = session.transcript.compactMap { entry -> [(String, Int)]? in
            guard case .toolCalls(let group) = entry else { return nil }
            return group.map { ($0.toolName, $0.arguments.jsonString.utf8.count) }
        }.flatMap { $0 }
        let artifact = GeneratedArtifactRegistry.shared.artifacts(for: conversationID).first
        let output = artifact.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0.localPath)) }
        let exact = output == fixture.bytes
        let irrelevant = calls.contains { $0.0 == "create_document" && $0.1 > fixture.bytes.count + 128 }
        let totalMS = milliseconds(started.duration(to: .now))
        let toolMS = toolStarted.flatMap { startedTool in toolFinished.map { finishedTool in milliseconds(startedTool.duration(to: finishedTool)) } } ?? totalMS
        return Phase2C2Measurement(configuration: configuration, fixture: fixture.name, run: iteration, promptTokens: promptTokens, argumentBytes: calls.map(\.1).reduce(0, +), sourceBytes: fixture.bytes.count, irrelevantFields: irrelevant, toolInvocations: calls.count, toolLatencyMS: toolMS, totalLatencyMS: totalMS, exact: exact)
    }

    @Test(.timeLimit(.minutes(20)))
    func phase2C2IsolatedRealInferenceSchemaBenchmark() async throws {
        let fixtures = try fixtures()
        var measurements: [Phase2C2Measurement] = []
        for iteration in 1...3 {
            let configurations = iteration.isMultiple(of: 2) ? ["C", "A"] : ["A", "C"]
            for configuration in configurations {
                for fixture in fixtures {
                    do {
                        measurements.append(try await execute(configuration: configuration, fixture: fixture, iteration: iteration))
                    } catch {
                        print("PHASE2C2_FAILURE", configuration, fixture.name, iteration, String(describing: error))
                    }
                }
            }
        }
        for measurement in measurements {
            let promptTokenText = measurement.promptTokens.map(String.init) ?? "unavailable"
            print("PHASE2C2", measurement.configuration, measurement.fixture, measurement.run, "promptTokens=\(promptTokenText)", "argumentBytes=\(measurement.argumentBytes)", "sourceBytes=\(measurement.sourceBytes)", "irrelevant=\(measurement.irrelevantFields)", "toolCalls=\(measurement.toolInvocations)", "toolMS=\(measurement.toolLatencyMS)", "totalMS=\(measurement.totalLatencyMS)", "exact=\(measurement.exact)")
            #expect(measurement.exact)
            #expect(measurement.toolInvocations == 1)
        }
    }
}
