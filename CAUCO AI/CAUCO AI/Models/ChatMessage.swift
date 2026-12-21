import Foundation

struct ChatMessage: Identifiable, Equatable {
    var id = UUID()
    var content: String
    let isUser: Bool
    var attachments: [ChatAttachment] = []
    var toolExecutions: [ToolExecution] = []
}

struct ToolExecution: Codable, Equatable, Identifiable {
    let id = UUID()
    let tool: String
    let operation: String
    let left: Double
    let right: Double
    let result: String

    let expression: String?

    init(tool: String, expression: String, result: String) {
        self.tool = tool; self.expression = expression; self.operation = "expression"; self.left = 0; self.right = 0; self.result = result
    }

    init(tool: String, operation: String, left: Double, right: Double, result: String) {
        self.tool = tool; self.expression = nil; self.operation = operation; self.left = left; self.right = right; self.result = result
    }

    enum CodingKeys: String, CodingKey { case tool, expression, operation, left, right, result }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = try c.decode(String.self, forKey: .tool)
        expression = try c.decodeIfPresent(String.self, forKey: .expression)
        operation = try c.decode(String.self, forKey: .operation)
        left = try c.decode(Double.self, forKey: .left); right = try c.decode(Double.self, forKey: .right)
        result = try c.decode(String.self, forKey: .result)
    }
}

struct ChatAttachment: Codable, Equatable, Identifiable {
    let id: UUID
    let filename: String
    let contentType: String
    let content: String
}
