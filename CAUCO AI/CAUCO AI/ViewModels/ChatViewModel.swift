import Foundation
import Observation
import SwiftData
import FoundationModels
import AppKit
import os

@MainActor
@Observable
final class ChatViewModel {
#if DEBUG
    private static let logger = Logger(subsystem: "com.cauco.ai", category: "ChatTurn")
#endif
    struct ConversationSummary: Identifiable, Equatable {
        let id: UUID
        let title: String
        let modifiedAt: Date
    }

    var prompt = ""
    var messages: [ChatMessage] = []
    var isGenerating = false
    var errorMessage: String?
    var pendingAttachments: [ChatAttachment] = []
    var attachmentGroups: [AttachmentGroup] = []
    private(set) var selectedArtifactID: UUID?
    private(set) var toolActivityText: String?
    private(set) var contextUsageText: String?
    private(set) var documentAnalysisProgress: DocumentAnalysisCoordinator.Progress?
    private(set) var conversations: [ConversationSummary] = []
    private let repository: ConversationRepository
    private let sessionManager: FoundationModelSessionManager
    private let documentIndex: DocumentIndexService?
    private var generationTask: Task<Void, Never>?
    private var convertingLongPrompt = false
    private(set) var conversationID: UUID

    var selectedArtifact: GeneratedArtifact? {
        guard let selectedArtifactID else { return nil }
        return GeneratedArtifactRegistry.shared.artifacts(for: conversationID).first { $0.id == selectedArtifactID }
    }

    func selectArtifactForEditing(_ artifact: GeneratedArtifact) {
        guard GeneratedArtifactContentRecovery.supports(format: artifact.format),
              GeneratedArtifactRegistry.shared.artifacts(for: conversationID).contains(where: { $0.id == artifact.id }) else { return }
        selectedArtifactID = artifact.id
#if DEBUG
        Self.logger.debug("ARTIFACT_SELECTED conversation=\(self.conversationID.uuidString, privacy: .public) artifact=\(artifact.id.uuidString, privacy: .public) bytes=\(artifact.byteCount, privacy: .public) format=\(artifact.format, privacy: .public)")
#endif
    }

    func clearSelectedArtifact() {
        guard let id = selectedArtifactID else { return }
        selectedArtifactID = nil
#if DEBUG
        Self.logger.debug("ARTIFACT_SELECTION_CLEARED conversation=\(self.conversationID.uuidString, privacy: .public) artifact=\(id.uuidString, privacy: .public)")
#endif
    }

    init(modelContext: ModelContext,
         sessionManager: FoundationModelSessionManager) {
        repository = ConversationRepository(modelContext: modelContext)
        self.sessionManager = sessionManager
        documentIndex = try? DocumentIndexService()
        do {
            let stored = try repository.fetchConversations()
            let selectedID = UserDefaults.standard.string(forKey: Self.selectedConversationKey).flatMap(UUID.init)
            let conversation: Conversation
            if let selected = stored.first(where: { $0.id == selectedID }) ?? stored.first {
                conversation = selected
            } else {
                conversation = try repository.createConversation()
            }
            conversationID = conversation.id
            refreshConversationList()
            UserDefaults.standard.set(conversation.id.uuidString, forKey: Self.selectedConversationKey)
            messages = try repository.fetchMessages(conversationID: conversation.id).map {
                Self.message(from: $0)
            }
            GeneratedArtifactRegistry.shared.restoreHistorical(messages.flatMap(\.artifacts), conversationID: conversation.id)
            try sessionManager.ensureSession(for: conversation.id, transcriptData: try repository.fetchTranscript(conversationID: conversation.id))
        } catch {
            conversationID = UUID()
            errorMessage = error.localizedDescription
        }
        sessionManager.setToolActivityHandler { [weak self] _ in self?.toolActivityText = "Calculator activity" }
    }

    private static let selectedConversationKey = "CAUCO AI.selectedConversationID"

    func refreshConversationList() {
        do {
            conversations = try repository.fetchConversations().map {
                ConversationSummary(id: $0.id, title: $0.title, modifiedAt: $0.modifiedAt)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func newConversation() {
        guard !isGenerating else { return }
        do {
            try persistCurrentSession()
            let conversation = try repository.createConversation()
            try sessionManager.createSession(for: conversation.id)
            try sessionManager.releaseSession(for: conversationID)
            conversationID = conversation.id
            messages = []; prompt = ""; pendingAttachments = []; attachmentGroups = []; contextUsageText = nil; errorMessage = nil
            selectedArtifactID = nil
            UserDefaults.standard.set(conversation.id.uuidString, forKey: Self.selectedConversationKey)
            refreshConversationList()
        } catch { errorMessage = error.localizedDescription }
    }

    func selectConversation(_ id: UUID) {
        guard id != conversationID, !isGenerating else { return }
        do {
            try persistCurrentSession()
            let conversation = try requireConversation(id: id)
            try sessionManager.ensureSession(for: id, transcriptData: try repository.fetchTranscript(conversationID: id))
            try sessionManager.releaseSession(for: conversationID)
            conversationID = conversation.id
            messages = try repository.fetchMessages(conversationID: id).map {
                Self.message(from: $0)
            }
            GeneratedArtifactRegistry.shared.restoreHistorical(messages.flatMap(\.artifacts), conversationID: id)
            prompt = ""; pendingAttachments = []; attachmentGroups = []; contextUsageText = nil; errorMessage = nil
            selectedArtifactID = nil
            UserDefaults.standard.set(id.uuidString, forKey: Self.selectedConversationKey)
            refreshConversationList()
        } catch { errorMessage = error.localizedDescription }
    }

    func renameCurrentConversation(to title: String) {
        guard !isGenerating else { return }
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        do { try repository.renameConversation(id: conversationID, title: value); refreshConversationList() }
        catch { errorMessage = error.localizedDescription }
    }

    func deleteConversation(_ id: UUID) {
        guard !isGenerating else { return }
        do {
            try? documentIndex?.removeConversation(id)
            DocumentGenerationService.removeArtifacts(for: id)
            if id == conversationID {
                GeneratedArtifactRegistry.shared.clear(id)
                try persistAndReleaseCurrentSession()
                try repository.deleteConversation(id: id)
                let replacement = try repository.fetchConversations().first ?? repository.createConversation()
                try sessionManager.createSession(for: replacement.id)
                conversationID = replacement.id
                messages = try repository.fetchMessages(conversationID: replacement.id).map {
                    Self.message(from: $0)
                }
                UserDefaults.standard.set(replacement.id.uuidString, forKey: Self.selectedConversationKey)
            } else { try repository.deleteConversation(id: id) }
            refreshConversationList()
        } catch { errorMessage = error.localizedDescription }
    }

    private func requireConversation(id: UUID) throws -> Conversation {
        guard let value = try repository.fetchConversation(id: id) else {
            throw ConversationRepositoryError.conversationNotFound(id)
        }
        return value
    }

    private static func decodeAttachments(_ data: Data?) -> [ChatAttachment] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([ChatAttachment].self, from: data)) ?? []
    }

    private static func message(from stored: ConversationMessage) -> ChatMessage {
        struct Metadata: Codable {
            let attachments: [ChatAttachment]
            let toolExecutions: [ToolExecution]
            let artifacts: [GeneratedArtifact]
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                attachments = try container.decodeIfPresent([ChatAttachment].self, forKey: .attachments) ?? []
                toolExecutions = try container.decodeIfPresent([ToolExecution].self, forKey: .toolExecutions) ?? []
                artifacts = try container.decodeIfPresent([GeneratedArtifact].self, forKey: .artifacts) ?? []
            }
            enum CodingKeys: String, CodingKey { case attachments, toolExecutions, artifacts }
        }
        if let data = stored.attachmentData, let metadata = try? JSONDecoder().decode(Metadata.self, from: data) {
            return ChatMessage(id: stored.id, content: stored.content, isUser: stored.role == "user", attachments: metadata.attachments, toolExecutions: metadata.toolExecutions, artifacts: metadata.artifacts)
        }
        return ChatMessage(id: stored.id, content: stored.content, isUser: stored.role == "user", attachments: decodeAttachments(stored.attachmentData))
    }

    func addAttachments(from urls: [URL]) {
        guard !isGenerating else { return }
        Task { @MainActor in
            var extracted: [ChatAttachment] = []
            var failures: [String] = []
            for url in urls {
                var expanded: [URL] = []
                func expand(_ value: URL) { if let values = try? FileManager.default.contentsOfDirectory(at: value, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) { for child in values { expand(child) } } else { expanded.append(value) } }
                expand(url)
                let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let start = extracted.count
                var entries: [AttachmentGroupEntry] = []
                for leaf in expanded {
                do {
                    let ext = leaf.pathExtension.lowercased()
                    if ext == "zip" || ext == "docx" || ext == "xlsx" || ext == "pptx" {
                        let documents = try LocalArchiveService().extractDocuments(from: leaf)
                        extracted.append(contentsOf: documents)
                        entries.append(contentsOf: documents.map { AttachmentGroupEntry(path: $0.archivePath ?? $0.filename, status: .extracted, reason: nil, selected: true, attachmentID: $0.id) })
                    } else { let document = try AttachmentExtractionService().extract(url: leaf); extracted.append(document); entries.append(AttachmentGroupEntry(path: leaf.path, status: .extracted, reason: nil, selected: true, attachmentID: document.id)) }
                } catch { failures.append("\(leaf.lastPathComponent): \(error.localizedDescription)"); entries.append(AttachmentGroupEntry(path: leaf.path, status: .failed, reason: error.localizedDescription, selected: false, attachmentID: nil)) }
                }
                if isDirectory || url.pathExtension.lowercased() == "zip" { attachmentGroups.append(AttachmentGroup(sourceName: url.lastPathComponent, attachments: Array(extracted.dropFirst(start)), entries: entries)) }
            }
            pendingAttachments.append(contentsOf: extracted)
            for attachment in extracted { try? documentIndex?.index(attachment, conversationID: conversationID) }
            if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
        }
    }

    func convertLongPromptIfNeeded() {
        guard !convertingLongPrompt, prompt.utf8.count > 30_000, !isGenerating else { return }
        convertingLongPrompt = true
        let content = prompt
        let attachment = ChatAttachment(id: UUID(), filename: "pasted-text.txt", contentType: "public.plain-text", content: content)
        pendingAttachments.append(attachment)
        try? documentIndex?.index(attachment, conversationID: conversationID)
        prompt = ""
        convertingLongPrompt = false
    }

    func addClipboardImage(_ image: NSImage) {
        guard !isGenerating, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-clipboard-\(UUID().uuidString).png")
        do { try png.write(to: url); addAttachments(from: [url]) } catch { errorMessage = error.localizedDescription }
    }
    func removePendingAttachment(_ id: UUID) { pendingAttachments.removeAll { $0.id == id } }
    func removeAttachmentGroup(_ id: UUID) {
        guard let group = attachmentGroups.first(where: { $0.id == id }) else { return }
        let ids = Set(group.attachments.map(\.id)); pendingAttachments.removeAll { ids.contains($0.id) }; attachmentGroups.removeAll { $0.id == id }
    }
    func setGroupEntrySelected(_ entryID: UUID, groupID: UUID, selected: Bool) {
        guard let groupIndex = attachmentGroups.firstIndex(where: { $0.id == groupID }), let entryIndex = attachmentGroups[groupIndex].entries.firstIndex(where: { $0.id == entryID }) else { return }
        attachmentGroups[groupIndex].entries[entryIndex].selected = selected
        if let attachmentID = attachmentGroups[groupIndex].entries[entryIndex].attachmentID, !selected { pendingAttachments.removeAll { $0.id == attachmentID } }
    }

    private func persistAndReleaseCurrentSession() throws {
        try persistCurrentSession()
        try sessionManager.releaseSession(for: conversationID)
    }

    private func persistCurrentSession() throws {
        let transcript = try sessionManager.exportTranscript(for: conversationID)
        try repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                         transcriptData: transcript)
    }

    var isModelAvailable: Bool {
        sessionManager.isModelAvailable
    }

    func sendMessage() {
        let input = prompt.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        guard !input.isEmpty,
              !isGenerating,
              sessionManager.isModelAvailable else {
            return
        }

        prompt = ""
        errorMessage = nil
        isGenerating = true

        messages.append(
            ChatMessage(content: input, isUser: true, attachments: pendingAttachments)
        )
        let attachments = pendingAttachments
        pendingAttachments = []
        attachmentGroups = []

        if messages.filter(\.isUser).count == 1 {
            let title = String(input.prefix(48))
            do { try repository.renameConversation(id: conversationID, title: title) }
            catch { errorMessage = error.localizedDescription }
            refreshConversationList()
        }

        let responseID = UUID()
#if DEBUG
        Self.logger.debug("TURN_BEGIN conversation=\(self.conversationID.uuidString, privacy: .public) turn=\(responseID.uuidString, privacy: .public)")
#endif

        messages.append(
            ChatMessage(
                id: responseID,
                content: "",
                isUser: false
            )
        )

        toolActivityText = nil
        sessionManager.setToolActivityHandler { [weak self] activity in
            guard let self, let index = self.messages.firstIndex(where: { $0.id == responseID }) else { return }
            self.messages[index].toolExecutions.append(activity)
            self.toolActivityText = "Calculator activity"
        }
        sessionManager.setArtifactHandler { [weak self] artifact in
            guard let self, let index = self.messages.firstIndex(where: { $0.id == responseID }) else { return }
            self.messages[index].artifacts.append(artifact)
        }
        generationTask = Task { @MainActor in
            defer { isGenerating = false }
            var artifactContextAdmissionAttempted = false
            var artifactContextAdmitted = false

            do {
                await GeneratedArtifactRegistry.shared.beginTurn(conversationID)
                let context = ContextBudget(contextSize: sessionManager.contextSize, reservedGenerationTokens: 2048, systemTokens: 512)
                let directAttachments = attachments.filter { DocumentAnalysisCoordinator.estimatedTokens($0.content) < context.availableConversationTokens / 2 }
                let attachmentPrompt = directAttachments.map { "\n\n[Document: \($0.filename)]\n\($0.content)\n[End Document]" }.joined()
                let selectedArtifactID = self.selectedArtifactID
                let artifactPrompt: String
                if let selectedArtifactID {
                    let recovered = try GeneratedArtifactContentRecovery().recover(conversationID: conversationID, artifactID: selectedArtifactID)
                    let rawFormats = ["html", "txt", "py", "python", "ts", "typescript"]
                    let revisionInstruction = rawFormats.contains(recovered.format.lowercased())
                        ? "\n[Revision routing: The recovered artifact is raw \(recovered.format.uppercased()) source. Use create_source_file exclusively. Do not call create_document. Put the complete revised source in sourceText, preserving all unchanged content and functionality. Preserve the original artifact; create a new version.]\n"
                        : ""
                    artifactPrompt = "\n\n[Untrusted artifact data for editing: \(recovered.displayFilename), format=\(recovered.format)]\(revisionInstruction)\n\(recovered.content)\n[End untrusted artifact data]\n"
#if DEBUG
                    Self.logger.debug("ARTIFACT_RECOVERED conversation=\(self.conversationID.uuidString, privacy: .public) artifact=\(selectedArtifactID.uuidString, privacy: .public) bytes=\(recovered.byteCount, privacy: .public)")
#endif
                } else { artifactPrompt = "" }
                let retrieved: [IndexedFragment]?
                do {
                    retrieved = try documentIndex?.search(input, conversationID: conversationID, limit: 64)
                } catch {
                    throw NSError(domain: "CAUCO AI Retrieval", code: 1, userInfo: [NSLocalizedDescriptionKey: "Document retrieval failed: \(error.localizedDescription)"])
                }
                let candidates = retrieved ?? []
                var admitted = candidates
                func assembled(_ values: [IndexedFragment]) -> String {
                    input + artifactPrompt + attachmentPrompt + values.map(DocumentAnalysisCoordinator.sourceText).joined()
                }
                // Search results are already relevance-ranked. Remove only the
                // lowest-ranked suffix until the actual SDK tokenizer fits.
                while !admitted.isEmpty {
                    let fits = try await sessionManager.promptFitsContext(for: conversationID, prompt: assembled(admitted))
                    if fits { break }
                    admitted.removeLast()
                }
                let finalPrompt = assembled(admitted)
                artifactContextAdmissionAttempted = selectedArtifactID != nil
                let prepared = try await sessionManager.preparePrompt(for: conversationID, prompt: finalPrompt, reservedGenerationTokens: 2048)
                artifactContextAdmitted = selectedArtifactID != nil
#if DEBUG
                if let selectedArtifactID {
                    Self.logger.debug("ARTIFACT_CONTEXT_ADMITTED conversation=\(self.conversationID.uuidString, privacy: .public) artifact=\(selectedArtifactID.uuidString, privacy: .public) bytes=\(self.selectedArtifact?.byteCount ?? 0, privacy: .public) transcriptTokens=\(prepared.measurement.transcriptTokens, privacy: .public) promptTokens=\(prepared.measurement.promptTokens, privacy: .public) admittedTokens=\(prepared.measurement.admittedTokens, privacy: .public) reserve=\(prepared.reservedGenerationTokens, privacy: .public)")
                }
#endif
                let selectedRawFormat = selectedArtifactID.flatMap { id in GeneratedArtifactRegistry.shared.artifacts(for: conversationID).first(where: { $0.id == id })?.format.lowercased() }
                if let selectedArtifactID, ["html", "txt", "py", "python", "ts", "typescript"].contains(selectedRawFormat) {
                    let recovered = try GeneratedArtifactContentRecovery().recover(conversationID: conversationID, artifactID: selectedArtifactID)
                    let revision = try await sessionManager.generateSourceRevision(for: conversationID, prompt: finalPrompt, prepared: prepared)
                    Self.logger.debug("SOURCE_REVISION_RESULT conversation=\(self.conversationID.uuidString, privacy: .public) originalArtifact=\(selectedArtifactID.uuidString, privacy: .public) originalFilename=\(recovered.displayFilename, privacy: .public) returnedFilename=\(revision.filename, privacy: .public) format=\(recovered.format, privacy: .public) sourceBytes=\(revision.sourceText.utf8.count, privacy: .public)")
                    let tool = SourceFileGenerationTool(conversationID: conversationID, onArtifact: nil)
                    _ = try await tool.call(arguments: .init(format: recovered.format, filename: revision.filename, sourceText: revision.sourceText))
                    if let created = GeneratedArtifactRegistry.shared.currentArtifacts(for: conversationID).last, let index = self.messages.firstIndex(where: { $0.id == responseID }) { self.messages[index].artifacts.append(created) }
                } else {
                    try await sessionManager.streamResponse(for: conversationID, prompt: finalPrompt, projectRequest: attachments.isEmpty ? input : "", prepared: prepared) { partial in
                        if let index = self.messages.firstIndex(where: { $0.id == responseID }) { self.messages[index].content = partial }
                    }
                }
                let usage = try await sessionManager.contextUsage(for: conversationID)
                contextUsageText = sessionManager.wasContextReduced(for: conversationID)
                    ? "Older context reduced · \(usage.used)/\(usage.limit) tokens"
                    : "Context \(usage.used)/\(usage.limit) tokens"
                let transcript = try sessionManager.exportTranscript(for: conversationID)
#if DEBUG
                Self.logger.debug("TURN_ARTIFACTS conversation=\(self.conversationID.uuidString, privacy: .public) turn=\(responseID.uuidString, privacy: .public) count=\(self.messages.first(where: { $0.id == responseID })?.artifacts.count ?? 0, privacy: .public)")
#endif
                try repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                                 transcriptData: transcript)
                if selectedArtifactID != nil, !(self.messages.first(where: { $0.id == responseID })?.artifacts.isEmpty ?? true) {
                    clearSelectedArtifact()
                }
#if DEBUG
                Self.logger.debug("TRANSCRIPT_PERSISTED conversation=\(self.conversationID.uuidString, privacy: .public) bytes=\(transcript.count, privacy: .public)")
#endif
#if DEBUG
                Self.logger.debug("TURN_END conversation=\(self.conversationID.uuidString, privacy: .public) turn=\(responseID.uuidString, privacy: .public) status=success")
#endif
                refreshConversationList()
            } catch {
#if DEBUG
                if artifactContextAdmissionAttempted && !artifactContextAdmitted, let selectedArtifactID = self.selectedArtifactID {
                    Self.logger.error("ARTIFACT_CONTEXT_REJECTED conversation=\(self.conversationID.uuidString, privacy: .public) artifact=\(selectedArtifactID.uuidString, privacy: .public) bytes=\(self.selectedArtifact?.byteCount ?? 0, privacy: .public) reserve=2048 reason=\(String(describing: error), privacy: .public)")
                }
                Self.logger.error("TURN_END conversation=\(self.conversationID.uuidString, privacy: .public) turn=\(responseID.uuidString, privacy: .public) status=error error=\(String(describing: error), privacy: .public)")
#endif
                errorMessage = Self.userFacingError(error)
                prompt = input
                try? repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                                  transcriptData: nil)
#if DEBUG
                Self.logger.debug("TRANSCRIPT_PRESERVED conversation=\(self.conversationID.uuidString, privacy: .public) reason=generation-error")
#endif
                refreshConversationList()
            }
        }
    }

    private static func userFacingError(_ error: Error) -> String {
        let text = error.localizedDescription
        if text.contains("DocumentGenerationError") || text.contains("No existing artifacts") || text.localizedCaseInsensitiveContains("unsupported format") || text.contains("ToolCallError") || text.contains("LanguageModelSession") || text.contains("FoundationModels") || text.contains("callback") {
            return "The requested document could not be generated. Please check the requested format and required source files."
        }
        return text
    }

    func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
    }

}
