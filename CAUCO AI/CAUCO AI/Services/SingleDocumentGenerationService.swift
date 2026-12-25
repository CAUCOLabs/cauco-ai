import Foundation
import FoundationModels

enum SingleDocumentFormat: String, Codable, Sendable {
    case csv
    case tsv
}

struct SingleDocumentRequest: Sendable, Equatable {
    let conversationID: UUID
    let turnID: UUID
    let originalInput: String
    let format: SingleDocumentFormat
    let filename: String
}

enum SingleDocumentGenerationError: Error, LocalizedError, Equatable {
    case modelUnavailable
    case emptyInput
    case unsafeFilename
    case filenameExtensionMismatch
    case duplicateExecution
    case invalidGeneratedTable(String)
    case cancelled
    case generationFailed
    case writerFailed
    case cleanupFailed

    var errorDescription: String? {
        switch self {
        case .modelUnavailable: "The local model is unavailable."
        case .emptyInput: "Document requirements cannot be empty."
        case .unsafeFilename: "The document filename is unsafe."
        case .filenameExtensionMismatch: "The filename extension does not match the selected format."
        case .duplicateExecution: "This document request has already been executed."
        case .invalidGeneratedTable(let reason): "The generated table is invalid: \(reason)."
        case .cancelled: "Document generation was cancelled."
        case .generationFailed: "The document content could not be generated."
        case .writerFailed: "The document could not be written."
        case .cleanupFailed: "The failed document could not be cleaned up safely."
        }
    }
}

private actor SingleDocumentExecutionCoordinator {
    static let shared = SingleDocumentExecutionCoordinator()
    private var active: Set<String> = []
    private var committedTurns: Set<String> = []

    func reserve(turnKey: String, destinationKey: String) -> Bool {
        guard !committedTurns.contains(turnKey), !active.contains(turnKey), !active.contains(destinationKey) else { return false }
        active.insert(turnKey)
        active.insert(destinationKey)
        return true
    }

    func release(turnKey: String, destinationKey: String) {
        active.remove(turnKey)
        active.remove(destinationKey)
    }

    func commit(turnKey: String) { committedTurns.insert(turnKey) }
}

struct SingleDocumentGenerationService: Sendable {
    typealias ContentGenerator = @Sendable (String) async throws -> DelegatedTabularContent
    typealias Registration = @Sendable (GeneratedArtifact, UUID) async throws -> Bool
    typealias BeforeRegistration = @Sendable (GeneratedArtifact) async throws -> Void

    private let contentGenerator: ContentGenerator
    private let modelAvailable: @Sendable () -> Bool
    private let registration: Registration
    private let beforeRegistration: BeforeRegistration

    init(contentGenerator: ContentGenerator? = nil, modelAvailable: @escaping @Sendable () -> Bool = { SystemLanguageModel.default.isAvailable }, registration: Registration? = nil, beforeRegistration: @escaping BeforeRegistration = { _ in }) {
        self.contentGenerator = contentGenerator ?? Self.liveContentGenerator
        self.modelAvailable = modelAvailable
        self.registration = registration ?? { artifact, conversationID in
            try await GeneratedArtifactRegistry.shared.addIfAbsentUnlessCancelled(artifact, conversationID: conversationID)
        }
        self.beforeRegistration = beforeRegistration
    }

    static func validate(_ request: SingleDocumentRequest) throws {
        guard !request.originalInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SingleDocumentGenerationError.emptyInput
        }
        guard !request.filename.isEmpty,
              !request.filename.contains(".."),
              !request.filename.contains("/"),
              !request.filename.contains("\\") else {
            throw SingleDocumentGenerationError.unsafeFilename
        }
        guard request.filename.lowercased().hasSuffix(".\(request.format.rawValue)") else {
            throw SingleDocumentGenerationError.filenameExtensionMismatch
        }
    }

    func generate(_ request: SingleDocumentRequest) async throws -> GeneratedArtifact {
        try Self.validate(request)
        try Task.checkCancellation()

        let turnKey = "turn|\(request.conversationID.uuidString)|\(request.turnID.uuidString)"
        let destinationKey = "destination|\(request.conversationID.uuidString)|\(request.filename.lowercased())"
        guard await SingleDocumentExecutionCoordinator.shared.reserve(turnKey: turnKey, destinationKey: destinationKey) else {
            throw SingleDocumentGenerationError.duplicateExecution
        }
        var createdArtifact: GeneratedArtifact?
        do {
            try Task.checkCancellation()
            let existing = await GeneratedArtifactRegistry.shared.artifacts(for: request.conversationID)
            guard !existing.contains(where: { $0.displayFilename.caseInsensitiveCompare(request.filename) == .orderedSame }) else {
                throw SingleDocumentGenerationError.duplicateExecution
            }
            guard modelAvailable() else { throw SingleDocumentGenerationError.modelUnavailable }

            let content: DelegatedTabularContent
            do {
                content = try await contentGenerator(request.originalInput)
            } catch is CancellationError {
                throw SingleDocumentGenerationError.cancelled
            } catch let error as SingleDocumentGenerationError {
                throw error
            } catch {
                throw SingleDocumentGenerationError.generationFailed
            }
            try Task.checkCancellation()
            guard !content.columns.isEmpty,
                  content.columns.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  content.rows.allSatisfy({ $0.values.count == content.columns.count }) else {
                throw SingleDocumentGenerationError.invalidGeneratedTable("table shape")
            }
            let writer = try DocumentGenerationService(conversationID: request.conversationID)
            let artifact: GeneratedArtifact
            do {
                artifact = try writer.generateTable(TabularDocumentSpec(format: request.format.rawValue, columns: content.columns, rows: content.rows.map(\.values), suggestedFilename: request.filename))
            } catch {
                throw SingleDocumentGenerationError.writerFailed
            }
            createdArtifact = artifact
            try await beforeRegistration(artifact)
            try Task.checkCancellation()
            guard try await registration(artifact, request.conversationID) else {
                throw SingleDocumentGenerationError.duplicateExecution
            }
            createdArtifact = nil
            await SingleDocumentExecutionCoordinator.shared.commit(turnKey: turnKey)
            await SingleDocumentExecutionCoordinator.shared.release(turnKey: turnKey, destinationKey: destinationKey)
            return artifact
        } catch is CancellationError {
            do { try Self.cleanup(createdArtifact) } catch { await SingleDocumentExecutionCoordinator.shared.release(turnKey: turnKey, destinationKey: destinationKey); throw error }
            await SingleDocumentExecutionCoordinator.shared.release(turnKey: turnKey, destinationKey: destinationKey)
            throw SingleDocumentGenerationError.cancelled
        } catch let error as SingleDocumentGenerationError {
            do { try Self.cleanup(createdArtifact) } catch { await SingleDocumentExecutionCoordinator.shared.release(turnKey: turnKey, destinationKey: destinationKey); throw error }
            await SingleDocumentExecutionCoordinator.shared.release(turnKey: turnKey, destinationKey: destinationKey)
            throw error
        } catch {
            do { try Self.cleanup(createdArtifact) } catch { await SingleDocumentExecutionCoordinator.shared.release(turnKey: turnKey, destinationKey: destinationKey); throw error }
            await SingleDocumentExecutionCoordinator.shared.release(turnKey: turnKey, destinationKey: destinationKey)
            throw error
        }
    }

    private static func cleanup(_ artifact: GeneratedArtifact?) throws {
        guard let artifact else { return }
        do { try FileManager.default.removeItem(atPath: artifact.localPath) }
        catch { throw SingleDocumentGenerationError.cleanupFailed }
    }

    private static let liveContentGenerator: ContentGenerator = { input in
        let child = LanguageModelSession(model: .default, instructions: "Generate only one table's content. Return column names and string cell rows. Do not generate filenames, formats, files, tools, or explanations.")
        let response = try await child.respond(to: input, schema: DelegatedTabularContent.generationSchema)
        return try DelegatedTabularContent(response.content)
    }
}
