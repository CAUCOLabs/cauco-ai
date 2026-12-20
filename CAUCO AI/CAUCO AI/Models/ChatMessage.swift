import Foundation

struct ChatMessage: Identifiable, Equatable {
    var id = UUID()
    var content: String
    let isUser: Bool
}
