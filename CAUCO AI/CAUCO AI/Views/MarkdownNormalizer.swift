import Foundation

/// Presentation-only cleanup for a common Foundation Models formatting mistake.
/// The stored message and model transcript are never passed through this type.
enum MarkdownNormalizer {
    static func normalizeInlineHTML(_ source: String) -> String {
        var inFence = false
        return source.components(separatedBy: .newlines).map { line in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle(); return line }
            guard !inFence else { return line }
            return line.replacingOccurrences(of: "(?i)<br\\s*/?>", with: "\n", options: .regularExpression)
        }.joined(separator: "\n")
    }

    static func normalize(_ source: String) -> String {
        guard source.hasPrefix("```") else { return source }
        let lines = source.components(separatedBy: .newlines)
        guard let first = lines.first,
              first.trimmingCharacters(in: .whitespaces) == "```markdown" ||
              first.trimmingCharacters(in: .whitespaces) == "```md" else { return source }

        let body = Array(lines.dropFirst())
        let hasNestedFence = body.dropLastSafe().contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
        if hasNestedFence { return source }

        let isClosed = body.last?.trimmingCharacters(in: .whitespaces) == "```"
        let candidateLines = isClosed ? Array(body.dropLast()) : body
        let candidate = candidateLines.joined(separator: "\n")
        guard shouldUnwrap(candidate) else { return source }
        return candidate
    }

    private static func shouldUnwrap(_ body: String) -> Bool {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        // Headings/lists alone are commonly legitimate Markdown source examples.
        if trimmed.hasPrefix("#") || trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("1. ") {
            return false
        }
        return trimmed.contains(" ") && (trimmed.contains(".") || trimmed.contains("\n\n"))
    }
}

private extension Array where Element == String {
    func dropLastSafe() -> ArraySlice<String> { isEmpty ? [] : dropLast() }
}
