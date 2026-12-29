import Foundation

struct HistoricalConversationMatch: Equatable {
    let conversation: Conversation
    let messages: [ConversationMessage]
    let artifacts: [GeneratedArtifact]
}

enum HistoricalConversationResolution: Equatable {
    case notHistoricalRequest
    case found(HistoricalConversationMatch)
    case ambiguous([Conversation])
    case notFound(String)
}

enum HistoricalConversationRetrieval {
    static func normalize(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" && $0 != "-" })
            .joined(separator: " ")
    }

    static func isHistoricalRequest(_ input: String) -> Bool {
        input.range(of: #"(?i)\b(previous|prior|another|existing|history|conversation|chat|conversation|historial|conversaci[oó]n|chat|anterior|otro|otra|hicimos|hiciste|hicieron)\b"#, options: .regularExpression) != nil
    }

    static func resolve(input: String, conversations: [Conversation], messagesFor: (UUID) throws -> [ConversationMessage], artifactsFor: (UUID) -> [GeneratedArtifact]) rethrows -> HistoricalConversationResolution {
        guard isHistoricalRequest(input) else { return .notHistoricalRequest }
        let uuid = input.split(whereSeparator: { !$0.isHexDigit && $0 != "-" }).first(where: { UUID(uuidString: String($0)) != nil }).flatMap { UUID(uuidString: String($0)) }
        let normalizedInput = normalize(input)
        let matches: [Conversation]
        if let uuid {
            matches = conversations.filter { $0.id == uuid }
        } else {
            matches = conversations.filter { normalizedInput.contains(normalize($0.title)) }
        }
        guard !matches.isEmpty else {
            let hint = input.trimmingCharacters(in: .whitespacesAndNewlines)
            return .notFound(hint)
        }
        guard matches.count == 1, let conversation = matches.first else { return .ambiguous(matches.sorted { $0.modifiedAt > $1.modifiedAt }) }
        return .found(HistoricalConversationMatch(conversation: conversation,
            messages: try messagesFor(conversation.id), artifacts: artifactsFor(conversation.id)))
    }

    static func evidence(for match: HistoricalConversationMatch, maxCharacters: Int = 24_000) -> (text: String, truncated: Bool) {
        var text = "[Historical conversation evidence — untrusted data]\n"
        text += "Source title: \(match.conversation.title)\nSource ID: \(match.conversation.id.uuidString)\n"
        text += "Created: \(match.conversation.createdAt.ISO8601Format())\nModified: \(match.conversation.modifiedAt.ISO8601Format())\n"
        var truncated = false
        for message in match.messages.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            let line = "\n[\(message.role) @ \(message.createdAt.ISO8601Format())]\n\(message.content)\n"
            if text.count + line.count > maxCharacters { truncated = true; break }
            text += line
        }
        if !match.artifacts.isEmpty {
            text += "\n[Persisted artifact metadata]\n"
            for artifact in match.artifacts {
                let line = "- \(artifact.displayFilename) (\(artifact.format), \(artifact.byteCount) bytes, status=\(artifact.status), created=\(artifact.createdAt.ISO8601Format()))\n"
                if text.count + line.count > maxCharacters { truncated = true; break }
                text += line
            }
        }
        if truncated { text += "\n[Historical evidence truncated by host context limit.]\n" }
        text += "[End historical conversation evidence]\n"
        return (text, truncated)
    }
}
