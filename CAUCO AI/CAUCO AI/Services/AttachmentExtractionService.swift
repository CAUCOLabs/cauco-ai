import Foundation
import PDFKit
import UniformTypeIdentifiers

enum AttachmentExtractionError: Error, LocalizedError, Equatable {
    case unsupported(String), unreadable(String), encrypted(String), empty(String), tooLarge(String)
    var errorDescription: String? {
        switch self {
        case .unsupported(let n): "Unsupported file type: \(n)"
        case .unreadable(let n): "Unable to read \(n)."
        case .encrypted(let n): "Encrypted PDF cannot be read: \(n)"
        case .empty(let n): "No extractable text found in \(n)."
        case .tooLarge(let n): "Attachment is too large to analyze locally: \(n)"
        }
    }
}

struct AttachmentExtractionService {
    // Standalone text is indexed locally and is not placed in the model prompt wholesale.
    // Archive entry limits remain enforced by LocalArchiveService.
    static let maxBytes = 10_000_000
    static let maxExtractedBytes = 10_000_000
    static let supportedExtensions: Set<String> = ["pdf", "png", "jpg", "jpeg", "heic", "tif", "tiff", "gif", "webp", "txt", "md", "markdown", "swift", "py", "js", "jsx", "ts", "tsx", "kt", "kts", "java", "c", "h", "cc", "cpp", "cxx", "hpp", "rs", "go", "sql", "sh", "bash", "zsh", "fish", "rb", "php", "json", "csv", "tsv", "xml", "yaml", "yml", "html", "htm", "rtf"]
    private enum Format { case pdf, text, json, csv, tsv, xml, yaml, html, rtf }
    private static let formats: [String: Format] = [
        "pdf": .pdf, "txt": .text, "md": .text, "markdown": .text,
        "swift": .text, "py": .text, "js": .text, "jsx": .text, "ts": .text, "tsx": .text,
        "kt": .text, "kts": .text, "java": .text, "c": .text, "h": .text, "cc": .text,
        "cpp": .text, "cxx": .text, "hpp": .text, "rs": .text, "go": .text, "sql": .text,
        "sh": .text, "bash": .text, "zsh": .text, "fish": .text, "rb": .text, "php": .text,
        "json": .json, "csv": .csv, "tsv": .tsv, "xml": .xml, "yaml": .yaml, "yml": .yaml,
        "html": .html, "htm": .html, "rtf": .rtf
    ]

    func extract(url: URL) throws -> ChatAttachment {
        let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        if ["png", "jpg", "jpeg", "heic", "tif", "tiff", "gif", "webp"].contains(ext) {
            let result = try VisualAnalysisService().analyzeImage(url: url)
            return ChatAttachment(id: UUID(), filename: name, contentType: UTType(filenameExtension: ext)?.identifier ?? "public.image", content: result.evidence, thumbnailData: result.thumbnailData)
        }
        guard let format = Self.formats[ext] else { throw AttachmentExtractionError.unsupported(name) }
        if format == .pdf { return try extractPDF(url: url) }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber,
              size.intValue <= Self.maxBytes else { throw AttachmentExtractionError.tooLarge(name) }
        let data: Data
        do { data = try Data(contentsOf: url, options: .mappedIfSafe) } catch { throw AttachmentExtractionError.unreadable(name) }
        let content: String
        switch format {
        case .text, .yaml: content = try utf8(data, name: name)
        case .json: content = try json(data, name: name)
        case .csv: content = try delimited(data, separator: ",", name: name)
        case .tsv: content = try delimited(data, separator: "\t", name: name)
        case .xml: content = try xml(data, name: name)
        case .html: content = try html(data, name: name)
        case .rtf: content = try rtf(data, name: name)
        case .pdf: fatalError("handled above")
        }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw AttachmentExtractionError.empty(name) }
        guard content.utf8.count <= Self.maxExtractedBytes else { throw AttachmentExtractionError.tooLarge(name) }
        let type = UTType(filenameExtension: url.pathExtension.lowercased())?.identifier ?? "public.data"
        return ChatAttachment(id: UUID(), filename: name, contentType: type, content: content)
    }

    private func utf8(_ data: Data, name: String) throws -> String {
        guard let value = String(data: data, encoding: .utf8) else { throw AttachmentExtractionError.unreadable(name) }; return value
    }
    private func json(_ data: Data, name: String) throws -> String {
        do { return try utf8(JSONSerialization.data(withJSONObject: JSONSerialization.jsonObject(with: data), options: [.prettyPrinted, .sortedKeys]), name: name) }
        catch { throw AttachmentExtractionError.unreadable(name) }
    }
    private func delimited(_ data: Data, separator: Character, name: String) throws -> String {
        let text = try utf8(data, name: name); var output: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            var cells: [String] = [], cell = "", quoted = false
            for character in line {
                if character == "\"" { quoted.toggle() } else if character == separator && !quoted { cells.append(cell); cell = "" } else { cell.append(character) }
            }
            cells.append(cell); output.append(cells.enumerated().map { "Column \($0.offset + 1): \($0.element)" }.joined(separator: " | "))
        }
        return output.joined(separator: "\n")
    }
    private func xml(_ data: Data, name: String) throws -> String {
        let parser = XMLParser(data: data), delegate = TextXMLDelegate(); parser.delegate = delegate
        guard parser.parse(), !delegate.parts.isEmpty else { throw AttachmentExtractionError.unreadable(name) }; return delegate.parts.joined(separator: " ")
    }
    private func html(_ data: Data, name: String) throws -> String {
        let source = try utf8(data, name: name)
        let noCode = source.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)
        return noCode.replacingOccurrences(of: "(?s)<[^>]+>", with: " ", options: .regularExpression).replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    private func rtf(_ data: Data, name: String) throws -> String {
        do { return try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil).string }
        catch { throw AttachmentExtractionError.unreadable(name) }
    }
    private func extractPDF(url: URL) throws -> ChatAttachment {
        let name = url.lastPathComponent; guard let pdf = PDFDocument(url: url) else { throw AttachmentExtractionError.unreadable(name) }; guard !pdf.isLocked else { throw AttachmentExtractionError.encrypted(name) }
        let content = try VisualAnalysisService().analyzePDF(url: url)
        guard !content.isEmpty else { throw AttachmentExtractionError.empty(name) }; guard content.utf8.count <= Self.maxExtractedBytes else { throw AttachmentExtractionError.tooLarge(name) }
        return ChatAttachment(id: UUID(), filename: name, contentType: UTType.pdf.identifier, content: content)
    }
}

private final class TextXMLDelegate: NSObject, XMLParserDelegate {
    var parts: [String] = []
    func parser(_ parser: XMLParser, foundCharacters string: String) { let value = string.trimmingCharacters(in: .whitespacesAndNewlines); if !value.isEmpty { parts.append(value) } }
}
