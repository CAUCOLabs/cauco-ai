import Foundation
import SQLite3

struct IndexedFragment: Equatable, Identifiable {
    let id: Int64
    let conversationID: UUID
    let documentID: UUID
    let filename: String
    let sourcePath: String?
    let fragmentIndex: Int
    let content: String
    let relevanceScore: Double

    init(id: Int64, conversationID: UUID, documentID: UUID, filename: String, sourcePath: String?, fragmentIndex: Int, content: String, relevanceScore: Double = 0) {
        self.id = id; self.conversationID = conversationID; self.documentID = documentID; self.filename = filename; self.sourcePath = sourcePath; self.fragmentIndex = fragmentIndex; self.content = content; self.relevanceScore = relevanceScore
    }
}

final class DocumentIndexService {
    private let db: OpaquePointer
    private let chunkSize = 3_000

    init(url: URL = DocumentIndexService.defaultURL()) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else { throw NSError(domain: "DocumentIndex", code: 1) }
        db = handle
        try execute("PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; CREATE TABLE IF NOT EXISTS fragments (id INTEGER PRIMARY KEY, conversation_id TEXT NOT NULL, document_id TEXT NOT NULL, filename TEXT NOT NULL, source_path TEXT, fragment_index INTEGER NOT NULL, content TEXT NOT NULL); CREATE INDEX IF NOT EXISTS fragments_conversation ON fragments(conversation_id); CREATE VIRTUAL TABLE IF NOT EXISTS fragments_fts USING fts5(filename, source_path, content, content='fragments', content_rowid='id');")
    }
    deinit { sqlite3_close(db) }
    static func defaultURL() -> URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CAUCO AI/document-index.sqlite") }

    func index(_ attachment: ChatAttachment, conversationID: UUID) throws {
        try remove(documentID: attachment.id, conversationID: conversationID)
        if let sourcePath = attachment.archivePath, LocalProjectWorkspace.isExcludedPath(sourcePath) { return }
        let chunks = Self.chunk(attachment.content, size: chunkSize)
        for (index, chunk) in chunks.enumerated() {
            try insert(conversationID: conversationID, documentID: attachment.id, filename: attachment.filename, sourcePath: attachment.archivePath, fragmentIndex: index, content: chunk)
        }
        try execute("INSERT INTO fragments_fts(rowid, filename, source_path, content) SELECT id, filename, COALESCE(source_path, ''), content FROM fragments WHERE conversation_id = '\(escape(conversationID.uuidString))' AND document_id = '\(escape(attachment.id.uuidString))';")
    }
    func remove(documentID: UUID, conversationID: UUID) throws { try execute("DELETE FROM fragments_fts WHERE rowid IN (SELECT id FROM fragments WHERE conversation_id='\(escape(conversationID.uuidString))' AND document_id='\(escape(documentID.uuidString))'); DELETE FROM fragments WHERE conversation_id='\(escape(conversationID.uuidString))' AND document_id='\(escape(documentID.uuidString))';") }
    func removeConversation(_ conversationID: UUID) throws { try execute("DELETE FROM fragments_fts WHERE rowid IN (SELECT id FROM fragments WHERE conversation_id='\(escape(conversationID.uuidString))'); DELETE FROM fragments WHERE conversation_id='\(escape(conversationID.uuidString))';") }
    func replaceProject(_ attachments: [(ProjectFile, ChatAttachment)], projectID: UUID) throws {
        try execute("BEGIN IMMEDIATE TRANSACTION;")
        do {
            try removeConversation(projectID)
            for (file, attachment) in attachments where !LocalProjectWorkspace.isExcludedPath(file.relativePath) {
                let value = ChatAttachment(id: attachment.id, filename: file.relativePath, contentType: attachment.contentType, content: attachment.content, archivePath: file.relativePath)
                for (index, chunk) in Self.chunk(value.content, size: chunkSize).enumerated() { try insert(conversationID: projectID, documentID: value.id, filename: value.filename, sourcePath: value.archivePath, fragmentIndex: index, content: chunk) }
                try execute("INSERT INTO fragments_fts(rowid, filename, source_path, content) SELECT id, filename, COALESCE(source_path, ''), content FROM fragments WHERE conversation_id = '\(escape(projectID.uuidString))' AND document_id = '\(escape(value.id.uuidString))';")
            }
            try execute("COMMIT;")
        } catch { try? execute("ROLLBACK;"); throw error }
    }
    enum ProjectFileRole: String { case production, test, fixture, documentation, configuration, other }
    static func role(for path: String) -> ProjectFileRole {
        let lower = path.lowercased()
        let components = lower.split(separator: "/").map(String.init)
        if components.contains(where: { ["fixture", "fixtures"].contains($0) }) { return .fixture }
        let filename = components.last ?? lower
        if components.contains(where: { ["test", "tests"].contains($0) }) || filename.hasSuffix("tests.swift") || filename.hasSuffix("test.swift") || filename.hasSuffix("_spec.swift") || filename.hasSuffix("_test.py") { return .test }
        if lower.hasSuffix(".md") || lower.hasSuffix(".rst") || lower.hasSuffix(".txt") { return .documentation }
        if ["json", "yaml", "yml", "toml", "plist", "xml"].contains(URL(fileURLWithPath: lower).pathExtension) { return .configuration }
        return .production
    }

    func search(_ query: String, conversationID: UUID, limit: Int = 8, productionFirst: Bool = false, maxFragmentsPerFile: Int = 2) throws -> [IndexedFragment] {
        let sql = "SELECT f.id,f.conversation_id,f.document_id,f.filename,f.source_path,f.fragment_index,f.content,x.rank FROM fragments_fts x JOIN fragments f ON f.id=x.rowid WHERE f.conversation_id=? AND (f.source_path IS NULL OR (f.source_path NOT LIKE '_local/%' AND f.source_path NOT LIKE '%/_local/%')) AND fragments_fts MATCH ? ORDER BY rank LIMIT ?;"
        var stmt: OpaquePointer?; guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw error() }; defer { sqlite3_finalize(stmt) }
        let match = Self.effectiveFTSQuery(query)
        bind(stmt, 1, conversationID.uuidString); bind(stmt, 2, match); sqlite3_bind_int(stmt, 3, Int32(productionFirst ? max(limit * 8, 128) : limit))
        var result: [IndexedFragment] = []
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { throw error() }
            result.append(IndexedFragment(id: sqlite3_column_int64(stmt, 0), conversationID: UUID(uuidString: text(stmt, 1))!, documentID: UUID(uuidString: text(stmt, 2))!, filename: text(stmt, 3), sourcePath: sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil : text(stmt, 4), fragmentIndex: Int(sqlite3_column_int(stmt, 5)), content: text(stmt, 6), relevanceScore: sqlite3_column_double(stmt, 7)))
        }
        let ordered = productionFirst
            ? result.sorted { lhs, rhs in
                let leftRole = Self.role(for: lhs.sourcePath ?? lhs.filename)
                let rightRole = Self.role(for: rhs.sourcePath ?? rhs.filename)
                if leftRole != rightRole { return leftRole == .production && rightRole != .production }
                return lhs.relevanceScore < rhs.relevanceScore
            }
            : result
        var counts: [String: Int] = [:]
        return ordered.filter { fragment in
            let key = fragment.sourcePath ?? fragment.filename
            let count = counts[key, default: 0]
            guard count < maxFragmentsPerFile else { return false }
            counts[key] = count + 1
            return true
        }
    }
    /// Converts prose into an OR query. FTS tokenization remains responsible for
    /// matching Unicode words and identifier components (including '-' and '_').
    /// Quoting each token prevents punctuation in a question from becoming FTS syntax.
    static func effectiveFTSQuery(_ query: String) -> String {
        let tokens = query.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-" )).inverted)
            .filter { $0.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) }
            .filter { $0.count >= 2 }
        let normalized = tokens.map { $0.lowercased() }
        let unique = Array(NSOrderedSet(array: normalized)) as? [String] ?? []
        let identifiers = unique.filter { $0.contains("_") || $0.contains("-") || $0 == $0.uppercased() }
        let selected = identifiers.isEmpty ? unique : identifiers.flatMap { value in
            [value] + value.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
        }
        return selected.flatMap { value in
            [value] + value.split(whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
        }.filter { $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" } }
            .joined(separator: " OR ")
    }
    static func chunk(_ text: String, size: Int) -> [String] { var result: [String] = []; var start = text.startIndex; while start < text.endIndex { let end = text.index(start, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex; result.append(String(text[start..<end])); start = end }; return result }
    private func insert(conversationID: UUID, documentID: UUID, filename: String, sourcePath: String?, fragmentIndex: Int, content: String) throws { var stmt: OpaquePointer?; let sql = "INSERT INTO fragments(conversation_id,document_id,filename,source_path,fragment_index,content) VALUES(?,?,?,?,?,?);"; guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw error() }; defer { sqlite3_finalize(stmt) }; bind(stmt,1,conversationID.uuidString); bind(stmt,2,documentID.uuidString); bind(stmt,3,filename); if let sourcePath { bind(stmt,4,sourcePath) } else { sqlite3_bind_null(stmt,4) }; sqlite3_bind_int(stmt,5,Int32(fragmentIndex)); bind(stmt,6,content); guard sqlite3_step(stmt) == SQLITE_DONE else { throw error() } }
    private func execute(_ sql: String) throws { guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() } }
    private func bind(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) { sqlite3_bind_text(stmt,index,value,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self)) }
    private func text(_ stmt: OpaquePointer?, _ index: Int32) -> String { String(cString: sqlite3_column_text(stmt,index)) }
    private func escape(_ value: String) -> String { value.replacingOccurrences(of: "'", with: "''") }
    private func error() -> NSError { NSError(domain: "DocumentIndex", code: Int(sqlite3_errcode(db)), userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))]) }
}
