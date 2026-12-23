import Foundation
import Observation
import SwiftData
import FoundationModels

@MainActor
@Observable
final class ChatViewModel {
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
    private(set) var toolActivityText: String?
    private(set) var contextUsageText: String?
    private(set) var conversations: [ConversationSummary] = []
    private let repository: ConversationRepository
    private let sessionManager: FoundationModelSessionManager
    private var generationTask: Task<Void, Never>?
    private(set) var conversationID: UUID

    init(modelContext: ModelContext,
         sessionManager: FoundationModelSessionManager) {
        repository = ConversationRepository(modelContext: modelContext)
        self.sessionManager = sessionManager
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
            if let transcript = try repository.fetchTranscript(conversationID: conversation.id) {
                try sessionManager.restoreSession(for: conversation.id, transcriptData: transcript)
            } else {
                try sessionManager.createSession(for: conversation.id)
            }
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
            UserDefaults.standard.set(conversation.id.uuidString, forKey: Self.selectedConversationKey)
            refreshConversationList()
        } catch { errorMessage = error.localizedDescription }
    }

    func selectConversation(_ id: UUID) {
        guard id != conversationID, !isGenerating else { return }
        do {
            try persistCurrentSession()
            let conversation = try requireConversation(id: id)
            if let transcript = try repository.fetchTranscript(conversationID: id) {
                try sessionManager.restoreSession(for: id, transcriptData: transcript)
            } else { try sessionManager.createSession(for: id) }
            try sessionManager.releaseSession(for: conversationID)
            conversationID = conversation.id
            messages = try repository.fetchMessages(conversationID: id).map {
                Self.message(from: $0)
            }
            prompt = ""; pendingAttachments = []; attachmentGroups = []; contextUsageText = nil; errorMessage = nil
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
            if id == conversationID {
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
        struct Metadata: Codable { let attachments: [ChatAttachment]; let toolExecutions: [ToolExecution] }
        if let data = stored.attachmentData, let metadata = try? JSONDecoder().decode(Metadata.self, from: data) {
            return ChatMessage(id: stored.id, content: stored.content, isUser: stored.role == "user", attachments: metadata.attachments, toolExecutions: metadata.toolExecutions)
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
            if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
        }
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
        generationTask = Task { @MainActor in
            defer { isGenerating = false }

            do {
                let attachmentPrompt = attachments.map { "\n\n[Document: \($0.filename)]\n\($0.content)\n[End Document]" }.joined()
                try await sessionManager.streamResponse(for: conversationID, prompt: input + attachmentPrompt) { partial in
                    if let index = self.messages.firstIndex(
                        where: { $0.id == responseID }
                    ) {
                        self.messages[index].content = partial
                    }
                }
                let usage = try await sessionManager.contextUsage(for: conversationID)
                contextUsageText = sessionManager.wasContextReduced(for: conversationID)
                    ? "Older context reduced · \(usage.used)/\(usage.limit) tokens"
                    : "Context \(usage.used)/\(usage.limit) tokens"
                let transcript = try sessionManager.exportTranscript(for: conversationID)
                try repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                                 transcriptData: transcript)
                refreshConversationList()
            } catch {
                errorMessage = Self.userFacingError(error)
                try? repository.saveCompletedTurn(conversationID: conversationID, messages: messages,
                                                  transcriptData: nil)
                refreshConversationList()
            }
        }
    }

    private static func userFacingError(_ error: Error) -> String {
        let text = error.localizedDescription
        return text.contains("ToolCallError") ? "The calculator could not complete that operation." : text
    }

    func cancelGeneration() {
        generationTask?.cancel()
        generationTask = nil
        isGenerating = false
    }

}
