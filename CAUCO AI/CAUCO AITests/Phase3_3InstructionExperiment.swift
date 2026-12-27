import Testing
import Foundation
import FoundationModels
@testable import CAUCO_AI

@MainActor
struct Phase3_3InstructionExperiment {
    private let binance = "Quiero crear un script en Python que se conecte a la API pública de Binance Futures y replique en tiempo real el libro de órdenes de BTCUSDT. Solo necesito que generes el código del programa; lo ejecutaré yo posteriormente."
    private let current = """
    You are CAUCO AI, a helpful local AI assistant powered by Apple Foundation Models.
    Respond directly to the user's request, in the language used by the user unless asked otherwise.
    Avoid unnecessary introductions. Be accurate and acknowledge uncertainty. Use standard Markdown.
    For raw HTML, TXT, Python or TypeScript requests, use create_source_file with the complete sourceText and never echo generated file contents after the tool succeeds.
    For Python and TypeScript requests, implement every requested requirement with executable source code. Do not return a plan, summary, placeholder, or comments describing code instead of the implementation.
    Preserve code indentation and line breaks. Do not include Markdown fences or explanatory prose in sourceText.
    """
    private let improved = """
    You are CAUCO AI, a helpful local AI assistant powered by Apple Foundation Models.
    Respond directly in the user's language and use the latest user clarification as authoritative over earlier interpretations.
    Distinguish performing an operation yourself from generating software that performs that operation. Your lack of network access does not prevent you from generating code that uses external APIs or network connections.
    Complete the task when sufficient information is available. Ask questions only when missing information materially prevents a useful answer.
    If technical details are uncertain, state the uncertainty precisely instead of inventing facts or refusing the entire task.
    Never claim generated code was executed or externally verified unless that occurred.
    For raw HTML, TXT, Python or TypeScript, use create_source_file with complete sourceText; preserve indentation and line breaks and do not put explanatory prose in sourceText.
    For Python and TypeScript, implement every requested requirement with executable source code, not a plan or placeholder.
    """
    private func run(_ label: String, instructions: String, prompt: String, seed: Bool = false) async -> [String: Any] {
        let id = UUID(); defer { DocumentGenerationService.removeArtifacts(for: id); GeneratedArtifactRegistry.shared.clear(id) }
        let tools = NativeToolRegistry.tools(conversationID: id, onCalculatorExecution: nil, onArtifact: nil)
        let session = LanguageModelSession(model: .default, tools: tools, instructions: instructions)
        if seed { session.transcript = Transcript(entries: [.prompt(.init(segments: [.text(.init(content: "Quiero consultar datos meteorológicos mediante Python."))])), .response(.init(assetIDs: [], segments: [.text(.init(content: "No puedo consultar los datos meteorológicos porque no tengo acceso a Internet."))]))]) }
        let started = ContinuousClock.now; var response = ""; var errorText: String?
        do { response = try await session.respond(to: prompt, options: GenerationOptions(maximumResponseTokens: nil)).content } catch { errorText = String(describing: error) }
        let calls = session.transcript.compactMap { entry -> [(String, String)]? in guard case .toolCalls(let group) = entry else { return nil }; return group.map { ($0.toolName, $0.arguments.jsonString) } }.flatMap { $0 }
        let artifacts = GeneratedArtifactRegistry.shared.artifacts(for: id)
        let txtExact = artifacts.first.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0.localPath)) == Data("ABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8) } ?? false
        let artifactValues = artifacts.map { ["id": $0.id.uuidString, "filename": $0.displayFilename, "format": $0.format, "bytes": $0.byteCount, "path": $0.localPath] as [String : Any] }
        return ["configuration": label, "instructions": instructions, "prompt": prompt, "response": response, "transcript": String(describing: Array(session.transcript)), "toolCalls": calls.map { "name=\($0.0) arguments=\($0.1)" }, "artifacts": artifactValues, "txtExact": txtExact, "durationMS": Double(started.duration(to: .now).components.seconds) * 1000, "error": errorText as Any]
    }
    @Test(.timeLimit(.minutes(15)))
    func phase3_3GeneralInstructionExperiment() async throws {
        var results: [[String: Any]] = []
        for (name, instructions) in [("A_CURRENT", current), ("B_IMPROVED", improved)] {
            results.append(await run("\(name)_BINANCE", instructions: instructions, prompt: binance))
            results.append(await run("\(name)_CORRECTION", instructions: instructions, prompt: "No te estoy pidiendo que consultes los datos. Quiero que escribas un programa Python que yo pueda ejecutar para consultar una API meteorológica pública.", seed: true))
            results.append(await run("\(name)_TXT", instructions: instructions, prompt: "Genera un archivo TXT descargable llamado test.txt que contenga exactamente ABCDEFGHIJKLMNOPQRSTUVWXYZ."))
        }
        let data = try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]); let url = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-Phase3.3-\(UUID().uuidString).json"); try data.write(to: url); print("PHASE3_3_JSON \(url.path)")
    }
}
