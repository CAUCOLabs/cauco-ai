import Foundation
import AppKit
import PDFKit
import ZIPFoundation
import FoundationModels
import CoreText
import os

struct GeneratedSection: Codable, Equatable { let heading: String; let paragraphs: [String]; let bullets: [String]; let tables: [GeneratedTable]; init(heading: String, paragraphs: [String], bullets: [String], tables: [GeneratedTable] = []) { self.heading = heading; self.paragraphs = paragraphs; self.bullets = bullets; self.tables = tables } }
struct GeneratedTable: Codable, Equatable { let columns: [String]; let rows: [[String]]; let alignments: [String]; init(columns: [String], rows: [[String]], alignments: [String] = []) { self.columns = columns; self.rows = rows; self.alignments = alignments } }
@Generable struct DocumentGenerationXMLAttribute: Codable { var name: String; var value: String }
@Generable struct DocumentGenerationXMLNode: Codable { @Guide(description: "XML element name, including qualified names such as meta:created when the prefix is declared in namespaceDeclarations.") var name: String; var attributes: [DocumentGenerationXMLAttribute]; var text: String; var isEmpty: Bool; @Guide(description: "Element depth: direct children of the root are depth 1; nested elements increase depth by one; siblings share a depth. Do not use negative depths or skip levels.") var depth: Int }
@Generable struct DocumentGenerationXMLContent: Codable { var rootName: String; var rootAttributes: [DocumentGenerationXMLAttribute]; var namespaceDeclarations: [DocumentGenerationXMLAttribute]; var nodes: [DocumentGenerationXMLNode]; init(rootName: String, rootAttributes: [DocumentGenerationXMLAttribute] = [], namespaceDeclarations: [DocumentGenerationXMLAttribute] = [], nodes: [DocumentGenerationXMLNode] = []) { self.rootName = rootName; self.rootAttributes = rootAttributes; self.namespaceDeclarations = namespaceDeclarations; self.nodes = nodes } }
struct NarrativeDocumentSpec: Codable, Equatable { let title: String; let format: String; let sections: [GeneratedSection]; let tables: [GeneratedTable]; let suggestedFilename: String; let subtitle: String; init(title: String, format: String, sections: [GeneratedSection], tables: [GeneratedTable], suggestedFilename: String, subtitle: String = "") { self.title = title; self.format = format; self.sections = sections; self.tables = tables; self.suggestedFilename = suggestedFilename; self.subtitle = subtitle } }
struct TabularDocumentSpec: Codable, Equatable { let format: String; let columns: [String]; let rows: [[String]]; let suggestedFilename: String }
struct StructuredDocumentSpec: Codable, Equatable { let format: String; let value: [String: JSONValue]; let suggestedFilename: String }
struct ScalarJSONString: Codable, Equatable { let key: String; let value: String }
struct ScalarJSONInt: Codable, Equatable { let key: String; let value: Int }
struct ScalarJSONBool: Codable, Equatable { let key: String; let value: Bool }
struct ScalarJSONDocument: Codable, Equatable { let strings: [ScalarJSONString]; let integers: [ScalarJSONInt]; let booleans: [ScalarJSONBool] }
enum JSONValue: Codable, Equatable { case string(String), number(Double), bool(Bool), null, object([String: JSONValue]), array([JSONValue])
    init(from decoder: Decoder) throws { let c = try decoder.singleValueContainer(); if c.decodeNil() { self = .null } else if let v = try? c.decode(Bool.self) { self = .bool(v) } else if let v = try? c.decode(Double.self) { self = .number(v) } else if let v = try? c.decode(String.self) { self = .string(v) } else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) } else { self = .array(try c.decode([JSONValue].self)) } }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); switch self { case .string(let v): try c.encode(v); case .number(let v): try c.encode(v); case .bool(let v): try c.encode(v); case .null: try c.encodeNil(); case .object(let v): try c.encode(v); case .array(let v): try c.encode(v) } }
}
struct GeneratedArtifact: Codable, Equatable, Identifiable, Sendable { let id: UUID; let displayFilename: String; let format: String; let byteCount: Int; let createdAt: Date; let localPath: String; let status: String }

private final class GeneratedXMLValidationDelegate: NSObject, XMLParserDelegate {
    var forbiddenDeclaration = false
    var detail = ""
    private func reject(_ parser: XMLParser, _ detail: String) { forbiddenDeclaration = true; self.detail = detail; parser.abortParsing() }
    func parser(_ parser: XMLParser, foundNotationDeclarationWithName name: String, publicID: String?, systemID: String?) { reject(parser, "DTD notation declarations are not allowed") }
    func parser(_ parser: XMLParser, foundElementDeclarationWithName name: String, model: String) { reject(parser, "DTD element declarations are not allowed") }
    func parser(_ parser: XMLParser, foundAttributeDeclarationWithName attributeName: String, forElement elementName: String, type: String?, defaultValue: String?) { reject(parser, "DTD attribute declarations are not allowed") }
    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) { reject(parser, "internal entity declarations are not allowed") }
    func parser(_ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?) { reject(parser, "external entity declarations are not allowed") }
    func parser(_ parser: XMLParser, resolveExternalEntityName name: String, systemID: String?) -> Data? { reject(parser, "external entity resolution is not allowed"); return nil }
}
@MainActor final class GeneratedArtifactRegistry { static let shared = GeneratedArtifactRegistry(); private var active: [UUID: [GeneratedArtifact]] = [:]; private var currentTurn: [UUID: [GeneratedArtifact]] = [:]; private var sourceValidationRetries: Set<String> = []; func beginTurn(_ conversationID: UUID) { currentTurn[conversationID] = []; sourceValidationRetries = sourceValidationRetries.filter { !$0.hasPrefix(conversationID.uuidString + "|") } }; func consumeSourceValidationRetry(conversationID: UUID, filename: String) -> Bool { let key = "\(conversationID.uuidString)|\(filename.lowercased())"; guard !sourceValidationRetries.contains(key) else { return false }; sourceValidationRetries.insert(key); return true }; func add(_ artifact: GeneratedArtifact, conversationID: UUID) { active[conversationID, default: []].append(artifact); currentTurn[conversationID, default: []].append(artifact) }; func addIfAbsent(_ artifact: GeneratedArtifact, conversationID: UUID) -> Bool { guard !(active[conversationID] ?? []).contains(where: { $0.displayFilename == artifact.displayFilename }) else { return false }; add(artifact, conversationID: conversationID); return true }; func addIfAbsentUnlessCancelled(_ artifact: GeneratedArtifact, conversationID: UUID) throws -> Bool { try Task.checkCancellation(); guard !(active[conversationID] ?? []).contains(where: { $0.displayFilename == artifact.displayFilename }) else { return false }; try Task.checkCancellation(); add(artifact, conversationID: conversationID); return true }; func artifacts(for conversationID: UUID) -> [GeneratedArtifact] { active[conversationID] ?? [] }; func currentArtifacts(for conversationID: UUID) -> [GeneratedArtifact] { currentTurn[conversationID] ?? [] }; func restoreHistorical(_ artifacts: [GeneratedArtifact], conversationID: UUID) { guard let root = try? DocumentGenerationService(conversationID: conversationID).root.standardizedFileURL else { return }; for artifact in artifacts { let path = URL(fileURLWithPath: artifact.localPath).standardizedFileURL; let resolved = path.resolvingSymlinksInPath(); guard resolved.path.hasPrefix(root.path + "/"), (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }; guard !(active[conversationID] ?? []).contains(where: { $0.id == artifact.id || URL(fileURLWithPath: $0.localPath).resolvingSymlinksInPath() == resolved }) else { continue }; active[conversationID, default: []].append(artifact) } }; func clear(_ conversationID: UUID) { active.removeValue(forKey: conversationID); currentTurn.removeValue(forKey: conversationID); sourceValidationRetries = sourceValidationRetries.filter { !$0.hasPrefix(conversationID.uuidString + "|") } } }
@Generable struct DocumentGenerationSection: Codable { var heading: String; var paragraphs: [String]; var bullets: [String]; var tables: [DocumentGenerationTable]; var cards: [DocumentGenerationHTMLCard]; init(heading: String, paragraphs: [String], bullets: [String], tables: [DocumentGenerationTable] = [], cards: [DocumentGenerationHTMLCard] = []) { self.heading = heading; self.paragraphs = paragraphs; self.bullets = bullets; self.tables = tables; self.cards = cards } }
@Generable struct DocumentGenerationTable: Codable { var columns: [String]; var rows: [[String]]; var alignments: [String] = [] }
@Generable struct DocumentGenerationHTMLStyle: Codable { var primaryColor: String = "#0f3d5e"; var accentColor: String = "#14b8a6"; var textColor: String = "#243447"; var pageBackground: String = "#f3f6f8"; var headerBackground: String = "#0f3d5e"; var headerText: String = "#ffffff"; var cardBackground: String = "#ffffff"; var cardText: String = "#243447"; var tableHeaderBackground: String = "#d9f5f1"; var tableHeaderText: String = "#123b40"; var borderColor: String = "#cbd5dc"; var linkColor: String = "#087f78"; var fontFamily: String = "system-ui, -apple-system, sans-serif"; var spacing: String = "1.5rem"; var borderRadius: String = "12px"; var boxShadow: String = "0 2px 10px rgba(0,0,0,.08)"; var padding: String = "1rem"; var margin: String = "1rem" }
@Generable struct DocumentGenerationHTMLCard: Codable { var heading: String; var body: String; var linkText: String = ""; var linkURL: String = "" }
@Generable struct DocumentGenerationHTMLContent: Codable { var navigation: [String] = []; var sections: [DocumentGenerationSection] = []; var cards: [DocumentGenerationHTMLCard] = []; var tables: [DocumentGenerationTable] = []; var footer: String = ""; var style: DocumentGenerationHTMLStyle = .init() }
@Generable struct DocumentGenerationArguments: Codable { var format: String; var filename: String; var title: String; var subtitle: String; var sections: [DocumentGenerationSection]; var columns: [String]; var rows: [[String]]; var jsonText: String; @Guide(description: "Complete XML source only, without Markdown fences or explanatory prose. Preserve the requested hierarchy exactly.") var xmlText: String; @Guide(description: "Complete Python or TypeScript source only, without Markdown fences or explanatory prose. Preserve code indentation and syntax exactly.") var sourceText: String; var artifactPaths: [String]; var tables: [DocumentGenerationTable]; var html: DocumentGenerationHTMLContent?; @Guide(description: "Structured XML fallback for comparison. Use only when xmlText is absent.") var xml: DocumentGenerationXMLContent?
    init(format: String, filename: String, title: String, subtitle: String = "", sections: [DocumentGenerationSection], columns: [String], rows: [[String]], jsonText: String, xmlText: String = "", sourceText: String = "", artifactPaths: [String], tables: [DocumentGenerationTable] = [], html: DocumentGenerationHTMLContent? = nil, xml: DocumentGenerationXMLContent? = nil) { self.format = format; self.filename = filename; self.title = title; self.subtitle = subtitle; self.sections = sections; self.columns = columns; self.rows = rows; self.jsonText = jsonText; self.xmlText = xmlText; self.sourceText = sourceText; self.artifactPaths = artifactPaths; self.tables = tables; self.html = html; self.xml = xml }
}

enum DocumentGenerationError: Error, LocalizedError { case unsafeFilename, unsupportedFormat, invalidSpec(String), tooLarge, writeFailed
    var errorDescription: String? { switch self { case .unsafeFilename: "The generated filename is unsafe."; case .unsupportedFormat: "The requested document format is unsupported."; case .invalidSpec(let v): "Document specification is invalid: \(v)"; case .tooLarge: "Generated document exceeds the local size limit."; case .writeFailed: "Unable to atomically write the generated document." } }
}

struct DocumentGenerationService {
#if DEBUG
    private static let logger = Logger(subsystem: "com.cauco.ai", category: "DocumentGeneration")
#endif
    static let maxBytes = 10_000_000
    let root: URL
    init(conversationID: UUID) throws { root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CAUCO AI/generated/\(conversationID.uuidString)"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    static func removeArtifacts(for conversationID: UUID) { let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CAUCO AI/generated/\(conversationID.uuidString)"); try? FileManager.default.removeItem(at: root) }
    func generateNarrative(_ spec: NarrativeDocumentSpec) throws -> GeneratedArtifact { guard spec.sections.count <= 32 else { throw DocumentGenerationError.invalidSpec("too many sections") }; return try write(spec.suggestedFilename, format: spec.format) { body in
        switch spec.format.lowercased() { case "txt": return ((spec.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [spec.title]) + spec.sections.flatMap { ( $0.heading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [$0.heading] ) + $0.paragraphs + $0.bullets.map { "• \($0)" } }).joined(separator: "\n\n"); case "markdown", "md": return (["# \(spec.title)"] + spec.sections.flatMap { ["## \($0.heading)"] + $0.paragraphs + $0.bullets.map { "- \($0)" } }).joined(separator: "\n\n"); default: return body } }
    }
    func generateSource(title: String, sections: [GeneratedSection], format: String, filename: String) throws -> GeneratedArtifact { let source = sections.flatMap { $0.paragraphs + $0.bullets }.joined(separator: "\n"); guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DocumentGenerationError.invalidSpec("Source content is empty") }; return try writeData(filename, format: format, data: Data(source.utf8)) }
    static func validateRawHTML(_ source: String) throws {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DocumentGenerationError.invalidSpec("HTML source is empty") }
        guard !trimmed.hasPrefix("```") && !trimmed.hasPrefix("~~~") else { throw DocumentGenerationError.invalidSpec("HTML source must not be wrapped in Markdown fences") }
        guard !trimmed.hasPrefix("{") && !trimmed.hasPrefix("[") else { throw DocumentGenerationError.invalidSpec("HTML source appears to be JSON") }
        guard trimmed.range(of: #"(?is)<html\b[^>]*>"#, options: .regularExpression) != nil,
              trimmed.range(of: #"(?is)</html\s*>"#, options: .regularExpression) != nil else { throw DocumentGenerationError.invalidSpec("HTML source is incomplete or contains prose instead of a complete HTML document") }
    }
    func generateHTML(title: String, subtitle: String, content: DocumentGenerationHTMLContent, filename: String) throws -> GeneratedArtifact {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DocumentGenerationError.invalidSpec("HTML title is empty") }
        let style = content.style
        let primary = resolveColor(style.primaryColor, property: "primaryColor", fallback: "#1f4b73")
        let accent = resolveColor(style.accentColor, property: "accentColor", fallback: "#e8f1f8")
        let text = resolveColor(style.textColor, property: "textColor", fallback: "#243447")
        let pageBackground = resolveColor(style.pageBackground, property: "pageBackground", fallback: "#f3f6f8")
        let headerBackground = resolveColor(style.headerBackground, property: "headerBackground", fallback: "#0f3d5e")
        let headerText = resolveColor(style.headerText, property: "headerText", fallback: "#ffffff")
        let cardBackground = resolveColor(style.cardBackground, property: "cardBackground", fallback: "#ffffff")
        let cardText = resolveColor(style.cardText, property: "cardText", fallback: "#243447")
        let tableHeaderBackground = resolveColor(style.tableHeaderBackground, property: "tableHeaderBackground", fallback: "#d9f5f1")
        let tableHeaderText = resolveColor(style.tableHeaderText, property: "tableHeaderText", fallback: "#123b40")
        let borderColor = resolveColor(style.borderColor, property: "borderColor", fallback: "#cbd5dc")
        let linkColor = resolveColor(style.linkColor, property: "linkColor", fallback: "#087f78")
        let spacing = resolveLength(style.spacing, property: "spacing", fallback: "1.5rem")
        let radius = resolveLength(style.borderRadius, property: "borderRadius", fallback: "12px")
        let padding = resolveLength(style.padding, property: "padding", fallback: "1rem")
        let margin = resolveLength(style.margin, property: "margin", fallback: "1rem")
        let shadow = resolveShadow(style.boxShadow, fallback: "0 2px 10px rgba(0,0,0,.08)")
        let font = resolveFont(style.fontFamily, fallback: "system-ui, -apple-system, sans-serif")
        let generatedSections = content.sections.map { GeneratedSection(heading: $0.heading, paragraphs: $0.paragraphs, bullets: $0.bullets, tables: $0.tables.map { GeneratedTable(columns: $0.columns, rows: $0.rows, alignments: $0.alignments) }) }
        let generatedTables = content.tables.map { GeneratedTable(columns: $0.columns, rows: $0.rows, alignments: $0.alignments) }
        func table(_ value: GeneratedTable) throws -> String { guard !value.columns.isEmpty, value.rows.allSatisfy({ $0.count == value.columns.count }) else { throw DocumentGenerationError.invalidSpec("HTML table shape") }; return "<table><thead><tr>" + value.columns.map { "<th>\(escape($0))</th>" }.joined() + "</tr></thead><tbody>" + value.rows.map { "<tr>" + $0.map { "<td>\(escape($0))</td>" }.joined() + "</tr>" }.joined() + "</tbody></table>" }
        func section(_ value: DocumentGenerationSection, index: Int) throws -> String { var result = "<section id=\"section-\(index)\"><h2>\(escape(value.heading))</h2>"; result += value.paragraphs.map { "<p>\(escape($0))</p>" }.joined(); if !value.bullets.isEmpty { result += "<ul>" + value.bullets.map { "<li>\(escape($0))</li>" }.joined() + "</ul>" }; if !value.cards.isEmpty { result += "<div class=\"card-grid\">" + value.cards.map { "<article class=\"card\"><h3>\(escape($0.heading))</h3><p>\(escape($0.body))</p></article>" }.joined() + "</div>" }; for item in value.tables { result += try table(GeneratedTable(columns: item.columns, rows: item.rows, alignments: item.alignments)) }; return result + "</section>" }
        let nav = content.navigation.isEmpty ? "" : "<nav aria-label=\"Primary\"><ul>" + content.navigation.enumerated().compactMap { index, item in index < generatedSections.count ? "<li><a href=\"#section-\(index)\">\(escape(item))</a></li>" : nil }.joined() + "</ul></nav>"
        let cards = content.cards.isEmpty ? "" : "<section class=\"card-grid\"><h2>Services</h2>" + content.cards.map { card in "<article class=\"card\"><h3>\(escape(card.heading))</h3><p>\(escape(card.body))</p></article>" }.joined() + "</section>"
        let body = "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><title>\(escape(title))</title><style>:root{--primary:\(primary);--accent:\(accent);--text:\(text);--space:\(spacing)}*{box-sizing:border-box}body{margin:0;color:var(--text);font-family:\(font);line-height:1.6;background:\(pageBackground)}header,main,footer{max-width:1120px;margin:auto;padding:\(padding)}header{margin:\(margin) auto;background:\(headerBackground);color:\(headerText);border-bottom:4px solid var(--primary);border-radius:\(radius);box-shadow:\(shadow)}nav ul{display:flex;gap:1rem;flex-wrap:wrap;list-style:none;padding:0}a{color:\(linkColor)}section{margin:var(--space) 0}.card-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(220px,1fr));gap:var(--space)}.card{padding:\(padding);background:var(--accent);border-radius:\(radius);box-shadow:\(shadow)}table{width:100%;border-collapse:collapse;display:block;overflow-x:auto}th,td{text-align:left;padding:.75rem;border-bottom:1px solid #ccd6df}th{background:var(--accent)}@media(max-width:600px){header,main,footer{padding:1rem}h1{font-size:1.8rem}}</style></head><body><header><h1>\(escape(title))</h1>\(subtitle.isEmpty ? "" : "<p>\(escape(subtitle))</p>")\(nav)</header><main>\(try content.sections.enumerated().map { try section($0.element, index: $0.offset) }.joined())\(cards)\(try generatedTables.map(table).joined())</main><footer>\(escape(content.footer))</footer></body></html>"
        let data = Data(body.utf8); guard !body.contains("<script") && body.range(of: #"<(link|img|iframe|object|embed)\b"#, options: [.regularExpression, ]) == nil else { throw DocumentGenerationError.invalidSpec("unsafe HTML output") }; return try writeData(filename, format: "html", data: data)
    }
    func generateTable(_ spec: TabularDocumentSpec) throws -> GeneratedArtifact { guard !spec.columns.isEmpty, spec.rows.count <= 10_000, spec.rows.allSatisfy({ $0.count == spec.columns.count }) else { throw DocumentGenerationError.invalidSpec("table shape") }; return try write(spec.suggestedFilename, format: spec.format) { _ in let sep = spec.format.lowercased() == "tsv" ? "\t" : ","; return ([spec.columns] + spec.rows).map { $0.map { escapeDelimited($0, separator: sep) }.joined(separator: sep) }.joined(separator: "\n") + "\n" } }
    func generateJSON(_ spec: StructuredDocumentSpec) throws -> GeneratedArtifact { guard spec.format.lowercased() == "json" else { throw DocumentGenerationError.unsupportedFormat }; let object = spec.value.reduce(into: [String: Any]()) { $0[$1.key] = jsonObject($1.value) }; let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]); return try writeData(spec.suggestedFilename, format: "json", data: data) }
    func generateXML(title: String, sections: [GeneratedSection], filename: String) throws -> GeneratedArtifact { let body = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><document><title>\(escape(title))</title>\(sections.map { "<section><heading>\(escape($0.heading))</heading>\($0.paragraphs.map { "<paragraph>\(escape($0))</paragraph>" }.joined())</section>" }.joined())</document>"; return try writeData(filename, format: "xml", data: Data(body.utf8)) }
    func generateXMLText(_ source: String, filename: String) throws -> GeneratedArtifact { guard let data = source.data(using: .utf8) else { throw DocumentGenerationError.invalidSpec("XML source is not valid UTF-8") }; return try writeData(filename, format: "xml", data: data) }
    func generateXML(_ content: DocumentGenerationXMLContent, filename: String) throws -> GeneratedArtifact {
        func validName(_ value: String) -> Bool { value.range(of: #"^[A-Za-z_][A-Za-z0-9_.:-]*$"#, options: .regularExpression) != nil }
        guard validName(content.rootName), content.nodes.count <= 10_000 else { throw DocumentGenerationError.invalidSpec("XML root name or node count") }
        guard content.nodes.first?.depth == nil || content.nodes.first?.depth == 1 else { throw DocumentGenerationError.invalidSpec("XML first element depth must be 1") }
        guard !content.nodes.contains(where: { $0.depth < 1 }) else { throw DocumentGenerationError.invalidSpec("XML element depth must be at least 1") }
        guard content.nodes.enumerated().dropFirst().allSatisfy({ $0.element.depth <= content.nodes[$0.offset - 1].depth + 1 }) else { throw DocumentGenerationError.invalidSpec("XML depth sequence skips a level") }
        #if DEBUG
        Self.logger.debug("XML_VALIDATE rootName=\(content.rootName, privacy: .public) rootAttributeCount=\(content.rootAttributes.count, privacy: .public) rootAttributeNames=\(content.rootAttributes.map(\.name).joined(separator: ","), privacy: .public) namespaceCount=\(content.namespaceDeclarations.count, privacy: .public) namespaceNames=\(content.namespaceDeclarations.map(\.name).joined(separator: ","), privacy: .public) nodeCount=\(content.nodes.count, privacy: .public)")
        for attribute in content.rootAttributes { Self.logger.debug("XML_VALIDATE rootAttributeName=\(attribute.name, privacy: .public) validName=\(validName(attribute.name), privacy: .public)") }
        for declaration in content.namespaceDeclarations { Self.logger.debug("XML_VALIDATE namespaceName=\(declaration.name, privacy: .public) validName=\(validName(declaration.name), privacy: .public) namespaceConventionValid=\(declaration.name == "xmlns" || declaration.name.hasPrefix("xmlns:"), privacy: .public)") }
        for (index, node) in content.nodes.enumerated() { Self.logger.debug("XML_VALIDATE nodeIndex=\(index, privacy: .public) elementName=\(node.name, privacy: .public) depth=\(node.depth, privacy: .public) attributeNames=\(node.attributes.map(\.name).joined(separator: ","), privacy: .public) isEmpty=\(node.isEmpty, privacy: .public)") }
        #endif
        guard !content.nodes.contains(where: { !validName($0.name) }) else { throw DocumentGenerationError.invalidSpec("Invalid XML element name") }
        guard content.nodes.allSatisfy({ node in node.attributes.allSatisfy { validName($0.name) } && Set(node.attributes.map(\.name)).count == node.attributes.count }) else { throw DocumentGenerationError.invalidSpec("duplicate or invalid XML node attribute") }
        let allAttributes = content.rootAttributes + content.namespaceDeclarations
        guard allAttributes.allSatisfy({ validName($0.name) }), content.namespaceDeclarations.allSatisfy({ $0.name == "xmlns" || $0.name.hasPrefix("xmlns:") }) else { throw DocumentGenerationError.invalidSpec("XML attribute or namespace name") }
        guard Set(allAttributes.map(\.name)).count == allAttributes.count else { throw DocumentGenerationError.invalidSpec("duplicate XML attribute or namespace declaration") }
        guard !allAttributes.contains(where: { $0.name == "DOCTYPE" || $0.name == "ENTITY" }) else { throw DocumentGenerationError.invalidSpec("XML external declarations are not allowed") }
        let declaredPrefixes = Set(content.namespaceDeclarations.compactMap { $0.name == "xmlns" ? "" : String($0.name.dropFirst(6)) } + ["xml"])
        let qualifiedNames = [content.rootName] + content.nodes.map(\.name)
        guard qualifiedNames.allSatisfy({ name in name.split(separator: ":", maxSplits: 1).count == 1 || declaredPrefixes.contains(String(name.split(separator: ":", maxSplits: 1)[0])) }) else { throw DocumentGenerationError.invalidSpec("Invalid XML namespace prefix") }
        func attrs(_ values: [DocumentGenerationXMLAttribute]) -> String { values.sorted { $0.name < $1.name }.map { " \($0.name)=\"\(escapeXMLAttribute($0.value))\"" }.joined() }
        final class Element { let node: DocumentGenerationXMLNode; var children: [Element] = []; init(_ node: DocumentGenerationXMLNode) { self.node = node } }
        var roots: [Element] = []; var stack: [(depth: Int, element: Element)] = []
        for node in content.nodes { let element = Element(node); while let last = stack.last, last.depth >= node.depth { stack.removeLast() }; if let parent = stack.last { parent.element.children.append(element) } else { roots.append(element) }; stack.append((node.depth, element)) }
        func render(_ element: Element) -> String { let body = element.node.text.isEmpty && (element.node.isEmpty || element.children.isEmpty) ? "" : escapeXMLText(element.node.text) + element.children.map(render).joined(); return body.isEmpty ? "<\(element.node.name)\(attrs(element.node.attributes))/ >".replacingOccurrences(of: "/ >", with: "/>" ) : "<\(element.node.name)\(attrs(element.node.attributes))>\(body)</\(element.node.name)>" }
        let rootAttrs = content.rootAttributes + content.namespaceDeclarations
        let body = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<\(content.rootName)\(attrs(rootAttrs))>\(roots.map(render).joined())</\(content.rootName)>"
        guard !body.contains("<!DOCTYPE") && !body.contains("<!ENTITY") else { throw DocumentGenerationError.invalidSpec("XML external declarations are not allowed") }
        return try writeData(filename, format: "xml", data: Data(body.utf8))
    }
    func generateRTF(title: String, sections: [GeneratedSection], filename: String) throws -> GeneratedArtifact { let text = ([title] + sections.flatMap { [$0.heading] + $0.paragraphs + $0.bullets.map { "• \($0)" } }).joined(separator: "\n\n"); let value = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 12)]); let data = try value.data(from: NSRange(location: 0, length: value.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]); return try writeData(filename, format: "rtf", data: data) }
    func generatePDFLegacy(_ spec: NarrativeDocumentSpec) throws -> GeneratedArtifact { guard spec.format.lowercased() == "pdf" else { throw DocumentGenerationError.unsupportedFormat }; let url = root.appendingPathComponent(spec.suggestedFilename); guard safe(url.lastPathComponent, ext: ".pdf") else { throw DocumentGenerationError.unsafeFilename }; var box = CGRect(x: 0, y: 0, width: 612, height: 792); let ctx = CGContext(consumer: CGDataConsumer(url: url as CFURL)!, mediaBox: &box, nil)!; ctx.beginPage(mediaBox: &box); ctx.endPage(); ctx.closePDF(); let data = try Data(contentsOf: url); return GeneratedArtifact(id: UUID(), displayFilename: spec.suggestedFilename, format: "pdf", byteCount: data.count, createdAt: .now, localPath: url.path, status: "verified") }
    func generatePDF(_ spec: NarrativeDocumentSpec) throws -> GeneratedArtifact {
        guard spec.format.lowercased() == "pdf" else { throw DocumentGenerationError.unsupportedFormat }
        guard safe(spec.suggestedFilename, ext: ".pdf") else { throw DocumentGenerationError.unsafeFilename }
        let url = root.appendingPathComponent(spec.suggestedFilename)
        let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
        let margin: CGFloat = 54
        let contentWidth = page.width - margin * 2
        let consumer = CGDataConsumer(url: url as CFURL)!
        let context = CGContext(consumer: consumer, mediaBox: nil, nil)!
        var pageNumber = 0
        var y: CGFloat = 0
        var firstPage = true
        func beginPage() { if !firstPage { context.endPage() }; pageNumber += 1; context.beginPage(mediaBox: nil); y = page.height - margin; firstPage = false }
        func finish() { context.setFillColor(NSColor.darkGray.cgColor); let value = "Page \(pageNumber)"; let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.darkGray])); context.textPosition = CGPoint(x: page.width - margin - CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)), y: 26); CTLineDraw(line, context) }
        func draw(_ text: String, font: NSFont, color: NSColor = .black, spacing: CGFloat = 6) {
            let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
            let framesetter = CTFramesetterCreateWithAttributedString(attributed)
            let range = CFRange(location: 0, length: attributed.length)
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, range, nil, CGSize(width: contentWidth, height: .greatestFiniteMagnitude), nil)
            let height = max(ceil(suggested.height), font.pointSize + spacing)
            if y - height < margin + 28 { finish(); beginPage() }
            let path = CGPath(rect: CGRect(x: margin, y: y - height, width: contentWidth, height: height), transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, range, path, nil); CTFrameDraw(frame, context); y -= height + spacing
        }
        func table(_ table: GeneratedTable) {
            guard !table.columns.isEmpty else { return }
            let fontSize: CGFloat = 9; let padding: CGFloat = 6; let font = NSFont.systemFont(ofSize: fontSize)
            func inferred(_ value: String, index: Int) -> String { if index < table.alignments.count { return table.alignments[index].lowercased() }; let header = table.columns[index].lowercased(); let numericHeader = header.contains("amount") || header.contains("price") || header.contains("cost") || header.contains("revenue") || header.contains("total") || header.contains("score") || header.contains("percent") || header.contains("%") || header.contains("eur") || header.contains("usd"); return (numericHeader || Double(value.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "€", with: "").trimmingCharacters(in: .whitespaces)) != nil) ? "right" : "left" }
            let weights = table.columns.indices.map { index in CGFloat(max(8, ([table.columns[index]] + table.rows.map { $0.indices.contains(index) ? $0[index] : "" }).map(\.count).max() ?? 8)) }; let totalWeight = weights.reduce(0, +); let widths = weights.map { contentWidth * $0 / totalWeight }
            func rowHeight(_ values: [String]) -> CGFloat { values.indices.map { index in let width = widths[index] - padding * 2; let attributed = NSAttributedString(string: values[index], attributes: [.font: font]); let suggested = CTFramesetterSuggestFrameSizeWithConstraints(CTFramesetterCreateWithAttributedString(attributed), CFRange(location: 0, length: attributed.length), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil); return max(22, ceil(suggested.height) + padding * 2) }.max() ?? 22 }
            func drawRow(_ values: [String], header: Bool) { let height = rowHeight(values); if y - height < margin + 28 { finish(); beginPage(); drawRow(table.columns, header: true) }; let rect = CGRect(x: margin, y: y - height, width: contentWidth, height: height); context.setFillColor((header ? NSColor(calibratedWhite: 0.88, alpha: 1) : .white).cgColor); context.fill(rect); context.setStrokeColor(NSColor(calibratedWhite: 0.72, alpha: 1).cgColor); context.stroke(rect); var x = margin; for index in values.indices { let cell = CGRect(x: x, y: y - height, width: widths[index], height: height); context.stroke(cell); let alignment: NSTextAlignment = inferred(values[index], index: index) == "right" ? .right : (inferred(values[index], index: index) == "center" ? .center : .left); let paragraph = NSMutableParagraphStyle(); paragraph.alignment = alignment; let value = values[index]; let attributed = NSAttributedString(string: value, attributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: header ? .semibold : .regular), .foregroundColor: NSColor.black, .paragraphStyle: paragraph]); let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributed), CFRange(location: 0, length: attributed.length), CGPath(rect: cell.insetBy(dx: padding, dy: padding), transform: nil), nil); CTFrameDraw(frame, context); x += widths[index] }; y -= height }
            let smallTableHeight = rowHeight(table.columns) + table.rows.reduce(CGFloat(0)) { $0 + rowHeight($1) } + 8; if y - smallTableHeight < margin + 28 && y < page.height - margin - 40 { finish(); beginPage() }; drawRow(table.columns, header: true); for values in table.rows { drawRow(values, header: false) }; y -= 8
        }
        beginPage()
        if !spec.title.isEmpty { draw(spec.title, font: NSFont.systemFont(ofSize: 24, weight: .bold), color: .black, spacing: 8) }
        if !spec.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draw(spec.subtitle, font: NSFont.systemFont(ofSize: 13), color: .darkGray, spacing: 16) }
        for section in spec.sections { if !section.heading.isEmpty { draw(section.heading, font: NSFont.systemFont(ofSize: 15, weight: .semibold), color: NSColor(calibratedRed: 0.12, green: 0.25, blue: 0.42, alpha: 1), spacing: 8) }; for paragraph in section.paragraphs { draw(paragraph, font: NSFont.systemFont(ofSize: 11), spacing: 7) }; for bullet in section.bullets { draw("•  \(bullet)", font: NSFont.systemFont(ofSize: 11), spacing: 4) }; for tableValue in section.tables { table(tableValue) } }
        for tableValue in spec.tables { table(tableValue) }
        finish(); context.endPage(); context.closePDF()
        let data = try Data(contentsOf: url); guard data.count <= Self.maxBytes else { try? FileManager.default.removeItem(at: url); throw DocumentGenerationError.tooLarge }
        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0, (0..<pdf.pageCount).allSatisfy({ pdf.page(at: $0) != nil }), pdf.page(at: 0)?.string?.isEmpty == false else { try? FileManager.default.removeItem(at: url); throw DocumentGenerationError.invalidSpec("PDF failed PDFKit validation") }
        return GeneratedArtifact(id: UUID(), displayFilename: spec.suggestedFilename, format: "pdf", byteCount: data.count, createdAt: .now, localPath: url.path, status: "verified")
    }
    func zip(_ artifacts: [GeneratedArtifact], filename: String) throws -> GeneratedArtifact { guard safe(filename, ext: ".zip") else { throw DocumentGenerationError.unsafeFilename }; let url = root.appendingPathComponent(filename); let archive = try Archive(url: url, accessMode: .create); for artifact in artifacts { try archive.addEntry(with: artifact.displayFilename, fileURL: URL(fileURLWithPath: artifact.localPath), compressionMethod: .deflate) }; return GeneratedArtifact(id: UUID(), displayFilename: filename, format: "zip", byteCount: (try Data(contentsOf: url)).count, createdAt: .now, localPath: url.path, status: "verified") }
    private func write(_ filename: String, format: String, _ body: (String) -> String) throws -> GeneratedArtifact { try writeData(filename, format: format, data: Data(body("").utf8)) }
    private func writeData(_ filename: String, format: String, data: Data) throws -> GeneratedArtifact { guard filename.isEmpty == false, !filename.contains(".."), !filename.contains("/"), !filename.contains("\\") else { throw DocumentGenerationError.unsafeFilename }; guard data.count <= Self.maxBytes else { throw DocumentGenerationError.tooLarge }; if format.lowercased() == "xml" { guard !Self.containsForbiddenXMLDeclaration(data) else { throw DocumentGenerationError.invalidSpec("XML DTD and ENTITY declarations are not allowed") }; let delegate = GeneratedXMLValidationDelegate(); let parser = XMLParser(data: data); parser.delegate = delegate; parser.shouldProcessNamespaces = true; parser.shouldResolveExternalEntities = false; guard parser.parse(), !delegate.forbiddenDeclaration else { throw DocumentGenerationError.invalidSpec(delegate.detail.isEmpty ? (parser.parserError?.localizedDescription ?? "malformed XML") : delegate.detail) } }; let url = root.appendingPathComponent(filename).standardizedFileURL; guard url.path.hasPrefix(root.standardizedFileURL.path + "/") else { throw DocumentGenerationError.unsafeFilename }; let temp = root.appendingPathComponent(".\(UUID().uuidString).tmp"); let parent = url.deletingLastPathComponent(); let destinationExists = FileManager.default.fileExists(atPath: url.path); let parentExists = FileManager.default.fileExists(atPath: parent.path); let parentWritable = FileManager.default.isWritableFile(atPath: parent.path); Self.logger.debug("ATOMIC_WRITE_BEGIN filename=\(filename, privacy: .public) destinationExists=\(destinationExists, privacy: .public) parentExists=\(parentExists, privacy: .public) parentWritable=\(parentWritable, privacy: .public)"); do { do { try data.write(to: temp, options: .atomic) } catch { Self.logger.error("ATOMIC_WRITE_FAILED operation=temp-write filename=\(filename, privacy: .public) domain=\((error as NSError).domain, privacy: .public) code=\((error as NSError).code, privacy: .public) description=\(Self.sanitizedErrorDescription(error), privacy: .public) destinationExists=\(FileManager.default.fileExists(atPath: url.path), privacy: .public)"); throw DocumentGenerationError.writeFailed }; do { try FileManager.default.moveItem(at: temp, to: url) } catch { Self.logger.error("ATOMIC_WRITE_FAILED operation=final-move filename=\(filename, privacy: .public) domain=\((error as NSError).domain, privacy: .public) code=\((error as NSError).code, privacy: .public) description=\(Self.sanitizedErrorDescription(error), privacy: .public) destinationExists=\(FileManager.default.fileExists(atPath: url.path), privacy: .public)"); throw DocumentGenerationError.writeFailed } } catch { try? FileManager.default.removeItem(at: temp); throw error }; Self.logger.debug("ATOMIC_WRITE_COMPLETE filename=\(filename, privacy: .public) bytes=\(data.count, privacy: .public)"); return GeneratedArtifact(id: UUID(), displayFilename: filename, format: format.lowercased(), byteCount: data.count, createdAt: .now, localPath: url.path, status: "verified") }
    private static func sanitizedErrorDescription(_ error: Error) -> String { error.localizedDescription.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "<user-home>") }
    private static func containsForbiddenXMLDeclaration(_ data: Data) -> Bool {
        guard let source = String(data: data, encoding: .utf8) else { return false }
        var index = source.startIndex
        var mode = 0 // 0 normal, 1 comment, 2 CDATA
        while index < source.endIndex {
            if mode == 1 {
                if source[index...].hasPrefix("-->") { mode = 0; index = source.index(index, offsetBy: 3); continue }
                index = source.index(after: index); continue
            }
            if mode == 2 {
                if source[index...].hasPrefix("]]>") { mode = 0; index = source.index(index, offsetBy: 3); continue }
                index = source.index(after: index); continue
            }
            if source[index...].hasPrefix("<!--") { mode = 1; index = source.index(index, offsetBy: 4); continue }
            if source[index...].hasPrefix("<![CDATA[") { mode = 2; index = source.index(index, offsetBy: 9); continue }
            if source[index...].hasPrefix("<!DOCTYPE") || source[index...].hasPrefix("<!ENTITY") { return true }
            index = source.index(after: index)
        }
        return false
    }
    private func resolveColor(_ raw: String, property: String, fallback: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let names = ["dark blue":"#1f4b73", "azul oscuro":"#1f4b73", "tummansininen":"#1f4b73", "turquoise":"#14b8a6", "turquesa":"#14b8a6", "light gray":"#e5e7eb", "gris claro":"#e5e7eb", "vaaleanharmaa":"#e5e7eb"]
        if let resolved = names[value] {
#if DEBUG
            print("HTML style resolved property=\(property) supplied=\(raw)")
#endif
            return resolved
        }
        if value.contains("url(") || value.contains(";") || value.contains("<") || value.contains(">") || value.contains("{") { return styleFallback(property, raw, fallback) }
        let pattern = #"^(#[0-9a-f]{3,8}|[a-z]+|rgb\([0-9 ,.%]+\)|rgba\([0-9 ,.]+\))$"#
        if value.range(of: pattern, options: .regularExpression) != nil { return value }
#if DEBUG
        print("HTML style defaulted property=\(property) supplied=\(raw)")
#endif
        return fallback
    }
    private func resolveLength(_ raw: String, property: String, fallback: String) -> String { let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); return value.range(of: #"^[0-9.]+(px|rem|em|%|vw|vh)$"#, options: .regularExpression) != nil && !value.contains("url(") && !value.contains(";") ? value : styleFallback(property, raw, fallback) }
    private func resolveShadow(_ raw: String, fallback: String) -> String { let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); return value.range(of: #"^[0-9.]+(px|rem|em) [0-9.]+(px|rem|em) [0-9.]+(px|rem|em)( [0-9.]+(px|rem|em))? (#[0-9a-f]{3,8}|[a-z]+|rgba\([0-9 ,.]+\))$"#, options: .regularExpression) != nil && !value.contains("url(") && !value.contains(";") ? value : styleFallback("boxShadow", raw, fallback) }
    private func resolveFont(_ raw: String, fallback: String) -> String { let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(); let natural: [String: String] = ["modern":"system-ui, -apple-system, sans-serif", "professional":"system-ui, -apple-system, sans-serif", "serif":"Georgia, serif", "sans serif":"system-ui, -apple-system, sans-serif", "sans-serif":"system-ui, -apple-system, sans-serif", "monospace":"ui-monospace, SFMono-Regular, Menlo, monospace"]; if let resolved = natural[value] { return resolved }; return value.range(of: #"^[a-z][a-z0-9 ,.'-]*$"#, options: .regularExpression) != nil && !value.contains("url(") && !value.contains(";") ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : styleFallback("fontFamily", raw, fallback) }
    private func styleFallback(_ property: String, _ supplied: String, _ fallback: String) -> String { #if DEBUG
        print("HTML style fallback property=\(property) supplied=\(supplied) reason=untrusted-or-unrecognized decorative value")
#endif
        return fallback
    }
    private func escape(_ value: String) -> String { value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;") }
    private func escapeXMLText(_ value: String) -> String { escape(value).replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;") }
    private func escapeXMLAttribute(_ value: String) -> String { escapeXMLText(value).replacingOccurrences(of: "\r", with: "&#13;").replacingOccurrences(of: "\n", with: "&#10;") }
    private func escapeAttribute(_ value: String) -> String { escape(value).replacingOccurrences(of: "\"", with: "&quot;") }
    private func slug(_ value: String) -> String { value.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") { $0.append($1) } }
    private func safe(_ filename: String, ext: String) -> Bool { filename.lowercased().hasSuffix(ext) && !filename.contains("..") && !filename.contains("/") && !filename.contains("\\") }
    private func wrap(_ value: String, width: Int) -> [String] { value.split(separator: " ", omittingEmptySubsequences: false).reduce(into: [""]) { if ($0.last!.count + $1.count + 1) > width { $0.append(String($1)) } else { $0[$0.count - 1] += ($0.last!.isEmpty ? "" : " ") + $1 } } }
    private func escapeDelimited(_ value: String, separator: String) -> String { value.contains(separator) || value.contains("\n") || value.contains("\"") ? "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\"" : value }
    private func jsonObject(_ value: JSONValue) -> Any { switch value { case .string(let v): v; case .number(let v): v; case .bool(let v): v; case .null: NSNull(); case .object(let v): v.mapValues(jsonObject); case .array(let v): v.map(jsonObject) } }
    static func scalarObject(from document: ScalarJSONDocument) throws -> [String: JSONValue] { var result: [String: JSONValue] = [:]; for property in document.strings { try insertScalar(property.key, value: .string(property.value), into: &result) }; for property in document.integers { try insertScalar(property.key, value: .number(Double(property.value)), into: &result) }; for property in document.booleans { try insertScalar(property.key, value: .bool(property.value), into: &result) }; return result }
    private static func insertScalar(_ key: String, value: JSONValue, into result: inout [String: JSONValue]) throws { guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DocumentGenerationError.invalidSpec("JSON property name") }; guard result[key] == nil else { throw DocumentGenerationError.invalidSpec("Duplicate JSON property name") }; result[key] = value }
}
