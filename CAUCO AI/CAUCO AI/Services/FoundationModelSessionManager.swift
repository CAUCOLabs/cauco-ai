import Foundation
import FoundationModels

enum FoundationModelSessionManagerError: Error, LocalizedError, Equatable {
    case sessionAlreadyExists(UUID)
    case sessionNotFound(UUID)
    case sessionBusy(UUID)
    case transcriptEncodingFailed(String)
    case transcriptDecodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .sessionAlreadyExists(let id): "A session already exists for \(id.uuidString)."
        case .sessionNotFound(let id): "No session exists for \(id.uuidString)."
        case .sessionBusy(let id): "The session for \(id.uuidString) is already generating."
        case .transcriptEncodingFailed(let detail): "Transcript encoding failed: \(detail)"
        case .transcriptDecodingFailed(let detail): "Transcript decoding failed: \(detail)"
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
    private var sessions: [UUID: LanguageModelSession] = [:]
    private var activeGenerations: Set<UUID> = []

    init(model: SystemLanguageModel = .default) { self.model = model }

    var retainedSessionCount: Int { sessions.count }
    var isModelAvailable: Bool { model.isAvailable }
    func hasSession(for conversationID: UUID) -> Bool { sessions[conversationID] != nil }

    func createSession(for conversationID: UUID) throws {
        guard sessions[conversationID] == nil else {
            throw FoundationModelSessionManagerError.sessionAlreadyExists(conversationID)
        }
        sessions[conversationID] = LanguageModelSession(model: model, instructions: Self.systemInstructions)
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
        sessions[conversationID] = LanguageModelSession(model: model, transcript: transcript)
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
        guard activeGenerations.insert(conversationID).inserted else {
            throw FoundationModelSessionManagerError.sessionBusy(conversationID)
        }
        defer { activeGenerations.remove(conversationID) }
        for try await partial in session.streamResponse(to: prompt) { onPartial(partial.content) }
    }

    private func requireSession(for conversationID: UUID) throws -> LanguageModelSession {
        guard let session = sessions[conversationID] else {
            throw FoundationModelSessionManagerError.sessionNotFound(conversationID)
        }
        return session
    }
}
