import Foundation
import os

struct RecoveredArtifactContent: Equatable, Sendable {
    let artifactID: UUID
    let displayFilename: String
    let format: String
    let byteCount: Int
    let content: String
}

enum GeneratedArtifactContentRecoveryError: Error, LocalizedError, Equatable {
    case artifactNotFound(UUID)
    case unsupportedFormat(String)
    case artifactDeleted
    case fileNotFound
    case fileOutsideAuthorizedDirectory
    case notRegularFile
    case sizeLimitExceeded(actual: Int, limit: Int)
    case invalidUTF8
    case readFailed

    var errorDescription: String? {
        switch self {
        case .artifactNotFound(let id): "Artifact not found: \(id.uuidString)"
        case .unsupportedFormat(let format): "Unsupported textual artifact format: \(format)"
        case .artifactDeleted: "Artifact is marked as deleted."
        case .fileNotFound: "Artifact file does not exist."
        case .fileOutsideAuthorizedDirectory: "Artifact file is outside the authorized directory."
        case .notRegularFile: "Artifact path is not a regular file."
        case .sizeLimitExceeded(let actual, let limit): "Artifact is \(actual) bytes; limit is \(limit) bytes."
        case .invalidUTF8: "Artifact is not valid UTF-8."
        case .readFailed: "Artifact file could not be read."
        }
    }
}

@MainActor
final class GeneratedArtifactContentRecovery {
    static let defaultMaxBytes = 10_000_000
    static let supportedFormats: Set<String> = ["txt", "text", "md", "markdown", "html", "json", "xml", "py", "python", "ts", "typescript"]
    static func supports(format: String) -> Bool { supportedFormats.contains(format.lowercased()) }
    private let maxBytes: Int
    private let logger = Logger(subsystem: "com.cauco.ai", category: "ArtifactContentRecovery")

    init(maxBytes: Int = 10_000_000) {
        self.maxBytes = max(0, maxBytes)
    }

    func recover(conversationID: UUID, artifactID: UUID) throws -> RecoveredArtifactContent {
        let artifact = awaitRegistry(conversationID).first { $0.id == artifactID }
        guard let artifact else { return try reject(.artifactNotFound(artifactID), conversationID: conversationID, artifactID: artifactID) }
        let format = artifact.format.lowercased()
        guard Self.supports(format: format) else { return try reject(.unsupportedFormat(format), conversationID: conversationID, artifactID: artifactID, format: format) }
        guard artifact.status.lowercased() != "deleted" else { return try reject(.artifactDeleted, conversationID: conversationID, artifactID: artifactID, format: format) }

        let root = try DocumentGenerationService(conversationID: conversationID).root.resolvingSymlinksInPath().standardizedFileURL
        let candidate = URL(fileURLWithPath: artifact.localPath).standardizedFileURL
        guard FileManager.default.fileExists(atPath: candidate.path) else { return try reject(.fileNotFound, conversationID: conversationID, artifactID: artifactID, format: format) }
        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.path == root.path || resolved.path.hasPrefix(root.path + "/") else { return try reject(.fileOutsideAuthorizedDirectory, conversationID: conversationID, artifactID: artifactID, format: format) }
        let values = try resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else { return try reject(.notRegularFile, conversationID: conversationID, artifactID: artifactID, format: format) }
        let size = values.fileSize ?? -1
        guard size >= 0 else { return try reject(.readFailed, conversationID: conversationID, artifactID: artifactID, format: format) }
        guard size <= maxBytes else { return try reject(.sizeLimitExceeded(actual: size, limit: maxBytes), conversationID: conversationID, artifactID: artifactID, format: format) }
        let data: Data
        do { data = try Data(contentsOf: resolved, options: [.mappedIfSafe]) } catch { return try reject(.readFailed, conversationID: conversationID, artifactID: artifactID, format: format) }
        guard data.count <= maxBytes else { return try reject(.sizeLimitExceeded(actual: data.count, limit: maxBytes), conversationID: conversationID, artifactID: artifactID, format: format) }
        guard let content = String(data: data, encoding: .utf8) else { return try reject(.invalidUTF8, conversationID: conversationID, artifactID: artifactID, format: format) }
        logger.info("recover conversation=\(conversationID.uuidString, privacy: .public) artifact=\(artifactID.uuidString, privacy: .public) format=\(format, privacy: .public) bytes=\(data.count, privacy: .public) result=success")
        return RecoveredArtifactContent(artifactID: artifact.id, displayFilename: artifact.displayFilename, format: format, byteCount: data.count, content: content)
    }

    private func awaitRegistry(_ conversationID: UUID) -> [GeneratedArtifact] { GeneratedArtifactRegistry.shared.artifacts(for: conversationID) }
    private func reject<T>(_ error: GeneratedArtifactContentRecoveryError, conversationID: UUID, artifactID: UUID, format: String = "unknown") throws -> T {
        logger.error("recover conversation=\(conversationID.uuidString, privacy: .public) artifact=\(artifactID.uuidString, privacy: .public) format=\(format, privacy: .public) bytes=0 result=rejected reason=\(error.localizedDescription, privacy: .public)")
        throw error
    }
}
