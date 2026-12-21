import Foundation

struct ChatMessage: Identifiable, Equatable {
    var id = UUID()
    var content: String
    let isUser: Bool
    var attachments: [ChatAttachment] = []
}

struct ChatAttachment: Codable, Equatable, Identifiable {
    let id: UUID
    let filename: String
    let contentType: String
    let content: String
}
