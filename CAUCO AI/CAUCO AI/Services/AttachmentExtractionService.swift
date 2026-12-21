import Foundation
import PDFKit
import UniformTypeIdentifiers

enum AttachmentExtractionError: Error, LocalizedError, Equatable {
    case unsupported(String)
    case unreadable(String)
    case encrypted(String)
    case empty(String)
    case tooLarge(String)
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
    static let maxBytes = 2_000_000

    func extract(url: URL) throws -> ChatAttachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        guard let type, type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .xml) || type.conforms(to: .commaSeparatedText) || type.conforms(to: .sourceCode) || type.conforms(to: .pdf) else {
            throw AttachmentExtractionError.unsupported(url.lastPathComponent)
        }
        if type.conforms(to: .pdf) { return try extractPDF(url: url) }
        let data: Data
        do { data = try Data(contentsOf: url, options: .mappedIfSafe) } catch { throw AttachmentExtractionError.unreadable(url.lastPathComponent) }
        guard data.count <= Self.maxBytes else { throw AttachmentExtractionError.tooLarge(url.lastPathComponent) }
        guard let content = String(data: data, encoding: .utf8), !content.isEmpty else { throw AttachmentExtractionError.empty(url.lastPathComponent) }
        return ChatAttachment(id: UUID(), filename: url.lastPathComponent, contentType: type.identifier, content: content)
    }

    private func extractPDF(url: URL) throws -> ChatAttachment {
        guard let pdf = PDFDocument(url: url) else { throw AttachmentExtractionError.unreadable(url.lastPathComponent) }
        guard !pdf.isLocked else { throw AttachmentExtractionError.encrypted(url.lastPathComponent) }
        var pages: [String] = []
        for index in 0..<pdf.pageCount { if let text = pdf.page(at: index)?.string, !text.isEmpty { pages.append("[Page \(index + 1)]\n\(text)") } }
        let content = pages.joined(separator: "\n\n")
        guard !content.isEmpty else { throw AttachmentExtractionError.empty(url.lastPathComponent) }
        guard content.utf8.count <= Self.maxBytes else { throw AttachmentExtractionError.tooLarge(url.lastPathComponent) }
        return ChatAttachment(id: UUID(), filename: url.lastPathComponent, contentType: UTType.pdf.identifier, content: content)
    }
}
