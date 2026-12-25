import Foundation

struct ChatMessage: Identifiable, Equatable {
    var id = UUID()
    var content: String
    let isUser: Bool
    var attachments: [ChatAttachment] = []
    var toolExecutions: [ToolExecution] = []
    var artifacts: [GeneratedArtifact] = []
}

struct ToolExecution: Codable, Equatable, Identifiable {
    let id = UUID()
    let tool: String
    let operation: String
    let left: Double
    let right: Double
    let result: String

    let expression: String?
    let serverName: String?
    let arguments: String?
    let status: String?
    let durationMilliseconds: Int?

    init(tool: String, expression: String, result: String) {
        self.tool = tool; self.expression = expression; self.operation = "expression"; self.left = 0; self.right = 0; self.result = result; serverName = nil; arguments = nil; status = nil; durationMilliseconds = nil
    }

    init(tool: String, operation: String, left: Double, right: Double, result: String) {
        self.tool = tool; self.expression = nil; self.operation = operation; self.left = left; self.right = right; self.result = result; serverName = nil; arguments = nil; status = nil; durationMilliseconds = nil
    }

    init(serverName: String, tool: String, arguments: String, result: String, status: String, durationMilliseconds: Int) {
        self.tool = tool; self.operation = "mcp"; self.left = 0; self.right = 0; self.result = result; expression = nil
        self.serverName = serverName; self.arguments = arguments; self.status = status; self.durationMilliseconds = durationMilliseconds
    }

    enum CodingKeys: String, CodingKey { case tool, expression, operation, left, right, result, serverName, arguments, status, durationMilliseconds }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tool = try c.decode(String.self, forKey: .tool)
        expression = try c.decodeIfPresent(String.self, forKey: .expression)
        operation = try c.decode(String.self, forKey: .operation)
        left = try c.decode(Double.self, forKey: .left); right = try c.decode(Double.self, forKey: .right)
        result = try c.decode(String.self, forKey: .result)
        serverName = try c.decodeIfPresent(String.self, forKey: .serverName); arguments = try c.decodeIfPresent(String.self, forKey: .arguments); status = try c.decodeIfPresent(String.self, forKey: .status); durationMilliseconds = try c.decodeIfPresent(Int.self, forKey: .durationMilliseconds)
    }
}

struct ChatAttachment: Codable, Equatable, Identifiable {
    let id: UUID
    let filename: String
    let contentType: String
    let content: String
    let archiveFilename: String?
    let archivePath: String?
    let thumbnailData: Data?

    init(id: UUID, filename: String, contentType: String, content: String, archiveFilename: String? = nil, archivePath: String? = nil, thumbnailData: Data? = nil) {
        self.id = id; self.filename = filename; self.contentType = contentType; self.content = content
        self.archiveFilename = archiveFilename; self.archivePath = archivePath; self.thumbnailData = thumbnailData
    }

    enum CodingKeys: String, CodingKey { case id, filename, contentType, content, archiveFilename, archivePath, thumbnailData }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); filename = try c.decode(String.self, forKey: .filename)
        contentType = try c.decode(String.self, forKey: .contentType); content = try c.decode(String.self, forKey: .content)
        archiveFilename = try c.decodeIfPresent(String.self, forKey: .archiveFilename); archivePath = try c.decodeIfPresent(String.self, forKey: .archivePath)
        thumbnailData = try c.decodeIfPresent(Data.self, forKey: .thumbnailData)
    }
}

enum AttachmentEntryStatus: String, Equatable { case extracted, skipped, failed, excluded }
struct AttachmentGroupEntry: Identifiable, Equatable { let id = UUID(); let path: String; var status: AttachmentEntryStatus; var reason: String?; var selected: Bool; var attachmentID: UUID? }
struct AttachmentGroup: Identifiable, Equatable { let id = UUID(); let sourceName: String; var attachments: [ChatAttachment]; var entries: [AttachmentGroupEntry] = []; var isExpanded = false }
