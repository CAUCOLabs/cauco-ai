import Testing
import Foundation
import FoundationModels
@testable import CAUCO_AI

private let phase3Prompt = "Quiero crear un script en Python que se conecte a la API pública de Binance Futures y replique en tiempo real el libro de órdenes de BTCUSDT. Solo necesito que generes el código del programa; lo ejecutaré yo posteriormente."

@MainActor
struct Phase3BehaviorExperiment {
    private struct Result: Codable { let configuration: String; let instructions: String; let prompts: [String]; let options: String; let responses: [String]; let transcript: String; let toolCalls: [String]; let toolOutputs: [String]; let artifacts: [GeneratedArtifact]; let durationMS: Double; let error: String?; let captureStatus: String }
    private func milliseconds(_ d: Duration) -> Double { let c = d.components; return Double(c.seconds) * 1_000 + Double(c.attoseconds) / 1_000_000_000_000_000 }
    private func run(_ label: String, instructions: String, tools: [any Tool], prompts: [String], id: UUID?) async -> Result {
        let session = LanguageModelSession(model: .default, tools: tools, instructions: instructions); var responses: [String] = []; var errorText: String?; let started = ContinuousClock.now
        for prompt in prompts { do { responses.append(try await session.respond(to: prompt, options: GenerationOptions(maximumResponseTokens: nil)).content) } catch { responses.append(""); errorText = String(describing: error) } }
        let calls = session.transcript.compactMap { entry -> [(String, String)]? in guard case .toolCalls(let group) = entry else { return nil }; return group.map { ($0.toolName, $0.arguments.jsonString) } }.flatMap { $0 }
        let outputs = session.transcript.compactMap { entry -> String? in if case .toolOutput = entry { return String(describing: entry) }; return nil }
        return Result(configuration: label, instructions: instructions, prompts: prompts, options: "maximumResponseTokens=nil", responses: responses, transcript: String(describing: Array(session.transcript)), toolCalls: calls.map { "name=\($0.0) arguments=\($0.1)" }, toolOutputs: outputs, artifacts: id.map { GeneratedArtifactRegistry.shared.artifacts(for: $0) } ?? [], durationMS: milliseconds(started.duration(to: .now)), error: errorText, captureStatus: responses.allSatisfy { !$0.isEmpty } ? "complete" : "transcript-or-error-review-required")
    }
    @Test(.timeLimit(.minutes(10)))
    func phase3ControlledAssistantBehaviorExperiment() async throws {
        let capture = LanguageModelSession(model: .default, instructions: "You are a capture probe.")
        let probe = try await capture.respond(to: "Responde únicamente con el texto CAUCO_CAPTURE_OK.", options: GenerationOptions(maximumResponseTokens: nil)).content
        guard probe.contains("CAUCO_CAPTURE_OK") else { Issue.record("Non-streaming capture probe failed: \(probe)"); return }
        let base = "You are a helpful general assistant. Respond directly and generate code when requested."
        let cauco = "You are CAUCO AI, a helpful local AI assistant powered by Apple Foundation Models. Respond directly in the user's language. For Python and TypeScript, implement every requested requirement with executable source code; do not return a plan or placeholder."
        var results = [Result(configuration: "CAPTURE_PROBE", instructions: "You are a capture probe.", prompts: ["Responde únicamente con el texto CAUCO_CAPTURE_OK."], options: "maximumResponseTokens=nil", responses: [probe], transcript: String(describing: Array(capture.transcript)), toolCalls: [], toolOutputs: [], artifacts: [], durationMS: 0, error: nil, captureStatus: "complete")]
        results.append(await run("A_BASE", instructions: base, tools: [], prompts: [phase3Prompt], id: nil)); results.append(await run("B_CAUCO_INSTRUCTIONS", instructions: cauco, tools: [], prompts: [phase3Prompt], id: nil))
        let id = UUID(); defer { DocumentGenerationService.removeArtifacts(for: id); GeneratedArtifactRegistry.shared.clear(id) }; let tools = NativeToolRegistry.tools(conversationID: id, onCalculatorExecution: nil, onArtifact: nil)
        results.append(await run("C_FULL_CAUCO", instructions: cauco, tools: tools, prompts: [phase3Prompt], id: id)); results.append(await run("D_CONTROLLED_HISTORY", instructions: cauco, tools: tools, prompts: ["No generes todavía el programa. Quiero un script que se conecte a Binance y replique el libro de órdenes.", phase3Prompt], id: id))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-Phase3.2.1-\(UUID().uuidString).json"); let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try encoder.encode(results).write(to: url); print("PHASE3_CAPTURE_JSON \(url.path)")
    }
}
