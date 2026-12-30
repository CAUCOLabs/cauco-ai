import Foundation
import UniformTypeIdentifiers
import CryptoKit

struct ProjectFile: Codable, Equatable, Identifiable {
    let id: String
    let relativePath: String
    let fileType: String
    let byteCount: Int
    let modifiedAt: Date
}

struct ProjectManifest: Codable, Equatable {
    let rootName: String
    let files: [ProjectFile]
    var fileCount: Int { files.count }
}

enum LocalProjectWorkspaceError: Error, LocalizedError {
    case invalidFolder, unavailableBookmark, outsideRoot, traversalLimit
    var errorDescription: String? {
        switch self {
        case .invalidFolder: "Please select a project folder."
        case .unavailableBookmark: "The project folder is no longer available. Please open it again."
        case .outsideRoot: "A project path escaped the authorized project folder."
        case .traversalLimit: "The project is too large to inspect safely."
        }
    }
}

struct LocalProjectWorkspace {
    static let maxFiles = 20_000
    static let maxFileBytes = 10_000_000
    static let maxTotalBytes: Int64 = 100_000_000
    static let bookmarkKey = "CAUCO AI.localProjectBookmark"
    static let projectIDKey = "CAUCO AI.localProjectID"
    static let excludedDirectories: Set<String> = [".git", ".svn", ".hg", "_local", "node_modules", "Pods", "DerivedData", "build", ".build", "dist", "out", "target", ".swiftpm", ".cache", "__pycache__"]
    static let sensitiveNames: Set<String> = [".env", ".env.local", ".env.production", "id_rsa", "id_ed25519", "credentials", "credentials.json", "secrets.json"]
    static let binaryExtensions: Set<String> = ["app", "dylib", "framework", "o", "a", "so", "bin", "exe", "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "ico", "mp3", "mp4", "mov", "avi", "zip", "7z", "gz", "tar", "pdf"]

    let root: URL
    let projectID: UUID

    init(root: URL, projectID: UUID = UUID()) throws {
        var directory = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &directory), directory.boolValue else { throw LocalProjectWorkspaceError.invalidFolder }
        self.root = root.standardizedFileURL
        self.projectID = projectID
    }

    static func saveBookmark(for root: URL, projectID: UUID) throws {
        let data = try root.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        UserDefaults.standard.set(projectID.uuidString, forKey: projectIDKey)
    }

    static func restore() -> LocalProjectWorkspace? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale), !stale,
              let id = UserDefaults.standard.string(forKey: projectIDKey).flatMap(UUID.init), url.startAccessingSecurityScopedResource() else { return nil }
        guard let workspace = try? LocalProjectWorkspace(root: url, projectID: id) else {
            url.stopAccessingSecurityScopedResource()
            return nil
        }
        return workspace
    }

    static func clearBookmark() { UserDefaults.standard.removeObject(forKey: bookmarkKey); UserDefaults.standard.removeObject(forKey: projectIDKey) }

    func manifest() throws -> ProjectManifest {
        var files: [ProjectFile] = []
        var totalBytes: Int64 = 0
        try walk(root, relative: "", files: &files, totalBytes: &totalBytes)
        return ProjectManifest(rootName: root.lastPathComponent, files: files.sorted { $0.relativePath < $1.relativePath })
    }

    func read(relativePath: String) throws -> ChatAttachment {
        guard !Self.isExcludedPath(relativePath) else { throw LocalProjectWorkspaceError.traversalLimit }
        let url = try safeURL(relativePath)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true,
              let size = values.fileSize, size <= Self.maxFileBytes else { throw LocalProjectWorkspaceError.traversalLimit }
        let lower = url.lastPathComponent.lowercased()
        guard !Self.sensitiveNames.contains(lower), !lower.hasPrefix(".env"), !lower.hasSuffix(".pem"), !lower.hasSuffix(".key"), !Self.binaryExtensions.contains(url.pathExtension.lowercased()) else { throw LocalProjectWorkspaceError.traversalLimit }
        let attachment = try AttachmentExtractionService().extract(url: url)
        return ChatAttachment(id: stableID(relativePath), filename: url.lastPathComponent, contentType: attachment.contentType, content: attachment.content, archivePath: relativePath)
    }

    func safeURL(_ relativePath: String) throws -> URL {
        guard !Self.isExcludedPath(relativePath) else { throw LocalProjectWorkspaceError.traversalLimit }
        let candidate = root.appendingPathComponent(relativePath).standardizedFileURL
        let resolvedRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let resolvedCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
        guard resolvedCandidate.path == resolvedRoot.path || resolvedCandidate.path.hasPrefix(resolvedRoot.path + "/") else { throw LocalProjectWorkspaceError.outsideRoot }
        return resolvedCandidate
    }

    static func isExcludedPath(_ path: String) -> Bool {
        path.split(separator: "/").contains { excludedDirectories.contains(String($0)) }
    }

    private func walk(_ directory: URL, relative: String, files: inout [ProjectFile], totalBytes: inout Int64) throws {
        guard files.count < Self.maxFiles, totalBytes <= Self.maxTotalBytes else { throw LocalProjectWorkspaceError.traversalLimit }
        let entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles])
        for entry in entries {
            let values = try entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
            let name = entry.lastPathComponent
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                if Self.excludedDirectories.contains(name) { continue }
                try walk(entry, relative: relative.isEmpty ? name : relative + "/" + name, files: &files, totalBytes: &totalBytes)
                continue
            }
            let path = relative.isEmpty ? name : relative + "/" + name
            let lower = name.lowercased()
            if Self.sensitiveNames.contains(lower) || lower.hasPrefix(".env") || lower.hasSuffix(".pem") || lower.hasSuffix(".key") { continue }
            guard values.isRegularFile == true, let size = values.fileSize, size <= Self.maxFileBytes, !Self.binaryExtensions.contains(entry.pathExtension.lowercased()) else { continue }
            guard totalBytes + Int64(size) <= Self.maxTotalBytes else { throw LocalProjectWorkspaceError.traversalLimit }
            files.append(ProjectFile(id: path, relativePath: path, fileType: UTType(filenameExtension: entry.pathExtension)?.identifier ?? "public.data", byteCount: size, modifiedAt: values.contentModificationDate ?? .distantPast))
            totalBytes += Int64(size)
        }
    }

    private func stableID(_ path: String) -> UUID {
        let digest = SHA256.hash(data: Data((projectID.uuidString + ":" + path).utf8)).map { String(format: "%02x", $0) }.joined()
        let value = "\(digest.prefix(8))-\(digest.dropFirst(8).prefix(4))-\(digest.dropFirst(12).prefix(4))-\(digest.dropFirst(16).prefix(4))-\(digest.dropFirst(20).prefix(12))"
        return UUID(uuidString: value) ?? UUID()
    }
}
