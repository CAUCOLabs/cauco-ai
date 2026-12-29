import Foundation
import SwiftData

@Model
final class Conversation {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var modifiedAt: Date
    var transcriptData: Data?
    var schemaVersion: Int
    var projectID: UUID?
    @Relationship(deleteRule: .cascade, inverse: \ConversationMessage.conversation)
    var messages: [ConversationMessage]

    init(id: UUID = UUID(), title: String = "New conversation", createdAt: Date = .now,
         modifiedAt: Date = .now, transcriptData: Data? = nil, schemaVersion: Int = 1, projectID: UUID? = nil,
         messages: [ConversationMessage] = []) {
        self.id = id; self.title = title; self.createdAt = createdAt; self.modifiedAt = modifiedAt
        self.transcriptData = transcriptData; self.schemaVersion = schemaVersion; self.projectID = projectID; self.messages = messages
    }
}

@Model
final class ConversationProject {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var modifiedAt: Date

    init(id: UUID = UUID(), name: String, createdAt: Date = .now, modifiedAt: Date = .now) {
        self.id = id; self.name = name; self.createdAt = createdAt; self.modifiedAt = modifiedAt
    }
}

@Model
final class ConversationMessage {
    @Attribute(.unique) var id: UUID
    var role: String
    var content: String
    var createdAt: Date
    var sortOrder: Int
    var attachmentData: Data?
    var conversation: Conversation?

    init(id: UUID = UUID(), conversation: Conversation? = nil, role: String, content: String,
         createdAt: Date = .now, sortOrder: Int, attachmentData: Data? = nil) {
        self.id = id; self.conversation = conversation; self.role = role; self.content = content
        self.createdAt = createdAt; self.sortOrder = sortOrder; self.attachmentData = attachmentData
    }
}
