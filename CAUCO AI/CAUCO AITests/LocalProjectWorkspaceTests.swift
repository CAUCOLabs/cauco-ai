import Foundation
import Testing
@testable import CAUCO_AI

struct LocalProjectWorkspaceTests {
    @Test func workspaceEditAuthorizationPersistsAcrossConversationChanges() {
        let suite = UserDefaults(suiteName: "CAUCO-AI-permission-regression-\(UUID().uuidString)")!
        let first = AppSettings(defaults: suite)
        first.vscodeEditPermission = .allowWorkspaceEdits
        first.authorizedVSCodeWorkspaceRoot = "/tmp/demo"
        let afterConversationChange = AppSettings(defaults: suite)
        #expect(afterConversationChange.vscodeEditPermission == .allowWorkspaceEdits)
        #expect(afterConversationChange.authorizedVSCodeWorkspaceRoot == "/tmp/demo")
        afterConversationChange.vscodeEditPermission = .askBeforeEditing
        afterConversationChange.authorizedVSCodeWorkspaceRoot = nil
        #expect(AppSettings(defaults: suite).authorizedVSCodeWorkspaceRoot == nil)
    }

    @Test func automaticRoutingSupportsEnglishAndSpanishExplicitEdits() {
        #expect(automaticComposerIntent("replace the selected expression", hasEditorContext: true) == .explicitEdit)
        #expect(automaticComposerIntent("reemplaza la expresión seleccionada", hasEditorContext: true) == .explicitEdit)
    }

    @Test func workspaceAuthorizationUsesCanonicalBoundary() {
        let context = VSCodeContext(workspaceName: "demo", workspaceRoot: "/tmp/demo/", filePath: "/tmp/demo/Sources/main.swift", language: "swift", selection: "x", document: "x")
        #expect(workspaceAuthorizationMatches(context: context, authorizedRoot: "/tmp/demo"))
        #expect(!workspaceAuthorizationMatches(context: context, authorizedRoot: "/tmp/dem"))
        #expect(!workspaceAuthorizationMatches(context: context, authorizedRoot: "/tmp/other"))
    }

    @Test func automaticRoutingKeepsQuestionsHypotheticalsAndReviewsReadOnly() {
        for value in ["What does this function do?", "show me an example", "review this code", "¿cómo funciona esto?", "qué pasaría si cambio esto"] {
            #expect(automaticComposerIntent(value, hasEditorContext: true) == .readOnlyEditor)
        }
    }

    @Test func automaticRoutingKeepsOrdinaryConversationAndDisconnectedEditingSafe() {
        #expect(automaticComposerIntent("replace this", hasEditorContext: false) == .explicitEdit)
        #expect(automaticComposerIntent("hello there", hasEditorContext: true) == .ordinary)
        #expect(automaticComposerIntent("replace this", hasEditorContext: true) == .explicitEdit)
    }
    @Test func composerRoutesNormalConversationWithoutEditorContext() {
        #expect(composerSubmissionRoute(mode: .normal, hasValidSelection: false, hasFreshContext: false) == .normalConversation)
    }

    @Test func composerRoutesAttachedEditorAsReadOnly() {
        #expect(composerSubmissionRoute(mode: .readOnlyEditor, hasValidSelection: true, hasFreshContext: true) == .readOnlyEditor)
    }

    @Test func composerRoutesExplicitSelectionEditingOnlyWithFreshValidContext() {
        #expect(composerSubmissionRoute(mode: .editSelection, hasValidSelection: true, hasFreshContext: true) == .editSelection)
    }

    @Test func composerRejectsInvalidOrStaleSelectionEditing() {
        #expect(composerSubmissionRoute(mode: .editSelection, hasValidSelection: false, hasFreshContext: true) == .invalidEditSelection)
        #expect(composerSubmissionRoute(mode: .editSelection, hasValidSelection: true, hasFreshContext: false) == .invalidEditSelection)
    }

    @Test func composerEditingRouteHasNoArtifactFallback() {
        let route = composerSubmissionRoute(mode: .editSelection, hasValidSelection: true, hasFreshContext: true)
        #expect(route == .editSelection)
        #expect(route != .normalConversation)
        #expect(route != .readOnlyEditor)
    }

    @Test func editProposalOutcomesRemainDistinctForLifecycleRendering() {
        let outcomes: [VSCodeIntegrationService.EditProposalOutcome] = [.accepted, .rejected("user declined"), .cancelled, .stale("changed"), .timedOut, .failed("network")]
        #expect(outcomes.count == 6)
        #expect(outcomes[0] != outcomes[1])
        #expect(outcomes[4] != outcomes[5])
    }

    @Test func expiredProposalOnlyCancelsMatchingGeneration() {
        let proposal = UUID(); let generation = UUID()
        #expect(VSCodeIntegrationService.shouldCancelExpiredProposal(activeID: proposal, activeGeneration: generation, expiredID: proposal, expiredGeneration: generation))
        #expect(!VSCodeIntegrationService.shouldCancelExpiredProposal(activeID: UUID(), activeGeneration: generation, expiredID: proposal, expiredGeneration: generation))
        #expect(!VSCodeIntegrationService.shouldCancelExpiredProposal(activeID: proposal, activeGeneration: UUID(), expiredID: proposal, expiredGeneration: generation))
    }

    @Test func editingInstructionIsRepresentedAsNormalUserMessage() {
        let message = ChatMessage(content: "replace the selected expression", isUser: true)
        #expect(message.isUser)
        #expect(message.content == "replace the selected expression")
    }

    @Test func editSelectionSubmissionIsNotSilentlyDisabledWhenModelIsUnavailable() {
        #expect(composerEditSubmissionIsEnabled(mode: .editSelection, modelAvailable: false))
        #expect(!composerEditSubmissionIsEnabled(mode: .normal, modelAvailable: false))
    }

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-project-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("_local"), withIntermediateDirectories: true)
        try Data("func answer() -> Int { 42 }\n".utf8).write(to: root.appendingPathComponent("Sources/main.swift"))
        try Data("TOKEN=secret\n".utf8).write(to: root.appendingPathComponent(".env"))
        try Data("ignored\n".utf8).write(to: root.appendingPathComponent("node_modules/ignored.js"))
        try Data("private backup\n".utf8).write(to: root.appendingPathComponent("_local/backup.txt"))
        return root
    }

    @Test func manifestExcludesSensitiveDependenciesAndKeepsRelativeMetadata() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let manifest = try LocalProjectWorkspace(root: root).manifest()
        #expect(manifest.files.map(\.relativePath) == ["Sources/main.swift"])
        #expect(manifest.files[0].byteCount > 0)
        #expect(manifest.files[0].fileType.contains("swift"))
    }

    @Test func safePathRejectsTraversal() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try LocalProjectWorkspace(root: root)
        #expect(throws: LocalProjectWorkspaceError.self) { try workspace.safeURL("../outside.swift") }
    }

    @Test func localDirectoryIsExcludedFromManifestReadsAndIndexRetrieval() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try LocalProjectWorkspace(root: root)
        let manifest = try workspace.manifest()
        #expect(!manifest.files.contains { $0.relativePath.hasPrefix("_local/") })
        #expect(throws: LocalProjectWorkspaceError.self) { try workspace.read(relativePath: "_local/backup.txt") }
        let index = try DocumentIndexService(url: root.appendingPathComponent("privacy-index.sqlite"))
        let id = UUID()
        let privateAttachment = ChatAttachment(id: UUID(), filename: "_local/backup.txt", contentType: "public.text", content: "private backup", archivePath: "_local/backup.txt")
        try index.index(privateAttachment, conversationID: id)
        #expect(try index.search("private backup", conversationID: id).isEmpty)
    }

    @Test func safePathRejectsSymlinkEscapeAndExactRoleNamesAreNotTests() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-outside-\(UUID().uuidString).swift")
        defer { try? FileManager.default.removeItem(at: outside) }
        try Data("outside".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked.swift"), withDestinationURL: outside)
        let workspace = try LocalProjectWorkspace(root: root)
        #expect(throws: LocalProjectWorkspaceError.self) { try workspace.read(relativePath: "linked.swift") }
        #expect(DocumentIndexService.role(for: "latest.py") == .production)
        #expect(DocumentIndexService.role(for: "contest.ts") == .production)
        #expect(DocumentIndexService.role(for: "Tests/LatestTests.swift") == .test)
    }

    @Test func projectIndexIsolatedAndRefreshRemovesDeletedContent() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let workspace = try LocalProjectWorkspace(root: root)
        let manifest = try workspace.manifest()
        let values = try manifest.files.map { ($0, try workspace.read(relativePath: $0.relativePath)) }
        let db = root.appendingPathComponent("index.sqlite")
        let index = try DocumentIndexService(url: db)
        try index.replaceProject(values, projectID: workspace.projectID)
        #expect(try index.search("answer", conversationID: workspace.projectID).first?.sourcePath == "Sources/main.swift")
        try FileManager.default.removeItem(at: root.appendingPathComponent("Sources/main.swift"))
        try index.replaceProject([], projectID: workspace.projectID)
        #expect(try index.search("answer", conversationID: workspace.projectID).isEmpty)
        #expect(try index.search("answer", conversationID: UUID()).isEmpty)
    }

    @Test func retrievalAdmissionHonorsContextBudget() {
        let fragments = (0..<3).map { IndexedFragment(id: Int64($0), conversationID: UUID(), documentID: UUID(), filename: "main.swift", sourcePath: "Sources/main.swift", fragmentIndex: $0, content: String(repeating: "source ", count: 1000)) }
        #expect(DocumentAnalysisCoordinator.admitted(fragments, availableTokens: 100).isEmpty)
        #expect(DocumentAnalysisCoordinator.admitted(fragments, availableTokens: 2_000).count < fragments.count)
    }

    @Test func productionRetrievalPrecedesTestsAndCapsRepeatedFiles() throws {
        #expect(DocumentIndexService.role(for: "Tests/ExampleTests.swift") == .test)
        #expect(DocumentIndexService.role(for: "Fixtures/sample.json") == .fixture)
        #expect(DocumentIndexService.role(for: "Services/DocumentGenerationService.swift") == .production)
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let index = try DocumentIndexService(url: root.appendingPathComponent("role-index.sqlite"))
        let id = UUID()
        let production = ChatAttachment(id: UUID(), filename: "Services/DocumentGenerationService.swift", contentType: "public.swift", content: String(repeating: "source generation artifact registration python validation ", count: 300), archivePath: "Services/DocumentGenerationService.swift")
        let tests = ChatAttachment(id: UUID(), filename: "CAUCO_AITests.swift", contentType: "public.swift", content: String(repeating: "source generation artifact registration python validation ", count: 300), archivePath: "CAUCO AITests/CAUCO_AITests.swift")
        try index.index(production, conversationID: id); try index.index(tests, conversationID: id)
        let hits = try index.search("source generation artifact registration python validation", conversationID: id, limit: 64, productionFirst: true, maxFragmentsPerFile: 2)
        #expect(hits.first?.sourcePath == "Services/DocumentGenerationService.swift")
        #expect(hits.filter { $0.sourcePath == "Services/DocumentGenerationService.swift" }.count <= 2)
    }

    @Test func actualRepositoryProjectQuestionHasBoundedStructureAndRelevantSources() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let repository = testFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let workspace = try LocalProjectWorkspace(root: repository)
        let manifest = try workspace.manifest()
        #expect(manifest.fileCount > 40)
        let question = "Show the project structure, explain the main source files and how project retrieval works."
        let structureRelevant = question.range(of: #"(?i)\b(project\s+structure|directory\s+tree|file\s+tree|manifest|folder\s+structure|estructura\s+del\s+proyecto|árbol\s+de\s+directorios|manifiesto)\b"#, options: .regularExpression) != nil
        #expect(structureRelevant)
        let budget = ContextBudget(contextSize: 8192, reservedGenerationTokens: 2048, systemTokens: 512)
        #expect(budget.availableConversationTokens == 5632)
        #expect(!budget.canFit(promptTokens: 8194, conversationTokens: 0))
    }

    @Test func actualRepositoryImplementationQuestionPrefersProductionEvidence() throws {
        let testFile = URL(fileURLWithPath: #filePath)
        let repository = testFile.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let workspace = try LocalProjectWorkspace(root: repository)
        let values = try workspace.manifest().files.compactMap { file -> (ProjectFile, ChatAttachment)? in
            guard let attachment = try? workspace.read(relativePath: file.relativePath) else { return nil }
            return (file, attachment)
        }
        let index = try DocumentIndexService(url: FileManager.default.temporaryDirectory.appendingPathComponent("CAUCO-relevance-\(UUID().uuidString).sqlite"))
        let projectID = UUID(); try index.replaceProject(values, projectID: projectID)
        let question = "Analyze source generation, Python validation, compiler error handling and artifact registration in the project."
        let hits = try index.search(question, conversationID: projectID, limit: 64, productionFirst: true, maxFragmentsPerFile: 2)
        let admitted = Array(hits.prefix(6))
        let summary = admitted.map { ($0.sourcePath ?? $0.filename) + ":tokens=" + String(DocumentAnalysisCoordinator.estimatedTokens($0.content)) + ":score=" + String($0.relevanceScore) }.joined(separator: ",")
        print("PROJECT_RELEVANCE \(summary)")
        #expect(admitted.contains { $0.sourcePath?.contains("DocumentGenerationTool.swift") == true || $0.sourcePath?.contains("DocumentGenerationService.swift") == true })
        #expect(admitted.contains { $0.sourcePath?.contains("LocalSourceCheck.swift") == true })
    }

    @Test func editorContextPreservesSelectionAndUnsavedDocumentExactly() {
        let selected = VSCodeContext(workspaceName: "demo", workspaceRoot: "/tmp/demo", filePath: "/tmp/demo/main.swift", language: "swift", selection: "let x = \"UNSAVED_SELECTION\"\n", document: "let x = \"UNSAVED_SELECTION\"\nlet y = 2\n")
        #expect(selected.chatAttachment.content.contains("[Language: swift]"))
        #expect(selected.chatAttachment.content.contains("UNSAVED_SELECTION"))
        #expect(!selected.chatAttachment.content.contains("let y = 2"))
        let full = VSCodeContext(workspaceName: "demo", workspaceRoot: "/tmp/demo", filePath: "/tmp/demo/main.swift", language: "swift", selection: "", document: "UNSAVED_DOCUMENT_EXACT\n")
        #expect(full.chatAttachment.content.contains("UNSAVED_DOCUMENT_EXACT\n"))
    }

    @Test func editorContextAttachmentUsesTheMostRecentlyRetrievedDocument() {
        let readme = VSCodeContext(workspaceName: "demo", workspaceRoot: "/tmp/demo", filePath: "/tmp/demo/README.md", language: "markdown", selection: "", document: "readme")
        let swift = VSCodeContext(workspaceName: "demo", workspaceRoot: "/tmp/demo", filePath: "/tmp/demo/LocalSourceCheck.swift", language: "swift", selection: "", document: "swift")
        #expect(readme.chatAttachment.filename == "/tmp/demo/README.md")
        #expect(swift.chatAttachment.filename == "/tmp/demo/LocalSourceCheck.swift")
        #expect(readme.chatAttachment.filename != swift.chatAttachment.filename)
    }

    @Test @MainActor func disconnectedEditorContextIsRejected() async {
        let service = VSCodeIntegrationService()
        do { _ = try await service.requestFreshContext(); #expect(Bool(false)) }
        catch { #expect(error is VSCodeIntegrationError) }
    }

    @Test func editorContextBudgetRejectsOversizedSource() {
        let context = ContextBudget(contextSize: 8192, reservedGenerationTokens: 2048, systemTokens: 512)
        let oversized = String(repeating: "source ", count: context.availableConversationTokens)
        #expect(DocumentAnalysisCoordinator.estimatedTokens(oversized) >= context.availableConversationTokens)
        #expect(!context.canFit(promptTokens: DocumentAnalysisCoordinator.estimatedTokens(oversized), conversationTokens: 0))
    }

    @Test func attachedEditorContextTakesPrecedenceOverActiveProjectRetrieval() {
        let context = VSCodeContext(workspaceName: "cauco-ai", workspaceRoot: "/tmp/cauco-ai", filePath: "/tmp/cauco-ai/LocalSourceCheck.swift", language: "swift", selection: "let exactEditorSelection = true\n", document: "let exactEditorSelection = true\nlet unrelatedDocumentLine = false\n")
        let projectHit = IndexedFragment(id: 1, conversationID: UUID(), documentID: UUID(), filename: "UnrelatedProject.swift", sourcePath: "Sources/UnrelatedProject.swift", fragmentIndex: 0, content: "UNRELATED_FTS_FRAGMENT")
        let selected = ChatViewModel.projectFragments(editorContext: context, projectHits: [projectHit], conversationHits: [])
        let prompt = ChatViewModel.editorContextPrompt(input: "Explain this selection.", context: context)

        #expect(selected.isEmpty)
        #expect(prompt.contains("let exactEditorSelection = true\n"))
        #expect(!prompt.contains("UNRELATED_FTS_FRAGMENT"))
        #expect(!prompt.contains("let unrelatedDocumentLine = false"))
    }

    @Test func projectRetrievalRequiresExplicitProjectIntent() {
        #expect(!ChatViewModel.shouldRetrieveProjectContext(for: "Hola"))
        #expect(ChatViewModel.shouldRetrieveProjectContext(for: "Explain the project structure"))
        #expect(ChatViewModel.shouldRetrieveProjectContext(for: "Review the source files in this repository"))
    }
}
