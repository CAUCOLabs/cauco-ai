import Foundation
import FoundationModels

enum FoundationModelSessionManagerError: Error, LocalizedError, Equatable {
    case sessionAlreadyExists(UUID)
    case sessionNotFound(UUID)
    case sessionBusy(UUID)
    case transcriptEncodingFailed(String)
    case transcriptDecodingFailed(String)
    case promptExceedsContextLimit(Int, Int)

    var errorDescription: String? {
        switch self {
        case .sessionAlreadyExists(let id): "A session already exists for \(id.uuidString)."
        case .sessionNotFound(let id): "No session exists for \(id.uuidString)."
        case .sessionBusy(let id): "The session for \(id.uuidString) is already generating."
        case .transcriptEncodingFailed(let detail): "Transcript encoding failed: \(detail)"
        case .transcriptDecodingFailed(let detail): "Transcript decoding failed: \(detail)"
        case .promptExceedsContextLimit(let tokens, let limit): "This prompt needs \(tokens) tokens, but only \(limit) are available."
        }
    }
}

@MainActor
final class FoundationModelSessionManager {
    private static let systemInstructions = """
    You are CAUCO AI, a helpful local AI assistant powered by Apple Foundation Models.

    Follow these guidelines:
    - Respond directly to the user's request.
    - Respond in the language used by the user unless asked otherwise.
    - Avoid unnecessary introductions and self-identification.
    - Distinguish clearly between the user and the assistant.
    - Use information from the current conversation when relevant.
    - Be accurate and acknowledge uncertainty.
    - Use standard Markdown for structured responses.
    - Use separate fenced code blocks with language identifiers.
    - Preserve code indentation and line breaks.
    - Never wrap an entire response in a Markdown code block unless explicitly requested.
    """

    private let model: SystemLanguageModel
    private let settings: AppSettings
    private var sessions: [UUID: LanguageModelSession] = [:]
    private var activeGenerations: Set<UUID> = []
    private var reducedSessions: Set<UUID> = []
    private var toolActivityHandler: (@MainActor (ToolExecution) -> Void)?
    private var artifactHandler: (@MainActor (GeneratedArtifact) -> Void)?

    init(model: SystemLanguageModel = .default, settings: AppSettings = AppSettings()) { self.model = model; self.settings = settings }

    var retainedSessionCount: Int { sessions.count }
    var isModelAvailable: Bool { model.isAvailable }
    var contextSize: Int { model.contextSize }
    func wasContextReduced(for conversationID: UUID) -> Bool { reducedSessions.contains(conversationID) }
    func hasSession(for conversationID: UUID) -> Bool { sessions[conversationID] != nil }
    func registeredToolNames(for conversationID: UUID) throws -> [String] {
        _ = try requireSession(for: conversationID)
        return registeredTools(for: conversationID).map(\.name)
    }
    func setToolActivityHandler(_ handler: @escaping @MainActor (ToolExecution) -> Void) { toolActivityHandler = handler }
    func setArtifactHandler(_ handler: @escaping @MainActor (GeneratedArtifact) -> Void) { artifactHandler = handler }
    private func registeredTools(for conversationID: UUID) -> [any Tool] {
        NativeToolRegistry.tools(conversationID: conversationID, onCalculatorExecution: { [weak self] expression, result in
            Task { @MainActor in self?.toolActivityHandler?(ToolExecution(tool: "calculator", expression: expression, result: result)) }
        }, onArtifact: { [weak self] artifact in Task { @MainActor in self?.artifactHandler?(artifact) } })
    }

    func createSession(for conversationID: UUID) throws {
        guard sessions[conversationID] == nil else {
            throw FoundationModelSessionManagerError.sessionAlreadyExists(conversationID)
        }
        let instructions = [Self.systemInstructions, settings.languageInstruction, settings.customInstructions].filter { !$0.isEmpty }.joined(separator: "\n\n")
        sessions[conversationID] = LanguageModelSession(model: model, tools: registeredTools(for: conversationID), instructions: instructions)
    }

    func restoreSession(for conversationID: UUID, transcriptData: Data) throws {
        guard sessions[conversationID] == nil else {
            throw FoundationModelSessionManagerError.sessionAlreadyExists(conversationID)
        }
        let transcript: Transcript
        do {
            transcript = try JSONDecoder().decode(Transcript.self, from: transcriptData)
        } catch {
            throw FoundationModelSessionManagerError.transcriptDecodingFailed(String(describing: error))
        }
        sessions[conversationID] = LanguageModelSession(model: model, tools: registeredTools(for: conversationID), transcript: transcript)
    }

    func exportTranscript(for conversationID: UUID) throws -> Data {
        guard activeGenerations.contains(conversationID) == false else {
            throw FoundationModelSessionManagerError.sessionBusy(conversationID)
        }
        let session = try requireSession(for: conversationID)
        do {
            return try JSONEncoder().encode(session.transcript)
        } catch {
            throw FoundationModelSessionManagerError.transcriptEncodingFailed(String(describing: error))
        }
    }

    func releaseSession(for conversationID: UUID) throws {
        guard activeGenerations.contains(conversationID) == false else {
            throw FoundationModelSessionManagerError.sessionBusy(conversationID)
        }
        guard sessions.removeValue(forKey: conversationID) != nil else {
            throw FoundationModelSessionManagerError.sessionNotFound(conversationID)
        }
    }

    func streamResponse(for conversationID: UUID, prompt: String, onPartial: @escaping (String) -> Void) async throws {
        let session = try requireSession(for: conversationID)
        try await reduceContextIfNeeded(for: conversationID, prompt: prompt, reservedGenerationTokens: 512)
        guard activeGenerations.insert(conversationID).inserted else {
            throw FoundationModelSessionManagerError.sessionBusy(conversationID)
        }
        defer { activeGenerations.remove(conversationID) }
        let options = GenerationOptions(temperature: settings.temperature, maximumResponseTokens: nil)
        for try await partial in session.streamResponse(to: prompt, options: options) { onPartial(partial.content) }
    }

    func contextUsage(for conversationID: UUID) async throws -> (used: Int, limit: Int) {
        let session = try requireSession(for: conversationID)
        return (try await model.tokenCount(for: session.transcript.history), contextSize)
    }

    /// Uses Foundation Models' tokenizer and the current transcript, including
    /// system instructions and prior tool turns, to validate the next prompt.
    func promptFitsContext(for conversationID: UUID, prompt: String, reservedGenerationTokens: Int = 512) async throws -> Bool {
        let session = try requireSession(for: conversationID)
        let promptTokens = try await model.tokenCount(for: Prompt(prompt))
        let historyTokens = try await model.tokenCount(for: session.transcript.history)
        return promptTokens + historyTokens + reservedGenerationTokens <= contextSize
    }

    private func reduceContextIfNeeded(for conversationID: UUID, prompt: String, reservedGenerationTokens: Int) async throws {
        let session = try requireSession(for: conversationID)
        let promptTokens = try await model.tokenCount(for: Prompt(prompt))
        let available = contextSize - reservedGenerationTokens - promptTokens
        guard available > 0 else { throw FoundationModelSessionManagerError.promptExceedsContextLimit(promptTokens, contextSize - reservedGenerationTokens) }
        let entries = Array(session.transcript)
        guard try await model.tokenCount(for: entries) > available else { return }
        guard entries.count > 1 else { throw FoundationModelSessionManagerError.promptExceedsContextLimit(promptTokens, available) }

        // Keep the first entry (system instructions) and newest complete turns.
        // A turn may contain prompt, tool-call, tool-output, and response entries;
        // never retain only part of that group.
        var turns: [[Transcript.Entry]] = []
        var currentTurn: [Transcript.Entry] = []
        for entry in entries.dropFirst() {
            if case .prompt = entry, !currentTurn.isEmpty {
                turns.append(currentTurn)
                currentTurn = []
            }
            currentTurn.append(entry)
        }
        if !currentTurn.isEmpty { turns.append(currentTurn) }

        var kept: [[Transcript.Entry]] = []
        for turn in turns.reversed() {
            let candidate = [entries[0]] + turn + kept.flatMap { $0 }
            if try await model.tokenCount(for: candidate) > available { break }
            kept.insert(turn, at: 0)
        }
        let reduced = [entries[0]] + kept.flatMap { $0 }
        guard try await model.tokenCount(for: reduced) <= available else {
            throw FoundationModelSessionManagerError.promptExceedsContextLimit(promptTokens, available)
        }
        session.transcript = Transcript(entries: reduced)
        reducedSessions.insert(conversationID)
    }

    private func requireSession(for conversationID: UUID) throws -> LanguageModelSession {
        guard let session = sessions[conversationID] else {
            throw FoundationModelSessionManagerError.sessionNotFound(conversationID)
        }
        return session
    }
}
