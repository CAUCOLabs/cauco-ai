import Foundation
import ZIPFoundation

enum LocalArchiveError: Error, LocalizedError {
    case malformed, unsafePath(String), unsupportedEntry(String), tooManyEntries, tooLarge, symlink(String), encrypted
    var errorDescription: String? { switch self { case .malformed: "Malformed ZIP archive."; case .unsafePath(let p): "Unsafe archive path: \(p)"; case .unsupportedEntry(let p): "Unsupported archive entry: \(p)"; case .tooManyEntries: "Archive contains too many entries."; case .tooLarge: "Archive exceeds local extraction limits."; case .symlink(let p): "Symbolic links are not allowed: \(p)"; case .encrypted: "Encrypted archives are not supported." } }
}

struct LocalArchiveService {
    static let maxEntries = 1_000
    static let maxExpandedBytes: UInt64 = 20_000_000
    static let maxEntryBytes: UInt64 = 5_000_000
    static let maxDepth = 5
    private final class Budget { var entries = 0; var bytes: UInt64 = 0; var textBytes: UInt64 = 0; func charge(_ size: UInt64, depth: Int) throws { entries += 1; guard entries <= maxEntries, depth <= maxDepth, size <= maxEntryBytes, bytes + size <= maxExpandedBytes else { throw LocalArchiveError.tooLarge }; bytes += size }; func chargeText(_ size: UInt64) throws { guard textBytes + size <= maxExpandedBytes else { throw LocalArchiveError.tooLarge }; textBytes += size } }

    func extractDocuments(from url: URL) throws -> [ChatAttachment] { try extractDocuments(from: url, budget: Budget(), depth: 0) }
    private func extractDocuments(from url: URL, budget: Budget, depth: Int) throws -> [ChatAttachment] {
        let archive = try Archive(url: url, accessMode: .read)
        var result: [ChatAttachment] = []; var total: UInt64 = 0; var count = 0; var parts: [String: Data] = [:]
        for entry in archive {
            count += 1; try budget.charge(entry.uncompressedSize, depth: depth)
            try validate(entry.path)
            if entry.type == .symlink { throw LocalArchiveError.symlink(entry.path) }
            guard entry.type == .file else { continue }
            guard entry.uncompressedSize <= Self.maxEntryBytes else { throw LocalArchiveError.tooLarge }
            let ext = URL(fileURLWithPath: entry.path).pathExtension.lowercased()
            let archiveExt = url.pathExtension.lowercased()
            let isOffice = ["docx", "xlsx", "pptx"].contains(archiveExt)
            let officePart = isOffice && (ext == "xml" || ext == "rels" || entry.path.hasSuffix(".rels") || entry.path == "[Content_Types].xml")
            if !officePart && !AttachmentExtractionService.supportedExtensions.contains(ext) && ext != "zip" { continue }
            var data = Data(); data.reserveCapacity(Int(entry.uncompressedSize)); _ = try archive.extract(entry, bufferSize: 64 * 1024) { chunk in data.append(chunk); if UInt64(data.count) > Self.maxEntryBytes { throw LocalArchiveError.tooLarge } }
            parts[entry.path] = data
            if isOffice { total += UInt64(data.count); continue }
            if ext == "zip" {
                let nested = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-nested-\(UUID().uuidString).zip")
                try data.write(to: nested); defer { try? FileManager.default.removeItem(at: nested) }
                result.append(contentsOf: try extractDocuments(from: nested, budget: budget, depth: depth + 1))
                total += UInt64(data.count); continue
            }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-archive-\(UUID().uuidString).\(ext)")
            try data.write(to: temp); defer { try? FileManager.default.removeItem(at: temp) }
            let extracted = try AttachmentExtractionService().extract(url: temp)
            try budget.chargeText(UInt64(extracted.content.utf8.count))
            result.append(ChatAttachment(id: extracted.id, filename: entry.path, contentType: extracted.contentType, content: extracted.content, archiveFilename: url.lastPathComponent, archivePath: entry.path))
            total += UInt64(data.count)
        }
        let archiveExt = url.pathExtension.lowercased()
        if ["docx", "xlsx", "pptx"].contains(archiveExt) {
            let content = try extractOffice(parts, format: archiveExt)
            return [ChatAttachment(id: UUID(), filename: url.lastPathComponent, contentType: "org.openxmlformats.office", content: content)]
        }
        return result
    }

    private func extractOffice(_ parts: [String: Data], format: String) throws -> String {
        func text(_ path: String, includeNames: Bool = false) throws -> String { guard let data = parts[path] else { return "" }; return try OfficeXMLParser.parse(data, includeNames: includeNames) }
        if format == "docx" {
            return try text("word/document.xml")
        }
        if format == "pptx" {
            let slides = parts.keys.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.sorted()
            let values = try slides.map { try text($0) }
            return values.enumerated().map { "[Slide \($0.offset + 1)]\n\($0.element)" }.joined(separator: "\n\n")
        }
        let shared = try XLSXParser.sharedStrings(parts["xl/sharedStrings.xml"])
        let sheetPaths = parts.keys.filter { $0.hasPrefix("xl/worksheets/") && $0.hasSuffix(".xml") }.sorted()
        let workbookNames = try text("xl/workbook.xml", includeNames: true)
        let names = workbookNames.components(separatedBy: "[Worksheet: ").dropFirst().compactMap { $0.components(separatedBy: "]").first }
        return try sheetPaths.enumerated().map { index, path in
            let rows = try XLSXParser.parse(parts[path] ?? Data(), shared: shared)
            let name = index < names.count ? names[index] : "Worksheet \(index + 1)"
            return "[Worksheet: \(name)]\n" + rows.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    private func validate(_ path: String) throws { guard !path.hasPrefix("/"), !path.contains("\\"), !path.split(separator: "/").contains("..") else { throw LocalArchiveError.unsafePath(path) } }
}

private enum XLSXParser {
    static func sharedStrings(_ data: Data?) throws -> [String] { guard let data else { return [] }; let d = CellDelegate(); try parse(data, delegate: d); return d.shared }
    static func parse(_ data: Data, shared: [String] = []) throws -> [String] { let d = CellDelegate(shared: shared); try parse(data, delegate: d); return d.rows }
    private static func parse(_ data: Data, delegate: CellDelegate) throws { let p = XMLParser(data: data); p.delegate = delegate; p.shouldResolveExternalEntities = false; guard p.parse(), !delegate.failed else { throw LocalArchiveError.malformed } }
    final class CellDelegate: NSObject, XMLParserDelegate {
        var shared: [String] = []; var rows: [String] = []; var row = [String](); var cellRef = ""; var cellType = ""; var formula = ""; var value = ""; var inline = ""; var inValue = false; var inFormula = false; var inText = false; var failed = false; var depth = 0
        init(shared: [String] = []) { self.shared = shared }
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String:String] = [:]) { depth += 1; let n = (q ?? e).split(separator: ":").last.map(String.init) ?? e; if n == "row" { row = [] }; if n == "c" { cellRef = a["r"] ?? ""; cellType = a["t"] ?? ""; value = ""; formula = ""; inline = "" }; if n == "v" { inValue = true }; if n == "f" { inFormula = true }; if n == "t" { inText = true }; if depth > 128 { failed = true; p.abortParsing() } }
        func parser(_ p: XMLParser, foundCharacters s: String) { if inValue { value += s }; if inFormula { formula += s }; if inText { inline += s }; if (rows.joined().utf8.count + row.joined().utf8.count) > 2_000_000 { failed = true; p.abortParsing() } }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName q: String?) { let n = (q ?? e).split(separator: ":").last.map(String.init) ?? e; if n == "v" { inValue = false }; if n == "f" { inFormula = false }; if n == "t" { inText = false }; if n == "si", !inline.isEmpty { shared.append(inline); inline = "" }; if n == "c" { let decoded: String; switch cellType { case "s": decoded = Int(value).flatMap { $0 < shared.count ? shared[$0] : nil } ?? value; case "b": decoded = value == "1" ? "TRUE" : "FALSE"; case "inlineStr": decoded = inline; default: decoded = formula.isEmpty ? value : "\(value) (formula: \(formula))" }; row.append("\(cellRef)=\(decoded)") }; if n == "row", !row.isEmpty { rows.append(row.joined(separator: " | ")); row = [] }; depth -= 1 }
        func parser(_ p: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? { nil }
    }
}

private enum OfficeXMLParser {
    static func parse(_ data: Data, includeNames: Bool = false) throws -> String { let d = Delegate(includeNames: includeNames); let p = XMLParser(data: data); p.delegate = d; p.shouldResolveExternalEntities = false; guard p.parse(), !d.failed else { throw LocalArchiveError.malformed }; return d.text.joined(separator: " ") }
    final class Delegate: NSObject, XMLParserDelegate { var text: [String] = []; var depth = 0; var failed = false; let includeNames: Bool
        init(includeNames: Bool) { self.includeNames = includeNames }
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) { depth += 1; let local = (qName ?? elementName).split(separator: ":").last.map(String.init) ?? elementName; if local == "p" { text.append("\n") }; if local == "tbl" { text.append("\n[Table]\n") }; if local == "tr" || local == "row" { text.append("\n[Row] ") }; if local == "tc" { text.append(" | ") }; if local == "worksheet" { text.append("\n[Worksheet]\n") }; if local == "c", let ref = attributeDict["r"] { text.append("\n\(ref)=") }; if includeNames, let value = attributeDict.first(where: { $0.key == "name" || $0.key.hasSuffix(":name") })?.value { text.append("\n[Worksheet: \(value)]\n") }; if depth > 128 { failed = true; parser.abortParsing() } }
        func parser(_ parser: XMLParser, foundCharacters string: String) { let s = string.trimmingCharacters(in: .whitespacesAndNewlines); if !s.isEmpty { text.append(s); if text.joined().utf8.count > 2_000_000 { failed = true; parser.abortParsing() } } }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) { depth -= 1 }
        func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? { nil }
    }
}
